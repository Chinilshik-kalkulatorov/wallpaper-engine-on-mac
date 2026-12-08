import AgentCore
import AppKit
import CoreImage
import ImageIO
import QuartzCore

/// Round 3 of 1.0.0 (capability `image`): a still picture as wallpaper, Wallpaper Engine's
/// «Открыть фоновое изображение». One picture file (png, jpg, heic, gif) is decoded once and
/// shown in a layer with the scaling and the placement of a video (`ScalingGeometry`: `fill`,
/// `fit`, `stretch`, `center`, `free`, `position`, `panX`, `panY`, `zoom`), its background
/// colour, the mirror, the colour settings and the image filter. A gif with several frames plays
/// them with their own delays, looped (`rate` sets its speed); every other file shows its first
/// picture. Nothing runs while it shows a still picture: no timer, no process.
@MainActor
public final class ImageRenderer: WallpaperRenderer {
    public let kind = "image"
    private let file: URL
    private var target: RenderTarget?
    private var options: PlaybackOptions
    private let container = SceneContainerLayer()
    private let layer = CALayer()
    /// Increment 7's span: further containers showing the same picture.
    private var mirrors: [(container: SceneContainerLayer, layer: CALayer)] = []
    private var picture: DecodedPicture?
    private var wantsPlay = false
    private var tornDown = false
    private var notes: [String] = []
    /// The Wallpaper Engine assets folder (the colour tables of the image filter); nil: none.
    private let assets: URL?
    private var filters: [CIFilter] = []
    private var table: ColourTable?
    private var filtersHandler: (@MainActor () -> Void)?

    /// The largest side a decoded picture gets: one and a half times the display's larger side in
    /// pixels (`fill` crops, `free` may zoom), never more than 8192. A gif's frames together may
    /// take at most `maximumAnimationBytes`; beyond that only its first picture shows.
    static let maximumSide = 8192
    static let maximumAnimationBytes = 256 << 20
    static let maximumFrames = 600

    public init(file: URL, target: RenderTarget? = nil, options: PlaybackOptions? = nil, assets: URL? = nil) {
        self.file = file
        self.target = target
        self.assets = assets
        self.options = options ?? OptionChanges().resolved(defaultFPS: target?.frameRate ?? 30)
        layer.contentsGravity = .resize
        layer.actions = ["bounds": NSNull(), "position": NSNull(), "frame": NSNull(), "contents": NSNull()]
        container.isOpaque = true
        container.masksToBounds = true
        container.addSublayer(layer)
        applyLayerOptions()
        if self.options.filterActive { table = try? readTable(self.options.filter) }
        filters = ColourPass.filters(for: self.options, table: table)
    }

    public var presentation: RendererPresentation { .layer(container) }

    // MARK: Load

    public func prepare() async throws -> RendererLoadResult {
        let file = self.file
        let largest = target.map { max($0.pixelWidth, $0.pixelHeight) } ?? 2048
        let side = min(Self.maximumSide, max(256, Int(Double(largest) * 1.5)))
        let bytes = Self.maximumAnimationBytes, count = Self.maximumFrames
        // Decoding a large picture takes a moment: off the main thread, with the time limit of a player.
        let decoded = await Deadline.run(seconds: TimeLimits.playerLoad) { () -> Result<DecodedPicture, RendererError> in
            ImageDecoding.decode(file, maximumSide: side, maximumAnimationBytes: bytes, maximumFrames: count)
        }
        guard !tornDown else { throw RendererError("replaced by a newer request") }
        guard let decoded else { throw RendererError("the picture could not be read within \(Int(TimeLimits.playerLoad)) s") }
        let picture = try decoded.get()
        self.picture = picture
        notes += picture.notes
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.contents = picture.frames.first
        for mirror in mirrors { mirror.layer.contents = picture.frames.first }
        CATransaction.commit()
        applyLayerOptions()
        installAnimation()
        return RendererLoadResult(notes: picture.notes)
    }

    /// A gif of several frames: one discrete key-frame animation of the contents, looped; its
    /// speed is the option `rate`, and it stands still while the wallpaper is held.
    private func installAnimation() {
        guard let picture, picture.frames.count > 1 else { return }
        let total = picture.delays.reduce(0, +)
        var times: [NSNumber] = []
        var elapsed = 0.0
        for delay in picture.delays {
            times.append(NSNumber(value: elapsed / total))
            elapsed += delay
        }
        for target in [layer] + mirrors.map(\.layer) {
            let animation = CAKeyframeAnimation(keyPath: "contents")
            animation.values = picture.frames
            animation.keyTimes = times
            animation.calculationMode = .discrete
            animation.duration = total
            animation.repeatCount = .infinity
            animation.isRemovedOnCompletion = false
            target.add(animation, forKey: "frames")
        }
        applySpeed()
    }

    /// The animation runs at `rate` while the wallpaper plays and stands still while it is held.
    private func applySpeed() {
        guard picture?.animated == true else { return }
        for target in [layer] + mirrors.map(\.layer) {
            let speed = Float(wantsPlay ? options.rate : 0)
            guard target.speed != speed else { continue }
            let now = target.convertTime(CACurrentMediaTime(), from: nil)
            target.timeOffset = now
            target.beginTime = CACurrentMediaTime()
            target.speed = speed
        }
    }

    // MARK: Colour settings and image filter

    public var contentFilters: [CIFilter] { filters }

    public func setContentFiltersHandler(_ handler: @escaping @MainActor () -> Void) {
        filtersHandler = handler
    }

    private var offersFilter: Bool {
        guard let assets else { return false }
        return !ColourTable.names(assets: assets).isEmpty
    }

    private func readTable(_ name: String) throws -> ColourTable {
        guard let assets else { throw RendererError("no colour table can be read: the Wallpaper Engine base files are not available", code: .invalidProperty) }
        if let table, table.name == name { return table }
        do {
            return try ColourTable.load(assets: assets, name: name)
        } catch {
            throw RendererError("\(error)", code: .invalidProperty)
        }
    }

    // MARK: Playback options

    private var pictureSize: CGSize {
        guard let picture else { return CGSize(width: 1, height: 1) }
        return CGSize(width: max(1, picture.width), height: max(1, picture.height))
    }

    private func pictureRect(in bounds: CGSize) -> CGRect {
        ScalingGeometry.contentRect(mode: options.scalingMode, content: pictureSize, bounds: bounds,
                                    pixelsPerPoint: target?.scale ?? 1, placement: options.placement)
    }

    private func applyLayerOptions() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        container.backgroundColor = options.backgroundColour
        container.sublayerTransform = options.flip ? CATransform3DMakeScale(-1, 1, 1) : CATransform3DIdentity
        container.placement = { [weak self] bounds in
            MainActor.assumeIsolated { self?.pictureRect(in: bounds.size) ?? bounds }
        }
        container.setNeedsLayout()
        container.layoutIfNeeded()
        for mirror in mirrors {
            mirror.container.backgroundColor = container.backgroundColor
            mirror.container.sublayerTransform = container.sublayerTransform
            mirror.container.placement = container.placement
            mirror.container.setNeedsLayout()
            mirror.container.layoutIfNeeded()
        }
        CATransaction.commit()
    }

    public var optionSupport: OptionSupport {
        var support = OptionSupport(scaling: .live, background: .live, flip: .live)
        // Only frames that move have a speed.
        support.rate = picture?.animated == true ? .live : .none
        support.setColour(.live)
        support.setFilter(offersFilter ? .live : .none)
        support.setPlacement(mode: options.scalingMode)
        return support
    }

    public func setOptions(_ new: PlaybackOptions, changed: [String]) async throws -> OptionOutcome {
        guard !tornDown else { throw RendererError("the wallpaper is gone") }
        var newTable = table
        if new.filterActive {
            guard offersFilter else {
                throw RendererError("option \"filter\": the Wallpaper Engine base files hold no colour tables here (assets/materials/lut)",
                                    code: .invalidProperty)
            }
            newTable = try readTable(new.filter)
        }
        options = new
        if changed.contains(where: { PlaybackOptions.engineNames.contains($0) }) {
            table = newTable
            filters = ColourPass.filters(for: new, table: new.filterActive ? newTable : nil)
            filtersHandler?()
        }
        applyLayerOptions()
        applySpeed()
        return OptionOutcome()
    }

    public func makeMirror() -> CALayer? {
        guard !tornDown else { return nil }
        let mirror = CALayer()
        mirror.contentsGravity = .resize
        mirror.actions = layer.actions
        mirror.contents = layer.contents
        let box = SceneContainerLayer()
        box.isOpaque = true
        box.masksToBounds = true
        box.addSublayer(mirror)
        mirrors.append((box, mirror))
        applyLayerOptions()
        if let animation = layer.animation(forKey: "frames") {
            mirror.add(animation, forKey: "frames")
            mirror.speed = layer.speed
            mirror.timeOffset = layer.timeOffset
            mirror.beginTime = layer.beginTime
        }
        return box
    }

    // MARK: Pause policy

    public func pause(keepPicture: Bool) {
        guard !tornDown else { return }
        wantsPlay = false
        applySpeed()
    }

    public func resume() {
        guard !tornDown else { return }
        wantsPlay = true
        applySpeed()
    }

    /// A still picture "advances" while it is not held: there is nothing else that could stop.
    public var isAdvancing: Bool { !tornDown && picture != nil && wantsPlay }

    public var position: Double { 0 }
    public var loopCount: Int { 0 }

    public func applyProperties(changed: PropertyPayload, all: PropertyPayload) async throws {
        throw RendererError("a picture has no properties that can change what it shows")
    }

    public func setMuted(_ muted: Bool) async throws -> MuteOutcome {
        // A picture has no sound: whatever the switch says, nothing changes.
        .live
    }

    public var wantsPointer: Bool { false }
    public func pointerMoved(to point: CGPoint) {}

    public var status: RendererStatus {
        let bounds = container.bounds.size.width > 0 ? container.bounds.size : (target?.pointSize ?? .zero)
        let rect = pictureRect(in: bounds)
        func rounded(_ value: Double) -> Double { (value * 100).rounded() / 100 }
        let image = ImageStatus(file: file.path, width: picture?.width ?? 0, height: picture?.height ?? 0,
                                originalWidth: picture?.originalWidth ?? 0, originalHeight: picture?.originalHeight ?? 0,
                                frames: picture?.frames.count ?? 0, animated: picture?.animated ?? false,
                                pictureX: rounded(rect.minX), pictureY: rounded(rect.minY),
                                pictureWidth: rounded(rect.width), pictureHeight: rounded(rect.height), flipped: options.flip)
        var status = RendererStatus(kind: kind, notes: notes)
        status.image = image
        return status
    }

    public var failure: String? { nil }
    public func refreshStatus(limit: TimeInterval) async {}
    public func checkHealth() async {}

    public func targetChanged(_ target: RenderTarget) {
        self.target = target
        applyLayerOptions()
    }

    public func teardown() {
        guard !tornDown else { return }
        tornDown = true
        layer.removeAllAnimations()
        layer.contents = nil
        layer.removeFromSuperlayer()
        container.removeFromSuperlayer()
        for mirror in mirrors {
            mirror.layer.removeAllAnimations()
            mirror.layer.contents = nil
            mirror.container.removeFromSuperlayer()
        }
        mirrors = []
        picture = nil
    }
}

/// A decoded picture: its frames at the size they are shown with, and a gif's delays.
final class DecodedPicture: @unchecked Sendable {
    let frames: [CGImage]
    let delays: [Double]
    let width: Int
    let height: Int
    let originalWidth: Int
    let originalHeight: Int
    let notes: [String]
    var animated: Bool { frames.count > 1 }

    init(frames: [CGImage], delays: [Double], originalWidth: Int, originalHeight: Int, notes: [String]) {
        self.frames = frames
        self.delays = delays
        width = frames.first?.width ?? 0
        height = frames.first?.height ?? 0
        self.originalWidth = originalWidth
        self.originalHeight = originalHeight
        self.notes = notes
    }
}

enum ImageDecoding {
    /// Reads the file with ImageIO: the first picture (turned the way its orientation says),
    /// scaled down so that its larger side is at most `maximumSide`; for a gif of several frames
    /// every frame and its delay, as long as they fit `maximumAnimationBytes` and `maximumFrames`.
    static func decode(_ url: URL, maximumSide: Int, maximumAnimationBytes: Int, maximumFrames: Int) -> Result<DecodedPicture, RendererError> {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            return .failure(RendererError("the file could not be opened as a picture: \(url.path)", code: .unsupportedMedia))
        }
        let count = CGImageSourceGetCount(source)
        guard count > 0 else {
            return .failure(RendererError("the file holds no picture ImageIO can read: \(url.path)", code: .unsupportedMedia))
        }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
        let originalWidth = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
        let originalHeight = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceShouldCacheImmediately: true,
                                        kCGImageSourceThumbnailMaxPixelSize: max(1, min(maximumSide, max(originalWidth, originalHeight, 1)))]
        func frame(_ index: Int) -> CGImage? {
            CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary)
        }
        guard let first = frame(0) else {
            return .failure(RendererError("the picture could not be decoded: \(url.path)", code: .unsupportedMedia))
        }
        var notes: [String] = []
        if max(originalWidth, originalHeight) > max(first.width, first.height) {
            notes.append("the picture of \(originalWidth)x\(originalHeight) pixels is shown from a copy of \(first.width)x\(first.height)")
        }
        let isGIF = (CGImageSourceGetType(source) as String?) == "com.compuserve.gif"
        guard isGIF, count > 1 else {
            if count > 1 { notes.append("the file holds \(count) pictures; the first is shown") }
            return .success(DecodedPicture(frames: [first], delays: [1], originalWidth: originalWidth, originalHeight: originalHeight, notes: notes))
        }
        let frameBytes = first.width * first.height * 4
        let fitting = min(count, maximumFrames, max(1, maximumAnimationBytes / max(frameBytes, 1)))
        guard fitting == count else {
            notes.append("the gif has \(count) frames of \(first.width)x\(first.height) pixels, more than the \(fitting) that fit; its first frame is shown still")
            return .success(DecodedPicture(frames: [first], delays: [1], originalWidth: originalWidth, originalHeight: originalHeight, notes: notes))
        }
        var frames = [first]
        var delays = [delay(source, 0)]
        for index in 1..<count {
            guard let image = frame(index) else {
                notes.append("frame \(index) of the gif could not be decoded; the frames before it play")
                break
            }
            frames.append(image)
            delays.append(delay(source, index))
        }
        return .success(DecodedPicture(frames: frames, delays: delays, originalWidth: originalWidth, originalHeight: originalHeight, notes: notes))
    }

    /// A frame's delay in seconds; as browsers do, a delay under 0.02 s counts as 0.1 s.
    static func delay(_ source: CGImageSource, _ index: Int) -> Double {
        let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
        let gif = properties?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
        let value = (gif?[kCGImagePropertyGIFUnclampedDelayTime] as? NSNumber)?.doubleValue
            ?? (gif?[kCGImagePropertyGIFDelayTime] as? NSNumber)?.doubleValue ?? 0.1
        return value < 0.02 ? 0.1 : value
    }
}
