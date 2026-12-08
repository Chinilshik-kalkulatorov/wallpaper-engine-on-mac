import AVFoundation
import CoreGraphics
import Foundation
import ImageIO

// Previews of the grid beyond a still picture: an animated preview (`preview.gif`) that plays
// while the pointer is over its tile, and a frame of its own video for a video wallpaper that
// ships no preview. Both are decoded off the main thread; what is decoded is bounded here, before
// anything is kept in memory.

/// How much of an animated preview is decoded.
public struct AnimationLimits: Sendable, Equatable {
    /// The long side of a decoded frame, in pixels (the tile at two pixels per point).
    public var maxPixelSize = 380
    /// The decoded bytes of all frames together, at most.
    public var byteBudget = 16 << 20
    /// The frames kept, at most.
    public var maxFrames = 120
    /// A file larger than this is not opened.
    public var maxFileBytes = 48 << 20
    /// The pixels of one source frame at most. ImageIO decodes a GIF frame whole before it
    /// scales it, whatever thumbnail size is asked for, so this bounds what a decode holds for a
    /// moment beyond `byteBudget` (see `PreviewDecoding`).
    public var maxSourcePixels = PreviewDecoding.maxWholePixels

    public init() {}
}

/// What reading a preview picture costs while it is read, and the bound on it.
///
/// ImageIO makes a thumbnail of most formats in strips, but decodes a GIF frame whole first:
/// measured on this Mac with a 380-pixel thumbnail, an 8000 x 8000 JPEG peaked at 8 MB, PNG at
/// 15 MB and HEIC at 13 MB, 4000 x 4000 TIFF and BMP at 6 MB, while a 4000 x 4000 GIF peaked at
/// 133 MB (about 8 bytes per pixel) and an 8000 x 8000 GIF at 517 to 774 MB. A picture of a type
/// that decodes whole, or of a type that was not measured, is therefore read only up to
/// `maxWholePixels`, and such reads go one at a time (`PreviewDecodeGate`).
public enum PreviewDecoding {
    /// 3840 x 2160: a 4K frame, about 66 MB while it is decoded.
    public static let maxWholePixels = 3840 * 2160
    /// The bytes per pixel a whole decode holds at its peak (the frame and its composited copy).
    static let wholeDecodeBytesPerPixel = 8
    /// The types ImageIO was measured to read in strips.
    static let readInStrips: Set<String> = ["public.jpeg", "public.png", "public.heic", "public.tiff", "com.microsoft.bmp"]

    /// What a decode of a picture of this type and size holds at once beyond the thumbnail; 0
    /// for a type that is read in strips.
    public static func wholeDecodeBytes(type: String, width: Int, height: Int) -> Int {
        if readInStrips.contains(type) { return 0 }
        let (pixels, tooMany) = max(0, width).multipliedReportingOverflow(by: max(0, height))
        if tooMany { return Int.max }
        let (bytes, tooLarge) = pixels.multipliedReportingOverflow(by: wholeDecodeBytesPerPixel)
        return tooLarge ? Int.max : bytes
    }

    /// True when a picture of this type and size may be read: one that is read in strips always,
    /// one that is decoded whole up to `maxWholePixels`.
    public static func admits(type: String, width: Int, height: Int, maxWholePixels: Int = PreviewDecoding.maxWholePixels) -> Bool {
        if readInStrips.contains(type) { return true }
        guard width > 0, height > 0 else { return false }
        let (pixels, overflow) = width.multipliedReportingOverflow(by: height)
        return !overflow && pixels <= maxWholePixels
    }

    /// The pixel size ImageIO reports for one picture of a source, without decoding it.
    static func size(of source: CGImageSource, at index: Int) -> (width: Int, height: Int)? {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return (width, height)
    }

    /// True when the picture at `index` may be decoded: its size is known and within the bound
    /// for its type.
    static func admits(_ source: CGImageSource, at index: Int, maxWholePixels: Int) -> Bool {
        let type = (CGImageSourceGetType(source) as String?) ?? ""
        guard let size = size(of: source, at: index) else { return readInStrips.contains(type) }
        return admits(type: type, width: size.width, height: size.height, maxWholePixels: maxWholePixels)
    }

    /// True for a file whose reading decodes whole pictures (a GIF, or a type that was not
    /// measured): such reads are made one at a time. Only the header is read.
    public static func decodesWhole(path: String) -> Bool {
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return false }
        return !readInStrips.contains((CGImageSourceGetType(source) as String?) ?? "")
    }

    /// A still thumbnail of the first picture of a file, at most `maxPixelSize` on its long
    /// side. Nil for a file over `maxFileBytes`, one ImageIO cannot read, or one whose decode
    /// would hold more than the bound for its type.
    public static func thumbnail(path: String, maxPixelSize: Int, maxFileBytes: Int = 64 << 20, maxWholePixels: Int = PreviewDecoding.maxWholePixels) -> CGImage? {
        let url = URL(fileURLWithPath: path)
        if let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size > maxFileBytes { return nil }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(source) > 0, admits(source, at: 0, maxWholePixels: maxWholePixels) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}

/// Lets one preview that is decoded whole (a GIF) be read at a time, so that the grid filling
/// with GIF previews, or a still and an animation of the same tile, do not decode together.
public actor PreviewDecodeGate {
    public static let shared = PreviewDecodeGate()
    private var busy = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    public func enter() async {
        if !busy {
            busy = true
            return
        }
        await withCheckedContinuation { waiting.append($0) }
    }

    public func leave() {
        if waiting.isEmpty {
            busy = false
        } else {
            waiting.removeFirst().resume()
        }
    }
}

/// What will be decoded of an animation with `sourceFrames` frames of `sourceWidth` x
/// `sourceHeight` pixels: every `step`-th frame, scaled down, so that the frames together stay
/// within the limits. The delays of the frames that are left out are added to the one before
/// them, so the animation keeps its speed.
public struct AnimationPlan: Sendable, Equatable {
    public let width: Int
    public let height: Int
    /// Four bytes per pixel.
    public let bytesPerFrame: Int
    public let step: Int
    public let frameCount: Int

    public var totalBytes: Int { bytesPerFrame * frameCount }

    /// The indexes of the source frames that are decoded.
    public func sourceIndexes(of sourceFrames: Int) -> [Int] {
        Array(stride(from: 0, to: sourceFrames, by: step).prefix(frameCount))
    }

    /// Nil when there is nothing to animate (fewer than two frames, a size that is none) or when
    /// two frames do not fit the budget: the tile then keeps its still picture.
    public static func make(sourceFrames: Int, sourceWidth: Int, sourceHeight: Int, limits: AnimationLimits = AnimationLimits()) -> AnimationPlan? {
        guard sourceFrames >= 2, sourceWidth > 0, sourceHeight > 0, limits.maxPixelSize > 0 else { return nil }
        guard sourceWidth <= 1 << 16, sourceHeight <= 1 << 16, sourceWidth * sourceHeight <= limits.maxSourcePixels else { return nil }
        let long = max(sourceWidth, sourceHeight)
        let scale = min(1, Double(limits.maxPixelSize) / Double(long))
        let width = max(1, Int((Double(sourceWidth) * scale).rounded()))
        let height = max(1, Int((Double(sourceHeight) * scale).rounded()))
        let bytes = width * height * 4
        let affordable = min(limits.maxFrames, limits.byteBudget / bytes)
        guard affordable >= 2 else { return nil }
        let step = (sourceFrames + affordable - 1) / affordable
        let count = (sourceFrames + step - 1) / step
        guard count >= 2 else { return nil }
        return AnimationPlan(width: width, height: height, bytesPerFrame: bytes, step: step, frameCount: count)
    }

    /// The time a frame stays, from what its file says: a delay that is missing or shorter than
    /// 11 ms is 100 ms, as browsers show it; no frame stays longer than five seconds.
    public static func delay(_ declared: Double?) -> Double {
        guard let declared, declared.isFinite, declared >= 0.011 else { return 0.1 }
        return min(declared, 5)
    }
}

/// The decoded frames of an animated preview.
public struct AnimatedPreview: @unchecked Sendable {
    public let frames: [CGImage]
    /// Seconds each frame stays; as many as there are frames.
    public let delays: [Double]
    /// The bytes the frames take in memory.
    public let cost: Int

    public var duration: Double { delays.reduce(0, +) }

    /// True for a file that may be an animated preview, by its name alone (nothing is opened).
    public static func mayAnimate(path: String) -> Bool {
        URL(fileURLWithPath: path).pathExtension.lowercased() == "gif"
    }

    /// Reads a GIF and decodes what `AnimationPlan` allows. Nil for a file that is no GIF, has
    /// one frame, is too large (the file, or a frame by its pixels: `maxSourcePixels`), or when
    /// `shouldStop` says so in the middle (the pointer left). Meant for a background thread; the
    /// caller lets one such decode run at a time (`PreviewDecodeGate`).
    public static func decode(path: String, limits: AnimationLimits = AnimationLimits(), shouldStop: () -> Bool = { false }) -> AnimatedPreview? {
        let url = URL(fileURLWithPath: path)
        guard let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size > 0, size <= limits.maxFileBytes else { return nil }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        guard (CGImageSourceGetType(source) as String?) == "com.compuserve.gif" else { return nil }
        let count = CGImageSourceGetCount(source)
        guard count >= 2, let first = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = first[kCGImagePropertyPixelWidth] as? Int, let height = first[kCGImagePropertyPixelHeight] as? Int,
              let plan = AnimationPlan.make(sourceFrames: count, sourceWidth: width, sourceHeight: height, limits: limits) else { return nil }
        func declaredDelay(_ index: Int) -> Double? {
            guard let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
                  let gif = properties[kCGImagePropertyGIFDictionary] as? [CFString: Any] else { return nil }
            let unclamped = (gif[kCGImagePropertyGIFUnclampedDelayTime] as? NSNumber)?.doubleValue
            if let unclamped, unclamped > 0 { return unclamped }
            return (gif[kCGImagePropertyGIFDelayTime] as? NSNumber)?.doubleValue
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: limits.maxPixelSize,
        ]
        var frames: [CGImage] = []
        var delays: [Double] = []
        var cost = 0
        for index in plan.sourceIndexes(of: count) {
            if shouldStop() { return nil }
            // Every frame is decoded whole before it is scaled: one that says it is larger than
            // the first is not decoded at all.
            guard PreviewDecoding.admits(source, at: index, maxWholePixels: limits.maxSourcePixels) else { return nil }
            guard let frame = CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary) else { break }
            let bytes = frame.bytesPerRow * frame.height
            // The plan counts four bytes per pixel; a frame that is laid out wider still has to fit.
            if cost + bytes > limits.byteBudget { break }
            var stays = 0.0
            for skipped in index..<min(index + plan.step, count) { stays += AnimationPlan.delay(declaredDelay(skipped)) }
            frames.append(frame)
            delays.append(min(stays, 5))
            cost += bytes
        }
        guard frames.count >= 2 else { return nil }
        return AnimatedPreview(frames: frames, delays: delays, cost: cost)
    }
}

/// Frames of videos that ship no preview picture, kept as JPEG files in a folder of the library's
/// cache. Nothing is ever written into an item.
public struct VideoFrameCache: Sendable {
    public let directory: URL
    /// The long side of a kept frame, in pixels.
    public var maxPixelSize = 640
    /// What the folder may hold; the frames used longest ago go first.
    public var maximumBytes: Int64 = 64 << 20

    public init(directory: URL) {
        self.directory = directory.standardizedFileURL
    }

    /// The name of the frame of one video file: made of the place, the size and the time of the
    /// file, so a video that was replaced gets a new frame and no name can leave the folder.
    public static func fileName(videoPath: String, size: Int64, modified: Double) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in videoPath.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return String(format: "%016llx-%lld-%lld.jpg", hash, size, Int64(modified.rounded(.down)))
    }

    func file(for videoPath: String) -> URL? {
        let url = URL(fileURLWithPath: videoPath)
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]), let size = values.fileSize else { return nil }
        let name = VideoFrameCache.fileName(videoPath: url.standardizedFileURL.path, size: Int64(size),
                                            modified: values.contentModificationDate?.timeIntervalSince1970 ?? 0)
        return directory.appendingPathComponent(name)
    }

    /// The frame that was made earlier for this very file, when it is still there.
    public func cachedFrame(for videoPath: String) -> URL? {
        guard let file = file(for: videoPath), FileManager.default.fileExists(atPath: file.path) else { return nil }
        // Counts as used now, for `evict`.
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
        return file
    }

    /// The moment of a video a frame is taken from: a tenth of the way in, at most three seconds,
    /// so that a fade-in from black is behind it.
    public static func frameTime(duration: Double) -> Double {
        guard duration.isFinite, duration > 0 else { return 0 }
        return min(duration * 0.1, 3)
    }

    /// Makes the frame of a video file with AVFoundation and stores it. One frame is made at a
    /// time. Throws when AVFoundation cannot read the file (a WebM file, for example).
    public func makeFrame(for videoPath: String) async throws -> URL {
        guard let target = file(for: videoPath) else { throw CocoaError(.fileReadNoSuchFile) }
        await VideoFrameGate.shared.enter()
        defer { Task { await VideoFrameGate.shared.leave() } }
        if FileManager.default.fileExists(atPath: target.path) { return target }
        let asset = AVURLAsset(url: URL(fileURLWithPath: videoPath))
        let duration = try await asset.load(.duration).seconds
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxPixelSize, height: maxPixelSize)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 2, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 2, preferredTimescale: 600)
        let moment = CMTime(seconds: VideoFrameCache.frameTime(duration: duration), preferredTimescale: 600)
        let image = try await generator.image(at: moment).image
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let draft = directory.appendingPathComponent(".draft-\(UUID().uuidString).jpg")
        guard let destination = CGImageDestinationCreateWithURL(draft as CFURL, "public.jpeg" as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.82] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            try? FileManager.default.removeItem(at: draft)
            throw CocoaError(.fileWriteUnknown)
        }
        do {
            try FileManager.default.moveItem(at: draft, to: target)
        } catch {
            try? FileManager.default.removeItem(at: draft)
            if !FileManager.default.fileExists(atPath: target.path) { throw error }
        }
        evict()
        return target
    }

    /// True for a name this cache gives a frame: 16 hexadecimal digits, `-`, digits, `-`,
    /// digits, `.jpg` (`fileName`).
    public static func isFrameName(_ name: String) -> Bool {
        guard name.hasSuffix(".jpg") else { return false }
        let parts = name.dropLast(4).split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 16, parts[0].allSatisfy(\.isHexDigit), parts[0].allSatisfy(\.isASCII) else { return false }
        return parts[1...].allSatisfy { !$0.isEmpty && $0.allSatisfy { $0.isASCII && $0.isNumber } }
    }

    /// True for a draft `makeFrame` writes before it moves it into place (`.draft-<uuid>.jpg`).
    static func isDraftName(_ name: String) -> Bool {
        name.hasPrefix(".draft-") && name.hasSuffix(".jpg")
    }

    /// Removes the frames used longest ago until the folder is within `maximumBytes`, and drafts
    /// older than a minute (left by a crash between writing and moving one). Only files this
    /// cache names (`isFrameName`, `isDraftName`) are counted or removed.
    public func evict() {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
        guard let listed = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys) else { return }
        var entries: [(url: URL, size: Int64, used: Date)] = []
        let stale = Date().addingTimeInterval(-60)
        for url in listed {
            let name = url.lastPathComponent
            let values = try? url.resourceValues(forKeys: Set(keys))
            if VideoFrameCache.isDraftName(name) {
                if let written = values?.contentModificationDate, written < stale { try? FileManager.default.removeItem(at: url) }
                continue
            }
            guard VideoFrameCache.isFrameName(name) else { continue }
            entries.append((url, Int64(values?.fileSize ?? 0), values?.contentModificationDate ?? .distantPast))
        }
        var total = entries.reduce(0) { $0 + $1.size }
        for entry in entries.sorted(by: { $0.used < $1.used }) where total > maximumBytes {
            if (try? FileManager.default.removeItem(at: entry.url)) != nil { total -= entry.size }
        }
    }
}

/// Lets one video frame be made at a time: decoding several videos at once is more memory than
/// this Mac has to spare.
actor VideoFrameGate {
    static let shared = VideoFrameGate()
    private var busy = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func enter() async {
        if !busy {
            busy = true
            return
        }
        await withCheckedContinuation { waiting.append($0) }
    }

    func leave() {
        if waiting.isEmpty {
            busy = false
        } else {
            waiting.removeFirst().resume()
        }
    }
}
