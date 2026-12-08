import CWallpaperMachine
import Foundation
import IOSurface
import Metal
import QuartzCore
import SceneHostAudio
import SceneHostProtocol
import SceneHostRuntime
import SceneHostWMSupport

/// Options of this host beyond the ones every host has (`HostOptions`).
struct WMHostSettings: Sendable {
    var options = HostOptions()
    /// How long a load may take until its first frame. Below the client's own limit of 60 s, so
    /// that the client gets a reason instead of having to kill a silent host.
    var loadTimeLimit: Double = 45
    /// Keep a Metal pipeline archive in the cache directory. Off: see `--help` and NOTES.md.
    var pipelineArchive = false
    /// Rasterise a 2D scene at the size it is shown at (true, what Wallpaper Engine does) or at
    /// its authored canvas size.
    var displayRaster = true
    /// Seconds between `log` events with the host's Mach port counts; 0 for none.
    var reportPortsEvery: Double = 0
    /// Draw and publish every frame, also when it repeats the picture.
    var everyFrame = false
    /// Wallpaper Engine's "post-processing" quality: `enabled` (bloom in 8 bits, the engine's
    /// and Wallpaper Engine's first-run default) or `ultra` (a scene that asks for HDR is
    /// drawn through its HDR pipeline: 16-bit float buffers and the HDR bloom).
    var postProcessingUltra = false
    /// The most physical footprint the host allows itself while a scene is loaded, in bytes.
    /// Above it for `WMHost.budgetGrace` seconds the host gives the scene up with a fatal error.
    /// 0: no limit of its own (the client has one).
    var footprintBudget: UInt64 = 1024 << 20
    /// How long the engine may take to stop a scene. Its shutdown joins its threads, and a thread
    /// that is inside a script's built-in function cannot be interrupted.
    var stopTimeLimit: Double = 5

    static let usage = """
          --load-timeout <seconds>       longest wait for the first frame of a load (default 45). It bounds
                                         the answer, not the engine: the failed reply is sent first and the
                                         engine is stopped afterwards
          --stop-timeout <seconds>       longest wait for the engine to stop a scene (default 5). After it
                                         the host sends a fatal error and exits with status 1
          --footprint-budget <MB>        physical footprint the host allows itself while a scene is loaded
                                         (default 1024; 0 for none). Above it for 3 s the host sends a
                                         fatal error that says so and exits with status 1
          --raster display|canvas        pixels a 2D scene is drawn with: the size it is shown at (default)
                                         or its authored size
          --post-processing enabled|ultra
                                         Wallpaper Engine's post-processing quality. enabled (default): bloom
                                         in 8 bits. ultra: a scene that says "hdr" is drawn through its HDR
                                         pipeline (16-bit float buffers, the HDR bloom and its settings); the
                                         output stays 8-bit SDR either way
          --every-frame                  publish a frame on every tick, also when the picture did not change.
                                         By default the engine presents nothing for a frame that would repeat
                                         the picture (a still scene costs next to nothing and sends `stats`
                                         as its keep-alive). For tools that wait for frame N, and for
                                         comparing the two ways
          --report-ports <seconds>       write a debug log event with the host's Mach port counts this often
                                         (leak accounting; off by default)
          --pipeline-archive             keep Metal's binary pipeline archive in the cache directory. Off by
                                         default: each time Metal writes it, it leaves a scratch directory in
                                         the user's cache folder (com.apple.gpuarchiver), outside cacheDir
        """
}

/// Where the process leaves from. Every exit removes the host's private temporary directory
/// first; `_exit`, not `exit`: static destructors of the engine must not run while another thread
/// may still be inside it.
enum ExitDoor {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var temporaryDirectory: String?

    static func setTemporaryDirectory(_ path: String?) {
        lock.lock(); defer { lock.unlock() }
        temporaryDirectory = path
    }

    /// Removes the directory and keeps the process. For the SIGTERM path, which then ends the
    /// process by the signal.
    static func removeTemporaryDirectory() {
        lock.lock(); defer { lock.unlock() }
        if let path = temporaryDirectory { try? FileManager.default.removeItem(atPath: path) }
        temporaryDirectory = nil
    }

    /// Several threads can decide to leave at the same moment (the end of input and the death of
    /// the parent arrive together when the client is killed). The first one in removes the
    /// directory and exits while it holds the lock; the others wait behind it and never run, so
    /// none of them can end the process while the removal is half done.
    static func leave(_ status: Int32) -> Never {
        lock.lock()
        if let path = temporaryDirectory { try? FileManager.default.removeItem(atPath: path) }
        _exit(status)
    }
}

/// Scene-host protocol v1 on the WallpaperMachine engine core.
///
/// The protocol loop is written here and not taken from `SceneHostRuntime`, because that runtime
/// owns the frame timer and asks its engine to draw one frame into one surface, and this engine
/// cannot be asked: it draws on its own timer and asks for a surface when it has a frame. What is
/// taken from SceneHostKit as it is: the codec and line framer, the surface helpers, the Mach
/// rendezvous, the process metrics and the common command-line options.
///
/// Threads: requests are handled one at a time on `queue`. The engine has a control thread, a
/// render thread and Metal's completion threads; they reach the host only through
/// `EngineSignals` and `FrameBoard`.
final class WMHost: @unchecked Sendable {
    /// The name in `hello`, and the last part of the executable's name: the agent finds a host as
    /// driftglass-scenehost-<engine>.
    static let engineName = "wm"
    /// Upstream commit and the number of our patch set (engine/PINNED_COMMIT, engine/patches).
    /// Patch set 6 (increment 10): patches 0021 to 0030.
    static let engineVersion = "a27c032+driftglass.6"
    /// The version of this program, the one of the Driftglass release it belongs to
    /// (`driftglass-scenehost-wm --version`).
    static let hostVersion = "1.0.0"
    /// The panel of this Mac. Never the 2x backing size.
    static let maximumWidth = 2560
    static let maximumHeight = 1664
    /// An empty directory that exists on every Mac and that nobody can write to.
    static let emptyDirectory = "/var/empty"
    /// The largest `load.time`. A double still resolves a tenth of a microsecond there; far above
    /// it the clock stops moving, and the largest doubles overflow in the engine.
    static let maximumStartTime: Double = 1_000_000_000
    /// How often the footprint is read while a scene runs, and how long it may stay above the
    /// budget before the scene is given up.
    static let memoryWatchInterval: Double = 0.25
    static let budgetGrace: Double = 3
    /// A scene that completes fewer than this share of the asked frames over this many seconds
    /// is reported to the client as slow.
    static let slowShare: Double = 0.25
    static let slowWindow: Double = 5
    /// The optional parts of protocol v1 this host takes (SceneHostKit README, "Optional parts").
    /// The engine's own sound switch and volume, its playback rate, and its target frame rate,
    /// all on the running scene, and the mouse buttons of `pointer` (the engine hands a press
    /// and its release to the scene's scripts as `cursorDown`, `cursorUp` and `cursorClick` on
    /// the layer under the pointer). Not taken, although the engine has calls for them: `scaling`
    /// (its bars have the scene's own scheme colour and cannot be given another one, and the
    /// protocol promises the `background` colour), `flip` and `scale` (the client mirrors in its
    /// layer and asks for a smaller output, which is the same picture and also makes the
    /// surfaces smaller).
    ///
    /// Increment 6: `audio` (the agent's ring goes to the engine's analysis) and Wallpaper
    /// Engine's per-wallpaper options (`color` and its four sliders, `filter` and
    /// `filterStrength`, `parallax`), all through the engine's own calls. `flip` stays the
    /// client's: the engine's mirror gives the same picture, and the client already does it.
    ///
    /// Round 2 of 1.0.0: `quality` (`HostQuality.take`): Wallpaper Engine's quality settings in
    /// `load` and as `setQuality`, handed to the engine before it builds the scene; what the
    /// engine then really draws with is in the load's diagnostics (README, "Quality").
    static let takes = [HostTake.setMuted, HostTake.setVolume, HostTake.setRate, HostTake.fps, HostTake.buttons,
                        HostTake.audio] + HostTake.engineOptions + [HostQuality.take]
    /// What the engine's playback rate accepts: 10 to 200 percent.
    static let rateRange = 0.1...2.0

    private let settings: WMHostSettings
    /// A pool per work item: what a load autoreleases goes when the request is answered, not
    /// when the thread happens to end.
    private let queue = DispatchQueue(label: "dev.driftglass.scenehost.wm.control", qos: .userInitiated,
                                      autoreleaseFrequency: .workItem)
    private let signals = EngineSignals()
    private let output: EventOutput
    private let board: FrameBoard
    private let standardErrorGate = RateGate(limit: 200, window: 10)
    private let clientLogGate = RateGate(limit: 20, window: 10)

    // Everything below is touched only on `queue`.
    private var scene: OpaquePointer?
    private var layer: CAMetalLayer?
    private var device: MTLDevice?
    private var loaded: LoadParameters?
    /// Round 2 of 1.0.0: the quality settings the client gave (`quality` in `load`,
    /// `setQuality`); nil until it gives any. Kept across loads.
    private var quality: HostQuality?
    private var project: ProjectFile?
    private var paused = false
    private var generation = 0
    private var pointerEntered = false
    private var buttons = 0
    private var privateTemporary: String?
    private var housekeepingTimer: DispatchSourceTimer?
    private var lastStatsTime = ProcessMetrics.monotonicSeconds()
    private var framesAtLastStats: Int64 = 0
    private var completedAtLastProof: UInt64 = 0
    private var lastPortReport = ProcessMetrics.monotonicSeconds()
    private var shuttingDown = false
    private var parentSource: DispatchSourceProcess?
    private var terminationSources: [DispatchSourceSignal] = []
    /// A load failed after the engine was started: the engine is stopped once the request is answered.
    private var engineStopPending = false
    /// A load failed because the engine's probe did not return in time: its thread is still
    /// inside the engine, and nothing else may enter the engine before it is out.
    private var probeStillRunning: ProbeRun?
    // The memory watch (`watchMemory`).
    private var memoryTimer: DispatchSourceTimer?
    private var overBudgetSince: Double?
    // The slow-scene watch (`watchPace`).
    private var paceWindowStart = ProcessMetrics.monotonicSeconds()
    private var paceActivityAtStart: UInt64 = 0
    private var paceCPUAtStart: Double = 0
    private var lastPaceWarning: Double = 0
    // Ticks that repeated the picture (`stats.unchanged`): the engine completed a frame and
    // presented nothing. Counted from the engine's own count of completed frames.
    private var unchangedTicks: Int64 = 0
    private var completedAtLastCount: UInt64 = 0
    private var framesAtLastCount: Int64 = 0
    private var skippedAtLastCount: Int64 = 0
    /// Set while a load collects the engine's log, so that the same lines are not also sent to
    /// the client one by one. Read on the engine's threads.
    private let loadInProgress = ManagedFlag()
    // Sound (increment 6). The feeder reads the agent's ring on a thread of its own and hands
    // every new frame to the engine's analysis, at 48 kHz (the only rate it analyses).
    private let audioFeeder: AudioRingFeeder
    /// `enabled` of the last `audio` request: the engine property `audio_response_enabled`.
    private var audioEnabled = false
    /// The engine's analysis takes 48 kHz and nothing else.
    static let analysisRate = 48000

    init(settings: WMHostSettings) {
        self.settings = settings
        let output = EventOutput(onClientGone: {
            EventOutput.standardError("[info] the client closed the event channel; exiting")
            ExitDoor.leave(0)
        })
        self.output = output
        board = FrameBoard(output: output)
        let resampler = AudioLinearResampler(targetRate: Self.analysisRate, maximumInputFrames: AudioRingFeeder.readFrames)
        let refusals = RateGate(limit: 1, window: 60)
        audioFeeder = AudioRingFeeder(label: "dev.driftglass.scenehost.wm.audio") { samples, read in
            if read.restarted { resampler.reset() }
            let converted = resampler.process(samples, frames: read.frames, rate: read.sampleRate)
            guard converted.frames > 0 else { return }
            if owe_audio_submit_frames(UInt32(Self.analysisRate), UInt32(converted.frames), converted.samples) != 0,
               refusals.pass().allowed {
                EventOutput.standardError("[audio] the engine refused the frames: \(Self.lastEngineError())")
            }
        }
    }

    /// Starts the host and never returns.
    func run() -> Never {
        sharedSignals = signals
        sharedBoard = board
        sharedLogSink = { [self] line in engineLogged(line) }
        sharedAudioSink = { [self] in audioAsked() }
        owe_set_log_callback(engineLogHook)
        owe_set_scene_resolution(Int32(settings.displayRaster ? OWE_SCENE_RESOLUTION_DISPLAY.rawValue : OWE_SCENE_RESOLUTION_CANVAS.rawValue))
        owe_set_scene_on_demand_enabled(false)
        // The engine's render optimisation re-uses what did not change and presents nothing for a
        // frame that would repeat the picture. Switched off, every pass runs every frame.
        owe_set_scene_optimization_enabled(!settings.everyFrame)
        owe_dg_set_pipeline_archive_enabled(settings.pipelineArchive)
        owe_dg_set_load_report_callback(engineLoadReportHook, nil)
        owe_dg_set_property_preview_callback(enginePreviewHook, nil)

        output.send(.hello(HelloEvent(engine: Self.engineName, engineVersion: Self.engineVersion, pid: Int(getpid()),
                                      maximumWidth: Self.maximumWidth, maximumHeight: Self.maximumHeight,
                                      transport: settings.options.transport, takes: Self.takes,
                                      minimumRate: Self.rateRange.lowerBound, maximumRate: Self.rateRange.upperBound)))
        queue.async { self.restartHousekeeping() }
        watchParent()
        watchTermination()
        let reader = Thread { [self] in readRequests() }
        reader.name = "scenehost.stdin"
        reader.stackSize = 1 << 20
        reader.start()
        // The engine posts a few blocks to the main dispatch queue (display queries). Nothing of
        // the host runs there.
        dispatchMain()
    }

    // MARK: The client process

    /// The second line of defence for "a dead client leaves no host behind" (the first is the
    /// end of standard input): the kernel reports the end of the client process even when some
    /// other process still holds the writing end of the input pipe.
    private func watchParent() {
        let parent = getppid()
        guard parent > 1 else {
            EventOutput.standardError("[info] the client process is already gone; exiting")
            ExitDoor.leave(0)
        }
        let source = DispatchSource.makeProcessSource(identifier: parent, eventMask: .exit, queue: .global())
        source.setEventHandler {
            EventOutput.standardError("[info] the client process is gone; exiting")
            ExitDoor.leave(0)
        }
        parentSource = source
        source.resume()
        if getppid() != parent { ExitDoor.leave(0) }
    }

    /// SIGTERM, SIGINT and SIGHUP end the host as they end any process, by the signal; the only
    /// difference is that the private temporary directory is removed first. (SIGKILL cannot be
    /// handled: the next host of the same cache directory removes what it left.)
    private func watchTermination() {
        for number in [SIGTERM, SIGINT, SIGHUP] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
            source.setEventHandler {
                ExitDoor.removeTemporaryDirectory()
                signal(number, SIG_DFL)
                kill(getpid(), number)
            }
            terminationSources.append(source)
            source.resume()
        }
    }

    // MARK: Input

    private func readRequests() {
        var framer = LineFramer()
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let count = read(STDIN_FILENO, &buffer, buffer.count)
            if count < 0 && (errno == EINTR || errno == EAGAIN) { continue }
            if count <= 0 { break }
            for piece in framer.append(Data(buffer[0..<count])) {
                switch piece {
                case .line(let line):
                    queue.async { self.handle(line: line) }
                case .tooLong:
                    queue.async { self.output.send(.error(text: "a request line was longer than \(SceneHostProtocolVersion.maximumLineBytes) bytes and was dropped", fatal: false)) }
                case .notText:
                    queue.async { self.output.send(.error(text: "a request line was not UTF-8 and was dropped", fatal: false)) }
                }
            }
        }
        // End of input: the client closed the pipe or died. The host must not outlive it.
        EventOutput.standardError("[info] end of input; exiting")
        queue.async { self.shutdown(status: 0) }
        // The control queue may be busy with a load. Leave anyway, well inside the two seconds
        // the protocol allows and before the client's default grace period of one second ends.
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.8) { ExitDoor.leave(0) }
    }

    private func handle(line: String) {
        guard !shuttingDown else { return }
        let decoded: (seq: Int, request: HostRequest)
        do {
            decoded = try ProtocolCodec.decodeRequest(line)
        } catch let error as ProtocolError {
            // `setQuality` is this host's own request (it lists `quality` in `hello.takes`); the
            // protocol's decoder does not know it.
            if case .unknownRequest(let type, let known) = error, type == HostQuality.requestType, let known {
                return answerSetQuality(HostQuality.object(inLine: line), seq: known)
            }
            let seq: Int?
            if case .unknownRequest(_, let known) = error { seq = known } else { seq = ProtocolCodec.sequenceNumber(ofUndecodable: line) }
            if let seq {
                output.send(.reply(ReplyEvent(seq: seq, ok: false, error: error.description)))
            } else {
                output.send(.error(text: "request dropped: \(error.description)", fatal: false))
            }
            return
        } catch {
            output.send(.error(text: "request dropped: \(error)", fatal: false))
            return
        }
        let seq = decoded.seq
        func reply(_ error: String? = nil, reload: [String] = []) {
            output.send(.reply(ReplyEvent(seq: seq, ok: error == nil, error: error, reload: reload)))
        }
        switch decoded.request {
        case .load(var parameters):
            // The quality settings of the load: the field `quality` of the line, or the entry
            // of `properties` that carries them. Refused as a whole when a value is not one.
            var object = HostQuality.takeCarrier(from: &parameters.properties)
            if line.contains("\"quality\""), let field = HostQuality.object(inLine: line) { object = field }
            if let object {
                // Over what the host holds: a name the load does not give stays as it was.
                switch HostQuality.parse(object, over: quality ?? HostQuality()) {
                case .success(let wanted):
                    quality = wanted
                case .failure(let refusal):
                    output.send(.loaded(LoadedEvent(seq: seq, ok: false, error: refusal.description)))
                    return reply(refusal.description)
                }
            }
            answerLoad(parameters, seq: seq, keepClock: false)
        case .resize(let width, let height, let fps, _):
            // `scale` is not taken (see `takes`) and is ignored, like the same field of a load.
            guard var parameters = loaded else { return reply("no scene is loaded") }
            parameters.width = width
            parameters.height = height
            if let fps { parameters.fps = fps }
            answerLoad(parameters, seq: seq, keepClock: true)
        case .setProperties(var properties):
            // The entry that carries the quality settings is `setQuality` (see `HostQuality`).
            if let object = HostQuality.takeCarrier(from: &properties) {
                guard properties.isEmpty else {
                    return reply("\(HostQuality.propertyName) stands for the request setQuality and must be the only entry")
                }
                return answerSetQuality(object, seq: seq)
            }
            guard loaded != nil else { return reply("no scene is loaded") }
            switch setProperties(properties) {
            case .success(let reload): reply(reload: reload)
            case .failure(let failure): reply(failure.description)
            }
        case .setMuted(let muted):
            guard let scene, loaded != nil else { return reply("no scene is loaded") }
            guard owe_scene_wallpaper_set_audio_muted(scene, muted) == 0 else { return reply("the engine refused: \(Self.lastEngineError())") }
            loaded?.muted = muted
            reply()
        case .setVolume(let volume):
            guard let scene, loaded != nil else { return reply("no scene is loaded") }
            guard owe_scene_wallpaper_set_audio_volume(scene, Float(volume)) == 0 else { return reply("the engine refused: \(Self.lastEngineError())") }
            loaded?.options.volume = volume
            reply()
        case .setRate(let rate):
            guard let scene, var options = loaded?.options else { return reply("no scene is loaded") }
            if let problem = Self.rateProblem(rate) { return reply(problem) }
            options.rate = rate
            // All of the per-wallpaper options go with the rate, so that the others stay.
            if let problem = Self.setUserOptions(options, of: scene) { return reply(problem) }
            loaded?.options.rate = rate
            reply()
        case .audio(let ring, let enabled):
            // The host's own setting: it needs no scene and outlives loads.
            do {
                try audioFeeder.configure(ring: ring, enabled: enabled)
            } catch {
                // The feeder keeps no ring now: the scene hears silence until a request works.
                audioEnabled = false
                if let scene { _ = owe_scene_wallpaper_set_property_bool(scene, owe_property_audio_response_enabled(), false) }
                return reply("the audio ring cannot be read: \(error.description)")
            }
            audioEnabled = enabled
            if let scene, owe_scene_wallpaper_set_property_bool(scene, owe_property_audio_response_enabled(), enabled) != 0 {
                return reply("the engine refused audio_response_enabled: \(Self.lastEngineError())")
            }
            reply()
        case .setOptions(let wanted):
            guard let scene, let parameters = loaded else { return reply("no scene is loaded") }
            let missing = wanted.takesNeeded.filter { !Self.takes.contains($0) }
            guard missing.isEmpty else { return reply("this host does not take \(missing.joined(separator: ", "))") }
            // Checked before anything changes: a request that fails changes nothing.
            if let problem = Self.filterProblem(wanted.filter, assets: parameters.assets) { return reply(problem) }
            if let fps = wanted.fps {
                guard fps >= 1, fps <= 240 else { return reply("the frame rate \(fps) is outside 1...240") }
                // The engine's own timer takes a new rate while the scene runs; nothing is loaded.
                if fps.rounded() != parameters.fps.rounded() {
                    guard owe_scene_wallpaper_set_target_fps(scene, UInt32(fps.rounded())) == 0 else {
                        return reply("the engine refused: \(Self.lastEngineError())")
                    }
                }
                loaded?.fps = fps
                resetPaceWindow()
            }
            if wanted.hasEngineOptions, let problem = applyEngineOptions(wanted, to: scene) { return reply(problem) }
            reply()
        case .pause:
            guard let scene, loaded != nil else { return reply("no scene is loaded") }
            if !paused {
                guard owe_scene_wallpaper_set_paused(scene, true) == 0 else { return reply("the engine refused: \(Self.lastEngineError())") }
                paused = true
                audioFeeder.setActive(false)
                restartHousekeeping()
            }
            reply()
        case .resume:
            guard let scene, loaded != nil else { return reply("no scene is loaded") }
            if paused {
                guard owe_scene_wallpaper_set_paused(scene, false) == 0 else { return reply("the engine refused: \(Self.lastEngineError())") }
                paused = false
                audioFeeder.setActive(true)
                noteProofOfLife()
                restartHousekeeping()
            }
            reply()
        case .pointer(let x, let y, let newButtons):
            guard let scene, loaded != nil else { return reply("no scene is loaded") }
            pointer(scene: scene, x: min(1, max(0, x)), y: min(1, max(0, y)), buttons: newButtons)
            reply()
        case .unload:
            unloadScene()
            reply()
        case .quit:
            reply()
            shutdown(status: 0)
        @unknown default:
            // A request type a newer SceneHostKit knows and this host does not implement.
            reply("this host does not implement the request \"\(decoded.request.typeName)\"")
        }
    }

    private static func lastEngineError() -> String {
        owe_last_error().map { String(cString: $0) } ?? "no reason given"
    }

    /// Why the engine cannot play at this rate, or nil.
    private static func rateProblem(_ rate: Double) -> String? {
        guard !rateRange.contains(rate) else { return nil }
        return "the rate \(rate) is outside \(rateRange.lowerBound)...\(rateRange.upperBound), which is what this engine plays at"
    }

    /// Hands the engine all of Wallpaper Engine's per-wallpaper options at once (the call takes
    /// them together): the playback rate and the options of increment 6 in `options`, with the
    /// engine's defaults for what was never given. The mirror stays off (the client mirrors).
    /// Returns nil, or why it failed.
    private static func setUserOptions(_ options: SceneOptions, of scene: OpaquePointer) -> String? {
        let engine = EngineOptions(options)
        let rate = Float((options.rate ?? 1) * 100)
        let status = engine.filter.withCString { name -> Int32 in
            var values = owe_user_options(color_enabled: engine.color, brightness: Float(engine.brightness),
                                          contrast: Float(engine.contrast), saturation: Float(engine.saturation),
                                          hue: Float(engine.hue), lut: engine.filter.isEmpty ? nil : name,
                                          lut_strength: Float(engine.filterStrength), flip_horizontal: false,
                                          mouse_parallax: engine.parallax, playback_rate: rate)
            return owe_scene_wallpaper_set_user_options(scene, &values)
        }
        return status == 0 ? nil : "the engine refused the per-wallpaper options: \(lastEngineError())"
    }

    /// Why a colour table cannot be used, or nil. The protocol already allows only a plain name
    /// (no path, no "..", at most 64 characters); here the file must be in the assets folder,
    /// where the engine looks for it (`materials/lut/<name>.tex`).
    static func filterProblem(_ filter: String?, assets: String?) -> String? {
        guard let filter, !filter.isEmpty else { return nil }
        guard EngineOptionDefaults.isValidFilterName(filter) else { return "\"\(filter)\" is not the name of a colour table" }
        guard let assets else { return "the colour table \"\(filter)\" cannot be used: the load named no assets folder" }
        let path = (assets as NSString).appendingPathComponent("materials/lut/\(filter).tex")
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), !isDirectory.boolValue else {
            return "the colour table \"\(filter)\" is not in the assets folder (materials/lut/\(filter).tex)"
        }
        return nil
    }

    /// Takes the per-wallpaper options of a `setOptions` into the running scene, keeping every
    /// name it does not carry. When the colour pass or the filter is switched on or off, or
    /// another filter is chosen, the engine loads the scene again by itself; its clock is set to
    /// go on from where it is. Returns nil, or why it failed (then nothing changed).
    private func applyEngineOptions(_ wanted: SceneOptions, to scene: OpaquePointer) -> String? {
        guard var options = loaded?.options else { return "no scene is loaded" }
        let before = EngineOptions(options)
        var only = wanted
        only.volume = nil; only.rate = nil; only.scaling = nil; only.background = nil; only.flip = nil; only.scale = nil; only.fps = nil
        options = options.merging(only)
        let after = EngineOptions(options)
        guard after != before else {
            loaded?.options = options
            return nil
        }
        // What decides whether the engine builds its colour pass again (its CcsimpleShapeOf).
        func shape(_ value: EngineOptions) -> (Bool, Bool, String) {
            (value.colourPassActive, value.filterActive, value.filterActive ? value.filter : "")
        }
        if shape(before) != shape(after) { owe_dg_set_scene_start_time(currentClock()) }
        if let problem = Self.setUserOptions(options, of: scene) { return problem }
        loaded?.options = options
        return nil
    }

    // MARK: Load

    /// A `load` or `resize` from the request to the first frame line: `loaded`, `surfaces`,
    /// `reply`, then frames, as the protocol orders them.
    ///
    /// A load that failed after the engine was started is **answered first and the engine
    /// stopped afterwards**. Stopping joins the engine's threads, and one of them may still be
    /// inside the scene's script (that is what a load timeout usually means); the client must
    /// not wait for that to learn that the load failed.
    /// `setQuality` (and its carrier): the settings given change, the others stay. Kept for the
    /// next load; a scene that is loaded is loaded again with them, with its clock kept, and
    /// answered like a `resize` (a `loaded` event with this request's `seq`, new surfaces, then
    /// the reply). The same settings as before change nothing.
    private func answerSetQuality(_ object: JSONValue?, seq: Int) {
        func reply(_ error: String? = nil) { output.send(.reply(ReplyEvent(seq: seq, ok: error == nil, error: error))) }
        guard let object else { return reply("setQuality needs \"quality\" (an object)") }
        let wanted: HostQuality
        switch HostQuality.parse(object, over: quality ?? HostQuality()) {
        case .success(let parsed): wanted = parsed
        case .failure(let refusal): return reply(refusal.description)
        }
        let before = quality
        quality = wanted
        guard let parameters = loaded, before != wanted else { return reply() }
        answerLoad(parameters, seq: seq, keepClock: true)
    }

    private func answerLoad(_ parameters: LoadParameters, seq: Int, keepClock: Bool) {
        // What the engine logs from here until the load is settled goes into the report (and to
        // standard error), not line by line to the client.
        loadInProgress.set(true)
        defer { loadInProgress.set(false) }
        let error = load(parameters, seq: seq, keepClock: keepClock)
        output.send(.reply(ReplyEvent(seq: seq, ok: error == nil, error: error)))
        if error == nil {
            board.startPublishing()
        } else if engineStopPending {
            engineStopPending = false
            stopEngine()
        } else if let probe = probeStillRunning {
            probeStillRunning = nil
            // The probe's thread cannot be stopped. It gets the time a stop gets; a probe that is
            // still running then (inside a script's built-in call, most likely) ends the host.
            if !probe.wait(seconds: settings.stopTimeLimit) {
                fatal("the engine did not finish reading the item within \(Self.seconds(settings.stopTimeLimit)) s after the load was answered (a scene script is inside a call that cannot be interrupted); the host ends")
            }
        }
    }

    private static func validate(_ parameters: LoadParameters) -> String? {
        if parameters.width < 16 || parameters.height < 16 {
            return "the output size \(parameters.width)x\(parameters.height) is too small (at least 16x16)"
        }
        if parameters.width > maximumWidth || parameters.height > maximumHeight {
            return "the output size \(parameters.width)x\(parameters.height) is above the limit of \(maximumWidth)x\(maximumHeight)"
        }
        if !(parameters.fps >= 1 && parameters.fps <= 240) {
            return "the frame rate \(parameters.fps) is outside 1...240"
        }
        if !(parameters.startTime <= maximumStartTime) {
            return "the start time \(parameters.startTime) s is above the limit of \(Int(maximumStartTime)) s"
        }
        if let rate = parameters.options.rate, let problem = rateProblem(rate) { return problem }
        if let problem = filterProblem(parameters.options.filter, assets: parameters.assets) { return problem }
        for (label, path) in [("item", Optional(parameters.item)), ("assets", parameters.assets),
                              ("cacheDir", parameters.cacheDirectory), ("storageDir", parameters.storageDirectory)] {
            if let path, !path.hasPrefix("/") { return "\(label) must be an absolute path" }
        }
        return nil
    }

    /// Loads `parameters`. Returns nil on success or the error text for the reply. The `loaded`
    /// event (and, on success, the surface message and `surfaces`) is sent from here.
    private func load(_ parameters: LoadParameters, seq: Int, keepClock: Bool) -> String? {
        var event = LoadedEvent(seq: seq, ok: false)
        func fail(_ text: String) -> String {
            event.ok = false
            event.error = text
            output.send(.loaded(event))
            return text
        }
        /// A failure after the engine was started. No surface is handed out from here on; the
        /// engine itself is stopped by `answerLoad` once the request is answered.
        func giveUp(_ text: String) -> String {
            board.clear()
            engineStopPending = true
            return fail(text)
        }
        // A request that is refused before it starts leaves the loaded scene as it is.
        if let problem = Self.validate(parameters) { return fail(problem) }

        let wasPaused = keepClock && paused
        let startClock = keepClock ? currentClock() : max(0, parameters.startTime)
        unloadScene()
        // From here on a failure leaves the host with no scene.

        // 1. Where the engine may write. Nothing of it runs before this is settled.
        let files = FileManager.default
        var engineCache: String?
        let temporary = parameters.cacheDirectory.map { ($0 as NSString).appendingPathComponent("tmp-\(getpid())") }
        if let old = privateTemporary, old != temporary {
            // The previous load named another cache directory: nothing of ours stays in it.
            try? files.removeItem(atPath: old)
            privateTemporary = nil
            ExitDoor.setTemporaryDirectory(nil)
        }
        if let cache = parameters.cacheDirectory, let temporary {
            let shaders = (cache as NSString).appendingPathComponent("shaders")
            do {
                try files.createDirectory(atPath: shaders, withIntermediateDirectories: true)
                Self.removeStaleTemporaryDirectories(in: cache)
                try files.createDirectory(atPath: temporary, withIntermediateDirectories: true)
            } catch {
                return fail("the cache directory cannot be used: \(error.localizedDescription)")
            }
            engineCache = shaders
            privateTemporary = temporary
            ExitDoor.setTemporaryDirectory(temporary)
            setenv("TMPDIR", temporary + "/", 1)
        } else {
            // No directory to write to: the engine's temporary files (a video that lies inside
            // scene.pkg, a large video in a TEX container) must fail instead of landing in the
            // user's temporary folder. The path below cannot be created.
            setenv("TMPDIR", "/var/empty/driftglass-scenehost-wm-no-cache-directory/", 1)
            event.diagnostics.append("no cache directory: no shader cache, and a video that lies inside scene.pkg or is larger than 8 MiB cannot be played (the engine needs a file for it)")
        }
        if let storage = parameters.storageDirectory {
            do {
                try files.createDirectory(atPath: storage, withIntermediateDirectories: true)
            } catch {
                return fail("the storage directory cannot be used: \(error.localizedDescription)")
            }
        }

        // 2. The item, read by the host: type and declared properties.
        let project: ProjectFile
        do {
            project = try ProjectFile.read(item: parameters.item)
        } catch {
            return fail("\(error)")
        }
        if let assets = parameters.assets {
            var isDirectory: ObjCBool = false
            guard files.fileExists(atPath: assets, isDirectory: &isDirectory), isDirectory.boolValue else {
                return fail("assets folder not found: \(assets)")
            }
        }
        // The engine wants a folder to mount as the shared assets. When the client has none, it
        // gets the system's empty directory: the host never searches for an assets folder.
        let assets = parameters.assets ?? Self.emptyDirectory
        let declared = project.propertyNames
        for name in parameters.properties.keys.sorted() where !declared.contains(name) {
            event.diagnostics.append("override for a property the project does not declare: \(name)")
        }
        event.properties = project.declared(overrides: parameters.properties)
        let overrides = ProjectFile.overrideDocument(parameters.properties)

        // 3. The engine's parse-only probe: no GPU, no audio. It says whether the engine would
        // refuse the item and which files its layers name and lack. "Parse only" includes the
        // start of every scene script (its top level runs), so the probe can take as long as a
        // script likes and runs on a thread of its own, inside the time limit of the load: the
        // limit covers the probe and the engine's load together.
        let deadline = ProcessMetrics.monotonicSeconds() + settings.loadTimeLimit
        let probe = ProbeRun(project: project.path, assets: assets, cache: engineCache, overrides: overrides)
        guard probe.wait(seconds: settings.loadTimeLimit), let result = probe.result else {
            probeStillRunning = probe
            return fail("the engine did not finish reading the item within \(Self.seconds(settings.loadTimeLimit)) s (its parse, which also starts the scene's scripts)")
        }
        guard result.status == 0, let probeText = result.text else {
            return fail("the engine's capability probe failed: \(result.error)")
        }
        guard let answer = CapabilityAnswer.parse(probeText) else { return fail("the engine's capability probe gave an answer that is not JSON") }
        var report = LoadReportBuilder.build(answer: answer, log: [], counts: nil, assetsGiven: parameters.assets != nil)
        event.unresolved = report.unresolved
        event.issues = report.issues
        if let refusal = answer.refusal { return fail(refusal) }

        // 4. Surfaces. The pool takes the next generation number only when it is announced: a
        // load that fails from here on announces none, and the numbers stay without gaps.
        let poolGeneration = generation + 1
        var surfaces: [IOSurfaceRef] = []
        for _ in 0..<settings.options.poolSize {
            guard let surface = SceneSurface.make(width: parameters.width, height: parameters.height,
                                                  global: settings.options.transport == .globalID) else {
                return fail("could not create \(settings.options.poolSize) surfaces of \(parameters.width)x\(parameters.height)")
            }
            surfaces.append(surface)
        }
        board.install(surfaces: surfaces, generation: poolGeneration, width: parameters.width, height: parameters.height,
                      keepNumbering: keepClock, clock: startClock)

        // 5. The engine.
        signals.beginLoad()
        let started = ProcessMetrics.monotonicSeconds()
        if let problem = startEngine(parameters, project: project, assets: assets, cache: engineCache, overrides: overrides, startClock: startClock) {
            _ = signals.endLoad()
            return giveUp(problem)
        }
        let scenePointer = scene
        let outcome = signals.waitForLoad(timeout: max(0, deadline - ProcessMetrics.monotonicSeconds()), backendFailure: {
            guard let scenePointer, owe_scene_wallpaper_backend_failure(UnsafeMutableRawPointer(scenePointer)) != Int32(OWE_SCENE_FAILURE_NONE.rawValue) else { return nil }
            return Self.backendFailure(of: scenePointer)
        }, frameFinished: { [board] in board.hasFinishedFrame })
        let log = signals.endLoad()

        var counts: EngineLoadCounts?
        var failure: String?
        switch outcome {
        case .drawing(let loadReport):
            counts = loadReport.counts
        case .refused(let reason):
            failure = "the engine did not load the scene: \(reason)"
        case .backendFailure(let reason, let loadReport):
            counts = loadReport?.counts
            failure = "the engine cannot draw the scene: \(reason)"
        case .timedOut(let loadReport):
            counts = loadReport?.counts
            failure = loadReport == nil
                ? "the engine did not answer the load within \(Self.seconds(settings.loadTimeLimit)) s"
                : "no first frame within \(Self.seconds(settings.loadTimeLimit)) s: the scene was parsed and nothing of it was drawn"
        }
        report = LoadReportBuilder.build(answer: answer, log: log, counts: counts, assetsGiven: parameters.assets != nil)
        event.unresolved = report.unresolved
        event.issues = report.issues
        event.diagnostics.append(contentsOf: report.diagnostics)
        if let counts {
            event.sceneWidth = counts.canvasWidth
            event.sceneHeight = counts.canvasHeight
            event.drawableObjects = counts.drawableObjects
            event.layersBuilt = counts.drawableBuilt
            // A scene of which nothing was built still gets a first frame from this engine (the
            // clear colour). That is not a wallpaper.
            if failure == nil { failure = LoadReportBuilder.refusal(counts: counts, issues: report.issues) }
        }
        if let failure { return giveUp(failure) }
        if signals.takeAudioRequirement() { event.diagnostics.append(audioNote) }
        // What the engine really draws this scene with (round 2 of 1.0.0): multisampling only
        // for a scene with models, shadows and volumetrics only where the scene has them.
        if let scene {
            var inForce = owe_scene_quality(msaa: 0, shadows: 0, volumetrics: 0, reflection: false, post_processing: 0)
            if owe_scene_wallpaper_quality_in_force(UnsafeMutableRawPointer(scene), &inForce) == 0 {
                event.diagnostics.append(HostQuality(msaa: inForce.msaa, shadows: inForce.shadows, volumetrics: inForce.volumetrics,
                                                     reflection: inForce.reflection, postProcessing: inForce.post_processing).inForceLine)
            }
        }
        event.diagnostics.append("loaded in \(Int(((ProcessMetrics.monotonicSeconds() - started) * 1000).rounded())) ms")

        // 6. The surfaces go to the client before `loaded`, so that a failed hand-over is a
        // failed load and never a success followed by a failed reply.
        var ids: [UInt32] = []
        switch settings.options.transport {
        case .machRendezvous:
            do {
                try SurfaceSender.send(surfaces.map(SurfaceHandle.init), to: settings.options.rendezvousName ?? "",
                                       generation: poolGeneration, width: parameters.width, height: parameters.height)
            } catch {
                return giveUp("the surfaces could not be handed over: \(error)")
            }
        case .globalID:
            ids = surfaces.map { IOSurfaceGetID($0) }
        }
        event.ok = true
        generation = poolGeneration
        output.send(.loaded(event))
        output.send(.surfaces(SurfacesEvent(generation: generation, count: surfaces.count, width: parameters.width,
                                            height: parameters.height, transport: settings.options.transport, ids: ids)))
        loaded = parameters
        self.project = project
        paused = false
        if wasPaused, let scene, owe_scene_wallpaper_set_paused(scene, true) == 0 { paused = true }
        // The frames-per-second figure of the next `stats` counts from here, not from before the load.
        lastStatsTime = ProcessMetrics.monotonicSeconds()
        framesAtLastStats = board.counters.frames
        // So does the count of ticks that repeated the picture. It starts again with a load and
        // goes on over a resize, like the frame numbers; the engine's own count starts with
        // every scene object.
        if !keepClock { unchangedTicks = 0 }
        completedAtLastCount = framesCompleted().completed
        framesAtLastCount = board.counters.frames
        skippedAtLastCount = board.counters.skipped
        noteProofOfLife()
        overBudgetSince = nil
        audioFeeder.setActive(!paused)
        restartHousekeeping()
        return nil
    }

    private static func seconds(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : String(value)
    }

    private static func backendFailure(of scene: OpaquePointer) -> String {
        let stages = ["none", "unsupported", "prepare", "compile", "frame", "surface"]
        let stage = Int(owe_scene_wallpaper_backend_failure(UnsafeMutableRawPointer(scene)))
        var text = stages.indices.contains(stage) ? "stage \"\(stages[stage])\"" : "stage \(stage)"
        if let reason = cwm_copy_backend_failure_reason(scene) {
            text += ": " + String(cString: reason)
            free(reason)
        }
        return text
    }

    /// Creates the engine's scene object and starts the load. Returns nil, or why it could not.
    private func startEngine(_ parameters: LoadParameters, project: ProjectFile, assets: String, cache: String?,
                             overrides: String?, startClock: Double) -> String? {
        if device == nil { device = MTLCreateSystemDefaultDevice() }
        guard let device else { return "this Mac has no Metal device" }
        func check(_ status: Int32, _ call: String) -> String? {
            status == 0 ? nil : "the engine call \(call) failed: \(Self.lastEngineError())"
        }
        // The provider is set again for every load: that also empties the engine's table of
        // textures that wrap the surfaces of the previous pool.
        owe_dg_set_output_surface_provider(engineAcquireHook, engineDoneHook, nil)
        owe_dg_set_scene_start_time(startClock)

        var created: OpaquePointer?
        if let problem = check(owe_scene_wallpaper_new(&created), "new") { return problem }
        guard let created else { return "the engine returned no scene object" }
        scene = created
        // The surface stays 8-bit SDR whatever the display could do.
        _ = owe_scene_wallpaper_set_display_hdr_output_allowed(created, false)
        if let problem = check(owe_scene_wallpaper_init(created), "init") { return problem }
        // After init: before it the call fails ("failed to enqueue object property message").
        if let problem = check(owe_scene_wallpaper_set_storage(created, parameters.storageDirectory, "0", false), "set_storage") { return problem }
        if let problem = check(owe_scene_wallpaper_set_first_frame_callback(created, engineFirstFrameHook, nil, nil), "set_first_frame_callback") { return problem }
        if let problem = check(owe_scene_wallpaper_set_render_failure_callback(created, engineRenderFailureHook, nil, nil), "set_render_failure_callback") { return problem }
        if let problem = check(owe_scene_wallpaper_set_user_shortcut_callback(created, engineUserShortcutHook, nil, nil), "set_user_shortcut_callback") { return problem }
        if let problem = check(owe_scene_wallpaper_set_audio_requirement_callback(created, engineAudioRequirementHook, nil, nil), "set_audio_requirement_callback") { return problem }
        // Scaling mode 3 is "fill": the scene covers the output, cropped evenly. The engine's
        // default is "fit", which leaves bars.
        if let problem = check(owe_scene_wallpaper_set_property_int32(created, owe_property_scaling_mode(), 3), "scaling mode") { return problem }

        // A layer that belongs to no window and no layer tree: nothing of it can reach the
        // screen. The engine takes the device, the pixel format and the size from it; with the
        // output provider installed it never asks it for a drawable.
        let metalLayer = CAMetalLayer()
        metalLayer.device = device
        metalLayer.pixelFormat = .bgra8Unorm
        metalLayer.contentsScale = 1
        metalLayer.bounds = CGRect(x: 0, y: 0, width: parameters.width, height: parameters.height)
        metalLayer.drawableSize = CGSize(width: parameters.width, height: parameters.height)
        layer = metalLayer
        if let problem = check(owe_scene_wallpaper_init_metal(created, Unmanaged.passUnretained(metalLayer).toOpaque(),
                                                              UInt32(parameters.width), UInt32(parameters.height), 0, 0, 1.0), "init_metal") {
            return problem
        }
        // The quality a scene is built with, before the load. Everything but the post-processing
        // level is the engine's own default (Wallpaper Engine's first-run preset "medium").
        // Round 2 of 1.0.0: the client's quality settings (`quality` in `load`, `setQuality`)
        // win over the host's own argument.
        if let wanted = quality ?? (settings.postProcessingUltra ? HostQuality(postProcessing: Int32(OWE_POST_PROCESSING_ULTRA.rawValue)) : nil) {
            var settings = owe_scene_quality(msaa: wanted.msaa, shadows: wanted.shadows, volumetrics: wanted.volumetrics,
                                             reflection: wanted.reflection, post_processing: wanted.postProcessing)
            if let problem = check(owe_scene_wallpaper_set_quality(created, &settings), "set_quality") { return problem }
        }
        // Sound for a scene that reads it follows the host's `audio` setting (off until one came).
        if let problem = check(owe_scene_wallpaper_set_property_bool(created, owe_property_audio_response_enabled(), audioEnabled),
                               "audio_response_enabled") { return problem }
        // Before the load, so that the first frame is drawn at this rate and with these options.
        // A scene that was given none gets no call, as before increment 6.
        let rateGiven = parameters.options.rate.map { $0 != 1 } ?? false
        if rateGiven || EngineOptions(parameters.options) != EngineOptions(),
           let problem = Self.setUserOptions(parameters.options, of: created) { return problem }
        let fps = UInt32(max(1, min(240, parameters.fps.rounded())))
        let volume = Float(min(1, max(0, parameters.options.volume ?? 1)))
        let problem = check(owe_scene_wallpaper_apply_config(created, project.path, assets, cache, fps, false, volume,
                                                             parameters.muted, false, overrides), "apply_config")
        Self.commitLayerChanges()
        return problem
    }

    /// Setting a property of a layer opens an implicit Core Animation transaction on the calling
    /// thread, and the transaction keeps the layer alive until it is committed. A thread with a
    /// run loop commits at the end of each turn; this queue's threads have none, so without this
    /// call every `CAMetalLayer` the host ever made stayed alive until the thread happened to
    /// end, each with an IOSurface notification port (a Mach receive right): one more per load.
    private static func commitLayerChanges() {
        CATransaction.flush()
    }

    /// Ends the engine's scene object and lets the pool go.
    ///
    /// The engine's shutdown joins its threads. A thread that is inside a built-in function of
    /// the script runtime cannot be interrupted, so the shutdown can take as long as that call.
    /// It gets `stopTimeLimit` seconds; after that the host says why and leaves with status 1
    /// (the client starts a new host for the next scene anyway).
    private func stopEngine() {
        board.clear()
        if let scene {
            let limit = settings.stopTimeLimit
            // Leaving anyway (quit, end of input): no error, only the exit.
            let leaving = shuttingDown
            let watchdog = DispatchSource.makeTimerSource(queue: .global(qos: .userInitiated))
            watchdog.schedule(deadline: .now() + limit)
            watchdog.setEventHandler { [output] in
                let text = "the engine did not stop the scene within \(Self.seconds(limit)) s (a scene script is inside a call that cannot be interrupted); the host ends"
                EventOutput.standardError("[fatal] \(text)")
                if !leaving { output.send(.error(text: text, fatal: true)) }
                ExitDoor.leave(leaving ? 0 : 1)
            }
            watchdog.resume()
            autoreleasepool {
                _ = owe_scene_wallpaper_shutdown(scene)
                _ = owe_scene_wallpaper_delete(scene)
            }
            watchdog.cancel()
        }
        scene = nil
        layer = nil
        Self.commitLayerChanges()
        // Empties the engine's table of textures on the old surfaces, so that their memory goes.
        owe_dg_set_output_surface_provider(engineAcquireHook, engineDoneHook, nil)
        // Only now: the engine's render thread was handed these as plain pointers and may have
        // been starting a frame on one of them until its threads were joined above.
        board.releaseRetired()
        pointerEntered = false
        buttons = 0
        // The engine's temporary files (videos copied out of a package) go with the scene.
        if let privateTemporary {
            for name in (try? FileManager.default.contentsOfDirectory(atPath: privateTemporary)) ?? [] {
                try? FileManager.default.removeItem(atPath: (privateTemporary as NSString).appendingPathComponent(name))
            }
        }
    }

    private func unloadScene() {
        audioFeeder.setActive(false)
        if scene != nil || loaded != nil { stopEngine() }
        loaded = nil
        project = nil
        paused = false
        restartHousekeeping()
    }

    /// A host that was killed leaves its `tmp-<pid>` behind; the next host of the same cache
    /// directory removes it. Only names of that exact form whose process no longer exists.
    private static func removeStaleTemporaryDirectories(in cache: String) {
        for name in (try? FileManager.default.contentsOfDirectory(atPath: cache)) ?? [] {
            guard name.hasPrefix("tmp-"), let pid = Int32(name.dropFirst(4)), pid > 0 else { continue }
            if pid == getpid() || (kill(pid, 0) != 0 && errno == ESRCH) {
                try? FileManager.default.removeItem(atPath: (cache as NSString).appendingPathComponent(name))
            }
        }
    }

    // MARK: Requests on a loaded scene

    private func currentClock() -> Double {
        scene != nil ? owe_dg_scene_clock() : board.counters.lastClock
    }

    /// Applies user properties to the running scene. Returns the names whose new value the
    /// engine took but shows only after the next load.
    private func setProperties(_ properties: [String: JSONValue]) -> Result<[String], EngineFailure> {
        guard let scene, let project, var parameters = loaded else { return .failure(EngineFailure("no scene is loaded")) }
        let declared = project.propertyNames
        let unknown = properties.keys.filter { !declared.contains($0) }.sorted()
        guard unknown.isEmpty else {
            return .failure(EngineFailure("the project declares no property named \(unknown.map { "\"\($0)\"" }.joined(separator: ", "))"))
        }
        for (name, value) in properties { parameters.properties[name] = value }
        // The engine takes the whole property state as one flat JSON object and applies it to
        // the running scene on its render thread; nothing is loaded again and the clock goes on.
        let document = ProjectFile.overrideDocument(parameters.properties) ?? "{}"
        signals.forgetPreviews()
        guard owe_scene_wallpaper_set_property_string(scene, owe_property_project_property_preview_json(), document) == 0 else {
            return .failure(EngineFailure("the engine refused the property document: \(Self.lastEngineError())"))
        }
        guard let answer = signals.waitForPreview(timeout: 5) else {
            return .failure(EngineFailure("the engine did not take the property document within 5 s"))
        }
        // Kept for a later resize, which loads with the values in force.
        loaded = parameters
        let names = properties.keys.sorted()
        // A scene without a script runtime has nothing that applies a document: everything waits
        // for the next load. Otherwise the engine names what it reads only while it loads.
        return .success(answer.applied ? names.filter { answer.deferred.contains($0) } : names)
    }

    private func pointer(scene: OpaquePointer, x: Double, y: Double, buttons newButtons: Int) {
        if !pointerEntered {
            _ = owe_scene_wallpaper_mouse_enter(scene, true)
            pointerEntered = true
        }
        _ = owe_scene_wallpaper_mouse_input(scene, x, y)
        // Protocol bit mask: 1 left, 2 right, 4 middle. The engine takes a button index and a state.
        let changed = (newButtons ^ buttons) & 0b111
        for bit in 0..<3 where changed & (1 << bit) != 0 {
            _ = owe_scene_wallpaper_mouse_button(scene, Int32(bit), newButtons & (1 << bit) != 0)
        }
        buttons = newButtons & 0b111
    }

    // MARK: Statistics and keep-alive

    /// While a scene runs, the timer fires every `keepAliveInterval` and writes `stats` whenever a
    /// second passed without any line, and every `statsInterval` regardless. Paused or without a
    /// scene it fires every `statsInterval` only: that line is the host's only wake-up then.
    private func restartHousekeeping() {
        housekeepingTimer?.cancel()
        let running = loaded != nil && !paused
        let interval = running ? SceneHostProtocolVersion.keepAliveInterval : SceneHostProtocolVersion.statsInterval
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + interval, repeating: interval, leeway: .milliseconds(running ? 20 : 200))
        timer.setEventHandler { [weak self] in self?.housekeeping() }
        housekeepingTimer = timer
        timer.resume()

        // The memory watch: often while a scene runs (a script can dirty gigabytes a second), and
        // with the `stats` wake-up otherwise, so that a paused host stays at one wake-up per 2 s.
        memoryTimer?.cancel()
        memoryTimer = nil
        if running {
            let watch = DispatchSource.makeTimerSource(queue: queue)
            watch.schedule(deadline: .now() + Self.memoryWatchInterval, repeating: Self.memoryWatchInterval, leeway: .milliseconds(50))
            watch.setEventHandler { [weak self] in self?.watchMemory() }
            memoryTimer = watch
            watch.resume()
        }
        resetPaceWindow()
    }

    // MARK: Memory

    /// The host's own limit on its physical footprint while a scene is loaded.
    ///
    /// The script runtime's memory limit (64 MiB) bounds the live script heap, not the process,
    /// and nothing bounds what a scene's textures and buffers take. A host that stays above its
    /// budget for `budgetGrace` seconds gives the scene up with a fatal error and exits: that is
    /// the one way the protocol has to tell a client that the scene is gone, and the client then
    /// knows why (its own limit, 1536 MB by default, only says "over budget, killed").
    ///
    /// Tried and dropped (2026-11-18): handing freed memory back with
    /// `malloc_zone_pressure_relief` when the footprint grows. It changed nothing for the case it
    /// was meant for, freed large blocks of the script runtime; engine patch 0006 removes those
    /// at the source instead.
    private func watchMemory() {
        guard !shuttingDown, loaded != nil, settings.footprintBudget > 0 else { return }
        let budget = settings.footprintBudget
        let footprint = ProcessMetrics.physicalFootprint()
        guard footprint > budget else {
            overBudgetSince = nil
            return
        }
        let now = ProcessMetrics.monotonicSeconds()
        guard let since = overBudgetSince else {
            overBudgetSince = now
            return
        }
        if now - since >= Self.budgetGrace {
            fatal("the scene host used \(footprint >> 20) MB of memory for \(Self.seconds(Self.budgetGrace)) s, more than its budget of \(budget >> 20) MB; the scene is given up")
        }
    }

    // MARK: Pace

    private func paceActivity() -> UInt64 {
        // Frames the engine ran to their end plus frames it could not place: a pool that is held
        // from outside makes the engine skip, which is not a slow scene.
        framesCompleted().completed &+ UInt64(max(0, board.counters.skipped))
    }

    private func resetPaceWindow() {
        paceWindowStart = ProcessMetrics.monotonicSeconds()
        paceActivityAtStart = paceActivity()
        paceCPUAtStart = ProcessMetrics.usage(pid: getpid())?.cpuSeconds ?? 0
    }

    /// Tells the client when a running scene completes far fewer frames than were asked for.
    /// The engine's time limit for scripts holds between bytecodes only; a script that is slow
    /// in a way the limit does not catch, or a scene that is simply too heavy, shows here. The
    /// host does not judge it: it writes a `log` warning and the client decides.
    private func watchPace(now: Double) {
        guard let parameters = loaded, !paused, now - paceWindowStart >= Self.slowWindow else { return }
        let seconds = now - paceWindowStart
        let rate = Double(paceActivity() &- paceActivityAtStart) / seconds
        let cpu = ((ProcessMetrics.usage(pid: getpid())?.cpuSeconds ?? paceCPUAtStart) - paceCPUAtStart) / seconds
        resetPaceWindow()
        let asked = max(1, min(240, parameters.fps.rounded()))
        guard rate < asked * Self.slowShare, now - lastPaceWarning >= 30 else { return }
        lastPaceWarning = now
        output.send(.log(level: .warning, text: String(format: "the scene completes %.1f frames per second of the %.0f asked, with the host at %.0f %% of one processor core (a scene script or the scene itself is too slow)", rate, asked, cpu * 100)))
    }

    private func framesCompleted() -> (completed: UInt64, stopReason: UInt32) {
        guard let scene else { return (0, 0) }
        var health = owe_surface_health()
        guard owe_scene_wallpaper_surface_health(UnsafeMutableRawPointer(scene), &health) == 0 else { return (0, 0) }
        return (health.frames_completed, health.stop_reason)
    }

    private func noteProofOfLife() {
        completedAtLastProof = framesCompleted().completed
    }

    private func housekeeping() {
        guard !shuttingDown else { return }
        let now = ProcessMetrics.monotonicSeconds()
        let running = loaded != nil && !paused
        // Paused: the memory watch rides on this wake-up (running, it has its own timer).
        if !running { watchMemory() }
        if running, let scene {
            let health = framesCompleted()
            // The engine stopped drawing after a failure. It stays stopped until the scene is
            // built again, so the host says so and leaves: the client starts another one.
            if health.stopReason != OWE_SURFACE_STOP_RUNNING.rawValue || signals.renderFailureSeen {
                fatal("the engine stopped drawing the scene (\(Self.backendFailure(of: scene)))")
            }
            watchPace(now: now)
            // The keep-alive must prove that the render thread is alive, and this is not the
            // render thread. The proof is the engine's count of frames that ran to their end
            // (also frames that repeat the picture and are not presented): no line is written
            // unless it moved. A stuck render thread makes the host silent, as the protocol wants.
            guard health.completed != completedAtLastProof else { return }
        }
        if settings.reportPortsEvery > 0, now - lastPortReport >= settings.reportPortsEvery - 0.05 {
            lastPortReport = now
            let ports = PortCounts.current()
            output.send(.log(level: .debug, text: "mach ports: total=\(ports.total) send=\(ports.send) receive=\(ports.receive) send-once=\(ports.sendOnce) dead=\(ports.dead)"))
        }
        let sinceStats = now - lastStatsTime
        let silent = now - output.lastWriteTime
        if sinceStats >= SceneHostProtocolVersion.statsInterval - 0.05
            || (running && silent >= SceneHostProtocolVersion.keepAliveInterval - 0.05) {
            if running { noteProofOfLife() }
            sendStats(now: now)
        }
    }

    private func sendStats(now: Double) {
        let counters = board.counters
        let elapsed = max(0.001, now - lastStatsTime)
        let fps = Double(max(0, counters.frames - framesAtLastStats)) / elapsed
        lastStatsTime = now
        framesAtLastStats = counters.frames
        countUnchangedTicks(counters)
        output.send(.stats(StatsEvent(footprint: ProcessMetrics.physicalFootprint(), fps: fps, frames: counters.frames,
                                      skipped: counters.skipped, paused: paused, loaded: loaded != nil,
                                      time: loaded != nil ? currentClock() : 0, unchanged: unchangedTicks,
                                      readsAudio: loaded != nil && signals.readsAudio,
                                      audioFrames: audioFeeder.statistics.frames, audioPeak: Self.spectrumPeak())))
    }

    /// The largest of the 128 values of the engine's current spectrum (0 before any analysis).
    static func spectrumPeak() -> Double {
        var bins = [Float](repeating: 0, count: 128)
        var generation: UInt64 = 0
        guard owe_audio_current_spectrum_128(&bins, 128, &generation) == 0 else { return 0 }
        return Double(bins.max() ?? 0)
    }

    /// Adds the ticks since the last count on which the engine ran a frame to its end and
    /// presented nothing, because the picture would have been the same: frames it completed
    /// that were neither published nor lost. This is what tells a client that a scene in which
    /// nothing moves is alive (`stats.unchanged`); a client that sees no frame and no growth
    /// here has a scene that stopped.
    private func countUnchangedTicks(_ counters: FrameBoard.Counters) {
        guard scene != nil, loaded != nil else { return }
        let completed = framesCompleted().completed
        let ran = completed >= completedAtLastCount ? Int64(clamping: completed - completedAtLastCount) : Int64(clamping: completed)
        let shown = max(0, counters.frames - framesAtLastCount), lost = max(0, counters.skipped - skippedAtLastCount)
        unchangedTicks += max(0, ran - shown - lost)
        completedAtLastCount = completed
        framesAtLastCount = counters.frames
        skippedAtLastCount = counters.skipped
    }

    // MARK: The engine's log

    /// Called on the engine's threads. Everything goes to standard error; errors that happen
    /// while a scene runs also go to the client's log, a few at a time.
    private func engineLogged(_ line: EngineLogLine) {
        let gate = standardErrorGate.pass()
        if gate.heldBefore > 0 { EventOutput.standardError("[engine] \(gate.heldBefore) line(s) left out") }
        if gate.allowed { EventOutput.standardError("[engine \(line.isError ? "error" : "info")] \(line.text)") }
        guard line.isError, !loadInProgress.value else { return }
        let client = clientLogGate.pass()
        if client.heldBefore > 0 { output.send(.log(level: .warning, text: "engine: \(client.heldBefore) more line(s) left out")) }
        // The engine has one level for everything that is not information; most of it is a
        // warning about one object or one script, so that is what the client is told.
        if client.allowed { output.send(.log(level: .warning, text: "engine: \(line.summary)")) }
    }

    static let silenceNote = "the scene responds to sound (it reads the audio spectrum): this host has no audio ring to read (no audio request, or one with enabled false), so the scene is given silence and draws its resting state"
    static let soundNote = "the scene responds to sound (it reads the audio spectrum): this host hands it the sound of the audio ring"

    /// What the load report (or a log line after it) says about a scene that reads the sound:
    /// whether it is delivered.
    private var audioNote: String {
        audioFeeder.delivers && audioEnabled ? Self.soundNote : Self.silenceNote
    }

    /// Called on an engine thread when the scene marks itself as reading the audio spectrum.
    /// During a load the load report says it; afterwards a log line does. Either way a `stats`
    /// line follows at once, so that the client learns `readsAudio` without waiting.
    private func audioAsked() {
        queue.async { [self] in
            guard loaded != nil || loadInProgress.value else { return }
            if !loadInProgress.value, signals.takeAudioRequirement() {
                output.send(.log(level: .info, text: audioNote))
            }
            if loaded != nil, !shuttingDown { sendStats(now: ProcessMetrics.monotonicSeconds()) }
        }
    }

    // MARK: Exit

    private func shutdown(status: Int32) {
        guard !shuttingDown else { return }
        shuttingDown = true
        housekeepingTimer?.cancel()
        memoryTimer?.cancel()
        if scene != nil { stopEngine() }
        loaded = nil
        ExitDoor.leave(status)
    }

    /// Reports a condition the host cannot continue from and exits with status 1.
    private func fatal(_ text: String) -> Never {
        EventOutput.standardError("[fatal] \(text)")
        output.send(.error(text: text, fatal: true))
        ExitDoor.leave(1)
    }
}

/// One run of the engine's parse-only capability probe on a thread of its own.
///
/// The probe is a plain call that returns when it is done, and it cannot be cancelled: it parses
/// the scene and starts its scripts, and a script whose top level sits in a built-in function
/// returns when that function does. The caller waits with a limit; a run that is abandoned
/// finishes by itself and frees what the engine handed out.
final class ProbeRun: @unchecked Sendable {
    struct Result {
        var status: Int32
        /// The probe's JSON answer.
        var text: String?
        /// The engine's error text when `status` is not 0 (read on the probe's thread: the
        /// engine keeps its last error per thread).
        var error: String
    }

    private let condition = NSCondition()
    private var stored: Result?

    init(project: String, assets: String, cache: String?, overrides: String?) {
        let thread = Thread { [self] in
            var answer: UnsafeMutablePointer<CChar>?
            let status = owe_scene_capability_probe(project, assets, cache, overrides, &answer)
            let text = answer.map { String(cString: $0) }
            if let answer { owe_free_string(answer) }
            let error = status == 0 ? "" : (owe_last_error().map { String(cString: $0) } ?? "no reason given")
            condition.lock()
            stored = Result(status: status, text: text, error: error)
            condition.broadcast()
            condition.unlock()
        }
        thread.name = "scenehost.probe"
        // The parser recurses and the script runtime wants 2 MiB of stack for itself.
        thread.stackSize = 8 << 20
        thread.start()
    }

    var result: Result? {
        condition.lock(); defer { condition.unlock() }
        return stored
    }

    /// True when the probe has returned, now or within `seconds`.
    func wait(seconds: Double) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        condition.lock(); defer { condition.unlock() }
        while stored == nil {
            if !condition.wait(until: deadline) { break }
        }
        return stored != nil
    }
}

/// A boolean that several threads read and one writes.
final class ManagedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var stored = false
    var value: Bool {
        lock.lock(); defer { lock.unlock() }
        return stored
    }
    func set(_ new: Bool) {
        lock.lock()
        stored = new
        lock.unlock()
    }
}
