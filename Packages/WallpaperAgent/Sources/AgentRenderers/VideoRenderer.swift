import AgentCore
import AppKit
import AVFoundation
import CoreImage

/// A looping video: the first implementation of `WallpaperRenderer`. One `AVQueuePlayer` with an
/// `AVPlayerLooper` (gapless), shown through an `AVPlayerLayer`.
///
/// The playback options (increment 4), all applied while the video plays: `volume` is the
/// player's volume, `rate` its rate, `scaling` and `background` are the rectangle the player
/// layer gets inside a container layer and that layer's colour, and `flip` is a mirror
/// transform of the container. A video has no frame-rate limit: `fps` changes nothing.
@MainActor
public final class VideoRenderer: WallpaperRenderer {
    public let kind = "video"
    private let media: PreparedMedia
    private var muted: Bool
    private let player: AVQueuePlayer
    private var looper: AVPlayerLooper?
    private let layer: AVPlayerLayer
    /// What the window gets: the colour of the bars, with the player layer placed inside.
    private let container = SceneContainerLayer()
    /// Increment 7, the layout `span`: further player layers on the same player (one player, one
    /// item, one decode), each in a container of its own laid out as `container` is, for the
    /// windows of the other displays.
    private var mirrors: [(container: SceneContainerLayer, layer: AVPlayerLayer)] = []
    private var options: PlaybackOptions
    private var target: RenderTarget?
    private var tornDown = false
    /// What the session last asked for: true after `resume()`, false after `pause` and before
    /// the first of either. Whatever is awaited in between, the player is only started when
    /// this still says so.
    private var wantsPlay = false
    /// True while the sound is being switched (the looper is being built again).
    private(set) var switchingSound = false
    /// Set when the sound switch failed and the video could not be opened again as it was: the
    /// window then shows nothing, and that is a failure the session must see.
    private var switchFailure: String?
    private var failureHandler: (@MainActor () -> Void)?
    /// The Wallpaper Engine assets folder, where the colour tables of the image filter are
    /// (`materials/lut`); nil: no filter is offered.
    private let assets: URL?
    /// The colour settings and the image filter (increment 6), as Core Image filters for the
    /// view that holds the video; empty while the options change nothing.
    private var filters: [CIFilter] = []
    private var table: ColourTable?
    private var filtersHandler: (@MainActor () -> Void)?
    /// Test hook: called at the start of every build of the looper with the sound value it is
    /// built for; what it throws fails the build. Nil outside the tests.
    var buildHook: (@MainActor (_ muted: Bool) throws -> Void)?

    /// `media` is a file that `MediaProbe` accepted. `target` is the display (its pixels per
    /// point are what `center` needs); `options` the playback options in force.
    public init(media: PreparedMedia, muted: Bool, target: RenderTarget? = nil, options: PlaybackOptions? = nil, assets: URL? = nil) {
        self.media = media
        self.assets = assets
        self.muted = muted
        self.target = target
        self.options = options ?? OptionChanges().resolved(defaultFPS: target?.frameRate ?? 30)
        player = AVQueuePlayer()
        player.isMuted = muted
        player.volume = Float(self.options.volume)
        player.defaultRate = Float(self.options.rate)
        // A wallpaper must never keep the display awake.
        player.preventsDisplaySleepDuringVideoPlayback = false
        player.allowsExternalPlayback = false
        player.automaticallyWaitsToMinimizeStalling = false
        layer = AVPlayerLayer(player: player)
        // The rectangle the container gives the layer already has the shape the scaling mode
        // wants, so the video fills it exactly.
        layer.videoGravity = .resize
        layer.backgroundColor = CGColor(gray: 0, alpha: 0)
        layer.actions = ["bounds": NSNull(), "position": NSNull(), "frame": NSNull()]
        container.isOpaque = true
        container.masksToBounds = true
        container.addSublayer(layer)
        applyLayerOptions()
        // A table that cannot be read when the wallpaper is set: the video plays without it.
        if self.options.filterActive { table = try? readTable(self.options.filter) }
        filters = ColourPass.filters(for: self.options, table: table)
    }

    // MARK: Colour settings and image filter

    public var contentFilters: [CIFilter] { filters }

    public func setContentFiltersHandler(_ handler: @escaping @MainActor () -> Void) {
        filtersHandler = handler
    }

    /// True when the assets folder holds at least one colour table.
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

    public var presentation: RendererPresentation { .layer(container) }

    // MARK: Playback options

    /// The video's frame in pixels, as it is shown (the probe's figures).
    private var pictureSize: CGSize { CGSize(width: max(1, media.info.width), height: max(1, media.info.height)) }

    /// Where the picture is in a display of `bounds` (points).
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

    // MARK: Span

    public func makeMirror() -> CALayer? {
        guard !tornDown else { return nil }
        let mirror = AVPlayerLayer(player: player)
        mirror.videoGravity = .resize
        mirror.backgroundColor = CGColor(gray: 0, alpha: 0)
        mirror.actions = ["bounds": NSNull(), "position": NSNull(), "frame": NSNull()]
        let box = SceneContainerLayer()
        box.isOpaque = true
        box.masksToBounds = true
        box.addSublayer(mirror)
        mirrors.append((box, mirror))
        applyLayerOptions()
        return box
    }

    /// The colour settings are Core Image filters on the view of the video; the image filter
    /// too, when the assets folder holds colour tables. A video has no parallax.
    public var optionSupport: OptionSupport {
        var support = OptionSupport(volume: .live, rate: .live, scaling: .live, background: .live, flip: .live, fps: .none)
        support.setColour(.live)
        support.setFilter(offersFilter ? .live : .none)
        // Round 2 of 1.0.0: the layer places the picture; a video reads no sound.
        support.setPlacement(mode: options.scalingMode)
        return support
    }

    public func setOptions(_ new: PlaybackOptions, changed: [String]) async throws -> OptionOutcome {
        guard !tornDown else { throw RendererError("the wallpaper is gone") }
        // The one value that can be refused: a colour table that cannot be read.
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
        player.volume = Float(new.volume)
        applyRate()
        applyLayerOptions()
        return OptionOutcome()
    }

    /// The rate the player runs at when it runs. `defaultRate` is what `play()` uses, so a pause
    /// and a resume keep it; a player that is playing right now is also told directly.
    private func applyRate() {
        let rate = Float(options.rate)
        player.defaultRate = rate
        if wantsPlay, !switchingSound, switchFailure == nil, player.timeControlStatus != .paused { player.rate = rate }
    }

    /// Builds the looper with a time limit (reading the tracks of a file on a volume that has
    /// stopped answering would otherwise never return) and waits until the first item is ready.
    public func prepare() async throws -> RendererLoadResult {
        let built = await Deadline.run(seconds: TimeLimits.playerLoad) { @MainActor [self] () -> Result<Bool, RendererError> in
            do {
                try await self.buildLooper()
                return .success(true)
            } catch let error as RendererError {
                return .failure(error)
            } catch {
                return .failure(RendererError(error.localizedDescription))
            }
        }
        guard let built else {
            // The load may still end later; it must not start a player nobody owns any more.
            teardown()
            throw RendererError("the file did not answer within \(Int(TimeLimits.playerLoad)) s")
        }
        _ = try built.get()
        try await waitUntilReady(timeout: TimeLimits.playerReady)
        return RendererLoadResult()
    }

    /// Muted (the default) plays a video-only composition: a muted AVPlayer would still open an audio
    /// output stream, which holds a sleep assertion in coreaudiod (audit, macos-rendering finding 12).
    private func buildLooper() async throws {
        try buildHook?(muted)
        let asset = AVURLAsset(url: media.playback)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        guard let track = tracks.first else { throw RendererError("the file has no video track") }
        let (range, transform) = try await track.load(.timeRange, .preferredTransform)
        guard range.duration.isValid, range.duration > .zero else {
            throw RendererError("the video track has no duration")
        }
        guard !tornDown else { throw RendererError("replaced by a newer request") }

        if muted {
            let composition = AVMutableComposition()
            guard let target = composition.addMutableTrack(withMediaType: .video,
                                                           preferredTrackID: kCMPersistentTrackID_Invalid) else {
                throw RendererError("could not create a video-only composition")
            }
            try target.insertTimeRange(range, of: track, at: .zero)
            target.preferredTransform = transform
            looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(asset: composition))
        } else {
            // With sound the loop is cut to the video track, so a longer audio track cannot add a gap.
            let item = AVPlayerItem(asset: asset)
            // At another rate the sound keeps its pitch; this algorithm covers every rate the
            // option allows (0.25 to 4), which the default one does not promise.
            item.audioTimePitchAlgorithm = .timeDomain
            looper = AVPlayerLooper(player: player, templateItem: item, timeRange: range)
        }
    }

    /// The sound switch while the video plays. A muted video is a video-only composition (see
    /// `buildLooper`), so switching means another player item: the looper is built again for the
    /// same file and the new item starts at the place in the loop the old one had reached.
    /// Playback does not start over; the loop count starts again at 0. Whether it plays
    /// afterwards is decided by what the session asked for last (`wantsPlay`), also when a pause
    /// or a resume arrived while the new item was being made ready.
    ///
    /// When the new item cannot be made (the file is gone, the player does not become ready in
    /// time), the looper is built once more with the sound as it was, and the error is thrown:
    /// the sound is as it was and the video goes on. When that fails too there is nothing left
    /// to show, and the renderer reports a failure, so that the session rebuilds it or stops the
    /// wallpaper with the reason instead of leaving a black window that claims to be healthy.
    public func setMuted(_ muted: Bool) async throws -> MuteOutcome {
        guard !tornDown else { throw RendererError("the wallpaper is gone") }
        if let switchFailure { throw RendererError("the video renderer has failed (\(switchFailure))") }
        guard !switchingSound else { throw RendererError("the sound is being switched already", code: .busy) }
        guard muted != self.muted else { return .live }
        switchingSound = true
        defer { switchingSound = false }
        let place = player.currentTime()
        let before = self.muted
        do {
            try await rebuildLooper(muted: muted, at: place)
        } catch let first {
            guard !tornDown else { throw first }
            do {
                try await rebuildLooper(muted: before, at: place)
            } catch let second {
                if !tornDown {
                    switchFailure = "the sound could not be switched (\(Self.text(first))), and the video could not be opened "
                        + "again as it was (\(Self.text(second)))"
                    failureHandler?()
                }
                throw RendererError("\(Self.text(first)); the video could not be opened again either (\(Self.text(second)))")
            }
            throw first
        }
        return .live
    }

    /// Empties the player and builds the looper for this sound value; the first pass of the new
    /// item begins at `place`, later passes are whole. Plays when the session wants it to.
    private func rebuildLooper(muted: Bool, at place: CMTime) async throws {
        player.pause()
        looper?.disableLooping()
        looper = nil
        player.removeAllItems()
        self.muted = muted
        player.isMuted = muted
        try await buildLooper()
        try await waitUntilReady(timeout: TimeLimits.playerReady)
        if place.isValid, place > .zero, let duration = player.currentItem?.duration, duration.isValid, place < duration {
            _ = await player.seek(to: place, toleranceBefore: .zero, toleranceAfter: .zero)
        }
        // Not "was it playing before": a pause or a resume may have arrived during the awaits.
        if wantsPlay, !tornDown { player.play() }
    }

    private static func text(_ error: Error) -> String {
        (error as? RendererError)?.description ?? error.localizedDescription
    }

    /// Returns once the looper and the first item are ready, or throws the player's own error.
    private func waitUntilReady(timeout: TimeInterval) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            if let failure { throw RendererError(failure) }
            if tornDown { throw RendererError("replaced by a newer request") }
            if looper?.status == .ready, player.currentItem?.status == .readyToPlay { return }
            if Date() > deadline {
                throw RendererError("the player did not become ready within \(Int(timeout)) s")
            }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    /// The player's error, if it has failed.
    public var failure: String? {
        if let switchFailure { return switchFailure }
        if let looper, looper.status == .failed {
            return "the looper failed: \(looper.error?.localizedDescription ?? "unknown error")"
        }
        if let item = player.currentItem, item.status == .failed {
            return "the player item failed: \(item.error?.localizedDescription ?? "unknown error")"
        }
        if player.status == .failed {
            return "the player failed: \(player.error?.localizedDescription ?? "unknown error")"
        }
        return nil
    }

    /// True only while frames are really advancing.
    public var isAdvancing: Bool {
        !tornDown && player.timeControlStatus == .playing && player.currentItem?.status == .readyToPlay
    }

    public var position: Double {
        let seconds = player.currentTime().seconds
        return seconds.isFinite ? seconds : 0
    }

    public var loopCount: Int { looper?.loopCount ?? 0 }

    public func resume() {
        guard !tornDown else { return }
        wantsPlay = true
        // While the sound is being switched there may be no item to play; the switch starts
        // the new one when it is ready.
        guard !switchingSound, switchFailure == nil else { return }
        player.play()
    }

    public func setFailureHandler(_ handler: @escaping @MainActor () -> Void) {
        failureHandler = handler
    }

    /// The layer keeps the last decoded frame by itself, so `keepPicture` needs nothing extra.
    public func pause(keepPicture: Bool) {
        guard !tornDown else { return }
        wantsPlay = false
        player.pause()
    }

    public func applyProperties(changed: PropertyPayload, all: PropertyPayload) async throws {
        throw RendererError("a video wallpaper has no properties that can change what it shows")
    }

    public var wantsPointer: Bool { false }
    public func pointerMoved(to point: CGPoint) {}

    public var status: RendererStatus {
        let failure = failure
        let bounds = container.bounds.size.width > 0 ? container.bounds.size : (target?.pointSize ?? .zero)
        let rect = pictureRect(in: bounds)
        func rounded(_ value: Double) -> Double { (value * 100).rounded() / 100 }
        let video = VideoStatus(rate: rounded(Double(tornDown ? 0 : player.rate)), playbackRate: options.rate,
                                volume: rounded(Double(player.volume)), pictureX: rounded(rect.minX), pictureY: rounded(rect.minY),
                                pictureWidth: rounded(rect.width), pictureHeight: rounded(rect.height), flipped: options.flip)
        return RendererStatus(kind: kind, health: failure == nil ? "ok" : "failed", failure: failure, video: video)
    }

    public func refreshStatus(limit: TimeInterval) async {}
    public func checkHealth() async {}

    /// The player layer presents the decoder's frames at the video's own size, and the container
    /// lays it out again when the window changes. The pixels per point matter for `center` only.
    public func targetChanged(_ target: RenderTarget) {
        self.target = target
        applyLayerOptions()
    }

    /// Releases the decoder and the layer. The object is useless afterwards.
    public func teardown() {
        guard !tornDown else { return }
        tornDown = true
        player.pause()
        looper?.disableLooping()
        player.removeAllItems()
        layer.player = nil
        layer.removeFromSuperlayer()
        container.removeFromSuperlayer()
        for mirror in mirrors {
            mirror.layer.player = nil
            mirror.layer.removeFromSuperlayer()
            mirror.container.removeFromSuperlayer()
        }
        mirrors = []
    }
}
