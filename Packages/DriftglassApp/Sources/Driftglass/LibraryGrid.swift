import AppKit
import LibraryKit
import DriftglassCore
import ImageIO

/// The frames of an animated preview, ready to draw.
@MainActor
final class AnimationFrames {
    let images: [NSImage]
    let delays: [Double]

    init(images: [NSImage], delays: [Double]) {
        self.images = images
        self.delays = delays
    }
}

/// Tells a decoding that runs in the background that nobody waits for it any more.
final class StopFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var stopped = false

    func stop() { lock.withLock { stopped = true } }
    var isStopped: Bool { lock.withLock { stopped } }
}

/// Preview images of the items, scaled down once and kept in memory, within a strict bound.
///
/// A tile shows 188 x 106 points, 376 x 212 pixels on this Mac's display: the pictures are made no
/// larger than that needs. What is kept is bounded by its bytes in memory, not only by its number:
/// 600 pictures of 480 pixels measured 546 MB, which a Mac with 8 GB that is already swapping
/// cannot spare. A picture that has left the cache is read again when its tile comes back.
///
/// The frames of an animated preview (a tile the pointer is over) and the frame made of a video
/// that ships no preview are kept in the same cache under the same bound: an animation is one
/// entry that costs what all its frames take, at most `AnimationLimits.byteBudget`.
@MainActor
final class ThumbnailStore {
    /// The long side of a thumbnail, in pixels: the tile at two pixels per point.
    nonisolated static let maxPixelSize = 380
    /// The bytes of pictures kept at most (their decoded size: bytes per row times rows).
    /// 1.1.1 touch-up: every animated preview in view plays, so the frames of several are kept.
    nonisolated static let costLimit = 160 << 20
    nonisolated static let countLimit = 256

    private enum Picture {
        case still(NSImage)
        case animation(AnimationFrames)
    }

    private var cache = BoundedCache<String, Picture>(costLimit: ThumbnailStore.costLimit, countLimit: ThumbnailStore.countLimit)
    private var failed = Set<String>()
    private var waiting: [String: [@MainActor (NSImage?) -> Void]] = [:]
    private var waitingAnimations: [String: [@MainActor (AnimationFrames?) -> Void]] = [:]
    /// Where frames of videos without a preview are kept on disk; nil: none are made.
    var frameCache: VideoFrameCache?
    var animationLimits = AnimationLimits()
    /// Previews that are still being read.
    var pendingCount: Int { waiting.count + waitingAnimations.count }
    /// What the kept pictures take in memory, and how many they are.
    var cachedBytes: Int { cache.totalCost }
    var cachedCount: Int { cache.count }
    func isCached(_ path: String) -> Bool { cache.contains(path) }
    static func animationKey(_ path: String) -> String { "animation:" + path }
    static func frameKey(_ videoPath: String) -> String { "frame:" + videoPath }

    private func still(_ key: String) -> NSImage? {
        if case .still(let image)? = cache.value(for: key) { return image }
        return nil
    }

    /// The preview when it is already in memory. Otherwise nil, and `completion` is called once it
    /// has been read (with nil when the file is not a picture).
    func image(for path: String, completion: @escaping @MainActor (NSImage?) -> Void) -> NSImage? {
        if let cached = still(path) { return cached }
        if failed.contains(path) { return nil }
        if waiting[path] != nil {
            waiting[path]?.append(completion)
            return nil
        }
        waiting[path] = [completion]
        Task.detached(priority: .utility) { [weak self] in
            // A picture that is decoded whole (a GIF) waits for any other such decode to end.
            let whole = PreviewDecoding.decodesWhole(path: path)
            if whole { await PreviewDecodeGate.shared.enter() }
            let made = Handoff(value: ThumbnailStore.makeThumbnail(path: path))
            if whole { await PreviewDecodeGate.shared.leave() }
            await self?.finish(key: path, image: made)
        }
        return nil
    }

    /// A frame of a video that ships no preview picture: from the cache folder when it was made
    /// before, otherwise made now, off the main thread, and stored there. Nil at once when no
    /// cache folder is set; `completion` gets nil when the video cannot be read.
    func videoFrame(for videoPath: String, completion: @escaping @MainActor (NSImage?) -> Void) -> NSImage? {
        guard let frameCache else { return nil }
        let key = ThumbnailStore.frameKey(videoPath)
        if let cached = still(key) { return cached }
        if failed.contains(key) { return nil }
        if waiting[key] != nil {
            waiting[key]?.append(completion)
            return nil
        }
        waiting[key] = [completion]
        Task.detached(priority: .utility) { [weak self] in
            var file = frameCache.cachedFrame(for: videoPath)
            if file == nil { file = try? await frameCache.makeFrame(for: videoPath) }
            let made = Handoff(value: file.flatMap { ThumbnailStore.makeThumbnail(path: $0.path) })
            await self?.finish(key: key, image: made)
        }
        return nil
    }

    /// The frames of an animated preview: decoded off the main thread within `animationLimits`
    /// and kept in the cache. `completion` gets nil for a file that does not animate, and is not
    /// called at all when `stop` was raised first.
    func animation(for path: String, stop: StopFlag, completion: @escaping @MainActor (AnimationFrames?) -> Void) {
        let key = ThumbnailStore.animationKey(path)
        if case .animation(let frames)? = cache.value(for: key) {
            completion(frames)
            return
        }
        if failed.contains(key) {
            completion(nil)
            return
        }
        let guarded: @MainActor (AnimationFrames?) -> Void = { frames in
            if !stop.isStopped { completion(frames) }
        }
        if waitingAnimations[key] != nil {
            waitingAnimations[key]?.append(guarded)
            return
        }
        waitingAnimations[key] = [guarded]
        let limits = animationLimits
        Task.detached(priority: .utility) { [weak self] in
            // One whole decode at a time: not together with a still GIF of the grid.
            await PreviewDecodeGate.shared.enter()
            let decoded = AnimatedPreview.decode(path: path, limits: limits, shouldStop: { stop.isStopped })
            await PreviewDecodeGate.shared.leave()
            await self?.finishAnimation(key: key, decoded: decoded, stopped: stop.isStopped)
        }
    }

    /// What a decoded picture takes in memory.
    nonisolated static func cost(of image: CGImage) -> Int { image.bytesPerRow * image.height }

    private func finish(key: String, image: Handoff<CGImage?>) {
        var result: NSImage?
        if let cgImage = image.value {
            let made = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
            cache.insert(.still(made), for: key, cost: ThumbnailStore.cost(of: cgImage))
            result = made
        } else {
            failed.insert(key)
        }
        let callbacks = waiting.removeValue(forKey: key) ?? []
        for callback in callbacks { callback(result) }
    }

    private func finishAnimation(key: String, decoded: AnimatedPreview?, stopped: Bool) {
        var result: AnimationFrames?
        if let decoded {
            let frames = AnimationFrames(images: decoded.frames.map { NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height)) },
                                         delays: decoded.delays)
            cache.insert(.animation(frames), for: key, cost: decoded.cost)
            result = frames
        } else if !stopped {
            // Not an animation (one frame, no GIF, too large): not tried again.
            failed.insert(key)
        }
        let callbacks = waitingAnimations.removeValue(forKey: key) ?? []
        for callback in callbacks { callback(result) }
    }

    /// Reads a picture with ImageIO at no more than `maxPixelSize` pixels on the long side. A file
    /// over 64 MiB is not opened, and a picture ImageIO would decode whole (a GIF) only up to
    /// `PreviewDecoding.maxWholePixels`.
    nonisolated static func makeThumbnail(path: String) -> CGImage? {
        PreviewDecoding.thumbnail(path: path, maxPixelSize: maxPixelSize)
    }
}

/// Plays the animated preview of the one tile the pointer is over. At most one animation runs:
/// starting another one stops the first, and so does the pointer leaving, a scroll, and the tile
/// being given to another wallpaper.
@MainActor
final class PreviewAnimator {
    private(set) var playingItemID: String?
    /// Frames drawn since the animation that plays now began (the self-test reads it).
    private(set) var framesShown = 0
    private weak var view: ThumbnailView?
    private var frames: AnimationFrames?
    private var index = 0
    private var timer: Timer?
    private var stopFlag: StopFlag?

    var isPlaying: Bool { frames != nil }

    func start(itemID: String, path: String, in view: ThumbnailView, store: ThumbnailStore) {
        if playingItemID == itemID, self.view === view { return }
        stop()
        framesShown = 0
        guard AnimatedPreview.mayAnimate(path: path) else { return }
        playingItemID = itemID
        self.view = view
        let flag = StopFlag()
        stopFlag = flag
        store.animation(for: path, stop: flag) { [weak self] frames in
            guard let self, self.stopFlag === flag, let frames, frames.images.count > 1 else { return }
            self.frames = frames
            self.index = 0
            self.framesShown = 0
            self.show()
        }
    }

    private func show() {
        guard let frames, let view, index < frames.images.count else { return }
        // Review fix: a tile that is not seen (another tab, a hidden grid) plays nothing.
        if view.isHiddenOrHasHiddenAncestor || view.window == nil {
            stop()
            return
        }
        view.animationFrame = frames.images[index]
        framesShown += 1
        let delay = frames.delays[index]
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let frames = self.frames else { return }
                self.index = (self.index + 1) % frames.images.count
                self.show()
            }
        }
        // Common modes: the animation goes on while a menu is open or the grid is tracked.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// Stops what plays; the tile shows its still picture again.
    func stop() {
        timer?.invalidate()
        timer = nil
        stopFlag?.stop()
        stopFlag = nil
        view?.animationFrame = nil
        view = nil
        frames = nil
        playingItemID = nil
    }

    /// Stops when this is the tile that plays (the pointer left it, or it shows another wallpaper now).
    func stop(itemID: String) {
        if playingItemID == itemID { stop() }
    }
}

/// The picture of one item: its preview filling the frame, or a plain tile that names the kind.
/// A wallpaper that is not downloaded is drawn pale with a band that says so; a favourite has a star.
@MainActor
final class ThumbnailView: NSView {
    var image: NSImage? { didSet { needsDisplay = true } }
    /// The frame of the animated preview that plays over this tile; drawn in place of `image`.
    var animationFrame: NSImage? { didSet { needsDisplay = true } }
    var placeholder = "" { didSet { needsDisplay = true } }
    /// 1.1.0: a symbol drawn in place of the words while there is no picture (a placeholder tile).
    var placeholderSymbol: String? { didSet { needsDisplay = true } }
    /// Text of the band across the bottom (for a wallpaper that is not here); nil for none.
    var band: String? { didSet { needsDisplay = true } }
    var isStarred = false { didSet { needsDisplay = true } }
    /// Increment 11: words across the middle of the tile (what the library waits for, or why
    /// Steam does not give the file); nil for none. `overlayIsError` tints the plate.
    var overlay: String? { didSet { needsDisplay = true } }
    var overlayIsError = false { didSet { needsDisplay = true } }
    /// 1.1.1 touch-up: the title on the picture, as Wallpaper Engine's tiles have it: a dark band
    /// across the bottom with up to two centred lines. nil: no caption.
    var caption: String? { didSet { needsDisplay = true } }
    /// The tile is chosen: a frame in the accent colour over the picture (with a caption).
    var selected = false { didSet { needsDisplay = true } }
    /// The rounding of the corners: 6 for a picture of its own, almost none for a tile.
    var cornerRadius: CGFloat = 6 { didSet { needsDisplay = true } }

    override var isFlipped: Bool { true }

    /// The height of the caption's band for this width (0 without a caption).
    static func captionHeight(_ caption: String?, width: CGFloat) -> CGFloat {
        guard let caption, !caption.isEmpty else { return 0 }
        let text = NSAttributedString(string: caption, attributes: captionAttributes)
        let size = text.boundingRect(with: NSSize(width: max(1, width - 10), height: captionLineHeight * 2 + 1),
                                     options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine]).size
        return min(ceil(size.height), captionLineHeight * 2) + 8
    }

    private static let captionLineHeight: CGFloat = 14
    private static var captionAttributes: [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byWordWrapping
        paragraph.minimumLineHeight = captionLineHeight
        paragraph.maximumLineHeight = captionLineHeight
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.8)
        shadow.shadowOffset = NSSize(width: 0, height: -1)
        shadow.shadowBlurRadius = 2
        return [.font: NSFont.systemFont(ofSize: 11, weight: .medium), .foregroundColor: NSColor.white.withAlphaComponent(0.92),
                .paragraphStyle: paragraph, .shadow: shadow]
    }

    override func draw(_ dirtyRect: NSRect) {
        let frame = bounds
        let clip = NSBezierPath(roundedRect: frame, xRadius: cornerRadius, yRadius: cornerRadius)
        NSGraphicsContext.saveGraphicsState()
        clip.addClip()
        if let image = animationFrame ?? image, image.size.width > 0, image.size.height > 0 {
            // Aspect fill: the middle of the picture, cut to the frame.
            let scale = max(frame.width / image.size.width, frame.height / image.size.height)
            let visible = NSSize(width: frame.width / scale, height: frame.height / scale)
            let source = NSRect(x: (image.size.width - visible.width) / 2, y: (image.size.height - visible.height) / 2,
                                width: visible.width, height: visible.height)
            image.draw(in: frame, from: source, operation: .sourceOver, fraction: band == nil ? 1 : 0.45, respectFlipped: true,
                       hints: [.interpolation: NSImageInterpolation.high.rawValue])
        } else {
            NSColor.quaternaryLabelColor.setFill()
            frame.fill()
            if let placeholderSymbol {
                let configuration = NSImage.SymbolConfiguration(pointSize: 28, weight: .light).applying(NSImage.SymbolConfiguration(paletteColors: [.tertiaryLabelColor]))
                if let symbol = NSImage(systemSymbolName: placeholderSymbol, accessibilityDescription: nil)?.withSymbolConfiguration(configuration) {
                    let size = symbol.size
                    symbol.draw(in: NSRect(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2, width: size.width, height: size.height),
                                from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                }
                NSGraphicsContext.restoreGraphicsState()
                return
            }
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 13, weight: .medium),
                .foregroundColor: NSColor.secondaryLabelColor,
            ]
            let text = NSAttributedString(string: placeholder, attributes: attributes)
            let size = text.size()
            text.draw(at: NSPoint(x: frame.midX - size.width / 2, y: (band == nil ? frame.midY : frame.midY - 10) - size.height / 2))
        }
        let captionHeight = Self.captionHeight(caption, width: frame.width)
        if let band {
            let height: CGFloat = 22
            // With a caption, the band stands just above it.
            let strip = NSRect(x: frame.minX, y: frame.maxY - captionHeight - height, width: frame.width, height: height)
            NSColor.black.withAlphaComponent(0.62).setFill()
            strip.fill()
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 11, weight: .semibold),
                .foregroundColor: NSColor.white,
            ]
            var shown = band
            var text = NSAttributedString(string: shown, attributes: attributes)
            while text.size().width > strip.width - 12, shown.count > 4 {
                shown = String(shown.dropLast(2)) + "…"
                text = NSAttributedString(string: shown, attributes: attributes)
            }
            let size = text.size()
            text.draw(at: NSPoint(x: strip.midX - size.width / 2, y: strip.midY - size.height / 2))
        }
        if let overlay, !overlay.isEmpty {
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 11, weight: .semibold),
                .foregroundColor: NSColor.white,
            ]
            var shown = overlay
            var text = NSAttributedString(string: shown, attributes: attributes)
            while text.size().width > frame.width - 20, shown.count > 4 {
                shown = String(shown.dropLast(2)) + "…"
                text = NSAttributedString(string: shown, attributes: attributes)
            }
            let size = text.size()
            // With a caption (and a band above it), the plate stands in the middle of the picture
            // that is left above them, never on them.
            let covered = Self.captionHeight(caption, width: frame.width) + (band == nil ? 0 : 22)
            let plateY = caption == nil ? frame.midY + 16 : max(frame.minY + 4, (frame.height - covered) / 2 - (size.height + 6) / 2)
            let plate = NSRect(x: frame.midX - size.width / 2 - 8, y: plateY, width: size.width + 16, height: size.height + 6)
            (overlayIsError ? NSColor.systemRed.withAlphaComponent(0.82) : NSColor.black.withAlphaComponent(0.66)).setFill()
            NSBezierPath(roundedRect: plate, xRadius: 3, yRadius: 3).fill()
            text.draw(at: NSPoint(x: plate.minX + 8, y: plate.minY + 3))
        }
        if let caption, captionHeight > 0 {
            let strip = NSRect(x: frame.minX, y: frame.maxY - captionHeight, width: frame.width, height: captionHeight)
            NSColor.black.withAlphaComponent(0.55).setFill()
            strip.fill()
            let text = NSAttributedString(string: caption, attributes: Self.captionAttributes)
            text.draw(with: strip.insetBy(dx: 5, dy: 4), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        }
        if isStarred {
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 15, weight: .bold),
                .foregroundColor: NSColor.systemYellow,
            ]
            let star = NSAttributedString(string: "★", attributes: attributes)
            let size = star.size()
            let plate = NSRect(x: frame.maxX - size.width - 12, y: frame.minY + 5, width: size.width + 8, height: size.height + 2)
            NSColor.black.withAlphaComponent(0.55).setFill()
            NSBezierPath(roundedRect: plate, xRadius: 3, yRadius: 3).fill()
            star.draw(at: NSPoint(x: plate.minX + 4, y: plate.minY + 1))
        }
        if selected {
            NSColor.controlAccentColor.setStroke()
            let frameLine = NSBezierPath(roundedRect: frame.insetBy(dx: 1.5, dy: 1.5), xRadius: max(0, cornerRadius - 1), yRadius: max(0, cornerRadius - 1))
            frameLine.lineWidth = 3
            frameLine.stroke()
        }
        NSGraphicsContext.restoreGraphicsState()
        guard !selected else { return }
        NSColor.separatorColor.setStroke()
        let border = NSBezierPath(roundedRect: frame.insetBy(dx: 0.5, dy: 0.5), xRadius: cornerRadius, yRadius: cornerRadius)
        border.lineWidth = 1
        border.stroke()
    }
}

/// The background of a cell: tinted while the item is selected.
@MainActor
final class CellBackgroundView: NSView {
    var isSelected = false { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        guard isSelected else { return }
        NSColor.selectedContentBackgroundColor.withAlphaComponent(0.28).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: Look.cornerRadius, yRadius: Look.cornerRadius).fill()
        NSColor.selectedContentBackgroundColor.setStroke()
        let border = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: Look.cornerRadius - 1, yRadius: Look.cornerRadius - 1)
        border.lineWidth = 2
        border.stroke()
    }
}

@MainActor
final class WallpaperCell: NSCollectionViewItem {
    static let identifier = NSUserInterfaceItemIdentifier("WallpaperCell")
    static let cellSize = NSSize(width: 140, height: 140)

    private let background = CellBackgroundView()
    let thumbnail = ThumbnailView()
    /// Round 2: the strip of marks at the top left (trophy, phone, heart) and, at the top right,
    /// the check box of the playlist of the target display.
    let marks = MarksView()
    let playlistBox = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    /// 1.1.1 touch-up (the owner's word, Wallpaper Engine's tile): the empty box at the top right
    /// shows while the pointer is over the tile, and stays while it is ticked; the tile shows no
    /// tip of its own (what it said is in the details). The text is kept, unseen, for the self-test.
    private(set) var infoText = ""
    private var pointerInside = false
    private var boxOffered = false

    private func renderBox() {
        playlistBox.isHidden = !boxOffered || !(pointerInside || playlistBox.state == .on)
    }
    /// The check box was clicked: the wallpaper goes into the playlist or out of it.
    var onPlaylistToggle: ((String) -> Void)?
    private let titleLabel = NSTextField(labelWithString: "")
    let kindLabel = NSTextField(labelWithString: "")
    private(set) var itemID = ""
    /// The preview file when it may be an animation (`preview.gif`); nil otherwise.
    private(set) var animatedPreviewPath: String?
    /// 1.1.1 touch-up (the owner's word): every animated preview in view plays, not only the one
    /// under the pointer. Each tile plays its own while it is shown.
    let animator = PreviewAnimator()
    private weak var store: ThumbnailStore?

    /// Plays the animated preview (the tile is shown).
    func startAnimating() {
        guard let path = animatedPreviewPath, let store else { return }
        animator.start(itemID: itemID, path: path, in: thumbnail, store: store)
    }

    /// The tile left the view: what it played stops (its still picture shows again).
    func stopAnimating() { animator.stop() }
    /// The pointer came over this tile (true) or left it (false).
    var onHover: ((WallpaperCell, Bool) -> Void)?
    /// The tile was given to another wallpaper: what played over it has to stop.
    var onReuse: ((String) -> Void)?

    override func loadView() {
        background.frame = NSRect(origin: .zero, size: Self.cellSize)
        thumbnail.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        kindLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.maximumNumberOfLines = 1
        kindLabel.font = NSFont.systemFont(ofSize: 11)
        kindLabel.textColor = .secondaryLabelColor
        kindLabel.lineBreakMode = .byTruncatingTail
        background.autoresizingMask = [.width, .height]
        background.addSubview(thumbnail)
        background.addSubview(titleLabel)
        background.addSubview(kindLabel)
        marks.translatesAutoresizingMaskIntoConstraints = false
        marks.isHidden = true
        background.addSubview(marks)
        playlistBox.translatesAutoresizingMaskIntoConstraints = false
        playlistBox.controlSize = .small
        playlistBox.target = self
        playlistBox.action = #selector(playlistBoxClicked(_:))
        playlistBox.toolTip = Text.tileInPlaylistTip
        background.addSubview(playlistBox)
        // 1.1.1 touch-up (the owner's word, Wallpaper Engine's look): the picture fills the tile and
        // the title lies on it; the two lines under it are kept, unseen, for what reads them.
        thumbnail.cornerRadius = 2
        titleLabel.isHidden = true
        kindLabel.isHidden = true
        NSLayoutConstraint.activate([
            thumbnail.topAnchor.constraint(equalTo: background.topAnchor),
            thumbnail.leadingAnchor.constraint(equalTo: background.leadingAnchor),
            thumbnail.trailingAnchor.constraint(equalTo: background.trailingAnchor),
            thumbnail.bottomAnchor.constraint(equalTo: background.bottomAnchor),
            marks.topAnchor.constraint(equalTo: thumbnail.topAnchor, constant: 4),
            marks.leadingAnchor.constraint(equalTo: thumbnail.leadingAnchor, constant: 4),
            playlistBox.topAnchor.constraint(equalTo: thumbnail.topAnchor, constant: 3),
            playlistBox.trailingAnchor.constraint(equalTo: thumbnail.trailingAnchor, constant: -1),
            titleLabel.topAnchor.constraint(equalTo: thumbnail.bottomAnchor, constant: 6),
            titleLabel.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: 10),
            titleLabel.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -10),
            kindLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
            kindLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            kindLabel.trailingAnchor.constraint(equalTo: titleLabel.trailingAnchor),
        ])
        view = background
        // The pointer over the tile plays an animated preview.
        background.addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
                                                  owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        pointerInside = true
        renderBox()
        onHover?(self, true)
    }

    override func mouseExited(with event: NSEvent) {
        pointerInside = false
        renderBox()
        onHover?(self, false)
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        pointerInside = false
    }

    @objc func playlistBoxClicked(_ sender: Any?) {
        renderBox()
        onPlaylistToggle?(itemID)
    }

    override var isSelected: Bool {
        didSet { thumbnail.selected = isSelected }
    }

    /// `baseReason`: what the missing or provisional base files mean for a scene, or nil.
    func configure(_ item: LibraryEntry, busy: Bool, baseReason: String?, thumbnails: ThumbnailStore, inPlaylist: Bool = false, screensaver: Bool = false) {
        if itemID != item.id, !itemID.isEmpty { onReuse?(itemID) }
        itemID = item.id
        // The marks of Wallpaper Engine's tile: Approved, a portrait wallpaper, the favourite.
        var shown: [MarksView.Mark] = []
        if item.isApproved { shown.append(.approved) }
        if item.isPortrait { shown.append(.portrait) }
        if item.isFavourite { shown.append(.favourite) }
        if item.isGoneFromWorkshop { shown.append(.gone) }
        marks.marks = shown
        marks.toolTip = shown.map { mark -> String in
            switch mark {
            case .approved: return Text.markApproved
            case .portrait: return Text.markPortrait
            case .gone: return Text.markGone
            default: return Text.markFavourite
            }
        }.joined(separator: " · ")
        // The check box of the playlist: only a wallpaper that can play goes into one.
        let playable = item.isPresent && Text.kindNotPlayable(item.kind, title: item.title) == nil
        boxOffered = playable
        playlistBox.state = inPlaylist ? .on : .off
        renderBox()
        animatedPreviewPath = item.previewPath.flatMap { AnimatedPreview.mayAnimate(path: $0) ? $0 : nil }
        store = thumbnails
        if animatedPreviewPath == nil || animator.playingItemID != item.id { animator.stop() }
        titleLabel.stringValue = item.title
        thumbnail.caption = item.title
        var parts = [Text.kindName(item.kind.rawValue)]
        if let size = item.sizeBytes, size > 0 { parts.append(Text.bytes(size)) }
        if busy { parts.append(Text.cellApplying) }
        // A tile with the band «только для Windows» already says what is the matter with it.
        let windowsOnly = item.isPresent && Text.kindNotPlayable(item.kind, title: item.title) != nil
        if item.note != nil, !windowsOnly { parts.append(Text.cellHasProblem) }
        // Increment 11: what the Steam client is doing about it, or what Steam said.
        if let note = item.clientNote { parts.append(note) }
        // Round 3: the badge «Обновление», and the mark of the screensaver's wallpaper while the
        // grid chooses it.
        if let badge = item.updateBadge { parts.insert(badge, at: 0) }
        if screensaver { parts.insert(Text.screensaverChosenMark, at: 0) }
        kindLabel.stringValue = parts.joined(separator: " · ")
        // On the picture only what is the matter with it (the kind and the size are in the tip).
        var status: [String] = []
        if screensaver { status.append(Text.screensaverChosenMark) }
        // The removal from the Workshop is the red mark now; an update still says so on the picture.
        if let badge = item.updateBadge, !item.isGoneFromWorkshop { status.append(badge) }
        if busy { status.append(Text.cellApplying) }
        if item.note != nil, !windowsOnly { status.append(Text.cellHasProblem) }
        if let note = item.clientNote { status.append(note) }
        thumbnail.overlay = status.isEmpty ? nil : status.joined(separator: " · ")
        thumbnail.overlayIsError = item.note != nil && !windowsOnly

        var tip = [item.title, [Text.kindName(item.kind.rawValue), item.sizeBytes.flatMap { $0 > 0 ? Text.bytes($0) : nil }].compactMap { $0 }.joined(separator: " · ")]
        if let folder = item.folderPath { tip.append(LaunchFactsCollector.mask(folder, identity: .current)) }
        if !item.isPresent {
            if let command = item.downloadCommand { tip.append(Text.cellDownloadHint(command)) }
            if item.notPublic { tip.append(Text.cellNotPublicHint) }
        } else if Text.kindNotPlayable(item.kind, title: item.title) != nil {
            tip.append(Text.windowsProgramNote)
        } else if item.kind == .scene, let baseReason {
            tip.append(baseReason)
        }
        if let note = item.clientNote { tip.append(note) }
        if let note = item.updateNote { tip.append(note) }
        if !item.tags.isEmpty { tip.append(Text.cellTags(item.tags)) }
        if let note = item.note { tip.append(Text.cellProblem(note)) }
        infoText = tip.joined(separator: "\n")
        view.toolTip = nil

        thumbnail.placeholder = Text.kindName(item.kind.rawValue)
        if !item.isPresent {
            thumbnail.band = item.notPublic ? Text.cellNotPublic : Text.cellNotDownloaded
        } else {
            // A program for Windows is marked as what it is: it is here and cannot be played.
            thumbnail.band = Text.kindNotPlayable(item.kind, title: item.title) == nil ? nil : Text.cellWindowsOnly
        }
        // The favourite is the heart of the marks now; the corner belongs to the check box.
        thumbnail.isStarred = false
        thumbnail.image = nil
        let wanted = item.id
        let show: @MainActor (NSImage?) -> Void = { [weak self] image in
            guard let self, self.itemID == wanted else { return }
            self.thumbnail.image = image
        }
        if let preview = item.previewPath {
            thumbnail.image = thumbnails.image(for: preview, completion: show)
        } else if let video = item.videoPath {
            // A video without a preview picture: a frame of the video itself.
            thumbnail.image = thumbnails.videoFrame(for: video, completion: show)
        }
        startAnimating()
    }
}

/// A collection view that reports a double-click and asks for a menu for the item under the mouse.
@MainActor
final class GridCollectionView: NSCollectionView {
    var onDoubleClick: ((IndexPath) -> Void)?
    var menuProvider: ((IndexPath) -> NSMenu?)?
    /// Increment 11: a plain click on a tile (no ⌘, no ⇧), after the selection followed it.
    var onClick: ((IndexPath) -> Void)?
    /// An arrow key moved the selection.
    var onKeyMove: (() -> Void)?
    /// Delete or Backspace.
    var onDelete: (() -> Void)?

    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        let point = convert(event.locationInWindow, from: nil)
        guard let indexPath = indexPathForItem(at: point) else { return }
        if event.clickCount == 2 {
            onDoubleClick?(indexPath)
        } else if event.clickCount == 1, event.modifierFlags.intersection([.command, .shift, .control]).isEmpty {
            onClick?(indexPath)
        }
    }

    override func keyDown(with event: NSEvent) {
        // 51: Backspace, 117: Delete.
        if event.keyCode == 51 || event.keyCode == 117 {
            onDelete?()
            return
        }
        super.keyDown(with: event)
        // 123 to 126: the arrow keys.
        if (123...126).contains(event.keyCode) { onKeyMove?() }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let point = convert(event.locationInWindow, from: nil)
        guard let indexPath = indexPathForItem(at: point) else { return nil }
        if !selectionIndexPaths.contains(indexPath) {
            deselectAll(nil)
            selectItems(at: [indexPath], scrollPosition: [])
            delegate?.collectionView?(self, didSelectItemsAt: [indexPath])
        }
        return menuProvider?(indexPath)
    }
}

/// 1.1.1 touch-up: Wallpaper Engine's grid. As many tiles in a row as the tile size («Маленькие»,
/// «Средние», «Большие значки») allows, each stretched so that the row is filled, 3 pt apart: no
/// gaps the width of half a tile between them.
enum FillingGrid {
    static let spacing: CGFloat = 3
    static let inset: CGFloat = 4

    static func size(base: NSSize, width: CGFloat) -> NSSize {
        let inner = width - 2 * inset
        guard inner >= base.width, base.width > 0 else { return base }
        let columns = max(1, Int((inner + spacing) / (base.width + spacing)))
        let tileWidth = floor((inner - spacing * CGFloat(columns - 1)) / CGFloat(columns))
        return NSSize(width: tileWidth, height: (tileWidth * base.height / base.width).rounded())
    }

    /// The width the tiles have to fill: the visible width of the scroll view.
    @MainActor
    static func width(of collectionView: NSCollectionView) -> CGFloat {
        collectionView.enclosingScrollView?.contentView.bounds.width ?? collectionView.bounds.width
    }
}

/// A flow layout that lays the tiles out again when the width changes (`FillingGrid`).
final class FillingFlowLayout: NSCollectionViewFlowLayout {
    override init() {
        super.init()
        minimumInteritemSpacing = FillingGrid.spacing
        minimumLineSpacing = FillingGrid.spacing
        sectionInset = NSEdgeInsets(top: FillingGrid.inset, left: FillingGrid.inset, bottom: FillingGrid.inset, right: FillingGrid.inset)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { return nil }

    override func shouldInvalidateLayout(forBoundsChange newBounds: NSRect) -> Bool {
        abs(newBounds.width - (collectionView?.bounds.width ?? 0)) > 0.5 || super.shouldInvalidateLayout(forBoundsChange: newBounds)
    }
}

/// The grid of wallpapers: data source, selection (one or several), double-click.
@MainActor
final class LibraryGridController: NSObject, NSCollectionViewDataSource, NSCollectionViewDelegate, NSCollectionViewDelegateFlowLayout {
    let scrollView = ThinScrollView()
    let collectionView = GridCollectionView()
    let thumbnails = ThumbnailStore()
    /// Plays the animated preview of the tile under the pointer; one at a time.
    let animator = PreviewAnimator()
    private(set) var items: [LibraryEntry] = []
    private var busyItemID: String?
    private var baseReason: String?
    /// Round 2: the keys of the playlist of the target display (the tiles' check boxes).
    private var playlistKeys: Set<String> = []
    private(set) var tileSize = TileSize.medium
    /// The check box of a tile was clicked.
    var onPlaylistToggle: ((LibraryEntry) -> Void)?

    var onSelectionChange: (() -> Void)?
    /// A double-click on an item.
    var onActivate: ((LibraryEntry) -> Void)?
    var menuProvider: ((LibraryEntry) -> NSMenu?)?
    /// Increment 11: a plain click on a tile; the arrow keys moved the selection; Delete.
    var onClick: ((LibraryEntry) -> Void)?
    var onKeyMove: (() -> Void)?
    var onDelete: (() -> Void)?

    override init() {
        super.init()
        // 1.1.1 touch-up: the tiles almost touch and fill the row, as in Wallpaper Engine.
        let layout = FillingFlowLayout()
        layout.itemSize = WallpaperCell.cellSize
        collectionView.collectionViewLayout = layout
        collectionView.register(WallpaperCell.self, forItemWithIdentifier: WallpaperCell.identifier)
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.isSelectable = true
        collectionView.allowsMultipleSelection = true
        collectionView.allowsEmptySelection = true
        collectionView.backgroundColors = [.clear]
        collectionView.onDoubleClick = { [weak self] indexPath in
            guard let self, indexPath.item < self.items.count else { return }
            self.onActivate?(self.items[indexPath.item])
        }
        collectionView.menuProvider = { [weak self] indexPath in
            guard let self, indexPath.item < self.items.count else { return nil }
            return self.menuProvider?(self.items[indexPath.item])
        }
        collectionView.onClick = { [weak self] indexPath in
            guard let self, indexPath.item < self.items.count else { return }
            self.onClick?(self.items[indexPath.item])
        }
        collectionView.onKeyMove = { [weak self] in self?.onKeyMove?() }
        collectionView.onDelete = { [weak self] in self?.onDelete?() }
        scrollView.documentView = collectionView
        // A scroll moves the tiles under the pointer: what plays stops, and the next tile the
        // pointer meets starts.
        scrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled(_:)), name: NSView.boundsDidChangeNotification,
                                               object: scrollView.contentView)
        // 1.1.1 touch-up: the tiles fill the row again whenever the width changes (the window made
        // full: before, the old tile size stayed and the rows had wide gaps).
        scrollView.contentView.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(resized(_:)), name: NSView.frameDidChangeNotification,
                                               object: scrollView.contentView)
        // Every animated preview in view plays: its frames are decoded a little smaller.
        thumbnails.animationLimits.maxPixelSize = 300
        thumbnails.animationLimits.byteBudget = 8 << 20
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .bezelBorder
        scrollView.drawsBackground = true
        scrollView.backgroundColor = .textBackgroundColor
    }

    @objc private func scrolled(_ notification: Notification) {}

    private var laidOutWidth: CGFloat = 0
    @objc private func resized(_ notification: Notification) {
        let width = scrollView.contentView.bounds.width
        guard abs(width - laidOutWidth) > 0.5 else { return }
        laidOutWidth = width
        collectionView.collectionViewLayout?.invalidateLayout()
    }

    /// 1.1.1 touch-up: the pointer no longer starts or stops anything; every tile in view plays
    /// its animated preview by itself (`WallpaperCell.startAnimating`).
    func hover(_ cell: WallpaperCell, inside: Bool) {}

    /// Review fix (1.1.1 touch-up): every tile in view plays its animated preview while the grid
    /// is seen, and nothing plays while it is not (another tab, the window covered or in the Dock).
    func setPreviewsSeen(_ seen: Bool) {
        for case let cell as WallpaperCell in collectionView.visibleItems() {
            if seen { cell.startAnimating() } else { cell.stopAnimating() }
        }
    }

    func collectionView(_ collectionView: NSCollectionView, willDisplay item: NSCollectionViewItem, forRepresentedObjectAt indexPath: IndexPath) {
        (item as? WallpaperCell)?.startAnimating()
    }

    func collectionView(_ collectionView: NSCollectionView, didEndDisplaying item: NSCollectionViewItem, forRepresentedObjectAt indexPath: IndexPath) {
        (item as? WallpaperCell)?.stopAnimating()
    }

    /// What the pointer coming over the tile of this wallpaper does; false when the tile is not
    /// on screen. The self-test moves no real pointer.
    @discardableResult
    func hover(itemID: String, inside: Bool) -> Bool {
        guard let index = items.firstIndex(where: { $0.id == itemID }),
              let cell = collectionView.item(at: IndexPath(item: index, section: 0)) as? WallpaperCell else { return false }
        hover(cell, inside: inside)
        return true
    }

    /// The selected wallpapers in the order of the grid.
    var selectedItems: [LibraryEntry] {
        collectionView.selectionIndexPaths.map(\.item).sorted().filter { $0 < items.count }.map { items[$0] }
    }

    /// The selected wallpaper when exactly one is selected.
    var selectedItem: LibraryEntry? {
        let selected = selectedItems
        return selected.count == 1 ? selected[0] : nil
    }

    /// Round 3: the wallpapers the screensaver shows, marked while the grid chooses it.
    var screensaverKeys: Set<String> = [] {
        didSet {
            guard screensaverKeys != oldValue else { return }
            for indexPath in collectionView.indexPathsForVisibleItems() {
                guard indexPath.item < items.count, let cell = collectionView.item(at: indexPath) as? WallpaperCell else { continue }
                cell.configure(items[indexPath.item], busy: items[indexPath.item].id == busyItemID, baseReason: baseReason, thumbnails: thumbnails,
                               inPlaylist: playlistKeys.contains(items[indexPath.item].id), screensaver: screensaverKeys.contains(items[indexPath.item].id))
            }
        }
    }

    /// Shows a new list. What was selected stays selected when it is still in the list.
    func setItems(_ newItems: [LibraryEntry], busyItemID: String?, baseReason: String?, inPlaylist: Set<String> = []) {
        if newItems == items, busyItemID == self.busyItemID, baseReason == self.baseReason, inPlaylist == playlistKeys { return }
        let selectedIDs = Set(selectedItems.map(\.id))
        let sameOrder = newItems.map(\.id) == items.map(\.id)
        items = newItems
        self.busyItemID = busyItemID
        self.baseReason = baseReason
        playlistKeys = inPlaylist
        if sameOrder {
            // Only what the cells show changed: keep them, and with them the selection and scroll position.
            for indexPath in collectionView.indexPathsForVisibleItems() {
                guard indexPath.item < items.count, let cell = collectionView.item(at: indexPath) as? WallpaperCell else { continue }
                cell.configure(items[indexPath.item], busy: items[indexPath.item].id == busyItemID, baseReason: baseReason, thumbnails: thumbnails,
                               inPlaylist: playlistKeys.contains(items[indexPath.item].id), screensaver: screensaverKeys.contains(items[indexPath.item].id))
            }
            onSelectionChange?()
            return
        }
        collectionView.reloadData()
        let kept = Set(items.indices.filter { selectedIDs.contains(items[$0].id) }.map { IndexPath(item: $0, section: 0) })
        if !kept.isEmpty { collectionView.selectItems(at: kept, scrollPosition: []) }
        onSelectionChange?()
    }

    /// Selects items as clicks would. Returns false when one of them is not in the list.
    @discardableResult
    func select(itemIDs: [String]) -> Bool {
        let indexes = itemIDs.compactMap { id in items.firstIndex(where: { $0.id == id }) }
        collectionView.deselectAll(nil)
        guard indexes.count == itemIDs.count, !indexes.isEmpty else {
            onSelectionChange?()
            return false
        }
        collectionView.selectItems(at: Set(indexes.map { IndexPath(item: $0, section: 0) }), scrollPosition: .centeredVertically)
        onSelectionChange?()
        return true
    }

    @discardableResult
    func select(itemID: String) -> Bool { select(itemIDs: [itemID]) }

    /// What a plain click on the tile of this wallpaper does: it becomes the selection, and the
    /// click is reported. The self-test calls it; no synthetic event is ever posted.
    @discardableResult
    func click(itemID: String) -> Bool {
        guard select(itemID: itemID), let item = items.first(where: { $0.id == itemID }) else { return false }
        onClick?(item)
        return true
    }

    /// What a click on the check box of a tile does. The self-test calls it too.
    @discardableResult
    func togglePlaylist(itemID: String) -> Bool {
        guard let item = items.first(where: { $0.id == itemID }) else { return false }
        onPlaylistToggle?(item)
        return true
    }

    /// The tile's size: the base size of «Вид ▸», stretched to fill the row.
    func collectionView(_ collectionView: NSCollectionView, layout collectionViewLayout: NSCollectionViewLayout, sizeForItemAt indexPath: IndexPath) -> NSSize {
        FillingGrid.size(base: WallpaperCell.size(tileSize), width: FillingGrid.width(of: collectionView))
    }

    /// «Вид ▸»: the tiles in another of the three sizes.
    func setTileSize(_ size: TileSize) {
        guard size != tileSize, let layout = collectionView.collectionViewLayout as? NSCollectionViewFlowLayout else { return }
        tileSize = size
        layout.itemSize = WallpaperCell.size(size)
        layout.invalidateLayout()
    }

    /// The cell of a wallpaper when it is on screen (for the self-test).
    func cell(itemID: String) -> WallpaperCell? {
        guard let index = items.firstIndex(where: { $0.id == itemID }) else { return nil }
        return collectionView.item(at: IndexPath(item: index, section: 0)) as? WallpaperCell
    }

    /// What an arrow key does: the selection moves by `step` tiles (it stays inside the list),
    /// and the move is reported.
    @discardableResult
    func moveSelection(by step: Int) -> Bool {
        guard !items.isEmpty else { return false }
        let current = collectionView.selectionIndexPaths.map(\.item).min() ?? -1
        let next = min(max(current + step, 0), items.count - 1)
        collectionView.deselectAll(nil)
        collectionView.selectItems(at: [IndexPath(item: next, section: 0)], scrollPosition: .nearestHorizontalEdge)
        onSelectionChange?()
        onKeyMove?()
        return true
    }

    func numberOfSections(in collectionView: NSCollectionView) -> Int { 1 }

    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
        items.count
    }

    func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let made = collectionView.makeItem(withIdentifier: WallpaperCell.identifier, for: indexPath)
        if let cell = made as? WallpaperCell, indexPath.item < items.count {
            let item = items[indexPath.item]
            cell.onHover = { [weak self] cell, inside in self?.hover(cell, inside: inside) }
            cell.onReuse = { _ in }
            cell.onPlaylistToggle = { [weak self] itemID in self?.togglePlaylist(itemID: itemID) }
            cell.configure(item, busy: item.id == busyItemID, baseReason: baseReason, thumbnails: thumbnails, inPlaylist: playlistKeys.contains(item.id),
                           screensaver: screensaverKeys.contains(item.id))
        }
        return made
    }

    func collectionView(_ collectionView: NSCollectionView, didSelectItemsAt indexPaths: Set<IndexPath>) {
        onSelectionChange?()
    }

    func collectionView(_ collectionView: NSCollectionView, didDeselectItemsAt indexPaths: Set<IndexPath>) {
        onSelectionChange?()
    }
}
