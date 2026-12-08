import Foundation

/// The flag word of a TEX header.
public struct TEXFlags: OptionSet, Sendable, Hashable {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }

    /// Point sampling instead of bilinear filtering.
    public static let noInterpolation = TEXFlags(rawValue: 1 << 0)
    public static let clampUVs = TEXFlags(rawValue: 1 << 1)
    /// A sprite sheet or GIF: a TEXS frame table follows the images.
    public static let sprite = TEXFlags(rawValue: 1 << 2)
    public static let clampUVsToBorder = TEXFlags(rawValue: 1 << 3)
    /// The payload is a video file.
    public static let videoTexture = TEXFlags(rawValue: 1 << 5)
    /// A volume texture with a slice count in the header and in every level (one reference only).
    public static let volume = TEXFlags(rawValue: 1 << 6)
    /// RG88 and R8 carry their alpha in the G or R channel (linux-wallpaperengine).
    public static let alphaChannelPriority = TEXFlags(rawValue: 1 << 19)

    static let names: [(TEXFlags, String)] = [
        (.noInterpolation, "noInterpolation"), (.clampUVs, "clampUVs"), (.sprite, "sprite"),
        (.clampUVsToBorder, "clampUVsToBorder"), (.videoTexture, "videoTexture"), (.volume, "volume"),
        (.alphaChannelPriority, "alphaChannelPriority"),
    ]

    /// The names of the set flags; bits without a known meaning are listed as one hex number.
    public var names: [String] {
        var out: [String] = []
        var rest = rawValue
        for (flag, name) in TEXFlags.names where contains(flag) {
            out.append(name)
            rest &= ~flag.rawValue
        }
        if rest != 0 { out.append(String(format: "0x%X", rest)) }
        return out
    }
}

/// A pixel format code of the TEX header.
public struct TEXPixelFormat: Sendable, Equatable {
    public enum Storage: Sendable, Equatable {
        case bytesPerPixel(Int)
        /// 4x4 blocks of this many bytes.
        case blocks(bytesPerBlock: Int)
        /// The code is known by name only, or not at all; the references disagree on its stride.
        case unknown
    }

    public let code: Int32
    /// The name the references give the code, or nil for a code none of them lists.
    public let name: String?
    public let storage: Storage
    /// Whether this package can turn the format into RGBA.
    public let isDecodable: Bool

    public static let rgba8888 = TEXPixelFormat(code: 0, name: "RGBA8888", storage: .bytesPerPixel(4), isDecodable: true)
    public static let dxt5 = TEXPixelFormat(code: 4, name: "DXT5", storage: .blocks(bytesPerBlock: 16), isDecodable: true)
    public static let dxt3 = TEXPixelFormat(code: 6, name: "DXT3", storage: .blocks(bytesPerBlock: 16), isDecodable: true)
    public static let dxt1 = TEXPixelFormat(code: 7, name: "DXT1", storage: .blocks(bytesPerBlock: 8), isDecodable: true)
    public static let rg88 = TEXPixelFormat(code: 8, name: "RG88", storage: .bytesPerPixel(2), isDecodable: true)
    public static let r8 = TEXPixelFormat(code: 9, name: "R8", storage: .bytesPerPixel(1), isDecodable: true)
    public static let bc7 = TEXPixelFormat(code: 12, name: "BC7", storage: .blocks(bytesPerBlock: 16), isDecodable: true)

    /// Codes that the references name but this package does not decode. Their stride is left
    /// unknown because the references disagree (RGB888 as 3 or as 4 bytes per pixel).
    static let namedOnly: [Int32: String] = [
        1: "RGB888", 2: "RGB565", 10: "RG1616F", 11: "R16F", 13: "RGBA1010102", 14: "RGBA16161616F",
        15: "RGB161616F", 17: "RGBA16161616", 18: "RGB161616", 19: "RGBA16161616S", 20: "RGB161616S", 21: "RGBA8888S",
    ]

    public init(code: Int32) {
        switch code {
        case 0: self = .rgba8888
        case 4: self = .dxt5
        case 6: self = .dxt3
        case 7: self = .dxt1
        case 8: self = .rg88
        case 9: self = .r8
        case 12: self = .bc7
        default: self.init(code: code, name: TEXPixelFormat.namedOnly[code], storage: .unknown, isDecodable: false)
        }
    }

    private init(code: Int32, name: String?, storage: Storage, isDecodable: Bool) {
        self.code = code
        self.name = name
        self.storage = storage
        self.isDecodable = isDecodable
    }

    public var displayName: String { name ?? "unknown(\(code))" }

    /// Bytes a level of this size occupies in the file, or nil when the stride is unknown or the
    /// product overflows.
    public func storedByteCount(width: Int, height: Int, depth: Int = 1) -> Int? {
        guard width > 0, height > 0, depth > 0 else { return nil }
        let units: (Int, Int, Int)
        switch storage {
        case .bytesPerPixel(let bytes): units = (width, height, bytes)
        case .blocks(let bytes): units = ((width + 3) / 4, (height + 3) / 4, bytes)
        case .unknown: return nil
        }
        let (area, o1) = units.0.multipliedReportingOverflow(by: units.1)
        let (slice, o2) = area.multipliedReportingOverflow(by: units.2)
        let (total, o3) = slice.multipliedReportingOverflow(by: depth)
        return o1 || o2 || o3 ? nil : total
    }
}

/// A parsed TEX container. Parsing reads the tables only; level payloads stay where they are in the
/// (possibly memory-mapped) data and are expanded on request.
///
/// Layout, little-endian (RePKG `TexReader.cs` and its helpers; stamps are 8 ASCII characters and a NUL):
/// ```
/// "TEXV0005" "TEXI0001"
/// int32 format, uint32 flags, int32 textureWidth, textureHeight, imageWidth, imageHeight, uint32 unknown
/// "TEXB0001" ... "TEXB0004"
/// int32 imageCount
/// int32 freeImageFormat          TEXB0003 and later; -1 means raw pixels
/// int32 extra                    TEXB0004 only; see `TEXB4Reading`
/// per image:  int32 mipCount, then per mip:
///     int32 width, int32 height
///     int32 lz4Flag, int32 decompressedSize      TEXB0002 and later
///     int32 storedSize, then the bytes
/// "TEXS0001" ... "TEXS0003"      only with the sprite flag
/// int32 frameCount; int32 width, height (TEXS0003 only)
/// per frame:  int32 imageIndex, float frameTime, then x, y, width, widthY, heightX, height
///             as int32 in TEXS0001 and as float in the later versions
/// ```
public struct TEXImage: Sendable {
    /// How the extra integer of TEXB0004 was understood. The references disagree on it; see README.md.
    public enum TEXB4Reading: String, Sendable {
        /// The container is older than TEXB0004 and has no such field.
        case notPresent
        /// The value is 0, for which every reference reads the same bytes.
        case zero
        /// The value is 1 and the container declares no image format (FreeImage format -1), read as
        /// "the payload is an MP4": two integers, a NUL-terminated string and one more integer
        /// precede every level (RePKG, linux-wallpaperengine, mirage, PaperFlow). Beside a declared
        /// image format RePKG and linux-wallpaperengine do not apply it (mirage does), so there it
        /// is used only when no other reading fits the file.
        case mp4Flag
        /// The value is skipped and the levels follow as in TEXB0003. This is how those four references
        /// treat every value other than 0 and 1, and the value 1 beside a declared image format, and
        /// how MirageWallpaper treats every value. For the value 1 without a declared format it is
        /// used only when neither of the other readings fits the file.
        case ignoredValue
        /// The value counts variant records and patch groups follow every level (WallpaperMachine).
        /// Used only when the majority reading does not fit the file. Patches are listed, never applied.
        case variantRecords
    }

    public struct ParseOptions: Sendable {
        public enum TEXB4Choice: Sendable {
            /// The majority reading; when the value is not zero and that reading does not fit the
            /// file, the variant-record reading, then whichever of the plain layout and the prelude
            /// layout the majority reading was not.
            case automatic
            case majority
            case variantRecords
        }
        public var texb4 = TEXB4Choice.automatic
        public init() {}
    }

    /// The four fields that precede a level when the TEXB0004 integer is read as the MP4 flag. RePKG
    /// expects 1, 2, a JSON string and 1; the values are kept as found.
    public struct LevelPrelude: Sendable, Equatable {
        public let first: Int32
        public let second: Int32
        public let json: String
        public let third: Int32
    }

    public struct VariantRecord: Sendable, Equatable {
        public let id: Int32
        public let key: Int32
        public let flags: UInt32
        public let json: String
    }

    public struct VariantPatch: Sendable, Equatable {
        public let id: Int32
        public let x: Int32
        public let y: Int32
        public let width: Int32
        public let height: Int32
        public let format: Int32
        /// Where the patch bytes lie, relative to the first byte of the TEX data.
        public let payloadRange: Range<Int>
    }

    public struct Mip: Sendable, Equatable {
        public let width: Int
        public let height: Int
        /// Slices of a volume level; 1 otherwise.
        public let depth: Int
        public let isLZ4Compressed: Bool
        /// The announced size after LZ4; nil in TEXB0001, which has no such field.
        public let decompressedSize: Int?
        public let storedSize: Int
        /// Where the stored bytes lie, relative to the first byte of the TEX data.
        public let payloadRange: Range<Int>
        public let prelude: LevelPrelude?
        public let patches: [VariantPatch]
    }

    public struct Frame: Sendable, Equatable {
        /// Which image of the texture holds the frame.
        public let imageIndex: Int
        /// Seconds the frame is shown.
        public let frameTime: Float
        public let x: Float
        public let y: Float
        /// The frame's horizontal edge as a vector (width, widthY): (w, 0) upright, (0, h) turned.
        public let width: Float
        public let widthY: Float
        /// The frame's vertical edge as a vector (heightX, height).
        public let heightX: Float
        public let height: Float

        /// The side lengths of the frame, whatever its rotation.
        public var size: (width: Float, height: Float) {
            ((width * width + widthY * widthY).squareRoot(), (heightX * heightX + height * height).squareRoot())
        }
    }

    public struct FrameTable: Sendable, Equatable {
        /// 1, 2 or 3 (TEXS0001 ... TEXS0003).
        public let version: Int
        /// The frame size stored by TEXS0003; nil in the older versions.
        public let width: Int?
        public let height: Int?
        public let frames: [Frame]

        /// Seconds of one pass through all frames.
        public var duration: Float { frames.reduce(0) { $0 + $1.frameTime } }
    }

    // Header
    /// 5 in every file the references describe.
    public let containerVersion: Int
    /// 1 in every file the references describe.
    public let infoVersion: Int
    public let format: TEXPixelFormat
    public let flags: TEXFlags
    /// The stored texture size, usually padded to powers of two.
    public let textureWidth: Int
    public let textureHeight: Int
    /// The size of the picture inside the texture. For a sprite sheet this is one frame.
    public let imageWidth: Int
    public let imageHeight: Int
    /// The header integer no reference explains.
    public let unknownHeaderValue: UInt32
    /// Slices of a volume texture; 1 otherwise.
    public let depth: Int

    // Body
    /// 1 to 4 (TEXB0001 ... TEXB0004).
    public let bodyVersion: Int
    /// The FreeImage format id of TEXB0003 and later; -1 says the levels are raw pixels; nil before TEXB0003.
    public let freeImageFormat: Int32?
    /// The raw extra integer of TEXB0004; nil in older containers.
    public let texb4Extra: Int32?
    public let texb4Reading: TEXB4Reading
    /// False when `texb4Reading` is not what the majority of the references would apply to this
    /// file: a fallback was needed, or `ParseOptions.texb4` forced another reading.
    public let texb4ReadingIsMajority: Bool
    public let variants: [VariantRecord]
    /// `images[image][mip]`. More than one image is an old-style GIF with one image per frame.
    public let images: [[Mip]]
    public let frameTable: FrameTable?
    /// Bytes after the last table that nothing claimed.
    public let trailingByteCount: Int
    /// What the reader noticed without failing.
    public let issues: [String]

    /// The bytes of the whole container.
    public let data: Data

    public static let maximumDimension = 16_384
    public static let maximumDepth = 128
    public static let maximumImageCount = 65_536
    public static let maximumMipCount = 64
    public static let maximumFrameCount = 1_000_000
    public static let maximumStringBytes = 1 << 20

    public var isSprite: Bool { flags.contains(.sprite) }
    public var isVolume: Bool { depth > 1 }
    public var firstMip: Mip? { images.first?.first }

    /// Opens a `.tex` file through a memory mapping.
    public init(url: URL, options: ParseOptions = ParseOptions()) throws {
        try self.init(data: try readFile(url, mapped: true), options: options)
    }

    public init(data: Data, options: ParseOptions = ParseOptions()) throws {
        self.data = data
        var reader = ByteReader(data)
        var issues: [String] = []

        containerVersion = try TEXImage.readStamp(&reader, letter: "V")
        guard containerVersion == 5 else {
            throw WEKitError.unsupported(String(format: "TEXV%04d (only TEXV0005 is documented)", containerVersion))
        }
        infoVersion = try TEXImage.readStamp(&reader, letter: "I")
        guard infoVersion == 1 else {
            throw WEKitError.unsupported(String(format: "TEXI%04d (only TEXI0001 is documented)", infoVersion))
        }

        format = TEXPixelFormat(code: try reader.readInt32("TEX format"))
        flags = TEXFlags(rawValue: try reader.readUInt32("TEX flags"))
        textureWidth = try TEXImage.headerSize(&reader, "TEX texture width")
        textureHeight = try TEXImage.headerSize(&reader, "TEX texture height")
        imageWidth = try TEXImage.headerSize(&reader, "TEX image width")
        imageHeight = try TEXImage.headerSize(&reader, "TEX image height")

        // One integer and the TEXB stamp follow. A volume texture has a slice count in between, which
        // only one reference describes, so it is accepted only where the stamp confirms it.
        let here = reader.position
        var headerHasSliceCount = false
        if TEXImage.isStamp(reader.peek(at: here + 4, count: 9), letter: "B") {
            depth = 1
            if flags.contains(.volume) { issues.append("the volume flag is set but the header has no slice count") }
        } else if flags.contains(.volume), TEXImage.isStamp(reader.peek(at: here + 8, count: 9), letter: "B") {
            let slices = try reader.readInt32("TEX slice count")
            guard slices >= 1, slices <= TEXImage.maximumDepth else {
                throw WEKitError.invalid("TEX slice count \(slices)")
            }
            depth = Int(slices)
            headerHasSliceCount = true
        } else {
            let found = reader.peek(at: here + 4, count: min(9, max(0, reader.count - here - 4))) ?? Data()
            if reader.remaining < 13 { throw WEKitError.truncated("TEX header: the TEXB stamp is missing") }
            throw WEKitError.badMagic(expected: "TEXB000n", found: found.printableStamp)
        }
        unknownHeaderValue = try reader.readUInt32("TEX header value")

        bodyVersion = try TEXImage.readStamp(&reader, letter: "B")
        guard bodyVersion >= 1, bodyVersion <= 4 else {
            throw WEKitError.unsupported(String(format: "TEXB%04d (TEXB0001 to TEXB0004 are documented)", bodyVersion))
        }
        let imageCount = try reader.readInt32("TEX image count")
        guard imageCount >= 0 else { throw WEKitError.invalid("TEX image count \(imageCount)") }
        guard imageCount <= TEXImage.maximumImageCount else {
            throw WEKitError.limitExceeded("TEX image count \(imageCount), limit \(TEXImage.maximumImageCount)")
        }
        freeImageFormat = bodyVersion >= 3 ? try reader.readInt32("TEX FreeImage format") : nil
        texb4Extra = bodyVersion >= 4 ? try reader.readInt32("TEXB0004 extra value") : nil

        let context = BodyContext(bodyVersion: bodyVersion, imageCount: Int(imageCount), extra: texb4Extra ?? 0,
                                  hasSliceCounts: headerHasSliceCount, isSprite: flags.contains(.sprite))
        // RePKG and linux-wallpaperengine apply the prelude layout only when the value is 1 AND the
        // container declares no image format (-1); with a declared format they read the levels as
        // in TEXB0003, whatever the value is. (They also apply it to a declared format 35, their
        // marker for MP4 and FreeImage's id for WEBP; that is not copied, see README.md.)
        let majority: TEXB4Reading
        switch texb4Extra {
        case nil: majority = .notPresent
        case 0: majority = .zero
        case 1 where freeImageFormat == -1: majority = .mp4Flag
        default: majority = .ignoredValue
        }

        let body: Body
        let reading: TEXB4Reading
        let canFallBack = (texb4Extra ?? 0) != 0
        switch options.texb4 {
        case .variantRecords where bodyVersion >= 4:
            body = try TEXImage.parseBody(reader, context, reading: .variantRecords)
            reading = .variantRecords
        case .majority, .variantRecords:
            body = try TEXImage.parseBody(reader, context, reading: majority)
            reading = majority
        case .automatic:
            // The majority reading first. When the integer is not zero and that reading does not fit
            // the file, the readings of the other references are tried in turn. A reading fits when
            // it parses to the end of its tables and every image has at least one level.
            var candidates: [TEXB4Reading] = [majority]
            if canFallBack {
                candidates.append(.variantRecords)
                if majority != .ignoredValue { candidates.append(.ignoredValue) }
                // The value 1 beside a declared image format: the prelude is the last thing tried.
                if texb4Extra == 1, majority != .mp4Flag { candidates.append(.mp4Flag) }
            }
            var chosen: (Body, TEXB4Reading)?
            var majorityResult: Result<Body, Error>?
            for candidate in candidates {
                let result: Result<Body, Error>
                do {
                    result = .success(try TEXImage.parseBody(reader, context, reading: candidate))
                } catch {
                    result = .failure(error)
                }
                if majorityResult == nil { majorityResult = result }
                if case .success(let parsed) = result, !canFallBack || !parsed.images.contains(where: { $0.isEmpty }) {
                    chosen = (parsed, candidate)
                    break
                }
            }
            if let chosen {
                body = chosen.0
                reading = chosen.1
                if reading != majority {
                    let used: String
                    switch reading {
                    case .variantRecords: used = "variant records"
                    case .mp4Flag: used = "the MP4 flag with a prelude before every level"
                    default: used = "a plain TEXB0003 layout"
                    }
                    issues.append("the TEXB0004 value \(texb4Extra ?? 0) does not fit the majority reading; read as \(used)")
                }
            } else if let majorityResult {
                // Nothing fits: report what the majority reading found, or why it failed.
                body = try majorityResult.get()
                reading = majority
            } else {
                throw WEKitError.invalid("TEX: no reading of the container was attempted")
            }
        }

        texb4Reading = reading
        texb4ReadingIsMajority = reading == majority
        variants = body.variants
        images = body.images
        frameTable = body.frameTable
        trailingByteCount = body.trailingByteCount
        if body.trailingByteCount > 0 { issues.append("\(body.trailingByteCount) bytes follow the last table") }
        if images.contains(where: { $0.isEmpty }) { issues.append("an image has no levels") }
        if let table = body.frameTable, table.frames.contains(where: { $0.imageIndex >= body.images.count }) {
            issues.append("a sprite frame names an image the texture does not have")
        }
        if format.name == nil { issues.append("pixel format code \(format.code) is not listed by any reference") }
        self.issues = issues + body.issues
    }

    // MARK: Stamps and header fields

    /// Reads "TEX", the letter, four digits and a NUL; returns the number.
    private static func readStamp(_ reader: inout ByteReader, letter: Character) throws -> Int {
        let expected = "TEX\(letter)000n"
        guard reader.remaining >= 9 else {
            throw WEKitError.truncated("\(expected) stamp: needs 9 bytes, \(reader.remaining) left")
        }
        let bytes = try reader.readBytes(9, "\(expected) stamp")
        guard isStamp(bytes, letter: letter) else {
            throw WEKitError.badMagic(expected: expected, found: bytes.printableStamp)
        }
        var version = 0
        for byte in bytes.dropFirst(4).prefix(4) { version = version * 10 + Int(byte - 0x30) }
        return version
    }

    private static func isStamp(_ bytes: Data?, letter: Character) -> Bool {
        guard let bytes, bytes.count == 9, let letterByte = letter.asciiValue else { return false }
        let b = [UInt8](bytes)
        guard b[0] == 0x54, b[1] == 0x45, b[2] == 0x58, b[3] == letterByte, b[8] == 0 else { return false }
        return b[4...7].allSatisfy { $0 >= 0x30 && $0 <= 0x39 }
    }

    private static func headerSize(_ reader: inout ByteReader, _ what: String) throws -> Int {
        let value = try reader.readInt32(what)
        guard value >= 0 else { throw WEKitError.invalid("\(what) \(value)") }
        return Int(value)
    }

    // MARK: Body

    private struct BodyContext {
        let bodyVersion: Int
        let imageCount: Int
        /// The TEXB0004 integer (0 when the container has none).
        let extra: Int32
        /// Whether the header carried a slice count, in which case every level does too.
        let hasSliceCounts: Bool
        let isSprite: Bool
    }

    private struct Body {
        var variants: [VariantRecord] = []
        var images: [[Mip]] = []
        var frameTable: FrameTable?
        var trailingByteCount = 0
        var issues: [String] = []
    }

    private static func parseBody(_ start: ByteReader, _ context: BodyContext, reading: TEXB4Reading) throws -> Body {
        var reader = start
        var body = Body()

        if reading == .variantRecords {
            // The extra integer, already read by the caller, counts these records.
            let count = UInt32(bitPattern: context.extra)
            // Three integers and at least a NUL each.
            guard Int(count) <= reader.remaining / 13 else {
                throw WEKitError.truncated("TEXB0004: \(count) variant records do not fit in \(reader.remaining) bytes")
            }
            for index in 0..<Int(count) {
                let id = try reader.readInt32("TEX variant \(index) id")
                let key = try reader.readInt32("TEX variant \(index) key")
                let flags = try reader.readUInt32("TEX variant \(index) flags")
                let json = try reader.readCString(maxLength: maximumStringBytes, "TEX variant \(index) condition")
                body.variants.append(VariantRecord(id: id, key: key, flags: flags, json: json))
            }
        }

        // Every image needs at least its level count.
        guard context.imageCount <= reader.remaining / 4 else {
            throw WEKitError.truncated("TEX: \(context.imageCount) images do not fit in \(reader.remaining) bytes")
        }
        let levelHeaderBytes = (context.bodyVersion >= 2 ? 20 : 12) + (context.hasSliceCounts ? 4 : 0)
        body.images.reserveCapacity(context.imageCount)
        for imageIndex in 0..<context.imageCount {
            let mipCount = try reader.readInt32("TEX image \(imageIndex) level count")
            guard mipCount >= 0 else { throw WEKitError.invalid("TEX image \(imageIndex): level count \(mipCount)") }
            guard mipCount <= maximumMipCount else {
                throw WEKitError.limitExceeded("TEX image \(imageIndex): \(mipCount) levels, limit \(maximumMipCount)")
            }
            guard Int(mipCount) <= reader.remaining / levelHeaderBytes else {
                throw WEKitError.truncated("TEX image \(imageIndex): \(mipCount) levels do not fit in \(reader.remaining) bytes")
            }
            var mips: [Mip] = []
            for mipIndex in 0..<Int(mipCount) {
                let what = "TEX image \(imageIndex) level \(mipIndex)"
                var prelude: LevelPrelude?
                if reading == .mp4Flag {
                    let first = try reader.readInt32("\(what) prelude")
                    let second = try reader.readInt32("\(what) prelude")
                    let json = try reader.readCString(maxLength: maximumStringBytes, "\(what) prelude string")
                    let third = try reader.readInt32("\(what) prelude")
                    prelude = LevelPrelude(first: first, second: second, json: json, third: third)
                }
                let width = try reader.readInt32("\(what) width")
                let height = try reader.readInt32("\(what) height")
                guard width >= 1, height >= 1, width <= maximumDimension, height <= maximumDimension else {
                    throw WEKitError.invalid("\(what): size \(width)x\(height) is outside 1...\(maximumDimension)")
                }
                var slices: Int32 = 1
                if context.hasSliceCounts {
                    slices = try reader.readInt32("\(what) slice count")
                    guard slices >= 1, slices <= maximumDepth else {
                        throw WEKitError.invalid("\(what): slice count \(slices)")
                    }
                }
                var compressed = false
                var decompressedSize: Int?
                if context.bodyVersion >= 2 {
                    let flag = try reader.readInt32("\(what) LZ4 flag")
                    guard flag == 0 || flag == 1 else { throw WEKitError.invalid("\(what): LZ4 flag \(flag)") }
                    compressed = flag == 1
                    let size = try reader.readInt32("\(what) decompressed size")
                    guard size >= 0 else { throw WEKitError.invalid("\(what): decompressed size \(size)") }
                    decompressedSize = Int(size)
                }
                let storedSize = try reader.readInt32("\(what) stored size")
                guard storedSize >= 0 else { throw WEKitError.invalid("\(what): stored size \(storedSize)") }
                let range = try reader.readRange(Int(storedSize), "\(what) bytes")

                var patches: [VariantPatch] = []
                if reading == .variantRecords, !body.variants.isEmpty {
                    let groups = try reader.readUInt32("\(what) patch group count")
                    guard Int(groups) <= reader.remaining / 4 else {
                        throw WEKitError.truncated("\(what): \(groups) patch groups do not fit in \(reader.remaining) bytes")
                    }
                    for _ in 0..<Int(groups) {
                        let entries = try reader.readUInt32("\(what) patch count")
                        guard Int(entries) <= reader.remaining / 32 else {
                            throw WEKitError.truncated("\(what): \(entries) patches do not fit in \(reader.remaining) bytes")
                        }
                        for _ in 0..<Int(entries) {
                            _ = try reader.readInt32("\(what) patch field")
                            let id = try reader.readInt32("\(what) patch id")
                            let x = try reader.readInt32("\(what) patch x")
                            let y = try reader.readInt32("\(what) patch y")
                            let patchWidth = try reader.readInt32("\(what) patch width")
                            let patchHeight = try reader.readInt32("\(what) patch height")
                            let patchFormat = try reader.readInt32("\(what) patch format")
                            let size = try reader.readInt32("\(what) patch size")
                            guard size >= 0 else { throw WEKitError.invalid("\(what): patch size \(size)") }
                            let patchRange = try reader.readRange(Int(size), "\(what) patch bytes")
                            patches.append(VariantPatch(id: id, x: x, y: y, width: patchWidth, height: patchHeight,
                                                        format: patchFormat, payloadRange: patchRange))
                        }
                    }
                }
                mips.append(Mip(width: Int(width), height: Int(height), depth: Int(slices), isLZ4Compressed: compressed,
                                decompressedSize: decompressedSize, storedSize: Int(storedSize), payloadRange: range,
                                prelude: prelude, patches: patches))
            }
            body.images.append(mips)
        }

        if context.isSprite {
            body.frameTable = try parseFrameTable(&reader, imageCount: context.imageCount)
        }
        body.trailingByteCount = reader.remaining
        return body
    }

    private static func parseFrameTable(_ reader: inout ByteReader, imageCount: Int) throws -> FrameTable {
        guard reader.remaining >= 9 else {
            throw WEKitError.truncated("TEX: the sprite flag is set but no TEXS frame table follows the images")
        }
        let version = try readStamp(&reader, letter: "S")
        guard version >= 1, version <= 3 else {
            throw WEKitError.unsupported(String(format: "TEXS%04d (TEXS0001 to TEXS0003 are documented)", version))
        }
        let frameCount = try reader.readInt32("TEXS frame count")
        guard frameCount >= 0 else { throw WEKitError.invalid("TEXS frame count \(frameCount)") }
        guard frameCount <= maximumFrameCount else {
            throw WEKitError.limitExceeded("TEXS frame count \(frameCount), limit \(maximumFrameCount)")
        }
        var tableWidth: Int?
        var tableHeight: Int?
        if version >= 3 {
            let width = try reader.readInt32("TEXS width")
            let height = try reader.readInt32("TEXS height")
            guard width >= 0, height >= 0 else { throw WEKitError.invalid("TEXS size \(width)x\(height)") }
            tableWidth = Int(width)
            tableHeight = Int(height)
        }
        guard Int(frameCount) <= reader.remaining / 32 else {
            throw WEKitError.truncated("TEXS: \(frameCount) frames do not fit in \(reader.remaining) bytes")
        }
        var frames: [Frame] = []
        frames.reserveCapacity(Int(frameCount))
        for index in 0..<Int(frameCount) {
            let what = "TEXS frame \(index)"
            let imageIndex = try reader.readInt32("\(what) image index")
            let frameTime = try reader.readFloat32("\(what) time")
            var values: [Float] = []
            for _ in 0..<6 {
                if version == 1 {
                    values.append(Float(try reader.readInt32("\(what) rectangle")))
                } else {
                    values.append(try reader.readFloat32("\(what) rectangle"))
                }
            }
            guard imageIndex >= 0 else {
                throw WEKitError.invalid("\(what): image index \(imageIndex)")
            }
            guard frameTime.isFinite, values.allSatisfy(\.isFinite) else {
                throw WEKitError.invalid("\(what): a value is not a finite number")
            }
            frames.append(Frame(imageIndex: Int(imageIndex), frameTime: frameTime, x: values[0], y: values[1],
                                width: values[2], widthY: values[3], heightX: values[4], height: values[5]))
        }
        return FrameTable(version: version, width: tableWidth, height: tableHeight, frames: frames)
    }

    // MARK: Level bytes

    /// The level, or a typed error when the indices do not exist.
    public func mip(image imageIndex: Int = 0, level: Int = 0) throws -> Mip {
        guard imageIndex >= 0, imageIndex < images.count else {
            throw WEKitError.notFound("TEX image \(imageIndex) (the texture has \(images.count))")
        }
        guard level >= 0, level < images[imageIndex].count else {
            throw WEKitError.notFound("TEX level \(level) of image \(imageIndex) (it has \(images[imageIndex].count))")
        }
        return images[imageIndex][level]
    }

    /// The bytes of a level as stored (a slice of `data`, no copy; indices start at `startIndex`).
    public func storedBytes(of mip: Mip) throws -> Data {
        guard mip.payloadRange.lowerBound >= 0, mip.payloadRange.upperBound <= data.count else {
            throw WEKitError.invalid("TEX level bytes \(mip.payloadRange) lie outside the \(data.count) bytes of the texture")
        }
        return data[(data.startIndex + mip.payloadRange.lowerBound)..<(data.startIndex + mip.payloadRange.upperBound)]
    }

    /// The bytes of a level after LZ4 expansion. An uncompressed level is returned as a slice of `data`.
    public func levelBytes(of mip: Mip, limit: Int = TEXImage.defaultDecodedByteLimit) throws -> Data {
        let stored = try storedBytes(of: mip)
        guard mip.isLZ4Compressed else { return stored }
        guard let size = mip.decompressedSize else {
            throw WEKitError.invalid("TEX level is marked LZ4 but has no decompressed size")
        }
        return try LZ4.decodeBlock(stored, decodedSize: size, limit: limit)
    }

    /// The most bytes one decoded level may take unless a caller raises it: 256 MiB, which is a
    /// 8192x8192 RGBA picture.
    public static let defaultDecodedByteLimit = 256 * 1024 * 1024
}
