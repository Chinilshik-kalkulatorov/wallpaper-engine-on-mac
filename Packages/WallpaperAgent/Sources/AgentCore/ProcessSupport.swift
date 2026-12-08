import Darwin
import Foundation

/// The agent's own resource use, measured on our own process (docs/02-architecture.md).
public struct ProcessStats: Codable, Equatable, Sendable {
    /// `phys_footprint` of this process: the number Activity Monitor calls Memory.
    public var footprintBytes: UInt64
    /// User plus system CPU time consumed so far.
    public var cpuSeconds: Double
    public var uptimeSeconds: Double

    public init(footprintBytes: UInt64, cpuSeconds: Double, uptimeSeconds: Double) {
        self.footprintBytes = footprintBytes
        self.cpuSeconds = cpuSeconds
        self.uptimeSeconds = uptimeSeconds
    }

    private static let started = Date()

    /// Call once early so that `uptimeSeconds` counts from process start.
    public static func markStart() {
        _ = started
    }

    public static func current() -> ProcessStats {
        // proc_pid_rusage reports the same phys_footprint as task_info(TASK_VM_INFO).
        var info = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { rebound in
                proc_pid_rusage(getpid(), RUSAGE_INFO_V4, rebound)
            }
        }
        let footprint: UInt64 = result == 0 ? info.ri_phys_footprint : 0

        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        let cpu = Double(usage.ru_utime.tv_sec) + Double(usage.ru_utime.tv_usec) / 1_000_000
            + Double(usage.ru_stime.tv_sec) + Double(usage.ru_stime.tv_usec) / 1_000_000
        return ProcessStats(footprintBytes: footprint, cpuSeconds: cpu,
                            uptimeSeconds: Date().timeIntervalSince(started))
    }
}

/// Makes the agent single-instance: an exclusive `flock` on a file in the run-time directory, held
/// until the process ends. The kernel drops it on any kind of exit, so there are no stale locks.
public final class SingleInstanceLock {
    private let path: String
    private var descriptor: Int32 = -1

    public init(path: String) {
        self.path = path
    }

    deinit {
        release()
    }

    public struct LockError: Error, CustomStringConvertible {
        public let description: String
    }

    /// Returns false when another process (or another lock object) already holds the lock.
    public func acquire() throws -> Bool {
        if descriptor >= 0 { return true }
        let fd = open(path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard fd >= 0 else {
            throw LockError(description: "cannot open lock file \(path): \(String(cString: strerror(errno)))")
        }
        if flock(fd, LOCK_EX | LOCK_NB) != 0 {
            let code = errno
            close(fd)
            if code == EWOULDBLOCK { return false }
            throw LockError(description: "cannot lock \(path): \(String(cString: strerror(code)))")
        }
        descriptor = fd
        let text = "\(getpid())\n"
        ftruncate(fd, 0)
        _ = text.withCString { pwrite(fd, $0, strlen($0), 0) }
        return true
    }

    /// The pid written by the current holder, for the "already running" message.
    public func holderPID() -> Int32? {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return nil }
        return Int32(text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    public func release() {
        if descriptor >= 0 {
            flock(descriptor, LOCK_UN)
            close(descriptor)
            descriptor = -1
        }
    }
}

/// Makes text safe to write as one log line. Request names, paths and helper output come from
/// outside the agent: a newline in them would start a line of their own choosing, and a request line
/// may be 64 kB long.
public enum LogText {
    /// Longest message written to the log, in UTF-8 bytes (before the note about what was cut).
    public static let defaultLimit = 1024

    /// Control characters become visible escapes (`\n`, `\r`, `\t`, `\u{..}`), so the result never
    /// contains a line break, and the text is cut at `limit` bytes with a note of how much is missing.
    public static func sanitized(_ text: String, limit: Int = defaultLimit) -> String {
        var result = ""
        var bytes = 0
        var omitted = 0
        for scalar in text.unicodeScalars {
            let piece: String
            switch scalar.value {
            case 0x0A: piece = "\\n"
            case 0x0D: piece = "\\r"
            case 0x09: piece = "\\t"
            case 0x00...0x1F, 0x7F...0x9F, 0x2028, 0x2029:
                piece = "\\u{\(String(scalar.value, radix: 16))}"
            default:
                piece = String(scalar)
            }
            if omitted == 0, bytes + piece.utf8.count <= limit {
                result += piece
                bytes += piece.utf8.count
            } else {
                omitted += String(scalar).utf8.count
            }
        }
        return omitted == 0 ? result : result + " ... (\(omitted) more bytes)"
    }
}

/// An append-only log file in the run-time directory. Thread-safe. Rotates once at `maxBytes`.
/// Every message is passed through `LogText.sanitized`, so one call always writes exactly one line.
public final class FileLog: @unchecked Sendable {
    private let url: URL
    private let maxBytes: UInt64
    private let echo: Bool
    private let lock = NSLock()
    private var handle: FileHandle?
    private var written: UInt64 = 0
    private let formatter: ISO8601DateFormatter

    public init(url: URL, maxBytes: UInt64 = 1 << 20, echoToStandardError: Bool = false) {
        self.url = url
        self.maxBytes = maxBytes
        self.echo = echoToStandardError
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = TimeZone.current
        self.formatter = formatter
    }

    public func write(_ message: String) {
        lock.lock()
        defer { lock.unlock() }
        let line = "\(formatter.string(from: Date())) \(LogText.sanitized(message))\n"
        if echo {
            FileHandle.standardError.write(Data(line.utf8))
        }
        if handle == nil { open() }
        guard let handle else { return }
        let data = Data(line.utf8)
        do {
            try handle.write(contentsOf: data)
            written += UInt64(data.count)
        } catch {
            return
        }
        if written > maxBytes { rotate() }
    }

    private func open() {
        let manager = FileManager.default
        if !manager.fileExists(atPath: url.path) {
            manager.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        guard let opened = try? FileHandle(forWritingTo: url) else { return }
        written = (try? opened.seekToEnd()) ?? 0
        handle = opened
    }

    private func rotate() {
        try? handle?.close()
        handle = nil
        let previous = url.appendingPathExtension("1")
        try? FileManager.default.removeItem(at: previous)
        try? FileManager.default.moveItem(at: url, to: previous)
        written = 0
    }
}

/// The handler of `EarlySignals`. A plain global function, not a closure of `main.swift`: code
/// at the top level of `main.swift` belongs to the main actor, and a closure written there
/// begins with a check of that (a call into the Swift and Objective-C runtimes), which a signal
/// handler must not make. Measured: such a closure ended the agent with "trying to recursively
/// lock an os_unfair_lock" when the signal arrived while the main thread was inside the runtime.
/// This function does one thing, and `_exit` is safe in a signal handler.
private func exitWithStatusZero(_ signal: Int32) {
    _exit(0)
}

/// Signals during the start of the agent.
public enum EarlySignals {
    /// Makes SIGTERM and SIGINT end the process at once with status 0. For the first statement
    /// of the agent's `main`: a requested stop is status 0 from then on, also before the
    /// application loop has taken the two signals over to end the agent in an orderly way.
    public static func endWithStatusZero() {
        signal(SIGTERM, exitWithStatusZero)
        signal(SIGINT, exitWithStatusZero)
    }
}

