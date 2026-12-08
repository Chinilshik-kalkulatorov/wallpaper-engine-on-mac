import AppKit
import Darwin
import DriftglassCore

let appVersion = "1.0.0"
/// 1.0.0 is made in three rounds (docs/02-architecture.md, "Increment 11 contract", "Versions"):
/// a round build is never installed and carries its round in `--version`. Empty in the release.
let appRound = ""
/// What `--version` and «О приложении» show: "1.0.0-r2", or "1.0.0" for the release.
let appVersionText = appRound.isEmpty ? appVersion : "\(appVersion)-\(appRound)"
let appBundleIdentifier = "local.driftglass.app"

/// Where the bundled agent is. A path named by `DRIFTGLASS_AGENT_PATH` is used only together with
/// a throw-away run-time directory (development and the self-test), never for the real job.
enum AgentLocator {
    static let overrideVariable = "DRIFTGLASS_AGENT_PATH"

    static func agentPath(paths: AppPaths, environment: [String: String] = ProcessInfo.processInfo.environment) -> String {
        if paths.isOverridden, let override = environment[overrideVariable], override.hasPrefix("/") {
            return URL(fileURLWithPath: override).standardizedFileURL.path
        }
        return Bundle.main.bundleURL
            .appendingPathComponent("Contents", isDirectory: true)
            .appendingPathComponent("Helpers", isDirectory: true)
            .appendingPathComponent("driftglass-agent").path
    }
}

/// The Trash of «Удалить Driftglass…»: `NSWorkspace.recycle`, which moves the bundle into the
/// Trash of its volume and says where it went. Nothing ever empties the Trash.
enum Trash {
    @Sendable static func recycle(_ url: URL) async throws -> URL? {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL?, any Error>) in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    NSWorkspace.shared.recycle([url]) { moved, error in
                        if let error {
                            continuation.resume(throwing: error)
                        } else {
                            continuation.resume(returning: moved[url])
                        }
                    }
                }
            }
        }
    }
}

/// The recovery instructions for the owner (`docs/03-library-recovery.md`): inside the bundle as
/// `Contents/Resources/library-recovery.md` (tools/build-app.sh copies it there), or in the
/// project folder when the program runs from a build directory.
enum RecoveryGuide {
    static func locate() -> URL? {
        if let bundled = Bundle.main.url(forResource: "library-recovery", withExtension: "md") { return bundled }
        var folder = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath().deletingLastPathComponent()
        for _ in 0..<10 {
            let candidate = folder.appendingPathComponent("docs/03-library-recovery.md")
            if FileManager.default.fileExists(atPath: candidate.path) { return candidate }
            folder = folder.deletingLastPathComponent()
        }
        return nil
    }
}

/// One running application per Application Support folder: a file held with `flock`.
final class InstanceLock {
    private let path: String
    private var descriptor: Int32 = -1

    init(path: String) {
        self.path = path
    }

    /// True when this process now holds the lock.
    func acquire() -> Bool {
        let opened = open(path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard opened >= 0 else { return true }  // A lock that cannot be created must not stop the app.
        if flock(opened, LOCK_EX | LOCK_NB) != 0 {
            close(opened)
            return false
        }
        descriptor = opened
        ftruncate(opened, 0)
        let text = "\(getpid())\n"
        _ = text.withCString { write(opened, $0, strlen($0)) }
        return true
    }

    /// The process that holds the lock, as it wrote itself into the file.
    func holder() -> Int32? {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return nil }
        return Int32(text.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

// The write end of the pipe the signal handler reports through. A signal handler may only call
// async-signal-safe functions, so it writes two integers and everything else happens on the main
// queue.
nonisolated(unsafe) var signalPipeWriteEnd: Int32 = -1

/// Catches the signals that ask a process to end and reports which one came and from which
/// process (`sigaction` with `SA_SIGINFO` gives the sender).
@MainActor
final class SignalWatcher {
    static let watched: [Int32] = [SIGTERM, SIGINT, SIGHUP, SIGQUIT]
    private var source: DispatchSourceRead?
    private var readEnd: Int32 = -1

    static func name(of signalNumber: Int32) -> String {
        switch signalNumber {
        case SIGTERM: return "SIGTERM"
        case SIGINT: return "SIGINT"
        case SIGHUP: return "SIGHUP"
        case SIGQUIT: return "SIGQUIT"
        default: return "signal \(signalNumber)"
        }
    }

    func start(handler: @escaping @MainActor (_ signalNumber: Int32, _ sender: Int32) -> Void) {
        var ends: [Int32] = [0, 0]
        guard pipe(&ends) == 0 else { return }
        readEnd = ends[0]
        signalPipeWriteEnd = ends[1]
        _ = fcntl(ends[0], F_SETFD, FD_CLOEXEC)
        _ = fcntl(ends[1], F_SETFD, FD_CLOEXEC)
        _ = fcntl(ends[1], F_SETFL, O_NONBLOCK)

        let descriptor = ends[0]
        let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: .main)
        source.setEventHandler {
            var record: (Int32, Int32) = (0, 0)
            let count = withUnsafeMutableBytes(of: &record) { read(descriptor, $0.baseAddress, $0.count) }
            guard count == MemoryLayout<(Int32, Int32)>.size else { return }
            let received = record
            MainActor.assumeIsolated { handler(received.0, received.1) }
        }
        source.resume()
        self.source = source

        var action = sigaction()
        action.__sigaction_u.__sa_sigaction = { signalNumber, info, _ in
            var record: (Int32, Int32) = (signalNumber, info?.pointee.si_pid ?? 0)
            _ = withUnsafeBytes(of: &record) { write(signalPipeWriteEnd, $0.baseAddress, $0.count) }
        }
        action.sa_flags = SA_SIGINFO | SA_RESTART
        sigemptyset(&action.sa_mask)
        for signalNumber in Self.watched {
            sigaction(signalNumber, &action, nil)
        }
    }
}

/// A value handed from a background task to the main actor (images made by ImageIO).
struct Handoff<Value>: @unchecked Sendable {
    let value: Value
}

/// Draws a view tree into a PNG file without the window being on screen.
@MainActor
enum OffscreenPicture {
    static func write(_ view: NSView, to url: URL) -> Bool {
        view.layoutSubtreeIfNeeded()
        guard let representation = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return false }
        view.cacheDisplay(in: view.bounds, to: representation)
        guard let data = representation.representation(using: .png, properties: [:]) else { return false }
        return (try? data.write(to: url)) != nil
    }
}
