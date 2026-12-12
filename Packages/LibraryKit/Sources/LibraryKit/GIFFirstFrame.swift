import Foundation

/// Where the first frame of a GIF ends, read from a prefix of the file (1.1.0, the Workshop's
/// speed). Many Workshop previews are animated GIFs of about a megabyte; a tile needs only the
/// first picture, which ends after a median of 30 KB (measured offline on 93 previews). The prefix up
/// to the end of frame 0 plus the trailer byte `0x3B` is a GIF of one frame that decodes to the same
/// pixels as frame 0 of the whole file.
///
/// The walker follows the block structure of GIF87a/GIF89a: the header and the logical screen
/// descriptor, the global colour table, extension blocks (each a label and sub-blocks), then the
/// first image descriptor with its local colour table, the LZW code size and the image data
/// sub-blocks. Written anew for this project from the GIF89a specification.
public enum GIFFirstFrame {
    public enum Scan: Equatable, Sendable {
        /// The data does not start with a GIF header.
        case notGIF
        /// A GIF whose first frame does not end inside the data yet.
        case needsMore
        /// Frame 0 ends at this byte offset (exclusive): the offset just behind its block terminator.
        case complete(end: Int)
        /// A GIF whose structure cannot be followed (an unknown block, a trailer before any image).
        case malformed(String)
    }

    /// The trailer byte of a GIF.
    public static let trailer: UInt8 = 0x3B

    static let headers = [Array("GIF87a".utf8), Array("GIF89a".utf8)]

    public static func isGIF(_ data: Data) -> Bool {
        guard data.count >= 6 else { return false }
        let head = Array(data.prefix(6))
        return headers.contains(head)
    }

    /// Follows the blocks of `data` as far as it goes.
    public static func scan(_ data: Data) -> Scan {
        guard data.count >= 6 else {
            // Too short to tell; a prefix of a GIF header still needs more.
            let head = Array(data)
            return headers.contains { Array($0.prefix(head.count)) == head } ? .needsMore : .notGIF
        }
        guard isGIF(data) else { return .notGIF }
        return data.withUnsafeBytes { raw -> Scan in
            let bytes = raw.bindMemory(to: UInt8.self)
            let count = bytes.count
            // Header (6) and logical screen descriptor (7).
            guard count >= 13 else { return .needsMore }
            var position = 13
            let screenFlags = bytes[10]
            if screenFlags & 0x80 != 0 { position += 3 * (2 << Int(screenFlags & 0x07)) }
            /// Skips a run of sub-blocks starting at `position`; returns the offset behind the
            /// terminating empty block, or nil when the data ends first.
            func skipSubBlocks(_ start: Int) -> Int? {
                var cursor = start
                while cursor < count {
                    let size = Int(bytes[cursor])
                    if size == 0 { return cursor + 1 }
                    cursor += size + 1
                }
                return nil
            }
            while true {
                guard position < count else { return .needsMore }
                switch bytes[position] {
                case 0x21:
                    // Extension: introducer, label, then sub-blocks.
                    guard position + 2 <= count else { return .needsMore }
                    guard let next = skipSubBlocks(position + 2) else { return .needsMore }
                    position = next
                case 0x2C:
                    // Image descriptor: 10 bytes with the introducer, then an optional local colour
                    // table, the LZW minimum code size and the image data sub-blocks.
                    guard position + 10 <= count else { return .needsMore }
                    let imageFlags = bytes[position + 9]
                    position += 10
                    if imageFlags & 0x80 != 0 { position += 3 * (2 << Int(imageFlags & 0x07)) }
                    position += 1
                    guard position <= count, let end = skipSubBlocks(position) else { return .needsMore }
                    return end <= count ? .complete(end: end) : .needsMore
                case trailer:
                    return .malformed("the GIF ends before its first image")
                default:
                    return .malformed(String(format: "unknown GIF block 0x%02X at byte %d", bytes[position], position))
                }
            }
        }
    }

    /// The first frame as a GIF of its own (the prefix plus the trailer byte), or nil while the
    /// first frame is not complete in `data` or `data` is no GIF.
    public static func cut(_ data: Data) -> Data? {
        guard case .complete(let end) = scan(data) else { return nil }
        var prefix = Data(data.prefix(end))
        prefix.append(trailer)
        return prefix
    }
}
