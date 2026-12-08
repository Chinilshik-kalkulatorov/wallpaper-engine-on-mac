import Darwin
import Foundation
import Testing
@testable import AgentCore
@testable import AgentRenderers

/// A scratch directory that is removed when the test ends.
final class Scratch: Sendable {
    let url: URL

    init() throws {
        // Resolved, because /var is a symbolic link on macOS and paths are compared as real paths.
        let base = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
        url = base.appendingPathComponent("dg-web-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
    }

    @discardableResult
    func write(_ relative: String, _ contents: String) throws -> URL {
        try write(relative, Data(contents.utf8))
    }

    @discardableResult
    func write(_ relative: String, _ contents: Data) throws -> URL {
        let file = url.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try contents.write(to: file)
        return file
    }
}

/// The test wallpapers of the repository (`content/test-items`).
enum TestItems {
    static let folder: URL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()  // AgentRenderersTests
        .deletingLastPathComponent()  // Tests
        .deletingLastPathComponent()  // WallpaperAgent
        .deletingLastPathComponent()  // Packages
        .deletingLastPathComponent()  // repository
        .appendingPathComponent("content/test-items", isDirectory: true)

    static func item(_ name: String) throws -> ResolvedItem {
        let path = folder.appendingPathComponent(name, isDirectory: true).path
        guard FileManager.default.fileExists(atPath: path + "/project.json") else {
            throw TestItemMissing(description: "the test wallpaper \(path) is missing; the tests need the folder content/test-items of the repository")
        }
        return try ItemResolver.resolve(path: path).get()
    }

    struct TestItemMissing: Error, CustomStringConvertible {
        let description: String
    }
}

/// A server on 127.0.0.1 that writes down everything that reaches it: the ground truth for
/// "did a request get out of the page". It answers every request with 200 and a few bytes, and a
/// request for `/redirect/<name>` with a redirect to `/hit/<name>-followed`.
final class HitServer: @unchecked Sendable {
    private let lock = NSLock()
    private var requestLines: [String] = []
    private var connectionCount = 0
    private var descriptor: Int32 = -1
    let port: UInt16

    let address: String

    /// `address` is the IPv4 address to listen on: loopback by default, or the Mac's own LAN
    /// address (`LocalAddress.lan()`), which WebKit does not send through a proxy either.
    init(address: String = "127.0.0.1") throws {
        self.address = address
        let listening = socket(AF_INET, SOCK_STREAM, 0)
        guard listening >= 0 else { throw ServerError(description: "socket: \(String(cString: strerror(errno)))") }
        var yes: Int32 = 1
        setsockopt(listening, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        var socketAddress = sockaddr_in()
        socketAddress.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        socketAddress.sin_family = sa_family_t(AF_INET)
        socketAddress.sin_port = 0
        socketAddress.sin_addr.s_addr = inet_addr(address)
        let bound = withUnsafePointer(to: &socketAddress) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(listening, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard bound == 0, listen(listening, 128) == 0 else {
            let reason = String(cString: strerror(errno))
            close(listening)
            throw ServerError(description: "bind or listen: \(reason)")
        }
        var actual = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &actual) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(listening, $0, &length) }
        }
        port = UInt16(bigEndian: actual.sin_port)
        descriptor = listening
        Thread.detachNewThread { [self] in
            while true {
                let client = accept(listening, nil, nil)
                if client < 0 { return }
                serve(client)
            }
        }
    }

    deinit {
        stop()
    }

    struct ServerError: Error, CustomStringConvertible {
        let description: String
    }

    var base: String { "http://\(address):\(port)" }

    func stop() {
        lock.lock()
        let open = descriptor
        descriptor = -1
        lock.unlock()
        if open >= 0 {
            shutdown(open, SHUT_RDWR)
            close(open)
        }
    }

    private func serve(_ client: Int32) {
        lock.lock()
        connectionCount += 1
        lock.unlock()
        // A connection that sends nothing (a preconnect) must not hold the accept loop.
        var timeout = timeval(tv_sec: 1, tv_usec: 0)
        setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        var buffer = [UInt8](repeating: 0, count: 8192)
        let count = read(client, &buffer, buffer.count)
        var path = ""
        if count > 0 {
            let text = String(decoding: buffer[0..<count], as: UTF8.self)
            let first = text.split(separator: "\r\n", omittingEmptySubsequences: false).first.map(String.init) ?? ""
            let parts = first.split(separator: " ")
            let isRequest = parts.count >= 2 && first.contains("HTTP/")
            path = isRequest ? String(parts[1]) : ""
            lock.lock()
            requestLines.append(isRequest ? first : "(not HTTP: \(count) bytes)")
            lock.unlock()
        }
        let reply: String
        if path.hasPrefix("/redirect/") {
            let name = path.dropFirst("/redirect/".count)
            reply = "HTTP/1.1 302 Found\r\nLocation: /hit/\(name)-followed\r\nAccess-Control-Allow-Origin: *\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
        } else {
            let body = "/* driftglass hit server */"
            reply = "HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nAccess-Control-Allow-Origin: *\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
        }
        _ = reply.withCString { write(client, $0, strlen($0)) }
        close(client)
    }

    /// The request lines received so far.
    var requests: [String] {
        lock.lock()
        defer { lock.unlock() }
        return requestLines
    }

    /// Connections accepted so far, also those that sent nothing.
    var connections: Int {
        lock.lock()
        defer { lock.unlock() }
        return connectionCount
    }

    /// The names of the routes that arrived: `/hit/<name>` becomes `<name>`.
    var routes: Set<String> {
        var names: Set<String> = []
        for line in requests {
            let parts = line.split(separator: " ")
            guard parts.count >= 2 else {
                names.insert(line)
                continue
            }
            let path = String(parts[1])
            if path.hasPrefix("/hit/") {
                names.insert(String(path.dropFirst("/hit/".count)))
            } else {
                names.insert(path)
            }
        }
        return names
    }
}

/// The addresses of this Mac.
enum LocalAddress {
    /// The first IPv4 address of an interface that is up and is not loopback (the LAN address
    /// of en0 on this Mac), or nil when there is none.
    static func lan() -> String? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return nil }
        defer { freeifaddrs(list) }
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let entry = cursor {
            defer { cursor = entry.pointee.ifa_next }
            let flags = Int32(entry.pointee.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0, let address = entry.pointee.ifa_addr,
                  address.pointee.sa_family == sa_family_t(AF_INET) else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let text = String(decoding: host.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            // A link-local address is not what a page would aim at.
            if text.hasPrefix("169.254.") { continue }
            return text
        }
        return nil
    }
}

extension OptionSupport {
    /// The same support with the reaches of increment 6: `color` and its sliders, `filter` and
    /// its strength, `parallax`.
    /// `audio` and `position` are round 2 of 1.0.0 (`panX`, `panY` and `zoom` are `none` in
    /// every scaling mode but `free`).
    func with(colour: OptionReach, filter: OptionReach, parallax: OptionReach, audio: OptionReach = .none,
              position: OptionReach = .none) -> OptionSupport {
        var copy = self
        copy.setColour(colour)
        copy.setFilter(filter)
        copy.parallax = parallax
        copy.audio = audio
        copy.position = position
        return copy
    }
}
