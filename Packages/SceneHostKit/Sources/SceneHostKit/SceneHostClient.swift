import Darwin
import Foundation
import IOSurface
@_exported import SceneHostProtocol
@_exported import SceneHostAudio

/// One frame as the client hands it to whoever displays it.
///
/// The surface stays valid for as long as the value is kept, but its pixels are only guaranteed
/// to be this frame until the next frame has been delivered: after that the host may draw into it
/// again unless someone else marked it in use (`SceneSurfaceLayer` does that for what it shows).
public struct SceneFrame: @unchecked Sendable {
    public let surface: IOSurfaceRef
    public let generation: Int
    public let surfaceIndex: Int
    public let number: Int64
    public let sceneTime: Double
    public let renderMilliseconds: Double
    public let gpuMilliseconds: Double
    public var width: Int { IOSurfaceGetWidth(surface) }
    public var height: Int { IOSurfaceGetHeight(surface) }
}

/// Why a host process is gone.
public enum SceneHostExit: Sendable, Equatable, CustomStringConvertible {
    /// The client ended it (`terminate`).
    case requested
    /// It left by itself with this exit status.
    case exited(status: Int32)
    /// It was killed by this signal that the client did not send.
    case crashed(signal: Int32)
    /// It stopped sending lines and was killed.
    case hung(silentSeconds: Double)
    /// It kept running but did not answer a request in time, and was killed. `request` names the
    /// request type and its `seq`.
    case unanswered(request: String, seconds: Double)
    /// It broke the protocol (text says how) and was killed.
    case protocolViolation(String)
    /// It reported a fatal error.
    case fatalError(String)
    /// Its physical footprint went above the client's limit (`Configuration.footprintLimit`), and
    /// it was killed.
    case overBudget(footprintBytes: UInt64, limitBytes: UInt64)
    /// It could not be started.
    case startFailed(String)

    public var description: String {
        switch self {
        case .requested: return "ended on request"
        case .exited(let status): return "exited by itself with status \(status)"
        case .crashed(let signal): return "crashed with signal \(signal)"
        case .hung(let seconds): return String(format: "hung: no line for %.1f s, killed", seconds)
        case .unanswered(let request, let seconds):
            return String(format: "no reply to %@ for %.1f s, killed", request, seconds)
        case .protocolViolation(let text): return "protocol violation: \(text)"
        case .fatalError(let text): return "fatal error: \(text)"
        case .overBudget(let footprint, let limit):
            return "used \(footprint / 1_048_576) MB of memory, more than the \(limit / 1_048_576) MB a scene host may use, killed"
        case .startFailed(let text): return "could not start: \(text)"
        }
    }
}

public enum SceneHostClientError: Error, CustomStringConvertible {
    case alreadyStarted
    case notRunning
    /// The host is gone; the request did not complete.
    case hostEnded(SceneHostExit)
    /// The host answered a request with an error text.
    case requestFailed(String)
    /// A load or resize failed. The event carries what the host reported.
    case loadFailed(LoadedEvent)
    /// The request could not be queued because the host is not reading its input and too much
    /// is already waiting to be written to it.
    case inputBlocked
    /// The encoded request is longer than the protocol's line limit. Nothing was sent.
    case requestTooLarge(bytes: Int)
    /// Arrays and objects in the request nest deeper than the protocol allows. Nothing was sent.
    case requestTooDeep(depth: Int)

    public var description: String {
        switch self {
        case .alreadyStarted: return "the client was already started"
        case .notRunning: return "no host is running"
        case .hostEnded(let exit): return "the host is gone (\(exit))"
        case .requestFailed(let text): return text
        case .loadFailed(let event): return event.error ?? "the load failed"
        case .inputBlocked: return "the host is not reading its input"
        case .requestTooLarge(let bytes):
            return "the request is \(bytes) bytes long, the protocol allows \(SceneHostProtocolVersion.maximumLineBytes); nothing was sent"
        case .requestTooDeep(let depth):
            return "the request nests \(depth) levels deep, the protocol allows \(SceneHostProtocolVersion.maximumNestingDepth); nothing was sent"
        }
    }
}

public struct SceneHostStatistics: Sendable, Equatable {
    /// `frame` events read from the host.
    public var framesReceived: Int64 = 0
    /// Frames handed to `onFrame`.
    public var framesDelivered: Int64 = 0
    /// Frames dropped because a newer one arrived before the delivery queue took them.
    public var framesDroppedLate: Int64 = 0
    /// Frames dropped because the host had already started to reuse the surface.
    public var framesDroppedStale: Int64 = 0
    /// Surface messages that reached the rendezvous port from a process other than the host and
    /// were discarded (README section 5.1).
    public var foreignSurfaceMessages = 0
    /// For how many seconds every surface of the pool has been marked in use, so that the host
    /// finds none to draw into; 0 while at least one is free. A surface is in use while this
    /// client holds a frame in it, while a layer shows it, and while anything else has it (the
    /// window server, a screen capture). Sampled four times a second.
    public var poolExhaustedSeconds: Double = 0
    /// Surfaces in the pool; 0 before the first load.
    public var poolSurfaces = 0
    /// How many of them were marked in use at the last sample (four times a second), by anyone:
    /// this client, a layer, the window server, a screen capture. With a client that shows one
    /// frame it is 1, briefly 2 while a new frame is handed over, and more only while something
    /// outside holds a surface.
    public var surfacesInUse = 0
    /// The last `stats` event of the host.
    public var host: StatsEvent?
}

/// Runs one scene host process and speaks protocol v1 with it.
///
/// Thread-safe. Set the handlers before `start`. Handlers are called on the delivery queue given
/// to `init`, one at a time. The host is ended on `terminate`, on a fatal error, on a protocol
/// violation, and when it stops sending lines; it also ends by itself when this process dies,
/// because its standard input closes.
public final class SceneHostClient: @unchecked Sendable {
    public struct Configuration: Sendable {
        public var executable: URL
        /// Extra arguments for the host, after the ones the client adds itself.
        public var arguments: [String] = []
        public var transport: SurfaceTransportKind = .machRendezvous
        /// Longest wait for `hello` after the start.
        public var helloTimeout: TimeInterval = 10
        /// Longest silence while a `load` or `resize` is being answered, and the longest wait for
        /// its reply.
        public var loadTimeout: TimeInterval = 60
        /// Longest wait for the reply to any other request. Requests are answered in order, so the
        /// wait counts from when the request was sent or the request before it was answered,
        /// whichever is later. A host that misses it is killed (`SceneHostExit.unanswered`).
        public var requestTimeout: TimeInterval = 10
        /// Longest silence otherwise. The host writes at least one line per second while a scene
        /// runs and one every two seconds otherwise.
        public var hangTimeout: TimeInterval = 5
        /// How long `terminate` waits for a clean exit before SIGTERM, and again before SIGKILL.
        public var terminationGrace: TimeInterval = 1
        /// Most physical footprint (what Activity Monitor calls "Memory") the host may have, in
        /// bytes; a host above it is killed and reported as `SceneHostExit.overBudget`. Nil: no
        /// limit. It is read twenty times a second while the host may be working (from its start,
        /// while a `load` or `resize` is being answered, while a scene plays) and four times a
        /// second while it is paused or has no scene.
        public var footprintLimit: UInt64? = SceneHostClient.defaultFootprintLimit
        /// File that receives the host's standard error. Nil: it shares this process's.
        public var standardErrorFile: URL?
        /// Environment of the host. Nil: this process's.
        public var environment: [String: String]?

        public init(executable: URL) {
            self.executable = executable
        }
    }

    /// 1536 MiB. A scene script that allocates in a loop grew a host to 25 GB in 28 s on the
    /// 8 GB Mac this was written for before the kernel chose a process to kill (measured in the
    /// review of increment 3); the largest synthetic scene needs under 500 MB.
    public static let defaultFootprintLimit: UInt64 = 1536 * 1_048_576

    public let configuration: Configuration
    private let deliveryQueue: DispatchQueue
    private let queue = DispatchQueue(label: "dev.driftglass.scenehost.client")

    // Handlers. Guarded by `handlerLock`.
    private let handlerLock = NSLock()
    private var frameHandler: (@Sendable (SceneFrame) -> Void)?
    private var statsHandler: (@Sendable (StatsEvent) -> Void)?
    private var logHandler: (@Sendable (LogLevel, String) -> Void)?
    private var errorHandler: (@Sendable (String) -> Void)?
    private var exitHandler: (@Sendable (SceneHostExit) -> Void)?

    public var onFrame: (@Sendable (SceneFrame) -> Void)? {
        get { handlerLock.withLock { frameHandler } }
        set { handlerLock.withLock { frameHandler = newValue } }
    }
    public var onStats: (@Sendable (StatsEvent) -> Void)? {
        get { handlerLock.withLock { statsHandler } }
        set { handlerLock.withLock { statsHandler = newValue } }
    }
    /// `log` events of the host.
    public var onLog: (@Sendable (LogLevel, String) -> Void)? {
        get { handlerLock.withLock { logHandler } }
        set { handlerLock.withLock { logHandler = newValue } }
    }
    /// `error` events that are not fatal.
    public var onError: (@Sendable (String) -> Void)? {
        get { handlerLock.withLock { errorHandler } }
        set { handlerLock.withLock { errorHandler = newValue } }
    }
    /// Called once when the host process is gone, whatever the reason.
    public var onExit: (@Sendable (SceneHostExit) -> Void)? {
        get { handlerLock.withLock { exitHandler } }
        set { handlerLock.withLock { exitHandler = newValue } }
    }

    // State. Touched only on `queue`, except where a lock is named.
    private enum Phase { case idle, awaitingHello, ready, ended }
    private var phase = Phase.idle
    private var pid: pid_t = 0
    /// True once `waitpid` collected the host. After that the process id may belong to anyone.
    private var reaped = false
    private var inputDescriptor: Int32 = -1          // we write, the host reads
    /// Bytes of whole request lines not yet written to the host. A line is always queued whole
    /// and written to the end, so the host never sees half a request followed by the next one.
    private var outbox: [UInt8] = []
    private var outboxSent = 0
    /// Exists only while the outbox waits for the pipe to accept more.
    private var writeSource: DispatchSourceWrite?
    private var outputDescriptor: Int32 = -1         // the host writes, we read
    private var readSource: DispatchSourceRead?
    private var processSource: DispatchSourceProcess?
    private var watchdog: DispatchSourceTimer?
    /// Reads the footprint between the rounds of the watchdog. Exists while the host may be
    /// working: a script that allocates in a loop takes gigabytes per second (measured: from 114
    /// to 903 MB between two rounds of the watchdog, a quarter of a second apart).
    private var footprintTimer: DispatchSourceTimer?
    /// The `seq` of the last request that makes the host work (`load`, `resize`, `resume`).
    private var lastWakingSequence = 0
    private var rendezvous: SurfaceRendezvous?
    private var framer = LineFramer()
    private var lastLineTime = ProcessMetrics.monotonicSeconds()
    private var nextSequence = 1
    private var lastReplyTime: Double = 0
    private var plannedExit: SceneHostExit?
    private var exitResult: SceneHostExit?
    private var helloContinuation: CheckedContinuation<HelloEvent, Error>?
    private var exitWaiters: [CheckedContinuation<SceneHostExit, Never>] = []
    private var helloEvent: HelloEvent?

    private struct Pending {
        var type: String
        var isLong: Bool
        var queuedAt: Double
        var loaded: LoadedEvent?
        var completion: (Result<(ReplyEvent, LoadedEvent?), Error>) -> Void
    }
    private var pending: [Int: Pending] = [:]

    private var surfaces: [SurfaceHandle] = []
    private var surfaceGeneration = -1
    /// Since when every surface of the pool has been in use; nil while one is free.
    private var poolExhaustedSince: Double?

    // Frame hand-over between `queue` and the delivery queue. Guarded by `frameLock`.
    private let frameLock = NSLock()
    private var waitingFrame: SceneFrame?
    private var deliveredFrame: SceneFrame?
    private var deliveryScheduled = false
    private var counters = SceneHostStatistics()
    private var publishedPID: pid_t = 0

    public init(configuration: Configuration, deliveryQueue: DispatchQueue = .main) {
        self.configuration = configuration
        self.deliveryQueue = deliveryQueue
    }

    deinit {
        // Last line of defence: a host must never outlive its client object.
        if pid > 0, !reaped {
            kill(pid, SIGKILL)
            var status: Int32 = 0
            while waitpid(pid, &status, 0) < 0 && errno == EINTR {}
        }
        readSource?.cancel()
        processSource?.cancel()
        watchdog?.cancel()
        footprintTimer?.cancel()
        closeInput()
        releaseFrameHolds()
    }

    public var statistics: SceneHostStatistics { frameLock.withLock { counters } }

    /// Process id of the host, or nil before the start and after the end.
    public var hostPID: Int32? { frameLock.withLock { publishedPID > 0 ? publishedPID : nil } }

    // MARK: Start

    /// Starts the host and waits for its `hello`.
    public func start() async throws -> HelloEvent {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                guard self.phase == .idle else { return continuation.resume(throwing: SceneHostClientError.alreadyStarted) }
                do {
                    try self.spawn()
                } catch {
                    self.phase = .ended
                    let exit = SceneHostExit.startFailed("\(error)")
                    self.exitResult = exit
                    self.notifyExit(exit)
                    return continuation.resume(throwing: SceneHostClientError.hostEnded(exit))
                }
                self.phase = .awaitingHello
                self.helloContinuation = continuation
            }
        }
    }

    private struct SpawnError: Error, CustomStringConvertible {
        var description: String
    }

    private func spawn() throws {
        var arguments = [configuration.executable.path]
        switch configuration.transport {
        case .machRendezvous:
            let rendezvous = try SurfaceRendezvous()
            self.rendezvous = rendezvous
            arguments += ["--rendezvous", rendezvous.name]
        case .globalID:
            arguments += ["--surface-transport", SurfaceTransportKind.globalID.rawValue]
        }
        arguments += configuration.arguments

        var toHost: [Int32] = [-1, -1], fromHost: [Int32] = [-1, -1]
        guard pipe(&toHost) == 0 else { throw SpawnError(description: "pipe: \(String(cString: strerror(errno)))") }
        guard pipe(&fromHost) == 0 else {
            close(toHost[0]); close(toHost[1])
            throw SpawnError(description: "pipe: \(String(cString: strerror(errno)))")
        }
        // Our ends must not leak into any child, or the host would never see its input close.
        for descriptor in toHost + fromHost { _ = fcntl(descriptor, F_SETFD, FD_CLOEXEC) }

        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_adddup2(&actions, toHost[0], STDIN_FILENO)
        posix_spawn_file_actions_adddup2(&actions, fromHost[1], STDOUT_FILENO)
        if let file = configuration.standardErrorFile {
            posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, file.path, O_WRONLY | O_CREAT | O_APPEND, 0o600)
        } else {
            posix_spawn_file_actions_addinherit_np(&actions, STDERR_FILENO)
        }
        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        // Only the three descriptors named above reach the host.
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT))

        let environment = configuration.environment ?? ProcessInfo.processInfo.environment
        var argv: [UnsafeMutablePointer<CChar>?] = arguments.map { strdup($0) } + [nil]
        var envp: [UnsafeMutablePointer<CChar>?] = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer {
            for pointer in argv { free(pointer) }
            for pointer in envp { free(pointer) }
        }
        var child: pid_t = 0
        let result = posix_spawn(&child, configuration.executable.path, &actions, &attributes, &argv, &envp)
        close(toHost[0])
        close(fromHost[1])
        guard result == 0 else {
            close(toHost[1]); close(fromHost[0])
            rendezvous = nil
            throw SpawnError(description: "\(configuration.executable.path): \(String(cString: strerror(result)))")
        }
        pid = child
        frameLock.withLock { publishedPID = child }
        inputDescriptor = toHost[1]
        outputDescriptor = fromHost[0]
        // Writing to a host that died must fail with EPIPE, never raise SIGPIPE in this process;
        // and a host that does not read must not block us.
        _ = fcntl(inputDescriptor, F_SETNOSIGPIPE, 1)
        _ = fcntl(inputDescriptor, F_SETFL, fcntl(inputDescriptor, F_GETFL) | O_NONBLOCK)
        _ = fcntl(outputDescriptor, F_SETFL, fcntl(outputDescriptor, F_GETFL) | O_NONBLOCK)

        let processSource = DispatchSource.makeProcessSource(identifier: child, eventMask: .exit, queue: queue)
        processSource.setEventHandler { [weak self] in self?.processExited() }
        self.processSource = processSource
        processSource.resume()

        let descriptor = outputDescriptor
        let readSource = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
        readSource.setEventHandler { [weak self] in self?.readAvailable() }
        readSource.setCancelHandler { close(descriptor) }
        self.readSource = readSource
        readSource.resume()

        lastLineTime = ProcessMetrics.monotonicSeconds()
        let watchdog = DispatchSource.makeTimerSource(queue: queue)
        watchdog.schedule(deadline: .now() + 0.25, repeating: 0.25, leeway: .milliseconds(50))
        watchdog.setEventHandler { [weak self] in self?.checkSilence() }
        self.watchdog = watchdog
        watchdog.resume()
        watchFootprintClosely(true)
    }

    private static let footprintInterval: DispatchTimeInterval = .milliseconds(50)

    /// Starts or stops the close watch on the host's footprint (`Configuration.footprintLimit`).
    private func watchFootprintClosely(_ closely: Bool) {
        guard closely else {
            footprintTimer?.cancel()
            footprintTimer = nil
            return
        }
        guard footprintTimer == nil, configuration.footprintLimit != nil, pid > 0, !reaped, plannedExit == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + Self.footprintInterval, repeating: Self.footprintInterval, leeway: .milliseconds(10))
        timer.setEventHandler { [weak self] in
            guard let self, self.phase == .awaitingHello || self.phase == .ready, self.plannedExit == nil else { return }
            _ = self.isOverBudget()
        }
        footprintTimer = timer
        timer.resume()
    }

    // MARK: Requests

    // The order of requests. A request is queued for the host at the moment its method is
    // called, on the caller's own thread or actor: every `async` method below takes the caller's
    // isolation (`#isolation`) instead of moving to the global executor first, and `post` is not
    // asynchronous at all. So requests made one after another from one actor or one thread reach
    // the host in that order. (They used not to: `pause()` and `resume()` called from two tasks
    // of the main actor each hopped to the global executor before they queued their line, and
    // could arrive as resume, pause: a host paused for good behind a client that believed it
    // was playing. Seen once in the agent's tests.)

    /// Loads an item. Returns what the host reported; throws `loadFailed` with the same report
    /// when the load did not succeed.
    @discardableResult
    public func load(_ parameters: LoadParameters, isolation: isolated (any Actor)? = #isolation) async throws -> LoadedEvent {
        try Self.loadResult(try await send(.load(parameters), isolation: isolation))
    }

    /// Changes the output size (and optionally the frame rate). The host answers like a load.
    /// `scale` only for a host that takes it (`HostTake.scale`).
    @discardableResult
    public func resize(width: Int, height: Int, fps: Double? = nil, scale: Double? = nil,
                       isolation: isolated (any Actor)? = #isolation) async throws -> LoadedEvent {
        try Self.loadResult(try await send(.resize(width: width, height: height, fps: fps, scale: scale), isolation: isolation))
    }

    /// What a `load` or `resize` came to, from the outcome `post` reports: the host's report, or
    /// the error the `async` methods throw.
    public static func loadResult(_ outcome: (reply: ReplyEvent, loaded: LoadedEvent?)) throws -> LoadedEvent {
        let (reply, loaded) = outcome
        if reply.ok, let loaded, loaded.ok { return loaded }
        if let loaded, !loaded.ok { throw SceneHostClientError.loadFailed(loaded) }
        // The engine loaded, but the request failed afterwards (a host that reports `loaded`
        // before it hands the surfaces over): the reply has the reason.
        throw SceneHostClientError.requestFailed(reply.error ?? "the request failed")
    }

    /// Changes user properties of the running scene. Returns the names the engine took but
    /// cannot show until the scene is loaded again (empty for most properties and engines).
    @discardableResult
    public func setProperties(_ properties: [String: JSONValue],
                              isolation: isolated (any Actor)? = #isolation) async throws -> [String] {
        let (reply, _) = try await send(.setProperties(properties), isolation: isolation)
        guard reply.ok else { throw SceneHostClientError.requestFailed(reply.error ?? "the request failed") }
        return reply.reload
    }

    /// Switches the scene's own sound off or on while it runs. Throws `requestFailed` when the
    /// host cannot (an engine without live sound control, or a host without the request).
    public func setMuted(_ muted: Bool, isolation: isolated (any Actor)? = #isolation) async throws {
        try await simple(.setMuted(muted), isolation: isolation)
    }

    /// Loudness of the scene's own sound, 0 to 1. Throws `requestFailed` when the host does not
    /// take it (`hello.takes` says beforehand).
    public func setVolume(_ volume: Double, isolation: isolated (any Actor)? = #isolation) async throws {
        try await simple(.setVolume(volume), isolation: isolation)
    }

    /// How fast the scene clock runs. Throws `requestFailed` when the host does not take it or
    /// the rate is outside what its engine plays at.
    public func setRate(_ rate: Double, isolation: isolated (any Actor)? = #isolation) async throws {
        try await simple(.setRate(rate), isolation: isolation)
    }

    /// Changes `scaling`, `background`, `flip`, `scale` and `fps` of the running scene: the
    /// values that are given. Throws `requestFailed` when the host takes one of them not.
    public func setOptions(_ options: SceneOptions, isolation: isolated (any Actor)? = #isolation) async throws {
        try await simple(.setOptions(options), isolation: isolation)
    }

    /// Sound for a scene that reads it (increment 6, `HostTake.audio`): the absolute path of the
    /// audio ring, or nil, and whether the scene may hear it. Needs no loaded scene; the host
    /// keeps it across loads. Throws `requestFailed` when the host does not take it or cannot
    /// open the ring (the reply says why).
    public func setAudio(ring: String?, enabled: Bool, isolation: isolated (any Actor)? = #isolation) async throws {
        try await simple(.audio(ring: ring, enabled: enabled), isolation: isolation)
    }

    public func pause(isolation: isolated (any Actor)? = #isolation) async throws { try await simple(.pause, isolation: isolation) }
    public func resume(isolation: isolated (any Actor)? = #isolation) async throws { try await simple(.resume, isolation: isolation) }
    public func unload(isolation: isolated (any Actor)? = #isolation) async throws { try await simple(.unload, isolation: isolation) }

    /// Forwards the pointer. Does not wait for the answer; a failure is not reported.
    public func pointer(x: Double, y: Double, buttons: Int = 0) {
        queue.async {
            guard self.phase == .ready else { return }
            _ = self.write(.pointer(x: x, y: y, buttons: buttons), isLong: false) { _ in }
        }
    }

    /// Forwards the pointer and waits for the host's answer.
    public func pointerAndWait(x: Double, y: Double, buttons: Int = 0,
                               isolation: isolated (any Actor)? = #isolation) async throws {
        try await simple(.pointer(x: x, y: y, buttons: buttons), isolation: isolation)
    }

    private func simple(_ request: HostRequest, isolation: isolated (any Actor)? = #isolation) async throws {
        let (reply, _) = try await send(request, isolation: isolation)
        guard reply.ok else { throw SceneHostClientError.requestFailed(reply.error ?? "the request failed") }
    }

    private func send(_ request: HostRequest,
                      isolation: isolated (any Actor)? = #isolation) async throws -> (reply: ReplyEvent, loaded: LoadedEvent?) {
        try await withCheckedThrowingContinuation(isolation: isolation) { continuation in
            post(request) { continuation.resume(with: $0) }
        }
    }

    /// Queues a request for the host before it returns, from whatever thread calls it, and
    /// reports the outcome to `completion` on the client's own queue: the host's reply (which
    /// may say `ok: false`) with the `loaded` event of a `load` or `resize`, or the error when
    /// the request did not get a reply (`hostEnded`, `notRunning`, `inputBlocked`, ...). For code
    /// that is not asynchronous and for requests whose order matters: two calls reach the host in
    /// the order they were made. `quit` is not for this: use `terminate`.
    public func post(_ request: HostRequest,
                     completion: @escaping @Sendable (Result<(reply: ReplyEvent, loaded: LoadedEvent?), Error>) -> Void) {
        let isLong: Bool
        switch request {
        case .load, .resize: isLong = true
        default: isLong = false
        }
        queue.async {
            switch self.phase {
            case .ready:
                let finish: (Result<(ReplyEvent, LoadedEvent?), Error>) -> Void = { result in
                    completion(result.map { (reply: $0.0, loaded: $0.1) })
                }
                if let error = self.write(request, isLong: isLong, completion: finish) {
                    completion(.failure(error))
                }
            case .ended:
                completion(.failure(SceneHostClientError.hostEnded(self.exitResult ?? .requested)))
            case .idle, .awaitingHello:
                completion(.failure(SceneHostClientError.notRunning))
            }
        }
    }

    /// Most bytes that may wait for a host that does not read, about four requests of the
    /// largest size. Beyond that a new request is refused with `inputBlocked`.
    private static let outboxLimit = 4 * SceneHostProtocolVersion.maximumLineBytes + 4096

    /// Queues one request and writes as much of it as the pipe takes now; the rest follows when
    /// the pipe has room. Returns an error when the request was not queued; in that case the
    /// completion is not kept.
    private func write(_ request: HostRequest, isLong: Bool,
                       completion: @escaping (Result<(ReplyEvent, LoadedEvent?), Error>) -> Void) -> Error? {
        if plannedExit != nil || inputDescriptor < 0 {
            return SceneHostClientError.hostEnded(exitResult ?? plannedExit ?? .requested)
        }
        // Checked before encoding: the encoder recurses once per level.
        let depth = request.nestingDepth
        guard depth <= SceneHostProtocolVersion.maximumNestingDepth else {
            return SceneHostClientError.requestTooDeep(depth: depth)
        }
        let seq = nextSequence
        nextSequence += 1
        let line = Array(ProtocolCodec.encode(request: request, seq: seq).utf8)
        guard line.count <= SceneHostProtocolVersion.maximumLineBytes else {
            // The host would drop it without a reply.
            return SceneHostClientError.requestTooLarge(bytes: line.count)
        }
        guard outbox.count - outboxSent + line.count + 1 <= Self.outboxLimit else {
            return SceneHostClientError.inputBlocked
        }
        if outboxSent > 0, outboxSent >= outbox.count / 2 {
            outbox.removeFirst(outboxSent)
            outboxSent = 0
        }
        outbox.append(contentsOf: line)
        outbox.append(0x0A)
        pending[seq] = Pending(type: request.typeName, isLong: isLong, queuedAt: ProcessMetrics.monotonicSeconds(),
                               loaded: nil, completion: completion)
        // From here on the host may run engine code and scene scripts again.
        switch request {
        case .load, .resize, .resume:
            lastWakingSequence = seq
            watchFootprintClosely(true)
        default:
            break
        }
        flushOutbox()
        return nil
    }

    /// Writes queued bytes until the pipe is full. When the host has closed its input (it is
    /// exiting), the bytes are dropped: the process source reports the exit to every waiting
    /// request, and the request deadline covers a host that closed its input and stays.
    private func flushOutbox() {
        guard inputDescriptor >= 0 else {
            outbox = []
            outboxSent = 0
            return
        }
        while outboxSent < outbox.count {
            let written = outbox[outboxSent...].withUnsafeBytes { Darwin.write(inputDescriptor, $0.baseAddress, $0.count) }
            if written > 0 {
                outboxSent += written
            } else if written < 0 && errno == EINTR {
                continue
            } else if written < 0 && errno == EAGAIN {
                watchForRoom()
                return
            } else {
                outbox = []
                outboxSent = 0
                break
            }
        }
        outbox.removeAll(keepingCapacity: outbox.count <= 64 * 1024)
        outboxSent = 0
        writeSource?.cancel()
        writeSource = nil
    }

    private func watchForRoom() {
        guard writeSource == nil, inputDescriptor >= 0 else { return }
        let source = DispatchSource.makeWriteSource(fileDescriptor: inputDescriptor, queue: queue)
        source.setEventHandler { [weak self] in self?.flushOutbox() }
        writeSource = source
        source.resume()
    }

    // MARK: Reading

    private func readAvailable() {
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while phase != .ended {
            let count = read(outputDescriptor, &buffer, buffer.count)
            if count < 0 && errno == EINTR { continue }
            if count <= 0 {
                // 0: the host closed its output (it is exiting; the process source follows).
                // EAGAIN: nothing more for now.
                if count == 0 { readSource?.cancel(); readSource = nil }
                return
            }
            for output in framer.append(Data(buffer[0..<count])) {
                switch output {
                case .line(let line): handle(line: line)
                case .tooLong: violation("a line longer than \(SceneHostProtocolVersion.maximumLineBytes) bytes")
                case .notText: violation("a line that is not UTF-8")
                }
            }
        }
    }

    private func handle(line: String) {
        guard plannedExit == nil else { return }
        lastLineTime = ProcessMetrics.monotonicSeconds()
        let event: HostEvent
        do {
            event = try ProtocolCodec.decodeEvent(line)
        } catch {
            return violation("unreadable line (\(error)): \(line.prefix(120))")
        }
        if phase == .awaitingHello {
            guard case .hello(let hello) = event else { return violation("the first line was not hello") }
            guard hello.protocolVersion == SceneHostProtocolVersion.current else {
                return violation("the host speaks protocol \(hello.protocolVersion), this client \(SceneHostProtocolVersion.current)")
            }
            guard hello.transport == configuration.transport else {
                return violation("the host uses the \(hello.transport.rawValue) transport, asked for \(configuration.transport.rawValue)")
            }
            guard hello.pid == Int(pid) else {
                return violation("hello names process \(hello.pid), the host is process \(pid)")
            }
            phase = .ready
            helloEvent = hello
            helloContinuation?.resume(returning: hello)
            helloContinuation = nil
            return
        }
        switch event {
        case .hello:
            violation("a second hello")
        case .reply(let reply):
            guard let entry = pending.removeValue(forKey: reply.seq) else {
                return violation("a reply to request \(reply.seq), which was never sent or already answered")
            }
            lastReplyTime = ProcessMetrics.monotonicSeconds()
            // Paused or without a scene, and nothing sent since that would change it: the host
            // only writes its statistics now, and the watchdog's four readings a second are enough.
            if reply.ok, reply.seq > lastWakingSequence, entry.type == "pause" || entry.type == "unload" {
                watchFootprintClosely(false)
            }
            entry.completion(.success((reply, entry.loaded)))
        case .loaded(let loaded):
            guard pending[loaded.seq] != nil else { return violation("a loaded event for request \(loaded.seq), which is not waiting") }
            pending[loaded.seq]?.loaded = loaded
        case .surfaces(let announcement):
            receiveSurfaces(announcement)
        case .frame(let frame):
            receiveFrame(frame)
        case .stats(let stats):
            frameLock.withLock { counters.host = stats }
            // The host says itself whether it is working; nothing is on its way that changes it.
            if pending.isEmpty { watchFootprintClosely(stats.loaded && !stats.paused) }
            if let handler = onStats { deliveryQueue.async { handler(stats) } }
        case .log(let level, let text):
            if let handler = onLog { deliveryQueue.async { handler(level, text) } }
        case .error(let text, let fatal):
            if fatal {
                plannedExit = .fatalError(text)
                // The host leaves by itself after a fatal error; make sure of it.
                queue.asyncAfter(deadline: .now() + configuration.terminationGrace) { [weak self] in
                    self?.signalHost(SIGKILL)
                }
            } else if let handler = onError {
                deliveryQueue.async { handler(text) }
            }
        case .unknown:
            break
        }
    }

    private func receiveSurfaces(_ announcement: SurfacesEvent) {
        guard announcement.generation > surfaceGeneration else {
            return violation("surface generation \(announcement.generation) after \(surfaceGeneration)")
        }
        guard (3...16).contains(announcement.count) else { return violation("a pool of \(announcement.count) surfaces (3 to 16 are allowed)") }
        guard announcement.transport == configuration.transport else {
            return violation("surfaces by \(announcement.transport.rawValue), asked for \(configuration.transport.rawValue)")
        }
        do {
            let received: [SurfaceHandle]
            switch announcement.transport {
            case .machRendezvous:
                guard let rendezvous else { return violation("no rendezvous port") }
                defer {
                    let foreign = rendezvous.foreignMessages
                    frameLock.withLock { counters.foreignSurfaceMessages = foreign }
                }
                received = try rendezvous.receive(generation: announcement.generation, count: announcement.count,
                                                  width: announcement.width, height: announcement.height,
                                                  sender: pid, timeout: 5)
            case .globalID:
                received = try GlobalSurfaceLookup.lookup(ids: announcement.ids, width: announcement.width,
                                                          height: announcement.height)
            }
            // Frames of the old pool that were not delivered yet are dropped with it.
            let stale = frameLock.withLock { () -> SceneFrame? in
                let frame = waitingFrame
                waitingFrame = nil
                return frame
            }
            if let stale { IOSurfaceDecrementUseCount(stale.surface) }
            surfaces = received
            surfaceGeneration = announcement.generation
            poolExhaustedSince = nil
        } catch {
            violation("the surfaces of generation \(announcement.generation) could not be obtained: \(error)")
        }
    }

    private func receiveFrame(_ event: FrameEvent) {
        // A frame of a pool that was replaced meanwhile is not an error, only late.
        guard event.generation == surfaceGeneration else {
            if event.generation > surfaceGeneration { violation("a frame of generation \(event.generation) before its surfaces") }
            return
        }
        guard surfaces.indices.contains(event.surface) else { return violation("a frame in surface \(event.surface), the pool has \(surfaces.count)") }
        let surface = surfaces[event.surface].surface
        // Mark first, then check the stamp: the mirror image of what the host does before it
        // draws (stamp "drawing" first, then check the mark). One of the two always notices.
        IOSurfaceIncrementUseCount(surface)
        guard SceneSurface.frameNumber(surface) == event.frame else {
            IOSurfaceDecrementUseCount(surface)
            frameLock.withLock {
                counters.framesReceived += 1
                counters.framesDroppedStale += 1
            }
            return
        }
        let frame = SceneFrame(surface: surface, generation: event.generation, surfaceIndex: event.surface,
                               number: event.frame, sceneTime: event.time,
                               renderMilliseconds: event.renderMilliseconds, gpuMilliseconds: event.gpuMilliseconds)
        var replaced: SceneFrame?
        var schedule = false
        frameLock.withLock {
            counters.framesReceived += 1
            replaced = waitingFrame
            waitingFrame = frame
            if replaced != nil { counters.framesDroppedLate += 1 }
            if !deliveryScheduled {
                deliveryScheduled = true
                schedule = true
            }
        }
        if let replaced { IOSurfaceDecrementUseCount(replaced.surface) }
        if schedule { deliveryQueue.async { [weak self] in self?.deliverWaitingFrame() } }
    }

    /// Runs on the delivery queue.
    private func deliverWaitingFrame() {
        var frame: SceneFrame?
        frameLock.withLock {
            frame = waitingFrame
            waitingFrame = nil
            deliveryScheduled = false
        }
        guard let frame else { return }
        if let handler = onFrame { handler(frame) }
        var previous: SceneFrame?
        frameLock.withLock {
            previous = deliveredFrame
            deliveredFrame = frame
            counters.framesDelivered += 1
        }
        // The frame before this one is released only now, after the handler had the chance to
        // show the new one.
        if let previous { IOSurfaceDecrementUseCount(previous.surface) }
    }

    private func releaseFrameHolds() {
        var held: [SceneFrame] = []
        frameLock.withLock {
            if let frame = waitingFrame { held.append(frame) }
            if let frame = deliveredFrame { held.append(frame) }
            waitingFrame = nil
            deliveredFrame = nil
        }
        for frame in held { IOSurfaceDecrementUseCount(frame.surface) }
    }

    // MARK: Watchdog

    private func checkSilence() {
        guard phase == .awaitingHello || phase == .ready, plannedExit == nil else { return }
        checkPool()
        if isOverBudget() { return }
        let silent = ProcessMetrics.monotonicSeconds() - lastLineTime
        let limit: TimeInterval
        if phase == .awaitingHello {
            limit = configuration.helloTimeout
        } else if pending.values.contains(where: { $0.isLong }) {
            limit = configuration.loadTimeout
        } else {
            limit = configuration.hangTimeout
        }
        if silent > limit {
            plannedExit = .hung(silentSeconds: silent)
            signalHost(SIGKILL)
            return
        }
        // A host that writes lines but does not answer is not silent, so the oldest request has
        // a deadline of its own. Requests are answered in order: the oldest one is the one the
        // host is working on, and its wait starts when the one before it was answered.
        guard phase == .ready, let (seq, oldest) = pending.min(by: { $0.key < $1.key }) else { return }
        let waited = ProcessMetrics.monotonicSeconds() - max(oldest.queuedAt, lastReplyTime)
        let allowed = oldest.isLong ? configuration.loadTimeout : configuration.requestTimeout
        guard waited > allowed else { return }
        plannedExit = .unanswered(request: "\(oldest.type) (seq \(seq))", seconds: waited)
        signalHost(SIGKILL)
    }

    /// Notes how many surfaces are in use and for how long the host has had none to draw into
    /// (`surfacesInUse`, `poolExhaustedSeconds`).
    private func checkPool() {
        let now = ProcessMetrics.monotonicSeconds()
        let inUse = surfaces.reduce(0) { $0 + (IOSurfaceIsInUse($1.surface) ? 1 : 0) }
        if !surfaces.isEmpty, inUse == surfaces.count {
            if poolExhaustedSince == nil { poolExhaustedSince = now }
        } else {
            poolExhaustedSince = nil
        }
        let seconds = poolExhaustedSince.map { now - $0 } ?? 0
        let count = surfaces.count
        frameLock.withLock {
            counters.poolExhaustedSeconds = seconds
            counters.poolSurfaces = count
            counters.surfacesInUse = inUse
        }
    }

    /// Kills a host whose physical footprint is above the limit; true when it did. A scene script
    /// can allocate without end, also during a load (the engine's first frame runs the scripts),
    /// where the silence limit is a minute: nothing else would stop it before the kernel does.
    /// Called by the watchdog (four times a second, always) and by the close watch (twenty times
    /// a second while the host may be working).
    private func isOverBudget() -> Bool {
        guard let limit = configuration.footprintLimit, pid > 0, !reaped,
              let usage = ProcessMetrics.usage(pid: pid), usage.physicalFootprint > limit else { return false }
        plannedExit = .overBudget(footprintBytes: usage.physicalFootprint, limitBytes: limit)
        signalHost(SIGKILL)
        watchFootprintClosely(false)
        return true
    }

    private func violation(_ text: String) {
        guard plannedExit == nil, exitResult == nil else { return }
        plannedExit = .protocolViolation(text)
        signalHost(SIGKILL)
    }

    /// Signals the host, unless it was already collected (its process id may be reused then).
    private func signalHost(_ signal: Int32) {
        guard pid > 0, !reaped else { return }
        kill(pid, signal)
    }

    // MARK: End

    /// Ends the host: asks it to quit, closes its input, and escalates to SIGTERM and SIGKILL if
    /// it does not leave. Returns when the process is gone and reaped. Safe to call repeatedly
    /// and after the host ended by itself.
    @discardableResult
    public func terminate() async -> SceneHostExit {
        await withCheckedContinuation { (continuation: CheckedContinuation<SceneHostExit, Never>) in
            queue.async {
                if let exit = self.exitResult { return continuation.resume(returning: exit) }
                guard self.phase != .idle else {
                    self.phase = .ended
                    self.exitResult = .requested
                    return continuation.resume(returning: .requested)
                }
                self.exitWaiters.append(continuation)
                self.beginEnding()
            }
        }
    }

    /// On `queue`: asks a running host to quit, closes its input and schedules SIGTERM and
    /// SIGKILL for one that stays. Does nothing when the host is already on its way out.
    private func beginEnding() {
        guard phase == .awaitingHello || phase == .ready, exitResult == nil, plannedExit == nil else { return }
        if phase == .ready { _ = write(.quit, isLong: false) { _ in } }
        plannedExit = .requested
        closeInput()
        let grace = configuration.terminationGrace
        queue.asyncAfter(deadline: .now() + grace) { [weak self] in self?.signalHost(SIGTERM) }
        queue.asyncAfter(deadline: .now() + grace * 2) { [weak self] in self?.signalHost(SIGKILL) }
    }

    /// Starts ending the host exactly as `terminate` does and returns at once, for a caller that
    /// cannot wait (code that is not asynchronous). `onExit` and `waitForExit` report the end.
    public func beginTermination() {
        queue.async { self.beginEnding() }
    }

    /// Kills the host with SIGKILL before this call returns, without waiting for anything and
    /// without relying on the host: for a client process that is about to exit itself, where a
    /// host that ignores the end of its input (and of its parent) would otherwise stay behind as
    /// an orphan. The exit is reported as `requested`. Does nothing when no host is running.
    public func killNow() {
        // Queued before the signal is sent, so it runs before the exit is looked at.
        queue.async {
            if self.phase != .idle, self.exitResult == nil, self.plannedExit == nil { self.plannedExit = .requested }
        }
        // `publishedPID` is cleared under this lock before the process is collected, so the
        // process id cannot have been given to another process yet.
        frameLock.withLock {
            if publishedPID > 0 { kill(publishedPID, SIGKILL) }
        }
    }

    /// Waits until the host process is gone, without ending it.
    public func waitForExit() async -> SceneHostExit {
        await withCheckedContinuation { (continuation: CheckedContinuation<SceneHostExit, Never>) in
            queue.async {
                if let exit = self.exitResult { return continuation.resume(returning: exit) }
                self.exitWaiters.append(continuation)
            }
        }
    }

    /// Closes the host's input; queued bytes that were not written yet are dropped (the host
    /// reads end of file and exits either way).
    private func closeInput() {
        outbox = []
        outboxSent = 0
        guard inputDescriptor >= 0 else { return }
        let descriptor = inputDescriptor
        inputDescriptor = -1
        if let source = writeSource {
            // The descriptor is closed only once the source watching it is gone.
            writeSource = nil
            source.setCancelHandler { close(descriptor) }
            source.cancel()
        } else {
            close(descriptor)
        }
    }

    private func processExited() {
        guard exitResult == nil else { return }
        // Before the process is collected: from here on nobody signals this process id (`killNow`).
        frameLock.withLock { publishedPID = 0 }
        var status: Int32 = 0
        var result: pid_t
        repeat { result = waitpid(pid, &status, 0) } while result < 0 && errno == EINTR
        reaped = true
        // Whatever the host still wrote before it died is read first, so that a fatal error text
        // or a last reply is not lost.
        if readSource != nil { readAvailable() }

        let exit: SceneHostExit
        if let plannedExit {
            exit = plannedExit
        } else if result == pid, status & 0x7F != 0 {
            exit = .crashed(signal: status & 0x7F)                  // WIFSIGNALED / WTERMSIG
        } else if result == pid {
            exit = .exited(status: (status >> 8) & 0xFF)            // WEXITSTATUS
        } else {
            exit = .exited(status: -1)
        }
        let wasAwaitingHello = phase == .awaitingHello
        phase = .ended
        exitResult = exit
        processSource?.cancel()
        processSource = nil
        readSource?.cancel()
        readSource = nil
        watchdog?.cancel()
        watchdog = nil
        watchFootprintClosely(false)
        closeInput()
        rendezvous = nil
        surfaces = []
        releaseFrameHolds()

        if wasAwaitingHello {
            helloContinuation?.resume(throwing: SceneHostClientError.hostEnded(exit))
            helloContinuation = nil
        }
        let waiting = pending
        pending = [:]
        for entry in waiting.values { entry.completion(.failure(SceneHostClientError.hostEnded(exit))) }
        let waiters = exitWaiters
        exitWaiters = []
        for waiter in waiters { waiter.resume(returning: exit) }
        notifyExit(exit)
    }

    private func notifyExit(_ exit: SceneHostExit) {
        if let handler = onExit { deliveryQueue.async { handler(exit) } }
    }
}
