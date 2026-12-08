import Darwin
import Foundation

public enum ControlSocketError: Error, Equatable, Sendable, CustomStringConvertible {
    case pathTooLong(String)
    /// Nothing is listening on the socket.
    case notRunning(String)
    case system(operation: String, code: Int32)
    case timedOut
    case closedWithoutReply
    case replyTooLarge

    public var description: String {
        switch self {
        case .pathTooLong(let path):
            return "socket path is too long for a Unix domain socket: \(path)"
        case .notRunning(let path):
            return "the agent is not running (nothing listens on \(path))"
        case .system(let operation, let code):
            return "\(operation) failed: \(String(cString: strerror(code)))"
        case .timedOut:
            return "timed out waiting for the agent's reply"
        case .closedWithoutReply:
            return "the agent closed the connection without a reply"
        case .replyTooLarge:
            return "the agent's reply is too large"
        }
    }
}

enum UnixSocket {
    /// Builds the address for a path, refusing one that does not fit into `sun_path`.
    static func address(path: String) throws -> sockaddr_un {
        var address = sockaddr_un()
        let bytes = Array(path.utf8)
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        guard !bytes.isEmpty, bytes.count < capacity else { throw ControlSocketError.pathTooLong(path) }
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            raw.copyBytes(from: bytes)
            raw[bytes.count] = 0
        }
        return address
    }

    static func withAddress<T>(_ address: sockaddr_un, _ body: (UnsafePointer<sockaddr>, socklen_t) -> T) -> T {
        var copy = address
        return withUnsafePointer(to: &copy) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { rebound in
                body(rebound, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
    }

    /// Longest socket timeout: one day. Larger and non-finite values are clamped to it, because
    /// converting them to an integer would trap.
    static let maximumTimeout: TimeInterval = 86_400

    static func timeoutValue(seconds: TimeInterval) -> timeval {
        let bounded = seconds.isFinite ? min(max(seconds, 0), maximumTimeout) : maximumTimeout
        let whole = floor(bounded)
        return timeval(tv_sec: Int(whole), tv_usec: Int32((bounded - whole) * 1_000_000))
    }

    static func setTimeout(_ descriptor: Int32, option: Int32, seconds: TimeInterval) {
        var value = timeoutValue(seconds: seconds)
        setsockopt(descriptor, SOL_SOCKET, option, &value, socklen_t(MemoryLayout<timeval>.size))
    }

    static func setFlag(_ descriptor: Int32, option: Int32) {
        var one: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, option, &one, socklen_t(MemoryLayout<Int32>.size))
    }

    static func writeAll(_ descriptor: Int32, _ text: String) -> Bool {
        let bytes = Array(text.utf8)
        var offset = 0
        while offset < bytes.count {
            let written = bytes.withUnsafeBytes { raw in
                write(descriptor, raw.baseAddress! + offset, bytes.count - offset)
            }
            if written < 0 {
                if errno == EINTR { continue }
                return false
            }
            offset += written
        }
        return true
    }
}

/// The agent side of the control socket: a Unix domain stream socket, owner-only, one JSON line in,
/// one JSON line out. The server only moves lines; the meaning is in `ControlRequest`.
public final class ControlSocketServer: @unchecked Sendable {
    public typealias LineHandler = @Sendable (String) async -> String

    private let path: String
    private let handler: LineHandler
    private let queue = DispatchQueue(label: "driftglass.control.accept")
    private let lock = NSLock()
    private var source: DispatchSourceRead?

    /// Seconds a connected client may stay silent before the connection is closed.
    public static let idleTimeout: TimeInterval = 30
    /// Connections that may wait to be accepted. A full queue refuses a connection with the same
    /// error as a socket nobody listens on, so the queue is generous.
    static let backlog: Int32 = 64

    public init(path: String, handler: @escaping LineHandler) {
        self.path = path
        self.handler = handler
    }

    /// Binds and starts accepting. An existing socket file is replaced, so the caller must already
    /// hold the single-instance lock.
    public func start() throws {
        let address = try UnixSocket.address(path: path)
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw ControlSocketError.system(operation: "socket", code: errno) }
        _ = fcntl(descriptor, F_SETFD, FD_CLOEXEC)
        unlink(path)
        let bound = UnixSocket.withAddress(address) { pointer, length in bind(descriptor, pointer, length) }
        guard bound == 0 else {
            let code = errno
            close(descriptor)
            throw ControlSocketError.system(operation: "bind", code: code)
        }
        // Owner only. The directory is owner-only as well, so there is no window before this call.
        guard chmod(path, 0o600) == 0 else {
            let code = errno
            close(descriptor)
            unlink(path)
            throw ControlSocketError.system(operation: "chmod", code: code)
        }
        guard listen(descriptor, Self.backlog) == 0 else {
            let code = errno
            close(descriptor)
            unlink(path)
            throw ControlSocketError.system(operation: "listen", code: code)
        }
        _ = fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL) | O_NONBLOCK)

        let readSource = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
        let handler = self.handler
        readSource.setEventHandler {
            while true {
                let connection = accept(descriptor, nil, nil)
                if connection < 0 {
                    if errno == EINTR { continue }
                    break
                }
                ControlSocketServer.adopt(connection, handler: handler)
            }
        }
        readSource.setCancelHandler {
            close(descriptor)
        }
        lock.lock()
        source = readSource
        lock.unlock()
        readSource.resume()
    }

    /// Stops accepting and removes the socket file.
    public func stop() {
        lock.lock()
        let current = source
        source = nil
        lock.unlock()
        guard let current else { return }
        current.cancel()
        unlink(path)
    }

    private static func adopt(_ connection: Int32, handler: @escaping LineHandler) {
        // Only the owner may talk to the agent, whatever the file mode says.
        var user: uid_t = 0
        var group: gid_t = 0
        guard getpeereid(connection, &user, &group) == 0, user == getuid() else {
            close(connection)
            return
        }
        _ = fcntl(connection, F_SETFD, FD_CLOEXEC)
        // The listening socket is non-blocking and the accepted one inherits that; serve blocking.
        _ = fcntl(connection, F_SETFL, fcntl(connection, F_GETFL) & ~O_NONBLOCK)
        UnixSocket.setFlag(connection, option: SO_NOSIGPIPE)
        UnixSocket.setTimeout(connection, option: SO_RCVTIMEO, seconds: idleTimeout)
        UnixSocket.setTimeout(connection, option: SO_SNDTIMEO, seconds: idleTimeout)
        let thread = Thread {
            serve(connection, handler: handler)
            close(connection)
        }
        thread.name = "driftglass.control.connection"
        thread.stackSize = 256 * 1024
        thread.start()
    }

    private final class ReplyBox: @unchecked Sendable {
        var value = ""
    }

    /// Runs the async handler from a plain thread and waits for its reply.
    private static func answer(_ line: String, handler: @escaping LineHandler) -> String {
        let box = ReplyBox()
        let done = DispatchSemaphore(value: 0)
        Task {
            box.value = await handler(line)
            done.signal()
        }
        done.wait()
        return box.value
    }

    private static func serve(_ connection: Int32, handler: @escaping LineHandler) {
        var pending = [UInt8]()
        // Bytes of `pending` already known to hold no newline: a long line (a playlist of
        // hundreds of items) is looked through once, not again after every read.
        var scanned = 0
        var buffer = [UInt8](repeating: 0, count: 65_536)
        while true {
            let count = buffer.withUnsafeMutableBytes { raw in read(connection, raw.baseAddress, raw.count) }
            if count < 0 && errno == EINTR { continue }
            if count < 0 { return }
            if count == 0 {
                // End of input. A last request without a trailing newline (`printf ... | nc -U`)
                // is still a request and gets its reply.
                let line = String(decoding: pending, as: UTF8.self)
                if !line.trimmingCharacters(in: .whitespaces).isEmpty {
                    _ = UnixSocket.writeAll(connection, answer(line, handler: handler) + "\n")
                }
                return
            }
            pending.append(contentsOf: buffer[0..<count])
            while let newline = pending[scanned...].firstIndex(of: 0x0A) {
                let line = String(decoding: pending[0..<newline], as: UTF8.self)
                pending.removeSubrange(0...newline)
                scanned = 0
                if line.trimmingCharacters(in: .whitespaces).isEmpty { continue }
                let reply = answer(line, handler: handler)
                if !UnixSocket.writeAll(connection, reply + "\n") { return }
            }
            scanned = pending.count
            if pending.count > ControlRequest.maxLineBytes {
                // The parser rejects an over-long line; answer once and hang up.
                let reply = answer(String(decoding: pending, as: UTF8.self), handler: handler)
                _ = UnixSocket.writeAll(connection, reply + "\n")
                return
            }
        }
    }
}

/// The client side: one request line out, one reply line back.
public enum ControlSocketClient {
    /// Largest accepted reply, in bytes.
    public static let maxReplyBytes = 4 << 20
    /// How often and how long apart a refused connection is tried again (0.2 s in total).
    static let refusedRetries = 5
    static let refusedRetryMicroseconds: useconds_t = 40_000

    /// Opens a connection to the agent.
    ///
    /// "Connection refused" means either that nobody listens (a socket file left by a killed agent)
    /// or that the agent's accept queue is full for a moment. A few short retries, each with a new
    /// socket, tell the two apart before the agent is reported as not running.
    static func connected(to socketPath: String) throws -> Int32 {
        let address = try UnixSocket.address(path: socketPath)
        var attempt = 0
        while true {
            let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
            guard descriptor >= 0 else { throw ControlSocketError.system(operation: "socket", code: errno) }
            _ = fcntl(descriptor, F_SETFD, FD_CLOEXEC)
            UnixSocket.setFlag(descriptor, option: SO_NOSIGPIPE)
            let result = UnixSocket.withAddress(address) { pointer, length in connect(descriptor, pointer, length) }
            if result == 0 { return descriptor }
            let code = errno
            close(descriptor)
            if code == EINTR { continue }
            if code == ECONNREFUSED, attempt < refusedRetries {
                attempt += 1
                usleep(refusedRetryMicroseconds)
                continue
            }
            if code == ENOENT || code == ECONNREFUSED || code == ENOTSOCK {
                throw ControlSocketError.notRunning(socketPath)
            }
            throw ControlSocketError.system(operation: "connect", code: code)
        }
    }

    public static func roundTrip(line: String, socketPath: String, timeout: TimeInterval) throws -> String {
        let descriptor = try connected(to: socketPath)
        defer { close(descriptor) }
        UnixSocket.setTimeout(descriptor, option: SO_RCVTIMEO, seconds: timeout)
        UnixSocket.setTimeout(descriptor, option: SO_SNDTIMEO, seconds: timeout)
        let request = line.replacingOccurrences(of: "\n", with: " ") + "\n"
        guard UnixSocket.writeAll(descriptor, request) else {
            throw ControlSocketError.system(operation: "write", code: errno)
        }
        var received = [UInt8]()
        var buffer = [UInt8](repeating: 0, count: 8192)
        while true {
            let count = buffer.withUnsafeMutableBytes { raw in read(descriptor, raw.baseAddress, raw.count) }
            if count < 0 {
                if errno == EINTR { continue }
                if errno == EAGAIN || errno == EWOULDBLOCK { throw ControlSocketError.timedOut }
                throw ControlSocketError.system(operation: "read", code: errno)
            }
            if count == 0 { throw ControlSocketError.closedWithoutReply }
            received.append(contentsOf: buffer[0..<count])
            if let newline = received.firstIndex(of: 0x0A) {
                return String(decoding: received[0..<newline], as: UTF8.self)
            }
            if received.count > maxReplyBytes { throw ControlSocketError.replyTooLarge }
        }
    }
}
