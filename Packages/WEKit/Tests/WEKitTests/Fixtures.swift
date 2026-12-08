import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import WEKit

// Everything in this file builds synthetic files from the documented layouts. No real Wallpaper
// Engine content exists on the development machine, so none is used anywhere in these tests.

/// Little-endian writer for fixtures.
struct ByteWriter {
    var data = Data()

    mutating func u32(_ value: UInt32) {
        var little = value.littleEndian
        withUnsafeBytes(of: &little) { data.append(contentsOf: $0) }
    }

    mutating func i32(_ value: Int32) { u32(UInt32(bitPattern: value)) }
    mutating func f32(_ value: Float) { u32(value.bitPattern) }
    mutating func bytes(_ value: Data) { data.append(value) }
    mutating func bytes(_ value: [UInt8]) { data.append(contentsOf: value) }

    /// Eight ASCII characters and a NUL, as the TEX stamps are stored.
    mutating func stamp(_ text: String) {
        data.append(contentsOf: Array(text.utf8))
        data.append(0)
    }

    mutating func cString(_ text: String) {
        data.append(contentsOf: Array(text.utf8))
        data.append(0)
    }

    /// int32 length and the bytes, as PKG stores strings.
    mutating func lengthPrefixed(_ text: String) {
        let raw = Array(text.utf8)
        i32(Int32(raw.count))
        data.append(contentsOf: raw)
    }
}

extension WEKitError {
    /// The case name, so tests can state which kind of error they expect.
    var kind: String {
        switch self {
        case .io: return "io"
        case .truncated: return "truncated"
        case .badMagic: return "badMagic"
        case .invalid: return "invalid"
        case .limitExceeded: return "limitExceeded"
        case .unsupported: return "unsupported"
        case .unsafePath: return "unsafePath"
        case .decodeFailed: return "decodeFailed"
        case .notFound: return "notFound"
        case .json: return "json"
        }
    }
}

/// The kind of WEKitError a closure throws; "none" when it returns, "other" for a foreign error.
func errorKind(_ body: () throws -> Void) -> String {
    do {
        try body()
        return "none"
    } catch let error as WEKitError {
        return error.kind
    } catch {
        return "other"
    }
}

/// A directory that is removed when the test ends.
final class TempDir {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("wekit-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: url) }

    func file(_ name: String) -> URL { url.appendingPathComponent(name) }

    @discardableResult
    func write(_ name: String, _ data: Data) throws -> URL {
        let target = url.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: target)
        return target
    }

    @discardableResult
    func write(_ name: String, _ text: String) throws -> URL { try write(name, Data(text.utf8)) }

    /// Relative paths of everything below the directory that is not a directory itself. Symbolic
    /// links are listed, not followed.
    func listing() -> [String] {
        let manager = FileManager.default
        guard let names = try? manager.subpathsOfDirectory(atPath: url.path) else { return [] }
        return names.filter { name in
            let attributes = try? manager.attributesOfItem(atPath: url.appendingPathComponent(name).path)
            return (attributes?[.type] as? FileAttributeType) != .typeDirectory
        }.sorted()
    }
}

/// Holds the result of `onThread`.
final class ThreadResult<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value?

    func set(_ value: Value) {
        lock.lock()
        stored = value
        lock.unlock()
    }

    func get() -> Value? {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }
}

/// Runs `body` on a thread of its own with the given stack size and waits for it. 512 KiB is what a
/// secondary thread and a dispatch queue worker get by default, far less than the 8 MiB of the main
/// thread. A stack overflow in `body` ends the test process; it cannot be caught.
func onThread<Value: Sendable>(stackSize: Int, _ body: @escaping @Sendable () -> Value) -> Value? {
    let result = ThreadResult<Value>()
    let done = DispatchSemaphore(value: 0)
    let thread = Thread {
        result.set(body())
        done.signal()
    }
    thread.stackSize = stackSize
    thread.start()
    done.wait()
    return result.get()
}

/// A deterministic generator, so that fuzz tests fail the same way every time.
struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64

    init(seed: UInt64) { state = seed &+ 0x9E37_79B9_7F4A_7C15 }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

// MARK: - PKG

struct PKGFixture {
    struct RawEntry {
        var name: [UInt8]
        var offset: UInt32
        var length: UInt32
        var nameLength: Int32?
    }

    var version = "PKGV0019"
    var entryCountOverride: Int32?
    var table: [RawEntry] = []
    var payload = Data()

    /// A well-formed package holding the given files one after another.
    init(version: String = "PKGV0019", files: [(String, Data)]) {
        self.version = version
        for (name, bytes) in files {
            table.append(RawEntry(name: Array(name.utf8), offset: UInt32(payload.count), length: UInt32(bytes.count)))
            payload.append(bytes)
        }
    }

    init() {}

    func build() -> Data {
        var writer = ByteWriter()
        writer.lengthPrefixed(version)
        writer.i32(entryCountOverride ?? Int32(table.count))
        for entry in table {
            writer.i32(entry.nameLength ?? Int32(entry.name.count))
            writer.bytes(entry.name)
            writer.u32(entry.offset)
            writer.u32(entry.length)
        }
        writer.bytes(payload)
        return writer.data
    }
}

// MARK: - TEX

struct TEXFixture {
    struct Mip {
        var width: Int32
        var height: Int32
        /// The level's bytes before compression.
        var bytes: Data
        var lz4 = false
        /// Stored instead of the result of compressing `bytes`, to plant damaged blocks.
        var storedOverride: Data?
        var decompressedSizeOverride: Int32?
        var storedSizeOverride: Int32?
        var lz4FlagOverride: Int32?
        var depth: Int32?
        /// The four fields RePKG reads before a level when the TEXB0004 integer is 1.
        var prelude: (Int32, Int32, String, Int32)?
        /// Raw bytes appended after the level (variant patch groups).
        var trailer = Data()

        init(_ width: Int32, _ height: Int32, _ bytes: Data, lz4: Bool = false) {
            self.width = width
            self.height = height
            self.bytes = bytes
            self.lz4 = lz4
        }
    }

    struct Frame {
        var image: Int32
        var time: Float
        var values: [Float]
    }

    var containerStamp = "TEXV0005"
    var infoStamp = "TEXI0001"
    var format: Int32 = 0
    var flags: UInt32 = 0
    var textureWidth: Int32 = 4
    var textureHeight: Int32 = 4
    var imageWidth: Int32 = 4
    var imageHeight: Int32 = 4
    var headerDepth: Int32?
    var unknown: UInt32 = 0
    var bodyVersion = 3
    var bodyStampOverride: String?
    var imageCountOverride: Int32?
    var freeImageFormat: Int32 = -1
    var extra: Int32 = 0
    /// Raw bytes after the TEXB0004 integer (variant records).
    var afterExtra = Data()
    var images: [[Mip]] = []
    var mipCountOverride: Int32?
    var frameStamp: String?
    var frameSize: (Int32, Int32) = (0, 0)
    var frames: [Frame] = []
    var frameCountOverride: Int32?
    var tail = Data()

    func build() throws -> Data {
        var writer = ByteWriter()
        writer.stamp(containerStamp)
        writer.stamp(infoStamp)
        writer.i32(format)
        writer.u32(flags)
        writer.i32(textureWidth)
        writer.i32(textureHeight)
        writer.i32(imageWidth)
        writer.i32(imageHeight)
        if let headerDepth { writer.i32(headerDepth) }
        writer.u32(unknown)
        writer.stamp(bodyStampOverride ?? String(format: "TEXB%04d", bodyVersion))
        writer.i32(imageCountOverride ?? Int32(images.count))
        if bodyVersion >= 3 { writer.i32(freeImageFormat) }
        if bodyVersion >= 4 {
            writer.i32(extra)
            writer.bytes(afterExtra)
        }
        for mips in images {
            writer.i32(mipCountOverride ?? Int32(mips.count))
            for mip in mips {
                if let prelude = mip.prelude {
                    writer.i32(prelude.0)
                    writer.i32(prelude.1)
                    writer.cString(prelude.2)
                    writer.i32(prelude.3)
                }
                writer.i32(mip.width)
                writer.i32(mip.height)
                if let depth = mip.depth { writer.i32(depth) }
                let stored = try mip.storedOverride ?? (mip.lz4 ? LZ4.encodeBlock(mip.bytes) : mip.bytes)
                if bodyVersion >= 2 {
                    writer.i32(mip.lz4FlagOverride ?? (mip.lz4 ? 1 : 0))
                    writer.i32(mip.decompressedSizeOverride ?? (mip.lz4 ? Int32(mip.bytes.count) : 0))
                }
                writer.i32(mip.storedSizeOverride ?? Int32(stored.count))
                writer.bytes(stored)
                writer.bytes(mip.trailer)
            }
        }
        if let frameStamp {
            writer.stamp(frameStamp)
            writer.i32(frameCountOverride ?? Int32(frames.count))
            if frameStamp == "TEXS0003" {
                writer.i32(frameSize.0)
                writer.i32(frameSize.1)
            }
            for frame in frames {
                writer.i32(frame.image)
                writer.f32(frame.time)
                for value in frame.values {
                    if frameStamp == "TEXS0001" { writer.i32(Int32(value)) } else { writer.f32(value) }
                }
            }
        }
        writer.bytes(tail)
        return writer.data
    }

    /// A plain RGBA8888 texture of one level.
    static func rgba(width: Int32, height: Int32, pixels: Data, bodyVersion: Int = 3) -> TEXFixture {
        var fixture = TEXFixture()
        fixture.bodyVersion = bodyVersion
        fixture.textureWidth = width
        fixture.textureHeight = height
        fixture.imageWidth = width
        fixture.imageHeight = height
        fixture.images = [[Mip(width, height, pixels)]]
        return fixture
    }
}

/// `width * height` RGBA pixels with a different value in every byte position that matters.
func gradientPixels(width: Int, height: Int) -> Data {
    var out = Data(capacity: width * height * 4)
    for y in 0..<height {
        for x in 0..<width {
            out.append(UInt8(truncatingIfNeeded: x * 37 + 11))
            out.append(UInt8(truncatingIfNeeded: y * 53 + 7))
            out.append(UInt8(truncatingIfNeeded: (x + y) * 29 + 3))
            out.append(255)
        }
    }
    return out
}

/// Encodes pixels as an image file with ImageIO ("public.png", "public.jpeg", "public.tiff", "com.compuserve.gif").
func encodeImage(_ image: RGBAImage, type: String, orientation: Int? = nil) throws -> Data {
    let provider = try #require(CGDataProvider(data: image.pixels as CFData))
    let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
    let cgImage = try #require(CGImage(width: image.width, height: image.height, bitsPerComponent: 8, bitsPerPixel: 32,
                                       bytesPerRow: image.width * 4, space: space,
                                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
                                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
    let output = NSMutableData()
    let destination = try #require(CGImageDestinationCreateWithData(output, type as CFString, 1, nil))
    var properties: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 1.0]
    if let orientation { properties[kCGImagePropertyOrientation] = orientation }
    CGImageDestinationAddImage(destination, cgImage, properties as CFDictionary)
    #expect(CGImageDestinationFinalize(destination))
    return output as Data
}

/// Packs bit fields least significant bit first, as BC7 blocks are laid out.
struct BitPacker {
    var bytes = [UInt8](repeating: 0, count: 16)
    var position = 0

    mutating func put(_ value: UInt32, bits: Int) {
        for bit in 0..<bits {
            if value >> UInt32(bit) & 1 == 1 { bytes[position / 8] |= UInt8(1 << (position % 8)) }
            position += 1
        }
    }
}
