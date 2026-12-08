import Compression
import Foundation

/// Raw LZ4 blocks (no frame header), as TEX mip levels store them, decoded by the system
/// Compression framework.
public enum LZ4 {
    /// A block cannot expand by more than this factor (a run of 255-length matches).
    static let maximumRatio = 255

    /// Expands one raw LZ4 block that must produce exactly `decodedSize` bytes.
    ///
    /// The size is checked before anything is allocated: it must be within `limit` and within what
    /// `source.count` bytes can expand to, so a small file cannot ask for a huge buffer.
    public static func decodeBlock(_ source: Data, decodedSize: Int, limit: Int) throws -> Data {
        guard decodedSize >= 0 else { throw WEKitError.invalid("LZ4: decoded size \(decodedSize)") }
        guard decodedSize <= limit else {
            throw WEKitError.limitExceeded("LZ4: a block claims \(decodedSize) bytes, limit \(limit)")
        }
        if decodedSize == 0 {
            // An empty level: one token byte at most.
            guard source.count <= 1 else { throw WEKitError.decodeFailed("LZ4: \(source.count) bytes are stored for an empty block") }
            return Data()
        }
        guard !source.isEmpty else { throw WEKitError.truncated("LZ4: no bytes stored for a block of \(decodedSize)") }
        let (ceiling, overflow) = source.count.multipliedReportingOverflow(by: maximumRatio)
        guard overflow || decodedSize <= ceiling + maximumRatio else {
            throw WEKitError.invalid("LZ4: \(source.count) stored bytes cannot expand to \(decodedSize)")
        }

        // One spare byte tells a block that would produce more than announced from one that fits.
        let capacity = decodedSize + 1
        var output = Data(count: capacity)
        let produced: Int = output.withUnsafeMutableBytes { (destination: UnsafeMutableRawBufferPointer) -> Int in
            source.withUnsafeBytes { (input: UnsafeRawBufferPointer) -> Int in
                guard let destinationBase = destination.bindMemory(to: UInt8.self).baseAddress,
                      let inputBase = input.bindMemory(to: UInt8.self).baseAddress else { return -1 }
                return compression_decode_buffer(destinationBase, capacity, inputBase, input.count, nil, COMPRESSION_LZ4_RAW)
            }
        }
        guard produced == decodedSize else {
            throw WEKitError.decodeFailed("LZ4: the block expands to \(produced > decodedSize ? "more than" : "\(max(produced, 0)) bytes instead of") the announced \(decodedSize) bytes")
        }
        output.removeSubrange(decodedSize..<capacity)
        return output
    }

    /// Compresses to one raw LZ4 block. Used to build test fixtures; the players never write TEX files.
    public static func encodeBlock(_ source: Data) throws -> Data {
        guard !source.isEmpty else { return Data([0]) }
        // The system encoder returns 0 for small inputs unless the destination has generous headroom
        // (measured: 64 spare bytes are not enough for inputs under 64 bytes).
        let capacity = source.count + source.count / 255 + 4096
        var output = Data(count: capacity)
        let produced: Int = output.withUnsafeMutableBytes { (destination: UnsafeMutableRawBufferPointer) -> Int in
            source.withUnsafeBytes { (input: UnsafeRawBufferPointer) -> Int in
                guard let destinationBase = destination.bindMemory(to: UInt8.self).baseAddress,
                      let inputBase = input.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_encode_buffer(destinationBase, capacity, inputBase, input.count, nil, COMPRESSION_LZ4_RAW)
            }
        }
        guard produced > 0 else { throw WEKitError.decodeFailed("LZ4: the block could not be compressed") }
        output.removeSubrange(produced..<capacity)
        return output
    }
}
