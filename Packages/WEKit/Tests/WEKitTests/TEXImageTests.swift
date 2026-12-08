import Foundation
import Testing
@testable import WEKit

let red: [UInt8] = [255, 0, 0, 255]
let green: [UInt8] = [0, 255, 0, 255]
let blue: [UInt8] = [0, 0, 255, 255]

/// A BC1 colour block: endpoints pure red and pure blue (RGB565), four-colour mode.
/// Row 0 is red, row 1 is blue, rows 2 and 3 alternate red and blue.
let redBlueBlock: [UInt8] = [0x00, 0xF8, 0x1F, 0x00, 0x00, 0x55, 0x44, 0x44]
/// A BC1 block that is green everywhere.
let greenBlock: [UInt8] = [0xE0, 0x07, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]

/// The start of an MP4 file: a box length and "ftypisom", then filler.
let mp4Bytes = Data([0, 0, 0, 24] + Array("ftypisom".utf8) + [0, 0, 2, 0] + Array("isomiso2".utf8) + [UInt8](repeating: 0xAB, count: 40))

@Suite struct TEXContainerTests {
    @Test(arguments: [1, 2, 3, 4])
    func parsesEveryBodyVersion(version: Int) throws {
        let top = gradientPixels(width: 4, height: 2)
        let small = gradientPixels(width: 2, height: 1)
        var fixture = TEXFixture()
        fixture.bodyVersion = version
        fixture.flags = 3
        fixture.textureWidth = 4
        fixture.textureHeight = 2
        fixture.imageWidth = 3
        fixture.imageHeight = 2
        fixture.unknown = 0xDEAD_BEEF
        fixture.images = [[.init(4, 2, top), .init(2, 1, small)]]
        let texture = try TEXImage(data: try fixture.build())

        #expect(texture.containerVersion == 5)
        #expect(texture.infoVersion == 1)
        #expect(texture.bodyVersion == version)
        #expect(texture.format == .rgba8888)
        #expect(texture.flags == [.noInterpolation, .clampUVs])
        #expect(texture.flags.names == ["noInterpolation", "clampUVs"])
        #expect(texture.textureWidth == 4)
        #expect(texture.textureHeight == 2)
        #expect(texture.imageWidth == 3)
        #expect(texture.imageHeight == 2)
        #expect(texture.unknownHeaderValue == 0xDEAD_BEEF)
        #expect(texture.depth == 1)
        #expect(texture.freeImageFormat == (version >= 3 ? -1 : nil))
        #expect(texture.texb4Extra == (version >= 4 ? 0 : nil))
        #expect(texture.texb4Reading == (version >= 4 ? .zero : .notPresent))
        #expect(texture.images.count == 1)
        #expect(texture.images[0].count == 2)
        #expect(texture.images[0][0].width == 4)
        #expect(texture.images[0][1].width == 2)
        #expect(texture.images[0][0].decompressedSize == (version >= 2 ? 0 : nil))
        #expect(texture.frameTable == nil)
        #expect(texture.trailingByteCount == 0)
        #expect(texture.issues.isEmpty)

        #expect(try texture.payload() == .pixels(.rgba8888))
        #expect(try texture.decodeRGBA().pixels == top)
        #expect(try texture.decodeRGBA(level: 1).pixels == small)
        // The preview is cut to the picture inside the padded texture.
        let preview = try texture.decodePreview()
        #expect(preview.width == 3)
        #expect(preview.height == 2)
        #expect(preview.pixel(x: 2, y: 1) == [UInt8](top[(1 * 4 + 2) * 4..<(1 * 4 + 2) * 4 + 4]))
    }

    @Test func readsFromAFileAndFromASliceOfALargerBuffer() throws {
        let pixels = gradientPixels(width: 4, height: 4)
        let bytes = try TEXFixture.rgba(width: 4, height: 4, pixels: pixels).build()
        let dir = try TempDir()
        let url = try dir.write("a.tex", bytes)
        #expect(try TEXImage(url: url).decodeRGBA().pixels == pixels)
        #expect(errorKind { _ = try TEXImage(url: dir.file("absent.tex")) } == "io")

        var outer = Data(repeating: 0x55, count: 23)
        outer.append(bytes)
        outer.append(Data(repeating: 0x55, count: 9))
        let texture = try TEXImage(data: outer[23..<(23 + bytes.count)])
        #expect(try texture.decodeRGBA().pixels == pixels)
        #expect(texture.trailingByteCount == 0)
    }

    @Test func missingLevelsAndImagesAreTypedErrors() throws {
        let texture = try TEXImage(data: try TEXFixture.rgba(width: 2, height: 2, pixels: gradientPixels(width: 2, height: 2)).build())
        #expect(errorKind { _ = try texture.decodeRGBA(image: 1) } == "notFound")
        #expect(errorKind { _ = try texture.decodeRGBA(level: 3) } == "notFound")
        #expect(errorKind { _ = try texture.decodeRGBA(image: -1) } == "notFound")
        #expect(errorKind { _ = try texture.decodeFrame(0) } == "notFound")
    }

    @Test func aTextureWithoutImagesParses() throws {
        var fixture = TEXFixture()
        fixture.images = []
        let texture = try TEXImage(data: try fixture.build())
        #expect(texture.images.isEmpty)
        #expect(texture.firstMip == nil)
        #expect(errorKind { _ = try texture.decodeRGBA() } == "notFound")
    }

    @Test func trailingBytesAreCountedNotFatal() throws {
        var fixture = TEXFixture.rgba(width: 2, height: 2, pixels: gradientPixels(width: 2, height: 2))
        fixture.tail = Data([1, 2, 3, 4, 5])
        let texture = try TEXImage(data: try fixture.build())
        #expect(texture.trailingByteCount == 5)
        #expect(texture.issues.count == 1)
    }

    @Test func formatTable() {
        #expect(TEXPixelFormat(code: 0).name == "RGBA8888")
        #expect(TEXPixelFormat(code: 4).name == "DXT5")
        #expect(TEXPixelFormat(code: 6).name == "DXT3")
        #expect(TEXPixelFormat(code: 7).name == "DXT1")
        #expect(TEXPixelFormat(code: 8).name == "RG88")
        #expect(TEXPixelFormat(code: 9).name == "R8")
        #expect(TEXPixelFormat(code: 12).name == "BC7")
        #expect(TEXPixelFormat(code: 14).name == "RGBA16161616F")
        #expect(!TEXPixelFormat(code: 14).isDecodable)
        #expect(TEXPixelFormat(code: 99).name == nil)
        #expect(TEXPixelFormat(code: 99).displayName == "unknown(99)")
        #expect(TEXPixelFormat.rgba8888.storedByteCount(width: 5, height: 3) == 60)
        #expect(TEXPixelFormat.dxt1.storedByteCount(width: 5, height: 3) == 16)
        #expect(TEXPixelFormat.dxt5.storedByteCount(width: 8, height: 8) == 64)
        #expect(TEXPixelFormat.bc7.storedByteCount(width: 1, height: 1) == 16)
        #expect(TEXPixelFormat.r8.storedByteCount(width: 3, height: 3, depth: 2) == 18)
        #expect(TEXPixelFormat.rgba8888.storedByteCount(width: Int.max / 2, height: 8) == nil)
        #expect(TEXPixelFormat(code: 14).storedByteCount(width: 4, height: 4) == nil)
    }
}

@Suite struct TEXPixelTests {
    @Test func rg88BecomesGreyWithAlphaAndR8OpaqueGrey() throws {
        var rg = TEXFixture()
        rg.format = 8
        rg.textureWidth = 2
        rg.textureHeight = 1
        rg.imageWidth = 2
        rg.imageHeight = 1
        rg.images = [[.init(2, 1, Data([10, 200, 250, 0]))]]
        let rgImage = try TEXImage(data: try rg.build()).decodeRGBA()
        #expect([UInt8](rgImage.pixels) == [10, 10, 10, 200, 250, 250, 250, 0])

        var r = rg
        r.format = 9
        r.images = [[.init(2, 1, Data([7, 130]))]]
        let rImage = try TEXImage(data: try r.build()).decodeRGBA()
        #expect([UInt8](rImage.pixels) == [7, 7, 7, 255, 130, 130, 130, 255])
    }

    /// A raw LZ4 block written by hand from the block format: four literals, a match of twenty
    /// bytes at distance four, then twelve literals. It does not come from the system encoder.
    static let handBlock: [UInt8] = [0x4F] + Array("0123".utf8) + [0x04, 0x00, 0x01] + [0xC0] + Array("ABCDEFGHIJKL".utf8)
    static let handBlockExpanded = Data(Array("012301230123012301230123ABCDEFGHIJKL".utf8))

    @Test func handWrittenLZ4BlockExpands() throws {
        #expect(try LZ4.decodeBlock(Data(Self.handBlock), decodedSize: 36, limit: 1000) == Self.handBlockExpanded)

        var fixture = TEXFixture()
        fixture.format = 9
        fixture.textureWidth = 6
        fixture.textureHeight = 6
        fixture.imageWidth = 6
        fixture.imageHeight = 6
        var mip = TEXFixture.Mip(6, 6, Self.handBlockExpanded, lz4: true)
        mip.storedOverride = Data(Self.handBlock)
        fixture.images = [[mip]]
        let texture = try TEXImage(data: try fixture.build())
        let level = try #require(texture.firstMip)
        #expect(level.isLZ4Compressed)
        #expect(level.decompressedSize == 36)
        #expect(level.storedSize == Self.handBlock.count)
        #expect(try texture.levelBytes(of: level) == Self.handBlockExpanded)
        let image = try texture.decodeRGBA()
        #expect(image.pixel(x: 0, y: 0) == [0x30, 0x30, 0x30, 255])
        #expect(image.pixel(x: 5, y: 5) == [0x4C, 0x4C, 0x4C, 255])
    }

    @Test(arguments: [2, 3, 4])
    func lz4CompressedLevelsDecode(version: Int) throws {
        // A picture with long runs, so that the block really contains matches.
        var pixels = Data()
        for y in 0..<32 {
            for x in 0..<32 { pixels.append(contentsOf: [UInt8(x / 8 * 60), UInt8(y / 8 * 60), 128, 255]) }
        }
        var fixture = TEXFixture()
        fixture.bodyVersion = version
        fixture.textureWidth = 32
        fixture.textureHeight = 32
        fixture.imageWidth = 32
        fixture.imageHeight = 32
        fixture.images = [[.init(32, 32, pixels, lz4: true), .init(1, 1, Data([1, 2, 3, 4]))]]
        let texture = try TEXImage(data: try fixture.build())
        let level = try #require(texture.firstMip)
        #expect(level.isLZ4Compressed)
        #expect(level.storedSize < pixels.count)
        #expect(level.decompressedSize == pixels.count)
        #expect(try texture.decodeRGBA().pixels == pixels)
        #expect(try texture.decodeRGBA(level: 1).pixels == Data([1, 2, 3, 4]))
    }

    static func blockTexture(format: Int32, width: Int32, height: Int32, blocks: [[UInt8]]) throws -> TEXImage {
        var fixture = TEXFixture()
        fixture.format = format
        fixture.textureWidth = width
        fixture.textureHeight = height
        fixture.imageWidth = width
        fixture.imageHeight = height
        fixture.images = [[.init(width, height, Data(blocks.flatMap { $0 }))]]
        return try TEXImage(data: try fixture.build())
    }

    @Test func dxt1BlocksDecode() throws {
        let texture = try Self.blockTexture(format: 7, width: 8, height: 8, blocks: [redBlueBlock, greenBlock, greenBlock, redBlueBlock])
        #expect(try texture.payload() == .pixels(.dxt1))
        let image = try texture.decodeRGBA()
        #expect(image.width == 8)
        #expect(image.height == 8)
        // Top-left block: row 0 red, row 1 blue, rows 2 and 3 alternating.
        for x in 0..<4 {
            #expect(image.pixel(x: x, y: 0) == red)
            #expect(image.pixel(x: x, y: 1) == blue)
            #expect(image.pixel(x: x, y: 2) == (x % 2 == 0 ? red : blue))
            #expect(image.pixel(x: x, y: 3) == (x % 2 == 0 ? red : blue))
        }
        #expect(image.pixel(x: 4, y: 0) == green)
        #expect(image.pixel(x: 7, y: 3) == green)
        #expect(image.pixel(x: 0, y: 4) == green)
        #expect(image.pixel(x: 4, y: 4) == red)
        #expect(image.pixel(x: 5, y: 5) == blue)
        #expect(image.pixel(x: 7, y: 7) == blue)
    }

    @Test func dxt1WithASizeThatIsNotAMultipleOfFour() throws {
        // 6 x 5 pixels still take 2 x 2 blocks; only the part inside the picture is kept.
        let texture = try Self.blockTexture(format: 7, width: 6, height: 5, blocks: [redBlueBlock, greenBlock, greenBlock, redBlueBlock])
        let image = try texture.decodeRGBA()
        #expect(image.width == 6)
        #expect(image.height == 5)
        #expect(image.pixels.count == 6 * 5 * 4)
        #expect(image.pixel(x: 3, y: 1) == blue)
        #expect(image.pixel(x: 5, y: 0) == green)
        #expect(image.pixel(x: 0, y: 4) == green)
        #expect(image.pixel(x: 5, y: 4) == red)
    }

    @Test func dxt1PunchThroughAlpha() throws {
        // Endpoint 0 not greater than endpoint 1 selects the three-colour mode, where index 3 is transparent.
        let block: [UInt8] = [0x1F, 0x00, 0x00, 0xF8, 0b1110_0100, 0, 0, 0]
        let image = try Self.blockTexture(format: 7, width: 4, height: 4, blocks: [block]).decodeRGBA()
        #expect(image.pixel(x: 0, y: 0) == blue)
        #expect(image.pixel(x: 1, y: 0) == red)
        #expect(image.pixel(x: 3, y: 0) == [0, 0, 0, 0])
    }

    @Test func dxt3BlocksDecode() throws {
        // Explicit 4-bit alpha per pixel: row 0 opaque, row 1 transparent, row 2 value 8, row 3 opaque.
        let alpha: [UInt8] = [0xFF, 0xFF, 0x00, 0x00, 0x88, 0x88, 0xFF, 0xFF]
        let image = try Self.blockTexture(format: 6, width: 4, height: 4, blocks: [alpha + redBlueBlock]).decodeRGBA()
        #expect(image.pixel(x: 0, y: 0) == [255, 0, 0, 255])
        #expect(image.pixel(x: 2, y: 1) == [0, 0, 255, 0])
        #expect(image.pixel(x: 0, y: 2) == [255, 0, 0, 136])
        #expect(image.pixel(x: 1, y: 3) == [0, 0, 255, 255])
    }

    @Test func dxt5BlocksDecode() throws {
        // Interpolated alpha: endpoints 255 and 0; the first pixel takes endpoint 1, all others endpoint 0.
        let alpha: [UInt8] = [255, 0, 0x01, 0, 0, 0, 0, 0]
        let image = try Self.blockTexture(format: 4, width: 4, height: 4, blocks: [alpha + redBlueBlock]).decodeRGBA()
        #expect(image.pixel(x: 0, y: 0) == [255, 0, 0, 0])
        #expect(image.pixel(x: 1, y: 0) == [255, 0, 0, 255])
        #expect(image.pixel(x: 0, y: 1) == [0, 0, 255, 255])
        #expect(image.pixel(x: 3, y: 3) == [0, 0, 255, 255])
    }

    @Test func bc7BlocksDecode() throws {
        // Mode 6: one subset, 7-bit endpoints with a shared low bit each, 4-bit indices. With every
        // index zero each pixel is endpoint 0: R = 127<<1|1, G = 64<<1|1, B = 0<<1|1, A = 127<<1|1.
        var bits = BitPacker()
        bits.put(1 << 6, bits: 7)       // mode 6
        bits.put(127, bits: 7)          // R0
        bits.put(0, bits: 7)            // R1
        bits.put(64, bits: 7)           // G0
        bits.put(0, bits: 7)            // G1
        bits.put(0, bits: 7)            // B0
        bits.put(0, bits: 7)            // B1
        bits.put(127, bits: 7)          // A0
        bits.put(0, bits: 7)            // A1
        bits.put(1, bits: 1)            // P0
        bits.put(0, bits: 1)            // P1
        #expect(bits.position == 65)
        let texture = try Self.blockTexture(format: 12, width: 4, height: 4, blocks: [bits.bytes])
        #expect(try texture.payload() == .pixels(.bc7))
        let image = try texture.decodeRGBA()
        for y in 0..<4 {
            for x in 0..<4 { #expect(image.pixel(x: x, y: y) == [255, 129, 1, 255]) }
        }
    }

    @Test func blockDataThatIsTooShortIsATypedError() throws {
        let texture = try Self.blockTexture(format: 7, width: 8, height: 8, blocks: [redBlueBlock, greenBlock])
        #expect(errorKind { _ = try texture.decodeRGBA() } == "truncated")
        let raw = try TEXImage(data: try TEXFixture.rgba(width: 4, height: 4, pixels: Data(repeating: 1, count: 10)).build())
        #expect(errorKind { _ = try raw.decodeRGBA() } == "truncated")
    }

    @Test func arbitraryBlockBytesNeverCrashTheDecoders() throws {
        var generator = SeededGenerator(seed: 7)
        for format: Int32 in [7, 6, 4, 12] {
            let blockBytes = format == 7 ? 8 : 16
            for _ in 0..<400 {
                let block = (0..<blockBytes * 4).map { _ in UInt8.random(in: 0...255, using: &generator) }
                let image = try Self.blockTexture(format: format, width: 7, height: 6, blocks: [block]).decodeRGBA()
                #expect(image.pixels.count == 7 * 6 * 4)
            }
        }
    }

    @Test func formatsThatAreNotDecodableSaySo() throws {
        var fixture = TEXFixture.rgba(width: 2, height: 2, pixels: Data(repeating: 0, count: 64))
        fixture.format = 14
        let texture = try TEXImage(data: try fixture.build())
        #expect(texture.format.name == "RGBA16161616F")
        #expect(texture.images[0][0].storedSize == 64)
        #expect(errorKind { _ = try texture.decodeRGBA() } == "unsupported")

        fixture.format = 99
        let unknown = try TEXImage(data: try fixture.build())
        #expect(unknown.issues.contains { $0.contains("99") })
        #expect(errorKind { _ = try unknown.decodeRGBA() } == "unsupported")
    }

    @Test func volumeTexturesAreReadWhereTheStampConfirmsThem() throws {
        var fixture = TEXFixture()
        fixture.format = 9
        fixture.flags = 64
        fixture.headerDepth = 2
        fixture.textureWidth = 2
        fixture.textureHeight = 2
        fixture.imageWidth = 2
        fixture.imageHeight = 2
        var mip = TEXFixture.Mip(2, 2, Data([1, 2, 3, 4, 5, 6, 7, 8]))
        mip.depth = 2
        fixture.images = [[mip]]
        let texture = try TEXImage(data: try fixture.build())
        #expect(texture.depth == 2)
        #expect(texture.isVolume)
        #expect(texture.images[0][0].depth == 2)
        let image = try texture.decodeRGBA()
        // The slices are stacked from top to bottom.
        #expect(image.width == 2)
        #expect(image.height == 4)
        #expect(image.pixel(x: 1, y: 3) == [8, 8, 8, 255])

        // The flag alone, without a slice count in the header, is read as an ordinary texture.
        var plain = TEXFixture.rgba(width: 2, height: 2, pixels: gradientPixels(width: 2, height: 2))
        plain.flags = 64
        let flat = try TEXImage(data: try plain.build())
        #expect(flat.depth == 1)
        #expect(!flat.issues.isEmpty)
        #expect(try flat.decodeRGBA().pixels == gradientPixels(width: 2, height: 2))
    }
}

@Suite struct TEXEmbeddedFileTests {
    static func pixelsWithAlpha() throws -> RGBAImage {
        var pixels = gradientPixels(width: 5, height: 3)
        // Straight alpha values that a premultiplying path would not return unchanged.
        pixels[3] = 128
        pixels[7] = 1
        pixels[11] = 0
        pixels[8] = 0
        pixels[9] = 0
        pixels[10] = 0
        return try RGBAImage(width: 5, height: 3, pixels: pixels)
    }

    static func embedded(_ file: Data, declared: Int32, width: Int32, height: Int32, lz4: Bool = false, version: Int = 3) throws -> TEXImage {
        var fixture = TEXFixture()
        fixture.bodyVersion = version
        fixture.freeImageFormat = declared
        fixture.textureWidth = width
        fixture.textureHeight = height
        fixture.imageWidth = width
        fixture.imageHeight = height
        fixture.images = [[.init(width, height, file, lz4: lz4)]]
        return try TEXImage(data: try fixture.build())
    }

    @Test func rgbaImageChecksItsSize() throws {
        #expect(errorKind { _ = try RGBAImage(width: 2, height: 2, pixels: Data(count: 15)) } == "invalid")
        #expect(errorKind { _ = try RGBAImage(width: 0, height: 2, pixels: Data()) } == "invalid")
        #expect(errorKind { _ = try RGBAImage(width: Int.max, height: Int.max, pixels: Data(count: 4)) } == "invalid")
        let image = try RGBAImage(width: 3, height: 2, pixels: gradientPixels(width: 3, height: 2))
        #expect(image.pixel(x: 3, y: 0) == nil)
        #expect(image.pixel(x: 0, y: -1) == nil)
        #expect(try image.cropped(width: 10, height: 10) == image)
        let corner = try image.cropped(width: 2, height: 1)
        #expect(corner.width == 2)
        #expect(corner.height == 1)
        #expect(corner.pixel(x: 1, y: 0) == image.pixel(x: 1, y: 0))
    }

    @Test func pngExportRoundTripsStraightAlpha() throws {
        let source = try Self.pixelsWithAlpha()
        let png = try source.pngData()
        #expect(png.prefix(8) == Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]))
        let back = try TEXImage.decodeImageFile(png, byteLimit: 1 << 20)
        #expect(back == source)
    }

    @Test(arguments: [3, 4])
    func embeddedPNGDecodes(version: Int) throws {
        let source = try Self.pixelsWithAlpha()
        let texture = try Self.embedded(try source.pngData(), declared: 13, width: 5, height: 3, version: version)
        #expect(texture.freeImageFormat == 13)
        #expect(try texture.payload() == .imageFile(.png))
        #expect(try texture.payloadWithoutExpanding() == .imageFile(.png))
        #expect(try texture.decodeRGBA() == source)
    }

    @Test func embeddedPNGInsideLZ4Decodes() throws {
        let source = try Self.pixelsWithAlpha()
        let texture = try Self.embedded(try source.pngData(), declared: 13, width: 5, height: 3, lz4: true)
        #expect(try #require(texture.firstMip).isLZ4Compressed)
        #expect(try texture.payload() == .imageFile(.png))
        #expect(try texture.decodeRGBA() == source)
    }

    @Test func aPictureBehindADeclarationOfRawPixelsIsFoundByItsFirstBytes() throws {
        // Newer files declare -1 (raw pixels) and still hold a PNG or JPEG.
        let source = try Self.pixelsWithAlpha()
        let texture = try Self.embedded(try source.pngData(), declared: -1, width: 5, height: 3)
        #expect(try texture.payload() == .imageFile(.png))
        #expect(try texture.decodeRGBA() == source)

        let compressed = try Self.embedded(try source.pngData(), declared: -1, width: 5, height: 3, lz4: true)
        #expect(try compressed.payloadWithoutExpanding() == nil)
        #expect(try compressed.payload() == .imageFile(.png))
        #expect(try compressed.decodeRGBA() == source)
    }

    @Test func rawPixelsThatLookLikeAFileStayPixels() throws {
        // Exactly width x height x 4 bytes are pixels even when they begin like a JPEG.
        var pixels = Data([0xFF, 0xD8, 0xFF, 0xE0])
        pixels.append(Data(repeating: 9, count: 12))
        let texture = try TEXImage(data: try TEXFixture.rgba(width: 2, height: 2, pixels: pixels).build())
        #expect(try texture.payload() == .pixels(.rgba8888))
        #expect(try texture.decodeRGBA().pixels == pixels)
    }

    @Test func embeddedJPEGDecodes() throws {
        let flat = try RGBAImage(width: 16, height: 16, pixels: Data((0..<256).flatMap { _ in [UInt8(200), 60, 30, 255] }))
        let jpeg = try encodeImage(flat, type: "public.jpeg")
        let texture = try Self.embedded(jpeg, declared: 2, width: 16, height: 16)
        #expect(try texture.payload() == .imageFile(.jpeg))
        let image = try texture.decodeRGBA()
        #expect(image.width == 16)
        #expect(image.height == 16)
        let pixel = try #require(image.pixel(x: 8, y: 8))
        // JPEG is lossy: the colour comes back close, not exact.
        #expect(abs(Int(pixel[0]) - 200) <= 6)
        #expect(abs(Int(pixel[1]) - 60) <= 6)
        #expect(abs(Int(pixel[2]) - 30) <= 6)
        #expect(pixel[3] == 255)
    }

    @Test(arguments: [("com.compuserve.gif", Int32(25), TEXImage.ImageFileType.gif), ("com.microsoft.bmp", Int32(0), TEXImage.ImageFileType.bmp)])
    func embeddedGIFAndBMPDecode(type: String, declared: Int32, expected: TEXImage.ImageFileType) throws {
        // Four flat colours, which both formats store without loss.
        var pixels = Data()
        for y in 0..<4 {
            for x in 0..<4 { pixels.append(contentsOf: (x < 2) == (y < 2) ? [255, 0, 0, 255] : [0, 0, 255, 255]) }
        }
        let source = try RGBAImage(width: 4, height: 4, pixels: pixels)
        let texture = try Self.embedded(try encodeImage(source, type: type), declared: declared, width: 4, height: 4)
        #expect(try texture.payload() == .imageFile(expected))
        let image = try texture.decodeRGBA()
        #expect(image.width == 4)
        #expect(image.height == 4)
        #expect(image.pixel(x: 0, y: 0) == red)
        #expect(image.pixel(x: 3, y: 0) == blue)
        #expect(image.pixel(x: 0, y: 3) == blue)
        #expect(image.pixel(x: 3, y: 3) == red)
    }

    @Test func orientationOfAnEmbeddedPictureIsApplied() throws {
        // A 3 x 2 picture stored with orientation 6 ("rotate 90 degrees clockwise to view") is 2 x 3 upright.
        let stored = try RGBAImage(width: 3, height: 2, pixels: gradientPixels(width: 3, height: 2))
        let tiff = try encodeImage(stored, type: "public.tiff", orientation: 6)
        let texture = try Self.embedded(tiff, declared: 18, width: 3, height: 2)
        #expect(try texture.payload() == .imageFile(.tiff))
        let image = try texture.decodeRGBA()
        #expect(image.width == 2)
        #expect(image.height == 3)
        // Upright (x, y) comes from stored (y, storedHeight - 1 - x).
        #expect(image.pixel(x: 0, y: 0) == stored.pixel(x: 0, y: 1))
        #expect(image.pixel(x: 1, y: 0) == stored.pixel(x: 0, y: 0))
        #expect(image.pixel(x: 0, y: 2) == stored.pixel(x: 2, y: 1))
        #expect(image.pixel(x: 1, y: 2) == stored.pixel(x: 2, y: 0))
    }

    @Test(arguments: 2...8)
    func everyOrientationMapsCornersCorrectly(orientation: Int) throws {
        // Corners of a 3 x 2 picture: A top-left, B top-right, C bottom-left, D bottom-right.
        let stored = try RGBAImage(width: 3, height: 2, pixels: gradientPixels(width: 3, height: 2))
        let a = try #require(stored.pixel(x: 0, y: 0))
        let b = try #require(stored.pixel(x: 2, y: 0))
        let c = try #require(stored.pixel(x: 0, y: 1))
        let d = try #require(stored.pixel(x: 2, y: 1))
        let upright = try TEXImage.oriented(stored, orientation: orientation)
        // Where the stored corners must appear, as (top-left, top-right, bottom-left, bottom-right).
        let expected: [Int: [[UInt8]]] = [
            2: [b, a, d, c], 3: [d, c, b, a], 4: [c, d, a, b], 5: [a, c, b, d],
            6: [c, a, d, b], 7: [d, b, c, a], 8: [b, d, a, c],
        ]
        let w = upright.width
        let h = upright.height
        #expect(w == (orientation >= 5 ? 2 : 3))
        #expect(h == (orientation >= 5 ? 3 : 2))
        let found = [upright.pixel(x: 0, y: 0), upright.pixel(x: w - 1, y: 0), upright.pixel(x: 0, y: h - 1), upright.pixel(x: w - 1, y: h - 1)].compactMap { $0 }
        #expect(found == expected[orientation] ?? [])
    }

    @Test func aDeclaredPictureThatIsNotOneIsATypedError() throws {
        let texture = try Self.embedded(Data(repeating: 0x42, count: 100), declared: 13, width: 4, height: 4)
        #expect(try texture.payload() == .imageFile(.other))
        #expect(errorKind { _ = try texture.decodeRGBA() } == "decodeFailed")

        // A PNG cut in half.
        let png = try Self.pixelsWithAlpha().pngData()
        let cut = try Self.embedded(Data(png.prefix(png.count / 2)), declared: 13, width: 5, height: 3)
        #expect(errorKind { _ = try cut.decodeRGBA() } == "decodeFailed")
    }

    @Test func anEmbeddedPictureAboveTheByteLimitIsRefused() throws {
        let big = try RGBAImage(width: 64, height: 64, pixels: Data(repeating: 200, count: 64 * 64 * 4))
        let texture = try Self.embedded(try big.pngData(), declared: 13, width: 64, height: 64)
        var options = TEXImage.DecodeOptions()
        options.byteLimit = 1000
        #expect(errorKind { _ = try texture.decodeRGBA(options: options) } == "limitExceeded")
    }

    @Test func videoByFlagAndByFirstBytes() throws {
        // TEXB0003 with the video flag.
        var flagged = TEXFixture()
        flagged.flags = 32
        flagged.textureWidth = 1920
        flagged.textureHeight = 1080
        flagged.imageWidth = 1920
        flagged.imageHeight = 1080
        flagged.images = [[.init(1920, 1080, mp4Bytes)]]
        let texture = try TEXImage(data: try flagged.build())
        #expect(texture.flags.contains(.videoTexture))
        #expect(try texture.payload() == .video(.mp4))
        let level = try #require(texture.firstMip)
        #expect(try Data(texture.levelBytes(of: level)) == mp4Bytes)
        // The range points at the file inside the container, so a player can stream it from there.
        #expect(Data(texture.data[texture.data.startIndex + level.payloadRange.lowerBound..<texture.data.startIndex + level.payloadRange.upperBound]) == mp4Bytes)
        #expect(errorKind { _ = try texture.decodeRGBA() } == "unsupported")
        #expect(errorKind { _ = try texture.decodePreview() } == "unsupported")

        // No flag at all: the first bytes decide.
        var sniffed = flagged
        sniffed.flags = 0
        #expect(try TEXImage(data: try sniffed.build()).payload() == .video(.mp4))

        // Matroska and WebM start with the EBML magic.
        var matroska = sniffed
        matroska.images = [[.init(640, 360, Data([0x1A, 0x45, 0xDF, 0xA3] + [UInt8](repeating: 0, count: 60)))]]
        #expect(try TEXImage(data: try matroska.build()).payload() == .video(.matroska))

        // The flag with bytes that are neither.
        var odd = flagged
        odd.images = [[.init(16, 16, Data(repeating: 0x33, count: 50))]]
        #expect(try TEXImage(data: try odd.build()).payload() == .video(.unknown))
    }
}

@Suite struct TEXB4Tests {
    /// TEXB0004 with the extra integer 1, laid out as RePKG reads it: 1, 2, a JSON string and 1 before the level.
    static func mp4Fixture() -> TEXFixture {
        var fixture = TEXFixture()
        fixture.bodyVersion = 4
        fixture.extra = 1
        fixture.textureWidth = 1280
        fixture.textureHeight = 720
        fixture.imageWidth = 1280
        fixture.imageHeight = 720
        var mip = TEXFixture.Mip(1280, 720, mp4Bytes)
        mip.prelude = (1, 2, #"{"condition":"v"}"#, 1)
        fixture.images = [[mip]]
        return fixture
    }

    @Test func value1IsReadAsTheMP4FlagWithAPreludeBeforeTheLevel() throws {
        let texture = try TEXImage(data: try Self.mp4Fixture().build())
        #expect(texture.texb4Extra == 1)
        #expect(texture.texb4Reading == .mp4Flag)
        let level = try #require(texture.firstMip)
        #expect(level.prelude == TEXImage.LevelPrelude(first: 1, second: 2, json: #"{"condition":"v"}"#, third: 1))
        #expect(level.width == 1280)
        #expect(level.height == 720)
        #expect(try Data(texture.levelBytes(of: level)) == mp4Bytes)
        #expect(try texture.payload() == .video(.mp4))
        #expect(texture.trailingByteCount == 0)
        #expect(texture.issues.isEmpty)
    }

    @Test func theSameBytesFitTheVariantReadingWithOneRecord() throws {
        // The two readings meet here: RePKG's level count is the record id, its three prelude
        // fields are the record's key, flags and condition, and its last integer is the level count.
        var fixture = Self.mp4Fixture()
        var groups = ByteWriter()
        groups.u32(0)
        fixture.tail = groups.data
        let bytes = try fixture.build()

        let majority = try TEXImage(data: bytes)
        #expect(majority.texb4Reading == .mp4Flag)
        #expect(majority.trailingByteCount == 4)

        var options = TEXImage.ParseOptions()
        options.texb4 = .variantRecords
        let variant = try TEXImage(data: bytes, options: options)
        #expect(variant.texb4Reading == .variantRecords)
        #expect(variant.variants == [TEXImage.VariantRecord(id: 1, key: 1, flags: 2, json: #"{"condition":"v"}"#)])
        #expect(variant.trailingByteCount == 0)
        #expect(variant.images[0][0].payloadRange == majority.images[0][0].payloadRange)
    }

    @Test func otherValuesAreIgnoredAndTheLevelsReadAsInTEXB0003() throws {
        let pixels = gradientPixels(width: 4, height: 4)
        var fixture = TEXFixture.rgba(width: 4, height: 4, pixels: pixels, bodyVersion: 4)
        fixture.extra = 7
        let texture = try TEXImage(data: try fixture.build())
        #expect(texture.texb4Extra == 7)
        #expect(texture.texb4Reading == .ignoredValue)
        #expect(try texture.decodeRGBA().pixels == pixels)
    }

    /// A file laid out as the variant-record reading describes: two records after the count, and
    /// one patch group after every level.
    static func variantFixture(pixels: Data) -> TEXFixture {
        var fixture = TEXFixture.rgba(width: 4, height: 4, pixels: pixels, bodyVersion: 4)
        fixture.extra = 2
        var records = ByteWriter()
        for (id, key, json) in [(Int32(1), Int32(10), #"{"condition":"night"}"#), (Int32(2), Int32(11), #"{"condition":{"name":"mode","condition":"b"}}"#)] {
            records.i32(id)
            records.i32(key)
            records.u32(0)
            records.cString(json)
        }
        fixture.afterExtra = records.data
        var patches = ByteWriter()
        patches.u32(1)              // groups
        patches.u32(1)              // patches in the group
        patches.i32(0)              // a field the reference does not use
        patches.i32(10)             // patch id
        patches.i32(1)              // x
        patches.i32(1)              // y
        patches.i32(2)              // width
        patches.i32(1)              // height
        patches.i32(0)              // format
        patches.i32(8)              // byte count
        patches.bytes([UInt8](repeating: 0x77, count: 8))
        var first = TEXFixture.Mip(4, 4, pixels)
        first.trailer = patches.data
        var second = TEXFixture.Mip(2, 2, Data(repeating: 5, count: 16))
        second.trailer = patches.data
        fixture.images = [[first, second]]
        return fixture
    }

    @Test func aFileThatOnlyFitsTheVariantReadingFallsBackToIt() throws {
        let pixels = gradientPixels(width: 4, height: 4)
        let bytes = try Self.variantFixture(pixels: pixels).build()
        let texture = try TEXImage(data: bytes)
        #expect(texture.texb4Extra == 2)
        #expect(texture.texb4Reading == .variantRecords)
        #expect(texture.variants.map(\.id) == [1, 2])
        #expect(texture.variants.map(\.key) == [10, 11])
        #expect(texture.images[0].count == 2)
        #expect(texture.images[0][0].patches.count == 1)
        #expect(texture.images[0][0].patches[0].id == 10)
        #expect(texture.images[0][0].patches[0].payloadRange.count == 8)
        #expect(texture.trailingByteCount == 0)
        #expect(texture.issues.contains { $0.contains("variant records") })
        // Patches are listed, not applied: the level decodes to its own pixels.
        #expect(try texture.decodeRGBA().pixels == pixels)
        #expect(try texture.decodeRGBA(level: 1).pixels == Data(repeating: 5, count: 16))

        // Forcing the majority reading shows why the fallback exists.
        var options = TEXImage.ParseOptions()
        options.texb4 = .majority
        #expect(errorKind { _ = try TEXImage(data: bytes, options: options) } != "none")
    }

    @Test func aPlainLayoutBehindTheValue1IsStillRead() throws {
        // The third reading in the references: the integer is a reserved value and nothing else changes.
        let pixels = gradientPixels(width: 4, height: 4)
        var fixture = TEXFixture.rgba(width: 4, height: 4, pixels: pixels, bodyVersion: 4)
        fixture.extra = 1
        let bytes = try fixture.build()
        let texture = try TEXImage(data: bytes)
        #expect(texture.texb4Extra == 1)
        #expect(texture.texb4Reading == .ignoredValue)
        #expect(texture.issues.contains { $0.contains("plain TEXB0003 layout") })
        #expect(texture.trailingByteCount == 0)
        #expect(try texture.payload() == .pixels(.rgba8888))
        #expect(try texture.decodeRGBA().pixels == pixels)

        var options = TEXImage.ParseOptions()
        options.texb4 = .majority
        #expect(errorKind { _ = try TEXImage(data: bytes, options: options) } != "none")
    }

    @Test func whenNeitherReadingFitsTheMajorityErrorIsReported() throws {
        var fixture = TEXFixture.rgba(width: 4, height: 4, pixels: gradientPixels(width: 4, height: 4), bodyVersion: 4)
        fixture.extra = 3
        fixture.images[0][0].storedSizeOverride = 1_000_000
        #expect(errorKind { _ = try TEXImage(data: try fixture.build()) } == "truncated")
    }
}

@Suite struct TEXSpriteTests {
    /// An 8 x 4 sheet: the left half is one frame, the right half another.
    static func sheet() -> Data { gradientPixels(width: 8, height: 4) }

    static func fixture(stamp: String, frames: [TEXFixture.Frame]) -> TEXFixture {
        var fixture = TEXFixture.rgba(width: 8, height: 4, pixels: sheet())
        fixture.flags = 4
        fixture.imageWidth = 4
        fixture.imageHeight = 4
        fixture.frameStamp = stamp
        fixture.frameSize = (4, 4)
        fixture.frames = frames
        return fixture
    }

    static let twoFrames = [
        TEXFixture.Frame(image: 0, time: 0.25, values: [0, 0, 4, 0, 0, 4]),
        TEXFixture.Frame(image: 0, time: 0.5, values: [4, 0, 4, 0, 0, 4]),
    ]

    @Test(arguments: ["TEXS0001", "TEXS0002", "TEXS0003"])
    func frameTablesOfEveryVersion(stamp: String) throws {
        let texture = try TEXImage(data: try Self.fixture(stamp: stamp, frames: Self.twoFrames).build())
        #expect(texture.isSprite)
        let table = try #require(texture.frameTable)
        #expect(table.version == Int(String(stamp.suffix(1))))
        #expect(table.width == (stamp == "TEXS0003" ? 4 : nil))
        #expect(table.height == (stamp == "TEXS0003" ? 4 : nil))
        #expect(table.frames.count == 2)
        #expect(table.frames[1] == TEXImage.Frame(imageIndex: 0, frameTime: 0.5, x: 4, y: 0, width: 4, widthY: 0, heightX: 0, height: 4))
        #expect(table.duration == 0.75)
        #expect(texture.trailingByteCount == 0)

        let sheet = try RGBAImage(width: 8, height: 4, pixels: Self.sheet())
        let second = try texture.decodeFrame(1)
        #expect(second.width == 4)
        #expect(second.height == 4)
        for y in 0..<4 {
            for x in 0..<4 { #expect(second.pixel(x: x, y: y) == sheet.pixel(x: x + 4, y: y)) }
        }
        // A sprite sheet is exported whole, not cut to the size of one frame.
        #expect(try texture.decodePreview().width == 8)
        #expect(errorKind { _ = try texture.decodeFrame(2) } == "notFound")
    }

    @Test func rotatedAndMirroredFramesComeOutUpright() throws {
        let frames = [
            // Stored turned: the frame's horizontal edge runs down the sheet, its vertical edge to the right.
            TEXFixture.Frame(image: 0, time: 0.1, values: [4, 0, 0, 4, 4, 0]),
            // Stored mirrored: the horizontal edge runs to the left from x = 8.
            TEXFixture.Frame(image: 0, time: 0.1, values: [8, 0, -4, 0, 0, 4]),
            // A frame that leaves the sheet stays transparent outside it.
            TEXFixture.Frame(image: 0, time: 0.1, values: [6, 0, 4, 0, 0, 4]),
        ]
        let texture = try TEXImage(data: try Self.fixture(stamp: "TEXS0003", frames: frames).build())
        let sheet = try RGBAImage(width: 8, height: 4, pixels: Self.sheet())

        let turned = try texture.decodeFrame(0)
        let mirrored = try texture.decodeFrame(1)
        let outside = try texture.decodeFrame(2)
        for v in 0..<4 {
            for u in 0..<4 {
                #expect(turned.pixel(x: u, y: v) == sheet.pixel(x: 4 + v, y: u))
                #expect(mirrored.pixel(x: u, y: v) == sheet.pixel(x: 7 - u, y: v))
            }
        }
        #expect(outside.pixel(x: 1, y: 2) == sheet.pixel(x: 7, y: 2))
        #expect(outside.pixel(x: 2, y: 2) == [0, 0, 0, 0])
    }

    @Test func oneImagePerFrameAsInOldGIFTextures() throws {
        var fixture = TEXFixture()
        fixture.flags = 4
        fixture.bodyVersion = 2
        fixture.frameStamp = "TEXS0002"
        let first = Data(repeating: 10, count: 64)
        let second = Data(repeating: 20, count: 64)
        fixture.images = [[.init(4, 4, first)], [.init(4, 4, second)]]
        fixture.frames = [
            .init(image: 0, time: 0.1, values: [0, 0, 4, 0, 0, 4]),
            .init(image: 1, time: 0.1, values: [0, 0, 4, 0, 0, 4]),
            .init(image: 5, time: 0.1, values: [0, 0, 4, 0, 0, 4]),
        ]
        let texture = try TEXImage(data: try fixture.build())
        #expect(texture.images.count == 2)
        #expect(try texture.decodeFrame(0).pixels == first)
        #expect(try texture.decodeFrame(1).pixels == second)
        // A frame that names an image the texture does not have is noted and fails only when asked for.
        #expect(texture.issues.contains { $0.contains("names an image") })
        #expect(errorKind { _ = try texture.decodeFrame(2) } == "notFound")
    }

    @Test func malformedFrameTablesAreTypedErrors() throws {
        func kind(_ change: (inout TEXFixture) -> Void) throws -> String {
            var fixture = Self.fixture(stamp: "TEXS0003", frames: Self.twoFrames)
            change(&fixture)
            let bytes = try fixture.build()
            return errorKind { _ = try TEXImage(data: bytes) }
        }
        #expect(try kind { _ in } == "none")
        #expect(try kind { $0.frameStamp = nil } == "truncated")
        #expect(try kind { $0.frameStamp = nil; $0.tail = Data(repeating: 0x41, count: 40) } == "badMagic")
        #expect(try kind { $0.frameStamp = "TEXS0009" } == "unsupported")
        #expect(try kind { $0.frameStamp = "TEXS000A" } == "badMagic")
        #expect(try kind { $0.frameCountOverride = -1 } == "invalid")
        #expect(try kind { $0.frameCountOverride = 3 } == "truncated")
        #expect(try kind { $0.frameCountOverride = 2_000_000_000 } == "limitExceeded")
        #expect(try kind { $0.frameSize = (-1, 4) } == "invalid")
        #expect(try kind { $0.frames[0].image = -1 } == "invalid")
        #expect(try kind { $0.frames[0].time = .nan } == "invalid")
        #expect(try kind { $0.frames[1].values[2] = .infinity } == "invalid")
    }

    @Test func aFrameWithAnImpossibleSizeIsATypedError() throws {
        let frames = [
            TEXFixture.Frame(image: 0, time: 0.1, values: [0, 0, 0, 0, 0, 0]),
            TEXFixture.Frame(image: 0, time: 0.1, values: [0, 0, 1.0e9, 0, 0, 4]),
        ]
        let texture = try TEXImage(data: try Self.fixture(stamp: "TEXS0003", frames: frames).build())
        #expect(errorKind { _ = try texture.decodeFrame(0) } == "invalid")
        #expect(errorKind { _ = try texture.decodeFrame(1) } == "invalid")
    }
}

@Suite struct TEXHostileInputTests {
    static func base() -> TEXFixture {
        TEXFixture.rgba(width: 4, height: 4, pixels: gradientPixels(width: 4, height: 4))
    }

    static func parseKind(_ change: (inout TEXFixture) -> Void) throws -> String {
        var fixture = base()
        change(&fixture)
        let bytes = try fixture.build()
        return errorKind { _ = try TEXImage(data: bytes) }
    }

    @Test func stampsAreChecked() throws {
        #expect(try Self.parseKind { _ in } == "none")
        #expect(try Self.parseKind { $0.containerStamp = "TEXV0006" } == "unsupported")
        #expect(try Self.parseKind { $0.containerStamp = "TEXV0001" } == "unsupported")
        #expect(try Self.parseKind { $0.containerStamp = "XEXV0005" } == "badMagic")
        #expect(try Self.parseKind { $0.containerStamp = "TEXI0001" } == "badMagic")
        #expect(try Self.parseKind { $0.containerStamp = "TEXV00O5" } == "badMagic")
        #expect(try Self.parseKind { $0.infoStamp = "TEXI0002" } == "unsupported")
        #expect(try Self.parseKind { $0.infoStamp = "TEXB0003" } == "badMagic")
        #expect(try Self.parseKind { $0.bodyStampOverride = "TEXB0005" } == "unsupported")
        #expect(try Self.parseKind { $0.bodyStampOverride = "TEXB0000" } == "unsupported")
        #expect(try Self.parseKind { $0.bodyStampOverride = "TEXS0003" } == "badMagic")
        #expect(try Self.parseKind { $0.bodyStampOverride = "PNG\r\n..." } == "badMagic")
        #expect(errorKind { _ = try TEXImage(data: Data()) } == "truncated")
        #expect(errorKind { _ = try TEXImage(data: Data("TEXV0005".utf8)) } == "truncated")
        #expect(errorKind { _ = try TEXImage(data: Data("TEXV0005X".utf8)) } == "badMagic")
        #expect(errorKind { _ = try TEXImage(data: Data(repeating: 0, count: 200)) } == "badMagic")
        // A PKG or a PNG handed in by mistake.
        #expect(errorKind { _ = try TEXImage(data: PKGFixture(files: []).build() + Data(repeating: 0, count: 64)) } == "badMagic")
    }

    @Test func countsAndSizesAreChecked() throws {
        #expect(try Self.parseKind { $0.textureWidth = -1 } == "invalid")
        #expect(try Self.parseKind { $0.imageHeight = Int32.min } == "invalid")
        #expect(try Self.parseKind { $0.imageCountOverride = -1 } == "invalid")
        #expect(try Self.parseKind { $0.imageCountOverride = 2_000_000 } == "limitExceeded")
        #expect(try Self.parseKind { $0.imageCountOverride = 60_000 } == "truncated")
        #expect(try Self.parseKind { $0.imageCountOverride = 2 } == "truncated")
        #expect(try Self.parseKind { $0.mipCountOverride = -1 } == "invalid")
        #expect(try Self.parseKind { $0.mipCountOverride = 1000 } == "limitExceeded")
        #expect(try Self.parseKind { $0.mipCountOverride = 30 } == "truncated")
        #expect(try Self.parseKind { $0.images[0][0].width = 0 } == "invalid")
        #expect(try Self.parseKind { $0.images[0][0].height = -4 } == "invalid")
        #expect(try Self.parseKind { $0.images[0][0].width = 20_000 } == "invalid")
        #expect(try Self.parseKind { $0.images[0][0].height = Int32.max } == "invalid")
        #expect(try Self.parseKind { $0.images[0][0].storedSizeOverride = -1 } == "invalid")
        #expect(try Self.parseKind { $0.images[0][0].storedSizeOverride = 65 } == "truncated")
        #expect(try Self.parseKind { $0.images[0][0].storedSizeOverride = Int32.max } == "truncated")
        #expect(try Self.parseKind { $0.images[0][0].lz4FlagOverride = 2 } == "invalid")
        #expect(try Self.parseKind { $0.images[0][0].lz4FlagOverride = -1 } == "invalid")
        #expect(try Self.parseKind { $0.images[0][0].decompressedSizeOverride = -1 } == "invalid")
        #expect(try Self.parseKind { $0.flags = 64; $0.headerDepth = 0 } == "invalid")
        #expect(try Self.parseKind { $0.flags = 64; $0.headerDepth = 100_000 } == "invalid")
    }

    static func lz4Texture(stored: Data, declared: Int32) throws -> TEXImage {
        var fixture = base()
        var mip = TEXFixture.Mip(4, 4, Data(), lz4: true)
        mip.storedOverride = stored
        mip.decompressedSizeOverride = declared
        fixture.images = [[mip]]
        return try TEXImage(data: try fixture.build())
    }

    @Test func compressedLevelsCannotAskForHugeBuffers() throws {
        // Ten stored bytes that claim a gigabyte: refused by the limit before anything is allocated.
        let bomb = try Self.lz4Texture(stored: Data(repeating: 0, count: 10), declared: 1 << 30)
        #expect(errorKind { _ = try bomb.decodeRGBA() } == "limitExceeded")
        // Under the limit but more than ten bytes of LZ4 can ever expand to.
        let impossible = try Self.lz4Texture(stored: Data(repeating: 0, count: 10), declared: 100 * 1024 * 1024)
        #expect(errorKind { _ = try impossible.decodeRGBA() } == "invalid")
        // A caller may lower the limit.
        var options = TEXImage.DecodeOptions()
        options.byteLimit = 32
        let small = try Self.lz4Texture(stored: try LZ4.encodeBlock(gradientPixels(width: 4, height: 4)), declared: 64)
        #expect(errorKind { _ = try small.decodeRGBA(options: options) } == "limitExceeded")
        #expect(errorKind { _ = try small.decodeRGBA() } == "none")
    }

    @Test func damagedCompressedLevelsAreTypedErrors() throws {
        let pixels = gradientPixels(width: 4, height: 4)
        let block = try LZ4.encodeBlock(pixels)
        // The block holds more than it announces, and less than it announces.
        #expect(errorKind { _ = try Self.lz4Texture(stored: block, declared: 32).decodeRGBA() } == "decodeFailed")
        #expect(errorKind { _ = try Self.lz4Texture(stored: block, declared: 128).decodeRGBA() } == "decodeFailed")
        // Garbage, a cut block, and nothing at all.
        #expect(errorKind { _ = try Self.lz4Texture(stored: Data(repeating: 0xFF, count: 64), declared: 64).decodeRGBA() } == "decodeFailed")
        #expect(errorKind { _ = try Self.lz4Texture(stored: Data(block.prefix(block.count / 2)), declared: 64).decodeRGBA() } == "decodeFailed")
        #expect(errorKind { _ = try Self.lz4Texture(stored: Data(), declared: 64).decodeRGBA() } == "truncated")
        // A match that points before the start of the output.
        #expect(errorKind { _ = try Self.lz4Texture(stored: Data([0x0F, 0xFF, 0xFF, 0x30] + [UInt8](repeating: 0, count: 20)), declared: 64).decodeRGBA() } == "decodeFailed")
        // A level that expands correctly but to fewer bytes than its size needs.
        let short = try LZ4.encodeBlock(Data(repeating: 3, count: 20))
        #expect(errorKind { _ = try Self.lz4Texture(stored: short, declared: 20).decodeRGBA() } == "truncated")
    }

    static func corpus() throws -> [Data] {
        var sprite = TEXSpriteTests.fixture(stamp: "TEXS0003", frames: TEXSpriteTests.twoFrames)
        sprite.images[0][0].lz4 = true
        var blocks = base()
        blocks.format = 4
        blocks.textureWidth = 8
        blocks.textureHeight = 8
        blocks.images = [[.init(8, 8, Data((0..<64).map { UInt8($0) })), .init(4, 4, Data((0..<16).map { UInt8($0) }))]]
        let png = try TEXEmbeddedFileTests.pixelsWithAlpha().pngData()
        var picture = base()
        picture.freeImageFormat = 13
        picture.images = [[.init(5, 3, png)]]
        return [
            try base().build(),
            try sprite.build(),
            try blocks.build(),
            try picture.build(),
            try TEXB4Tests.mp4Fixture().build(),
            try TEXB4Tests.variantFixture(pixels: gradientPixels(width: 4, height: 4)).build(),
        ]
    }

    /// Parses and decodes everything that can be asked of a texture; errors are fine, crashes are not.
    static func exercise(_ data: Data) -> Bool {
        guard let texture = try? TEXImage(data: data) else { return false }
        var options = TEXImage.DecodeOptions()
        options.byteLimit = 4 * 1024 * 1024
        _ = try? texture.payload(options: options)
        _ = try? texture.payloadWithoutExpanding()
        _ = try? texture.decodePreview(options: options)
        for imageIndex in texture.images.indices.prefix(4) {
            for level in texture.images[imageIndex].indices.prefix(4) {
                _ = try? texture.decodeRGBA(image: imageIndex, level: level, options: options)
            }
        }
        if let table = texture.frameTable {
            for index in table.frames.indices.prefix(4) { _ = try? texture.decodeFrame(index, options: options) }
        }
        return true
    }

    @Test func everyTruncationIsHandled() throws {
        for full in try Self.corpus() {
            #expect(Self.exercise(full))
            for length in 0..<full.count {
                _ = Self.exercise(Data(full.prefix(length)))
            }
        }
    }

    @Test func randomDamageNeverCrashes() throws {
        var generator = SeededGenerator(seed: 431960)
        var parsed = 0
        for original in try Self.corpus() {
            for _ in 0..<1500 {
                var bytes = [UInt8](original)
                for _ in 0..<Int.random(in: 1...5, using: &generator) {
                    // Most damage goes to the tables at the front, some anywhere.
                    let limit = Bool.random(using: &generator) ? min(bytes.count, 120) : bytes.count
                    bytes[Int.random(in: 0..<limit, using: &generator)] = UInt8.random(in: 0...255, using: &generator)
                }
                if Self.exercise(Data(bytes)) { parsed += 1 }
            }
        }
        #expect(parsed > 0)
    }
}
