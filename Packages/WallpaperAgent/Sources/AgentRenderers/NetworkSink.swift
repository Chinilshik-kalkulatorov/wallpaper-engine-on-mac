import Darwin
import Foundation

/// A proxy that leads nowhere: the last part of the network block of a web wallpaper.
///
/// While the network is off, the wallpaper's web data store is told (through the public
/// `WKWebsiteDataStore.proxyConfigurations`) to send every connection through an HTTP CONNECT proxy
/// at this listener. The listener writes down which host was asked for, answers "403" and closes.
/// So whatever gets past the rule list and the Content-Security-Policy, for example the connection
/// WebKit opens for a clicked link before it asks the agent, ends here on the loopback interface
/// instead of at the host the page named, and no name is looked up in the DNS for it.
final class NetworkSink: @unchecked Sendable {
    let port: UInt16
    private let lock = NSLock()
    private var listening: Int32
    private var total = 0
    private var hosts: [String: Int] = [:]

    struct SinkError: Error, CustomStringConvertible {
        let description: String
    }

    init() throws {
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw SinkError(description: "socket: \(String(cString: strerror(errno)))") }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = 0
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard bound == 0, listen(descriptor, 64) == 0 else {
            let reason = String(cString: strerror(errno))
            close(descriptor)
            throw SinkError(description: "bind or listen on 127.0.0.1: \(reason)")
        }
        var actual = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &actual) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(descriptor, $0, &length) }
        }
        port = UInt16(bigEndian: actual.sin_port)
        listening = descriptor
        // The thread holds the sink until `stop()` closes the socket and `accept` returns.
        Thread.detachNewThread { [self] in
            while true {
                let client = accept(descriptor, nil, nil)
                if client < 0 { return }
                refuse(client)
            }
        }
    }

    func stop() {
        lock.lock()
        let descriptor = listening
        listening = -1
        lock.unlock()
        if descriptor >= 0 {
            shutdown(descriptor, SHUT_RDWR)
            close(descriptor)
        }
    }

    /// Connection attempts that ended here, by the host they were meant for.
    var counts: (total: Int, hosts: [String: Int]) {
        lock.lock()
        defer { lock.unlock() }
        return (total, hosts)
    }

    private func refuse(_ client: Int32) {
        var one: Int32 = 1
        setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        // A client that says nothing is not waited for.
        var timeout = timeval(tv_sec: 0, tv_usec: 300_000)
        setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        var buffer = [UInt8](repeating: 0, count: 1024)
        let count = read(client, &buffer, buffer.count)
        let host = count > 0 ? Self.destination(ofRequest: String(decoding: buffer[0..<count], as: UTF8.self)) : "(nothing was sent)"
        lock.lock()
        total += 1
        if hosts[host] != nil || hosts.count < 64 {
            hosts[host, default: 0] += 1
        } else {
            hosts["(other hosts)", default: 0] += 1
        }
        lock.unlock()
        let reply = "HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
        _ = reply.withCString { write(client, $0, strlen($0)) }
        close(client)
    }

    /// The host a proxy request names: `CONNECT host:port HTTP/1.1`, or `GET http://host/path HTTP/1.1`.
    static func destination(ofRequest text: String) -> String {
        let line = text.prefix { $0 != "\r" && $0 != "\n" }
        let parts = line.split(separator: " ")
        guard parts.count >= 2 else { return "(not a proxy request)" }
        var target = String(parts[1])
        if parts[0].uppercased() != "CONNECT" {
            guard let url = URL(string: target), let host = url.host else { return "(not a proxy request)" }
            return String(host.prefix(120))
        }
        // host:port, or [v6 address]:port
        if target.hasPrefix("["), let end = target.firstIndex(of: "]") {
            return String(target[target.index(after: target.startIndex)..<end].prefix(120))
        }
        if let colon = target.lastIndex(of: ":") { target = String(target[..<colon]) }
        let printable = target.unicodeScalars.allSatisfy { $0.isASCII && $0.value > 0x20 && $0.value < 0x7F }
        return printable && !target.isEmpty ? String(target.prefix(120)) : "(not a proxy request)"
    }
}
