import Accelerate
import CBCDec
import CoreGraphics
import Foundation
import ImageIO

/// Pixels as 8-bit RGBA with straight (not premultiplied) alpha, rows from the top.
public struct RGBAImage: Sendable, Equatable {
    public let width: Int
    public let height: Int
    /// `width * height * 4` bytes, indices from zero.
    public let pixels: Data

    public init(width: Int, height: Int, pixels: Data) throws {
        guard width > 0, height > 0,
              TEXPixelFormat.rgba8888.storedByteCount(width: width, height: height) == pixels.count else {
            throw WEKitError.invalid("an RGBA image of \(width)x\(height) cannot have \(pixels.count) bytes")
        }
        self.width = width
        self.height = height
        self.pixels = pixels.rebased
    }

    /// The four bytes of one pixel, or nil outside the image.
    public func pixel(x: Int, y: Int) -> [UInt8]? {
        guard x >= 0, y >= 0, x < width, y < height else { return nil }
        let at = (y * width + x) * 4
        return [pixels[at], pixels[at + 1], pixels[at + 2], pixels[at + 3]]
    }

    /// The top-left part of the image; sizes beyond the image are clamped.
    public func cropped(width newWidth: Int, height newHeight: Int) throws -> RGBAImage {
        let w = min(max(newWidth, 1), width)
        let h = min(max(newHeight, 1), height)
        if w == width, h == height { return self }
        var out = Data(capacity: w * h * 4)
        for row in 0..<h {
            let start = row * width * 4
            out.append(pixels[start..<(start + w * 4)])
        }
        return try RGBAImage(width: w, height: h, pixels: out)
    }

    /// The image as a PNG file.
    public func pngData() throws -> Data {
        guard let provider = CGDataProvider(data: pixels as CFData),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: width * 4, space: space,
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        else {
            throw WEKitError.decodeFailed("the pixels could not be wrapped for PNG encoding")
        }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, "public.png" as CFString, 1, nil) else {
            throw WEKitError.decodeFailed("the system offers no PNG encoder")
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw WEKitError.decodeFailed("PNG encoding failed")
        }
        return output as Data
    }

    /// Writes the image as a PNG file, replacing an existing file.
    public func writePNG(to url: URL) throws {
        let png = try pngData()
        do {
            try png.write(to: url, options: .atomic)
        } catch {
            throw WEKitError.io("cannot write \(url.path): \(error.localizedDescription)")
        }
    }
}

extension TEXImage {
    public enum ImageFileType: String, Sendable {
        case png, jpeg, gif, bmp, tiff
        /// An image file the header declares but whose first bytes are not one of the above.
        case other
    }

    public enum VideoContainer: String, Sendable {
        /// ISO base media (MP4, MOV): "ftyp" at byte 4.
        case mp4
        /// Matroska or WebM: the EBML magic 1A 45 DF A3.
        case matroska
        /// The video flag or the TEXB0004 MP4 flag is set but the bytes start like neither.
        case unknown
    }

    /// What the bytes of a level are.
    public enum Payload: Sendable, Equatable {
        /// Raw or block-compressed pixels in the header's format.
        case pixels(TEXPixelFormat)
        /// A complete image file.
        case imageFile(ImageFileType)
        /// A complete video file.
        case video(VideoContainer)
    }

    public struct DecodeOptions: Sendable {
        /// The most bytes a decoded level may take.
        public var byteLimit = TEXImage.defaultDecodedByteLimit
        public init() {}
    }

    /// The names FreeImage gives the format ids found in TEXB0003 and later (RePKG `FreeImageFormat.cs`).
    public static func freeImageFormatName(_ id: Int32) -> String {
        let names: [Int32: String] = [
            -1: "none (raw pixels)", 0: "BMP", 1: "ICO", 2: "JPEG", 3: "JNG", 4: "KOALA", 5: "LBM", 6: "MNG", 7: "PBM",
            8: "PBMRAW", 9: "PCD", 10: "PCX", 11: "PGM", 12: "PGMRAW", 13: "PNG", 14: "PPM", 15: "PPMRAW", 16: "RAS",
            17: "TARGA", 18: "TIFF", 19: "WBMP", 20: "PSD", 21: "CUT", 22: "XBM", 23: "XPM", 24: "DDS", 25: "GIF",
            26: "HDR", 27: "FAXG3", 28: "SGI", 29: "EXR", 30: "J2K", 31: "JP2", 32: "PFM", 33: "PICT", 34: "RAW",
            35: "WEBP (MP4 in RePKG)", 36: "JXR",
        ]
        return names[id] ?? "unknown(\(id))"
    }

    private enum Magic {
        case png, jpeg, gif, bmp, tiff, mp4, matroska
    }

    private static func sniff(_ bytes: Data) -> Magic? {
        let head = [UInt8](bytes.prefix(12))
        func starts(_ pattern: [UInt8]) -> Bool { head.count >= pattern.count && Array(head.prefix(pattern.count)) == pattern }
        if starts([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) { return .png }
        if starts([0xFF, 0xD8, 0xFF]) { return .jpeg }
        if starts(Array("GIF87a".utf8)) || starts(Array("GIF89a".utf8)) { return .gif }
        if head.count >= 12, Array(head[4..<8]) == Array("ftyp".utf8) { return .mp4 }
        if starts([0x1A, 0x45, 0xDF, 0xA3]) { return .matroska }
        if starts([0x49, 0x49, 0x2A, 0x00]) || starts([0x4D, 0x4D, 0x00, 0x2A]) { return .tiff }
        if starts([0x42, 0x4D]) { return .bmp }
        return nil
    }

    /// Classifies a level's bytes: by the video flags first, then by the declared image type, and for
    /// containers that declare raw pixels by the first bytes whenever the size is not exactly that of
    /// the pixels (newer files hide a PNG, JPEG or video there). `bytes` are the expanded bytes.
    func classify(_ bytes: Data, mip: Mip) -> Payload {
        let magic = TEXImage.sniff(bytes)
        func video() -> Payload {
            switch magic {
            case .mp4: return .video(.mp4)
            case .matroska: return .video(.matroska)
            default: return .video(.unknown)
            }
        }
        func picture() -> Payload {
            switch magic {
            case .png: return .imageFile(.png)
            case .jpeg: return .imageFile(.jpeg)
            case .gif: return .imageFile(.gif)
            case .bmp: return .imageFile(.bmp)
            case .tiff: return .imageFile(.tiff)
            default: return .imageFile(.other)
            }
        }
        if flags.contains(.videoTexture) || texb4Reading == .mp4Flag { return video() }
        if let declared = freeImageFormat, declared != -1 {
            // A declared picture that starts like a video is a video.
            if magic == .mp4 || magic == .matroska { return video() }
            return picture()
        }
        if bodyVersion >= 3 {
            let exact = format.storedByteCount(width: mip.width, height: mip.height, depth: mip.depth)
            if exact != bytes.count {
                switch magic {
                case .mp4, .matroska: return video()
                case .png, .jpeg, .gif, .bmp, .tiff: return picture()
                case nil: break
                }
            }
        }
        return .pixels(format)
    }

    /// What already expanded level bytes hold (see `levelBytes(of:)`).
    public func payload(ofLevelBytes bytes: Data, mip: Mip) -> Payload {
        classify(bytes, mip: mip)
    }

    /// What a level holds. A compressed level is expanded to look at its first bytes.
    public func payload(image imageIndex: Int = 0, level: Int = 0, options: DecodeOptions = DecodeOptions()) throws -> Payload {
        let mip = try mip(image: imageIndex, level: level)
        return classify(try levelBytes(of: mip, limit: options.byteLimit), mip: mip)
    }

    /// What a level holds, judged without expanding anything: nil when the level is LZ4-compressed
    /// and only its expanded bytes could tell.
    public func payloadWithoutExpanding(image imageIndex: Int = 0, level: Int = 0) throws -> Payload? {
        let mip = try mip(image: imageIndex, level: level)
        if mip.isLZ4Compressed {
            if flags.contains(.videoTexture) || texb4Reading == .mp4Flag { return .video(.unknown) }
            if let declared = freeImageFormat, declared != -1 { return .imageFile(.other) }
            if bodyVersion < 3 { return .pixels(format) }
            if let size = mip.decompressedSize,
               format.storedByteCount(width: mip.width, height: mip.height, depth: mip.depth) == size {
                return .pixels(format)
            }
            return nil
        }
        return classify(try storedBytes(of: mip), mip: mip)
    }

    /// Decodes one level to RGBA.
    ///
    /// - Raw `RGBA8888` is copied. `RG88` becomes grey with alpha (R, R, R, G) and `R8` opaque grey,
    ///   which is how the official shader helper and RePKG present them.
    /// - `DXT1`, `DXT3`, `DXT5` and `BC7` are decoded in software.
    /// - An embedded image file is decoded by ImageIO, upright (EXIF orientation applied).
    /// - A volume level comes out as its slices stacked from top to bottom.
    /// - A video payload and the pixel formats listed as not decodable throw `WEKitError.unsupported`.
    public func decodeRGBA(image imageIndex: Int = 0, level: Int = 0, options: DecodeOptions = DecodeOptions()) throws -> RGBAImage {
        let mip = try mip(image: imageIndex, level: level)
        let bytes = try levelBytes(of: mip, limit: options.byteLimit)
        switch classify(bytes, mip: mip) {
        case .video(let container):
            throw WEKitError.unsupported("the texture holds a video (\(container.rawValue)), not a picture")
        case .imageFile:
            return try TEXImage.decodeImageFile(bytes, byteLimit: options.byteLimit)
        case .pixels(let pixelFormat):
            guard pixelFormat.isDecodable else {
                throw WEKitError.unsupported("pixel format \(pixelFormat.displayName) cannot be decoded to RGBA")
            }
            let height = mip.height * mip.depth
            guard let needed = pixelFormat.storedByteCount(width: mip.width, height: mip.height, depth: mip.depth),
                  let outputBytes = TEXPixelFormat.rgba8888.storedByteCount(width: mip.width, height: height) else {
                throw WEKitError.invalid("TEX level size \(mip.width)x\(mip.height)x\(mip.depth) overflows")
            }
            guard outputBytes <= options.byteLimit else {
                throw WEKitError.limitExceeded("a decoded level of \(mip.width)x\(height) needs \(outputBytes) bytes, limit \(options.byteLimit)")
            }
            guard bytes.count >= needed else {
                throw WEKitError.truncated("TEX level \(mip.width)x\(mip.height) in \(pixelFormat.displayName) needs \(needed) bytes, \(bytes.count) are stored")
            }
            let pixels: Data
            switch pixelFormat.code {
            case 0: pixels = Data(bytes.prefix(needed))
            case 8: pixels = TEXImage.expand(bytes, pixelCount: mip.width * height, bytesPerPixel: 2)
            case 9: pixels = TEXImage.expand(bytes, pixelCount: mip.width * height, bytesPerPixel: 1)
            case 7: pixels = try TEXImage.decodeBlocks(bytes, width: mip.width, height: mip.height, depth: mip.depth, kind: .bc1)
            case 6: pixels = try TEXImage.decodeBlocks(bytes, width: mip.width, height: mip.height, depth: mip.depth, kind: .bc2)
            case 4: pixels = try TEXImage.decodeBlocks(bytes, width: mip.width, height: mip.height, depth: mip.depth, kind: .bc3)
            case 12: pixels = try TEXImage.decodeBlocks(bytes, width: mip.width, height: mip.height, depth: mip.depth, kind: .bc7)
            default:
                throw WEKitError.unsupported("pixel format \(pixelFormat.displayName) cannot be decoded to RGBA")
            }
            return try RGBAImage(width: mip.width, height: height, pixels: pixels)
        }
    }

    /// The picture for a preview: the first level of the first image, cut to the image size of the
    /// header when the texture is padded. A sprite sheet is returned whole.
    public func decodePreview(options: DecodeOptions = DecodeOptions()) throws -> RGBAImage {
        let full = try decodeRGBA(image: 0, level: 0, options: options)
        guard !isSprite, depth == 1, imageWidth > 0, imageHeight > 0 else { return full }
        guard imageWidth < full.width || imageHeight < full.height else { return full }
        return try full.cropped(width: imageWidth, height: imageHeight)
    }

    /// One frame of a sprite sheet or GIF, cut out of its image and turned upright. The frame's two
    /// edge vectors are followed with nearest-pixel sampling, so frames stored rotated come out straight.
    public func decodeFrame(_ index: Int, options: DecodeOptions = DecodeOptions()) throws -> RGBAImage {
        guard let table = frameTable else { throw WEKitError.notFound("a frame table (the texture is not a sprite)") }
        guard index >= 0, index < table.frames.count else {
            throw WEKitError.notFound("frame \(index) (the texture has \(table.frames.count))")
        }
        let frame = table.frames[index]
        let sheet = try decodeRGBA(image: frame.imageIndex, level: 0, options: options)
        let size = frame.size
        // Checked as floating point first: converting a huge or non-finite value to Int would trap.
        let limit = Float(TEXImage.maximumDimension)
        guard size.width.isFinite, size.height.isFinite, size.width >= 0.5, size.height >= 0.5,
              size.width <= limit, size.height <= limit else {
            throw WEKitError.invalid("frame \(index) has the size \(size.width)x\(size.height)")
        }
        let width = max(1, Int(size.width.rounded()))
        let height = max(1, Int(size.height.rounded()))
        guard width * height * 4 <= options.byteLimit else {
            throw WEKitError.limitExceeded("frame \(index) of \(width)x\(height) is above the limit of \(options.byteLimit) bytes")
        }
        var out = Data(count: width * height * 4)
        let stepX = (Double(frame.width) / Double(width), Double(frame.widthY) / Double(width))
        let stepY = (Double(frame.heightX) / Double(height), Double(frame.height) / Double(height))
        let sheetWidth = Double(sheet.width)
        let sheetHeight = Double(sheet.height)
        out.withUnsafeMutableBytes { (destination: UnsafeMutableRawBufferPointer) in
            sheet.pixels.withUnsafeBytes { (source: UnsafeRawBufferPointer) in
                for v in 0..<height {
                    for u in 0..<width {
                        let fu = Double(u) + 0.5
                        let fv = Double(v) + 0.5
                        let fx = Double(frame.x) + fu * stepX.0 + fv * stepY.0
                        let fy = Double(frame.y) + fu * stepX.1 + fv * stepY.1
                        // A frame that reaches outside its sheet stays transparent there. The
                        // comparison also rejects values too large to convert.
                        guard fx >= 0, fy >= 0, fx < sheetWidth, fy < sheetHeight else { continue }
                        let from = (Int(fy) * sheet.width + Int(fx)) * 4
                        let to = (v * width + u) * 4
                        for channel in 0..<4 { destination[to + channel] = source[from + channel] }
                    }
                }
            }
        }
        return try RGBAImage(width: width, height: height, pixels: out)
    }

    // MARK: Raw formats

    /// R8 to opaque grey, RG88 to grey with alpha.
    private static func expand(_ bytes: Data, pixelCount: Int, bytesPerPixel: Int) -> Data {
        var out = Data(count: pixelCount * 4)
        out.withUnsafeMutableBytes { (destination: UnsafeMutableRawBufferPointer) in
            bytes.withUnsafeBytes { (source: UnsafeRawBufferPointer) in
                guard source.count >= pixelCount * bytesPerPixel else { return }
                for index in 0..<pixelCount {
                    let grey = source[index * bytesPerPixel]
                    destination[index * 4] = grey
                    destination[index * 4 + 1] = grey
                    destination[index * 4 + 2] = grey
                    destination[index * 4 + 3] = bytesPerPixel == 2 ? source[index * 2 + 1] : 255
                }
            }
        }
        return out
    }

    enum BlockKind {
        case bc1, bc2, bc3, bc7
        var bytesPerBlock: Int { self == .bc1 ? 8 : 16 }
    }

    /// Decodes 4x4 blocks with the vendored `bcdec`. Each block is decoded into a 64-byte scratch
    /// buffer and only the part inside the picture is copied, so sizes that are not multiples of
    /// four are safe. The caller has checked that `bytes` holds every block.
    static func decodeBlocks(_ bytes: Data, width: Int, height: Int, depth: Int, kind: BlockKind) throws -> Data {
        let blocksAcross = (width + 3) / 4
        let blocksDown = (height + 3) / 4
        let blockBytes = kind.bytesPerBlock
        let sliceBytes = blocksAcross * blocksDown * blockBytes
        guard width > 0, height > 0, depth > 0, bytes.count >= sliceBytes * depth else {
            throw WEKitError.truncated("block-compressed level \(width)x\(height)x\(depth) needs \(sliceBytes * depth) bytes, \(bytes.count) are stored")
        }
        var out = Data(count: width * height * depth * 4)
        var scratch = [UInt8](repeating: 0, count: 64)
        out.withUnsafeMutableBytes { (destination: UnsafeMutableRawBufferPointer) in
            bytes.withUnsafeBytes { (source: UnsafeRawBufferPointer) in
                guard let sourceBase = source.baseAddress else { return }
                scratch.withUnsafeMutableBytes { (block: UnsafeMutableRawBufferPointer) in
                    guard let blockBase = block.baseAddress else { return }
                    for slice in 0..<depth {
                        for blockY in 0..<blocksDown {
                            for blockX in 0..<blocksAcross {
                                let from = sourceBase + slice * sliceBytes + (blockY * blocksAcross + blockX) * blockBytes
                                switch kind {
                                case .bc1: bcdec_bc1(from, blockBase, 16)
                                case .bc2: bcdec_bc2(from, blockBase, 16)
                                case .bc3: bcdec_bc3(from, blockBase, 16)
                                case .bc7: bcdec_bc7(from, blockBase, 16)
                                }
                                let rows = min(4, height - blockY * 4)
                                let columns = min(4, width - blockX * 4)
                                for row in 0..<rows {
                                    let to = (((slice * height) + blockY * 4 + row) * width + blockX * 4) * 4
                                    // `to + columns * 4` never passes the end: row and column are inside the picture.
                                    UnsafeMutableRawBufferPointer(rebasing: destination[to..<(to + columns * 4)])
                                        .copyMemory(from: UnsafeRawBufferPointer(rebasing: block[(row * 16)..<(row * 16 + columns * 4)]))
                                }
                            }
                        }
                    }
                }
            }
        }
        return out
    }

    // MARK: Embedded image files

    /// Decodes an image file (PNG, JPEG, GIF, BMP, TIFF and whatever else ImageIO reads) to straight RGBA.
    static func decodeImageFile(_ bytes: Data, byteLimit: Int) throws -> RGBAImage {
        guard let source = CGImageSourceCreateWithData(bytes as CFData, nil), CGImageSourceGetCount(source) > 0 else {
            throw WEKitError.decodeFailed("the embedded image is not a format the system can read")
        }
        // A file that is cut short would otherwise decode to a partly empty picture.
        guard CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete else {
            throw WEKitError.decodeFailed("the embedded image is incomplete or damaged")
        }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
        guard let pixelWidth = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let pixelHeight = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
              pixelWidth > 0, pixelHeight > 0 else {
            throw WEKitError.decodeFailed("the embedded image does not state its size")
        }
        guard pixelWidth <= TEXImage.maximumDimension, pixelHeight <= TEXImage.maximumDimension else {
            throw WEKitError.limitExceeded("an embedded image of \(pixelWidth)x\(pixelHeight), limit \(TEXImage.maximumDimension) per side")
        }
        guard pixelWidth * pixelHeight * 4 <= byteLimit else {
            throw WEKitError.limitExceeded("an embedded image of \(pixelWidth)x\(pixelHeight) needs \(pixelWidth * pixelHeight * 4) bytes, limit \(byteLimit)")
        }
        let decodeOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let image = CGImageSourceCreateImageAtIndex(source, 0, decodeOptions) else {
            throw WEKitError.decodeFailed("the embedded image could not be decoded")
        }
        let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        let upright = try rgba(from: image)
        return orientation > 1 && orientation <= 8 ? try oriented(upright, orientation: orientation) : upright
    }

    /// Converts any CGImage to 8-bit RGBA with straight alpha. An RGB image keeps its own colour
    /// space, so its values are not altered; other models (grey, indexed, CMYK) are converted to sRGB.
    private static func rgba(from image: CGImage) throws -> RGBAImage {
        let width = image.width
        let height = image.height
        guard width > 0, height > 0 else { throw WEKitError.decodeFailed("the embedded image is empty") }
        var colorSpace = CGColorSpace(name: CGColorSpace.sRGB)
        if let own = image.colorSpace, own.model == .rgb { colorSpace = own }
        guard let colorSpace,
              let format = vImage_CGImageFormat(bitsPerComponent: 8, bitsPerPixel: 32, colorSpace: colorSpace,
                                                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
                                                renderingIntent: .defaultIntent)
        else {
            throw WEKitError.decodeFailed("no RGBA conversion is available for the embedded image")
        }
        let buffer: vImage_Buffer
        do {
            buffer = try vImage_Buffer(cgImage: image, format: format)
        } catch {
            throw WEKitError.decodeFailed("the embedded image could not be converted to RGBA")
        }
        defer { buffer.free() }
        guard let base = buffer.data, Int(buffer.width) == width, Int(buffer.height) == height, buffer.rowBytes >= width * 4 else {
            throw WEKitError.decodeFailed("the converted image has an unexpected layout")
        }
        var out = Data(capacity: width * height * 4)
        for row in 0..<height {
            out.append(Data(bytesNoCopy: base + row * buffer.rowBytes, count: width * 4, deallocator: .none))
        }
        return try RGBAImage(width: width, height: height, pixels: out)
    }

    /// Applies an EXIF orientation (2 to 8) so that the picture is upright.
    static func oriented(_ image: RGBAImage, orientation: Int) throws -> RGBAImage {
        let swapsAxes = orientation >= 5
        let width = swapsAxes ? image.height : image.width
        let height = swapsAxes ? image.width : image.height
        var out = Data(count: width * height * 4)
        let sourceWidth = image.width
        let sourceHeight = image.height
        out.withUnsafeMutableBytes { (destination: UnsafeMutableRawBufferPointer) in
            image.pixels.withUnsafeBytes { (source: UnsafeRawBufferPointer) in
                for y in 0..<height {
                    for x in 0..<width {
                        // Where the upright pixel (x, y) lies in the stored picture.
                        let sx: Int
                        let sy: Int
                        switch orientation {
                        case 2: (sx, sy) = (sourceWidth - 1 - x, y)
                        case 3: (sx, sy) = (sourceWidth - 1 - x, sourceHeight - 1 - y)
                        case 4: (sx, sy) = (x, sourceHeight - 1 - y)
                        case 5: (sx, sy) = (y, x)
                        case 6: (sx, sy) = (y, sourceHeight - 1 - x)
                        case 7: (sx, sy) = (sourceWidth - 1 - y, sourceHeight - 1 - x)
                        case 8: (sx, sy) = (sourceWidth - 1 - y, x)
                        default: (sx, sy) = (x, y)
                        }
                        let from = (sy * sourceWidth + sx) * 4
                        let to = (y * width + x) * 4
                        for channel in 0..<4 { destination[to + channel] = source[from + channel] }
                    }
                }
            }
        }
        return try RGBAImage(width: width, height: height, pixels: out)
    }
}
