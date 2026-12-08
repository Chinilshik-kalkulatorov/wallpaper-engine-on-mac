import CoreGraphics
import Darwin
import Foundation
import ImageIO
@preconcurrency import ScreenCaptureKit
import Testing
@testable import AgentCore

/// A `driftglass-agent` process started for one test, with a throw-away run-time directory, and
/// `driftglassctl` to talk to it. Nothing of it touches `~/Library/Application Support/Driftglass`.
///
/// The agent puts its desktop-level window on the desktop Space, behind everything; it never takes
/// focus. Test hooks make its behaviour independent of what the owner is doing: occlusion is
/// ignored (the wallpaper counts as visible although a full-screen Space is in front), the
/// sleep of the display is ignored, the
/// screen lock is a private notification that only this test posts, and the window sits below
/// the system's desktop picture (`DRIFTGLASS_TEST_HIDDEN_WINDOW`), so a test run never shows on
/// the owner's desktop while single-window captures still see it.
final class TestAgent: @unchecked Sendable {
    let runtime: URL
    let lockSuffix: String
    private(set) var environment: [String: String]
    private var process: Process?
    private(set) var pid: Int32 = 0

    struct Failed: Error, CustomStringConvertible { let description: String }

    /// `environment` is added to a clean one (no `DRIFTGLASS_*` variable of the caller survives).
    init(environment extra: [String: String] = [:]) throws {
        // Short, because the path of a Unix socket is limited to about 100 bytes.
        let base = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
        runtime = base.appendingPathComponent("dga-\(String(UInt32.random(in: 0...UInt32.max), radix: 36))", isDirectory: true)
        try FileManager.default.createDirectory(at: runtime, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        lockSuffix = ".dgtest\(getpid())x\(UInt32.random(in: 0...UInt32.max))"
        var environment = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("DRIFTGLASS_") }
        environment["DRIFTGLASS_RUNTIME_DIR"] = runtime.path
        environment["DRIFTGLASS_TEST_IGNORE_OCCLUSION"] = "1"
        environment["DRIFTGLASS_TEST_LOCK_SUFFIX"] = lockSuffix
        environment["DRIFTGLASS_TEST_HIDDEN_WINDOW"] = "1"
        // The owner's display is asleep whenever he is away; a test run must not depend on it.
        environment["DRIFTGLASS_TEST_IGNORE_DISPLAY_SLEEP"] = "1"
        // The owner may be clicking in his own windows while a test runs: a test agent counts
        // only the presses of the test hook `click`.
        environment["DRIFTGLASS_TEST_IGNORE_REAL_CLICKS"] = "1"
        for (key, value) in extra { environment[key] = value }
        self.environment = environment
    }

    deinit {
        if pid > 0 { kill(pid, SIGKILL) }
        try? FileManager.default.removeItem(at: runtime)
    }

    /// An empty folder that stands for the Wallpaper Engine assets (the synthetic scenes need none).
    func makeAssets() throws -> URL {
        let assets = runtime.appendingPathComponent("test-assets", isDirectory: true)
        try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
        return assets
    }

    func setEnvironment(_ key: String, _ value: String?) {
        environment[key] = value
    }

    // MARK: The agent process

    /// Starts the agent and waits until it answers. `arguments` are added to `--no-status-item`.
    func start(_ arguments: [String] = [], waitForAnswer: Bool = true) async throws {
        let process = Process()
        process.executableURL = TestBinaries.agent
        process.arguments = ["--no-status-item"] + arguments
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        let output = runtime.appendingPathComponent("agent.stdout")
        FileManager.default.createFile(atPath: output.path, contents: nil)
        process.standardOutput = try FileHandle(forWritingTo: output)
        let error = runtime.appendingPathComponent("agent.stderr")
        FileManager.default.createFile(atPath: error.path, contents: nil)
        let errorHandle = try FileHandle(forWritingTo: error)
        errorHandle.seekToEndOfFile()
        process.standardError = errorHandle
        try process.run()
        self.process = process
        pid = process.processIdentifier
        guard waitForAnswer else { return }
        let deadline = Date().addingTimeInterval(20)
        while Date() < deadline {
            if !process.isRunning {
                throw Failed(description: "the agent ended at once with status \(process.terminationStatus): \(standardError)")
            }
            if await control(["status"], timeout: 3).status == 0 { return }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        throw Failed(description: "the agent did not answer within 20 s: \(standardError)")
    }

    var standardError: String {
        (try? String(contentsOf: runtime.appendingPathComponent("agent.stderr"), encoding: .utf8)) ?? ""
    }

    var log: String {
        (try? String(contentsOf: runtime.appendingPathComponent("agent.log"), encoding: .utf8)) ?? ""
    }

    var isRunning: Bool { process?.isRunning ?? false }

    /// Waits for the agent process to end and returns how: the exit status, or 1000 plus the
    /// signal number when a signal ended it. Nil when it is still running after `timeout`.
    func waitForExit(timeout: TimeInterval = 15) async -> Int32? {
        guard let process else { return nil }
        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning, Date() < deadline {
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        guard !process.isRunning else { return nil }
        pid = 0
        return process.terminationReason == .exit ? process.terminationStatus : 1000 + process.terminationStatus
    }

    func signal(_ number: Int32) {
        if pid > 0 { kill(pid, number) }
    }

    /// Ends the agent the hard way and waits until it is gone.
    func killHard() async {
        signal(SIGKILL)
        _ = await waitForExit()
    }

    /// Ends the agent with the quit request of its client and checks nothing is left.
    func quit() async {
        guard isRunning else { return }
        _ = await control(["quit"], timeout: 15)
        _ = await waitForExit()
    }

    // MARK: The client

    struct Outcome: Sendable {
        var status: Int32
        var output: String
        var error: String
    }

    /// Runs `driftglassctl` with these arguments against this agent.
    func control(_ arguments: [String], timeout: TimeInterval = 60) async -> Outcome {
        await Self.run(TestBinaries.client, arguments, environment: environment, timeout: timeout)
    }

    struct Answer: Sendable {
        var status: Int32
        var reply: ControlReply
        var error: String

        var display: DisplayState? { reply.state.displays.first }
        var wallpaper: WallpaperState? { display?.wallpaper }
        var scene: SceneStatus? { wallpaper?.renderer?.scene }
    }

    /// Runs `driftglassctl --json` and decodes the agent's reply line.
    func request(_ arguments: [String], timeout: TimeInterval = 60) async throws -> Answer {
        let outcome = await control(["--json"] + arguments, timeout: timeout)
        let line = outcome.output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty else {
            throw Failed(description: "driftglassctl \(arguments.joined(separator: " ")) printed no reply (status \(outcome.status)): \(outcome.error)")
        }
        do {
            return Answer(status: outcome.status, reply: try ControlReply.decode(line: line), error: outcome.error)
        } catch {
            throw Failed(description: "driftglassctl \(arguments.joined(separator: " ")) printed a reply that does not decode (\(error)): \(line.prefix(400))")
        }
    }

    func status() async throws -> Answer {
        try await request(["status"])
    }

    /// Polls the status until the condition holds; returns the last answer either way.
    func waitForStatus(timeout: TimeInterval = 15, _ condition: (Answer) -> Bool) async throws -> (met: Bool, answer: Answer) {
        let deadline = Date().addingTimeInterval(timeout)
        var answer = try await status()
        while !condition(answer), Date() < deadline {
            try await Task.sleep(nanoseconds: 150_000_000)
            answer = try await status()
        }
        return (condition(answer), answer)
    }

    /// One raw request line over the control socket, and the reply line.
    func raw(_ line: String) throws -> [String: Any] {
        let reply = try ControlSocketClient.roundTrip(line: line, socketPath: runtime.appendingPathComponent("agent.sock").path, timeout: 30)
        guard let object = try JSONSerialization.jsonObject(with: Data(reply.utf8)) as? [String: Any] else {
            throw Failed(description: "the reply is not an object: \(reply.prefix(200))")
        }
        return object
    }

    // MARK: The test hooks

    /// A `test-hook` request (the agent must have `DRIFTGLASS_TEST_HOOKS=1`). Returns the reply.
    @discardableResult
    func hook(_ name: String, _ values: [String: Any] = [:]) throws -> [String: Any] {
        var object = values
        object["request"] = "test-hook"
        object["hook"] = name
        let data = try JSONSerialization.data(withJSONObject: object)
        let reply = try raw(String(decoding: data, as: UTF8.self))
        guard reply["ok"] as? Bool == true else {
            throw Failed(description: "test hook \(name) failed: \(reply["error"] as? String ?? "?")")
        }
        return reply
    }

    /// One raw request object, and the decoded reply.
    func send(_ object: [String: Any]) throws -> ControlReply {
        let data = try JSONSerialization.data(withJSONObject: object)
        let reply = try ControlSocketClient.roundTrip(line: String(decoding: data, as: UTF8.self),
                                                      socketPath: runtime.appendingPathComponent("agent.sock").path, timeout: 120)
        return try ControlReply.decode(line: reply)
    }

    func lock() {
        DistributedNotificationCenter.default().postNotificationName(Notification.Name("com.apple.screenIsLocked" + lockSuffix),
                                                                     object: nil, userInfo: nil, deliverImmediately: true)
    }

    func unlock() {
        DistributedNotificationCenter.default().postNotificationName(Notification.Name("com.apple.screenIsUnlocked" + lockSuffix),
                                                                     object: nil, userInfo: nil, deliverImmediately: true)
    }

    // MARK: Processes

    /// Runs a program to its end without blocking a thread of the test runner. Standard output
    /// and error go to files, so that a long reply cannot fill a pipe.
    static func run(_ executable: URL, _ arguments: [String], environment: [String: String]? = nil,
                    timeout: TimeInterval = 60) async -> Outcome {
        let scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("dgrun-\(getpid())-\(UInt64.random(in: 0...UInt64.max))", isDirectory: true)
        try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let outputFile = scratch.appendingPathComponent("out"), errorFile = scratch.appendingPathComponent("err")
        FileManager.default.createFile(atPath: outputFile.path, contents: nil)
        FileManager.default.createFile(atPath: errorFile.path, contents: nil)
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        if let environment { process.environment = environment }
        process.standardInput = FileHandle.nullDevice
        guard let output = try? FileHandle(forWritingTo: outputFile), let error = try? FileHandle(forWritingTo: errorFile) else {
            return Outcome(status: -1, output: "", error: "could not create the output files")
        }
        process.standardOutput = output
        process.standardError = error
        do {
            try process.run()
        } catch {
            return Outcome(status: -1, output: "", error: "could not start \(executable.path): \(error.localizedDescription)")
        }
        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning {
            if Date() > deadline {
                process.terminate()
                try? await Task.sleep(nanoseconds: 300_000_000)
                if process.isRunning { kill(process.processIdentifier, SIGKILL) }
                return Outcome(status: -2, output: "", error: "\(executable.lastPathComponent) did not end within \(Int(timeout)) s")
            }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        try? output.close()
        try? error.close()
        let text = (try? String(contentsOf: outputFile, encoding: .utf8)) ?? ""
        let errorText = (try? String(contentsOf: errorFile, encoding: .utf8)) ?? ""
        return Outcome(status: process.terminationReason == .exit ? process.terminationStatus : 1000 + process.terminationStatus,
                       output: text, error: errorText)
    }

    /// Processes whose command line contains `text` and whose parent is `parent`.
    static func children(of parent: Int32, matching text: String) async -> [Int32] {
        let outcome = await run(URL(fileURLWithPath: "/usr/bin/pgrep"), ["-P", String(parent), "-f", text])
        return outcome.output.split(separator: "\n").compactMap { Int32($0) }
    }

    static func parent(of pid: Int32) async -> Int32? {
        let outcome = await run(URL(fileURLWithPath: "/bin/ps"), ["-o", "ppid=", "-p", String(pid)])
        return Int32(outcome.output.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    static func processIsGone(_ pid: Int32) -> Bool {
        pid <= 0 || (kill(pid, 0) != 0 && errno == ESRCH)
    }

    static func waitUntilGone(_ pid: Int32, timeout: TimeInterval = 6) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !processIsGone(pid), Date() < deadline {
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return processIsGone(pid)
    }
}

/// A picture of one window, taken with ScreenCaptureKit. A filter with a single window gives the
/// window's own content also while the window is on another Space or covered (measured in
/// increment 1, NOTES.md), so the agent's wallpaper can be looked at without a visible desktop
/// and without anything else of the screen being in the picture.
enum WindowCapture {
    static var permitted: Bool { CGPreflightScreenCaptureAccess() }
    static let notPermitted: Comment = "needs Screen Recording permission for the program that runs the tests"

    struct Failed: Error, CustomStringConvertible { let description: String }

    /// The window as a picture of `width` x `height` pixels.
    static func pixels(windowID: UInt32, width: Int = 640, height: Int = 416) async throws -> ImagePixels {
        let image = try await image(windowID: windowID, width: width, height: height)
        guard let pixels = ImagePixels(image) else { throw Failed(description: "the capture could not be read") }
        return pixels
    }

    /// Writes a picture as a PNG into the folder `DRIFTGLASS_TEST_PICTURE_DIR` names, when it
    /// names one: for looking at what a picture check saw. Only ever a picture of the agent's
    /// own wallpaper window.
    static func keep(_ image: CGImage, as name: String) {
        guard let folder = ProcessInfo.processInfo.environment["DRIFTGLASS_TEST_PICTURE_DIR"], !folder.isEmpty else { return }
        let url = URL(fileURLWithPath: folder).appendingPathComponent(name + ".png")
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(destination, image, nil)
        CGImageDestinationFinalize(destination)
    }

    /// The window as an image of `width` x `height` pixels.
    static func image(windowID: UInt32, width: Int = 640, height: Int = 416) async throws -> CGImage {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        guard let display = content.displays.first else { throw Failed(description: "no display") }
        guard let window = content.windows.first(where: { $0.windowID == windowID }) else {
            throw Failed(description: "ScreenCaptureKit does not offer window \(windowID)")
        }
        let filter = SCContentFilter(display: display, including: [window])
        let configuration = SCStreamConfiguration()
        configuration.width = width
        configuration.height = height
        configuration.showsCursor = false
        // ScreenCaptureKit sometimes cannot start a capture while the machine is busy (seen on
        // 2026-11-28 in a full run of the suite: SCStreamErrorDomain -3811, and never when the
        // test ran alone). That says nothing about the window, so such a start is tried again.
        var attempt = 0
        while true {
            do {
                return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
            } catch {
                attempt += 1
                guard (error as NSError).domain == "com.apple.ScreenCaptureKit.SCStreamErrorDomain", attempt < 3 else { throw error }
                print("MEASURE window capture: ScreenCaptureKit could not start (\((error as NSError).code)); attempt \(attempt + 1) of 3")
                try await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }
}

/// The items the end-to-end tests set.
enum TestWallpapers {
    /// A scene item for the test host, with the two properties it has.
    static func patternScene(in folder: URL, name: String = "pattern") throws -> URL {
        let item = folder.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: item, withIntermediateDirectories: true)
        try Data("""
        {"type":"scene","file":"scene.json","title":"Test pattern","general":{"properties":{
          "topleft":{"order":1,"text":"Top left","type":"color","value":"1 0 0"},
          "bottomright":{"order":2,"text":"Bottom right (read at load)","type":"color","value":"1 1 1"}}}}
        """.utf8).write(to: item.appendingPathComponent("project.json"))
        try Data("{}".utf8).write(to: item.appendingPathComponent("scene.json"))
        return item
    }

    /// The generated clip of the repository (git-ignored; made in increment 1), when it is there.
    static var videoClip: URL? {
        let clip = TestBinaries.repository.appendingPathComponent("content/test-clips/drift-2560x1664-30fps-h264.mp4")
        return FileManager.default.fileExists(atPath: clip.path) ? clip : nil
    }

    static var webItem: URL { TestBinaries.repository.appendingPathComponent("content/test-items/canvas-properties", isDirectory: true) }
}
