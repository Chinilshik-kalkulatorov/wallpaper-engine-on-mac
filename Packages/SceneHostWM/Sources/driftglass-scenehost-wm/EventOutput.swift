import Foundation
import SceneHostProtocol

/// The event channel of the host: the process's original standard output.
///
/// At start the original descriptor is moved aside and descriptor 1 is pointed at standard error,
/// so that a stray `printf` in the engine or a library can never corrupt the protocol stream.
/// (Same rule as `HostOutput` of SceneHostRuntime, which is internal to that package.)
final class EventOutput: @unchecked Sendable {
    private let descriptor: Int32
    private let lock = NSLock()
    private var lastWrite = ProcessMetrics.monotonicSeconds()
    /// Called when a write fails: the reading end is closed, the client is gone.
    private let onClientGone: @Sendable () -> Void

    init(onClientGone: @escaping @Sendable () -> Void) {
        signal(SIGPIPE, SIG_IGN)
        let saved = dup(STDOUT_FILENO)
        descriptor = saved >= 0 ? saved : STDOUT_FILENO
        if saved >= 0 {
            _ = fcntl(saved, F_SETFD, FD_CLOEXEC)
            dup2(STDERR_FILENO, STDOUT_FILENO)
        }
        self.onClientGone = onClientGone
    }

    /// Seconds on the monotonic clock when the last line was written.
    var lastWriteTime: Double {
        lock.lock(); defer { lock.unlock() }
        return lastWrite
    }

    func send(_ event: HostEvent) {
        writeLine(ProtocolCodec.encode(event: event))
    }

    private func writeLine(_ line: String) {
        var bytes = Array(line.utf8)
        bytes.append(0x0A)
        lock.lock()
        var offset = 0
        var failed = false
        while offset < bytes.count {
            let written = bytes[offset...].withUnsafeBytes { write(descriptor, $0.baseAddress, $0.count) }
            if written > 0 {
                offset += written
            } else if written < 0 && (errno == EINTR || errno == EAGAIN) {
                continue
            } else {
                failed = true
                break
            }
        }
        lastWrite = ProcessMetrics.monotonicSeconds()
        lock.unlock()
        if failed { onClientGone() }
    }

    /// Human-readable log on standard error. Not part of the protocol.
    static func standardError(_ text: String) {
        var bytes = Array(text.utf8)
        bytes.append(0x0A)
        _ = bytes.withUnsafeBytes { write(STDERR_FILENO, $0.baseAddress, $0.count) }
    }
}

/// Lets at most `limit` things through per `window` seconds and counts the rest. The engine can
/// log one line per frame (a script that throws in every call), and neither standard error nor
/// the client's log may be flooded by that.
final class RateGate: @unchecked Sendable {
    private let lock = NSLock()
    private let limit: Int
    private let window: Double
    private var windowStart = ProcessMetrics.monotonicSeconds()
    private var passed = 0
    private var held = 0

    init(limit: Int, window: Double) {
        self.limit = limit
        self.window = window
    }

    /// Whether this one may pass, and how many were held back in the window that just ended.
    func pass() -> (allowed: Bool, heldBefore: Int) {
        lock.lock(); defer { lock.unlock() }
        let now = ProcessMetrics.monotonicSeconds()
        var before = 0
        if now - windowStart >= window {
            before = held
            windowStart = now
            passed = 0
            held = 0
        }
        if passed < limit {
            passed += 1
            return (true, before)
        }
        held += 1
        return (false, before)
    }
}
