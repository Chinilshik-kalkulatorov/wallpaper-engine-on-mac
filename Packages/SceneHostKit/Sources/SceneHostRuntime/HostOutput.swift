import Foundation
import SceneHostProtocol

/// The event channel of a host: the process's original standard output.
///
/// At start the original descriptor is moved aside and descriptor 1 is pointed at standard error,
/// so that a stray `print` in engine or library code can never corrupt the protocol stream.
final class HostOutput: @unchecked Sendable {
    private let descriptor: Int32
    private let lock = NSLock()
    private var lastWrite = ProcessMetrics.monotonicSeconds()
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

    /// Writes one line as it is. Public use is fault injection in the test host.
    func writeLine(_ line: String) {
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
        // The reading end is closed: the client is gone and so are we.
        if failed { onClientGone() }
    }

    /// Human-readable log on standard error.
    static func logToStandardError(_ text: String) {
        FileHandle.standardError.write(Data((text + "\n").utf8))
    }
}
