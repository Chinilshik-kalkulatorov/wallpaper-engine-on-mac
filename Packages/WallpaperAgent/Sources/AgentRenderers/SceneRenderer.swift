import Accelerate
import AgentCore
import AppKit
import CoreImage
import IOSurface
import QuartzCore
import SceneHostKit

/// A scene wallpaper: the third implementation of `WallpaperRenderer`. It runs a scene-host
/// process through `SceneHostClient` (Packages/SceneHostKit) and shows the frames the host renders
/// into `IOSurface`s with a `SceneSurfaceLayer`. No engine code is linked into the agent, and
/// nothing here names an engine: which host is started comes from `SceneSetup` (the registry
/// `SceneEngines` in AgentCore).
///
/// **The host does not live as long as the wallpaper.** A scene host costs 120 to 480 MB and more,
/// and the owner of this Mac spends most of his time in full-screen Spaces where the wallpaper is
/// not composited at all. So:
///
/// - held with a picture (the owner paused it and can see it): the host is paused and keeps its
///   surfaces; the last frame stays on screen;
/// - held without a picture (covered desktop, lock, sleep) for longer than `idleSeconds`: a small
///   picture of the last frame is put into the layer, the surfaces are let go and the host is
///   ended. The renderer itself stays, with the wallpaper chosen;
/// - when the wallpaper has to be seen again, a new host is started and loads the scene with the
///   scene clock where the last frame left it. Until its first frame arrives the window shows the
///   kept picture, not black. `status.scene.lastStartSeconds` says how long that took.
///
/// A host that exits, crashes, hangs or breaks the protocol becomes `failure` with the reason
/// (`SceneHostClient` kills a host that hangs or misbehaves), and the session rebuilds the
/// renderer within its rebuild limit.
///
/// **Which engine** (increment 4). The renderer is given a `ScenePlan`: the engines to try, in
/// order. `prepare()` goes through them: an engine that cannot show the scene (its host does not
/// start, the load fails, the host dies, hangs or passes its memory limit, no first frame
/// arrives) is written down in `tried` and the next one is started. Under `auto` a load that
/// succeeds with defects is compared once with the next engine: both are loaded, the one with
/// fewer defects is kept and the other host is ended before any frame is shown. After
/// `prepare()` the engine is fixed: a host that is started again later is one of the same engine.
///
/// **A scene that draws nothing** (increment 5, capability `picture-check`). A load can succeed
/// and the frames still be one flat colour. The renderer looks at the frame on display at 1, 2,
/// 3 and 4 s of the scene's playing time after the first frame (`PictureCheck`; the time is
/// counted in the scene's own clock, so at a playback rate of 0.5 the looks come at 2, 4, 6 and
/// 8 s): every pixel of the frame, read under one lock, nothing kept (`SceneSurface
/// .colourRange`). `status.scene.picture` says `unchecked`, `ok` or `blank`.
/// Under `auto` a blank picture is treated like a weak load: the next engine of the plan is
/// started, takes the place of the one that drew nothing, and is looked at in turn. When every
/// engine is blank, the one with the better load report stays and the picture stays `blank`.
/// What was found is handed to `onOutcome` and remembered per item, so that this costs its
/// extra starts once. With a named engine nothing is switched.
/// A blank picture is looked at again every `PictureCheck.againEvery` seconds of playing for
/// as long as it is blank; the first look that finds something makes it `ok`, and a remembered
/// `blank` is corrected then.
///
/// **The playback options** (`setOptions`). Scaling, the colour of the bars and the mirror are
/// done in this renderer's layers for a host that does not take them: the host is asked for
/// frames of the scene's own shape and the layer places them. Volume, rate and a new frame rate
/// go to the host when it takes them (`hello.takes`).
@MainActor
public final class SceneRenderer: WallpaperRenderer {
    public struct Configuration: Sendable {
        /// The item folder (the one with `project.json`).
        public var item: URL
        /// The engines to try, in order (`prepare()`).
        public var plan: ScenePlan
        /// The first engine of the plan. Setting it makes the plan this one engine.
        public var setup: SceneSetup {
            get { plan.candidates[0] }
            set { plan = ScenePlan(setup: newValue) }
        }
        public var target: RenderTarget
        /// The playback options in force when the wallpaper is set. Nil: the defaults, with the
        /// frame rate of `target`.
        public var options: PlaybackOptions?
        /// Called when engines were compared for this item, with what is to be remembered.
        public var onOutcome: (@MainActor @Sendable (SceneEngineOutcome) -> Void)?
        public var muted = true
        /// The declared properties with their values in force, as `PropertySet.payload()` makes them.
        public var properties = PropertyPayload.empty
        /// After a successful load the first frame must arrive within this time: the first frame
        /// of a new host, and the first frame after the scene was loaded again in a running one.
        public var firstFrameTimeout: TimeInterval = 5
        /// A host that should be playing and has shown no frame for this long, although it still
        /// writes its lines, is a failure (`SceneHostClient` already ends one that is silent).
        public var stallTimeout: TimeInterval = 10
        /// After the layer gave up its second surface mark (a surface was held from outside), how
        /// long things must have been fine before it is taken again.
        public var poolCalmSeconds: TimeInterval = 30
        /// Limits of `SceneHostClient`; nil keeps its defaults (hello 10 s, load 60 s, any other
        /// request 10 s, silence 5 s).
        public var helloTimeout: TimeInterval?
        public var loadTimeout: TimeInterval?
        public var requestTimeout: TimeInterval?
        public var hangTimeout: TimeInterval?
        /// The longer side of the picture that is kept while the host is ended, in pixels.
        public var keptPictureDimension = 1280
        /// Before another scene is faded in over this one (`releaseForTransition`): how long a
        /// load of the scene inside the running host (a property, the sound) is waited for
        /// before the host is ended anyway.
        public var transitionReloadWait: TimeInterval = 5
        /// The playing times after the first frame at which the frame on display is looked at
        /// (`PictureCheck.lookTimes`: 1, 2, 3 and 4 s). Shorter in tests.
        public var pictureLookTimes: [Double] = PictureCheck.lookTimes
        /// Seconds of playing between the looks at a picture that was found blank
        /// (`PictureCheck.againEvery`). Shorter in tests.
        public var pictureLookAgainEvery: Double = PictureCheck.againEvery
        /// Where the host's standard error goes. Nil: it shares this process's.
        public var hostStandardError: URL?
        public var log: (@Sendable (String) -> Void)?

        public init(item: URL, setup: SceneSetup, target: RenderTarget) {
            self.item = item
            self.plan = ScenePlan(setup: setup)
            self.target = target
        }

        public init(item: URL, plan: ScenePlan, target: RenderTarget) {
            self.item = item
            self.plan = plan
            self.target = target
        }
    }

    public let kind = "scene"
    private let configuration: Configuration
    /// The engine in use: the first of the plan until `prepare()` has settled on one.
    private var setup: SceneSetup
    /// The engines that were tried and do not show the scene (`renderer.scene.tried`).
    private var tried: [SceneEngineAttempt] = []
    /// Why this engine shows the scene and not another one, for people.
    private var choice: String?
    /// True once `prepare()` has settled on an engine.
    private var engineSettled = false
    /// The playback options in force.
    private var options: PlaybackOptions
    /// The scene's own size in pixels, as the engine reported it at the last load.
    private var sceneSize: (width: Int, height: Int)?
    /// How the layers place the frame right now. It follows `options.scalingMode` when a frame
    /// of the size that mode needs is in the layer, not before: a frame drawn for `fill` put
    /// into the rectangle of `fit` would be a distorted picture for a moment.
    private var layoutMode = ScalingMode.fill
    /// What the last host said it takes; kept while there is no host, for `optionSupport`.
    private var lastTakes: [String] = []
    private var lastRateRange: (minimum: Double?, maximum: Double?) = (nil, nil)
    /// The rate the scene plays at, which is not the option when the engine cannot play at it.
    private var appliedRate: Double = 1

    // Layers: the kept picture below, the live frames above.
    private let container = SceneContainerLayer()
    private let pictureLayer = CALayer()
    private let surfaceLayer = SceneSurfaceLayer()

    /// Increment 7, the layout `span`: a copy of the container for another display's window. Its
    /// live frames are a replica of `surfaceLayer` (the same surfaces of the one host), its kept
    /// picture and options follow this renderer's (`syncMirrors`).
    private struct Mirror {
        let container: SceneContainerLayer
        let picture: CALayer
        let surface: CALayer
    }
    private var mirrors: [Mirror] = []

    /// What the session last asked for.
    private enum Wish: Equatable {
        case play
        case hold(keepPicture: Bool)
    }
    private var wish = Wish.play

    /// One host process and what is known about it.
    private final class Host {
        let id: Int
        let client: SceneHostClient
        /// The engine this host belongs to.
        let setup: SceneSetup
        let started = Date()
        /// What its last load said.
        var loadedEvent: LoadedEvent?
        /// True once it is the host of this renderer. Until then it is a candidate: its frames
        /// are kept (the newest one) and not shown.
        var adopted = false
        /// The newest frame of a candidate, of the size that was asked for.
        var pendingFrame: SceneFrame?
        var frameWaiter: CheckedContinuation<Bool, Never>?
        /// The count of unchanged ticks in its last `stats` line, and when it last grew.
        var unchanged: Int64 = 0
        var unchangedGrewAt: Double = 0
        var still = false
        /// Set while a resize for another scaling mode is under way: the mode the layers switch
        /// to when the first frame of the new size is in.
        var layoutAfterResize: ScalingMode?
        var hello: HelloEvent?
        /// True once its load succeeded.
        var loaded = false
        var firstFrameSeen = false
        /// What the host was last told.
        var paused = false
        /// Set by a load into a running host: the wish of the session is applied again when the
        /// first frame of that load has arrived, so that a wallpaper held with a picture is paused
        /// on a picture of the new load, not the old one. The value is the pool generation of the
        /// frames before the load.
        var awaitsFrameAfter: Int?
        /// Loads into the running host (a property or the sound that only a load can change)
        /// that wait for their reply. While there is one, nothing else is sent to the host: a
        /// `pause` queued behind a `load` would be carried out after it and leave the host paused
        /// with no frame of the new load, and nobody would ever notice.
        var reloads = 0
        /// Raised whenever a frame is waited for anew, so that an older wait gives up.
        var frameWaitSerial = 0
        /// Resizes that wait for their reply.
        var resizes = 0
        /// Raised by every load of the scene into this host after the first one (a property or
        /// the sound that only a load can change, a resize): a press that went to the scene
        /// before it is not down in the scene after it.
        var loadSerial = 0
        /// When the host last had a reason not to have drawn yet although it plays: it was told
        /// to resume, or a load or resize was answered.
        var playingSince: Double = 0
        /// The size and rate it renders at.
        var size: RenderSize?
        /// True once this renderer asked it to end.
        var ending = false
        /// What it was last told about sound (`audio` request), and its refusal, if it refused.
        var audioSent: AudioFeed?
        var audioRefusal: String?
        /// Why the process is gone, once it is.
        var exit: SceneHostExit?
        var logLines = 0

        init(id: Int, client: SceneHostClient, setup: SceneSetup) {
            self.id = id
            self.client = client
            self.setup = setup
        }

        var defects: SceneDefects {
            SceneDefects(issues: loadedEvent?.issues.count ?? 0, unresolved: loadedEvent?.unresolved.count ?? 0)
        }

        func takes(_ name: String) -> Bool { hello?.doesTake(name) ?? false }
    }
    private var host: Host?
    /// Hosts that were started and are not (yet) the host of this renderer, by their id.
    private var candidates: [Int: Host] = [:]
    private var hostCounter = 0

    /// The client of every host process a scene renderer of this process started and that has
    /// not been seen to exit, whichever renderer it belonged to. For the end of the agent.
    private static var liveClients: [ObjectIdentifier: SceneHostClient] = [:]

    /// How many host processes started by scene renderers of this process still run.
    public static var liveHostCount: Int { liveClients.values.filter { $0.hostPID != nil }.count }

    /// For a process that is about to exit: asks every host that is still there to end, waits
    /// up to `grace` seconds without running anything asynchronous, and kills what is left.
    /// Returns how many had to be killed. A host normally ends by itself when its input closes
    /// or its parent goes away; one that hangs and ignores both would otherwise stay behind as
    /// an orphan (outside launchd, which kills the job's process group).
    @discardableResult
    public static func endAllHosts(grace: TimeInterval = 0.5) -> Int {
        let clients = liveClients.values.filter { $0.hostPID != nil }
        liveClients.removeAll()
        guard !clients.isEmpty else { return 0 }
        for client in clients { client.beginTermination() }
        let deadline = ProcessMetrics.monotonicSeconds() + max(0, min(grace, 5))
        while ProcessMetrics.monotonicSeconds() < deadline, clients.contains(where: { $0.hostPID != nil }) {
            usleep(10_000)
        }
        let stubborn = clients.filter { $0.hostPID != nil }
        for client in stubborn { client.killNow() }
        return stubborn.count
    }
    /// A start that runs in the background (after the host was ended while held).
    private var startTask: Task<Void, Never>?

    private var tornDown = false
    private var failureText: String?
    private var failureHandler: (@MainActor () -> Void)?
    private var target: RenderTarget
    private var muted: Bool
    /// Property values in force, by name, as the host takes them.
    private(set) var properties: [String: JSONValue]
    private var notes: [String] = []
    private var changeNotes: [String] = []

    // The picture.
    private var lastGeneration = 0
    private var lastSurface: IOSurfaceRef?
    private var lastSceneTime: Double = 0
    private var showsKeptPicture = false

    // Figures.
    private var frames: Int64 = 0
    private var windowStart = ProcessMetrics.monotonicSeconds()
    private var windowFrames = 0
    private var windowGPU = 0.0
    private var lastFrameAt: Double = 0
    private var fps = 0.0
    private var gpuMs = 0.0
    private var hostStats: StatsEvent?
    private var hostUsage: ProcessMetrics.Usage?
    private var hostStarts = 0
    private var hostEndsWhileHeld = 0
    private var needArose = ProcessMetrics.monotonicSeconds()
    private var lastStartSeconds: Double?
    private var engineVersion = ""
    private var issues: [String] = []
    private var unresolved: [String] = []
    private var diagnostics: [String] = []
    /// The quality settings the load of the scene that shows carried (capability `quality`).
    private var loadedQuality: SceneQualitySettings?
    /// What the host said is in force, as it wrote it into the diagnostics of the load.
    private var qualityLines: [String] = []
    private var drawableObjects: Int?
    private var layersBuilt: Int?
    private var pointerEvents = 0
    private var lastPointer: CGPoint?
    /// The mouse buttons the host was last told are down (bit 0 is the left one): 1 between a
    /// press that went to the host and its release.
    private var buttonsDown = 0
    /// The host that took the press, and its `loadSerial` then: a click is counted only when
    /// the release goes to that host with the scene it was pressed in.
    private var pressTaker: (host: Int, load: Int)?
    private var clickEvents = 0
    private var poolReliefs = 0
    private var lastPoolRelief: Double = 0
    private var lastPoolRenewal: Double = 0

    // Audio response (increment 6, capability `audio`).
    /// What the hosts are told: the agent's ring and whether sound is handed on.
    private var audioFeed = AudioFeed.silent
    /// The scene reads the spectrum, by the mark of the host that shows it (kept while no host
    /// runs, so that the demand comes back with the next one at once).
    private var sceneReadsAudio = false
    private var audioChangeHandler: (@MainActor () -> Void)?
    private var filtersHandler: (@MainActor () -> Void)?
    /// When a `stats` line of the host last had `audioPeak` above `heardLevel`.
    private var lastHeardAt: Double?
    /// A `stats` line with a peak above this (on the 0…1 scale of the 48 dB range, about −47.5
    /// dBFS) means the scene's engine heard sound.
    static let heardLevel = 0.01
    /// How long a peak counts as "hears sound": two `stats` lines and a little more.
    static let heardFor: Double = 4.5

    // The picture check (capability `picture-check`).
    private var pictureCheck: PictureCheck
    /// Playing time of the check so far in seconds of the scene's own clock (wall-clock time
    /// times the playback rate), without the stretch that is running now.
    private var picturePlayed: Double = 0
    /// When the check's clock last began to run; nil while it stands (held, loading, no host).
    private var pictureRunningSince: Double?
    /// The playback rate the running stretch is counted with.
    private var pictureRate: Double = 1
    /// True while the item remembers `blank` for the engine that shows the scene (from an
    /// earlier run or from this renderer): a later look that finds a picture corrects it.
    private var rememberedBlank: Bool
    private var pictureTask: Task<Void, Never>?
    private var pictureSerial = 0
    /// True while a blank picture may still lead to another engine: the request was `auto`,
    /// no `blank` is remembered for this item (a remembered `ok` that the engine contradicts is
    /// decided again), and this renderer has not decided yet.
    private var pictureDecisionOpen: Bool
    /// An engine whose picture was found blank by this renderer.
    private struct BlankFinding {
        var setup: SceneSetup
        var defects: SceneDefects
        var colour: PicturePoint?
    }
    private var blankFound: [BlankFinding] = []
    /// The engines of the plan that were not looked at yet, once a picture was found blank.
    private var blankCandidates: [SceneSetup]?
    /// Engines that were started because another one drew nothing and could not show the scene.
    private var blankFailures: [SceneEngineAttempt] = []
    /// True while another engine is being started because the picture is blank.
    private var pictureSwitching = false
    /// Set when that has to stop (another scene is faded in over this one).
    private var pictureAbandoned = false
    /// The frame could not be read: the picture stays `unchecked`, and a note says why.
    private var pictureUnreadable = false
    /// What `settle` found: `tried` as the status shows it, and the same as it is remembered
    /// (without the engines that have no host, and without the date of an earlier comparison).
    private var settledTried: [SceneEngineAttempt] = []
    private var settledOthers: [SceneEngineAttempt] = []
    /// The other engines as they are remembered with the next outcome.
    private var othersToRemember: [SceneEngineAttempt] = []
    /// The note about the choice of engine that is in `notes` now.
    private var choiceNote: String?
    /// The longest a look took, in microseconds (for the log and the measurement).
    private var slowestLookMicroseconds = 0

    // The hold.
    private var heldSince: Date?
    private var heldCPUStart: Double?
    private var keepsPicture = false
    /// 1.1.0: only the picture is held (`setPictureHeld`).
    private var pictureHeld = false
    private var idleTask: Task<Void, Never>?
    private var idleSerial = 0

    /// Most lines of a list that go into the status (a real scene can report hundreds).
    private static let listLimit = 60
    /// Most `log` lines of one host that go into the agent's log.
    private static let hostLogLimit = 40

    public init(configuration: Configuration) {
        self.configuration = configuration
        setup = configuration.plan.candidates[0]
        target = configuration.target
        muted = configuration.muted
        properties = Self.values(from: configuration.properties)
        options = configuration.options ?? OptionChanges().resolved(defaultFPS: configuration.target.frameRate)
        pictureCheck = PictureCheck(times: configuration.pictureLookTimes, again: configuration.pictureLookAgainEvery)
        // A remembered `blank` settles it (every engine was looked at); a remembered `ok` that
        // this engine contradicts is decided again, and so is a comparison of loads only.
        rememberedBlank = configuration.plan.isAutomatic && configuration.plan.remembered?.picture == PictureVerdict.blank.rawValue
        pictureDecisionOpen = configuration.plan.isAutomatic && !rememberedBlank

        container.backgroundColor = options.backgroundColour
        container.isOpaque = true
        container.masksToBounds = true
        // The frames are placed by the rectangle the container gives its sublayers, so both
        // stretch to their own bounds.
        surfaceLayer.fill = .stretch
        pictureLayer.contentsGravity = .resize
        pictureLayer.masksToBounds = true
        pictureLayer.isOpaque = true
        pictureLayer.minificationFilter = .linear
        pictureLayer.magnificationFilter = .linear
        pictureLayer.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull(), "hidden": NSNull()]
        pictureLayer.isHidden = true
        var actions = surfaceLayer.actions ?? [:]
        actions["hidden"] = NSNull()
        surfaceLayer.actions = actions
        container.addSublayer(pictureLayer)
        container.addSublayer(surfaceLayer)
        applyLayerOptions()
    }

    public var presentation: RendererPresentation { .layer(container) }

    // MARK: Span

    public func makeMirror() -> CALayer? {
        guard !tornDown else { return nil }
        let box = SceneContainerLayer()
        box.isOpaque = true
        box.masksToBounds = true
        let picture = CALayer()
        picture.contentsGravity = .resize
        picture.masksToBounds = true
        picture.isOpaque = true
        picture.minificationFilter = .linear
        picture.magnificationFilter = .linear
        picture.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull(), "hidden": NSNull()]
        let surface = surfaceLayer.makeReplica()
        box.addSublayer(picture)
        box.addSublayer(surface)
        mirrors.append(Mirror(container: box, picture: picture, surface: surface))
        syncMirrors()
        return box
    }

    /// The mirrors take the kept picture, what is hidden, the colour of the bars, the mirror
    /// transform and the rectangle of the frame from the renderer's own layers.
    private func syncMirrors() {
        guard !mirrors.isEmpty else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for mirror in mirrors {
            mirror.picture.contents = pictureLayer.contents
            mirror.picture.isHidden = pictureLayer.isHidden
            mirror.surface.isHidden = surfaceLayer.isHidden
            mirror.container.backgroundColor = container.backgroundColor
            mirror.container.sublayerTransform = container.sublayerTransform
            mirror.container.placement = container.placement
            mirror.container.setNeedsLayout()
            mirror.container.layoutIfNeeded()
        }
        CATransaction.commit()
    }

    // MARK: Load

    /// Starts the host, loads the scene and waits for the first frame, so that a `set` answers
    /// `ok` only for a scene that really shows.
    public func prepare() async throws -> RendererLoadResult {
        guard !tornDown else { throw RendererError("replaced by a newer request", code: .cancelled) }
        needArose = ProcessMetrics.monotonicSeconds()
        try await startWithPlan()
        return RendererLoadResult(notes: notes)
    }

    // MARK: Which engine

    /// Goes through the engines of the plan until one shows the scene (see the type's comment).
    /// Throws when none does: the code of the first failure and the texts of all.
    private func startWithPlan() async throws {
        let plan = configuration.plan
        var remaining = plan.candidates
        var attempts: [SceneEngineAttempt] = []
        var firstFailure: Failure?
        var comparedWith: String?
        while !remaining.isEmpty {
            let current = remaining.removeFirst()
            var candidate: Host
            do {
                candidate = try await launch(current)
            } catch let error as RendererError {
                if error.code == .cancelled || tornDown { throw RendererError("replaced by a newer request", code: .cancelled) }
                attempts.append(SceneEngineAttempt(engine: current.engine, failure: error.failure))
                firstFailure = firstFailure ?? error.failure
                log("the scene engine \(current.engine) cannot show this scene: \(error.description)"
                    + (remaining.first.map { "; trying \($0.engine)" } ?? ""))
                continue
            }
            // A weak success: the scene loaded with parts missing. Under auto the next engine is
            // loaded too, once per item, and the load with fewer defects is kept.
            let defects = candidate.defects
            if plan.isAutomatic, plan.remembered == nil, comparedWith == nil, !defects.isEmpty, let next = remaining.first {
                remaining.removeFirst()
                comparedWith = next.engine
                // The first one waits, paused and unseen, while the second one loads.
                candidate.paused = true
                send(candidate, .pause)
                log("the scene engine \(current.engine) loaded the scene with \(defects.description); comparing with \(next.engine)")
                var other: SceneEngineAttempt
                do {
                    let second = try await launch(next)
                    let secondDefects = second.defects
                    if candidate.exit != nil {
                        // The first one died while it waited.
                        other = SceneEngineAttempt(engine: current.engine, failure: Failure(.rendererFailed,
                            "the scene host is gone: \(candidate.exit.map { "\($0)" } ?? "")"))
                        await discard(candidate)
                        candidate = second
                    } else if secondDefects.isFewer(than: defects) {
                        other = SceneEngineAttempt(engine: current.engine, code: ErrorCode.sceneIncomplete.rawValue,
                                                   error: "loaded the scene with \(defects.description)\(Self.examples(candidate.loadedEvent)); "
                                                    + "\(next.engine) loaded it with \(secondDefects.description) and shows it")
                        await discard(candidate)
                        candidate = second
                    } else {
                        other = SceneEngineAttempt(engine: next.engine, code: ErrorCode.sceneIncomplete.rawValue,
                                                   error: "loaded the scene with \(secondDefects.description)\(Self.examples(second.loadedEvent)), "
                                                    + "no fewer than \(current.engine) (\(defects.description)), which comes first and is kept")
                        await discard(second)
                    }
                } catch let error as RendererError {
                    if error.code == .cancelled || tornDown {
                        await discard(candidate)
                        throw RendererError("replaced by a newer request", code: .cancelled)
                    }
                    other = SceneEngineAttempt(engine: next.engine, failure: error.failure)
                    if let exit = candidate.exit {
                        // The second engine failed and the first one died while it waited:
                        // nothing is left that could show the scene.
                        let gone = Failure(.rendererFailed, "loaded the scene with \(defects.description), and its host was gone "
                            + "(\(exit)) when the comparison with \(next.engine) was over")
                        attempts.append(SceneEngineAttempt(engine: current.engine, failure: gone))
                        attempts.append(other)
                        firstFailure = firstFailure ?? gone
                        log("the scene engine \(current.engine) cannot show this scene: \(gone.message); \(next.engine): \(other.error)")
                        await discard(candidate)
                        continue
                    }
                }
                guard !tornDown else {
                    await discard(candidate)
                    throw RendererError("replaced by a newer request", code: .cancelled)
                }
                attempts.append(other)
                log("compared: \(candidate.setup.engine) is kept; \(other.engine): \(other.error)")
                configuration.onOutcome?(SceneEngineOutcome(engine: candidate.setup.engine, others: [other],
                                                            sceneModified: plan.sceneModified,
                                                            decided: Date().timeIntervalSince1970))
            }
            guard !tornDown else {
                await discard(candidate)
                throw RendererError("replaced by a newer request", code: .cancelled)
            }
            settle(on: candidate, plan: plan, attempts: attempts)
            adopt(candidate)
            return
        }
        // No engine showed the scene.
        let failure = firstFailure ?? Failure(.sceneHostMissing, "no scene engine is available")
        let text = attempts.count <= 1 ? failure.message
            : attempts.map { "\($0.engine): \($0.error)" }.joined(separator: "; ")
        throw RendererError(attempts.count <= 1 ? text : "no scene engine could show the scene (\(text))", code: failure.code)
    }

    /// The first lines of what a load left out, for the text of a comparison.
    private static func examples(_ loaded: LoadedEvent?) -> String {
        guard let loaded else { return "" }
        let lines = loaded.issues.prefix(2).map(describe) + loaded.unresolved.prefix(loaded.issues.isEmpty ? 2 : 0).map { "not found: \($0)" }
        return lines.isEmpty ? "" : " (\(lines.joined(separator: "; "))\(loaded.issues.count + loaded.unresolved.count > lines.count ? "; ..." : ""))"
    }

    /// The engine is fixed from here on, and the status says which and why.
    private func settle(on candidate: Host, plan: ScenePlan, attempts: [SceneEngineAttempt]) {
        setup = candidate.setup
        engineSettled = true
        var list = attempts
        var others = attempts
        // What a remembered comparison said about the other engine.
        if let remembered = plan.remembered, remembered.engine == setup.engine {
            let known = Set(list.map(\.engine))
            let when = Self.day(remembered.decided)
            let kept = remembered.others.filter { !known.contains($0.engine) }
            others += kept
            list += kept.map {
                SceneEngineAttempt(engine: $0.engine, code: $0.code, error: $0.error + " (compared on \(when))")
            }
        }
        // Engines without a host executable are named too: someone who expected one of them
        // can see why it does not show the scene.
        let known = Set(list.map(\.engine)).union([setup.engine])
        settledTried = plan.unavailable.filter { !known.contains($0.engine) } + list
        settledOthers = others
        rebuildTried()
    }

    /// `tried` and `choice` from what `settle` found and what the picture check has found
    /// since: an engine that drew nothing (`scene-blank`) and an engine that was started in its
    /// place and could not show the scene. The engine that shows the scene now is never in the
    /// list, and each other engine is there once, with the latest that is known about it.
    private func rebuildTried() {
        var later = blankFound.filter { $0.setup.engine != setup.engine }.map { finding in
            SceneEngineAttempt(engine: finding.setup.engine, code: ErrorCode.sceneBlank.rawValue,
                               error: "loaded the scene and drew nothing: every pixel of its frames was one colour ("
                                + (finding.colour.map(PictureCheck.text) ?? "not read") + " of 255) during "
                                + "\(Self.text(pictureCheck.duration)) s of playing")
        }
        later += blankFailures.filter { $0.engine != setup.engine }
        func merged(_ base: [SceneEngineAttempt]) -> [SceneEngineAttempt] {
            let replaced = Set(later.map(\.engine)).union([setup.engine])
            return base.filter { !replaced.contains($0.engine) } + later
        }
        tried = merged(settledTried)
        othersToRemember = merged(settledOthers)
        if tried.isEmpty {
            choice = nil
        } else {
            let reasons = tried.map { attempt -> String in
                switch attempt.code {
                case ErrorCode.sceneIncomplete.rawValue, ErrorCode.sceneBlank.rawValue: return "\(attempt.engine) \(attempt.error)"
                case ErrorCode.sceneHostMissing.rawValue: return "\(attempt.engine) is not installed"
                default: return "\(attempt.engine) could not show it (\(attempt.error))"
                }
            }
            choice = "the scene is shown by the engine \(setup.engine)"
                + (configuration.plan.isAutomatic ? "" : ", as asked for") + ": " + reasons.joined(separator: "; ")
        }
        refreshChoiceNote()
    }

    /// A fallback or a comparison is worth a note; an engine that merely is not installed is
    /// in `tried` and in `choice`. The note follows `choice` when that changes after the load.
    private func refreshChoiceNote() {
        if let old = choiceNote { notes.removeAll { $0 == old } }
        choiceNote = nil
        guard engineSettled, let choice, tried.contains(where: { $0.code != ErrorCode.sceneHostMissing.rawValue }) else { return }
        notes.append(choice)
        choiceNote = choice
    }

    private static func day(_ seconds: Double) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: Date(timeIntervalSince1970: seconds))
    }

    /// Ends a candidate that is not going to show the scene and waits until its process is gone,
    /// so that two hosts never stay alive.
    private func discard(_ record: Host) async {
        record.ending = true
        candidates[record.id] = nil
        if let waiter = record.frameWaiter {
            record.frameWaiter = nil
            waiter.resume(returning: false)
        }
        record.pendingFrame = nil
        await record.client.terminate()
    }

    /// Makes a started candidate the host of this renderer and shows its first frame.
    private func adopt(_ record: Host) {
        candidates[record.id] = nil
        record.adopted = true
        host = record
        // The looks count from the first frame of the host that shows the scene: a host that
        // is started before the picture was decided is looked at from the start.
        if pictureCheck.verdict == .unchecked { restartPictureCheck() }
        hostStats = nil
        hostUsage = nil
        if let hello = record.hello {
            engineVersion = hello.engineVersion
            lastTakes = hello.takes ?? []
            lastRateRange = (hello.minimumRate, hello.maximumRate)
            // A host that does not take sound says nothing of reading it: the scene hears nothing.
            if !hello.doesTake(HostTake.audio) { setSceneReadsAudio(false) }
            // Another engine may take the colour settings where this one's layer drew them.
            filtersHandler?()
        }
        lastHeardAt = nil
        if let loaded = record.loadedEvent { take(loaded) }
        record.loaded = true
        if let frame = record.pendingFrame {
            record.pendingFrame = nil
            frameArrived(frame, host: record.id)
        }
        log("scene host \(record.setup.engine) \(engineVersion) pid \(record.hello?.pid ?? 0): loaded \(configuration.item.lastPathComponent) at "
            + "\(record.size?.width ?? 0)x\(record.size?.height ?? 0), \(Self.text(record.size?.fps ?? 0)) fps; first frame after "
            + "\(Self.text(lastStartSeconds ?? 0)) s; \(issues.count) issue(s), \(unresolved.count) unresolved")
    }

    /// The size a host renders at: the display's target, made to fit into what the host accepts.
    struct RenderSize: Equatable {
        var width: Int
        var height: Int
        var fps: Double
        /// The render scale handed to a host that takes it; nil for a host that does not (the
        /// frame itself is smaller then).
        var scale: Double?

        static func fitting(_ target: RenderTarget, maximumWidth: Int, maximumHeight: Int) -> RenderSize {
            let size = ScalingGeometry.renderSize(mode: .fill, scene: nil, target: (target.pixelWidth, target.pixelHeight),
                                                  maximum: (maximumWidth, maximumHeight), sceneScale: 1)
            return RenderSize(width: size.width, height: size.height, fps: Double(max(1, min(240, target.frameRate))))
        }
    }

    /// The frames a host is asked for: the size the scaling mode needs (`ScalingGeometry
    /// .renderSize`; the display's own size when the host places the scene itself), the frame
    /// rate of the option `fps`, and the share of the pixels of the rule `sceneScale`.
    private func wantedSize(_ hello: HelloEvent) -> RenderSize {
        let hostPlaces = hello.doesTake(HostTake.scaling)
        let hostScales = hello.doesTake(HostTake.scale)
        let size = ScalingGeometry.renderSize(mode: hostPlaces ? .fill : options.scalingMode, scene: sceneSize,
                                              target: (target.pixelWidth, target.pixelHeight),
                                              maximum: (hello.maximumWidth, hello.maximumHeight),
                                              sceneScale: hostScales ? 1 : target.sceneScale)
        // 1.1.0: while only the picture is held the host plays on for the sound, slower.
        // 1.1.1 touch-up: never faster than the screen shows pictures.
        let shown = SceneFrameRate.effective(option: options.fps, displayMaximum: target.displayMaximumFPS)
        let fps = PictureHold.sceneFrameRate(wanted: Double(max(1, min(240, shown))), held: pictureHeld,
                                             hostTakesFrameRate: hello.doesTake(HostTake.fps))
        return RenderSize(width: size.width, height: size.height, fps: fps,
                          scale: hostScales && target.sceneScale < 1 ? target.sceneScale : nil)
    }

    /// 1.1.0 (contract rule 3, «sound wins over a covered desktop»): the scene plays on for its
    /// sound while nobody sees it. The engine's own pause would silence the sound too, so the
    /// host is not paused: it draws at most `PictureHold.sceneFrameRate` frames a second, when it
    /// takes a new rate while it runs (nothing is loaded again), and at its own rate again when
    /// the picture is free. A host that cannot change the rate live plays on as it is.
    public func setPictureHeld(_ held: Bool) {
        guard !tornDown, held != pictureHeld else { return }
        pictureHeld = held
        log(held ? "the picture is held and the sound plays on: the host draws at most \(PictureHold.sceneFrameRate) frames a second"
                 : "the picture is free again: the host draws at its own rate")
        reconcile()
    }

    /// 1.1.0 (review): the picture is really held only when the host runs and takes a new frame
    /// rate while it runs; a host that cannot plays on at its own rate and nothing is held.
    public var holdsPicture: Bool {
        guard pictureHeld, !tornDown, let record = host, record.hello != nil else { return false }
        return record.takes(HostTake.fps)
    }

    /// The scaling a host that places the scene itself is told. It has no `free`: the whole
    /// scene (`fit`) is the nearest it can do, and `optionSupport` says that `panX`, `panY` and
    /// `zoom` change nothing there.
    static func hostScaling(_ options: PlaybackOptions) -> SceneScaling? {
        options.scalingMode == .free ? .fit : SceneScaling(rawValue: options.scaling)
    }

    /// The rate a host is told: the option, or the nearest rate its engine can play at.
    private func playableRate(_ hello: HelloEvent?) -> Double {
        var rate = options.rate
        if let minimum = hello?.minimumRate { rate = max(rate, minimum) }
        if let maximum = hello?.maximumRate { rate = min(rate, maximum) }
        return rate
    }

    private func loadParameters(_ record: Host, size: RenderSize) -> LoadParameters {
        let setup = record.setup
        // Only what this host takes: the line of a host that takes nothing stays the old one.
        var hostOptions = SceneOptions()
        if record.takes(HostTake.setVolume) { hostOptions.volume = options.volume }
        if record.takes(HostTake.setRate) { hostOptions.rate = playableRate(record.hello) }
        if record.takes(HostTake.scaling) {
            hostOptions.scaling = Self.hostScaling(options)
            hostOptions.background = options.background
        }
        if record.takes(HostTake.flip) { hostOptions.flip = options.flip }
        Self.putEngineOptions(options, into: &hostOptions, for: record)
        hostOptions.scale = size.scale
        // Capability `quality` (round 2 of 1.0.0): to a host that lists it in `hello.takes`.
        var properties = properties
        if record.takes(SceneQualityCarrier.take), let quality = target.quality {
            properties[SceneQualityCarrier.propertyName] = SceneQualityCarrier.value(quality)
            loadedQuality = quality
        } else {
            loadedQuality = nil
        }
        return LoadParameters(item: configuration.item.path, assets: setup.assets.path, width: size.width, height: size.height,
                              fps: size.fps, properties: properties, cacheDirectory: setup.cacheDirectory.path,
                              storageDirectory: setup.storageDirectory.path, muted: muted, startTime: lastSceneTime,
                              options: hostOptions)
    }

    /// Starts a host of the engine in use again (after it was ended while held) and makes it the
    /// host of this renderer. Throws a `RendererError` with the code of the failure.
    private func startHost() async throws {
        let record = try await launch(setup)
        guard !tornDown else {
            await discard(record)
            throw RendererError("replaced by a newer request", code: .cancelled)
        }
        adopt(record)
    }

    /// Starts a host process of this engine, loads the scene into it, at the size the scaling
    /// mode needs, and waits for its first frame. The host is a candidate then: its frames are
    /// kept, not shown. Throws a `RendererError` with the code of the failure; the host is gone
    /// then.
    private func launch(_ setup: SceneSetup) async throws -> Host {
        hostCounter += 1
        let id = hostCounter
        var clientConfiguration = SceneHostClient.Configuration(executable: setup.hostExecutable)
        clientConfiguration.arguments = setup.hostArguments
        clientConfiguration.standardErrorFile = configuration.hostStandardError
        if let limit = configuration.helloTimeout { clientConfiguration.helloTimeout = limit }
        if let limit = configuration.loadTimeout { clientConfiguration.loadTimeout = limit }
        if let limit = configuration.requestTimeout { clientConfiguration.requestTimeout = limit }
        if let limit = configuration.hangTimeout { clientConfiguration.hangTimeout = limit }
        clientConfiguration.footprintLimit = setup.memoryLimitBytes
        let client = SceneHostClient(configuration: clientConfiguration, deliveryQueue: .main)
        let record = Host(id: id, client: client, setup: setup)
        // Handlers run on the main queue (the delivery queue), one at a time.
        client.onFrame = { [weak self] frame in MainActor.assumeIsolated { self?.frameArrived(frame, host: id) } }
        client.onStats = { [weak self] stats in MainActor.assumeIsolated { self?.statsArrived(stats, host: id) } }
        client.onLog = { [weak self] level, text in MainActor.assumeIsolated { self?.hostLogged(level, text, host: id) } }
        client.onError = { [weak self] text in MainActor.assumeIsolated { self?.hostLogged(.error, text, host: id) } }
        client.onExit = { [weak self, weak client] exit in
            MainActor.assumeIsolated {
                if let client { SceneRenderer.liveClients[ObjectIdentifier(client)] = nil }
                self?.hostExited(exit, host: id)
            }
        }
        SceneRenderer.liveClients[ObjectIdentifier(client)] = client
        candidates[id] = record
        hostStarts += 1

        do {
            for directory in [setup.cacheDirectory, setup.storageDirectory] {
                try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                         attributes: [.posixPermissions: 0o700])
            }
            let hello = try await client.start()
            try stillWanted(record)
            record.hello = hello
            // Told about the ring before the load, so that the scene hears sound from its start.
            if hello.doesTake(HostTake.audio) {
                await sendAudio(to: record)
                try stillWanted(record)
            }
            var size = wantedSize(hello)
            record.size = size
            var loaded = try await client.load(loadParameters(record, size: size))
            try stillWanted(record)
            // Only now is the scene's own size known. A scaling mode that needs frames of the
            // scene's shape gets them by a resize, before any frame is shown.
            if let width = loaded.sceneWidth, let height = loaded.sceneHeight, width > 0, height > 0 {
                let before = sceneSize
                sceneSize = (width, height)
                let again = wantedSize(hello)
                if again.width != size.width || again.height != size.height {
                    size = again
                    record.size = size
                    record.pendingFrame = nil
                    loaded = try await client.resize(width: size.width, height: size.height, fps: size.fps, scale: size.scale)
                    try stillWanted(record)
                } else if before == nil {
                    size = again
                    record.size = size
                }
            }
            record.loadedEvent = loaded
            guard await waitForFirstFrame(record) else {
                try stillWanted(record)
                if let exit = record.exit { throw RendererError("the scene host is gone before its first frame: \(exit)") }
                throw RendererError("the scene loaded, but no frame arrived within \(Self.text(configuration.firstFrameTimeout)) s",
                                    code: .sceneLoadFailed)
            }
            try stillWanted(record)
            return record
        } catch {
            // Whatever went wrong, this host must not stay.
            record.ending = true
            candidates[id] = nil
            record.pendingFrame = nil
            await client.terminate()
            // Torn down while it was loading: the request for this wallpaper was withdrawn.
            if tornDown { throw RendererError("replaced by a newer request", code: .cancelled) }
            throw Self.rendererError(error)
        }
    }

    private func stillWanted(_ record: Host) throws {
        guard !tornDown, candidates[record.id] === record else { throw RendererError("replaced by a newer request", code: .cancelled) }
    }

    /// What the load said, into the status.
    private func take(_ loaded: LoadedEvent) {
        issues = Self.capped(loaded.issues.map(Self.describe))
        unresolved = Self.capped(loaded.unresolved)
        diagnostics = Self.capped(loaded.diagnostics)
        // Kept apart from the list, which is cut when it is long (capability `quality`).
        qualityLines = loaded.diagnostics.filter { $0.hasPrefix(SceneQualityStatus.diagnosticMark) }
        drawableObjects = loaded.drawableObjects
        layersBuilt = loaded.layersBuilt
        if let width = loaded.sceneWidth, let height = loaded.sceneHeight, width > 0, height > 0 { sceneSize = (width, height) }
        notes = []
        if !loaded.issues.isEmpty {
            notes.append("the scene plays with \(loaded.issues.count) part(s) missing or failed"
                + (loaded.unresolved.isEmpty ? "" : " and \(loaded.unresolved.count) resource(s) not found") + " (listed under scene)")
        } else if !loaded.unresolved.isEmpty {
            notes.append("\(loaded.unresolved.count) resource(s) of the scene were not found (listed under scene)")
        }
        choiceNote = nil
        refreshChoiceNote()
        if let host, host.takes(HostTake.setRate), playableRate(host.hello) != options.rate {
            notes.append("the engine \(setup.engine) plays at \(Self.plain(host.hello?.minimumRate ?? PlaybackOptions.rateRange.lowerBound)) to "
                + "\(Self.plain(host.hello?.maximumRate ?? PlaybackOptions.rateRange.upperBound)) times the normal rate: the scene plays at "
                + "\(Self.plain(playableRate(host.hello))), not at \(Self.plain(options.rate))")
        }
        appliedRate = (host?.takes(HostTake.setRate) ?? false) ? playableRate(host?.hello) : 1
    }

    private static func describe(_ issue: LoadIssue) -> String {
        "\(issue.kind)\(issue.object.map { " [object \($0)]" } ?? ""): \(issue.message)"
    }

    private static func capped(_ lines: [String]) -> [String] {
        guard lines.count > listLimit else { return lines }
        return Array(lines.prefix(listLimit)) + ["... and \(lines.count - listLimit) more"]
    }

    /// A `RendererError` with the right code for anything `startHost` can throw.
    private static func rendererError(_ error: Error) -> RendererError {
        if let error = error as? RendererError { return error }
        guard let error = error as? SceneHostClientError else {
            return RendererError("the scene host failed: \(error.localizedDescription)")
        }
        switch error {
        case .loadFailed(let report):
            var text = "the scene did not load: \(report.error ?? "the host gave no reason")"
            // The host's own text usually names the first reasons already.
            let unsaid = report.issues.prefix(5).filter { !(report.error ?? "").contains($0.message) }.map(describe)
            if !unsaid.isEmpty { text += "; " + unsaid.joined(separator: "; ") }
            if report.issues.count > 5 { text += "; and \(report.issues.count - 5) more" }
            if !report.unresolved.isEmpty {
                text += "; not found: " + report.unresolved.prefix(5).joined(separator: ", ")
                    + (report.unresolved.count > 5 ? ", and \(report.unresolved.count - 5) more" : "")
            }
            return RendererError(text, code: .sceneLoadFailed)
        case .requestFailed(let text):
            return RendererError("the scene did not load: \(text)", code: .sceneLoadFailed)
        case .hostEnded(.startFailed(let text)):
            return RendererError("the scene host could not be started: \(text)", code: .sceneHostMissing)
        case .hostEnded(let exit):
            return RendererError("the scene host is gone: \(exit)")
        default:
            return RendererError("the scene host failed: \(error)")
        }
    }

    /// Waits until a candidate has a frame of the size that was asked for.
    private func waitForFirstFrame(_ record: Host) async -> Bool {
        if record.pendingFrame != nil { return true }
        if record.exit != nil || tornDown { return false }
        let limit = configuration.firstFrameTimeout
        return await withCheckedContinuation { continuation in
            record.frameWaiter = continuation
            Task { @MainActor [weak self, weak record] in
                try? await Task.sleep(nanoseconds: Self.nanoseconds(max(0.05, limit)))
                guard let record else { return }
                self?.endFrameWait(record, result: record.pendingFrame != nil)
            }
        }
    }

    private func endFrameWait(_ record: Host, result: Bool) {
        guard let waiter = record.frameWaiter else { return }
        record.frameWaiter = nil
        waiter.resume(returning: result)
    }

    // MARK: What the host sends

    private func frameArrived(_ frame: SceneFrame, host id: Int) {
        if !tornDown, let candidate = candidates[id] {
            // Not shown: kept for the moment this host becomes the one of the renderer. A frame
            // of another size is one of a pool that a resize has replaced.
            guard let size = candidate.size, frame.width == size.width, frame.height == size.height else { return }
            candidate.pendingFrame = frame
            endFrameWait(candidate, result: true)
            return
        }
        guard !tornDown, let record = host, record.id == id else { return }
        surfaceLayer.show(frame)
        // The layers follow the scaling mode when a frame drawn for it is in.
        if let mode = record.layoutAfterResize, let size = record.size, frame.width == size.width, frame.height == size.height {
            record.layoutAfterResize = nil
            layoutMode = mode
            applyLayerOptions()
        }
        lastSurface = frame.surface
        lastSceneTime = frame.sceneTime
        lastGeneration = frame.generation
        if let before = record.awaitsFrameAfter, frame.generation != before {
            record.awaitsFrameAfter = nil
            reconcile()
        }
        frames += 1
        let now = ProcessMetrics.monotonicSeconds()
        lastFrameAt = now
        windowFrames += 1
        windowGPU += frame.gpuMilliseconds
        if now - windowStart >= 1 {
            fps = Double(windowFrames) / (now - windowStart)
            gpuMs = windowGPU / Double(windowFrames)
            windowStart = now
            windowFrames = 0
            windowGPU = 0
        }
        guard !record.firstFrameSeen else { return }
        record.firstFrameSeen = true
        record.playingSince = now
        lastStartSeconds = now - needArose
        // The first frame of a host was drawn for the scaling mode in force.
        record.layoutAfterResize = nil
        layoutMode = options.scalingMode
        applyLayerOptions()
        if heldSince != nil {
            // A host started during a hold: what the hold costs is counted from here.
            heldSince = Date()
            heldCPUStart = currentHostCPU()
        }
        windowStart = now
        windowFrames = 0
        windowGPU = 0
        gpuMs = frame.gpuMilliseconds
        // The new frame is in the layer above; the kept picture has done its work.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        surfaceLayer.isHidden = false
        pictureLayer.isHidden = true
        pictureLayer.contents = nil
        CATransaction.commit()
        syncMirrors()
        showsKeptPicture = false
        reconcile()
    }

    private func statsArrived(_ stats: StatsEvent, host id: Int) {
        guard let record = host, record.id == id else { return }
        // A host whose engine draws on demand publishes nothing while the picture stands and
        // counts those ticks instead. A count that grows is the proof that the scene is alive.
        let now = ProcessMetrics.monotonicSeconds()
        if stats.unchanged > record.unchanged {
            record.unchangedGrewAt = now
            record.still = stats.frames == (hostStats?.frames ?? -1)
        } else if stats.unchanged < record.unchanged || stats.frames != (hostStats?.frames ?? stats.frames) {
            record.still = false
        }
        record.unchanged = stats.unchanged
        hostStats = stats
        if let reads = stats.readsAudio { setSceneReadsAudio(reads) }
        if let peak = stats.audioPeak, peak > Self.heardLevel, audioFeed.effective.enabled { lastHeardAt = now }
        relievePool(record)
        failIfStalled(record)
        updatePictureClock()
    }

    /// A host that should be playing, answers and writes its lines, and still has shown no frame
    /// for `stallTimeout`: whatever the reason (a host that believes it is paused, an engine
    /// whose every frame fails), the picture stands while the status says it plays. That is a
    /// failure, and the session rebuilds the renderer. Looked at with every `stats` line of the
    /// host (at least every two seconds) and by the session's watchdog.
    private func failIfStalled(_ record: Host) {
        guard !tornDown, failureText == nil, wish == .play, host === record, record.loaded, record.firstFrameSeen,
              !record.paused, record.reloads == 0, record.resizes == 0, record.awaitsFrameAfter == nil else { return }
        // Alive: a frame arrived, or the host said that its engine ran and the picture is unchanged.
        let silent = ProcessMetrics.monotonicSeconds() - max(lastFrameAt, record.playingSince, record.unchangedGrewAt)
        guard silent > max(1, configuration.stallTimeout) else { return }
        fail("the scene host has shown no frame for \(Self.text(silent.rounded())) s although the scene should be playing")
    }

    /// A host draws only into a surface nobody has marked in use. The layer marks two (the frame
    /// on display and the one before it), and with a pool of three that leaves exactly one. When
    /// something outside marks one more, the host has none, no new frame arrives, and nothing
    /// ever changes again: measured with a screen capture of the wallpaper window, which holds
    /// the surface it captured until it sees another (NOTES.md). So when the pool has been
    /// exhausted for a moment while the scene should be playing, the layer stops marking the
    /// frame before the current one; if that is not enough, the host is asked for a new pool
    /// (a resize to the same size, which keeps the clock and the properties). The host writes
    /// `stats` once a second while it cannot draw, which is what calls this.
    private func relievePool(_ record: Host) {
        guard !tornDown, failureText == nil, wish == .play, record.loaded, record.firstFrameSeen, !record.paused,
              record.reloads == 0, record.resizes == 0, record.awaitsFrameAfter == nil else { return }
        let figures = record.client.statistics
        let exhausted = figures.poolExhaustedSeconds
        let now = ProcessMetrics.monotonicSeconds()
        guard exhausted >= Self.poolStallSeconds else {
            // Fine for a while: back to marking two frames, but only when that leaves the host a
            // surface. Whatever took one from outside may still have it (a screen capture keeps
            // the surface it captured until it sees another), and then the second mark would
            // exhaust the pool again at once. In use now: the frame on display and what is held
            // outside; with the second mark one more, and one must stay free.
            if !surfaceLayer.keepsPreviousFrame, now - lastPoolRelief > configuration.poolCalmSeconds,
               figures.poolSurfaces - figures.surfacesInUse >= 2 {
                surfaceLayer.keepsPreviousFrame = true
            }
            return
        }
        if surfaceLayer.keepsPreviousFrame {
            surfaceLayer.keepsPreviousFrame = false
            poolReliefs += 1
            lastPoolRelief = now
            log("scene host had no free surface for \(Self.text(exhausted)) s (something else holds one, for example a screen capture); "
                + "the frame before the current one is no longer kept marked")
        } else if exhausted >= Self.poolRenewSeconds, now - lastPoolRenewal > 10, let size = record.size {
            lastPoolRenewal = now
            lastPoolRelief = now
            poolReliefs += 1
            log("scene host still had no free surface after \(Self.text(exhausted)) s; asking it for a new pool")
            resize(record, to: size)
        }
    }

    /// How long the pool must have been exhausted before the layer gives up its second mark and
    /// before a new pool is asked for. (How long things must have been fine before the second
    /// mark is taken again is `Configuration.poolCalmSeconds`.)
    private static let poolStallSeconds = 0.5
    private static let poolRenewSeconds = 3.0

    private func hostLogged(_ level: LogLevel, _ text: String, host id: Int) {
        guard let record = (host?.id == id ? host : candidates[id]), level != .debug else { return }
        record.logLines += 1
        if record.logLines <= Self.hostLogLimit {
            log("scene host \(record.setup.engine) \(level.rawValue): \(text)")
        } else if record.logLines == Self.hostLogLimit + 1 {
            log("scene host: further log lines of this host are not written here")
        }
    }

    private func hostExited(_ exit: SceneHostExit, host id: Int) {
        if let candidate = candidates[id] {
            // While a start is under way its own request fails with the same reason, and
            // `launch` reports it; one that waits for a comparison is looked at when that ends.
            candidate.exit = exit
            endFrameWait(candidate, result: false)
            return
        }
        guard let record = host, record.id == id else { return }
        record.exit = exit
        // A host that was asked to end is not a failure.
        guard record.loaded, record.firstFrameSeen, !record.ending, exit != .requested else { return }
        host = nil
        fail("the scene host \(exit)")
    }

    /// The renderer has stopped working. The last picture stays in the layer; the session
    /// rebuilds the renderer (or gives up, after its rebuild limit).
    private func fail(_ reason: String) {
        guard failureText == nil, !tornDown else { return }
        failureText = reason
        cancelIdle()
        updatePictureClock()
        log("scene renderer failed: \(reason)")
        failureHandler?()
    }

    public var failure: String? { failureText }

    public func setFailureHandler(_ handler: @escaping @MainActor () -> Void) {
        failureHandler = handler
    }

    /// `SceneHostClient` already watches the host (silence, unanswered requests, the protocol,
    /// its memory) and its end arrives as `failure` by itself. What is left to look at here is a
    /// host that is alive and shows nothing although it should play.
    public func checkHealth() async {
        if let host { failIfStalled(host) }
    }

    // MARK: Pause policy

    public var isAdvancing: Bool {
        guard !tornDown, failureText == nil, wish == .play, let host, host.loaded, host.firstFrameSeen else { return false }
        return !host.paused
    }

    public var position: Double { lastSceneTime }
    public var loopCount: Int { 0 }

    public func resume() {
        guard !tornDown else { return }
        wish = .play
        heldSince = nil
        heldCPUStart = nil
        keepsPicture = false
        guard host != nil else {
            revive(cause: "it has to be seen")
            return
        }
        reconcile()
    }

    /// With `keepPicture` (the owner paused it and can see it) the host is paused and keeps the
    /// last frame on screen. Without it nobody can see the window: the host is paused, and ended
    /// when the hold lasts longer than `idleSeconds`. Called again during a hold with a picture
    /// wanted after the host was ended, a host is started to draw one.
    public func pause(keepPicture: Bool) {
        guard !tornDown else { return }
        wish = .hold(keepPicture: keepPicture)
        keepsPicture = keepPicture
        if heldSince == nil {
            heldSince = Date()
            heldCPUStart = currentHostCPU()
        }
        guard host != nil else {
            if keepPicture { revive(cause: "its pause became visible") }
            return
        }
        reconcile()
    }

    /// Brings a loaded host into the state the session asked for: playing or paused, at the size
    /// of the display, with the idle timer running exactly while it is held without a picture.
    private func reconcile() {
        // Whatever comes of it, the clock of the picture check follows the state afterwards.
        defer { updatePictureClock() }
        // Not while a load into the host is under way or its first frame is still awaited: this
        // is called again when that frame is in the layer (`frameArrived`).
        guard !tornDown, failureText == nil, let record = host, record.loaded, record.firstFrameSeen,
              record.reloads == 0, record.awaitsFrameAfter == nil else { return }
        if let hello = record.hello, let current = record.size {
            let wanted = wantedSize(hello)
            if current.width != wanted.width || current.height != wanted.height || current.scale != wanted.scale
                || (current.fps != wanted.fps && !record.takes(HostTake.fps)) {
                // The layers follow when the first frame of the new size is in.
                if !record.takes(HostTake.scaling), layoutMode != options.scalingMode {
                    record.layoutAfterResize = options.scalingMode
                }
                resize(record, to: wanted)
            } else {
                if current.fps != wanted.fps {
                    // A host that takes a new frame rate while the scene runs: nothing is loaded.
                    record.size?.fps = wanted.fps
                    send(record, .setOptions(SceneOptions(fps: wanted.fps)))
                }
                if record.resizes == 0, record.layoutAfterResize == nil, layoutMode != options.scalingMode {
                    // No other frame is needed for this mode (the same frame placed differently).
                    layoutMode = options.scalingMode
                    applyLayerOptions()
                }
            }
        }
        switch wish {
        case .play:
            cancelIdle()
            if record.paused {
                record.paused = false
                record.playingSince = ProcessMetrics.monotonicSeconds()
                send(record, .resume)
            }
        case .hold(let keepPicture):
            if !record.paused {
                record.paused = true
                send(record, .pause)
            }
            if keepPicture {
                cancelIdle()
            } else {
                scheduleIdleEnd()
            }
        }
    }

    /// Sends a request whose answer nothing waits for. It is queued for the host before this
    /// returns, so a pause and a resume asked for one right after the other arrive in that
    /// order. (A task per request, as it was, gives them none: seen once as a host left paused
    /// behind a renderer that believed it was playing.) If the host is gone, its exit is
    /// reported through `hostExited`; a refusal is written to the log.
    private func send(_ record: Host, _ request: HostRequest) {
        let name = request.typeName
        record.client.post(request) { [weak self] result in
            guard case .success(let outcome) = result, !outcome.reply.ok else { return }
            let text = outcome.reply.error ?? "the request failed"
            Task { @MainActor in self?.log("scene host refused \(name): \(text)") }
        }
    }

    private func scheduleIdleEnd() {
        guard idleTask == nil else { return }
        let serial = idleSerial
        let seconds = setup.idleSeconds
        idleTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: Self.nanoseconds(seconds))
            guard let self, !Task.isCancelled, self.idleSerial == serial else { return }
            self.idleTask = nil
            guard self.wish == .hold(keepPicture: false) else { return }
            // A load into the host waits for its reply or its first frame (a property that only
            // a load can show): ending the host now would fail that request half-way. The hold
            // is looked at again, and this timer started again, when the frame is in.
            if let record = self.host, record.reloads > 0 || record.awaitsFrameAfter != nil { return }
            self.endHost(why: "held for \(Self.text(seconds)) s without anyone seeing it")
        }
    }

    private func cancelIdle() {
        idleTask?.cancel()
        idleTask = nil
        idleSerial += 1
    }

    /// Ends the host while the wallpaper is held: a small picture of the last frame goes into
    /// the layer below, the surfaces are let go, the process is asked to quit (and killed if it
    /// does not). The renderer stays and starts a host again when the wallpaper has to be seen.
    private func endHost(why: String, pictureDimension: Int? = nil, whileHeld: Bool = true) {
        guard !tornDown, let record = host, record.loaded else { return }
        cancelIdle()
        let footprint = ProcessMetrics.usage(pid: Int32(record.hello?.pid ?? 0))?.physicalFootprint ?? hostStats?.footprint ?? 0
        var kept = false
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let surface = lastSurface,
           let image = KeptPicture.make(from: surface, maximumDimension: pictureDimension ?? configuration.keptPictureDimension) {
            pictureLayer.contents = image
            pictureLayer.isHidden = false
            kept = true
        }
        surfaceLayer.isHidden = true
        surfaceLayer.clear()
        CATransaction.commit()
        syncMirrors()
        showsKeptPicture = kept
        lastSurface = nil
        record.ending = true
        host = nil
        if whileHeld { hostEndsWhileHeld += 1 }
        hostStats = nil
        hostUsage = nil
        fps = 0
        log("scene host pid \(record.hello?.pid ?? 0) ended (\(why)); it had a footprint of \(footprint / 1_048_576) MB; "
            + (kept ? "a small picture of the last frame is kept" : "no frame to keep a picture of"))
        let client = record.client
        Task { await client.terminate() }
        updatePictureClock()
    }

    /// Before another scene is faded in over this one: the host ends now and a picture of the
    /// last frame at its full size stays in the layer, so that two scene hosts do not run at once
    /// for the length of the fade. `resume()` starts a host again (the new scene could not be
    /// shown and this one stays). True when a picture is kept; a renderer without a host that
    /// already shows its kept picture says true as well.
    ///
    /// **When this returns, the renderer has no host process, whatever the host was doing**, so
    /// the new scene's host never starts next to it:
    ///
    /// - a host that is being started again (revived after an idle end, or after a fade that
    ///   could not be shown) is waited for and then ended;
    /// - a host that is loading the scene again inside itself (a property or the sound that
    ///   only a load can change) is waited for, up to `transitionReloadWait`: the request that
    ///   loads gets its answer and the picture that stays is one of the new load. When the
    ///   load takes longer, the host is ended first: the request fails, and the picture is the
    ///   last frame from before the load;
    /// - a host that is drawing at a new size (a resize, which also loads inside the host) is
    ///   ended at once; nothing waits for the answer of a resize;
    /// - a renderer that has failed while its host is still there (it stopped drawing) has
    ///   that host ended too, and says false: it has nothing to go on with, and the session
    ///   rebuilds it if it stays.
    public func releaseForTransition() async -> Bool {
        guard !tornDown else { return false }
        if pictureSwitching {
            // Another engine is being started because this one drew nothing: that stops here,
            // so that no host of this renderer starts next to the new scene's.
            log("scene host: another scene is to be faded in while another engine was being tried for a blank picture; that is given up")
            pictureAbandoned = true
            for candidate in Array(candidates.values) { await discard(candidate) }
            if let switching = startTask { await switching.value }
            guard !tornDown else { return false }
        }
        if host == nil, let starting = startTask {
            log("scene host: waiting for the host that is being started before another scene is faded in")
            await starting.value
            guard !tornDown else { return false }
        }
        if let record = host, failureText == nil, record.reloads > 0 || record.awaitsFrameAfter != nil {
            let limit = max(0, configuration.transitionReloadWait)
            log("scene host: another scene is to be faded in while this one is being loaded again inside its host; "
                + "waiting up to \(Self.text(limit)) s for that load, so that the new host does not start next to this one")
            let deadline = ProcessMetrics.monotonicSeconds() + limit
            while !tornDown, failureText == nil, host === record, record.reloads > 0 || record.awaitsFrameAfter != nil,
                  ProcessMetrics.monotonicSeconds() < deadline {
                try? await Task.sleep(nanoseconds: 20_000_000)
            }
            guard !tornDown else { return false }
            if host === record, failureText == nil, record.reloads > 0 || record.awaitsFrameAfter != nil {
                log("scene host: the load did not finish within \(Self.text(limit)) s; the host is ended first, and the request that was loading fails")
            }
        }
        guard let record = host else { return failureText == nil && showsKeptPicture }
        let client = record.client
        endHost(why: "another scene is faded in over this one", pictureDimension: 8192, whileHeld: false)
        if host === record {
            // `endHost` had nothing to end as far as it could tell; the process goes all the same.
            record.ending = true
            host = nil
        }
        // Gone before the next host starts: never two at once.
        _ = await client.terminate()
        return failureText == nil && showsKeptPicture
    }

    public func shedHeldLoad(reason: String) -> Bool {
        guard !tornDown, failureText == nil else { return false }
        guard case .hold(keepPicture: false) = wish else { return false }
        // A load into the host is under way: its request must not be failed half-way by this.
        // The session then unloads the renderer as a whole, which fails the request and says so.
        if let record = host, record.reloads > 0 || record.awaitsFrameAfter != nil { return false }
        if host?.loaded == true { endHost(why: reason) }
        // With no host there is nothing left to shed, and the kept picture must stay.
        return host == nil
    }

    /// Starts a host again after it was ended while held. Runs in the background: the window
    /// shows the kept picture until the first new frame arrives.
    private func revive(cause: String) {
        guard !tornDown, failureText == nil, host == nil, startTask == nil else { return }
        needArose = ProcessMetrics.monotonicSeconds()
        log("starting a scene host again (\(cause))")
        startTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await self.startHost()
            } catch let error as RendererError {
                if error.code != .cancelled { self.fail(error.description) }
            } catch {
                self.fail("\(error)")
            }
            self.startTask = nil
        }
    }

    // MARK: The picture check

    /// True while the time counts for the picture check: the scene plays and its frames reach
    /// the layer, and a look is still to come (the check itself, or the looks at a blank
    /// picture). A hold (paused, covered, locked), a load inside the host, a resize and the
    /// time without a host do not count.
    private var pictureClockShouldRun: Bool {
        guard !tornDown, failureText == nil, !pictureSwitching, !pictureUnreadable, pictureCheck.nextLookTime != nil,
              wish == .play, let record = host, record.loaded, record.firstFrameSeen, !record.paused, record.reloads == 0,
              record.resizes == 0, record.awaitsFrameAfter == nil, lastSurface != nil else { return false }
        return true
    }

    /// Playing time of the check in seconds of the scene's own clock.
    private var picturePlayedNow: Double {
        picturePlayed + (pictureRunningSince.map { (ProcessMetrics.monotonicSeconds() - $0) * pictureRate } ?? 0)
    }

    /// Starts or stops the clock of the picture check as the state says. Called wherever the
    /// state changes (`reconcile`, the end of a host, a failure, a new playback rate) and with
    /// every `stats` line of the host, so that a change nobody reported is noticed within a
    /// second or two.
    ///
    /// The clock counts the scene's time, not the wall clock: a scene that plays at half the
    /// rate has shown half as much of itself (review of increment 5: a scene black for its
    /// first 3.8 s was called blank at rate 0.5, when its own clock stood at 2 s).
    private func updatePictureClock() {
        let rate = max(0.01, appliedRate)
        let runs = pictureClockShouldRun
        if let since = pictureRunningSince, !runs || rate != pictureRate {
            picturePlayed += (ProcessMetrics.monotonicSeconds() - since) * pictureRate
            pictureRunningSince = nil
            pictureTask?.cancel()
            pictureTask = nil
            pictureSerial += 1
        }
        pictureRate = rate
        if runs {
            if pictureRunningSince == nil { pictureRunningSince = ProcessMetrics.monotonicSeconds() }
            schedulePictureLook()
        }
    }

    /// One task that sleeps until the next look is due. Four of them for the check of a
    /// renderer, and one every few seconds while its picture is blank: nothing runs per frame.
    private func schedulePictureLook() {
        guard pictureTask == nil, let due = pictureCheck.nextLookTime else { return }
        pictureSerial += 1
        let serial = pictureSerial
        let wait = max(0.01, (due - picturePlayedNow) / pictureRate)
        pictureTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: Self.nanoseconds(wait))
            guard let self, !Task.isCancelled, self.pictureSerial == serial else { return }
            self.pictureTask = nil
            // The state may have changed without anyone saying so: only a clock that still
            // runs has reached the time of the look.
            if self.pictureClockShouldRun, self.pictureRunningSince != nil, self.picturePlayedNow + 0.005 >= due {
                self.takePictureLook()
            }
            // The next look, or the end of the clock once the picture is ok.
            self.updatePictureClock()
        }
    }

    private func restartPictureCheck() {
        pictureTask?.cancel()
        pictureTask = nil
        pictureSerial += 1
        picturePlayed = 0
        pictureRunningSince = nil
        pictureUnreadable = false
        pictureCheck = PictureCheck(times: configuration.pictureLookTimes, again: configuration.pictureLookAgainEvery)
    }

    /// One look: the lowest and highest value of each colour channel over every pixel of the
    /// frame on display. The frame is the one the layer shows and keeps marked, so the host
    /// does not draw into it meanwhile; it is read under one lock and not kept. A frame with a
    /// picture in it is left after its first rows; a frame of one colour is read to its end.
    private func takePictureLook() {
        guard let surface = lastSurface else { return }
        let started = ProcessMetrics.monotonicSeconds()
        guard let range = SceneSurface.colourRange(surface, stopBeyond: PictureCheck.tolerance) else {
            pictureUnreadable = true
            log("picture check: the frame on display could not be read (not a BGRA surface that can be locked); the picture stays unchecked")
            return
        }
        let before = pictureCheck.verdict
        let uniform = abs(Int(range.highest.red) - Int(range.lowest.red)) <= PictureCheck.tolerance
            && abs(Int(range.highest.green) - Int(range.lowest.green)) <= PictureCheck.tolerance
            && abs(Int(range.highest.blue) - Int(range.lowest.blue)) <= PictureCheck.tolerance
        // A scene that reads sound is not judged blank from looks taken while it hears none.
        // Nor is a scene whose host takes sound and has not yet said whether it reads it (its
        // first `stats` line comes at most two seconds after the start): the look that would
        // make the picture blank waits for that line.
        if before == .unchecked, uniform, sceneReadsAudio, !hearsSound {
            pictureCheck.skipSilentLook(waitingForSound: true)
            log("picture check (\(setup.engine)): one colour at \(Self.text(picturePlayedNow)) s of playing while the scene, which "
                + "reads sound, heard none: the look does not count; the picture stays unchecked until a look with sound")
            return
        }
        let concluding = pictureCheck.looks == pictureCheck.times.count - 1
        if before == .unchecked, uniform, concluding, host?.takes(HostTake.audio) == true, hostStats?.readsAudio == nil {
            pictureCheck.skipSilentLook(waitingForSound: false)
            return
        }
        let verdict = pictureCheck.look(lowest: PicturePoint(red: range.lowest.red, green: range.lowest.green, blue: range.lowest.blue),
                                        highest: PicturePoint(red: range.highest.red, green: range.highest.green, blue: range.highest.blue))
        let microseconds = Int(((ProcessMetrics.monotonicSeconds() - started) * 1_000_000).rounded())
        slowestLookMicroseconds = max(slowestLookMicroseconds, microseconds)
        let read = "\(range.complete ? "every pixel" : "the first rows") of \(IOSurfaceGetWidth(surface))x\(IOSurfaceGetHeight(surface)) "
            + "read in \(microseconds) microseconds"
        if before == .blank {
            // A later look at a blank picture: only a change is worth a line.
            guard verdict == .ok else { return }
            log("picture check (\(setup.engine)): the picture was blank and has something in it at "
                + "\(Self.text(picturePlayedNow)) s of playing (\(read)): the picture is ok")
            pictureIsOk()
            return
        }
        log("picture check (\(setup.engine)): look \(pictureCheck.looks) of \(pictureCheck.times.count) at "
            + "\(Self.text(picturePlayedNow)) s of playing, \(read): "
            + (verdict == .ok ? "more than one colour, the picture is ok"
                : "one colour (\(pictureCheck.colour.map(PictureCheck.text) ?? "?") of 255)" + (verdict == .blank ? ", the picture is blank" : " so far")))
        switch verdict {
        case .unchecked: break
        case .ok: pictureIsOk()
        case .blank: pictureIsBlank()
        }
    }

    /// The scene draws. When another engine drew nothing before this one, that is remembered
    /// for the item, so that the next start begins with this engine.
    ///
    /// The same when the item remembers `blank` for this engine and a look now finds a picture
    /// (a scene that stays black for longer than the check takes, or one that a property change
    /// made draw): what is remembered is corrected, so that nothing untrue is kept.
    private func pictureIsOk() {
        let others = blankFound.filter { $0.setup.engine != setup.engine }
        if configuration.plan.isAutomatic, (pictureDecisionOpen && !others.isEmpty) || rememberedBlank {
            rebuildTried()
            log("the engine \(setup.engine) draws the scene"
                + (others.isEmpty ? "" : "; " + others.map(\.setup.engine).joined(separator: ", ") + " drew nothing")
                + (rememberedBlank ? "; what was remembered about its picture (blank) is corrected" : ""))
            configuration.onOutcome?(SceneEngineOutcome(engine: setup.engine, others: othersToRemember,
                                                        sceneModified: configuration.plan.sceneModified,
                                                        decided: Date().timeIntervalSince1970, picture: PictureVerdict.ok.rawValue))
        }
        rememberedBlank = false
        pictureDecisionOpen = false
    }

    /// Every look found one colour. With a named engine, with a remembered answer and on a
    /// second look after a property changed, that is all: the status says `blank`. Under
    /// `auto`, the first time, it is treated like a weak load: the next engine of the plan that
    /// has not already failed to load this scene is started and looked at.
    private func pictureIsBlank() {
        guard pictureDecisionOpen, let record = host else {
            pictureDecisionOpen = false
            return
        }
        blankFound.append(BlankFinding(setup: record.setup, defects: record.defects, colour: pictureCheck.colour))
        if blankCandidates == nil {
            let failed = Set(settledOthers.filter { $0.code != ErrorCode.sceneIncomplete.rawValue }.map(\.engine))
            blankCandidates = configuration.plan.candidates.filter { $0.engine != record.setup.engine && !failed.contains($0.engine) }
        }
        guard startTask == nil else {
            pictureDecisionOpen = false
            return
        }
        pictureSwitching = true
        pictureAbandoned = false
        startTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.tryOtherEnginesForBlankPicture()
            self.startTask = nil
            self.pictureSwitching = false
            guard !self.tornDown else { return }
            // The host that showed the scene may have been ended meanwhile (a hold); nobody
            // could start one while this ran.
            if self.failureText == nil, self.host == nil {
                switch self.wish {
                case .play: self.revive(cause: "it has to be seen")
                case .hold(keepPicture: true): self.revive(cause: "its pause became visible")
                case .hold(keepPicture: false): break
                }
            }
            self.updatePictureClock()
        }
    }

    /// Starts the engines that are left, one after the other, until one loads the scene: that
    /// one takes the place of the engine that drew nothing, and its frames are looked at in
    /// turn (which leads back here when they are blank too). When none is left, the engine with
    /// the better load report stays.
    private func tryOtherEnginesForBlankPicture() async {
        while !tornDown, failureText == nil, !pictureAbandoned, var list = blankCandidates, !list.isEmpty {
            let next = list.removeFirst()
            blankCandidates = list
            log("the scene loaded with the engine \(setup.engine), but its picture is blank; trying \(next.engine)")
            needArose = ProcessMetrics.monotonicSeconds()
            do {
                let candidate = try await launch(next)
                guard !tornDown, !pictureAbandoned, failureText == nil else {
                    await discard(candidate)
                    break
                }
                await replaceHost(with: candidate, known: nil)
                return
            } catch {
                guard !tornDown, !pictureAbandoned else { break }
                let failure = Self.rendererError(error).failure
                blankFailures.append(SceneEngineAttempt(engine: next.engine, failure: failure))
                log("the scene engine \(next.engine) cannot show this scene: \(failure.message)")
            }
        }
        guard !tornDown else { return }
        if pictureAbandoned || failureText != nil {
            // Given up (another scene takes over, or the renderer failed): nothing is decided
            // and nothing is remembered; the picture of the engine that shows the scene is blank.
            pictureDecisionOpen = false
            rebuildTried()
            return
        }
        await concludeAllBlank()
    }

    /// No engine draws the scene. The one with the better load report stays (`BlankEngine
    /// .best`), the picture stays `blank`, and the item remembers it.
    private func concludeAllBlank() async {
        let ranked = blankFound.map { BlankEngine(engine: $0.setup.engine, defects: $0.defects, colour: $0.colour.map(PictureCheck.text) ?? "") }
        if let best = BlankEngine.best(of: ranked), best.engine != setup.engine,
           let finding = blankFound.first(where: { $0.setup.engine == best.engine }) {
            let known = PictureCheck(known: .blank, colour: finding.colour, times: configuration.pictureLookTimes,
                                     again: configuration.pictureLookAgainEvery)
            if host != nil {
                log("no engine draws the scene; going back to \(best.engine), which has the better load report (\(best.defects.description))")
                needArose = ProcessMetrics.monotonicSeconds()
                do {
                    let candidate = try await launch(finding.setup)
                    guard !tornDown else {
                        await discard(candidate)
                        return
                    }
                    if pictureAbandoned || failureText != nil {
                        await discard(candidate)
                    } else {
                        await replaceHost(with: candidate, known: known)
                    }
                } catch {
                    guard !tornDown else { return }
                    // It drew nothing a moment ago and cannot be started now: the engine that
                    // shows the scene stays.
                    log("the scene engine \(best.engine) could not be started again (\(Self.rendererError(error).description)); \(setup.engine) stays")
                }
            } else {
                // No host runs (ended while held): the next one is of that engine.
                setup = finding.setup
                pictureCheck = known
            }
        }
        guard !tornDown else { return }
        pictureDecisionOpen = false
        rebuildTried()
        guard !pictureAbandoned, failureText == nil else { return }
        log("the picture is blank with every engine that loads the scene; \(setup.engine) stays")
        // Something to remember only when another engine was really tried.
        if !othersToRemember.isEmpty {
            configuration.onOutcome?(SceneEngineOutcome(engine: setup.engine, others: othersToRemember,
                                                        sceneModified: configuration.plan.sceneModified,
                                                        decided: Date().timeIntervalSince1970, picture: PictureVerdict.blank.rawValue))
            rememberedBlank = true
        }
    }

    /// A started host of another engine takes the place of the one that shows the scene: its
    /// first frame goes into the layer at once, over the old one, and then the old host is
    /// ended. `known` is what is already known about the new engine's picture; nil: it is
    /// looked at from its first frame.
    private func replaceHost(with candidate: Host, known: PictureCheck?) async {
        let old = host
        if let old {
            old.ending = true
            host = nil
        }
        setup = candidate.setup
        restartPictureCheck()
        if let known { pictureCheck = known }
        rebuildTried()
        adopt(candidate)
        if let old { _ = await old.client.terminate() }
    }

    /// A picture that was blank is looked at again after a property changed: a value may be
    /// what it was missing. Nothing is switched for it (the engines were already compared, or
    /// one was named).
    private func lookAgainIfBlank() {
        guard !tornDown, !pictureSwitching, pictureCheck.verdict == .blank else { return }
        pictureDecisionOpen = false
        restartPictureCheck()
        updatePictureClock()
    }

    /// What the status says in words about a blank picture, or about frames that cannot be
    /// looked at.
    private var pictureNotes: [String] {
        if pictureUnreadable, pictureCheck.verdict == .unchecked {
            return ["\(PictureCheck.unreadableNote) (engine \(setup.engine): not a BGRA surface that can be locked)"]
        }
        if pictureCheck.verdict == .unchecked, pictureCheck.waitsForSound {
            return ["\(Self.waitsForSoundNote): every look so far found one colour while it heard none "
                + "(\(pictureCheck.silentLooks) look(s) put off; sound to its host: \(audioFeed.effective.enabled ? "on" : "off"))"]
        }
        guard pictureCheck.verdict == .blank else { return [] }
        var text = "the scene loaded, but the engine \(setup.engine) \(PictureCheck.blankNoteMark): every pixel of its frames was one colour ("
            + (pictureCheck.colour.map(PictureCheck.text) ?? "not read") + " of 255) during \(Self.text(pictureCheck.duration)) s of playing"
        if pictureSwitching {
            text += "; another engine is being tried"
        } else if !configuration.plan.isAutomatic {
            text += "; this engine was asked for by name, so no other one is tried (another engine may draw the scene)"
        } else if tried.contains(where: { $0.code == ErrorCode.sceneBlank.rawValue }) {
            text += "; no other engine draws it either"
        }
        return [text]
    }

    // MARK: Properties, sound, pointer, size

    /// `{"name": {..., "value": v}}` (what `PropertySet.payload` makes) as name and value pairs.
    /// A property without a value (a heading) has nothing to hand over.
    static func values(from payload: PropertyPayload) -> [String: JSONValue] {
        guard let parsed = JSONValue.parse(payload.json), let fields = parsed.objectValue else { return [:] }
        var values: [String: JSONValue] = [:]
        for (name, entry) in fields {
            let value = entry["value"]
            if !value.isNull { values[name] = value }
        }
        return values
    }

    /// Hands changed values to the running scene. When the engine says it took them but cannot
    /// show them in a running scene, the scene is loaded again in the same host, with the scene
    /// clock kept, and a note in the status says so. With no host (ended while held) the values
    /// are kept for the next start.
    public func applyProperties(changed: PropertyPayload, all: PropertyPayload) async throws {
        guard !tornDown else { throw RendererError("the wallpaper is gone") }
        if let failureText { throw RendererError("the scene renderer has failed (\(failureText))") }
        if let startTask { await startTask.value }
        let changedValues = Self.values(from: changed)
        let allValues = Self.values(from: all)
        guard let record = host, record.loaded else {
            if let failureText { throw RendererError("the scene renderer has failed (\(failureText))") }
            properties = allValues
            return
        }
        guard !changedValues.isEmpty else {
            properties = allValues
            return
        }
        let reload: [String]
        do {
            reload = try await record.client.setProperties(changedValues)
        } catch SceneHostClientError.requestFailed(let text) {
            throw RendererError("the scene did not take the values: \(text)", code: .invalidProperty)
        } catch {
            throw RendererError("the scene host did not take the values: \(Self.rendererError(error).description)")
        }
        let previous = properties
        properties = allValues
        // A picture that was blank is looked at again: a value may be what it was missing.
        lookAgainIfBlank()
        guard !reload.isEmpty else { return }
        let names = reload.map { "\"\($0)\"" }.joined(separator: ", ")
        do {
            try await loadAgain(record)
        } catch {
            // The request is refused as a whole and the session keeps the values it had, so the
            // next host must load those too.
            properties = previous
            throw error
        }
        setChangeNote("the scene was loaded again to apply \(names): the engine reads "
            + (reload.count == 1 ? "this property" : "these properties") + " only while it loads a scene")
    }

    /// Loads the scene again in the same host with the values in force and the clock kept.
    private func loadAgain(_ record: Host) async throws {
        guard let size = record.size else { throw RendererError("the scene host is not ready") }
        // From here until the first frame of this load nothing else is sent to the host
        // (`reconcile`) and the host is not ended for idleness.
        record.reloads += 1
        record.loadSerial += 1
        // The clock of the picture check stands from here until the first frame of this load.
        updatePictureClock()
        // Taken before the request, not after its reply: whatever order the reply and the first
        // frame of the new load reach this thread in, a frame of another generation is new.
        let generationBefore = lastGeneration
        do {
            let loaded: LoadedEvent
            do {
                loaded = try await record.client.load(loadParameters(record, size: size))
            } catch {
                record.reloads -= 1
                throw error
            }
            record.reloads -= 1
            guard host === record, !tornDown else { return }
            take(loaded)
            // The scene was replaced by a new load of it before its picture was decided: the
            // looks count from the first frame of this load (what a scene does when it starts
            // may run again).
            if pictureCheck.verdict == .unchecked { restartPictureCheck() }
            // A load leaves the host running, whatever it was told before. It is told again when
            // the first frame of this load is in the layer.
            record.paused = false
            record.playingSince = ProcessMetrics.monotonicSeconds()
            if lastGeneration == generationBefore {
                record.awaitsFrameAfter = generationBefore
                expectFrameAfterLoad(record)
            } else {
                // The first frame of this load is in the layer already.
                record.awaitsFrameAfter = nil
                reconcile()
            }
        } catch {
            let problem = Self.rendererError(error)
            // A load that failed leaves the host with no scene.
            if host === record { fail("loading the scene again failed: \(problem.description)") }
            throw RendererError("loading the scene again failed: \(problem.description)", code: problem.code)
        }
    }

    /// The host answered a load and draws again, so a frame of the new load must follow. If none
    /// does within `firstFrameTimeout`, the renderer fails (and is rebuilt by the session) instead
    /// of waiting for ever with every later pause and resume held back.
    private func expectFrameAfterLoad(_ record: Host) {
        record.frameWaitSerial += 1
        let serial = record.frameWaitSerial
        let limit = configuration.firstFrameTimeout
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: Self.nanoseconds(max(0.05, limit)))
            guard let self, !self.tornDown, self.failureText == nil, self.host === record,
                  record.frameWaitSerial == serial, record.reloads == 0, record.awaitsFrameAfter != nil else { return }
            self.fail("the scene was loaded again, but no frame of it arrived within \(Self.text(limit)) s")
        }
    }

    private func setChangeNote(_ note: String) {
        changeNotes.removeAll { $0 == note }
        changeNotes.append(note)
        if changeNotes.count > 4 { changeNotes.removeFirst(changeNotes.count - 4) }
        log(note)
    }

    /// The scene's own sound. A host with the `setMuted` request changes it while the scene runs.
    /// One without it (or an engine that cannot) refuses, and the scene is then loaded again in
    /// the same host with the new value and the clock kept; the outcome says so.
    public func setMuted(_ muted: Bool) async throws -> MuteOutcome {
        guard !tornDown else { throw RendererError("the wallpaper is gone") }
        if let failureText { throw RendererError("the scene renderer has failed (\(failureText))") }
        if let startTask { await startTask.value }
        guard let record = host, record.loaded else {
            // No host, so nothing sounds; the next start loads with the new value.
            self.muted = muted
            return .live
        }
        do {
            try await record.client.setMuted(muted)
            self.muted = muted
            return .live
        } catch SceneHostClientError.requestFailed(let text) {
            let before = self.muted
            self.muted = muted
            do {
                try await loadAgain(record)
            } catch {
                self.muted = before
                throw error
            }
            let note = "the sound was switched \(muted ? "off" : "on") by loading the scene again: the scene host cannot "
                + "change it while the scene runs (\(text))"
            setChangeNote(note)
            return .reloaded(note)
        } catch {
            throw RendererError("the scene host did not change the sound: \(Self.rendererError(error).description)")
        }
    }

    public var wantsPointer: Bool { true }

    /// The cursor as a position between 0 and 1 from the top left of the picture, with the
    /// button that is down between a press and its release (`pointerButton`).
    public func pointerMoved(to point: CGPoint) {
        guard !tornDown, let record = host, record.loaded, !record.paused, point != lastPointer else { return }
        lastPointer = point
        guard let place = picturePlace(of: point, in: record, clamped: buttonsDown != 0) else { return }
        pointerEvents += 1
        record.client.pointer(x: place.x, y: place.y, buttons: record.takes(HostTake.buttons) ? buttonsDown : 0)
    }

    /// Where a point of the display is in the picture, 0 to 1 from its top left: the picture
    /// need not fill the display (`fit`, `center`) and may be mirrored by the layer. A point over
    /// the bars is not over the scene (nil), unless `clamped`: then it is the nearest place of
    /// the picture (a button that went down over the scene is followed wherever it goes).
    private func picturePlace(of point: CGPoint, in record: Host, clamped: Bool) -> (x: Double, y: Double)? {
        guard target.pointWidth > 0, target.pointHeight > 0 else { return nil }
        let rect = contentRect(in: CGSize(width: target.pointWidth, height: target.pointHeight))
        guard rect.width > 0, rect.height > 0 else { return nil }
        var point = point
        if clamped {
            point.x = min(max(point.x, rect.minX), rect.maxX - 0.001)
            point.y = min(max(point.y, rect.minY), rect.maxY - 0.001)
        }
        let mirrored = options.flip && !record.takes(HostTake.flip)
        guard let place = ScalingGeometry.position(of: point, in: rect, flip: mirrored) else { return nil }
        return (min(1, max(0, Double(place.x))), min(1, max(0, Double(place.y))))
    }

    /// A scene takes clicks when its host lists `buttons` (known from the first load on, and
    /// kept while the host is ended during a hold).
    public var takesClicks: Bool {
        (host?.hello?.takes ?? lastTakes).contains(HostTake.buttons)
    }

    /// The left mouse button, as `buttons` in `pointer` at the place of the pointer, through the
    /// same scaling and mirror geometry as the pointer's position. A press reaches only a host
    /// that lists `buttons`, has its scene loaded and plays, and only over the picture.
    ///
    /// Its release or cancellation is true, and a release is counted as a click, only when it
    /// is sent to the host that took the press, with the scene still loaded as it was then. A
    /// host that was ended, started again or loaded the scene again meanwhile has no button
    /// down: it is told so all the same when it can be (harmless), and the answer is false.
    public func pointerButton(_ phase: PointerButtonPhase, at point: CGPoint) -> Bool {
        guard !tornDown else { return false }
        switch phase {
        case .down:
            guard buttonsDown == 0, failureText == nil, let record = host, record.loaded, record.firstFrameSeen, !record.paused,
                  record.reloads == 0, record.takes(HostTake.buttons),
                  let place = picturePlace(of: point, in: record, clamped: false) else { return false }
            buttonsDown = 1
            pressTaker = (record.id, record.loadSerial)
            lastPointer = point
            record.client.pointer(x: place.x, y: place.y, buttons: buttonsDown)
            return true
        case .up, .cancel:
            guard buttonsDown != 0 else { return false }
            buttonsDown = 0
            let taker = pressTaker
            pressTaker = nil
            guard failureText == nil, let record = host, record.loaded, record.takes(HostTake.buttons),
                  let place = picturePlace(of: point, in: record, clamped: true) else { return false }
            lastPointer = point
            record.client.pointer(x: place.x, y: place.y, buttons: 0)
            guard let taker, taker.host == record.id, taker.load == record.loadSerial else { return false }
            if phase == .up { clickEvents += 1 }
            return true
        }
    }

    // MARK: Wallpaper Engine's per-wallpaper options

    /// Puts the options of increment 6 that a host takes into what it is sent. A filter whose
    /// colour table is not in the assets folder is sent as none (a host refuses the whole load
    /// for it), and the status says so.
    private static func putEngineOptions(_ options: PlaybackOptions, into host: inout SceneOptions, for record: Host,
                                         names: [String] = PlaybackOptions.engineNames) {
        for name in names where record.takes(name) {
            switch name {
            case "color": host.color = options.color
            case "brightness": host.brightness = options.brightness
            case "contrast": host.contrast = options.contrast
            case "saturation": host.saturation = options.saturation
            case "hue": host.hue = options.hue
            case "filter": host.filter = filterUsable(options.filter, record) ? options.filter : ""
            case "filterStrength": host.filterStrength = options.filterStrength
            case "parallax": host.parallax = options.parallax
            default: break
            }
        }
    }

    private static func filterUsable(_ name: String, _ record: Host) -> Bool {
        guard !name.isEmpty else { return true }
        return FileManager.default.fileExists(atPath: ColourTable.folder(assets: record.setup.assets).appendingPathComponent(name + ".tex").path)
    }

    /// The colour settings for a host that does not take them: Core Image filters on the view
    /// that holds the scene (the image filter is the host's alone).
    public var contentFilters: [CIFilter] {
        let takes = host?.hello?.takes ?? lastTakes
        guard !takes.contains(HostTake.color), !tornDown else { return [] }
        return ColourPass.filters(for: options, table: nil)
    }

    public func setContentFiltersHandler(_ handler: @escaping @MainActor () -> Void) {
        filtersHandler = handler
    }

    // MARK: Audio response

    /// How the note begins that says a scene that reads sound waits for sound before its
    /// picture is judged.
    public static let waitsForSoundNote = "the scene reads sound and its picture is not judged until it hears some"

    /// True while the engine that shows the scene reads the audio spectrum (the host's mark).
    public var readsAudio: Bool { !tornDown && sceneReadsAudio }

    public func setAudioChangeHandler(_ handler: @escaping @MainActor () -> Void) {
        audioChangeHandler = handler
    }

    private func setSceneReadsAudio(_ reads: Bool) {
        guard reads != sceneReadsAudio else { return }
        sceneReadsAudio = reads
        log(reads ? "the scene reads the audio spectrum (its host says so)" : "the scene does not read the audio spectrum")
        // A picture found blank before the mark arrived was judged from silent looks: it is
        // looked at again, now under the rule for scenes that read sound.
        if reads, pictureCheck.verdict == .blank, !pictureSwitching, lastHeardAt == nil {
            pictureDecisionOpen = configuration.plan.isAutomatic && !rememberedBlank
            restartPictureCheck()
            updatePictureClock()
        }
        audioChangeHandler?()
    }

    /// The agent's ring and whether sound is handed on: every host that takes `audio` is told
    /// at once (and every host that starts later, before its load).
    public func setAudioFeed(_ feed: AudioFeed) {
        guard !tornDown, feed != audioFeed else { return }
        audioFeed = feed
        if !feed.effective.enabled { lastHeardAt = nil }
        for record in [host].compactMap({ $0 }) + Array(candidates.values) where record.takes(HostTake.audio) && !record.ending {
            postAudio(to: record)
        }
    }

    /// The `audio` request for a host that is being started: awaited, so the load after it
    /// finds the ring. A refusal is no reason to give up the scene: it is noted and the scene
    /// plays in silence.
    private func sendAudio(to record: Host) async {
        let feed = audioFeed.effective
        guard record.audioSent != feed else { return }
        record.audioSent = feed
        do {
            try await record.client.setAudio(ring: feed.ring, enabled: feed.enabled)
            record.audioRefusal = nil
        } catch {
            record.audioRefusal = Self.audioRefusalText(error)
            log("scene host refused the audio ring \(feed.ring ?? "none"): \(record.audioRefusal ?? "")")
        }
    }

    /// The same for a running host: queued in order with the other requests, nothing waits.
    private func postAudio(to record: Host) {
        let feed = audioFeed.effective
        guard record.audioSent != feed else { return }
        record.audioSent = feed
        let id = record.id
        record.client.post(.audio(ring: feed.ring, enabled: feed.enabled)) { [weak self] result in
            let refusal: String?
            switch result {
            case .success(let outcome): refusal = outcome.reply.ok ? nil : (outcome.reply.error ?? "the request failed")
            case .failure(let error): refusal = "\(error)"
            }
            Task { @MainActor in
                guard let self, let record = self.host?.id == id ? self.host : self.candidates[id] else { return }
                record.audioRefusal = refusal
                if let refusal { self.log("scene host refused the audio ring \(feed.ring ?? "none"): \(refusal)") }
            }
        }
        log("scene host: sound " + (feed.enabled ? "handed on from \(feed.ring ?? "")" : "off (silence)"))
    }

    private static func audioRefusalText(_ error: Error) -> String {
        if case SceneHostClientError.requestFailed(let text) = error { return text }
        return "\(error)"
    }

    /// True while the scene reads sound, sound is handed on, and its engine heard some lately.
    private var hearsSound: Bool {
        guard sceneReadsAudio, audioFeed.effective.enabled, let lastHeardAt else { return false }
        return ProcessMetrics.monotonicSeconds() - lastHeardAt < Self.heardFor
    }

    // MARK: Playback options

    /// Where the frame is in a display of `bounds` (points): the rectangle of the scaling mode
    /// the layers are in. The whole display when the host places the scene itself, when the
    /// engine named no scene size, and for `fill` and `stretch`.
    private func contentRect(in bounds: CGSize) -> CGRect {
        let whole = CGRect(origin: .zero, size: bounds)
        if lastTakes.contains(HostTake.scaling) { return whole }
        guard let sceneSize, layoutMode == .fit || layoutMode == .center || layoutMode == .free else { return whole }
        return ScalingGeometry.contentRect(mode: layoutMode, content: CGSize(width: sceneSize.width, height: sceneSize.height),
                                           bounds: bounds, pixelsPerPoint: target.scale, placement: options.placement)
    }

    /// Puts the colour of the bars, the mirror and the rectangle of the frame into the layers.
    private func applyLayerOptions() {
        let hostFlips = lastTakes.contains(HostTake.flip)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        container.backgroundColor = options.backgroundColour
        container.sublayerTransform = options.flip && !hostFlips ? CATransform3DMakeScale(-1, 1, 1) : CATransform3DIdentity
        container.placement = { [weak self] bounds in
            MainActor.assumeIsolated { self?.contentRect(in: bounds.size) ?? bounds }
        }
        container.setNeedsLayout()
        container.layoutIfNeeded()
        CATransaction.commit()
        syncMirrors()
    }

    public var optionSupport: OptionSupport {
        let takes = host?.hello?.takes ?? lastTakes
        let hostPlaces = takes.contains(HostTake.scaling)
        let placing: OptionReach = hostPlaces ? .live : (sceneSize == nil ? .none : .reload)
        var support = OptionSupport(volume: takes.contains(HostTake.setVolume) ? .live : .none,
                                    rate: takes.contains(HostTake.setRate) ? .live : .none,
                                    scaling: placing,
                                    background: placing == .none ? .none : .live,
                                    flip: .live,
                                    fps: takes.contains(HostTake.fps) ? .live : .reload)
        // The colour settings: the host's own pass, or the agent's filters on the layer. The
        // image filter and parallax only where the host takes them (the engine reloads the
        // scene itself when its pass is switched on or off: still live for the agent).
        support.setColour(.live)
        support.filter = takes.contains(HostTake.filter) ? .live : .none
        support.filterStrength = takes.contains(HostTake.filterStrength) ? .live : .none
        support.parallax = takes.contains(HostTake.parallax) ? .live : .none
        // Round 2 of 1.0.0. `audio`: a host that takes sound is told at once. Placing: only
        // where the agent's layers place the frame, and there `position` only for `fit` (in
        // `fill` the host crops the scene evenly itself) and `panX`, `panY`, `zoom` for `free`.
        support.audio = takes.contains(HostTake.audio) ? .live : .none
        if !hostPlaces, sceneSize != nil {
            support.setPlacement(mode: options.scalingMode == .fill ? .stretch : options.scalingMode)
        }
        return support
    }

    /// Applies changed options. What the host takes goes to the host while the scene runs;
    /// scaling, the bars and the mirror are done in the layers for a host that does not take
    /// them (a scaling mode that needs frames of another shape loads the scene again inside the
    /// host, at that size, with the clock kept). With no host (ended while held) the values are
    /// kept for the next start.
    public func setOptions(_ new: PlaybackOptions, changed: [String]) async throws -> OptionOutcome {
        guard !tornDown else { throw RendererError("the wallpaper is gone") }
        if let failureText { throw RendererError("the scene renderer has failed (\(failureText))") }
        if let startTask { await startTask.value }
        if let failureText { throw RendererError("the scene renderer has failed (\(failureText))") }
        guard let record = host, record.loaded else {
            options = new
            applyLayerOptions()
            filtersHandler?()
            return OptionOutcome()
        }
        // The one value an engine can refuse is looked at before anything is sent.
        if changed.contains("rate"), record.takes(HostTake.setRate) {
            let minimum = record.hello?.minimumRate, maximum = record.hello?.maximumRate
            if (minimum.map { new.rate < $0 } ?? false) || (maximum.map { new.rate > $0 } ?? false) {
                throw RendererError("the scene engine \(setup.engine) plays at \(Self.plain(minimum ?? PlaybackOptions.rateRange.lowerBound)) to "
                    + "\(Self.plain(maximum ?? PlaybackOptions.rateRange.upperBound)) times the normal rate, not at \(Self.plain(new.rate))",
                    code: .invalidProperty)
            }
        }
        do {
            if changed.contains("rate"), record.takes(HostTake.setRate) {
                try await record.client.setRate(new.rate)
                appliedRate = new.rate
                // The picture check counts the scene's own time.
                updatePictureClock()
            }
            if changed.contains("volume"), record.takes(HostTake.setVolume) { try await record.client.setVolume(new.volume) }
            var forHost = SceneOptions()
            if record.takes(HostTake.scaling), changed.contains("scaling") || changed.contains("background") {
                forHost.scaling = Self.hostScaling(new)
                forHost.background = new.background
            }
            if record.takes(HostTake.flip), changed.contains("flip") { forHost.flip = new.flip }
            // Wallpaper Engine's options: what the host takes, of what changed. A colour table
            // the host cannot find is refused here with the reason, before anything is sent.
            if changed.contains("filter"), record.takes(HostTake.filter), !Self.filterUsable(new.filter, record) {
                throw RendererError("option \"filter\": the colour table \(new.filter) is not in "
                    + "\(ColourTable.folder(assets: record.setup.assets).path)", code: .invalidProperty)
            }
            Self.putEngineOptions(new, into: &forHost, for: record, names: PlaybackOptions.engineNames.filter(changed.contains))
            if !forHost.isEmpty { try await record.client.setOptions(forHost) }
        } catch SceneHostClientError.requestFailed(let text) {
            throw RendererError("the scene host did not take the options: \(text)", code: .invalidProperty)
        } catch {
            throw RendererError("the scene host did not take the options: \(Self.rendererError(error).description)")
        }
        guard host === record, !tornDown else { return OptionOutcome() }
        let sizeBefore = record.size
        options = new
        applyLayerOptions()
        if !record.takes(HostTake.color), changed.contains(where: { ["color", "brightness", "contrast", "saturation", "hue"].contains($0) }) {
            filtersHandler?()
        }
        // The frame rate, and frames of another shape for another scaling mode.
        reconcile()
        var notes: [String] = []
        if let before = sizeBefore, let after = record.size, record.resizes > 0,
           before.width != after.width || before.height != after.height || before.fps != after.fps {
            var reasons: [String] = []
            if before.width != after.width || before.height != after.height {
                reasons.append("scaling \"\(new.scaling)\" needs frames of \(after.width)x\(after.height) (the host draws the scene "
                    + "\(new.scalingMode == .fill ? "covering the display" : "whole, at its own shape"), and the agent places them)")
            }
            if before.fps != after.fps { reasons.append("this host takes a new frame rate only with a load") }
            let note = "the scene was loaded again inside its host, with its clock kept: " + reasons.joined(separator: "; ")
            setChangeNote(note)
            notes.append(note)
        }
        return OptionOutcome(notes: notes)
    }

    public func targetChanged(_ target: RenderTarget) {
        guard !tornDown, target != self.target else { return }
        self.target = target
        // A renderer that was given no options of its own draws at the target's frame rate.
        if configuration.options == nil { options.fps = target.frameRate }
        // A host that is being started takes the new size when it is ready; one that was ended,
        // at its next start.
        reconcile()
    }

    private func resize(_ record: Host, to size: RenderSize) {
        record.size = size
        record.resizes += 1
        record.loadSerial += 1
        let client = record.client
        log("scene host: resizing to \(size.width)x\(size.height), \(Self.text(size.fps)) fps")
        Task { @MainActor [weak self] in
            do {
                let loaded: LoadedEvent
                do {
                    loaded = try await client.resize(width: size.width, height: size.height, fps: size.fps, scale: size.scale)
                } catch {
                    record.resizes -= 1
                    throw error
                }
                record.resizes -= 1
                record.playingSince = ProcessMetrics.monotonicSeconds()
                guard let self, self.host === record else { return }
                self.take(loaded)
                self.updatePictureClock()
            } catch {
                guard let self, self.host === record, !record.ending else { return }
                // A resize that failed leaves the host with no scene.
                self.fail("the scene could not be resized to \(size.width)x\(size.height): \(Self.rendererError(error).description)")
            }
        }
    }

    // MARK: Status

    private func currentHostCPU() -> Double? {
        guard let pid = host?.hello?.pid else { return nil }
        return ProcessMetrics.usage(pid: Int32(pid))?.cpuSeconds
    }

    private var heldUsage: HeldUsage? {
        guard !tornDown, let heldSince else { return nil }
        var cpu: Double?
        if let start = heldCPUStart, let now = currentHostCPU() { cpu = max(0, now - start) }
        return HeldUsage(seconds: Date().timeIntervalSince(heldSince), cpuSeconds: cpu, keepsPicture: keepsPicture)
    }

    public var status: RendererStatus {
        let now = ProcessMetrics.monotonicSeconds()
        let record = host
        let pid = Int32(record?.hello?.pid ?? 0)
        var processes: [RendererProcess] = []
        if let record, pid > 0 {
            processes.append(RendererProcess(role: "scene-host", pid: pid,
                                             footprintBytes: hostUsage?.physicalFootprint ?? hostStats?.footprint ?? 0,
                                             cpuSeconds: hostUsage?.cpuSeconds ?? 0,
                                             ageSeconds: Date().timeIntervalSince(record.started), attribution: "child"))
        }
        let state: String
        if let record {
            state = !(record.loaded && record.firstFrameSeen) ? "starting" : (record.paused ? "paused" : "running")
        } else {
            state = startTask != nil ? "starting" : "ended"
        }
        let size = record?.size
        var scene = SceneStatus(
            engine: setup.engine, engineVersion: engineVersion, hostPid: pid, frames: frames,
            // No frame for a second and a half: nothing is being shown now.
            fps: now - lastFrameAt > 1.5 ? 0 : (fps * 100).rounded() / 100,
            gpuMs: (gpuMs * 1000).rounded() / 1000,
            footprintBytes: processes.first?.footprintBytes ?? 0, issues: issues, unresolved: unresolved,
            host: state, width: size?.width ?? target.pixelWidth, height: size?.height ?? target.pixelHeight,
            frameRate: Int(size?.fps ?? Double(target.frameRate)), sceneTime: (lastSceneTime * 1000).rounded() / 1000,
            hostStarts: hostStarts, hostEndsWhileHeld: hostEndsWhileHeld, idleSeconds: setup.idleSeconds,
            lastStartSeconds: lastStartSeconds.map { ($0 * 1000).rounded() / 1000 }, showsKeptPicture: showsKeptPicture,
            diagnostics: diagnostics, drawableObjects: drawableObjects, layersBuilt: layersBuilt,
            pointerEvents: pointerEvents, skippedFrames: hostStats?.skipped ?? 0,
            droppedFrames: record.map { $0.client.statistics.framesDroppedLate + $0.client.statistics.framesDroppedStale } ?? 0,
            itemKey: setup.itemKey, poolReliefs: poolReliefs)
        scene.requested = configuration.plan.request
        scene.tried = tried
        scene.choice = choice
        scene.unchangedTicks = record?.unchanged ?? 0
        scene.still = record?.still ?? false
        scene.hostTakes = record?.hello?.takes ?? lastTakes
        scene.sceneWidth = sceneSize?.width
        scene.sceneHeight = sceneSize?.height
        scene.scalingBy = (record?.hello?.takes ?? lastTakes).contains(HostTake.scaling) ? "host" : (sceneSize == nil ? "none" : "layer")
        scene.sceneScale = target.sceneScale
        if let asked = target.quality {
            let takes = record?.hello?.takes ?? lastTakes
            // What the load carried is what the engine answered about; a rule that changed
            // since loads the scene again (the session does that).
            scene.quality = SceneQualityStatus.make(takes: takes.contains(SceneQualityCarrier.take), asked: loadedQuality ?? asked,
                                                    diagnostics: qualityLines, sceneScale: target.sceneScale)
        }
        scene.minimumRate = record?.hello?.minimumRate ?? lastRateRange.minimum
        scene.maximumRate = record?.hello?.maximumRate ?? lastRateRange.maximum
        scene.rate = appliedRate
        scene.clickEvents = clickEvents
        scene.takesClicks = takesClicks
        scene.picture = pictureCheck.verdict.rawValue
        scene.pictureLooks = pictureCheck.looks
        scene.pictureColour = pictureCheck.verdict == .blank ? pictureCheck.colour.map(PictureCheck.text) : nil
        // Sound: what the host says, and what it was told.
        let takesAudio = (record?.hello?.takes ?? lastTakes).contains(HostTake.audio)
        if takesAudio || sceneReadsAudio {
            scene.readsAudio = sceneReadsAudio
            scene.audioFrames = hostStats?.audioFrames
            scene.audioPeak = hostStats?.audioPeak.map { ($0 * 1000).rounded() / 1000 }
            scene.hearsSound = hearsSound
        }
        if !takesAudio {
            scene.audioFeed = record == nil ? nil : "not-taken"
        } else if let refusal = record?.audioRefusal {
            scene.audioFeed = "refused: \(refusal)"
        } else if let sent = record?.audioSent {
            scene.audioFeed = sent.enabled ? "sound" : "silence"
        }
        scene.pictureWaitsForSound = pictureCheck.verdict == .unchecked && pictureCheck.waitsForSound ? true : nil
        scene.pictureHeld = holdsPicture ? true : nil
        return RendererStatus(kind: kind, health: failureText == nil ? "ok" : "failed", failure: failureText,
                              notes: notes + pictureNotes + changeNotes, processes: processes, held: heldUsage, scene: scene)
    }

    /// Fresh figures of the host process (one `proc_pid_rusage` call; never waits).
    public func refreshStatus(limit: TimeInterval) async {
        guard !tornDown, let pid = host?.hello?.pid else {
            hostUsage = nil
            return
        }
        hostUsage = ProcessMetrics.usage(pid: Int32(pid))
    }

    // MARK: End

    public func teardown() {
        guard !tornDown else { return }
        tornDown = true
        cancelIdle()
        pictureTask?.cancel()
        pictureTask = nil
        pictureRunningSince = nil
        startTask?.cancel()
        startTask = nil
        for candidate in candidates.values {
            candidate.ending = true
            candidate.pendingFrame = nil
            if let waiter = candidate.frameWaiter {
                candidate.frameWaiter = nil
                waiter.resume(returning: false)
            }
            // `launch` ends its own host when it sees the renderer torn down; one that waits
            // for a comparison is ended here.
            let client = candidate.client
            Task { await client.terminate() }
        }
        candidates.removeAll()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        surfaceLayer.clear()
        pictureLayer.contents = nil
        container.removeFromSuperlayer()
        for mirror in mirrors {
            surfaceLayer.removeReplica(mirror.surface)
            mirror.picture.contents = nil
            mirror.container.removeFromSuperlayer()
        }
        mirrors = []
        CATransaction.commit()
        lastSurface = nil
        if let record = host {
            record.ending = true
            host = nil
            let client = record.client
            // Asks the host to quit and kills it if it stays; it also ends by itself when the
            // agent goes away, because its input closes. When the agent is ending this task may
            // never run: `endAllHosts` is for that.
            Task { await client.terminate() }
        }
    }

    private func log(_ message: String) {
        configuration.log?("scene \(setup.itemKey): \(message)")
    }

    private static func text(_ number: Double) -> String {
        guard number.isFinite, abs(number) < 1e15 else { return "\(number)" }
        return number == number.rounded() ? String(Int(number)) : String(format: "%.2f", number)
    }

    /// A number as people write it: 2, 0.5, 0.25.
    private static func plain(_ number: Double) -> String {
        ControlValue.number(number).displayText
    }

    /// Seconds as nanoseconds for `Task.sleep`, for any number: nothing below zero, nothing above
    /// a day (a larger value would not fit the conversion and end the process), and zero for
    /// what is not a number.
    static func nanoseconds(_ seconds: TimeInterval) -> UInt64 {
        guard !seconds.isNaN, seconds > 0 else { return 0 }
        return UInt64(min(seconds, SceneEngines.maximumIdleSeconds) * 1_000_000_000)
    }
}

/// The layer a scene renderer hands to the window. Its two sublayers (the kept picture and the
/// live frames) get the rectangle `placement` names for the layer's bounds: all of it by default,
/// the rectangle of the scaling mode otherwise. What they do not cover shows the layer's
/// background colour (the bars), and what sticks out is cropped.
final class SceneContainerLayer: CALayer {
    var placement: (@Sendable (CGRect) -> CGRect)?

    override func layoutSublayers() {
        super.layoutSublayers()
        let rect = placement?(bounds) ?? bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for layer in sublayers ?? [] where layer.frame != rect { layer.frame = rect }
        CATransaction.commit()
    }
}

/// The small picture of the last frame that stays in the window while no host runs.
enum KeptPicture {
    /// Scales a frame (32-bit BGRA, row 0 on top) down so that its longer side is at most
    /// `maximumDimension` pixels and returns it as an image of its own, independent of the
    /// surface. At 1280 pixels that is about 4 MB instead of the 17 MB of a 2560x1664 frame, or
    /// the 51 MB of the host's pool.
    static func make(from surface: IOSurfaceRef, maximumDimension: Int) -> CGImage? {
        let width = IOSurfaceGetWidth(surface), height = IOSurfaceGetHeight(surface)
        guard width > 0, height > 0, maximumDimension > 0,
              IOSurfaceGetPixelFormat(surface) == SceneSurface.pixelFormat,
              IOSurfaceLock(surface, .readOnly, nil) == KERN_SUCCESS else { return nil }
        defer { IOSurfaceUnlock(surface, .readOnly, nil) }
        let scale = min(1, Double(maximumDimension) / Double(max(width, height)))
        let smallWidth = max(1, Int((Double(width) * scale).rounded())), smallHeight = max(1, Int((Double(height) * scale).rounded()))
        let rowBytes = smallWidth * 4
        let count = rowBytes * smallHeight
        guard let pixels = malloc(count) else { return nil }
        var source = vImage_Buffer(data: IOSurfaceGetBaseAddress(surface), height: vImagePixelCount(height),
                                   width: vImagePixelCount(width), rowBytes: IOSurfaceGetBytesPerRow(surface))
        var destination = vImage_Buffer(data: pixels, height: vImagePixelCount(smallHeight),
                                        width: vImagePixelCount(smallWidth), rowBytes: rowBytes)
        guard vImageScale_ARGB8888(&source, &destination, nil, vImage_Flags(kvImageHighQualityResampling)) == kvImageNoError else {
            free(pixels)
            return nil
        }
        let data = Data(bytesNoCopy: pixels, count: count, deallocator: .free)
        guard let provider = CGDataProvider(data: data as CFData),
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        // Blue, green, red, unused in memory: a little-endian 32-bit pixel with the alpha byte skipped.
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        return CGImage(width: smallWidth, height: smallHeight, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: rowBytes,
                       space: space, bitmapInfo: info, provider: provider, decode: nil, shouldInterpolate: true,
                       intent: .defaultIntent)
    }
}
