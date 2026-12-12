import AppKit
import CoreImage
import QuartzCore

/// What a display session needs from anything that draws a wallpaper.
///
/// Three kinds sit behind it (docs/02-architecture.md, "Renderers inside the agent"): video
/// (AVFoundation), web (WKWebView), and, in the next increment, scene (the client of a scene-host
/// process whose frames arrive as `IOSurface`s and become the contents of a layer). The interface
/// is shaped so that the third fits without changing the session:
///
/// - `prepare()` is asynchronous and ends with a load result or an error, because a scene host has
///   to be started and has to load an item before the first frame exists;
/// - `pause(keepPicture:)` and `resume()` are the only commands of the pause policy;
/// - `applyProperties` hands over changed user properties while the wallpaper runs;
/// - `pointerMoved` forwards the cursor, and `pointerButton` the left mouse button for a renderer
///   that `takesClicks`;
/// - `status` and `refreshStatus()` report health, resource figures of helper processes and
///   whatever is specific to the kind;
/// - `failure` and `checkHealth()` report a renderer that has failed or does not answer;
/// - `targetChanged(_:)` tells it the display's size, scale or frame-rate cap changed;
/// - `teardown()` ends everything the renderer started.
///
/// The session owns exactly one renderer per display and tears the old one down before it creates
/// the next. It creates each renderer with the display's `RenderTarget`.
@MainActor
public protocol WallpaperRenderer: AnyObject {
    /// "video", "web" or "scene".
    var kind: String { get }

    /// What the session puts into the wallpaper window. It exists from `init` on, so the window
    /// can be shown (black) while `prepare()` runs.
    var presentation: RendererPresentation { get }

    /// Loads the wallpaper. Returns when it is ready to be shown, or throws `RendererError` with
    /// the reason. Every renderer limits its own waiting, so this always ends. The session calls
    /// `resume()` or `pause(keepPicture:)` right after it, from the state of the pause policy.
    func prepare() async throws -> RendererLoadResult

    /// Pause policy: stop advancing. `keepPicture` is true when the last picture must stay on
    /// screen (the window is visible to the owner, who paused it); a renderer may free buffers
    /// when it is false. The session calls it again while the wallpaper is held when that need
    /// changes (for example the desktop shows again during a pause of the owner), so a renderer
    /// that dropped its picture must make one then.
    func pause(keepPicture: Bool)

    /// Pause policy: continue.
    func resume()

    /// True only while the wallpaper is really advancing. The watchdog compares this with the policy.
    var isAdvancing: Bool { get }

    /// Seconds: the place inside the loop for a video, the time since the load for anything else.
    var position: Double { get }

    /// Completed loops of a video; 0 for anything that does not loop.
    var loopCount: Int { get }

    /// Hands changed user properties to the running wallpaper. `changed` holds the effective
    /// values of the properties that changed; `all` is the complete set after the change. Throws
    /// when the kind has no live properties, or when the wallpaper could not take them.
    func applyProperties(changed: PropertyPayload, all: PropertyPayload) async throws

    /// Switches the wallpaper's own sound off or on while it is shown. A renderer that can do it
    /// without starting playback over answers `.live`; see `MuteOutcome` for the others. Throws
    /// when the change failed and the sound is as it was.
    func setMuted(_ muted: Bool) async throws -> MuteOutcome

    /// Review of round 2 of 1.0.0. True for a renderer that can be silenced apart from its own
    /// sound switch, while it plays and without loading anything again (`setSilenced`): a web
    /// page, whose sound switch only changes with a new load. The session silences such a
    /// renderer for a rule with the action `mute`, for the rule `audioOutput` and for the
    /// second copy of a layout, and leaves its sound switch what the owner chose. Every other
    /// renderer is told `setMuted` for these too (the default).
    var silencesApart: Bool { get }

    /// Silences the wallpaper, or lets it sound again, while it goes on as it is. Only asked of
    /// a renderer whose `silencesApart` is true. Throws when the wallpaper could not be told
    /// and its sound is as it was.
    func setSilenced(_ silenced: Bool) async throws

    /// What a change of each playback option does for this wallpaper: `live`, `reload` or
    /// `none` (`wallpaper.optionSupport`). Asked after `prepare()`; it can change while the
    /// wallpaper is shown (a scene whose host was replaced by another engine's).
    var optionSupport: OptionSupport { get }

    /// The playback options changed: `options` is the complete set now in force, `changed` the
    /// names whose value differs from before. A renderer applies what it can while the wallpaper
    /// goes on, loads its content again itself where it has to and says so in the outcome's
    /// notes, or asks the session to make it again (`needsRebuild`). Throws when a value could
    /// not be applied; nothing is changed then.
    func setOptions(_ options: PlaybackOptions, changed: [String]) async throws -> OptionOutcome

    /// True when the renderer wants `pointerMoved` calls.
    var wantsPointer: Bool { get }

    /// The cursor, in points from the top left corner of the presentation. Only called while the
    /// wallpaper is playing and the cursor is over the display.
    func pointerMoved(to point: CGPoint)

    /// True when the wallpaper does something with a click: a web page, a scene whose host
    /// lists `buttons`. The agent watches the mouse button only while such a wallpaper plays.
    /// The default is false.
    var takesClicks: Bool { get }

    /// The left mouse button over the wallpaper, at a place in points from the top left corner
    /// of the presentation: a press on the desktop (`down`), its release wherever the pointer is
    /// then (`up`), or the end of a press that gets no release (`cancel`). Returns true when the
    /// wallpaper was told: a press that it cannot take now (not loaded, held, the place is
    /// beside the picture) and a release without a press before it answer false. A click is
    /// counted when the release of a press that was taken is taken. The default takes nothing.
    func pointerButton(_ phase: PointerButtonPhase, at point: CGPoint) -> Bool

    /// The last known status. Cheap; never blocks.
    var status: RendererStatus { get }

    /// Brings `status` up to date (asks the page, the helper process). Bounded by `limit` seconds.
    func refreshStatus(limit: TimeInterval) async

    /// The reason the renderer has stopped working, or nil. A session rebuilds a renderer that
    /// reports one.
    var failure: String? { get }

    /// Watchdog: asks the renderer whether it still answers. A renderer that hangs sets `failure`
    /// after it has not answered twice in a row and reports `unresponsive` in between.
    func checkHealth() async

    /// The session's wish to hear of a failure at once instead of at its next health check. A
    /// renderer that notices failures by itself (a scene host that exits) calls the handler then;
    /// the default ignores it, and the failure is found by the watchdog.
    func setFailureHandler(_ handler: @escaping @MainActor () -> Void)

    /// Called by the session when the renderer is held without a picture and over `HeldBudget`.
    /// Returns true when the renderer stopped its own helper and still shows what it had (a scene
    /// renderer ends its host and keeps a small picture); false (the default) when it cannot, and
    /// the session then unloads it.
    func shedHeldLoad(reason: String) -> Bool

    /// Called by the session before another wallpaper of the same kind is faded in over this one
    /// when two of them at once would cost too much (a scene after a scene: two scene hosts).
    /// Returns true when the renderer ended its helper (and the helper is gone) and keeps showing
    /// its last picture; it
    /// starts the helper again on `resume()` (the new wallpaper could not be shown). False (the
    /// default) when it has nothing to let go: it then goes on as it is during the fade. A
    /// renderer that does have such a helper has none left when this returns, whatever it
    /// answers (a scene renderer that has failed ends its host and says false).
    func releaseForTransition() async -> Bool

    /// Increment 6 (audio response): true while the wallpaper reads sound: a web page that
    /// registered an audio listener; a scene whose host reported that it reads the spectrum
    /// (filled from the host's `stats` in the second stage). The default is false.
    var readsAudio: Bool { get }

    /// Hands a web page's audio listeners the 128 values (left bands 0–63, right 64–127, 0…1).
    /// The agent calls it at most 30 times a second, only while the wallpaper plays. The
    /// default does nothing.
    func deliverAudio(_ values: [Float])

    /// The session's wish to hear at once when `readsAudio` changes. The default ignores it.
    func setAudioChangeHandler(_ handler: @escaping @MainActor () -> Void)

    /// Increment 6: the agent's audio ring and whether sound is handed on now. A scene renderer
    /// passes it to every host that takes `audio` (`{"type":"audio","ring":…,"enabled":…}`) when
    /// the host starts and whenever it changes; the others ignore it (the default).
    func setAudioFeed(_ feed: AudioFeed)

    /// Increment 6: the Core Image filters the window puts over what this renderer shows (the
    /// colour settings and the image filter of Wallpaper Engine for what the agent draws
    /// itself). Empty (the default) when there are none: the view then renders as it always did.
    var contentFilters: [CIFilter] { get }

    /// The session's wish to hear when `contentFilters` changed. The default ignores it.
    func setContentFiltersHandler(_ handler: @escaping @MainActor () -> Void)

    /// The display's point size, capped pixel size, scale or frame-rate cap changed (a display
    /// mode change, another backing scale). A renderer that sizes its own frames (a scene host's
    /// `IOSurface`s) renders at the new size from now on; one whose system view resizes itself
    /// (video, web) has nothing to do.
    func targetChanged(_ target: RenderTarget)

    /// Increment 7, the layout `span`: a further layer that shows the same picture as
    /// `presentation` and is laid out at the same size (the whole bounding box), for the window of
    /// another display, which shows its part of it. The renderer keeps it in step (every frame,
    /// every option) until `teardown`. Nil (the default) when the renderer cannot.
    func makeMirror() -> CALayer?

    /// Increment 7, the layout `span`: for a renderer that shows each display at the display's
    /// own size instead of stretching one picture (web pages, `SpanWebRenderer`), what the
    /// display `pane` of `RenderTarget.panes` shows (pane 0 is `presentation`). Nil (the
    /// default): the renderer draws the whole box.
    func ownPresentation(pane: Int) -> RendererPresentation?

    /// 1.1.0 (contract rule 3, «sound wins over a covered desktop»): while `held` the wallpaper
    /// plays on for its sound and nobody sees its picture (a rule with the action
    /// `pause-picture` holds, and the wallpaper plays sound). The renderer may spend less on the
    /// picture, never on the sound, and never with a gap in it (`PictureHold` says what each
    /// kind does). Called only while the wallpaper plays; false gives it back its picture. The
    /// default does nothing: the wallpaper plays on as it is.
    func setPictureHeld(_ held: Bool)

    /// 1.1.0 (review): true only while the picture really is held, that is while the renderer
    /// spends less on it than it would (a scene host that takes a new frame rate while it runs
    /// draws at most `PictureHold.sceneFrameRate` frames a second). The status reports a held
    /// picture (`PlaybackRuleState.pictureHeldBy`, `renderer.scene.pictureHeld`) only then. The
    /// default is false: a video or a page plays on as it is.
    var holdsPicture: Bool { get }

    /// Ends everything the renderer started: players, pages, helper processes, timers. The
    /// renderer is useless afterwards. Must be safe to call more than once.
    func teardown()
}

extension WallpaperRenderer {
    public var silencesApart: Bool { false }
    public func setSilenced(_ silenced: Bool) async throws {
        throw RendererError("this renderer is silenced through its sound switch")
    }
    public var takesClicks: Bool { false }
    public func pointerButton(_ phase: PointerButtonPhase, at point: CGPoint) -> Bool { false }
    public func setFailureHandler(_ handler: @escaping @MainActor () -> Void) {}
    public func shedHeldLoad(reason: String) -> Bool { false }
    public func releaseForTransition() async -> Bool { false }
    public var readsAudio: Bool { false }
    public func deliverAudio(_ values: [Float]) {}
    public func setAudioChangeHandler(_ handler: @escaping @MainActor () -> Void) {}
    public func setAudioFeed(_ feed: AudioFeed) {}
    public var contentFilters: [CIFilter] { [] }
    public func setContentFiltersHandler(_ handler: @escaping @MainActor () -> Void) {}
    public func makeMirror() -> CALayer? { nil }
    public func ownPresentation(pane: Int) -> RendererPresentation? { nil }
    public func setPictureHeld(_ held: Bool) {}
    public var holdsPicture: Bool { false }
}

/// What the scene hosts are told about sound (docs/02-architecture.md, "Scenes"): the path of
/// the agent's audio ring (nil when the agent has none: no source of sound) and whether sound is
/// handed on now (the rule `audio` is on and capture is wanted). `enabled` false or no ring means
/// silence.
public struct AudioFeed: Equatable, Sendable {
    public var ring: String?
    public var enabled: Bool

    public init(ring: String?, enabled: Bool) {
        self.ring = ring
        self.enabled = enabled
    }

    /// No ring, nothing handed on.
    public static let silent = AudioFeed(ring: nil, enabled: false)

    /// What a host is sent: no ring is always "not enabled".
    public var effective: AudioFeed { AudioFeed(ring: ring, enabled: enabled && ring != nil) }
}

/// The text of the note for options a renderer has nothing for.
public enum OptionNotes {
    public static func nothingToChange(_ names: [String], kind: String, because reason: String) -> String {
        let list = names.map { "\"\($0)\"" }.joined(separator: ", ")
        return "\(names.count == 1 ? "the option" : "the options") \(list) "
            + "\(names.count == 1 ? "changes" : "change") nothing for this \(kind) wallpaper: \(reason)"
    }
}

/// What a renderer draws for: the display's size and the limits of the resource policy
/// (docs/02-architecture.md: an explicit frame size of at most the panel's pixels, never the 2x
/// backing size, and 30 fps by default).
public struct RenderTarget: Equatable, Sendable {
    /// The display's frame in points.
    public var pointWidth: Double
    public var pointHeight: Double
    /// Pixels per point, the backing scale capped so the frame fits into the panel.
    public var scale: Double
    /// The frame size a renderer that sizes its own frames must use: points times `scale`.
    public var pixelWidth: Int
    public var pixelHeight: Int
    /// The frame-rate cap of the resource policy (the rule `fps`): the default of the option
    /// `fps` of a wallpaper.
    public var frameRate: Int
    /// The share of the display's pixels a scene is drawn with before it is scaled up (the rule
    /// `sceneScale`, 0.5 to 1).
    public var sceneScale: Double
    /// Increment 7, the layout `span`: the displays of the bounding box this target stands for,
    /// each with its place in the box and its own pixels per point. Empty for one display.
    public var panes: [SpanPane] = []
    /// Round 2 of 1.0.0 (capability `quality`): the quality rules a scene host is given with a
    /// load. Nil: none are given (a renderer made without rules).
    public var quality: SceneQualitySettings?
    /// 1.1.1 touch-up: the most pictures a second the screen (every screen of a span) shows; a
    /// scene is not drawn faster than that (`SceneFrameRate.effective`). Nil: not known.
    public var displayMaximumFPS: Int?

    public init(pointWidth: Double, pointHeight: Double, scale: Double, frameRate: Int, sceneScale: Double = 1) {
        self.pointWidth = pointWidth
        self.pointHeight = pointHeight
        self.scale = scale
        let pixels = LayerSizing.pixelSize(pointWidth: pointWidth, pointHeight: pointHeight, scale: scale)
        pixelWidth = pixels.width
        pixelHeight = pixels.height
        self.frameRate = frameRate
        self.sceneScale = sceneScale
    }

    /// The target of a display: its point size, its backing scale and its panel size in pixels
    /// (nil when unknown), with `LayerSizing.cappedScale`.
    public static func display(pointWidth: Double, pointHeight: Double, backingScale: Double,
                               panelPixelWidth: Double?, panelPixelHeight: Double?, frameRate: Int,
                               sceneScale: Double = 1) -> RenderTarget {
        let scale = LayerSizing.cappedScale(pointWidth: pointWidth, pointHeight: pointHeight, backingScale: backingScale,
                                            panelPixelWidth: panelPixelWidth, panelPixelHeight: panelPixelHeight)
        return RenderTarget(pointWidth: pointWidth, pointHeight: pointHeight, scale: scale, frameRate: frameRate,
                            sceneScale: sceneScale)
    }

    public var pointSize: CGSize { CGSize(width: pointWidth, height: pointHeight) }

    /// The target of one pane of a span: the display's own size and pixels per point.
    public func paneTarget(_ index: Int) -> RenderTarget {
        guard panes.indices.contains(index) else { return self }
        let pane = panes[index]
        return RenderTarget(pointWidth: pane.frame.width, pointHeight: pane.frame.height, scale: pane.scale,
                            frameRate: frameRate, sceneScale: sceneScale)
    }
}

/// One display of a span (`RenderTarget.panes`).
public struct SpanPane: Equatable, Sendable {
    public var display: UInt32
    /// Its rectangle in the bounding box, in points from the box's top-left corner (y down).
    public var frame: DisplayFrame
    /// Its own pixels per point.
    public var scale: Double

    public init(display: UInt32, frame: DisplayFrame, scale: Double) {
        self.display = display
        self.frame = frame
        self.scale = scale
    }
}

/// What a held renderer costs: its own processes' CPU time since the hold began.
public struct HeldUsage: Codable, Equatable, Sendable {
    /// Seconds since the renderer was paused.
    public var seconds: Double
    /// CPU time (user plus system) the renderer's own helper process used since then. Nil when
    /// the renderer does not know which process is its own.
    public var cpuSeconds: Double?
    /// True while the renderer keeps a picture on screen (the owner paused it and can see it).
    public var keepsPicture: Bool

    public init(seconds: Double, cpuSeconds: Double?, keepsPicture: Bool) {
        self.seconds = seconds
        self.cpuSeconds = cpuSeconds
        self.keepsPicture = keepsPicture
    }
}

/// The budget of a renderer that is held while nobody can see it (covered desktop, lock, sleep).
/// A page whose own work does not stop with the pause (a worker, a busy loop) exceeds it, and the
/// session then unloads the renderer until the wallpaper has to be seen again.
public enum HeldBudget {
    /// The hold must have lasted this long before it is judged.
    public static let grace: TimeInterval = 8
    /// Share of one core that a held renderer may use on average. A held web page measured 0.0 to
    /// 0.2 % (NOTES.md); a page with a busy worker 48 %.
    public static let cpuShare = 0.05

    /// True when the usage is over the budget. A renderer that keeps a picture on screen is never
    /// over it (unloading it would take the picture away), and one without a CPU figure cannot be.
    public static func exceeded(_ usage: HeldUsage, grace: TimeInterval = HeldBudget.grace) -> Bool {
        guard !usage.keepsPicture, usage.seconds >= grace, let cpu = usage.cpuSeconds else { return false }
        return cpu > cpuShare * usage.seconds
    }
}

/// How often a display session rebuilds a renderer that failed: at most `maximum` times within
/// `window` seconds. After that the session gives up and shows the system wallpaper with the
/// reason, instead of rebuilding a wallpaper that hangs every time.
public struct RebuildLimit: Equatable, Sendable {
    public let maximum: Int
    public let window: TimeInterval
    public private(set) var recent: [Date] = []

    public init(maximum: Int = 2, window: TimeInterval = 600) {
        self.maximum = maximum
        self.window = window
    }

    /// True when another rebuild is allowed at `now`; it is then counted.
    public mutating func admit(at now: Date = Date()) -> Bool {
        recent = recent.filter { now.timeIntervalSince($0) < window }
        guard recent.count < maximum else { return false }
        recent.append(now)
        return true
    }

    /// A new wallpaper from the owner starts with a fresh allowance.
    public mutating func reset() {
        recent.removeAll()
    }
}

/// What goes into the wallpaper window.
public enum RendererPresentation {
    /// A layer the renderer fills (a player layer; a layer whose contents are IOSurface frames).
    case layer(CALayer)
    /// A view the renderer owns (a web view).
    case view(NSView)
}

/// What `prepare()` learned about the wallpaper.
public struct RendererLoadResult: Equatable, Sendable {
    /// Things that did not stop the load but that the owner may want to know.
    public var notes: [String]

    public init(notes: [String] = []) {
        self.notes = notes
    }
}

public struct RendererError: Error, Equatable, Sendable, CustomStringConvertible {
    public let description: String
    /// The code a failed reply carries for this error.
    public let code: ErrorCode

    public init(_ description: String, code: ErrorCode = .rendererFailed) {
        self.description = description
        self.code = code
    }

    public var failure: Failure { Failure(code, description) }
}

/// What a renderer did with a change of the sound switch.
public enum MuteOutcome: Equatable, Sendable {
    /// The sound changed and playback went on where it was.
    case live
    /// The renderer applied it itself by loading its content again; the text says what happened
    /// and why, for the status.
    case reloaded(String)
    /// The renderer cannot change the sound of what it shows; the session makes the renderer
    /// again with the new value. The text says why, for the status.
    case needsRebuild(String)
}

/// User properties on their way to a renderer: the names in the order of the item, and for each
/// name the JSON text of its value object. The JSON is produced by `PropertySet`, so a renderer
/// never builds property JSON itself.
public struct PropertyPayload: Equatable, Sendable {
    public var names: [String]
    /// `{"name": {...,"value": effective value}, ...}` as JSON text, keys in the order of `names`.
    public var json: String

    public init(names: [String], json: String) {
        self.names = names
        self.json = json
    }

    public static let empty = PropertyPayload(names: [], json: "{}")

    public var isEmpty: Bool { names.isEmpty }
}

// MARK: - Status

/// A helper process that works for a renderer (a WebKit process, a scene host).
public struct RendererProcess: Codable, Equatable, Sendable {
    /// "web-content", "networking", "gpu", or "scene-host".
    public var role: String
    public var pid: Int32
    /// `phys_footprint`, as for the agent itself.
    public var footprintBytes: UInt64
    /// User plus system CPU time since the process started.
    public var cpuSeconds: Double
    /// Seconds since the process started.
    public var ageSeconds: Double
    /// How the process was matched to the agent: "child" for a process the agent started itself,
    /// "launch-services-name" for a WebKit helper found by the name WebKit registers for it.
    public var attribution: String

    public init(role: String, pid: Int32, footprintBytes: UInt64, cpuSeconds: Double, ageSeconds: Double, attribution: String) {
        self.role = role
        self.pid = pid
        self.footprintBytes = footprintBytes
        self.cpuSeconds = cpuSeconds
        self.ageSeconds = ageSeconds
        self.attribution = attribution
    }
}

public struct RendererStatus: Codable, Equatable, Sendable {
    /// "video", "web" or "scene".
    public var kind: String
    /// "ok", "unresponsive" (did not answer the last health check) or "failed".
    public var health: String
    public var failure: String?
    /// Notes from the load.
    public var notes: [String]
    /// Helper processes with their resource figures. Empty for video, which decodes in the agent.
    public var processes: [RendererProcess]
    /// While the renderer is held: how long, and what its own process used meanwhile. Nil while
    /// it plays, and for a renderer that has no process of its own (video decodes in the agent).
    public var held: HeldUsage?
    /// Present for a web wallpaper.
    public var web: WebStatus?
    /// Present for a scene wallpaper.
    public var scene: SceneStatus?
    /// Present for a video wallpaper (added in increment 4).
    public var video: VideoStatus?
    /// Round 3 of 1.0.0 (capability `image`): present for a still picture.
    public var image: ImageStatus?

    public init(kind: String, health: String = "ok", failure: String? = nil, notes: [String] = [],
                processes: [RendererProcess] = [], held: HeldUsage? = nil, web: WebStatus? = nil,
                scene: SceneStatus? = nil, video: VideoStatus? = nil) {
        self.video = video
        self.scene = scene
        self.kind = kind
        self.health = health
        self.failure = failure
        self.notes = notes
        self.processes = processes
        self.held = held
        self.web = web
    }
}

/// The status block of a video wallpaper (`renderer.video`): what the player was told and does.
public struct VideoStatus: Codable, Equatable, Sendable {
    /// The player's rate at this moment: the option `rate` while it plays, 0 while it is held.
    public var rate: Double
    /// The rate it plays at when it plays (the option `rate`).
    public var playbackRate: Double
    /// The player's volume, 0 to 1 (the option `volume`). A muted video has no audio track in
    /// its player item at all, whatever this says.
    public var volume: Double
    /// Where the picture is in the display, in points from the top left: the rectangle the
    /// scaling mode gives the video's frame. It can be larger than the display (`fill`).
    public var pictureX: Double
    public var pictureY: Double
    public var pictureWidth: Double
    public var pictureHeight: Double
    public var flipped: Bool

    public init(rate: Double, playbackRate: Double, volume: Double, pictureX: Double, pictureY: Double,
                pictureWidth: Double, pictureHeight: Double, flipped: Bool) {
        self.rate = rate
        self.playbackRate = playbackRate
        self.volume = volume
        self.pictureX = pictureX
        self.pictureY = pictureY
        self.pictureWidth = pictureWidth
        self.pictureHeight = pictureHeight
        self.flipped = flipped
    }
}

/// The status block of a still picture (`renderer.image`, round 3 of 1.0.0).
public struct ImageStatus: Codable, Equatable, Sendable {
    public var file: String
    /// The pixels it is shown from (a copy scaled down to at most one and a half times the
    /// display's larger side), and the file's own.
    public var width: Int
    public var height: Int
    public var originalWidth: Int
    public var originalHeight: Int
    /// The frames it has: more than one for a gif that plays.
    public var frames: Int
    public var animated: Bool
    /// Where the picture is in the display, in points from the top left (as for a video).
    public var pictureX: Double
    public var pictureY: Double
    public var pictureWidth: Double
    public var pictureHeight: Double
    public var flipped: Bool

    public init(file: String, width: Int, height: Int, originalWidth: Int, originalHeight: Int, frames: Int, animated: Bool,
                pictureX: Double, pictureY: Double, pictureWidth: Double, pictureHeight: Double, flipped: Bool) {
        self.file = file
        self.width = width
        self.height = height
        self.originalWidth = originalWidth
        self.originalHeight = originalHeight
        self.frames = frames
        self.animated = animated
        self.pictureX = pictureX
        self.pictureY = pictureY
        self.pictureWidth = pictureWidth
        self.pictureHeight = pictureHeight
        self.flipped = flipped
    }
}

/// The status block of a web wallpaper.
public struct WebStatus: Codable, Equatable, Sendable {
    public struct HostCount: Codable, Equatable, Sendable {
        public var host: String
        public var count: Int

        public init(host: String, count: Int) {
            self.host = host
            self.count = count
        }
    }

    public struct Network: Codable, Equatable, Sendable {
        /// The per-wallpaper switch.
        public var allowed: Bool
        /// Requests the page made that were stopped, as the page's own
        /// `securitypolicyviolation` events report them, by host name. Counted in a script world
        /// the page cannot reach. Empty when the network is allowed.
        public var blockedRequests: Int
        public var blockedHosts: [HostCount]
        /// Navigations away from the item, new windows and downloads that were refused, by host
        /// name: by the agent's navigation delegate, or by the guard in the page before they started.
        public var refusedNavigations: Int
        public var refusedHosts: [HostCount]
        /// True when the page-side guard is in place (this WebKit has the Navigation API), so
        /// that a navigation away from the item is stopped before WebKit prepares it. Nil until
        /// the page was asked.
        public var navigationGuard: Bool?
        /// Connections the web engine opened although the page-level block was in force, and
        /// that ended at the agent's dead-end proxy instead of at the host they were meant for,
        /// by that host. Counted by the agent. Nil when the network is allowed.
        public var strayConnections: Int?
        public var strayHosts: [HostCount]?

        public init(allowed: Bool, blockedRequests: Int = 0, blockedHosts: [HostCount] = [],
                    refusedNavigations: Int = 0, refusedHosts: [HostCount] = [], navigationGuard: Bool? = nil,
                    strayConnections: Int? = nil, strayHosts: [HostCount]? = nil) {
            self.allowed = allowed
            self.blockedRequests = blockedRequests
            self.blockedHosts = blockedHosts
            self.refusedNavigations = refusedNavigations
            self.refusedHosts = refusedHosts
            self.navigationGuard = navigationGuard
            self.strayConnections = strayConnections
            self.strayHosts = strayHosts
        }
    }

    public struct API: Codable, Equatable, Sendable {
        /// Which callbacks of `window.wallpaperPropertyListener` the page defines.
        public var applyUserProperties: Bool
        public var applyGeneralProperties: Bool
        public var setPaused: Bool
        /// True once the complete set of properties has been handed to the page.
        public var propertiesDelivered: Bool
        /// Number of `applyUserProperties` calls made so far.
        public var userPropertyCalls: Int
        /// Registration functions the page called that the agent accepts and never serves, for
        /// example "wallpaperRegisterMediaStatusListener".
        public var requestedUnsupported: [String]
        /// Increment 6: audio listeners the page registered, and how often they were handed
        /// values (spectra and silence).
        public var audioListeners: Int?
        public var audioDeliveries: Int?

        public init(applyUserProperties: Bool = false, applyGeneralProperties: Bool = false, setPaused: Bool = false,
                    propertiesDelivered: Bool = false, userPropertyCalls: Int = 0, requestedUnsupported: [String] = []) {
            self.applyUserProperties = applyUserProperties
            self.applyGeneralProperties = applyGeneralProperties
            self.setPaused = setPaused
            self.propertiesDelivered = propertiesDelivered
            self.userPropertyCalls = userPropertyCalls
            self.requestedUnsupported = requestedUnsupported
        }
    }

    /// What became of the page's requests for files of the item (increment 11, capability
    /// `preset-files`).
    public struct Files: Codable, Equatable, Sendable {
        /// Requests answered with a file.
        public var answered: Int
        /// Requests that got no file: not found, refused, a method other than GET and HEAD.
        public var unanswered: Int
        /// Requests whose path lies under `files/`, and those of them that got no file.
        public var underFiles: Int
        public var underFilesUnanswered: Int
        /// True when a preset's `files` folder stands behind the item folder.
        public var presetRoot: Bool
        /// Of `answered`: files that came from the preset's folder.
        public var fromPreset: Int
        /// Round 2 of 1.0.0: `file:` addresses the page built from a preset's value
        /// (`'file:///' + value`) that the page script turned into addresses of the item scheme.
        public var rewrittenAddresses: Int?
        /// Files of the preset's folder properties handed to the page.
        public var directoryFiles: Int?
        /// `wallpaperRequestRandomFileForProperty` calls answered from such a folder.
        public var randomFileAnswers: Int?
        /// Round 3 of 1.0.0 (capability `web-user-files`): the files and the folders the owner
        /// chose that are served under `~user/`, and the files answered from them (absent
        /// while the owner chose none).
        public var userFiles: Int?
        public var userFolders: Int?
        public var fromUser: Int?

        public init(answered: Int = 0, unanswered: Int = 0, underFiles: Int = 0, underFilesUnanswered: Int = 0,
                    presetRoot: Bool = false, fromPreset: Int = 0) {
            self.answered = answered
            self.unanswered = unanswered
            self.underFiles = underFiles
            self.underFilesUnanswered = underFilesUnanswered
            self.presetRoot = presetRoot
            self.fromPreset = fromPreset
        }
    }

    /// The origin the item is served under, for example "dgitem://item-0123456789abcdef".
    public var origin: String
    /// The entry page, relative to the item folder.
    public var entry: String
    /// The key the storage and the origin are derived from.
    public var itemKey: String
    /// Identifier of the wallpaper's own persistent web data store; nil for a store that is not kept.
    public var dataStore: String?
    /// The pid of the web content process that appeared for this page when it loaded. It is the
    /// process that is ended when the renderer is torn down while the page does not answer. Nil
    /// when it could not be told apart from other web content processes of the agent.
    public var contentProcess: Int32?
    public var loaded: Bool
    /// `document.visibilityState` at the last refresh: "visible" or "hidden".
    public var visibility: String?
    /// The frame rate announced to the page through `applyGeneralProperties`. WebKit itself is not
    /// limited to it.
    public var announcedFrameRate: Int
    /// True while the agent holds the page (pause policy).
    public var paused: Bool
    /// Cursor positions forwarded as `mousemove` events so far.
    public var pointerEvents: Int
    public var network: Network
    public var api: API

    // Added in increment 4. All optional, so an older reply still decodes.

    /// The option `volume` as the page has it: the factor every media element and every Web
    /// Audio destination of the page is turned down by. Nil until the page was asked.
    public var volume: Double?
    /// Media elements of the page that the volume factor has been applied to so far.
    public var mediaElements: Int?
    /// Web Audio contexts of the page whose output goes through the volume factor.
    public var audioContexts: Int?
    /// The frame-rate limit the page's `requestAnimationFrame` callbacks are held to.
    public var frameLimit: Int?
    /// How often the page's animation-frame callbacks really ran, per second, over the last
    /// second or so. 0 for a page that asks for none, and while the page is not composited.
    public var animationFramesPerSecond: Double?
    /// True while the page is shown mirrored left to right.
    public var flipped: Bool?

    // Added in the finishing round of increment 4 (capability `clicks`).

    /// Clicks on the desktop that went to the page whole: a press as `mousedown` and its
    /// release as `mouseup` and `click`. Absent in replies of agents without the capability.
    public var clickEvents: Int?

    // Added in increment 11 (capability `preset-files`).

    /// The counts of the page's file requests. Absent in replies of agents without the capability.
    public var files: Files?

    // Added in the review of round 2 of 1.0.0.

    /// True while the agent silences the page apart from its sound switch (a rule with the
    /// action `mute`, the rule `audioOutput`, the second copy of a layout): its volume factor
    /// is 0 (`volume`) and the page goes on as it is. Absent while nothing silences it.
    public var silenced: Bool?

    public init(origin: String, entry: String, itemKey: String, dataStore: String?, loaded: Bool = false,
                visibility: String? = nil, announcedFrameRate: Int, paused: Bool = false, pointerEvents: Int = 0,
                network: Network, api: API = API()) {
        self.origin = origin
        self.entry = entry
        self.itemKey = itemKey
        self.dataStore = dataStore
        self.loaded = loaded
        self.visibility = visibility
        self.announcedFrameRate = announcedFrameRate
        self.paused = paused
        self.pointerEvents = pointerEvents
        self.network = network
        self.api = api
    }
}

/// The status block of a scene wallpaper (`renderer.scene`). The first nine fields are the ones
/// of the contract (docs/02-architecture.md, "Increment 3 contract") and are always present.
public struct SceneStatus: Codable, Equatable, Sendable {
    /// The registry name of the engine, for example "mirage".
    public var engine: String
    /// What the host said in its `hello`. Empty before the first host has answered.
    public var engineVersion: String
    /// Process id of the scene host. 0 while there is none (ended after the hold threshold, or
    /// being started).
    public var hostPid: Int32
    /// Frames shown since the wallpaper was set, over every host that rendered it.
    public var frames: Int64
    /// Frames shown per second over the last second or so. 0 while held.
    public var fps: Double
    /// GPU milliseconds per frame, the mean over the same time. 0 when the engine does not
    /// measure it, and before the first frame.
    public var gpuMs: Double
    /// Physical footprint of the host process. 0 while there is none.
    public var footprintBytes: UInt64
    /// What the load reported as missing or failed, one line each: "kind [object id]: message".
    public var issues: [String]
    /// Resource paths the engine asked for and found nowhere.
    public var unresolved: [String]

    // Additions.

    /// "starting", "running", "paused" (held with its surfaces: the last frame stays on screen)
    /// or "ended" (ended after the hold threshold or over the held budget; a small picture of
    /// the last frame is kept and the host starts again when the wallpaper has to be seen).
    public var host: String
    /// Frame size and frame-rate cap the host renders for (the display's `RenderTarget`).
    public var width: Int
    public var height: Int
    public var frameRate: Int
    /// The scene clock of the last frame, in seconds. It continues across hosts.
    public var sceneTime: Double
    /// Host processes started for this wallpaper so far.
    public var hostStarts: Int
    /// How often the host was ended because the wallpaper was held without a picture.
    public var hostEndsWhileHeld: Int
    /// Seconds a hold without a picture lasts before the host is ended.
    public var idleSeconds: Double
    /// The last start: seconds from the moment the wallpaper had to be shown (the `set`, or the
    /// end of a hold) to the first new frame on screen. Nil before the first frame.
    public var lastStartSeconds: Double?
    /// True while the small picture of the last frame is what the window shows.
    public var showsKeptPicture: Bool
    /// Notes of the engine that are not failures (what is switched off, script output).
    public var diagnostics: [String]
    /// Objects of the scene that are meant to draw, and how many of them the engine built.
    public var drawableObjects: Int?
    public var layersBuilt: Int?
    /// Cursor positions forwarded to the host so far.
    public var pointerEvents: Int
    /// Timer ticks of the host that produced no frame, and frames the agent dropped because a
    /// newer one had already arrived.
    public var skippedFrames: Int64
    public var droppedFrames: Int64
    /// Where the item's script storage and the engine's cache are.
    public var itemKey: String
    /// How often the renderer had to help a host that found no free surface to draw into
    /// (something outside held one, for example a screen capture). Absent in older replies.
    public var poolReliefs: Int?

    // Added in increment 4. All optional, so an older reply still decodes.

    /// What the `set` asked for: an engine name or `auto`.
    public var requested: String?
    /// The engines that were tried for this scene and do not show it, in the order they were
    /// tried: one that could not be started or failed the load (with the code and the text), one
    /// that has no host executable (`scene-host-missing`), and under `auto` the engine a load
    /// with defects was compared with (`scene-incomplete`). Empty when the first engine showed
    /// the scene without a defect.
    public var tried: [SceneEngineAttempt]?
    /// One sentence for people: which engine shows the scene and why not another one. Absent
    /// when the first engine of the order shows it and nothing else was tried.
    public var choice: String?
    /// Ticks of the host on which the engine found the picture unchanged and published no frame
    /// (an engine that draws on demand). While this grows the scene is alive although `fps` is 0.
    public var unchangedTicks: Int64?
    /// True while the last word of the host was that the picture does not change: no frame is
    /// due, and none arriving is not a fault.
    public var still: Bool?
    /// The optional parts of the scene-host protocol this host takes (`hello.takes`).
    public var hostTakes: [String]?
    /// The scene's own size in pixels, as its engine reports it. Nil when the engine says none.
    public var sceneWidth: Int?
    public var sceneHeight: Int?
    /// Who places the picture for the option `scaling`: `host`, `layer` (the agent's layer, with
    /// the host drawing at the scene's shape) or `none` (the engine gave no scene size, so every
    /// mode is `fill`).
    public var scalingBy: String?
    /// The share of the display's pixels the frames are drawn with (the rule `sceneScale`).
    public var sceneScale: Double?
    /// Round 2 of 1.0.0 (capability `quality`): what became of the quality rules for this scene.
    public var quality: SceneQualityStatus?
    /// The rates the host's engine can play at, when it has limits.
    public var minimumRate: Double?
    public var maximumRate: Double?
    /// The rate the scene clock runs at: the option `rate` for a host that takes it (the nearest
    /// rate its engine can play at when the option is outside its limits), 1 otherwise.
    public var rate: Double?

    // Added in the finishing round of increment 4 (capability `clicks`).

    /// Clicks on the desktop that went to the host whole: a press and its release, as `buttons`
    /// in `pointer`. Stays 0 for a host that does not list `buttons` in `takes`. Absent in
    /// replies of agents without the capability.
    public var clickEvents: Int?
    /// True while the scene takes clicks: its host lists `buttons`.
    public var takesClicks: Bool?

    // Added in increment 5 (capability `picture-check`).

    /// What the agent found by looking at the frames of the engine that shows the scene:
    /// `unchecked` (not looked at for long enough yet: the looks are at 1, 2, 3 and 4 s of
    /// the scene's playing time after the first frame, counted in the scene's own clock, and
    /// time during which the wallpaper is held does not count), `ok` (a look found more than
    /// one colour) or `blank` (every pixel of every look was the same colour: the scene loaded
    /// and draws nothing). `blank` can still become `ok`: a blank picture is looked at again
    /// every few seconds. Absent in replies of agents without the capability.
    public var picture: String?
    /// Looks taken so far for that answer (0 to 4).
    public var pictureLooks: Int?
    /// The one colour of a blank picture, "r g b" with components 0 to 255.
    public var pictureColour: String?

    // Added in increment 6 (capability `audio`).

    /// The engine reads the audio spectrum (the host's own mark, `stats.readsAudio`). Absent
    /// for a host that does not say (one that does not take `audio`).
    public var readsAudio: Bool?
    /// Frames of the agent's audio ring the host handed to its engine since it started.
    public var audioFrames: Int64?
    /// The largest of the engine's current 128 spectrum values, 0 to 1 (the host's newest
    /// `stats`).
    public var audioPeak: Double?
    /// True while the scene hears sound: it reads the spectrum, sound is handed on to its host,
    /// and a `stats` line of the last few seconds had `audioPeak` above 0.
    public var hearsSound: Bool?
    /// What the host was told about sound: `sound` (the ring, enabled), `silence` (no ring, or
    /// not enabled), `not-taken` (the host does not take `audio`), or `refused: <text>`.
    public var audioFeed: String?
    /// The scene reads sound and every look so far found one colour while it heard none: the
    /// picture stays `unchecked` until a look happens with sound.
    public var pictureWaitsForSound: Bool?

    // Added in 1.1.0 (contract rule 3, capability `pause-picture`).

    /// True while only the scene's picture is held (`WallpaperRenderer.setPictureHeld`) and the
    /// host really draws at most `PictureHold.sceneFrameRate` frames a second for it, which needs
    /// a host that takes a new rate while it runs (`frameRate` says the rate it was asked for).
    /// Absent otherwise, also for a host that plays on at its own rate.
    public var pictureHeld: Bool?

    public init(engine: String, engineVersion: String = "", hostPid: Int32 = 0, frames: Int64 = 0, fps: Double = 0,
                gpuMs: Double = 0, footprintBytes: UInt64 = 0, issues: [String] = [], unresolved: [String] = [],
                host: String = "starting", width: Int, height: Int, frameRate: Int, sceneTime: Double = 0,
                hostStarts: Int = 0, hostEndsWhileHeld: Int = 0, idleSeconds: Double, lastStartSeconds: Double? = nil,
                showsKeptPicture: Bool = false, diagnostics: [String] = [], drawableObjects: Int? = nil,
                layersBuilt: Int? = nil, pointerEvents: Int = 0, skippedFrames: Int64 = 0, droppedFrames: Int64 = 0,
                itemKey: String, poolReliefs: Int? = nil) {
        self.poolReliefs = poolReliefs
        self.engine = engine
        self.engineVersion = engineVersion
        self.hostPid = hostPid
        self.frames = frames
        self.fps = fps
        self.gpuMs = gpuMs
        self.footprintBytes = footprintBytes
        self.issues = issues
        self.unresolved = unresolved
        self.host = host
        self.width = width
        self.height = height
        self.frameRate = frameRate
        self.sceneTime = sceneTime
        self.hostStarts = hostStarts
        self.hostEndsWhileHeld = hostEndsWhileHeld
        self.idleSeconds = idleSeconds
        self.lastStartSeconds = lastStartSeconds
        self.showsKeptPicture = showsKeptPicture
        self.diagnostics = diagnostics
        self.drawableObjects = drawableObjects
        self.layersBuilt = layersBuilt
        self.pointerEvents = pointerEvents
        self.skippedFrames = skippedFrames
        self.droppedFrames = droppedFrames
        self.itemKey = itemKey
    }
}
