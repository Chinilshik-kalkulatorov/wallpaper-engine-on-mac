import Darwin
import Foundation
import Testing
@testable import AgentCore

@Suite("Control socket transport")
struct ControlSocketTests {
    /// Unix socket paths are limited to about 100 bytes, so the scratch folder name is kept short.
    private func shortSocketDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("dg-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return url
    }

    @Test func requestAndReplyTravelAsLines() async throws {
        let directory = try shortSocketDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("agent.sock").path
        let server = ControlSocketServer(path: path) { line in
            switch ControlRequest.parse(line: line) {
            case .success(let request): return "{\"echo\":\"\(request.name)\"}"
            case .failure(let error): return "{\"error\":\"\(error.message)\"}"
            }
        }
        try server.start()
        defer { server.stop() }

        let status = try ControlSocketClient.roundTrip(line: ControlRequest.status.encodedLine(), socketPath: path, timeout: 5)
        #expect(status == #"{"echo":"status"}"#)
        let set = try ControlSocketClient.roundTrip(line: ControlRequest.set(path: "/a b/c.mp4", display: 1, muted: true).encodedLine(),
                                                    socketPath: path, timeout: 5)
        #expect(set == #"{"echo":"set"}"#)
        let bad = try ControlSocketClient.roundTrip(line: "nonsense", socketPath: path, timeout: 5)
        #expect(bad == #"{"error":"request is not valid JSON"}"#)
    }

    @Test func socketFileIsOwnerOnly() throws {
        let directory = try shortSocketDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("agent.sock").path
        let server = ControlSocketServer(path: path) { _ in "{}" }
        try server.start()
        defer { server.stop() }
        var info = stat()
        #expect(stat(path, &info) == 0)
        #expect(info.st_mode & S_IFMT == S_IFSOCK)
        #expect(info.st_mode & 0o777 == 0o600)
    }

    @Test func severalRequestsOnOneConnectionAndAnOverlongLine() throws {
        let directory = try shortSocketDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("agent.sock").path
        let server = ControlSocketServer(path: path) { line in
            if case .failure(let error) = ControlRequest.parse(line: line) { return "ERR \(error.message)" }
            return "OK"
        }
        try server.start()
        defer { server.stop() }

        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        defer { close(descriptor) }
        let address = try UnixSocket.address(path: path)
        #expect(UnixSocket.withAddress(address) { connect(descriptor, $0, $1) } == 0)
        UnixSocket.setTimeout(descriptor, option: SO_RCVTIMEO, seconds: 5)
        UnixSocket.setFlag(descriptor, option: SO_NOSIGPIPE)

        func readLine() -> String {
            var bytes: [UInt8] = []
            var byte: UInt8 = 0
            while read(descriptor, &byte, 1) == 1 {
                if byte == 0x0A { break }
                bytes.append(byte)
            }
            return String(decoding: bytes, as: UTF8.self)
        }
        // Two requests in one write, and an empty line in between, give two replies in order.
        #expect(UnixSocket.writeAll(descriptor, "{\"request\":\"status\"}\n\n{\"request\":\"bogus\"}\n"))
        #expect(readLine() == "OK")
        #expect(readLine().hasPrefix("ERR unknown request"))
        // A line that never ends is answered once with an error, then the server hangs up.
        // (The server may hang up before the last bytes are written, so the result is not checked.)
        _ = UnixSocket.writeAll(descriptor, String(repeating: "x", count: ControlRequest.maxLineBytes + 10))
        #expect(readLine().hasPrefix("ERR request line is longer"))
        var byte: UInt8 = 0
        #expect(read(descriptor, &byte, 1) <= 0)
    }

    @Test func noAgentIsReportedAsNotRunning() throws {
        let directory = try shortSocketDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("agent.sock").path
        #expect(throws: ControlSocketError.notRunning(path)) {
            try ControlSocketClient.roundTrip(line: "{}", socketPath: path, timeout: 1)
        }
        // A stale socket file with nothing behind it is the same situation.
        let server = ControlSocketServer(path: path) { _ in "{}" }
        try server.start()
        server.stop()
        #expect(throws: ControlSocketError.notRunning(path)) {
            try ControlSocketClient.roundTrip(line: "{}", socketPath: path, timeout: 1)
        }
    }

    @Test func aSilentAgentTimesOut() throws {
        let directory = try shortSocketDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("agent.sock").path
        let server = ControlSocketServer(path: path) { _ in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            return "{}"
        }
        try server.start()
        defer { server.stop() }
        #expect(throws: ControlSocketError.timedOut) {
            try ControlSocketClient.roundTrip(line: "{}", socketPath: path, timeout: 0.3)
        }
    }

    @Test func aRequestWithoutATrailingNewlineIsAnsweredAtEndOfInput() throws {
        let directory = try shortSocketDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("agent.sock").path
        let server = ControlSocketServer(path: path) { line in "GOT \(line)" }
        try server.start()
        defer { server.stop() }

        func exchange(_ text: String) throws -> String {
            let descriptor = try ControlSocketClient.connected(to: path)
            defer { close(descriptor) }
            UnixSocket.setTimeout(descriptor, option: SO_RCVTIMEO, seconds: 5)
            #expect(UnixSocket.writeAll(descriptor, text))
            // What `printf '{...}' | nc -U` does: close the writing side and wait for the answer.
            #expect(shutdown(descriptor, SHUT_WR) == 0)
            var bytes: [UInt8] = []
            var buffer = [UInt8](repeating: 0, count: 256)
            while true {
                let count = buffer.withUnsafeMutableBytes { read(descriptor, $0.baseAddress, $0.count) }
                if count <= 0 { break }
                bytes.append(contentsOf: buffer[0..<count])
            }
            return String(decoding: bytes, as: UTF8.self)
        }
        #expect(try exchange(#"{"request":"status"}"#) == "GOT {\"request\":\"status\"}\n")
        // A complete line followed by an unterminated one: both are answered, in order.
        #expect(try exchange("one\ntwo") == "GOT one\nGOT two\n")
        // Nothing but white space is not a request.
        #expect(try exchange("  ") == "")
        #expect(try exchange("") == "")
    }

    @Test func aBurstOfConnectionsIsNotMistakenForAMissingAgent() throws {
        let directory = try shortSocketDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("agent.sock").path
        let server = ControlSocketServer(path: path) { _ in "{}" }
        try server.start()
        defer { server.stop() }
        // Opened in a tight loop and held open. With an accept queue of 8 the ninth was refused,
        // which the client reported as "the agent is not running".
        var descriptors: [Int32] = []
        defer { descriptors.forEach { close($0) } }
        for _ in 0..<48 {
            descriptors.append(try ControlSocketClient.connected(to: path))
        }
        #expect(descriptors.count == 48)
        #expect(try ControlSocketClient.roundTrip(line: "{}", socketPath: path, timeout: 5) == "{}")
    }

    @Test func socketTimeoutsAreClampedInsteadOfTrapping() {
        #expect(UnixSocket.timeoutValue(seconds: 2.5).tv_sec == 2)
        #expect(UnixSocket.timeoutValue(seconds: 2.5).tv_usec == 500_000)
        #expect(UnixSocket.timeoutValue(seconds: .infinity).tv_sec == 86_400)
        #expect(UnixSocket.timeoutValue(seconds: 1e30).tv_sec == 86_400)
        #expect(UnixSocket.timeoutValue(seconds: .nan).tv_sec == 86_400)
        #expect(UnixSocket.timeoutValue(seconds: -5).tv_sec == 0)
        #expect(UnixSocket.timeoutValue(seconds: -.infinity).tv_sec == 86_400)
    }

    @Test func overlongSocketPathIsRefused() {
        let path = "/tmp/" + String(repeating: "d", count: 120) + "/agent.sock"
        #expect(throws: ControlSocketError.pathTooLong(path)) {
            try ControlSocketServer(path: path) { _ in "" }.start()
        }
    }
}

@Suite("Agent launch options")
struct AgentOptionsTests {
    @Test func defaults() throws {
        let options = try AgentOptions.parse([])
        #expect(options.level == WindowLevelChoice.proven)
        #expect(options.restore && options.statusItem && !options.verbose)
        #expect(options.runtimeDirectory == nil)
    }

    @Test func everyLevelIsSelectable() throws {
        #expect(try AgentOptions.parse(["--level", "desktop"]).level == .desktop)
        #expect(try AgentOptions.parse(["--level", "desktop+1"]).level == .desktopPlusOne)
        #expect(try AgentOptions.parse(["--level", "below-icons"]).level == .belowIcons)
    }

    @Test func environmentSelectsTheLevelUnlessTheArgumentDoes() throws {
        let environment = [AgentOptions.levelVariable: "below-icons"]
        #expect(try AgentOptions.parse([], environment: environment).level == .belowIcons)
        #expect(try AgentOptions.parse(["--level", "desktop+1"], environment: environment).level == .desktopPlusOne)
        #expect(throws: UsageError.self) { try AgentOptions.parse([], environment: [AgentOptions.levelVariable: "top"]) }
    }

    @Test func flags() throws {
        let options = try AgentOptions.parse(["--no-restore", "--no-status-item", "--verbose", "--runtime-dir", "/tmp/x"])
        #expect(!options.restore && !options.statusItem && options.verbose)
        #expect(options.runtimePaths(environment: [:]).socket.path == "/tmp/x/agent.sock")
    }

    @Test func mistakesAreUsageErrors() {
        #expect(throws: UsageError.self) { try AgentOptions.parse(["--level"]) }
        #expect(throws: UsageError.self) { try AgentOptions.parse(["--level", "above-everything"]) }
        #expect(throws: UsageError.self) { try AgentOptions.parse(["--runtime-dir", "relative"]) }
        #expect(throws: UsageError.self) { try AgentOptions.parse(["--frobnicate"]) }
    }
}

@Suite("driftglassctl arguments")
struct ClientInvocationTests {
    private func parse(_ arguments: String...) throws -> ClientInvocation {
        try ClientInvocation.parse(arguments, currentDirectory: "/work/dir", home: "/Users/someone")
    }

    @Test func setMakesThePathAbsolute() throws {
        #expect(try parse("set", "clips/a.mp4").action == .request(.set(path: "/work/dir/clips/a.mp4", display: nil, muted: true)))
        #expect(try parse("set", "../a.mp4").action == .request(.set(path: "/work/a.mp4", display: nil, muted: true)))
        #expect(try parse("set", "~/Movies/a.mp4").action == .request(.set(path: "/Users/someone/Movies/a.mp4", display: nil, muted: true)))
        #expect(try parse("set", "/abs/a.mp4").action == .request(.set(path: "/abs/a.mp4", display: nil, muted: true)))
    }

    @Test func setOptions() throws {
        #expect(try parse("set", "/a.mp4", "--display", "2", "--sound").action == .request(.set(path: "/a.mp4", display: 2, muted: false)))
        #expect(try parse("--display", "2", "set", "/a.mp4").action == .request(.set(path: "/a.mp4", display: 2, muted: true)))
    }

    @Test func setWithPropertiesAndNetwork() throws {
        #expect(try parse("set", "/item", "--property", "speed=2.5", "--property", "glow=false", "--property", "tint=0.2 0.4 1",
                          "--property", "caption=hello world", "--allow-network").action
            == .request(.set(path: "/item", display: nil, muted: true,
                             properties: ["speed": .number(2.5), "glow": .bool(false), "tint": .string("0.2 0.4 1"), "caption": .string("hello world")],
                             allowNetwork: true)))
        #expect(try parse("--property", "n=3", "set", "/item", "--display", "2").action
            == .request(.set(path: "/item", display: 2, muted: true, properties: ["n": .number(3)], allowNetwork: false)))
    }

    @Test func setPropertiesCommand() throws {
        #expect(try parse("set-properties", "speed=4", "shape=square", "--display", "1").action
            == .request(.setProperties(properties: ["speed": .number(4), "shape": .string("square")], display: 1)))
        #expect(throws: UsageError.self) { try parse("set-properties") }
        #expect(throws: UsageError.self) { try parse("set-properties", "speed") }
        #expect(throws: UsageError.self) { try parse("set-properties", "=4") }
        #expect(throws: UsageError.self) { try parse("set-properties", "speed=1", "speed=2") }
        #expect(throws: UsageError.self) { try parse("set-properties", "--property", "speed=1") }
        #expect(throws: UsageError.self) { try parse("set-properties", "speed=1", "--allow-network") }
        #expect(throws: UsageError.self) { try parse("set-properties", "speed=1", "--sound") }
        #expect(throws: UsageError.self) { try parse("pause", "--property", "speed=1") }
        #expect(throws: UsageError.self) { try parse("status", "--allow-network") }
        #expect(throws: UsageError.self) { try parse("set", "/item", "--property", "speed=1", "--property", "speed=2") }
        #expect(throws: UsageError.self) { try parse("set", "/item", "--property") }
        #expect(throws: UsageError.self) { try parse("set", "/item", "--property", "novalue") }
    }

    @Test(arguments: [
        ("speed=2.5", "speed", ControlValue.number(2.5)),
        ("count=3", "count", .number(3)),
        ("offset=-0.5", "offset", .number(-0.5)),
        ("glow=true", "glow", .bool(true)),
        ("glow=false", "glow", .bool(false)),
        ("caption=hello", "caption", .string("hello")),
        ("caption=", "caption", .string("")),
        ("caption=\"42\"", "caption", .string("42")),
        ("caption=\"true\"", "caption", .string("true")),
        ("tint=0.2 0.4 1", "tint", .string("0.2 0.4 1")),
        ("tint=\"0.2 0.4 1\"", "tint", .string("0.2 0.4 1")),
        ("formula=a=b", "formula", .string("a=b")),
        ("list=[1,2]", "list", .string("[1,2]")),
        ("nothing=null", "nothing", .string("null")),
        ("word=True", "word", .string("True")),
    ])
    func propertyAssignments(text: String, name: String, value: ControlValue) throws {
        let assignment = try ClientInvocation.propertyAssignment(text)
        #expect(assignment.name == name)
        #expect(assignment.value == value)
    }

    @Test func agentMaintenanceOption() throws {
        #expect(try AgentOptions.parse(["--remove-web-data"]).removeWebData)
        #expect(try AgentOptions.parse([]).removeWebData == false)
    }

    @Test func otherCommands() throws {
        #expect(try parse("pause").action == .request(.pause(display: nil)))
        #expect(try parse("resume", "--display", "1").action == .request(.resume(display: 1)))
        #expect(try parse("stop").action == .request(.stop(display: nil)))
        #expect(try parse("status").action == .request(.status))
        #expect(try parse("quit").action == .quit)
        #expect(try parse("windows").action == .windows(all: false, offScreen: false))
        #expect(try parse("windows", "--all").action == .windows(all: true, offScreen: false))
        #expect(try parse("windows", "--off-screen").action == .windows(all: false, offScreen: true))
        #expect(try parse("--help").action == .help)
    }

    @Test func globalOptions() throws {
        let invocation = try parse("--json", "--socket", "/tmp/s.sock", "--timeout", "3", "status")
        #expect(invocation.rawJSON)
        #expect(invocation.socketPath == "/tmp/s.sock")
        #expect(invocation.effectiveTimeout == 3)
    }

    @Test func aTimeoutMustBeFiniteAndIsCappedAtOneDay() throws {
        #expect(throws: UsageError.self) { try parse("--timeout", "inf", "status") }
        #expect(throws: UsageError.self) { try parse("--timeout", "infinity", "status") }
        #expect(throws: UsageError.self) { try parse("--timeout", "nan", "status") }
        #expect(throws: UsageError.self) { try parse("--timeout", "-inf", "status") }
        #expect(throws: UsageError.self) { try parse("--timeout", "soon", "status") }
        #expect(try parse("--timeout", "1e30", "status").effectiveTimeout == 86_400)
        #expect(try parse("--timeout", "0.25", "status").effectiveTimeout == 0.25)
    }

    @Test func setWaitsLongerThanOtherRequests() throws {
        #expect(try parse("set", "/a.webm").effectiveTimeout > 600)
        #expect(try parse("status").effectiveTimeout == 15)
    }

    @Test func mistakesAreUsageErrors() {
        #expect(throws: UsageError.self) { try parse() }
        #expect(throws: UsageError.self) { try parse("set") }
        #expect(throws: UsageError.self) { try parse("set", "/a", "/b") }
        #expect(throws: UsageError.self) { try parse("status", "extra") }
        #expect(throws: UsageError.self) { try parse("status", "--display", "1") }
        #expect(throws: UsageError.self) { try parse("pause", "--sound") }
        #expect(throws: UsageError.self) { try parse("pause", "--display", "-1") }
        #expect(throws: UsageError.self) { try parse("explode") }
        #expect(throws: UsageError.self) { try parse("status", "--off-screen") }
        #expect(throws: UsageError.self) { try parse("status", "--timeout", "0") }
    }
}
