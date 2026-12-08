import Foundation
import SceneHostProtocol

/// What an engine reports about a load. The runtime turns it into the `loaded` event.
public struct EngineLoadResult {
    public var ok: Bool
    /// Why the load failed. Required when `ok` is false.
    public var error: String?
    public var diagnostics: [String] = []
    public var unresolved: [String] = []
    public var issues: [LoadIssue] = []
    public var properties: [DeclaredProperty] = []
    public var sceneWidth: Int?
    public var sceneHeight: Int?
    public var drawableObjects: Int?
    public var layersBuilt: Int?

    public init(ok: Bool, error: String? = nil) {
        self.ok = ok
        self.error = error
    }

    public static func failure(_ error: String) -> EngineLoadResult {
        EngineLoadResult(ok: false, error: error)
    }
}

public struct FrameTimings: Sendable {
    /// GPU execution time in milliseconds, zero when it cannot be measured.
    public var gpuMilliseconds: Double
    /// True when the engine found that the picture of the last frame is still the right one and
    /// drew nothing into the surface: the runtime publishes no frame and counts the tick in
    /// `stats.unchanged`.
    public var unchanged: Bool
    public init(gpuMilliseconds: Double = 0, unchanged: Bool = false) {
        self.gpuMilliseconds = gpuMilliseconds
        self.unchanged = unchanged
    }
}

public struct EngineFailure: Error, Sendable, CustomStringConvertible {
    public var description: String
    public init(_ description: String) { self.description = description }
}

/// What a renderer has to provide to become a scene host. The runtime owns the protocol, the
/// surface pool, the frame timer, the scene clock and the statistics.
///
/// Every method is called on the runtime's render queue, one at a time. `render` may finish on
/// another thread; it reports through its completion handler, exactly once.
public protocol SceneEngine: AnyObject {
    var name: String { get }
    var version: String { get }
    /// Largest output the engine accepts.
    var maximumWidth: Int { get }
    var maximumHeight: Int { get }

    /// Loads an item and prepares to draw into `surfaces` (all of the size in `parameters`).
    /// Anything loaded before is gone when this returns, whether it succeeds or not.
    func load(_ parameters: LoadParameters, surfaces: [SurfaceHandle]) -> EngineLoadResult

    /// Draws the scene at `time` into the surface with this index.
    func render(surfaceIndex: Int, time: Double,
                completion: @escaping @Sendable (Result<FrameTimings, EngineFailure>) -> Void)

    func setProperties(_ properties: [String: JSONValue]) throws
    /// Asked right after a `setProperties` that succeeded: which of these properties the running
    /// scene cannot show (the engine reads them only while it loads). The runtime names them in
    /// the reply (`reload`), and the client loads again. The default says none.
    func propertiesNeedingReload(among names: [String]) -> [String]
    /// Switches the scene's own sound off or on while the scene runs. Throws when the engine
    /// cannot (the default); the client then loads again with the new value.
    func setMuted(_ muted: Bool) throws
    /// The pointer over the picture, 0 to 1 from the top left. `buttons` is the bit mask of the
    /// protocol (1 left, 2 right, 4 middle) for an engine that lists `HostTake.buttons` in
    /// `takes`, and always 0 for one that does not.
    func setPointer(x: Double, y: Double, buttons: Int)
    /// Told after the frame timer stopped or before it starts again (for sound).
    func setPaused(_ paused: Bool)
    func unload()

    // The optional parts of protocol v1 (increment 4). Every one has a default.

    /// The optional parts this host takes (`HostTake` names), announced in `hello`. The runtime
    /// refuses a request for a part that is not listed. The default lists `fps`, which the
    /// runtime does itself (it owns the frame timer). An engine adds what it implements:
    /// `setMuted`, `setVolume`, `setRate` (the runtime runs the scene clock at the rate and tells
    /// the engine), `scaling`, `flip`, `scale`, `buttons` (it does something with a mouse button
    /// handed to `setPointer`).
    var takes: [String] { get }
    /// The rates the engine can play at, when it has limits; announced in `hello`.
    var rateRange: ClosedRange<Double>? { get }
    /// Loudness of the scene's own sound, 0 to 1. Only called when `takes` lists `setVolume`.
    func setVolume(_ volume: Double) throws
    /// The scene clock runs at this rate from now on (the runtime has already changed the clock
    /// it hands to `render`). For what the engine drives by itself: sound, decoders. Only called
    /// when `takes` lists `setRate`; throwing refuses the request and the clock goes back.
    func setRate(_ rate: Double) throws
    /// `scaling`, `background`, `flip` and `scale` for the running scene: only the values that
    /// are given, and only values whose part is listed in `takes` (increment 6 adds Wallpaper
    /// Engine's per-wallpaper options, each under its own name).
    func setOptions(_ options: SceneOptions) throws

    // Increment 6. Both have defaults.

    /// The `audio` request: read this ring (nil: none) and hand its sound to the scene while
    /// `enabled`. Called with or without a loaded scene; the engine keeps the setting across
    /// loads. Only called when `takes` lists `audio`; throwing refuses the request (the reason
    /// goes into the reply).
    func setAudio(ring: String?, enabled: Bool) throws
    /// What `stats` says about sound (`readsAudio`, `audioFrames`, `audioPeak`); nil says
    /// nothing. Asked on the render queue each time `stats` is written.
    var audioStatistics: AudioStatistics? { get }
}

/// What an engine says about sound in `stats` (increment 6). Nil leaves a field out.
public struct AudioStatistics: Sendable, Equatable {
    public var readsAudio: Bool?
    public var frames: Int64?
    public var peak: Double?

    public init(readsAudio: Bool? = nil, frames: Int64? = nil, peak: Double? = nil) {
        self.readsAudio = readsAudio
        self.frames = frames
        self.peak = peak
    }
}

extension SceneEngine {
    public func propertiesNeedingReload(among names: [String]) -> [String] { [] }

    public func setMuted(_ muted: Bool) throws {
        throw EngineFailure("this engine cannot change the sound of a running scene")
    }

    public var takes: [String] { [HostTake.fps] }
    public var rateRange: ClosedRange<Double>? { nil }

    public func setVolume(_ volume: Double) throws {
        throw EngineFailure("this engine has no volume for the sound of a scene")
    }

    public func setRate(_ rate: Double) throws {}

    public func setOptions(_ options: SceneOptions) throws {
        throw EngineFailure("this engine takes none of these options")
    }

    public func setAudio(ring: String?, enabled: Bool) throws {
        throw EngineFailure("this engine takes no sound")
    }

    public var audioStatistics: AudioStatistics? { nil }
}

/// Deliberate misbehaviour of the protocol layer, used only by the test host.
public struct FaultInjection: Sendable {
    /// Never send `hello`.
    public var suppressHello = false
    /// Send this protocol version in `hello` instead of the real one.
    public var helloProtocolVersion: Int?
    /// Write a line that is not JSON before `hello`.
    public var garbageBeforeHello = false
    /// Keep running when standard input closes.
    public var ignoreEndOfInput = false
    /// Ignore SIGTERM.
    public var ignoreTermination = false
    /// Create surfaces this many pixels wider than announced.
    public var surfaceWidthError = 0
    /// Requests of this type are read and neither handled nor answered (the host keeps running
    /// and keeps writing lines).
    public var unansweredRequestType: String?

    public init() {}
}
