import Foundation

/// A forward reader over little-endian binary data in which every read is checked against the end
/// of the data. Positions are relative to the first byte of `data`, whatever its `startIndex` is, so
/// a slice of a memory-mapped file can be read without copying it.
struct ByteReader {
    let data: Data
    let count: Int
    private(set) var position: Int = 0

    init(_ data: Data) {
        self.data = data
        self.count = data.count
    }

    var remaining: Int { count - position }
    var isAtEnd: Bool { position >= count }

    mutating func seek(to newPosition: Int, _ what: String) throws {
        guard newPosition >= 0, newPosition <= count else {
            throw WEKitError.truncated("\(what): position \(newPosition) is outside \(count) bytes")
        }
        position = newPosition
    }

    mutating func skip(_ byteCount: Int, _ what: String) throws {
        guard byteCount >= 0 else { throw WEKitError.invalid("\(what): negative length \(byteCount)") }
        guard byteCount <= remaining else {
            throw WEKitError.truncated("\(what): needs \(byteCount) bytes, \(remaining) left")
        }
        position += byteCount
    }

    mutating func readUInt8(_ what: String) throws -> UInt8 {
        guard remaining >= 1 else { throw WEKitError.truncated("\(what): needs 1 byte, 0 left") }
        let value = data[data.startIndex + position]
        position += 1
        return value
    }

    mutating func readUInt32(_ what: String) throws -> UInt32 {
        guard remaining >= 4 else { throw WEKitError.truncated("\(what): needs 4 bytes, \(remaining) left") }
        let at = position
        let raw = data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: at, as: UInt32.self) }
        position += 4
        return UInt32(littleEndian: raw)
    }

    mutating func readInt32(_ what: String) throws -> Int32 {
        Int32(bitPattern: try readUInt32(what))
    }

    mutating func readFloat32(_ what: String) throws -> Float {
        Float(bitPattern: try readUInt32(what))
    }

    /// The next `byteCount` bytes as a slice that shares storage with `data`.
    mutating func readBytes(_ byteCount: Int, _ what: String) throws -> Data {
        let range = try readRange(byteCount, what)
        return data[(data.startIndex + range.lowerBound)..<(data.startIndex + range.upperBound)]
    }

    /// Advances over `byteCount` bytes and returns their range, relative to the first byte of `data`.
    mutating func readRange(_ byteCount: Int, _ what: String) throws -> Range<Int> {
        guard byteCount >= 0 else { throw WEKitError.invalid("\(what): negative length \(byteCount)") }
        guard byteCount <= remaining else {
            throw WEKitError.truncated("\(what): needs \(byteCount) bytes, \(remaining) left")
        }
        let range = position..<(position + byteCount)
        position += byteCount
        return range
    }

    /// Bytes up to a NUL, which is consumed. Fails when no NUL comes within `maxLength` bytes.
    mutating func readCString(maxLength: Int, _ what: String) throws -> String {
        let window = min(remaining, maxLength + 1)
        let start = data.startIndex + position
        guard let terminator = data[start..<(start + window)].firstIndex(of: 0) else {
            if remaining > maxLength {
                throw WEKitError.limitExceeded("\(what): no terminator within \(maxLength) bytes")
            }
            throw WEKitError.truncated("\(what): the string has no terminator")
        }
        let text = String(decoding: data[start..<terminator], as: UTF8.self)
        position += terminator - start + 1
        return text
    }

    /// Bytes at an absolute position without moving, or nil when they are not all there.
    func peek(at offset: Int, count byteCount: Int) -> Data? {
        guard offset >= 0, byteCount >= 0, offset <= count, byteCount <= count - offset else { return nil }
        return data[(data.startIndex + offset)..<(data.startIndex + offset + byteCount)]
    }
}

extension Data {
    /// A printable form of a few bytes for error messages: ASCII as text, everything else as \xNN.
    var printableStamp: String {
        var out = ""
        for byte in self.prefix(16) {
            if byte >= 0x20 && byte < 0x7F {
                out.unicodeScalars.append(Unicode.Scalar(byte))
            } else {
                out += String(format: "\\x%02X", byte)
            }
        }
        return out.isEmpty ? "(nothing)" : out
    }

    /// The same bytes with indices that start at zero. Copies only when this value is a slice.
    var rebased: Data {
        startIndex == 0 ? self : Data(self)
    }
}

/// Reads a whole file. With `mapped` the file is memory-mapped, so nothing is copied until bytes are
/// touched.
///
/// The path may reach the file through symbolic links: the checks describe the file that is opened,
/// not the last path component. Whether a link may be followed at all (out of an item folder, for
/// example) is decided by the caller, see `SafePath.resolve`.
func readFile(_ url: URL, mapped: Bool = true, maxBytes: Int? = nil) throws -> Data {
    let path = url.path
    func failure(_ code: Int32) -> WEKitError {
        if code == ENOENT || code == ENOTDIR { return .io("no such file: \(path)") }
        return .io("cannot read \(path): \(String(cString: strerror(code)))")
    }
    func fileType(_ info: stat) -> mode_t { info.st_mode & S_IFMT }

    // Devices, pipes and sockets have no size to check and may never end, so they are refused
    // before anything is opened. `stat` follows symbolic links.
    var before = stat()
    guard stat(path, &before) == 0 else { throw failure(errno) }
    guard fileType(before) != S_IFDIR else { throw WEKitError.io("is a directory, not a file: \(path)") }
    guard fileType(before) == S_IFREG else { throw WEKitError.io("not a regular file: \(path)") }

    // The descriptor is checked again, so the size that is tested is the size of what is read even
    // if the path was replaced in between. O_NONBLOCK keeps a pipe that appeared there from blocking.
    let descriptor = open(path, O_RDONLY | O_CLOEXEC | O_NONBLOCK | O_NOCTTY)
    guard descriptor >= 0 else { throw failure(errno) }
    defer { close(descriptor) }
    var info = stat()
    guard fstat(descriptor, &info) == 0 else { throw failure(errno) }
    guard fileType(info) == S_IFREG else { throw WEKitError.io("not a regular file: \(path)") }
    let size = Int(info.st_size)
    if let maxBytes {
        guard size <= maxBytes else {
            throw WEKitError.limitExceeded("\(url.lastPathComponent) is \(size) bytes, above the limit of \(maxBytes)")
        }
    }
    guard size > 0 else { return Data() }

    if mapped, let base = mmap(nil, size, PROT_READ, MAP_PRIVATE, descriptor, 0), base != MAP_FAILED {
        return Data(bytesNoCopy: base, count: size, deallocator: .unmap)
    }
    // Not mapped, or a file system that cannot map: read the bytes.
    var bytes = Data(count: size)
    var filled = 0
    var readError: Int32 = 0
    bytes.withUnsafeMutableBytes { (buffer: UnsafeMutableRawBufferPointer) in
        guard let start = buffer.baseAddress else { return }
        while filled < size {
            let result = read(descriptor, start + filled, min(size - filled, 8 * 1024 * 1024))
            if result < 0 {
                if errno == EINTR { continue }
                readError = errno
                return
            }
            if result == 0 { return }
            filled += result
        }
    }
    guard readError == 0 else { throw failure(readError) }
    // A file that shrank while it was read gives what was there.
    if filled < size { bytes.removeSubrange(filled..<size) }
    return bytes
}
