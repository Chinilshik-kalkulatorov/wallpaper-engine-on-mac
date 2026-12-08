import Darwin
import Foundation
import Testing
@testable import DriftglassCore

/// A stand-in for the agent's control socket: accepts connections on a Unix domain socket in a
/// throw-away folder, records each request line and answers the way the test asks.
final class FakeAgentServer: @unchecked Sendable {
    enum Behaviour: Sendable {
        case reply(String)
        /// Answers each request with the next line; the last one repeats.
        case replies([String])
        case closeWithoutReply
        /// Reads the request and never answers.
        case silent
        /// Sends the reply one byte at a time, one byte per interval.
        case dribble(String, interval: TimeInterval)
    }

    let directory: URL
    let path: String
    private let listener: Int32
    private let lock = NSLock()
    private var received: [String] = []
    private var held: [Int32] = []
    private var behaviour: Behaviour
    private var answered = 0

    init(_ behaviour: Behaviour) throws {
        self.behaviour = behaviour
        directory = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("dgt-" + UUID().uuidString.prefix(8))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        path = directory.appendingPathComponent("agent.sock").path
        listener = socket(AF_UNIX, SOCK_STREAM, 0)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            raw.copyBytes(from: bytes)
            raw[bytes.count] = 0
        }
        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(listener, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard bound == 0, listen(listener, 8) == 0 else {
            throw POSIXError(.EADDRNOTAVAIL)
        }
        let thread = Thread { [self] in self.acceptLoop() }
        thread.start()
    }

    var lines: [String] {
        lock.lock()
        defer { lock.unlock() }
        return received
    }

    func setBehaviour(_ new: Behaviour) {
        lock.lock()
        behaviour = new
        answered = 0
        lock.unlock()
    }

    func stop() {
        shutdown(listener, SHUT_RDWR)
        close(listener)
        lock.lock()
        for descriptor in held { close(descriptor) }
        held = []
        lock.unlock()
        try? FileManager.default.removeItem(at: directory)
    }

    private func acceptLoop() {
        while true {
            let connection = accept(listener, nil, nil)
            if connection < 0 { return }
            var one: Int32 = 1
            setsockopt(connection, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
            var pending = [UInt8]()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while !pending.contains(0x0A) {
                let count = buffer.withUnsafeMutableBytes { read(connection, $0.baseAddress, $0.count) }
                if count <= 0 { break }
                pending.append(contentsOf: buffer[0..<count])
            }
            let line = String(decoding: pending.prefix { $0 != 0x0A }, as: UTF8.self)
            lock.lock()
            received.append(line)
            let current = behaviour
            let index = answered
            answered += 1
            lock.unlock()
            switch current {
            case .reply(let text):
                send(connection, text)
                close(connection)
            case .replies(let texts):
                send(connection, texts[min(index, texts.count - 1)])
                close(connection)
            case .closeWithoutReply:
                close(connection)
            case .silent:
                lock.lock()
                held.append(connection)
                lock.unlock()
            case .dribble(let text, let interval):
                let thread = Thread {
                    for byte in Array((text + "\n").utf8) {
                        var value = byte
                        if write(connection, &value, 1) != 1 { break }
                        Thread.sleep(forTimeInterval: interval)
                    }
                    close(connection)
                }
                thread.start()
            }
        }
    }

    private func send(_ connection: Int32, _ text: String) {
        let bytes = Array((text + "\n").utf8)
        var offset = 0
        while offset < bytes.count {
            let written = bytes.withUnsafeBytes { write(connection, $0.baseAddress! + offset, bytes.count - offset) }
            if written <= 0 { return }
            offset += written
        }
    }
}

/// A reply line as the agent of increment 1 sends it, with fields this client does not read.
func agentReplyLine(ok: Bool = true, error: String? = nil, wallpaper: String? = nil, playing: Bool = false,
                    pauseReasons: [String] = [], muted: Bool = true, extra: String = "") -> String {
    let errorPart = error.map { "\"error\":\"\($0)\"," } ?? ""
    let wallpaperPart = wallpaper.map {
        "\"wallpaper\":{\"source\":\"/items/\($0)\",\"kind\":\"video\",\"title\":\"\($0)\",\"media\":\"/m\",\"playbackFile\":\"/m\","
            + "\"remuxed\":false,\"muted\":\(muted),\"codec\":\"avc1\",\"videoWidth\":2560,\"videoHeight\":1664,\"frameRate\":30,"
            + "\"duration\":10,\"position\":3.2,\"loopCount\":4},"
    } ?? ""
    let reasons = pauseReasons.map { "\"\($0)\"" }.joined(separator: ",")
    return "{\"ok\":\(ok),\(errorPart)\(extra)\"state\":{\"version\":1,\"pid\":4242,\"level\":\"desktop\",\"levelValue\":-2147483623,"
        + "\"process\":{\"footprintBytes\":16777216,\"cpuSeconds\":1.3,\"uptimeSeconds\":70},"
        + "\"displays\":[{\"id\":1,\"uuid\":\"U\",\"name\":\"Built-in Retina Display\",\"pointWidth\":1470,\"pointHeight\":956,"
        + "\"layerScale\":1.7406,\"layerPixelWidth\":2559,\"layerPixelHeight\":1664,\"windowNumber\":13284,\"windowVisible\":true,"
        + "\(wallpaperPart)\"playing\":\(playing),\"pauseReasons\":[\(reasons)]}]}}"
}

@Suite struct AgentRequestTests {
    @Test func statusLine() {
        #expect(AgentRequest.status.line == #"{"request":"status"}"#)
        #expect(AgentRequest.status.defaultTimeout == 15)
    }

    @Test func setLineCarriesPathDisplayAndSound() throws {
        let request = AgentRequest.set(path: "/Users/x/Library/a b/item", display: 7, muted: false)
        let object = try #require(try JSONSerialization.jsonObject(with: Data(request.line.utf8)) as? [String: Any])
        #expect(object["request"] as? String == "set")
        #expect(object["path"] as? String == "/Users/x/Library/a b/item")
        #expect(object["display"] as? Int == 7)
        #expect(object["muted"] as? Bool == false)
        #expect(!request.line.contains("\n"))
        #expect(request.defaultTimeout == 720)
    }

    @Test func requestsForAllDisplaysCarryNoDisplay() {
        #expect(AgentRequest.pause(display: nil).line == #"{"request":"pause"}"#)
        #expect(AgentRequest.resume(display: 3).line == #"{"display":3,"request":"resume"}"#)
        #expect(AgentRequest.stop(display: nil).line == #"{"request":"stop"}"#)
        #expect(AgentRequest.set(path: "/a", display: nil, muted: true).line == #"{"muted":true,"path":"/a","request":"set"}"#)
    }

    @Test func aRequestOfALaterAgentCanBeBuiltFromAnyFields() throws {
        let request = try AgentRequest(name: "properties", fields: ["display": 1, "values": ["speed": 0.5, "color": "1 0 0"]])
        let object = try #require(try JSONSerialization.jsonObject(with: Data(request.line.utf8)) as? [String: Any])
        #expect(object["request"] as? String == "properties")
        #expect((object["values"] as? [String: Any])?["color"] as? String == "1 0 0")
        #expect(throws: AgentRequest.EncodingError.self) {
            _ = try AgentRequest(name: "bad", fields: ["value": Date()])
        }
    }
}

@Suite struct AgentReplyTests {
    @Test func readsTheStateOfIncrementOne() throws {
        let reply = try AgentReply.parse(line: agentReplyLine(wallpaper: "clip", playing: false, pauseReasons: ["occluded", "user"], muted: false))
        #expect(reply.ok)
        #expect(reply.error == nil)
        let state = try #require(reply.state)
        #expect(state.pid == 4242)
        #expect(state.version == 1)
        #expect(state.footprintBytes == 16_777_216)
        #expect(state.uptimeSeconds == 70)
        let display = try #require(state.displays.first)
        #expect(display.id == 1)
        #expect(display.name == "Built-in Retina Display")
        #expect(display.pointWidth == 1470 && display.pointHeight == 956)
        #expect(!display.playing)
        #expect(display.pauseReasons == ["occluded", "user"])
        #expect(display.isPausedByUser)
        #expect(display.wallpaper?.title == "clip")
        #expect(display.wallpaper?.kind == "video")
        #expect(display.wallpaper?.source == "/items/clip")
        #expect(display.wallpaper?.muted == false)
        #expect(display.wallpaper?.videoWidth == 2560)
    }

    @Test func unknownFieldsAreIgnoredAndMissingOnesTolerated() throws {
        let line = agentReplyLine(ok: false, error: "wallpaper type \\\"scene\\\" is not supported", extra: "\"future\":{\"a\":[1,2]},")
        let reply = try AgentReply.parse(line: line)
        #expect(!reply.ok)
        #expect(reply.error == "wallpaper type \"scene\" is not supported")
        #expect(reply.state?.displays.first?.wallpaper == nil)

        let bare = try AgentReply.parse(line: #"{"ok":true,"properties":[{"name":"speed"}]}"#)
        #expect(bare.ok && bare.state == nil)

        let sparse = try AgentReply.parse(line: #"{"ok":true,"state":{"displays":[{"id":5},{"name":"no id"},{"id":"x"},{"id":6,"wallpaper":{"kind":"web"}}]}}"#)
        let displays = try #require(sparse.state?.displays)
        #expect(displays.map(\.id) == [5, 6])
        #expect(displays[0].name == "" && displays[0].pauseReasons.isEmpty && !displays[0].playing)
        #expect(displays[1].wallpaper?.kind == "web" && displays[1].wallpaper?.muted == nil && displays[1].wallpaper?.title == "")
    }

    @Test func readsTheOverriddenPropertiesAndTheNetworkPermissionOfAgentTwo() throws {
        let properties = #"[{"name":"speed","type":"slider","label":"Speed","settable":true,"value":4,"defaultValue":1,"source":"override"},"#
            + #"{"name":"color","type":"color","settable":true,"value":"1 0 0","source":"preset"},"#
            + #"{"name":"hdr","type":"bool","settable":false,"value":true,"source":"override"},"#
            + #"{"name":"label","type":"text","settable":false,"source":"default"},{"name":"novalue","source":"override"},"#
            + #"{"name":"title","settable":true,"value":"Ночь","source":"override"},{"name":"grid","value":false,"source":"override"},5]"#
        let line = #"{"ok":true,"state":{"version":2,"displays":[{"id":1,"wallpaper":{"source":"/w","kind":"web","title":"W","muted":true,"#
            + #""allowNetwork":true,"properties":"# + properties + "}}]}}"
        let wallpaper = try #require(try AgentReply.parse(line: line).state?.displays.first?.wallpaper)
        #expect(wallpaper.allowNetwork == true)
        #expect(wallpaper.propertyOverrides == ["speed": .number(4), "title": .string("Ночь"), "grid": .bool(false)])
        // Agent 1 reports neither.
        let old = try #require(try AgentReply.parse(line: agentReplyLine(wallpaper: "clip")).state?.displays.first?.wallpaper)
        #expect(old.allowNetwork == nil && old.propertyOverrides.isEmpty)
    }

    /// Increment 3 of the agent: the capabilities it lists, the stable code of a failure, and the
    /// request that changes the sound in place.
    @Test func readsCapabilitiesAndFailureCodesAndBuildsMute() throws {
        let refused = try AgentReply.parse(line: #"{"ok":false,"error":"the Wallpaper Engine base files are not in the library","code":"assets-missing","state":{"version":2,"capabilities":["video","web","scene","mute",7,"error-codes"],"displays":[]}}"#)
        #expect(refused.code == "assets-missing" && refused.error == "the Wallpaper Engine base files are not in the library")
        let state = try #require(refused.state)
        #expect(state.capabilities == ["video", "web", "scene", "mute", "error-codes"])
        #expect(state.can("mute") && state.can("scene") && !state.can("restart-safe"))
        // An agent that says nothing can do nothing that has to be asked for by name.
        let old = try AgentReply.parse(line: #"{"ok":true,"state":{"version":2,"displays":[]}}"#)
        #expect(old.code == nil && old.state?.capabilities == nil && old.state?.can("mute") == false)
        #expect(try AgentReply.parse(line: #"{"ok":false,"error":"x","code":5}"#).code == nil)
        #expect(AgentRequest.mute(display: 3, muted: true).line == #"{"display":3,"muted":true,"request":"mute"}"#)
        #expect(AgentRequest.mute(display: nil, muted: false).line == #"{"muted":false,"request":"mute"}"#)
        #expect(AgentRequest.mute(display: nil, muted: false).defaultTimeout == 15)
    }

    @Test func soundAgainCarriesThePropertiesAndTheNetwork() throws {
        var wallpaper = WallpaperInfo(source: "/w", kind: "web", title: "W", muted: true)
        #expect(try AgentRequest.setAgain(wallpaper, path: "/w", display: 3, muted: false).line
            == AgentRequest.set(path: "/w", display: 3, muted: false).line)
        wallpaper.allowNetwork = true
        wallpaper.propertyOverrides = ["speed": .number(2.5), "on": .bool(true), "text": .string("a/b")]
        let request = try AgentRequest.setAgain(wallpaper, path: "/w", display: 3, muted: false)
        #expect(request.line == #"{"allowNetwork":true,"display":3,"muted":false,"path":"/w","properties":{"on":true,"speed":2.5,"text":"a/b"},"request":"set"}"#)
        #expect(request.defaultTimeout == 720)
    }

    @Test func wrongTypesNeverTrap() throws {
        let line = #"{"ok":true,"error":5,"state":{"pid":"x","version":1.5,"process":[],"displays":[{"id":1,"playing":"yes","pauseReasons":[1,"user",null],"pointWidth":true,"wallpaper":{"muted":1,"frameRate":"30"}}]}}"#
        let reply = try AgentReply.parse(line: line)
        #expect(reply.error == nil)
        #expect(reply.state?.pid == nil && reply.state?.version == nil)
        let display = try #require(reply.state?.displays.first)
        #expect(!display.playing && display.pauseReasons == ["user"] && display.pointWidth == nil)
        #expect(display.wallpaper?.muted == nil && display.wallpaper?.frameRate == nil)
    }

    @Test(arguments: ["", "not json", "[1,2]", #"{"state":{}}"#, #"{"ok":"yes"}"#, #"{"ok":1}"#])
    func aLineWithoutABooleanOKIsMalformed(line: String) {
        #expect(throws: AgentClientError.self) { _ = try AgentReply.parse(line: line) }
    }
}

@Suite struct SocketAgentClientTests {
    @Test func roundTripAgainstAFakeServer() throws {
        let server = try FakeAgentServer(.reply(agentReplyLine(wallpaper: "clip", playing: true)))
        defer { server.stop() }
        let client = SocketAgentClient(socketPath: server.path)
        let reply = try client.send(.set(path: "/items/clip", display: 1, muted: true), timeout: 5)
        #expect(reply.ok && reply.state?.displays.first?.playing == true)
        #expect(server.lines == [#"{"display":1,"muted":true,"path":"/items/clip","request":"set"}"#])
        // One connection per request: a second request works the same way.
        #expect(try client.send(.status, timeout: 5).ok)
        #expect(server.lines.count == 2)
    }

    @Test func aRefusalComesBackInTheAgentsOwnWords() throws {
        let words = "wallpaper type \\\"scene\\\" is not supported by the agent yet (only \\\"video\\\" is)"
        let server = try FakeAgentServer(.reply(agentReplyLine(ok: false, error: words)))
        defer { server.stop() }
        let reply = try SocketAgentClient(socketPath: server.path).send(.status, timeout: 5)
        #expect(!reply.ok)
        #expect(reply.error == "wallpaper type \"scene\" is not supported by the agent yet (only \"video\" is)")
    }

    @Test func noSocketMeansNotRunning() throws {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("dgt-" + UUID().uuidString.prefix(8))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("agent.sock").path
        #expect(throws: AgentClientError.notRunning(socketPath: path)) {
            _ = try SocketAgentClient(socketPath: path).send(.status, timeout: 1)
        }
        // A socket file nobody listens on (left by a killed agent) is the same answer.
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            raw.copyBytes(from: bytes)
            raw[bytes.count] = 0
        }
        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        close(descriptor)
        #expect(bound == 0 && FileManager.default.fileExists(atPath: path))
        #expect(throws: AgentClientError.notRunning(socketPath: path)) {
            _ = try SocketAgentClient(socketPath: path).send(.status, timeout: 1)
        }
        #expect(AgentClientError.notRunning(socketPath: path).meansNotRunning)
        #expect(!AgentClientError.closedWithoutReply.meansNotRunning)
    }

    @Test func aServerThatHangsUpOrStaysSilentIsAnError() throws {
        let server = try FakeAgentServer(.closeWithoutReply)
        defer { server.stop() }
        let client = SocketAgentClient(socketPath: server.path)
        #expect(throws: AgentClientError.closedWithoutReply) { _ = try client.send(.status, timeout: 2) }
        server.setBehaviour(.silent)
        let started = Date()
        #expect(throws: AgentClientError.self) { _ = try client.send(.status, timeout: 0.4) }
        let waited = Date().timeIntervalSince(started)
        #expect(waited >= 0.3 && waited < 5)
        server.setBehaviour(.reply("this is not json"))
        #expect(throws: AgentClientError.malformedReply(Text.replyNotJSON)) { _ = try client.send(.status, timeout: 2) }
    }

    /// The timeout bounds the whole reply: a peer that sends a byte now and then cannot hold a
    /// thread for longer than that.
    @Test func aReplyDribbledByteByByteStillTimesOut() throws {
        let server = try FakeAgentServer(.dribble(agentReplyLine(wallpaper: "clip"), interval: 0.1))
        defer { server.stop() }
        let started = Date()
        #expect(throws: AgentClientError.timedOut(seconds: 0.6)) {
            _ = try SocketAgentClient(socketPath: server.path).send(.status, timeout: 0.6)
        }
        let waited = Date().timeIntervalSince(started)
        #expect(waited >= 0.55 && waited < 2, "waited \(waited) s")
        // A reply that is quick enough arrives whole, also when it comes in pieces.
        server.setBehaviour(.dribble(#"{"ok":true}"#, interval: 0.01))
        #expect(try SocketAgentClient(socketPath: server.path).send(.status, timeout: 5).ok)
    }

    @Test func aLongReplyArrivesWhole() throws {
        let title = String(repeating: "я", count: 60_000)
        let server = try FakeAgentServer(.reply(agentReplyLine(wallpaper: title)))
        defer { server.stop() }
        let reply = try SocketAgentClient(socketPath: server.path).send(.status, timeout: 5)
        #expect(reply.state?.displays.first?.wallpaper?.title == title)
    }

    @Test func aPathThatDoesNotFitIsRefused() {
        let path = "/tmp/" + String(repeating: "x", count: 200) + "/agent.sock"
        #expect(throws: AgentClientError.pathTooLong(path)) {
            _ = try SocketAgentClient(socketPath: path).send(.status, timeout: 1)
        }
    }
}
