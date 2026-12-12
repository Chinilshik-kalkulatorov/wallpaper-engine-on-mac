import AgentCore
import AgentRenderers
import AppKit

/// What a display is showing: the item, what its renderer needs, and the values of its properties.
struct ShownWallpaper {
    enum Content {
        /// A file that is known to play (the media file or its remuxed copy).
        case video(PreparedMedia)
        /// The origin and the storage of the item.
        case web(WebItemIdentity)
        /// The engines to try, in order, each with its host and where its files go.
        case scene(ScenePlan)
        /// Round 3 of 1.0.0 (capability `image`): a picture file.
        case image(URL)
    }

    let item: ResolvedItem
    var content: Content
    /// Changed by the `mute` request while the wallpaper is shown.
    var muted: Bool
    let allowNetwork: Bool
    /// Increment 11 (capability `preset-files`): what the `set` named as `presetRoot` (kept and
    /// saved for every kind of wallpaper), and the folder that is really served behind a web
    /// wallpaper's item folder: the named one, or the folder of the preset the `set` named.
    var presetRootRequest: String?
    var presetRoot: URL?
    var properties: PropertySet
    /// The playback options the owner set (`set`, `set-options`); what is not named has its default.
    var optionChanges = OptionChanges()
    /// The client's key of the playlist item this is, when a playlist shows it.
    var playlistKey: String?
    /// Review of round 2 of 1.0.0: set only on the copy a renderer is made with
    /// (`DisplaySession.audible`): the session silences the wallpaper on top of its own sound
    /// switch (a rule with the action `mute`, the rule `audioOutput`, the second copy of a
    /// layout). A renderer that can be silenced apart from the switch is made silenced
    /// (`WallpaperRenderer.silencesApart`); any other is made muted.
    var silenced = false
    /// Round 3 of 1.0.0 (capability `reset-web-storage`): the page's own web storage is emptied
    /// before this load. Only for the load the request asked for: the wallpaper the session keeps
    /// (`current`) never carries it, so a rebuild or a reload does not empty it again.
    var clearStorage = false
    /// 1.1.0 (contract rule 3): for a scene, whether its description has a sound layer
    /// (`SceneSound`); nil when it could not be read, or for another kind.
    var declaresSound: Bool?

    /// 1.1.0 (contract rule 3): whether what is shown has sound of its own that can be heard,
    /// apart from any switch (`WallpaperSound.audible`): never at a volume of 0; a video with an
    /// audio track, a scene with a sound layer (one whose description could not be read counts
    /// as having one), any web page (whether a page will play sound cannot be known before it
    /// does; WebKit slows a covered page's drawing by itself), never a picture.
    func hasSound(volume: Double) -> Bool {
        switch content {
        case .video(let media): return WallpaperSound.audible(kind: .video, audioTrack: media.info.hasAudio, volume: volume)
        case .scene: return WallpaperSound.audible(kind: .scene, declaresSound: declaresSound, volume: volume)
        case .web: return WallpaperSound.audible(kind: .web, volume: volume)
        case .image: return WallpaperSound.audible(kind: .image, volume: volume)
        }
    }

    /// For a scene: what the `set` asked for, an engine name or `auto`.
    var engineRequest: String? {
        if case .scene(let plan) = content { return plan.request }
        return nil
    }

    var media: PreparedMedia? {
        if case .video(let media) = content { return media }
        return nil
    }

    /// What the log calls the thing that is opened.
    var payloadDescription: String {
        switch content {
        case .video(let media): return media.playback.path
        case .web(let identity): return "\(item.payload.path) as \(identity.origin)"
        case .scene(let plan):
            let engines = plan.candidates.map(\.engine).joined(separator: ", then ")
            return "\(item.payload.path) with the scene engine \(engines) (asked for: \(plan.request))"
        case .image(let file): return file.path
        }
    }

    /// What the session keeps as `current`: without the one-shot `clearStorage`.
    var kept: ShownWallpaper {
        var copy = self
        copy.clearStorage = false
        return copy
    }
}

/// Everything that belongs to one display: its window, its (single) renderer and its pause policy.
@MainActor
final class DisplaySession {
    /// Creates the renderer for a wallpaper, given the display's render target.
    typealias RendererFactory = @MainActor (ShownWallpaper, RenderTarget) -> any WallpaperRenderer

    let displayID: CGDirectDisplayID
    let uuid: String?
    /// The display (increment 7: a description, so that the parts of the split test hook and the
    /// bounding box of a span are displays too). For a span this is the box: its id is
    /// `AgentController.spanID`, its frame the bounding box, and `panes` are the displays.
    private(set) var display: DisplayDescription
    /// The displays this session draws on: the display itself, or every display of a span.
    private(set) var panes: [DisplayDescription]
    /// True for the session of the layout `span` (also with one display).
    let spanned: Bool
    /// The longest side a span is drawn at (`SpanGeometry.maximumSide`, or the test hook's).
    private let spanMaximumSide: Int
    /// Increment 7: the layout `clone` lets only the main display's copy play its sound (and the
    /// screensaver's own wallpaper only the first display's), so that it is not heard twice. The
    /// wallpaper keeps its sound setting (`current.muted`); its renderer is told muted, or, where
    /// it can be silenced apart from its sound switch (a web page), silenced (`syncSound`).
    private(set) var silenced = false {
        didSet { if silenced != oldValue { soundMayHaveChanged() } }
    }
    let surface: WallpaperSurface
    /// The pause policy together with the life cycle of the renderer it applies to (AgentCore).
    private(set) var director: PlaybackDirector
    var policy: PausePolicy { director.policy }
    private(set) var renderer: (any WallpaperRenderer)?
    private(set) var current: ShownWallpaper? {
        // 1.1.0: another wallpaper, its switch or its volume can change whether it plays sound.
        didSet { soundMayHaveChanged() }
    }
    private(set) var lastError: String?
    /// The code of `lastError` (reported as `display.errorCode`, which the Russian menu reads).
    private(set) var lastErrorCode: ErrorCode?
    /// Set while the renderer of `current` has been unloaded during a hold (`HeldBudget`): the
    /// reason. The wallpaper is loaded again as soon as it has to be seen.
    private(set) var unloaded: String?
    /// Raised by every start and stop, so that a start overtaken during an `await` gives up.
    private var generation = 0
    /// Raised by every pause command, so that a budget check scheduled for an older hold gives up.
    private var holdSerial = 0
    /// The `keepPicture` of the last pause sent to the renderer; nil while it plays.
    private var pictureSent: Bool?
    /// What the renderer was created with, or last told about.
    private var target: RenderTarget
    /// Rebuilds of a failed renderer (at most 2 in 10 minutes).
    private var rebuilds = RebuildLimit()
    /// What the session itself did to the wallpaper that the owner should know (the page was
    /// loaded again for a change of the sound switch). Shown with the renderer's notes.
    private var sessionNotes: [String] = []
    /// Set once the next scene engine got its one try after the rebuild limit was reached.
    private var engineFallbackUsed = false
    private let level: Int
    /// The rules that shape the render target: the default frame-rate limit and the share of the
    /// display's pixels scenes are drawn with (`setRules`).
    private var frameRate: Int
    private var sceneScale: Double
    private let log: FileLog
    private let makeRenderer: RendererFactory
    /// Called whenever the renderer starts, stops, plays or pauses (the controller starts and
    /// stops forwarding the pointer with it).
    var onPlaybackChange: (() -> Void)?
    /// Test hook: treat the window as visible whatever the window server says.
    private let ignoreOcclusion: Bool
    /// Test hook (`test-hook` `occlusion`): the window counts as covered (true) or uncovered
    /// (false) whatever the window server says; nil for the real state.
    var fakeCovered: Bool? {
        didSet { if fakeCovered != oldValue { syncOcclusion() } }
    }
    /// The action of the rule `whenCovered`: `pause` and `stop` hold a covered wallpaper (the old
    /// `pauseWhenCovered`), `run` and `mute` keep it playing, and `pause-picture` (1.1.0) holds
    /// it only while it plays no sound (`holdsForCover`); one that plays sound plays on and only
    /// its picture is held (`pictureHeldBy`).
    private(set) var coverAction: RuleAction = .pause
    /// Round 3 of 1.0.0 (capability `app-rules`): set while an application rule acts on this
    /// display. Its action replaces the playback lists, `whenCovered` among them, so the cover
    /// does not hold the wallpaper meanwhile (the rule's own reason `app-rule` does, when it says so).
    var appRuleActs = false {
        didSet { if appRuleActs != oldValue { syncOcclusion() } }
    }
    /// Set while the application rule that stops this wallpaper is about the cover (`covered`,
    /// `fullscreen`): its window stays in place, as for `whenCovered`, so that the agent hears
    /// that the cover is gone.
    var appRuleWatchesCover = false
    /// Round 2 of 1.0.0 (capability `quality`): the quality rules a scene host is given.
    private var quality: SceneQualitySettings?
    /// Capability `playback-rules`: a rule (or the rule `audioOutput`) silences the wallpaper.
    private(set) var ruleSilenced = false {
        didSet { if ruleSilenced != oldValue { soundMayHaveChanged() } }
    }
    /// The rules that stop the wallpaper now (action `stop`); empty when none does.
    private(set) var ruleStops: [String] = []
    /// What the rules last made of this display, for the status.
    var playbackState: PlaybackRuleState?
    /// Present while playback is stopped and the renderer unloaded for it: `user`
    /// (`stop-playback`) or `rule: <names>`.
    private(set) var stopped: String?
    /// True while the window of a stopped wallpaper is ordered out, so that the system
    /// wallpaper shows instead of a black window (`syncStop`). It is ordered in again when the
    /// wallpaper is loaded.
    private var stoppedHidden = false
    /// The renderer of a fade that is being prepared behind the one that shows.
    private var incoming: (any WallpaperRenderer)?
    /// Renderers that are fading out; each is torn down when its fade is over.
    private var outgoing: [any WallpaperRenderer] = []
    /// Called when `isSeen` changes (the playlists count time only while it is true).
    var onSeenChange: ((Bool) -> Void)?
    /// Called when the session lost the wallpaper on its own account (not because a request
    /// asked for something else): it gave up after the rebuild limit, or a rebuild, a reload or
    /// a load for a new rule failed. The display shows nothing then. Gets the playlist key of
    /// the wallpaper that was lost and why; a playlist skips that item.
    var onWallpaperLost: ((_ playlistKey: String?, _ failure: Failure) -> Void)?
    /// The wallpaper that showed before a fade that could not be shown, whose scene host was
    /// ended for that fade: it is driven by the policy again only in `finishChange`, so that a
    /// playlist that tries the next item at once does not start the old host in between.
    private var awaitingResume: (any WallpaperRenderer)?
    private var lastSeen = false

    /// How the window looks while it shows the screensaver (increment 7): its level, its Spaces
    /// and whether it takes mouse clicks.
    struct ScreensaverLook: Equatable {
        var level: Int
        var behavior: NSWindow.CollectionBehavior
        var takesMouse: Bool
    }

    /// Set while the screensaver shows this display's own wallpaper (source `current`): the
    /// window is raised to it, and counts as uncovered (nothing can cover it there).
    private(set) var raised: ScreensaverLook?
    /// The look of a session that exists only to show the screensaver's own wallpaper.
    private let fixedLook: ScreensaverLook?
    /// What the window has now: the screensaver's look, or the wallpaper's.
    private var look: ScreensaverLook? { raised ?? fixedLook }

    /// `panes` (increment 7, the layout `span`): the displays of the box `display` stands for;
    /// nil for a display of its own.
    init(display: DisplayDescription, panes: [DisplayDescription]? = nil, spanned: Bool = false,
         spanMaximumSide: Int = SpanGeometry.maximumSide, level: Int, frameRate: Int, sceneScale: Double = 1,
         coverAction: RuleAction = .pause, initialReasons: Set<PauseReason>, ignoreOcclusion: Bool, log: FileLog,
         role: String = "Wallpaper", screensaverLook: ScreensaverLook? = nil,
         makeRenderer: @escaping RendererFactory) {
        self.fixedLook = screensaverLook
        self.coverAction = coverAction
        self.sceneScale = sceneScale
        self.ignoreOcclusion = ignoreOcclusion
        self.display = display
        let panes = panes ?? [display]
        self.panes = panes
        self.spanned = spanned
        self.spanMaximumSide = spanMaximumSide
        self.displayID = display.id
        self.uuid = display.uuid
        self.level = level
        self.frameRate = frameRate
        self.log = log
        self.makeRenderer = makeRenderer
        self.director = PlaybackDirector(reasons: initialReasons)
        self.surface = WallpaperSurface(panes: panes.map { ($0.id, $0.frame.rect, $0.name) }, box: display.frame.rect,
                                        level: screensaverLook?.level ?? level, role: role)
        self.target = Self.target(display: display, panes: panes, frameRate: frameRate, sceneScale: sceneScale,
                                  spanMaximumSide: spanMaximumSide)
        _ = reassertSurface(shouldBeVisible: false)
    }

    /// 1.1.1, the rule `hideIcons`: the level just above the Finder's desktop icons while the
    /// wallpaper is to be seen whole, nil otherwise. The window then takes the clicks itself, so
    /// that nothing reaches the icons it covers (`AgentController` forwards them to a wallpaper
    /// that takes clicks).
    private(set) var iconCoverLevel: Int?
    /// The wallpaper's own level now: above the icons while they are covered.
    private var wallpaperLevel: Int { iconCoverLevel ?? level }

    /// Covers the desktop icons (`coverLevel`) or uncovers them (nil).
    func setIconCover(_ coverLevel: Int?) {
        guard coverLevel != iconCoverLevel else { return }
        iconCoverLevel = coverLevel
        let corrections = reassertSurface(shouldBeVisible: (current != nil && !stoppedHidden) || raised != nil)
        log.write("display \(displayID): " + (coverLevel.map { "the wallpaper covers the desktop icons (level \($0))" } ?? "the desktop icons show again (level \(level))")
            + (corrections.isEmpty ? "" : " (\(corrections.joined(separator: "; ")))"))
        syncOcclusion()
    }

    /// The window's level, behaviour and click-through as they must be now.
    private func reassertSurface(shouldBeVisible: Bool) -> [String] {
        surface.reassert(level: look?.level ?? wallpaperLevel, layerScale: target.scale, shouldBeVisible: shouldBeVisible,
                         behavior: look?.behavior ?? WallpaperSurface.collectionBehavior,
                         ignoresMouse: look.map { !$0.takesMouse } ?? (iconCoverLevel == nil))
    }

    /// The displays' sleep is read from these (the real displays behind the parts of the split hook).
    var physicalIDs: [CGDirectDisplayID] { Array(Set(panes.map(\.physicalID))).sorted() }

    /// Each display of the session with the number of its window (the screensaver's status).
    var windows: [(display: CGDirectDisplayID, number: Int?)] {
        panes.enumerated().map { ($0.element.id, surface.windowNumber(pane: $0.offset)) }
    }

    /// What a renderer is made with: the wallpaper, and whether the session silences it now
    /// (`ShownWallpaper.silenced`; the one place that makes renderers mutes one that cannot be
    /// silenced apart from its sound switch).
    private func audible(_ wallpaper: ShownWallpaper) -> ShownWallpaper {
        var copy = wallpaper
        copy.silenced = silenced || ruleSilenced
        return copy
    }

    /// What a renderer has of the wallpaper's sound: what it was made with, or last took.
    private struct Sound: Equatable {
        /// Its sound switch.
        var muted: Bool
        /// Silenced apart from the switch (only a renderer whose `silencesApart` is true).
        var silenced: Bool
    }

    /// What `renderer` should have of the sound of `wallpaper` now: its own switch and what
    /// silences it (a rule, the layout).
    private func soundWanted(for wallpaper: ShownWallpaper, by renderer: any WallpaperRenderer) -> Sound {
        let silence = silenced || ruleSilenced
        return renderer.silencesApart ? Sound(muted: wallpaper.muted, silenced: silence)
            : Sound(muted: wallpaper.muted || silence, silenced: false)
    }

    /// What the renderer that shows (`renderer`) has of the sound.
    private var soundTold: Sound?
    /// True while `syncSound` runs (it looks again after every step).
    private var soundSyncRuns = false

    /// Increment 7: only one copy of a wallpaper shown on several displays plays its sound. A
    /// change while a wallpaper with sound shows reaches its renderer at once.
    func setSilenced(_ value: Bool) async {
        guard value != silenced else { return }
        silenced = value
        log.write("display \(displayID): " + (value ? "its copy of the wallpaper plays no sound (another display's does)" : "its wallpaper plays its own sound"))
        await syncSound()
    }

    /// Round 2 of 1.0.0 (capability `playback-rules`): a rule with the action `mute` holds (or
    /// held until less than 5 s ago), or the rule `audioOutput` is off. The wallpaper's own
    /// switch `muted` stays what the owner chose.
    ///
    /// The word is taken at once (the status says `mutedByRule` from now on); the renderer is
    /// told right after, and a renderer that is still being made is told before it plays.
    func setRuleSilenced(_ value: Bool, because reason: String) {
        guard value != ruleSilenced else { return }
        ruleSilenced = value
        log.write("display \(displayID): " + (value ? "silenced by the rules (\(reason))" : "no rule silences the wallpaper any more (\(reason))"))
        Task { @MainActor [weak self] in await self?.syncSound() }
    }

    /// Brings the renderer that shows to the sound its wallpaper has now: its own switch, and
    /// what silences it (a rule, the layout). It looks again after every step, so a change that
    /// arrives while the renderer is being told is not lost. Nothing happens while a wallpaper
    /// starts: the end of `start` and of `crossfade` tells the new renderer before it plays
    /// (`catchUpSound`), and the watchdog looks again after a renderer did not take it.
    ///
    /// A rule never loads a wallpaper again (review of round 2: a web page used to be loaded
    /// anew for every mute by rule and again when it ended): a renderer that can be silenced
    /// apart from its sound switch is silenced, any other takes `setMuted` while it plays. Only
    /// the owner's own switch can need a new load (a web page), and one he changed while the
    /// wallpaper was silenced anyway is taken when the silence ends.
    private func syncSound() async {
        guard !soundSyncRuns else { return }
        soundSyncRuns = true
        defer { soundSyncRuns = false }
        var steps = 0
        while let wallpaper = current, let renderer, let told = soundTold, steps < 8 {
            let wanted = soundWanted(for: wallpaper, by: renderer)
            guard wanted != told else { return }
            steps += 1
            let mine = generation
            do {
                if wanted.muted != told.muted, !wanted.silenced {
                    let outcome = try await renderer.setMuted(wanted.muted)
                    // Another renderer shows by now: it is looked at instead.
                    guard mine == generation, self.renderer === renderer else { continue }
                    switch outcome {
                    case .live:
                        soundTold?.muted = wanted.muted
                        log.write("display \(displayID): sound \(wanted.muted ? "off" : "on") for the renderer")
                    case .reloaded(let note):
                        soundTold?.muted = wanted.muted
                        log.write("display \(displayID): sound \(wanted.muted ? "off" : "on") for the renderer: \(note)")
                    case .needsRebuild(let note):
                        // The fade that is being prepared replaces this wallpaper: loading it
                        // again would end the fade. A fade that fails looks again.
                        guard incoming == nil, let now = current else { return }
                        log.write("display \(displayID): sound \(wanted.muted ? "off" : "on"): \(note)")
                        if let failure = await start(now, ticket: nil) {
                            log.write("display \(displayID): loading again for the sound failed: \(failure.message)")
                            return
                        }
                        sessionNotes.removeAll { $0.hasPrefix("the sound was switched") }
                        sessionNotes.append(note)
                    }
                } else if wanted.silenced != told.silenced {
                    try await renderer.setSilenced(wanted.silenced)
                    guard mine == generation, self.renderer === renderer else { continue }
                    soundTold?.silenced = wanted.silenced
                    log.write("display \(displayID): the wallpaper \(wanted.silenced ? "is silenced" : "sounds again") while it goes on")
                } else {
                    // Only its own switch differs, and it is silenced anyway: taken when the
                    // silence ends.
                    return
                }
            } catch {
                guard mine == generation, self.renderer === renderer else { continue }
                log.write("display \(displayID): the renderer did not take the sound (\(wanted.muted ? "off" : "on")"
                    + "\(wanted.silenced ? ", silenced" : "")): \(error); the watchdog tries again")
                return
            }
        }
    }

    /// The end of a start or a fade, before the new renderer plays: what silences the wallpaper
    /// may have changed while the renderer was being made (review of round 2: a mute by rule
    /// that arrived during a load was lost, and so was its end). `made` is what the renderer
    /// was made with; the answer is what it has now. A renderer that does not take it keeps
    /// what it had, and the watchdog tries again (`syncSound`).
    private func catchUpSound(_ created: any WallpaperRenderer, showing wallpaper: ShownWallpaper, madeWith made: Sound,
                              generation mine: Int) async -> Sound {
        var told = made
        var steps = 0
        while mine == generation, steps < 4 {
            let wanted = soundWanted(for: wallpaper, by: created)
            guard wanted != told else { break }
            steps += 1
            do {
                if wanted.silenced != told.silenced {
                    try await created.setSilenced(wanted.silenced)
                    told.silenced = wanted.silenced
                } else {
                    // (Its own switch cannot differ for a renderer that is silenced apart: the
                    // wallpaper is the one the renderer was made with.)
                    if case .needsRebuild = try await created.setMuted(wanted.muted) { break }
                    told.muted = wanted.muted
                }
                log.write("display \(displayID): what silences the wallpaper changed while it was loading; its renderer was told "
                    + "before it plays (sound \(told.muted || told.silenced ? "off" : "on"))")
            } catch {
                log.write("display \(displayID): the new renderer did not take the sound that holds now: \(error); the watchdog tries again")
                break
            }
        }
        return told
    }

    /// Puts what a renderer shows into the windows: for a span, the renderer's own presentation
    /// in the first pane laid out at the size of the box, a mirror of it in each other pane
    /// (each window shows its part), or each pane's own presentation (a web page).
    private func attach(_ renderer: any WallpaperRenderer, hidden: Bool = false) {
        guard panes.count > 1 else {
            surface.attach(renderer.presentation, hidden: hidden)
            return
        }
        var pieces: [WallpaperSurface.Piece] = []
        for index in panes.indices {
            if let own = renderer.ownPresentation(pane: index) {
                pieces.append(.own(own))
            } else if index == 0 {
                pieces.append(.box(renderer.presentation))
            } else if let mirror = renderer.makeMirror() {
                pieces.append(.box(.layer(mirror)))
            } else {
                pieces.append(.none)
                log.write("display \(panes[index].id): the \(renderer.kind) renderer cannot show its part of the span here")
            }
        }
        surface.attach(renderer.presentation, pieces: pieces, hidden: hidden)
    }

    /// The level the window is at.
    var windowLevel: Int { look?.level ?? wallpaperLevel }

    // MARK: Screensaver

    /// The screensaver shows this display's own wallpaper (source `current`): the window is
    /// raised to `look`, shown (black when the display shows nothing) and put in front of its
    /// level; it counts as uncovered from now on, so the wallpaper plays.
    func raise(to look: ScreensaverLook) {
        raised = look
        let corrections = reassertSurface(shouldBeVisible: true)
        surface.orderFront()
        log.write("display \(displayID): the window shows the screensaver at level \(look.level)"
            + (corrections.isEmpty ? "" : " (\(corrections.joined(separator: "; ")))"))
        syncOcclusion()
    }

    /// The screensaver is over: the window goes back to the wallpaper's level, and is hidden when
    /// the display shows nothing.
    func lower() {
        guard raised != nil else { return }
        raised = nil
        _ = reassertSurface(shouldBeVisible: current != nil && !stoppedHidden)
        if current == nil { surface.hide() }
        log.write("display \(displayID): the window is back at level \(wallpaperLevel)")
        syncOcclusion()
    }

    /// The scene host of the display's own wallpaper is ended now and a picture of its last frame
    /// stays (as for a fade), so that the screensaver's scene does not run next to it on this 8 GB
    /// Mac. The wallpaper's host comes back when it plays again. True only when a host was there
    /// (running or being started) and was ended.
    ///
    /// A wallpaper that is still loading (a start, or the new side of a fade) is left alone here:
    /// the screensaver waits for the requests under way first, and a load that finishes while
    /// the display is held for the screensaver ends its host at once (`endHostHeldForScreensaver`).
    func releaseSceneHost() async -> Bool {
        guard let renderer, renderer.kind == "scene", current != nil else { return false }
        let had = renderer.status.scene.map { $0.host != "ended" } ?? false
        _ = await renderer.releaseForTransition()
        return had
    }

    /// Raised by every start, fade, stop and end: 0 while nothing was ever asked of the session.
    var changeSerial: Int { generation }

    /// Review of increment 7: a scene that finished loading (a start, or the new side of a fade)
    /// while the display is held for the screensaver's own wallpaper has its host ended at once,
    /// with a picture of its frame kept, instead of after the scene idle time: the screensaver's
    /// scene host runs alone. It comes back when the wallpaper plays again.
    private func endHostHeldForScreensaver(_ created: any WallpaperRenderer, generation mine: Int) async {
        guard created.kind == "scene", policy.reasons.contains(.screensaver), !policy.shouldPlay,
              mine == generation, renderer === created else { return }
        if await created.releaseForTransition() {
            log.write("display \(displayID): its scene finished loading while the screensaver's wallpaper shows; its host was ended at once, a picture of its frame stays")
        }
    }

    /// The renderer's own process is gone: for the screensaver, which waits for its scene host
    /// to end before the displays' own scenes play again.
    func releaseAndEnd() async {
        if let renderer, renderer.kind == "scene" { _ = await renderer.releaseForTransition() }
        shutdown()
    }

    /// The display's point size and the resource policy's limits: pixels per point capped at the
    /// physical panel, the frame-rate cap and the share of the pixels scenes are drawn with.
    /// For a span (increment 7): the size of the bounding box, drawn with the largest pixels per
    /// point of its displays and at most `SpanGeometry.maximumSide` pixels a side, with the
    /// displays as its panes.
    private static func target(display: DisplayDescription, panes: [DisplayDescription], frameRate: Int, sceneScale: Double,
                               spanMaximumSide: Int) -> RenderTarget {
        guard panes.count > 1 else {
            var target = RenderTarget.display(pointWidth: display.frame.width, pointHeight: display.frame.height,
                                              backingScale: display.backingScale,
                                              panelPixelWidth: display.panelPixels.map { Double($0.width) },
                                              panelPixelHeight: display.panelPixels.map { Double($0.height) }, frameRate: frameRate,
                                              sceneScale: sceneScale)
            target.displayMaximumFPS = display.maximumFramesPerSecond
            return target
        }
        let box = display.frame
        let drawing = SpanGeometry.drawing(box: box, displays: panes, maximumSide: spanMaximumSide)
        var target = RenderTarget(pointWidth: box.width, pointHeight: box.height, scale: drawing.scale, frameRate: frameRate,
                                  sceneScale: sceneScale)
        target.panes = panes.map { SpanPane(display: $0.id, frame: SpanGeometry.part(of: $0.frame, in: box), scale: $0.scale) }
        // A span is drawn once for every screen of it: no faster than the slowest of them shows.
        target.displayMaximumFPS = panes.compactMap(\.maximumFramesPerSecond).min()
        return target
    }

    private func currentTarget() -> RenderTarget {
        var target = Self.target(display: display, panes: panes, frameRate: frameRate, sceneScale: sceneScale,
                                 spanMaximumSide: spanMaximumSide)
        target.quality = quality
        return target
    }

    /// The rules `fps`, `sceneScale` and `whenCovered` changed (`set-rules`): the render
    /// target is worked out again and the renderer told (a scene host draws at the new share of
    /// the pixels), a wallpaper whose own option `fps` was never set follows the new default
    /// (loaded again where its renderer needs that, which `renderer.notes` then says), and the
    /// covered window is let play, or held, at once.
    func setRules(frameRate: Int, sceneScale: Double, coverAction: RuleAction, quality: SceneQualitySettings? = nil) async {
        if coverAction != self.coverAction {
            self.coverAction = coverAction
            syncOcclusion()
        }
        if let quality, quality != self.quality {
            let before = self.quality
            self.quality = quality
            updateTarget()
            await followQuality(from: before)
        }
        guard frameRate != self.frameRate || sceneScale != self.sceneScale else { return }
        let previous = self.frameRate
        self.frameRate = frameRate
        self.sceneScale = sceneScale
        updateTarget()
        // A wallpaper that is still starting (or fading in) has no `current` yet: the end of
        // `start` and of `crossfade` compares the rule it was made with to the rule now.
        await followRuleFrameRate(from: previous)
    }

    /// The quality rules for a session that shows nothing yet (it is being made).
    func setQuality(_ quality: SceneQualitySettings) {
        self.quality = quality
        target = currentTarget()
    }

    /// Capability `quality`: «a change reloads the scene». A scene whose host takes the quality
    /// settings is loaded again with the new ones (a note in the status says so); for any other
    /// wallpaper nothing happens (`renderer.scene.quality.support` is `none` for a scene).
    private func followQuality(from previous: SceneQualitySettings?) async {
        guard previous != nil, let wallpaper = current, wallpaper.item.kind == .scene, incoming == nil, let renderer,
              renderer.status.scene?.quality?.support == SceneQualityStatus.supportHost else { return }
        let note = "the scene was loaded again for the new quality settings"
        log.write("display \(displayID): \(note)")
        if let failure = await start(wallpaper, ticket: nil) {
            log.write("display \(displayID): loading again for the quality settings failed: \(failure.message)")
            return
        }
        sessionNotes.removeAll { $0 == note }
        sessionNotes.append(note)
    }

    /// Capability `playback-rules`: what the rules make of this display now. The reasons of
    /// `PlaybackRules.ownReasons` go into the policy (the others reach it through the events
    /// they always had), and a rule that stops unloads the renderer once the wallpaper is held.
    func applyRules(_ outcome: RuleOutcome) {
        for reason in PlaybackRules.ownReasons.sorted(by: { $0.rawValue < $1.rawValue }) {
            let holds = outcome.holds.contains(reason)
            if policy.reasons.contains(reason) != holds { apply(.rule(reason, holds: holds)) }
        }
        ruleStops = outcome.stoppedBy
        syncStop()
        pictureHeldBy = outcome.pictureHeldBy
        syncPictureHold()
    }

    // MARK: Sound wins (1.1.0)

    /// 1.1.0 (contract rule 3, «sound wins over a covered desktop»): true while the wallpaper
    /// plays sound: it has sound of its own (`ShownWallpaper.hasSound`), its switch is on, and
    /// neither the layout (the second copy of a clone) nor a rule (`mute`, `audioOutput`)
    /// silences it. A rule with the action `pause-picture` then keeps it playing and holds only
    /// its picture.
    var playsSound: Bool {
        guard let wallpaper = current, !wallpaper.muted, !silenced, !ruleSilenced else { return false }
        return wallpaper.hasSound(volume: options?.volume ?? 1)
    }

    /// The rules that hold only the picture now (`RuleOutcome.pictureHeldBy`, from the last
    /// look of the rules), for the status and the renderer.
    private(set) var pictureHeldBy: [String] = []
    /// What the renderer that shows was told by `setPictureHeld`, and which renderer it was.
    private var pictureHoldTold: (renderer: ObjectIdentifier, held: Bool)?
    /// `playsSound` at the last look, so that a change is acted on once.
    private var lastPlaysSound = false
    /// Called when `playsSound` changed (the switch, a rule's silence, the layout, another
    /// wallpaper): the controller looks at the rules again, since `pause-picture` depends on it.
    var onSoundChange: (() -> Void)?

    /// Tells the renderer that shows whether only its picture is held: while a rule holds the
    /// picture alone and the wallpaper plays. A held or unloaded wallpaper has nothing to tell.
    private func syncPictureHold() {
        guard let renderer else {
            pictureHoldTold = nil
            return
        }
        let held = !pictureHeldBy.isEmpty && current != nil && director.phase == .ready && policy.shouldPlay
        let id = ObjectIdentifier(renderer)
        if let told = pictureHoldTold, told.renderer == id, told.held == held { return }
        // A renderer made afresh starts with its picture; nothing to say unless it is held.
        if pictureHoldTold?.renderer != id, !held {
            pictureHoldTold = (id, false)
            return
        }
        pictureHoldTold = (id, held)
        renderer.setPictureHeld(held)
        let rules = pictureHeldBy.joined(separator: ", ")
        log.write("display \(displayID): " + (!held ? "the picture is no longer held"
            : renderer.holdsPicture ? "only the picture is held, the sound plays on (\(rules))"
            : "the sound plays on (\(rules)); this renderer does not hold its picture, it plays on as it is"))
    }

    /// Looks whether `playsSound` changed; if so the cover is looked at again (`pause-picture`
    /// holds a covered wallpaper only while it plays no sound) and the controller is told.
    /// Deferred to the next turn of the main actor, so that it never runs inside a change.
    private func soundMayHaveChanged() {
        guard playsSound != lastPlaysSound, !soundCheckPending else { return }
        soundCheckPending = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.soundCheckPending = false
            let now = self.playsSound
            guard now != self.lastPlaysSound else { return }
            self.lastPlaysSound = now
            self.syncOcclusion()
            self.onSoundChange?()
        }
    }
    private var soundCheckPending = false

    /// Why playback is stopped (and the renderer unloaded, or about to be): the owner's
    /// `stop-playback`, or the rules that stop. Nil: nothing stops it.
    private var stopCause: String? {
        if policy.reasons.contains(.stopped) { return "user" }
        return ruleStops.isEmpty ? nil : "rule: " + ruleStops.joined(separator: ", ")
    }

    /// Unloads the renderer of a wallpaper that is held and stopped (`stop-playback`, a rule
    /// with the action `stop`): the wallpaper stays chosen, the window stays in place and black,
    /// and the renderer is made again when the wallpaper plays (`execute`). Nothing happens while
    /// a wallpaper starts or fades; the end of the start looks again.
    private func syncStop() {
        guard let cause = stopCause else {
            // No longer stopped: the word goes; a wallpaper that is still held stays unloaded
            // until it plays, as any unloaded wallpaper does.
            if stopped != nil {
                stopped = nil
                if unloaded != nil, !policy.shouldPlay { unloaded = "unloaded while it was stopped; loaded again when it plays" }
                if stoppedHidden, current != nil {
                    stoppedHidden = false
                    surface.show()
                }
                // Still held, and the hold is one the owner can see (his own pause): the
                // wallpaper is loaded again for its picture, as any unloaded wallpaper is.
                syncPicture()
            }
            return
        }
        guard current != nil, director.phase == .ready, !policy.shouldPlay, incoming == nil, outgoing.isEmpty else { return }
        let text = cause == "user" ? "playback was stopped (stop-playback); the renderer is unloaded until play"
            : "stopped by the \(cause); the renderer is unloaded until the condition ends"
        if renderer != nil {
            log.write("display \(displayID): \(text)")
            discardRenderer()
            pictureSent = nil
            onPlaybackChange?()
        }
        stopped = cause
        unloaded = text
        // The empty window would be a black desktop. It is ordered out, so that the system
        // wallpaper shows, unless a rule about the window's own cover stops the wallpaper: the
        // window has to stay where it is for the agent to hear that it is uncovered again (it
        // is behind other windows then, and nobody sees it).
        let watchesCover = ruleStops.contains("whenCovered") || ruleStops.contains("whenFullscreen")
            || (ruleStops.contains(AppRules.ruleName) && appRuleWatchesCover)
        if watchesCover, stoppedHidden {
            stoppedHidden = false
            surface.show()
        } else if !watchesCover, !stoppedHidden, look == nil {
            stoppedHidden = true
            surface.hide()
        }
    }

    /// The rule `fps` is `frameRate` now and was `previous` for the wallpaper that shows: one
    /// that never set its own `fps` is told (loaded again where its renderer needs that, which
    /// `renderer.notes` then says).
    private func followRuleFrameRate(from previous: Int) async {
        guard let wallpaper = current, wallpaper.optionChanges.fps == nil, previous != frameRate else { return }
        // While a fade is prepared the wallpaper that shows is on its way out: loading it again
        // would end the fade. The end of `crossfade` brings whichever of the two stays up to date.
        guard incoming == nil else { return }
        let frameRate = self.frameRate
        let after = wallpaper.optionChanges.resolved(defaultFPS: frameRate)
        guard let renderer else { return }  // an unloaded wallpaper takes it when it is loaded again
        let mine = generation
        do {
            let outcome = try await renderer.setOptions(after, changed: ["fps"])
            guard mine == generation else { return }
            log.write("display \(displayID): frame-rate limit \(previous) -> \(frameRate) fps (the rule fps)"
                + (outcome.notes.isEmpty ? "" : " (\(outcome.notes.joined(separator: "; ")))"))
            if outcome.needsRebuild {
                let note = "the wallpaper was loaded again for the new frame-rate limit of the rules (\(frameRate) fps)"
                if let failure = await start(wallpaper, ticket: nil) {
                    log.write("display \(displayID): loading again for the rule fps failed: \(failure.message)")
                    return
                }
                sessionNotes.removeAll { $0.hasPrefix("the wallpaper was loaded again for the new frame-rate limit") }
                sessionNotes.append(note)
            }
        } catch {
            log.write("display \(displayID): the renderer did not take the frame-rate limit \(frameRate) of the rules: \(error)")
        }
    }

    /// The end of a start or a fade: a rule that changed while the renderer was being made (it
    /// was made with `made`) reaches it now. The size and share of the pixels went to it with
    /// `targetChanged` already (`updateTarget` tells the renderer that is starting and the one
    /// fading in); the frame rate is an option of the renderer and is told here.
    private func catchUpWithRules(madeWith made: RenderTarget) {
        if made.frameRate != frameRate {
            let previous = made.frameRate
            Task { @MainActor [weak self] in await self?.followRuleFrameRate(from: previous) }
        }
    }

    /// The playback options in force for the wallpaper that is shown.
    private var options: PlaybackOptions? {
        current?.optionChanges.resolved(defaultFPS: frameRate)
    }

    // MARK: Policy

    /// Feeds an event into the policy. The director hands a command back only while the renderer is
    /// ready: an event that arrives while a wallpaper is still starting changes the policy, and the
    /// end of `start` then drives the new renderer from the policy's final state.
    func apply(_ event: PolicyEvent) {
        let played = policy.shouldPlay
        if let command = director.handle(event) {
            execute(command, cause: "\(event)")
        } else if policy.shouldPlay != played {
            // No command reaches a renderer while a wallpaper starts or a fade is prepared, but
            // the pointer and the mouse button follow the policy at once (`wantsPointer`).
            onPlaybackChange?()
        }
        // A hold can change without a command: the owner's pause becomes visible (or stops being
        // visible) when the desktop is uncovered (or covered) again.
        syncPicture()
        // `stop-playback` and a rule that stops unload a wallpaper that is held.
        syncStop()
        // 1.1.0: a picture held alone is told only to a renderer that plays.
        syncPictureHold()
        reportSeen()
    }

    /// True while the owner can see the wallpaper play: it is ready, nothing holds it, and its
    /// window is not covered (with `pauseWhenCovered` false a covered wallpaper plays and is
    /// still not seen). While nothing is shown (after a playlist round in which every item
    /// failed) the display itself counts: seen while nothing but a covered window would hold a
    /// wallpaper there.
    var isSeen: Bool {
        if current == nil {
            return director.policy.reasons.subtracting([.occluded]).isEmpty
        }
        return director.phase == .ready && policy.shouldPlay && !isOccluded
    }

    /// Tells `onSeenChange` when `isSeen` changed.
    func reportSeen() {
        let seen = isSeen
        guard seen != lastSeen else { return }
        lastSeen = seen
        onSeenChange?(seen)
    }

    private func execute(_ command: PlaybackCommand, cause: String) {
        guard let renderer else {
            if command == .play, unloaded != nil { reload(cause: cause) }
            return
        }
        switch command {
        case .play:
            renderer.resume()
            pictureSent = nil
            log.write("display \(displayID): play (\(cause))")
            // A renderer that did not take the sound while it was held (a page that does not
            // answer while it is hidden) is told now, not at the next watchdog round.
            if let wallpaper = current, let told = soundTold, soundWanted(for: wallpaper, by: renderer) != told {
                Task { @MainActor [weak self] in await self?.syncSound() }
            }
        case .pause:
            hold(renderer)
            log.write("display \(displayID): pause (\(reasonList))")
        }
        onPlaybackChange?()
    }

    /// Pauses the renderer with a picture only when the owner can see it (`PausePolicy.keepsPicture`),
    /// and has the cost of a picture-less hold judged once the grace time has passed.
    private func hold(_ renderer: any WallpaperRenderer) {
        let keep = policy.keepsPicture
        renderer.pause(keepPicture: keep)
        pictureSent = keep
        holdSerial += 1
        guard !keep else { return }
        let serial = holdSerial
        let mine = generation
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64((HeldBudget.grace + 2) * 1_000_000_000))
            guard let self, self.generation == mine, self.holdSerial == serial else { return }
            self.unloadIfHeldTooExpensive()
        }
    }

    /// Sends the renderer a new `keepPicture` when the need for a picture changed during a hold,
    /// and loads an unloaded wallpaper again when its pause has become visible.
    private func syncPicture() {
        guard director.phase == .ready, current != nil, !policy.shouldPlay else { return }
        let keep = policy.keepsPicture
        guard let renderer else {
            // Not a wallpaper that is stopped: it has no picture until it plays again.
            if keep, unloaded != nil, stopCause == nil { reload(cause: "the pause became visible") }
            return
        }
        guard let sent = pictureSent, sent != keep else { return }
        hold(renderer)
        log.write("display \(displayID): held \(keep ? "with" : "without") a picture (\(reasonList))")
    }

    private var reasonList: String {
        policy.orderedReasons.map(\.rawValue).joined(separator: ", ")
    }

    /// Reads the window's occlusion state into the policy. Only meaningful while a wallpaper is
    /// shown. A `whenCovered` that does not hold (`run`, `mute`, `pause-picture` with sound) lets a
    /// covered window play.
    func syncOcclusion() {
        guard current != nil else {
            reportSeen()
            return
        }
        apply(.occlusionChanged(occluded: holdsForCover))
    }

    /// What the policy is told about the window's cover: `whenCovered` holds it (1.1.0: its
    /// action `pause-picture` only while the wallpaper plays no sound), and no application rule
    /// acts instead.
    private var holdsForCover: Bool {
        !appRuleActs && isOccluded && PlaybackRules.coverHolds(coverAction, audible: playsSound)
    }

    /// What a `set` request needs to know about this display when it arrives (see `SetTicket`).
    func ticket(userRequest: Bool) -> PlaybackDirector.SetTicket {
        director.ticket(userRequest: userRequest)
    }

    /// True when a `stop` arrived for this display after the request the ticket belongs to.
    func wasStopped(since ticket: PlaybackDirector.SetTicket) -> Bool {
        !director.admits(ticket)
    }

    /// The window is covered (or on another Space), as the window server says, or as a test
    /// hook says.
    var isOccluded: Bool {
        // The screensaver's windows are above everything.
        if look != nil { return false }
        // A window the session ordered out itself (a stopped wallpaper) is not covered by anything.
        if stoppedHidden { return false }
        if let fakeCovered { return fakeCovered }
        return ignoreOcclusion ? false : surface.isOccluded
    }

    // MARK: Held cost

    /// A renderer that is held while nobody can see it and still uses more than `HeldBudget`
    /// allows (a page whose worker keeps running, a busy loop) is unloaded. The wallpaper stays
    /// chosen (`current`), the window stays black and ordered in so that its occlusion is still
    /// reported, and the renderer is made again when the wallpaper has to be seen.
    private func unloadIfHeldTooExpensive() {
        guard director.phase == .ready, current != nil, let renderer, !policy.shouldPlay, !policy.keepsPicture,
              let held = renderer.status.held, HeldBudget.exceeded(held), let cpu = held.cpuSeconds else { return }
        let share = cpu / max(held.seconds, 0.001) * 100
        let used = "used \(String(format: "%.0f", share)) % of a core while held (\(reasonList))"
        // A renderer that can stop its helper and keep what it shows does that (a scene renderer
        // ends its host and keeps a small picture); any other is unloaded.
        if renderer.shedHeldLoad(reason: used) {
            log.write("display \(displayID): the \(renderer.kind) wallpaper \(used); its renderer ended its helper process")
            return
        }
        let reason = "\(used); unloaded until it is shown again"
        log.write("display \(displayID): the \(renderer.kind) wallpaper \(reason)")
        discardRenderer()
        pictureSent = nil
        unloaded = reason
        onPlaybackChange?()
    }

    /// Makes the renderer of an unloaded wallpaper again. Not a rebuild of a failure: it does not
    /// count against the rebuild limit, and like a rebuild it does not end a pause request.
    private func reload(cause: String) {
        guard let wallpaper = current, unloaded != nil else { return }
        unloaded = nil
        stopped = nil
        log.write("display \(displayID): loading the wallpaper again (\(cause))")
        Task { @MainActor in
            if let error = await self.start(wallpaper, ticket: nil) {
                self.log.write("display \(self.displayID): loading again failed: \(error.message)")
            }
        }
    }

    // MARK: Wallpaper

    /// Replaces the wallpaper. The old renderer is torn down before the new one is created, so
    /// there is never more than one per display. Returns an error text on failure; the display then
    /// shows nothing (the system wallpaper) rather than something that pretends to play.
    ///
    /// `ticket` is what the request knew when it arrived; nil for a rebuild by the watchdog. It
    /// decides whether an earlier pause request ends with this wallpaper.
    ///
    /// `fade` (seconds) asks for a fade from the wallpaper that shows: the new renderer is made
    /// and prepared behind the old one, which goes on as it was, and is faded in when it is
    /// ready; the old one is torn down when the fade is over. Two renderers exist for that time
    /// only. When a scene follows a scene, the old scene's host is ended first and its last frame
    /// stays as a picture to fade from, so that two scene hosts never run at once (see README,
    /// "Playlists"). When the new one cannot be shown, the old one stays and goes on.
    func start(_ wallpaper: ShownWallpaper, ticket: PlaybackDirector.SetTicket?, fade: TimeInterval? = nil) async -> Failure? {
        if let fade, let old = renderer, current != nil, unloaded == nil, incoming == nil, director.phase == .ready, surface.isVisible {
            return await crossfade(to: wallpaper, from: old, ticket: ticket, seconds: fade)
        }
        discardRenderer()
        generation += 1
        let mine = generation
        current = nil
        lastError = nil
        lastErrorCode = nil
        unloaded = nil
        stopped = nil
        pictureSent = nil
        // A wallpaper the owner chose gets a fresh allowance of rebuilds.
        if ticket != nil {
            rebuilds.reset()
            sessionNotes = []
            engineFallbackUsed = false
        }
        // From here until `finishStart` no policy command reaches the renderer.
        director.beginStart()
        target = currentTarget()
        let made = target
        let created = makeRenderer(audible(wallpaper), target)
        renderer = created
        let madeSound = soundWanted(for: wallpaper, by: created)
        soundTold = madeSound
        log.write("display \(displayID): loading \(wallpaper.item.kind.rawValue) \"\(wallpaper.item.title)\""
            + (madeSound.muted || madeSound.silenced ? "" : " with its sound on"))
        // A renderer that notices its own failure (a scene host that exits) is looked at right
        // away instead of at the next watchdog round.
        created.setFailureHandler { [weak self, weak created] in
            guard let self, let created, self.renderer === created else { return }
            Task { @MainActor in await self.checkHealth() }
        }
        // A page that registers an audio listener (a scene whose host starts reading the
        // spectrum) changes the demand for sound at once.
        created.setAudioChangeHandler { [weak self] in self?.onPlaybackChange?() }
        // A scene host is told about the agent's audio ring when it starts.
        created.setAudioFeed(feed(for: wallpaper))
        attach(created)
        showFilters(of: created)
        // Shown (black) while the renderer gets ready, so the window server has settled the
        // window's occlusion state by the time playback starts.
        stoppedHidden = false
        surface.show()
        do {
            let result = try await created.prepare()
            var settle = 0
            while isOccluded && settle < 10 && mine == generation {
                try await Task.sleep(nanoseconds: 50_000_000)
                settle += 1
            }
            guard mine == generation else {
                // A newer start or stop already discarded this renderer.
                created.teardown()
                return Failure(.cancelled, "replaced by a newer request")
            }
            // A rule (or the layout) that began or stopped silencing while the renderer was
            // being made reaches it now, before it plays.
            let sound = await catchUpSound(created, showing: wallpaper, madeWith: madeSound, generation: mine)
            guard mine == generation else {
                created.teardown()
                return Failure(.cancelled, "replaced by a newer request")
            }
            soundTold = sound
            current = wallpaper.kept
            // Whatever happened to the policy during the awaits above (unlock, wake, pause, resume),
            // the renderer is now put into the state the policy asks for, in both directions.
            switch director.finishStart(occluded: holdsForCover, ticket: ticket) {
            case .play: created.resume()
            case .pause: hold(created)
            }
            syncPictureHold()
            log.write("display \(displayID): showing \(wallpaper.item.kind.rawValue) \"\(wallpaper.item.title)\" from \(wallpaper.payloadDescription)"
                + (policy.shouldPlay ? "" : " (held: \(reasonList))"))
            for note in result.notes { log.write("display \(displayID): \(note)") }
            onPlaybackChange?()
            reportSeen()
            catchUpWithRules(madeWith: made)
            await endHostHeldForScreensaver(created, generation: mine)
            // A wallpaper that starts while a rule stops it (or `stop-playback` holds) is
            // unloaded again at once: it stays chosen and plays when the stop ends.
            if mine == generation { syncStop() }
            return nil
        } catch {
            guard mine == generation else { return Failure(.cancelled, "replaced by a newer request") }
            let failure = (error as? RendererError)?.failure ?? Failure(.rendererFailed, error.localizedDescription)
            discardRenderer()
            director.abandonStart()
            surface.hide()
            lastError = failure.message
            lastErrorCode = failure.code
            log.write("display \(displayID): could not start \(wallpaper.payloadDescription): \(failure.message)")
            onPlaybackChange?()
            reportSeen()
            // No ticket: the session made this start on its own account (a rebuild, a reload, a
            // new rule or sound), so the wallpaper that showed is lost without a request asking.
            if ticket == nil { onWallpaperLost?(wallpaper.playlistKey, failure) }
            return failure
        }
    }

    /// The fade of `start`. The policy drives no renderer while the new one is prepared (the
    /// director is `starting`); the old one goes on as it was.
    private func crossfade(to wallpaper: ShownWallpaper, from old: any WallpaperRenderer, ticket: PlaybackDirector.SetTicket?,
                           seconds: TimeInterval) async -> Failure? {
        generation += 1
        let mine = generation
        director.beginStart()
        awaitingResume = nil
        // A fade that is still running ends now: the wallpaper that shows is shown fully and
        // the ones fading out under it go, so a burst of changes keeps at most one outgoing
        // renderer (and one full-size picture) instead of one per change.
        if !outgoing.isEmpty {
            for fading in outgoing {
                fading.teardown()
                surface.detach(fading.presentation)
            }
            outgoing = []
            log.write("display \(displayID): the fade that was still running was ended for the next one")
        }
        surface.finishFade(old.presentation)
        // A scene after a scene: the old host ends now and its last frame stays (one scene host
        // at a time on this 8 GB Mac); if the new one fails, `finishChange` starts it again.
        // Whatever the answer, the old renderer has no host process when the call returns: one
        // that was loading its scene again inside itself was waited for or ended first.
        var released = false
        if old.kind == "scene", case .scene = wallpaper.content, await old.releaseForTransition() {
            released = true
            log.write("display \(displayID): the scene host of the old wallpaper was ended for the fade; its last frame stays meanwhile")
        }
        guard mine == generation, renderer === old else {
            director.cancelStart()
            return Failure(.cancelled, "replaced by a newer request")
        }
        target = currentTarget()
        let made = target
        let created = makeRenderer(audible(wallpaper), target)
        incoming = created
        let madeSound = soundWanted(for: wallpaper, by: created)
        log.write("display \(displayID): loading \(wallpaper.item.kind.rawValue) \"\(wallpaper.item.title)\" behind the wallpaper that shows, for a fade"
            + (madeSound.muted || madeSound.silenced ? "" : " (with its sound on)"))
        created.setFailureHandler { [weak self, weak created] in
            guard let self, let created, self.renderer === created else { return }
            Task { @MainActor in await self.checkHealth() }
        }
        // A page that registers an audio listener (a scene whose host starts reading the
        // spectrum) changes the demand for sound at once.
        created.setAudioChangeHandler { [weak self] in self?.onPlaybackChange?() }
        // A scene host is told about the agent's audio ring when it starts.
        created.setAudioFeed(feed(for: wallpaper))
        attach(created, hidden: true)
        showFilters(of: created)
        do {
            let result = try await created.prepare()
            guard mine == generation, incoming === created else {
                created.teardown()
                surface.detach(created.presentation)
                if incoming === created { incoming = nil }
                return Failure(.cancelled, "replaced by a newer request")
            }
            // As at the end of `start`: what silences the wallpaper now reaches the renderer
            // that fades in, which nothing addressed while it was being made.
            let sound = await catchUpSound(created, showing: wallpaper, madeWith: madeSound, generation: mine)
            guard mine == generation, incoming === created else {
                created.teardown()
                surface.detach(created.presentation)
                if incoming === created { incoming = nil }
                return Failure(.cancelled, "replaced by a newer request")
            }
            incoming = nil
            outgoing.append(old)
            renderer = created
            soundTold = sound
            current = wallpaper.kept
            lastError = nil
            lastErrorCode = nil
            unloaded = nil
            pictureSent = nil
            if ticket != nil {
                rebuilds.reset()
                sessionNotes = []
                engineFallbackUsed = false
            }
            switch director.finishStart(occluded: holdsForCover, ticket: ticket) {
            case .play: created.resume()
            case .pause: hold(created)
            }
            syncPictureHold()
            surface.fadeIn(created.presentation, seconds: seconds)
            // The old one goes when the fade is over, whatever the animation does (a window that
            // is not composited runs no animation).
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds + 0.15) { [weak self, weak old] in
                MainActor.assumeIsolated {
                    guard let self, let old else { return }
                    self.endFade(of: old)
                }
            }
            log.write("display \(displayID): fading in \(wallpaper.item.kind.rawValue) \"\(wallpaper.item.title)\" from \(wallpaper.payloadDescription) "
                + "over \(String(format: "%.1f", seconds)) s" + (policy.shouldPlay ? "" : " (held: \(reasonList))"))
            for note in result.notes { log.write("display \(displayID): \(note)") }
            onPlaybackChange?()
            reportSeen()
            catchUpWithRules(madeWith: made)
            await endHostHeldForScreensaver(created, generation: mine)
            // A wallpaper that starts while a rule stops it (or `stop-playback` holds) is
            // unloaded again at once: it stays chosen and plays when the stop ends.
            if mine == generation { syncStop() }
            return nil
        } catch {
            if incoming === created { incoming = nil }
            created.teardown()
            surface.detach(created.presentation)
            guard mine == generation else { return Failure(.cancelled, "replaced by a newer request") }
            let failure = (error as? RendererError)?.failure ?? Failure(.rendererFailed, error.localizedDescription)
            // The old wallpaper stays and is driven by the policy again (events during the
            // start reached no renderer). A scene whose host was ended for the fade waits for
            // `finishChange`: a playlist tries its next item first, and starting the old host
            // in between would put two hosts next to each other.
            director.cancelStart()
            if released {
                awaitingResume = old
            } else {
                drive(old)
            }
            // A rule fps that changed meanwhile did not reach the old one (see `followRuleFrameRate`).
            catchUpWithRules(madeWith: made)
            // Nor a change of its own sound switch that needs a new load (`syncSound`).
            Task { @MainActor [weak self] in await self?.syncSound() }
            log.write("display \(displayID): could not fade to \(wallpaper.payloadDescription): \(failure.message); the wallpaper that showed stays")
            onPlaybackChange?()
            reportSeen()
            return failure
        }
    }

    /// Puts a renderer that the policy did not drive meanwhile into the state the policy asks for.
    private func drive(_ renderer: any WallpaperRenderer) {
        if policy.shouldPlay {
            renderer.resume()
            pictureSent = nil
        } else {
            hold(renderer)
        }
    }

    /// The end of a change that may have tried several wallpapers with fades (a playlist): a
    /// scene that stayed after a fade that could not be shown gets its host again now, when
    /// nothing else is about to be tried. Without this call the watchdog does it at its next
    /// round (the renderer does not advance although the policy says play).
    func finishChange() {
        guard let old = awaitingResume else { return }
        awaitingResume = nil
        guard renderer === old, current != nil, director.phase == .ready else { return }
        drive(old)
        log.write("display \(displayID): the wallpaper that stayed after the fade goes on")
        onPlaybackChange?()
    }

    /// The fade from `old` is over: it is torn down.
    private func endFade(of old: any WallpaperRenderer) {
        guard let index = outgoing.firstIndex(where: { $0 === old }) else { return }
        outgoing.remove(at: index)
        old.teardown()
        surface.detach(old.presentation)
        // A stop that arrived during the fade unloads the wallpaper now.
        syncStop()
    }

    /// True while a renderer fades out or in.
    var isFading: Bool { !outgoing.isEmpty || incoming != nil }

    /// Round 3 of 1.0.0 (capability `reset-web-storage`): the web page that shows is made anew,
    /// on its own store emptied first. Not a wish of the owner: a pause stays.
    func reloadClearingStorage() async -> Failure? {
        guard var wallpaper = current, wallpaper.item.kind == .web else { return nil }
        wallpaper.clearStorage = true
        return await start(wallpaper, ticket: nil)
    }

    /// Removes the wallpaper and hides the window, so the system wallpaper shows.
    func stop() {
        generation += 1
        discardRenderer()
        director.stop()
        current = nil
        lastError = nil
        lastErrorCode = nil
        unloaded = nil
        stopped = nil
        stoppedHidden = false
        pictureSent = nil
        surface.hide()
        log.write("display \(displayID): stopped")
        onPlaybackChange?()
        reportSeen()
    }

    /// Ends the renderer, and every renderer of a fade.
    private func discardRenderer() {
        if let renderer { renderer.teardown() }
        if let incoming { incoming.teardown() }
        for renderer in outgoing { renderer.teardown() }
        if renderer != nil || incoming != nil || !outgoing.isEmpty { surface.detach() }
        renderer = nil
        soundTold = nil
        incoming = nil
        outgoing = []
        awaitingResume = nil
    }

    // MARK: Properties

    /// The reason the values cannot be taken by the wallpaper that is shown, or nil. Nothing changes.
    func refusal(for values: [String: ControlValue]) -> Failure? {
        guard let current else { return Failure(.noWallpaper, "no wallpaper is shown") }
        var properties = current.properties
        if case .failure(let error) = properties.apply(values, replacing: false) {
            return Failure(.invalidProperty, error.description)
        }
        return nil
    }

    /// Changes property values of the wallpaper while it runs. All of them or none: when the
    /// renderer cannot take the change, the values stay as they were. Returns an error text on failure.
    func setProperties(_ values: [String: ControlValue]) async -> Failure? {
        guard var wallpaper = current else { return Failure(.noWallpaper, "no wallpaper is shown") }
        let mine = generation
        var properties = wallpaper.properties
        let changed: [String]
        switch properties.apply(values, replacing: false) {
        case .success(let names): changed = names
        case .failure(let error): return Failure(.invalidProperty, error.description)
        }
        // Round 3 of 1.0.0 (capability `web-user-files`): a file or folder the owner chose
        // changes what the item scheme serves, which is fixed when a page is made: the page is
        // loaded again with the new values (a note in the status says so).
        if wallpaper.item.kind == .web, properties.changesUserFiles(changed), renderer != nil {
            wallpaper.properties = properties
            let note = "the page was loaded again for the file or folder chosen for it"
            log.write("display \(displayID): \(note) (\(changed.joined(separator: ", ")))")
            if let failure = await start(wallpaper, ticket: nil) { return failure }
            sessionNotes.removeAll { $0 == note }
            sessionNotes.append(note)
            return nil
        }
        if let renderer {
            do {
                try await renderer.applyProperties(changed: properties.payload(names: changed), all: properties.payload())
            } catch {
                let failure = (error as? RendererError)?.failure ?? Failure(.rendererFailed, error.localizedDescription)
                return Failure(failure.code, failure.message + "; nothing was changed")
            }
        } else if unloaded == nil {
            return Failure(.noWallpaper, "no wallpaper is shown")
        }
        // An unloaded wallpaper takes the values with it when it is loaded again.
        guard mine == generation else {
            return Failure(.cancelled, "the wallpaper was replaced while its properties were being changed")
        }
        wallpaper.properties = properties
        current = wallpaper
        log.write("display \(displayID): properties changed: \(changed.isEmpty ? "none (the values were already in force)" : changed.joined(separator: ", "))"
            + (renderer == nil ? " (applied when the wallpaper is loaded again)" : ""))
        return nil
    }

    // MARK: Sound

    /// Switches the sound of the wallpaper that is shown. A renderer that can do it while it
    /// plays does (video, a scene host with the request); a web page has to be loaded again,
    /// which a note in the status then says. Returns nil when the value is in force.
    func setMuted(_ muted: Bool) async -> Failure? {
        guard var wallpaper = current else { return Failure(.noWallpaper, "no wallpaper is shown") }
        guard wallpaper.muted != muted else { return nil }
        let mine = generation
        wallpaper.muted = muted
        if silenced || ruleSilenced {
            // It plays no sound either way: the setting is kept for when nothing silences it.
            current = wallpaper
            log.write("display \(displayID): sound \(muted ? "off" : "on") (kept; "
                + (silenced ? "this display's copy plays no sound in this layout)" : "the rules silence the wallpaper now)"))
            return nil
        }
        guard let renderer else {
            guard unloaded != nil else { return Failure(.noWallpaper, "no wallpaper is shown") }
            // Unloaded: it is loaded again with the new value.
            current = wallpaper
            return nil
        }
        let outcome: MuteOutcome
        do {
            outcome = try await renderer.setMuted(muted)
        } catch {
            let failure = (error as? RendererError)?.failure ?? Failure(.rendererFailed, error.localizedDescription)
            return Failure(failure.code, failure.message + "; the sound is as it was")
        }
        guard mine == generation else {
            return Failure(.cancelled, "the wallpaper was replaced while its sound was being changed")
        }
        current = wallpaper
        sessionNotes.removeAll { $0.hasPrefix("the sound was switched") }
        switch outcome {
        case .live:
            soundTold?.muted = muted
            log.write("display \(displayID): sound \(muted ? "off" : "on")")
        case .reloaded(let note):
            // The renderer has the note among its own.
            soundTold?.muted = muted
            log.write("display \(displayID): sound \(muted ? "off" : "on"): \(note)")
        case .needsRebuild(let note):
            log.write("display \(displayID): sound \(muted ? "off" : "on"): \(note)")
            // Not a wish to see another wallpaper: no ticket, so a pause request stays in force.
            if let failure = await start(wallpaper, ticket: nil) { return failure }
            sessionNotes.append(note)
        }
        // A rule that began to silence the wallpaper while its switch was being changed.
        await syncSound()
        return nil
    }

    // MARK: Playback options

    /// Changes playback options of the wallpaper that is shown: the names that are given. A
    /// renderer applies what it can while the wallpaper goes on; when it asks for it, the
    /// wallpaper is loaded again and a note in the status says so. All or nothing: when the
    /// renderer refuses, the options stay as they were.
    func setOptions(_ changes: OptionChanges) async -> Failure? {
        guard var wallpaper = current else { return Failure(.noWallpaper, "no wallpaper is shown") }
        let mine = generation
        let before = wallpaper.optionChanges.resolved(defaultFPS: frameRate)
        let merged = changes.merged(over: wallpaper.optionChanges)
        let after = merged.resolved(defaultFPS: frameRate)
        let changed = Self.differences(before, after)
        wallpaper.optionChanges = merged
        guard let renderer else {
            guard unloaded != nil else { return Failure(.noWallpaper, "no wallpaper is shown") }
            // Unloaded: it is loaded again with the new values.
            current = wallpaper
            return nil
        }
        guard !changed.isEmpty else {
            current = wallpaper
            return nil
        }
        let outcome: OptionOutcome
        do {
            outcome = try await renderer.setOptions(after, changed: changed)
        } catch {
            let failure = (error as? RendererError)?.failure ?? Failure(.rendererFailed, error.localizedDescription)
            return Failure(failure.code, failure.message + "; the options are as they were")
        }
        guard mine == generation else {
            return Failure(.cancelled, "the wallpaper was replaced while its options were being changed")
        }
        current = wallpaper
        if changed.contains("audio") {
            // The scene host and the demand for capture follow at once.
            renderer.setAudioFeed(feed(for: wallpaper))
            onPlaybackChange?()
        }
        log.write("display \(displayID): options changed: \(changed.joined(separator: ", "))"
            + (outcome.notes.isEmpty ? "" : " (\(outcome.notes.joined(separator: "; ")))"))
        if outcome.needsRebuild {
            // Not a wish to see another wallpaper: no ticket, so a pause request stays in force.
            if let failure = await start(wallpaper, ticket: nil) { return failure }
            sessionNotes.removeAll { outcome.notes.contains($0) }
            sessionNotes.append(contentsOf: outcome.notes)
        }
        return nil
    }

    /// The names whose value differs.
    static func differences(_ old: PlaybackOptions, _ new: PlaybackOptions) -> [String] {
        PlaybackOptions.differences(old, new)
    }

    // MARK: Pointer

    /// True while the renderer wants the cursor and is playing, or is about to: a scene host
    /// that was ended while nobody could see the wallpaper is still being started again (nothing
    /// tells the controller when it is up, so the cursor is read from the moment the wallpaper
    /// has to be seen; the renderer drops positions until then). Never while the policy holds
    /// the wallpaper, also not while a fade is being prepared and the outgoing wallpaper still
    /// plays on (no command reaches it then), and never for a renderer that has failed (a page
    /// whose process ended) and waits for its rebuild.
    var wantsPointer: Bool {
        guard let renderer, current != nil else { return false }
        return renderer.wantsPointer && takesInput(renderer)
    }

    /// The policy says play, the renderer has not failed, and it plays or has been told to.
    private func takesInput(_ renderer: any WallpaperRenderer) -> Bool {
        policy.shouldPlay && renderer.failure == nil && (renderer.isAdvancing || director.phase == .ready)
    }

    /// True while a wallpaper that takes clicks is playing (or about to, as `wantsPointer`): the
    /// controller watches the mouse button exactly then.
    var takesClicks: Bool {
        guard let renderer, current != nil else { return false }
        return renderer.takesClicks && takesInput(renderer)
    }

    /// The left mouse button, at `location` in screen coordinates (as `pointerMoved`). A press
    /// must be on this display; a release or a cancellation is taken wherever the pointer is
    /// (the nearest place of the display). True when the wallpaper was told.
    func pointerButton(_ phase: PointerButtonPhase, atScreenLocation location: NSPoint) -> Bool {
        let frame = display.frame.rect
        guard let renderer, current != nil else { return false }
        if phase == .down, !frame.contains(location) { return false }
        let x = min(max(location.x, frame.minX), frame.maxX), y = min(max(location.y, frame.minY), frame.maxY)
        return renderer.pointerButton(phase, at: CGPoint(x: x - frame.minX, y: frame.maxY - y))
    }

    // MARK: Audio response

    /// True while the wallpaper reads sound and plays (or is about to, as `wantsPointer`): the
    /// display asks for capture. A pause, a hold (covered, locked, asleep) or a failed renderer
    /// ends the demand.
    var asksForAudio: Bool {
        guard let renderer, current != nil, hearsSound else { return false }
        return renderer.readsAudio && takesInput(renderer)
    }

    /// The option `audio` of the wallpaper that shows (round 2 of 1.0.0, «Запись звука»): false
    /// gives it silence, whatever else is captured.
    private var hearsSound: Bool { options?.audio ?? true }

    /// What a renderer of `wallpaper` is told about sound: the agent's feed, switched off for a
    /// wallpaper whose option `audio` is off.
    private func feed(for wallpaper: ShownWallpaper?) -> AudioFeed {
        (wallpaper?.optionChanges.audio ?? true) ? audioFeed : AudioFeed(ring: audioFeed.ring, enabled: false)
    }

    /// The renderer that plays now and takes audio values (a web page with a listener), or nil.
    /// A scene takes none from the agent: its host reads the ring itself.
    var audioListener: (any WallpaperRenderer)? {
        guard let renderer, current != nil, hearsSound, renderer.kind == "web", renderer.readsAudio, renderer.isAdvancing,
              policy.shouldPlay else { return nil }
        return renderer
    }

    /// The colour settings and the image filter a renderer draws with Core Image (video, web
    /// pages, scenes on a host that does not take them) go onto the view that holds it, now and
    /// whenever they change.
    private func showFilters(of created: any WallpaperRenderer) {
        surface.setFilters(created.contentFilters, for: created.presentation)
        created.setContentFiltersHandler { [weak self, weak created] in
            guard let self, let created else { return }
            self.surface.setFilters(created.contentFilters, for: created.presentation)
        }
    }

    /// What the scene hosts of this display are told about sound (the agent's ring, and
    /// whether sound is handed on). Every renderer of the display gets it, the ones of a fade
    /// included.
    private(set) var audioFeed = AudioFeed.silent

    func setAudioFeed(_ feed: AudioFeed) {
        guard feed != audioFeed else { return }
        audioFeed = feed
        renderer?.setAudioFeed(self.feed(for: current))
        incoming?.setAudioFeed(feed)
        for old in outgoing { old.setAudioFeed(feed) }
    }

    /// Loops the renderer has played (a video; 0 for the others), for `changeOnVideoEnd`.
    var loopCount: Int { renderer?.loopCount ?? 0 }

    /// Seconds until the video that plays reaches its end, a little more than exactly; nil for
    /// anything else, and while it does not play.
    var secondsToVideoEnd: Double? {
        guard let renderer, let media = current?.media, renderer.kind == "video", renderer.isAdvancing,
              media.info.duration > 0 else { return nil }
        let rate = max(0.1, options?.rate ?? 1)
        return max(0.1, (media.info.duration - renderer.position) / rate + 0.15)
    }

    /// The process ids of scene hosts this display runs (left out of the tap).
    var hostPid: Int32? {
        guard let pid = renderer?.status.scene?.hostPid, pid > 1 else { return nil }
        return pid
    }

    /// What the log calls the wallpaper that shows.
    var wallpaperKind: String { current?.item.kind.rawValue ?? "no" }

    /// `location` is in screen coordinates (origin bottom left, as `NSEvent.mouseLocation`).
    func pointerMoved(toScreenLocation location: NSPoint) {
        let frame = display.frame.rect
        guard frame.contains(location), let renderer else { return }
        renderer.pointerMoved(to: CGPoint(x: location.x - frame.minX, y: frame.maxY - location.y))
    }

    // MARK: Upkeep

    /// The display moved or changed (a display of its own; a span is made anew).
    func update(display: DisplayDescription) {
        guard panes.count == 1 else { return }
        self.display = display
        panes = [display]
        surface.update(frames: [display.frame.rect], box: display.frame.rect)
        updateTarget()
    }

    /// Tells the renderer when the display's size, capped scale or frame-rate cap changed.
    private func updateTarget() {
        let new = currentTarget()
        guard new != target else { return }
        log.write("display \(displayID): render target \(target.pixelWidth)x\(target.pixelHeight) px at scale "
            + "\(String(format: "%.4f", target.scale)) -> \(new.pixelWidth)x\(new.pixelHeight) px at \(String(format: "%.4f", new.scale))")
        target = new
        renderer?.targetChanged(new)
        // The renderer of a fade that is being prepared was made with the old target.
        incoming?.targetChanged(new)
    }

    /// Repairs the window after Space changes, wake and display reconfiguration.
    func reassert(reason: String) {
        updateTarget()
        // Not the window of a stopped wallpaper that was ordered out so that the system wallpaper shows.
        let corrections = reassertSurface(shouldBeVisible: (current != nil && !stoppedHidden) || raised != nil)
        if !corrections.isEmpty {
            log.write("display \(displayID): reasserted after \(reason): \(corrections.joined(separator: "; "))")
        }
        syncOcclusion()
    }

    /// Watchdog: a renderer that failed or stopped answering is rebuilt (at most twice in ten
    /// minutes; after that the display gives up and shows the system wallpaper with the reason),
    /// a renderer that does not do what the policy says is corrected in either direction, and a
    /// held renderer that costs too much is unloaded.
    func checkHealth() async {
        guard let wallpaper = current else { return }
        guard let renderer else {
            // Unloaded: a missed event must not keep it unloaded while it has to be seen.
            if unloaded != nil, director.phase == .ready, policy.shouldPlay || policy.keepsPicture {
                reload(cause: "watchdog")
            }
            return
        }
        let mine = generation
        await renderer.checkHealth()
        guard mine == generation else { return }
        if let failure = renderer.failure {
            // A scene: the engine that was showing it (fallback happens at load time only, so a
            // rebuild starts with the same engine).
            let engine = renderer.status.scene?.engine
            guard rebuilds.admit() else {
                // The limit is reached. Under `auto` the next engine gets one try before the
                // display gives up.
                if case .scene(let plan) = wallpaper.content, plan.isAutomatic, !engineFallbackUsed, let engine,
                   let others = plan.reordered(preferring: nil, excluding: [engine]) {
                    engineFallbackUsed = true
                    let next = others.candidates[0].engine
                    log.write("display \(displayID): the scene engine \(engine) failed again after \(rebuilds.maximum) rebuilds "
                        + "(\(failure)); trying the engine \(next) once")
                    var other = wallpaper
                    other.content = .scene(others)
                    if let error = await start(other, ticket: nil) {
                        // `start` has hidden the window and recorded its own error.
                        lastError = "the wallpaper failed again after \(rebuilds.maximum) rebuilds within \(Int(rebuilds.window / 60)) minutes "
                            + "with the scene engine \(engine) (\(failure)), and the engine \(next) could not show it either "
                            + "(\(error.message)); it was stopped and the system wallpaper shows"
                        lastErrorCode = .rendererFailed
                        log.write("display \(displayID): \(lastError ?? "")")
                    } else {
                        sessionNotes.append("the scene engine \(engine) failed again after \(rebuilds.maximum) rebuilds (\(failure)); "
                            + "the scene is shown by the engine \(next) instead")
                    }
                    return
                }
                giveUp(failure)
                return
            }
            log.write("display \(displayID): renderer failed (\(failure)); rebuilding")
            var again = wallpaper
            if case .scene(let plan) = wallpaper.content, let engine, let preferred = plan.reordered(preferring: engine) {
                again.content = .scene(preferred)
            }
            // No ticket: a rebuild is not a wish of the owner and leaves a pause request in force.
            if let error = await start(again, ticket: nil) {
                log.write("display \(displayID): rebuild failed: \(error.message)")
            } else {
                sessionNotes.removeAll { $0.hasPrefix("the wallpaper was loaded again after its renderer failed") }
                sessionNotes.append("the wallpaper was loaded again after its renderer failed (\(failure))")
            }
            return
        }
        switch director.correction(isAdvancing: renderer.isAdvancing) {
        case .play:
            log.write("display \(displayID): renderer was not advancing; play again")
            renderer.resume()
            pictureSent = nil
        case .pause:
            log.write("display \(displayID): renderer was advancing against the pause policy (\(reasonList)); paused")
            hold(renderer)
        case nil:
            break
        }
        // A renderer that did not take the sound that holds (it did not answer) is told again.
        await syncSound()
        guard mine == generation else { return }
        unloadIfHeldTooExpensive()
    }

    /// The renderer failed again after `RebuildLimit` rebuilds: it is removed and the window hidden,
    /// so the system wallpaper shows, and `error` says why. The saved choice stays, so the next
    /// agent start or `set` tries again.
    private func giveUp(_ failure: String) {
        let limit = RebuildLimit()
        let key = current?.playlistKey
        let message = "the wallpaper failed again after \(limit.maximum) rebuilds within \(Int(limit.window / 60)) minutes "
            + "(\(failure)); it was stopped and the system wallpaper shows"
        showError(message, code: .rendererFailed)
        onWallpaperLost?(key, Failure(.rendererFailed, message))
    }

    /// Removes the wallpaper, hides the window (the system wallpaper shows) and keeps `message`
    /// as the display's error. A later `set` or playlist change shows a wallpaper again.
    func showError(_ message: String, code: ErrorCode) {
        generation += 1
        discardRenderer()
        director.abandonStart()
        current = nil
        unloaded = nil
        stopped = nil
        stoppedHidden = false
        pictureSent = nil
        surface.hide()
        lastError = message
        lastErrorCode = code
        log.write("display \(displayID): \(message)")
        onPlaybackChange?()
        reportSeen()
    }

    /// Brings the renderer's own status up to date before a reply is written.
    func refreshStatus(limit: TimeInterval) async {
        guard current != nil, let renderer else { return }
        await renderer.refreshStatus(limit: limit)
    }

    func shutdown() {
        generation += 1
        discardRenderer()
        director.stop()
        current = nil
        unloaded = nil
        surface.close()
    }

    // MARK: State

    /// The state of the first display of the session (the only one, unless it is a span).
    func state() -> DisplayState { states()[0] }

    /// The state of each display of the session: for a span every display reports the one
    /// wallpaper, with its own place and window.
    func states() -> [DisplayState] {
        let scale = surface.layerScale
        var wallpaperState: WallpaperState?
        if let current {
            let item = current.item
            let media = current.media
            let issues = item.issues + current.properties.issues
            var rendererStatus = renderer?.status
            rendererStatus?.notes += sessionNotes
            // The video fields keep their version 1 meaning; web and scene fill them neutrally.
            wallpaperState = WallpaperState(
                source: item.source.path, kind: item.kind.rawValue, title: item.title,
                media: item.payload.path, playbackFile: media?.playback.path ?? item.payload.path,
                remuxed: media?.remuxed ?? false, muted: current.muted, codec: media?.info.codec ?? "",
                videoWidth: media?.info.width ?? 0, videoHeight: media?.info.height ?? 0,
                frameRate: media?.info.frameRate ?? 0, duration: media?.info.duration ?? 0,
                position: renderer?.position ?? 0, loopCount: renderer?.loopCount ?? 0,
                preview: item.preview?.path,
                preset: item.preset.map { PresetState(dependency: $0.dependency, base: $0.base.path) },
                allowNetwork: item.kind == .web ? current.allowNetwork : nil,
                properties: current.properties.states(),
                issues: issues.isEmpty ? nil : issues,
                renderer: rendererStatus,
                unloaded: unloaded,
                options: options,
                optionSupport: renderer?.optionSupport,
                engine: current.engineRequest,
                optionsSet: current.optionChanges.names,
                playlistKey: current.playlistKey)
            wallpaperState?.readsAudio = renderer?.readsAudio ?? false
            wallpaperState?.presetRoot = current.presetRoot?.path
            wallpaperState?.stopped = stopped
            wallpaperState?.mutedByRule = ruleSilenced && !current.muted ? true : nil
        }
        let playing = renderer?.isAdvancing ?? false
        let reasons = current == nil ? [] : policy.orderedReasons.map(\.rawValue)
        let covered = current == nil ? nil : isOccluded
        return panes.enumerated().map { index, pane in
            let frame = pane.frame
            let pixels = LayerSizing.pixelSize(pointWidth: frame.width, pointHeight: frame.height, scale: scale)
            var state = DisplayState(
                id: pane.id, uuid: pane.uuid, name: pane.name,
                pointWidth: Int(frame.width), pointHeight: Int(frame.height),
                layerScale: scale, layerPixelWidth: pixels.width, layerPixelHeight: pixels.height,
                windowNumber: surface.windowNumber(pane: index), windowVisible: surface.panes[index].window.isVisible,
                wallpaper: wallpaperState, playing: playing,
                pauseReasons: reasons,
                error: lastError, covered: covered)
            state.errorCode = lastError == nil ? nil : (lastErrorCode ?? .rendererFailed).rawValue
            state.frame = frame
            state.pixels = pane.pixels
            state.main = pane.main
            state.builtin = pane.builtin
            if spanned { state.spanPart = SpanGeometry.part(of: frame, in: display.frame) }
            // 1.1.0 (review): a held picture is reported only where the renderer really holds it.
            state.playback = playbackState?.reporting(pictureHeld: renderer?.holdsPicture == true)
            return state
        }
    }
}
