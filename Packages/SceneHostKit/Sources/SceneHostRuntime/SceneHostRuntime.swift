import Foundation
import SceneHostProtocol

/// Command-line options every host built on this runtime understands.
public struct HostOptions: Sendable {
    /// Bootstrap name of the client's rendezvous port (`--rendezvous <name>`).
    public var rendezvousName: String?
    /// `--surface-transport mach-rendezvous|global-id`. The default is the Mach rendezvous.
    public var transport: SurfaceTransportKind = .machRendezvous
    /// `--pool <n>`: surfaces in the pool, 3 to 8.
    public var poolSize = 3
    public var faults = FaultInjection()

    public init() {}

    public static let usage = """
          --rendezvous <name>            bootstrap name the client registered for the surface message
          --surface-transport <kind>     mach-rendezvous (default) or global-id (deprecated fallback)
          --pool <n>                     surfaces in the pool, 3 to 8 (default 3)
        """

    public enum ArgumentError: Error, CustomStringConvertible {
        case missingValue(String)
        case badValue(String, String)
        case noRendezvous

        public var description: String {
            switch self {
            case .missingValue(let option): return "\(option) needs a value"
            case .badValue(let option, let value): return "\(option): cannot use \"\(value)\""
            case .noRendezvous: return "--rendezvous <name> is required for the mach-rendezvous transport"
            }
        }
    }

    /// Takes the options it knows out of `arguments` and returns the rest.
    public static func parse(_ arguments: [String]) throws -> (options: HostOptions, rest: [String]) {
        var options = HostOptions()
        var rest: [String] = []
        var index = 0
        func value(_ option: String) throws -> String {
            index += 1
            guard index < arguments.count else { throw ArgumentError.missingValue(option) }
            return arguments[index]
        }
        while index < arguments.count {
            let argument = arguments[index]
            switch argument {
            case "--rendezvous":
                let name = try value(argument)
                guard !name.isEmpty, name.utf8.count < 128 else { throw ArgumentError.badValue(argument, name) }
                options.rendezvousName = name
            case "--surface-transport":
                let name = try value(argument)
                guard let kind = SurfaceTransportKind(rawValue: name) else { throw ArgumentError.badValue(argument, name) }
                options.transport = kind
            case "--pool":
                let text = try value(argument)
                guard let count = Int(text), (3...8).contains(count) else { throw ArgumentError.badValue(argument, text) }
                options.poolSize = count
            default:
                rest.append(argument)
            }
            index += 1
        }
        if options.transport == .machRendezvous, options.rendezvousName == nil { throw ArgumentError.noRendezvous }
        return (options, rest)
    }
}

/// The host side of protocol v1 for a host written in Swift: reads requests from standard input,
/// writes events to standard output, owns the surface pool, the frame timer, the scene clock and
/// the statistics, and drives a `SceneEngine`.
public final class SceneHostRuntime: @unchecked Sendable {
    private let engine: SceneEngine
    private let options: HostOptions
    private let renderQueue = DispatchQueue(label: "dev.driftglass.scenehost.render", qos: .userInitiated)
    private var output: HostOutput!

    // Everything below is touched only on the render queue.
    private var pool: HostSurfacePool?
    private var generation = 0
    private var loadedParameters: LoadParameters?
    private var paused = false
    private var frameTimer: DispatchSourceTimer?
    private var housekeepingTimer: DispatchSourceTimer?
    private var frameInFlight = false
    private var frameNumber: Int64 = 0
    private var skipped: Int64 = 0
    /// Ticks on which the engine said the picture is unchanged (`stats.unchanged`).
    private var unchanged: Int64 = 0
    /// How fast the scene clock runs (`setRate`, `rate` in `load`).
    private var clockRate: Double = 1
    private var clockAccumulated: Double = 0
    private var clockStartedAt: Double?
    private var lastStatsTime = ProcessMetrics.monotonicSeconds()
    private var framesAtLastStats: Int64 = 0
    private var lastRenderErrorTime: Double = 0
    private var shuttingDown = false

    public init(engine: SceneEngine, options: HostOptions) {
        self.engine = engine
        self.options = options
    }

    /// Writes one raw line to the event channel. Exists for fault injection in the test host.
    public func emitRawLine(_ line: String) {
        output.writeLine(line)
    }

    /// Sends a `log` event and writes the text to standard error.
    public func log(_ level: LogLevel, _ text: String) {
        HostOutput.logToStandardError("[\(level.rawValue)] \(text)")
        output.send(.log(level: level, text: text))
    }

    /// Starts the host and never returns.
    public func run() -> Never {
        output = HostOutput(onClientGone: { [weak self] in
            HostOutput.logToStandardError("[info] the client closed the event channel; exiting")
            self?.exitNow(0)
        })
        if options.faults.ignoreTermination { signal(SIGTERM, SIG_IGN) }
        if options.faults.garbageBeforeHello { output.writeLine("this is not a protocol line {{{") }
        if !options.faults.suppressHello {
            output.send(.hello(HelloEvent(
                protocolVersion: options.faults.helloProtocolVersion ?? SceneHostProtocolVersion.current,
                engine: engine.name, engineVersion: engine.version, pid: Int(getpid()),
                maximumWidth: engine.maximumWidth, maximumHeight: engine.maximumHeight,
                transport: options.transport, takes: engine.takes,
                minimumRate: engine.rateRange?.lowerBound, maximumRate: engine.rateRange?.upperBound)))
        }
        renderQueue.async { self.startHousekeeping() }
        if !options.faults.ignoreEndOfInput { watchParent() }
        let reader = Thread { [self] in readRequests() }
        reader.name = "scenehost.stdin"
        reader.stackSize = 1 << 20
        reader.start()
        dispatchMain()
    }

    // MARK: The client process

    private var parentSource: DispatchSourceProcess?

    /// The second line of defence for "a dead client leaves no host behind". The first is the end
    /// of standard input; this one is the end of the client process itself, which the kernel
    /// reports even when some other process still holds the writing end of the input pipe.
    private func watchParent() {
        let parent = getppid()
        // Adopted by launchd already: the client died before this line.
        guard parent > 1 else {
            HostOutput.logToStandardError("[info] the client process is already gone; exiting")
            _exit(0)
        }
        let source = DispatchSource.makeProcessSource(identifier: parent, eventMask: .exit, queue: .global())
        source.setEventHandler {
            HostOutput.logToStandardError("[info] the client process is gone; exiting")
            _exit(0)
        }
        parentSource = source
        source.resume()
        // It may have died between the two calls above.
        if getppid() != parent { _exit(0) }
    }

    // MARK: Input

    private func readRequests() {
        var framer = LineFramer()
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let count = read(STDIN_FILENO, &buffer, buffer.count)
            if count < 0 && (errno == EINTR || errno == EAGAIN) { continue }
            if count <= 0 { break }
            for output in framer.append(Data(buffer[0..<count])) {
                switch output {
                case .line(let line):
                    renderQueue.async { self.handle(line: line) }
                case .tooLong:
                    renderQueue.async { self.output.send(.error(text: "a request line was longer than \(SceneHostProtocolVersion.maximumLineBytes) bytes and was dropped", fatal: false)) }
                case .notText:
                    renderQueue.async { self.output.send(.error(text: "a request line was not UTF-8 and was dropped", fatal: false)) }
                }
            }
        }
        // End of input: the client closed the pipe or died. The host must not outlive it.
        if options.faults.ignoreEndOfInput {
            HostOutput.logToStandardError("[fault] ignoring the end of input")
            return
        }
        HostOutput.logToStandardError("[info] end of input; exiting")
        renderQueue.async { self.shutdown(status: 0) }
        // The render queue may be stuck (a scene script in an endless loop). Leave anyway.
        DispatchQueue.global().asyncAfter(deadline: .now() + 1.5) { _exit(0) }
    }

    private func handle(line: String) {
        guard !shuttingDown else { return }
        let decoded: (seq: Int, request: HostRequest)
        do {
            decoded = try ProtocolCodec.decodeRequest(line)
        } catch let error as ProtocolError {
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
        if let ignored = options.faults.unansweredRequestType, decoded.request.typeName == ignored {
            HostOutput.logToStandardError("[fault] not answering request \(seq) (\(ignored))")
            return
        }
        func reply(_ error: String? = nil, reload: [String] = []) {
            output.send(.reply(ReplyEvent(seq: seq, ok: error == nil, error: error, reload: reload)))
        }
        switch decoded.request {
        case .load(let parameters):
            reply(load(parameters, seq: seq, keepClock: false))
        case .resize(let width, let height, let fps, let scale):
            guard var parameters = loadedParameters else { return reply("no scene is loaded") }
            parameters.width = width
            parameters.height = height
            if let fps { parameters.fps = fps }
            // Ignored by a host that does not take it, like the same field of a load.
            if let scale { parameters.options.scale = scale }
            reply(load(parameters, seq: seq, keepClock: true))
        case .setProperties(let properties):
            guard loadedParameters != nil else { return reply("no scene is loaded") }
            do {
                try engine.setProperties(properties)
                for (name, value) in properties { loadedParameters?.properties[name] = value }
                // What the running scene cannot show is named, so that the client loads again.
                reply(reload: engine.propertiesNeedingReload(among: properties.keys.sorted()))
            } catch {
                reply("\(error)")
            }
        case .setMuted(let muted):
            guard loadedParameters != nil else { return reply("no scene is loaded") }
            do {
                try engine.setMuted(muted)
                // A later resize loads with the value in force.
                loadedParameters?.muted = muted
                reply()
            } catch {
                reply("\(error)")
            }
        case .setVolume(let volume):
            guard loadedParameters != nil else { return reply("no scene is loaded") }
            guard engine.takes.contains(HostTake.setVolume) else { return reply(Self.notTaken("setVolume")) }
            do {
                try engine.setVolume(volume)
                loadedParameters?.options.volume = volume
                reply()
            } catch {
                reply("\(error)")
            }
        case .setRate(let rate):
            guard loadedParameters != nil else { return reply("no scene is loaded") }
            guard engine.takes.contains(HostTake.setRate) else { return reply(Self.notTaken("setRate")) }
            if let problem = Self.rateProblem(rate, engine: engine) { return reply(problem) }
            let before = clockRate
            setClockRate(rate)
            do {
                try engine.setRate(rate)
                loadedParameters?.options.rate = rate
                reply()
            } catch {
                setClockRate(before)
                reply("\(error)")
            }
        case .setOptions(let wanted):
            guard let parameters = loadedParameters else { return reply("no scene is loaded") }
            let missing = wanted.takesNeeded.filter { !engine.takes.contains($0) }
            guard missing.isEmpty else { return reply(Self.notTaken(missing.joined(separator: ", "))) }
            if let fps = wanted.fps, !(fps >= 1 && fps <= 240) { return reply("the frame rate \(fps) is outside 1...240") }
            var forEngine = wanted
            forEngine.fps = nil
            do {
                if !forEngine.isEmpty { try engine.setOptions(forEngine) }
            } catch {
                return reply("\(error)")
            }
            loadedParameters?.options = parameters.options.merging(forEngine)
            if let fps = wanted.fps, fps != parameters.fps {
                // A new frame rate needs no load: the timer is this runtime's own.
                loadedParameters?.fps = fps
                if !paused { startFrameTimer() }
            }
            reply()
        case .audio(let ring, let enabled):
            // Needs no scene: the setting is the host's and outlives loads.
            guard engine.takes.contains(HostTake.audio) else { return reply(Self.notTaken("audio")) }
            do {
                try engine.setAudio(ring: ring, enabled: enabled)
                reply()
            } catch {
                reply("\(error)")
            }
        case .pause:
            guard loadedParameters != nil else { return reply("no scene is loaded") }
            if !paused {
                paused = true
                stopFrameTimer()
                stopClock()
                engine.setPaused(true)
                restartHousekeeping()
            }
            reply()
        case .resume:
            guard loadedParameters != nil else { return reply("no scene is loaded") }
            if paused {
                paused = false
                engine.setPaused(false)
                startClock()
                startFrameTimer()
                restartHousekeeping()
            }
            reply()
        case .pointer(let x, let y, let buttons):
            guard loadedParameters != nil else { return reply("no scene is loaded") }
            // An engine that does not list `buttons` never sees one, whatever a client sends.
            engine.setPointer(x: min(1, max(0, x)), y: min(1, max(0, y)),
                              buttons: engine.takes.contains(HostTake.buttons) ? buttons & 0b111 : 0)
            reply()
        case .unload:
            unloadScene()
            reply()
        case .quit:
            reply()
            shutdown(status: 0)
        }
    }

    private static func notTaken(_ what: String) -> String {
        "this host does not take \(what)"
    }

    /// Why the engine cannot play at this rate, or nil.
    private static func rateProblem(_ rate: Double, engine: SceneEngine) -> String? {
        guard let range = engine.rateRange, !range.contains(rate) else { return nil }
        return "the rate \(rate) is outside \(range.lowerBound)...\(range.upperBound), which is what this engine plays at"
    }

    /// The largest `time` of a load. A double still resolves a tenth of a microsecond there; far
    /// above it a clock no longer moves at all.
    public static let maximumStartTime: Double = 1_000_000_000

    // MARK: Load

    private static func validate(_ parameters: LoadParameters, engine: SceneEngine) -> String? {
        if parameters.width < 16 || parameters.height < 16 {
            return "the output size \(parameters.width)x\(parameters.height) is too small (at least 16x16)"
        }
        if parameters.width > engine.maximumWidth || parameters.height > engine.maximumHeight {
            return "the output size \(parameters.width)x\(parameters.height) is above the limit of \(engine.maximumWidth)x\(engine.maximumHeight)"
        }
        if !(parameters.fps >= 1 && parameters.fps <= 240) {
            return "the frame rate \(parameters.fps) is outside 1...240"
        }
        if !(parameters.startTime <= maximumStartTime) {
            return "the start time \(parameters.startTime) s is above the limit of \(Int(maximumStartTime)) s"
        }
        if engine.takes.contains(HostTake.setRate), let rate = parameters.options.rate,
           let problem = rateProblem(rate, engine: engine) {
            return problem
        }
        for (label, path) in [("item", Optional(parameters.item)), ("assets", parameters.assets),
                              ("cacheDir", parameters.cacheDirectory), ("storageDir", parameters.storageDirectory)] {
            if let path, !path.hasPrefix("/") { return "\(label) must be an absolute path" }
        }
        return nil
    }

    /// Returns nil on success or the error text for the reply.
    private func load(_ parameters: LoadParameters, seq: Int, keepClock: Bool) -> String? {
        func fail(_ text: String, result: EngineLoadResult? = nil) -> String {
            var event = Self.loadedEvent(seq: seq, from: result ?? .failure(text))
            event.ok = false
            event.error = text
            output.send(.loaded(event))
            return text
        }
        if let problem = Self.validate(parameters, engine: engine) {
            // A refused request leaves what is loaded untouched.
            return fail(problem)
        }
        let wasPaused = keepClock && paused
        let keptClock = keepClock ? sceneTime() : 0
        unloadScene()

        generation += 1
        guard let newPool = HostSurfacePool(generation: generation, width: parameters.width, height: parameters.height,
                                            count: options.poolSize, global: options.transport == .globalID,
                                            widthError: options.faults.surfaceWidthError) else {
            return fail("could not create \(options.poolSize) surfaces of \(parameters.width)x\(parameters.height)")
        }
        let result = engine.load(parameters, surfaces: newPool.surfaces)
        guard result.ok else {
            engine.unload()
            return fail(result.error ?? "the engine could not load the item", result: result)
        }
        // The surfaces are handed over before `loaded` is sent, so that a failed hand-over is
        // reported as a failed load (`loaded` with ok false and the reason), never as a success
        // followed by a failed reply.
        var ids: [UInt32] = []
        switch options.transport {
        case .machRendezvous:
            do {
                try SurfaceSender.send(newPool.surfaces, to: options.rendezvousName ?? "", generation: generation,
                                       width: parameters.width, height: parameters.height)
            } catch {
                engine.unload()
                return fail("the surfaces could not be handed over: \(error)", result: result)
            }
        case .globalID:
            ids = newPool.surfaces.map(\.id)
        }
        output.send(.loaded(Self.loadedEvent(seq: seq, from: result)))
        output.send(.surfaces(SurfacesEvent(generation: generation, count: newPool.surfaces.count,
                                            width: parameters.width, height: parameters.height,
                                            transport: options.transport, ids: ids)))
        pool = newPool
        loadedParameters = parameters
        frameInFlight = false
        clockAccumulated = keepClock ? keptClock : parameters.startTime
        clockStartedAt = nil
        clockRate = engine.takes.contains(HostTake.setRate) ? (parameters.options.rate ?? 1) : 1
        if !keepClock {
            frameNumber = 0
            skipped = 0
            unchanged = 0
            framesAtLastStats = 0
        }
        paused = wasPaused
        if paused {
            engine.setPaused(true)
        } else {
            startClock()
            startFrameTimer()
        }
        restartHousekeeping()
        return nil
    }

    private static func loadedEvent(seq: Int, from result: EngineLoadResult) -> LoadedEvent {
        LoadedEvent(seq: seq, ok: result.ok, error: result.error, diagnostics: result.diagnostics,
                    unresolved: result.unresolved, issues: result.issues, properties: result.properties,
                    sceneWidth: result.sceneWidth, sceneHeight: result.sceneHeight,
                    drawableObjects: result.drawableObjects, layersBuilt: result.layersBuilt)
    }

    private func unloadScene() {
        stopFrameTimer()
        stopClock()
        if loadedParameters != nil { engine.unload() }
        loadedParameters = nil
        pool = nil
        paused = false
        frameInFlight = false
        restartHousekeeping()
    }

    // MARK: Clock

    private func sceneTime() -> Double {
        guard let started = clockStartedAt else { return clockAccumulated }
        return clockAccumulated + (ProcessMetrics.monotonicSeconds() - started) * clockRate
    }

    /// The clock goes on from where it is, at another rate.
    private func setClockRate(_ rate: Double) {
        let running = clockStartedAt != nil
        clockAccumulated = sceneTime()
        clockStartedAt = running ? ProcessMetrics.monotonicSeconds() : nil
        clockRate = rate
    }

    private func startClock() {
        if clockStartedAt == nil { clockStartedAt = ProcessMetrics.monotonicSeconds() }
    }

    private func stopClock() {
        clockAccumulated = sceneTime()
        clockStartedAt = nil
    }

    // MARK: Frames

    private func startFrameTimer() {
        stopFrameTimer()
        guard let parameters = loadedParameters else { return }
        let period = 1.0 / parameters.fps
        let timer = DispatchSource.makeTimerSource(flags: .strict, queue: renderQueue)
        timer.schedule(deadline: .now() + .milliseconds(1), repeating: period, leeway: .milliseconds(1))
        timer.setEventHandler { [weak self, unowned timer] in
            // A timer source does not queue ticks it could not deliver: it reports how many
            // elapsed. Every tick but the last is a frame that came too late and is skipped.
            self?.tick(elapsedTicks: Int64(timer.data))
        }
        frameTimer = timer
        timer.resume()
    }

    private func stopFrameTimer() {
        frameTimer?.cancel()
        frameTimer = nil
    }

    private func tick(elapsedTicks: Int64) {
        guard let pool, !paused, !shuttingDown else { return }
        if elapsedTicks > 1 { skipped += elapsedTicks - 1 }
        // The previous frame is still on the GPU: this one is late by definition.
        if frameInFlight { skipped += 1; return }
        guard let index = pool.acquire() else { skipped += 1; return }
        frameInFlight = true
        let time = sceneTime()
        let started = ProcessMetrics.monotonicSeconds()
        let poolGeneration = pool.generation
        engine.render(surfaceIndex: index, time: time) { [weak self] result in
            let finished = ProcessMetrics.monotonicSeconds()
            guard let self else { return }
            self.renderQueue.async {
                self.frameFinished(result, index: index, generation: poolGeneration, time: time,
                                   milliseconds: (finished - started) * 1000)
            }
        }
    }

    private func frameFinished(_ result: Result<FrameTimings, EngineFailure>, index: Int, generation: Int,
                               time: Double, milliseconds: Double) {
        // A frame that belongs to a pool which is gone (unload, resize) is dropped.
        guard let pool, pool.generation == generation else { return }
        frameInFlight = false
        switch result {
        case .success(let timings) where timings.unchanged:
            // Nothing new to show: no frame, and the tick is counted so that the client can tell
            // a still scene from one that stopped (`stats.unchanged`).
            unchanged += 1
        case .success(let timings):
            frameNumber += 1
            pool.publish(index: index, frame: frameNumber)
            output.send(.frame(FrameEvent(generation: generation, surface: index, frame: frameNumber, time: time,
                                          renderMilliseconds: milliseconds, gpuMilliseconds: timings.gpuMilliseconds)))
        case .failure(let failure):
            skipped += 1
            let now = ProcessMetrics.monotonicSeconds()
            if now - lastRenderErrorTime > 5 {
                lastRenderErrorTime = now
                output.send(.error(text: "frame failed: \(failure.description)", fatal: false))
            }
        }
    }

    // MARK: Statistics and keep-alive

    private func startHousekeeping() {
        restartHousekeeping()
    }

    /// While a scene runs, the timer fires every `keepAliveInterval` and writes `stats` whenever a
    /// second passed without any line, and every `statsInterval` regardless. Paused or without a
    /// scene it fires every `statsInterval` only: that one line is the host's only wake-up then.
    private func restartHousekeeping() {
        housekeepingTimer?.cancel()
        let running = loadedParameters != nil && !paused
        let interval = running ? SceneHostProtocolVersion.keepAliveInterval : SceneHostProtocolVersion.statsInterval
        let timer = DispatchSource.makeTimerSource(queue: renderQueue)
        timer.schedule(deadline: .now() + interval, repeating: interval, leeway: .milliseconds(running ? 20 : 200))
        timer.setEventHandler { [weak self] in self?.housekeeping() }
        housekeepingTimer = timer
        timer.resume()
    }

    private func housekeeping() {
        guard !shuttingDown else { return }
        let now = ProcessMetrics.monotonicSeconds()
        let sinceStats = now - lastStatsTime
        let silent = now - output.lastWriteTime
        if sinceStats >= SceneHostProtocolVersion.statsInterval - 0.05
            || silent >= SceneHostProtocolVersion.keepAliveInterval - 0.05 {
            sendStats(now: now)
        }
    }

    private func sendStats(now: Double) {
        let elapsed = max(0.001, now - lastStatsTime)
        let fps = Double(frameNumber - framesAtLastStats) / elapsed
        lastStatsTime = now
        framesAtLastStats = frameNumber
        let audio = engine.audioStatistics
        output.send(.stats(StatsEvent(footprint: ProcessMetrics.physicalFootprint(), fps: fps, frames: frameNumber,
                                      skipped: skipped, paused: paused, loaded: loadedParameters != nil,
                                      time: sceneTime(), unchanged: unchanged, readsAudio: audio?.readsAudio,
                                      audioFrames: audio?.frames, audioPeak: audio?.peak)))
    }

    // MARK: Exit

    private func shutdown(status: Int32) {
        guard !shuttingDown else { return }
        shuttingDown = true
        stopFrameTimer()
        housekeepingTimer?.cancel()
        if loadedParameters != nil { engine.unload() }
        loadedParameters = nil
        pool = nil
        exitNow(status)
    }

    /// Reports a condition the host cannot continue from and exits with status 1.
    public func fatal(_ text: String) -> Never {
        HostOutput.logToStandardError("[fatal] \(text)")
        output.send(.error(text: text, fatal: true))
        _exit(1)
    }

    private func exitNow(_ status: Int32) {
        // _exit, not exit: static destructors of engine libraries must not run while another
        // thread may still be inside them.
        _exit(status)
    }
}
