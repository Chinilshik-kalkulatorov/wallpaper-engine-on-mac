import AgentCore
import AppKit
import AudioCore
import Foundation
import SceneHostKit

/// Audio response in the agent (docs/02-architecture.md, "Agent: audio response"): demand from
/// the displays, the source that follows it (a synthetic one written by the agent itself, or the
/// audio helper for system sound), the shared ring both write into, the analysis that reads it,
/// the web pages' listeners, what the scene hosts are told (`feed`) and `state.audio`.
///
/// The displays are read through `provider`; the agent calls `refresh()` whenever playback
/// changes (and the hub itself once a second while something is going on, for the 3 s grace and
/// the helper's reports).
///
/// **The ring** (`<run-time directory>/audio/pcm.ring`, 0600, SceneHostKit's layout) is made by
/// the hub for any source but `none`: at `configuration.ring`, else next to the helper's files,
/// else (a hub of a test without a run-time directory) in a private temporary folder that the
/// hub removes at its end. The helper writes system sound into it and the synthetic writer its
/// frames; the hub's analysis reads it like every scene host does.
@MainActor
public final class AudioHub {
    /// One display as the hub needs it.
    public struct Consumer {
        public var display: UInt32
        /// Its wallpaper reads sound and plays (or is about to): it asks for capture.
        public var asking: Bool
        /// The renderer to hand the 128 values to while it plays (a web page with a listener).
        public var listener: (any WallpaperRenderer)?
        /// A scene host it runs, left out of the tap.
        public var hostPid: Int32?

        public init(display: UInt32, asking: Bool, listener: (any WallpaperRenderer)? = nil, hostPid: Int32? = nil) {
            self.display = display
            self.asking = asking
            self.listener = listener
            self.hostPid = hostPid
        }
    }

    public struct Configuration {
        public var source: AudioSourceKind
        public var synthetic: SyntheticAudioSpec?
        /// A `DRIFTGLASS_TEST_AUDIO` that could not be read.
        public var sourceError: String?
        /// The helper, for the system source (nil otherwise).
        public var helper: HelperController?
        /// Where the ring is made. Nil: next to the helper's files, or a private temporary folder.
        public var ring: URL?
        public var log: (String) -> Void
        public var now: () -> TimeInterval

        public init(source: AudioSourceKind, synthetic: SyntheticAudioSpec? = nil, sourceError: String? = nil,
                    helper: HelperController? = nil, ring: URL? = nil, log: @escaping (String) -> Void = { _ in },
                    now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
            self.source = source
            self.synthetic = synthetic
            self.sourceError = sourceError
            self.helper = helper
            self.ring = ring
            self.log = log
            self.now = now
        }
    }

    /// How often the analysis looks for a new block and the listeners are served (the
    /// deliveries themselves are held to 30 a second by `ListenerCadence`).
    public static let tickInterval = 1.0 / 60
    /// Frames older than this mean nothing is captured.
    public static let staleAfter: TimeInterval = 0.25
    /// The capacity of the ring: SceneHostKit's default, 65536 frames (1.37 s at 48 kHz).
    public static let ringCapacity = 65_536

    public let configuration: Configuration
    public var provider: (@MainActor () -> [Consumer])?
    /// Called whenever `feed` changes (the session hands it to every scene renderer).
    public var onFeedChange: (@MainActor (AudioFeed) -> Void)?
    public private(set) var rule: AudioRule = .on
    private var demand = AudioDemand()
    private var cadence = ListenerCadence()
    private var wanted = false
    /// The shared ring, once made.
    public private(set) var ringFile: AudioRingFile?
    private var ringReader: RingBlockReader?
    private var ringTried = false
    /// A temporary folder of this hub's own, removed at its end.
    private var ownedDirectory: URL?
    private var writer: RealTimeWriter?
    private var syntheticMono = false
    private var analyzer: SpectrumAnalyzer?
    private var latest: AudioSpectrum?
    private var latestAt: TimeInterval = -.infinity
    private var tickTimer: Timer?
    private var houseTimer: Timer?
    /// Ends the 3 s grace on time (the housekeeping timer alone would end it up to 1 s late).
    private var graceTimer: Timer?
    private var graceTimerEnds: TimeInterval?
    public private(set) var deliveries = 0
    private var listenerCount = 0
    private var lastError: String?
    private var stopped = false
    private var lastFeed: AudioFeed?
    /// Spectra analysed since the agent started (for the tests).
    public private(set) var spectra = 0

    public init(configuration: Configuration) {
        self.configuration = configuration
        if let error = configuration.sourceError { lastError = error }
    }

    private var now: TimeInterval { configuration.now() }

    // MARK: The ring

    /// The path of the ring, once it was made.
    public var ringPath: String? { ringFile?.path }

    /// What the scene hosts are told: the ring, and whether sound is handed on now.
    public var feed: AudioFeed {
        AudioFeed(ring: ringFile?.path, enabled: rule == .on && wanted && ringFile != nil)
    }

    /// Makes the ring once, for any source but none. A failure is said in `lastError`; the source
    /// then has nowhere to write, and every consumer hears silence.
    private func prepareRing() {
        guard !ringTried, configuration.source != .none else { return }
        ringTried = true
        let url: URL
        if let ring = configuration.ring {
            url = ring
        } else if let helper = configuration.helper {
            url = helper.files.ring
        } else {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("dg-audio-\(getpid())-\(UUID().uuidString.prefix(8))", isDirectory: true)
            ownedDirectory = folder
            url = folder.appendingPathComponent("pcm.ring")
        }
        do {
            try AudioFiles(ring: url).prepare()
            let made: AudioRingFile
            do {
                made = try AudioRingFile.create(at: url.path, sampleRate: 48_000, capacityFrames: Self.ringCapacity)
            } catch {
                throw SyntheticAudioError("\(error)")
            }
            ringReader = try RingBlockReader(path: url.path)
            ringFile = made
            configuration.helper?.useRing(made)
            configuration.log("audio: the ring is \(url.path) (\(Self.ringCapacity) frames)")
        } catch {
            ringFile = nil
            ringReader = nil
            lastError = "[ring] the audio ring \(url.path) could not be made: \(error)"
            configuration.log("audio: \(lastError ?? "")")
        }
    }

    // MARK: Demand

    /// At the agent's start: the ring is made, and what an earlier helper last reported (the
    /// permission it read) is known before anything asks for sound.
    public func start() {
        prepareRing()
        configuration.helper?.poll()
        refresh()
    }

    /// The rule `audio` changed (or was read at start).
    public func setRule(_ rule: AudioRule) {
        guard rule != self.rule else { return }
        self.rule = rule
        configuration.log("audio: the rule audio is \(rule.rawValue)")
        refresh()
    }

    /// Looks at the displays again: demand, the source, the timers, the feed of the hosts.
    public func refresh() {
        guard !stopped else { return }
        prepareRing()
        let consumers = provider?() ?? []
        let asking = consumers.filter(\.asking).map(\.display)
        let before = demand.displays
        let wantedNow = demand.update(rule: rule == .on, asking: asking, now: now)
        if demand.displays != before {
            configuration.log("audio: " + (asking.isEmpty ? "no display asks for sound"
                : "display(s) \(demand.displays.map(String.init).joined(separator: ", ")) ask for sound"))
        }
        listenerCount = consumers.filter { $0.listener != nil }.count
        if wantedNow != wanted {
            wanted = wantedNow
            configuration.log("audio: capture \(wantedNow ? "wanted" : "no longer wanted") (source \(configuration.source.rawValue))")
            applyWanted(consumers: consumers)
        } else if wanted, configuration.source == .system {
            configuration.helper?.setWanted(true, excludePids: consumers.compactMap(\.hostPid))
        }
        updateTimers()
        announceFeed()
    }

    private func announceFeed() {
        let current = feed
        guard current != lastFeed else { return }
        lastFeed = current
        configuration.log("audio: the scene hosts are told ring \(current.ring ?? "none"), " + (current.enabled ? "sound on" : "silence"))
        onFeedChange?(current)
    }

    private func applyWanted(consumers: [Consumer]) {
        switch configuration.source {
        case .testTone, .testSweep, .testFile:
            if wanted { startSynthetic() } else { stopSynthetic() }
        case .system:
            configuration.helper?.setWanted(wanted, excludePids: consumers.compactMap(\.hostPid))
        case .none:
            break
        }
    }

    private func startSynthetic() {
        guard writer == nil, let spec = configuration.synthetic, let ringFile else { return }
        do {
            let generator = try spec.makeGenerator(sampleRate: 48_000)
            syntheticMono = generator.isMono
            let made = RealTimeWriter(generator: generator, sink: RingSink(file: ringFile), sampleRate: 48_000)
            writer = made
            made.start()
        } catch {
            lastError = "the synthetic source could not be made: \(error)"
            configuration.log("audio: \(lastError ?? "")")
        }
    }

    private func stopSynthetic() {
        writer?.stop()
        writer = nil
    }

    private func updateTimers() {
        // The listeners have work while there are any, with or without a ring (no source, or a
        // ring that could not be made: they get the zeros once a second); the analysis while
        // frames may arrive in a ring (capture is wanted).
        let ticking = listenerCount > 0 || (ringReader != nil && (wanted || writer != nil))
        if ticking, tickTimer == nil {
            let timer = Timer(timeInterval: Self.tickInterval, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
            timer.tolerance = 0.002
            RunLoop.main.add(timer, forMode: .common)
            tickTimer = timer
        } else if !ticking, let timer = tickTimer {
            timer.invalidate()
            tickTimer = nil
        }
        let helperBusy = configuration.helper.map { $0.state == .starting || $0.state == .running } ?? false
        // `graceEnds` stays set after the grace is over (until demand comes back): only a grace
        // that still runs counts.
        let graceRuns = demand.graceEnds.map { $0 > now } ?? false
        let housekeeping = wanted || graceRuns || helperBusy
        if housekeeping, houseTimer == nil {
            let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.housekeep() }
            }
            timer.tolerance = 0.1
            RunLoop.main.add(timer, forMode: .common)
            houseTimer = timer
        } else if !housekeeping, let timer = houseTimer {
            timer.invalidate()
            houseTimer = nil
        }
        // Capture stops 3 s after the last demand ended, not at the next housekeeping second.
        if graceRuns, let ends = demand.graceEnds {
            if graceTimerEnds != ends {
                graceTimer?.invalidate()
                graceTimerEnds = ends
                let timer = Timer(timeInterval: max(0, ends - now) + 0.005, repeats: false) { [weak self] _ in
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        self.graceTimer = nil
                        self.graceTimerEnds = nil
                        self.refresh()
                    }
                }
                timer.tolerance = 0.01
                RunLoop.main.add(timer, forMode: .common)
                graceTimer = timer
            }
        } else if let timer = graceTimer {
            timer.invalidate()
            graceTimer = nil
            graceTimerEnds = nil
        }
    }

    private func housekeep() {
        configuration.helper?.poll()
        refresh()
    }

    // MARK: Analysis and delivery

    /// True while frames arrive in the ring (a writer runs and wrote within `staleAfter`).
    private var framesArrive: Bool {
        guard let status = ringReader?.status, status.running, status.generation != 0,
              let age = status.secondsSinceLastWrite else { return false }
        return age < Self.staleAfter
    }

    /// Whether the source had two channels: a synthetic generator says so, the helper reports
    /// its tap's channels.
    private var sourceIsStereo: Bool {
        switch configuration.source {
        case .system: return configuration.helper?.report?.channels != 1
        default: return !syntheticMono
        }
    }

    private func analyzer(for rate: Int) -> SpectrumAnalyzer {
        if let analyzer, analyzer.sampleRate == Double(rate) { return analyzer }
        let made = SpectrumAnalyzer(sampleRate: Double(rate))
        analyzer = made
        return made
    }

    /// Analyses the newest whole block in the ring, when there is a new one; returns true for a
    /// new spectrum.
    private func analyzeNext() -> Bool {
        guard let ringReader else { return false }
        guard let block = ringReader.nextBlock(blockFrames: { [unowned self] rate in self.analyzer(for: rate).blockFrames }) else { return false }
        let analyzer = analyzer(for: block.sampleRate)
        guard block.frames.count >= analyzer.blockFrames * 2 else { return false }
        latest = block.frames.withUnsafeBufferPointer { analyzer.analyze(interleaved: $0.baseAddress!, stereo: sourceIsStereo) }
        latestAt = now
        spectra += 1
        return true
    }

    private func tick() {
        let fresh = analyzeNext()
        let listeners = (provider?() ?? []).compactMap(\.listener)
        // A page that is no longer served (its wallpaper's option `audio` went off) gets
        // silence once. A page is only ever called, never asked: without this its visualiser
        // would stand still at the last spectrum it got (review of round 2). A page that left
        // because it is held or gone drops the call itself.
        let left = served.filter { old in !listeners.contains { $0 === old } }
        for renderer in left { renderer.deliverAudio(Self.zeros) }
        deliveries += left.count
        served = listeners
        if listeners.count != listenerCount {
            listenerCount = listeners.count
            updateTimers()
        }
        guard !listeners.isEmpty else { return }
        let capturing = rule == .on && framesArrive
        switch cadence.decide(now: now, fresh: fresh && rule == .on, capturing: capturing) {
        case .spectrum?:
            let values = AudioShaping.shaped(latest?.web128 ?? Self.zeros, gain: captureGain, threshold: captureThreshold)
            for listener in listeners { listener.deliverAudio(values) }
            deliveries += listeners.count
        case .zeros?:
            for listener in listeners { listener.deliverAudio(Self.zeros) }
            deliveries += listeners.count
        case nil:
            break
        }
    }

    static let zeros = [Float](repeating: 0, count: 128)
    /// The listeners the last tick served.
    private var served: [any WallpaperRenderer] = []

    /// The rules `audioGain` and `audioThreshold` (round 2 of 1.0.0): what the values web pages
    /// get are shaped with (`AudioShaping`). Scene hosts read the ring themselves, unshaped.
    private var captureGain = AgentRules.defaultAudioGain
    private var captureThreshold = 0.0

    public func setCapture(gain: Int, threshold: Double) {
        captureGain = gain
        captureThreshold = threshold
    }

    // MARK: Status, permission, end

    /// `state.audio`.
    public func status() -> AudioStatus {
        let helper = configuration.helper
        var status = AudioStatus(rule: rule.rawValue, permission: AudioPermission.unknown.rawValue, source: configuration.source.rawValue,
                                 capturing: false, helper: HelperController.State.notRunning.rawValue)
        status.demand = demand.displays
        status.wanted = wanted
        status.listeners = listenerCount
        status.deliveries = deliveries
        status.ring = ringFile?.path
        let ring = ringReader?.status
        switch configuration.source {
        case .system:
            if let helper {
                status.helper = helper.state.rawValue
                status.helperPid = helper.state == .notRunning ? nil : helper.pid
                status.permission = helper.permission.rawValue
                status.capturing = helper.capturing && wanted
                if let report = helper.report, helper.state != .notRunning {
                    status.sampleRate = report.sampleRate
                    status.channels = report.channels
                    status.rebuilds = report.rebuilds
                    status.frames = report.frames
                }
                status.lastError = helper.lastError
            }
        case .testTone, .testSweep, .testFile:
            status.capturing = writer != nil && framesArrive
            if writer != nil, let ring, ring.sampleRate > 0 {
                status.sampleRate = Double(ring.sampleRate)
                status.channels = syntheticMono ? 1 : 2
            }
            status.frames = ring?.framesWritten ?? 0
        case .none:
            break
        }
        if status.capturing, let latest, now - latestAt < Self.staleAfter * 2 {
            status.level = Double(latest.peak)
        }
        if status.lastError == nil { status.lastError = lastError }
        status.gain = captureGain
        status.threshold = captureThreshold
        status.shapes = ["web"]
        return status
    }

    /// `audio-permission`: the helper asks (the system prompt) and the answer comes back. Never
    /// for an agent the interlock keeps away from system sound.
    public func requestPermission() async -> Failure? {
        guard configuration.source == .system, let helper = configuration.helper else {
            return Failure(.audioUnavailable, "this agent does not touch system sound (source \(configuration.source.rawValue)): "
                + "only the owner's own agent, whose run-time directory is the application's folder, starts the audio helper "
                + "and asks for the permission")
        }
        switch await helper.requestPermission() {
        case .answered(let permission):
            configuration.log("audio: the permission request answered \(permission.rawValue)")
            return nil
        case .refused(let reason):
            configuration.log("audio: the permission could not be asked for: \(reason)")
            return Failure(.audioUnavailable, reason)
        }
    }

    /// The agent ends: the source stops and the helper is told to end (it also watches the
    /// agent's process). A temporary folder of the hub's own goes.
    public func shutdown() {
        guard !stopped else { return }
        stopped = true
        stopSynthetic()
        configuration.helper?.shutdown()
        tickTimer?.invalidate()
        tickTimer = nil
        served = []
        houseTimer?.invalidate()
        houseTimer = nil
        graceTimer?.invalidate()
        graceTimer = nil
        if let ownedDirectory {
            ringReader = nil
            ringFile = nil
            try? FileManager.default.removeItem(at: ownedDirectory)
        }
    }
}

/// Starts the audio helper through LaunchServices (`NSWorkspace.openApplication`): never as the
/// agent's child, which would make the agent its responsible code for macOS's privacy service.
/// A new instance every time (a request for the permission next to a capture helper), without
/// activation, without a recent-items entry.
@MainActor
public final class WorkspaceHelperLauncher: HelperLauncher {
    public init() {}

    public func launch(application: URL, arguments: [String], completion: @escaping @MainActor (Result<Int32, Error>) -> Void) {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.arguments = arguments
        configuration.activates = false
        configuration.addsToRecentItems = false
        configuration.createsNewApplicationInstance = true
        configuration.promptsUserIfNeeded = false
        NSWorkspace.shared.openApplication(at: application, configuration: configuration) { running, error in
            let pid = running?.processIdentifier
            let failure = error.map { $0.localizedDescription }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    if let pid, pid > 0 {
                        completion(.success(pid))
                    } else {
                        completion(.failure(LaunchFailure(description: failure ?? "LaunchServices gave no process")))
                    }
                }
            }
        }
    }

    public func isRunning(pid: Int32) -> Bool {
        kill(pid, 0) == 0 || errno == EPERM
    }

    struct LaunchFailure: LocalizedError {
        let description: String
        var errorDescription: String? { description }
    }
}

/// Where the audio helper application is: `DRIFTGLASS_AUDIO_HELPER` (the path of an `.app`), or
/// `Contents/Helpers/Driftglass Audio.app` of the application the agent belongs to.
public enum AudioHelperLocator {
    public static let variable = "DRIFTGLASS_AUDIO_HELPER"
    public static let bundleName = "Driftglass Audio.app"

    public static func application(appBundle: URL?, environment: [String: String]) -> URL? {
        if let path = environment[variable], path.hasPrefix("/") {
            return FileManager.default.fileExists(atPath: path) ? URL(fileURLWithPath: path) : nil
        }
        guard let appBundle else { return nil }
        let helper = appBundle.appendingPathComponent("Contents/Helpers", isDirectory: true).appendingPathComponent(bundleName)
        return FileManager.default.fileExists(atPath: helper.path) ? helper : nil
    }
}
