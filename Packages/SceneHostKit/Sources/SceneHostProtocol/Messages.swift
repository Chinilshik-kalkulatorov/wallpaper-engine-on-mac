import Foundation

/// Scene-host protocol, version 1. The README of this package is the specification; these types
/// are its Swift form.
public enum SceneHostProtocolVersion {
    public static let current = 1
    /// Longest line either side accepts, in bytes, without the line feed.
    public static let maximumLineBytes = 1 << 20
    /// Deepest nesting of arrays and objects either side accepts in a line, the line's own object
    /// included. Deeper lines are refused before they are parsed (see "Lines" in the README).
    public static let maximumNestingDepth = 64
    /// The host emits `stats` this often, in seconds, in every state.
    public static let statsInterval: Double = 2
    /// While a scene is loaded and not paused, the host emits at least one line per this many seconds.
    public static let keepAliveInterval: Double = 1
    /// Name of the IOSurface attachment that carries the frame number (see "Frames" in the README).
    public static let frameAttachmentKey = "DriftglassFrame"
    /// Value of the attachment while the host is drawing into the surface.
    public static let frameAttachmentDrawing: Int64 = -1
}

/// How surfaces cross the process boundary.
public enum SurfaceTransportKind: String, Sendable, Equatable, CaseIterable {
    /// One Mach message with IOSurface ports, sent to a name the client registered. The default.
    case machRendezvous = "mach-rendezvous"
    /// Deprecated global surface ids carried in the `surfaces` event. Fallback behind a switch.
    case globalID = "global-id"
}

// MARK: - Optional parts of version 1 (increment 4)

/// How a scene meets an output of another shape (wire values of `scaling`).
public enum SceneScaling: String, Sendable, Equatable, CaseIterable {
    /// Cover the output and crop what does not fit.
    case fill
    /// Show all of the scene, with bars of the background colour.
    case fit
    /// Fill the output exactly and change the shape of the picture.
    case stretch
    /// One pixel of the scene on one pixel of the output, centred.
    case center
}

/// The names a host lists in `hello.takes`: the optional parts of protocol v1 it implements.
/// A host that lists none of them still works; the client then does what it can by itself.
public enum HostTake {
    /// The `setMuted` request.
    public static let setMuted = "setMuted"
    /// The `setVolume` request, and `volume` in `load`.
    public static let setVolume = "setVolume"
    /// The `setRate` request, and `rate` in `load`.
    public static let setRate = "setRate"
    /// `scaling` and `background` in `load` and in `setOptions`.
    public static let scaling = "scaling"
    /// `flip` in `load` and in `setOptions`.
    public static let flip = "flip"
    /// `scale` in `load`, `resize` and `setOptions`.
    public static let scale = "scale"
    /// `fps` in `setOptions`: a new frame rate without a new load. (`fps` in `load` and `resize`
    /// is part of the protocol proper.)
    public static let fps = "fps"
    /// `buttons` in `pointer`: the host does something with a mouse button that is down over the
    /// picture (bit 0 is the left button). A client sends a button only to a host that lists
    /// this; a host that does not list it is always told that none is down.
    public static let buttons = "buttons"

    // Increment 6.

    /// The `audio` request: the host reads the agent's audio ring and hands the sound to its
    /// engine; its `stats` carry `readsAudio`, `audioFrames` and `audioPeak`.
    public static let audio = "audio"
    /// Wallpaper Engine's per-wallpaper options, each in `load` and `setOptions` under the same
    /// name: «Показать настройки цвета» and its four sliders, «Фильтр изображений» and its
    /// strength, mouse parallax.
    public static let color = "color"
    public static let brightness = "brightness"
    public static let contrast = "contrast"
    public static let saturation = "saturation"
    public static let hue = "hue"
    public static let filter = "filter"
    public static let filterStrength = "filterStrength"
    public static let parallax = "parallax"

    /// The option names of increment 6, in the order of the contract's table.
    public static let engineOptions = [color, brightness, contrast, saturation, hue, filter, filterStrength, parallax]

    public static let all = [setMuted, setVolume, setRate, scaling, flip, scale, fps, buttons, audio] + engineOptions
}

/// Defaults and limits of Wallpaper Engine's per-wallpaper options (increment 6).
public enum EngineOptionDefaults {
    /// `color`: the four sliders are in force only while this is true.
    public static let color = false
    /// `brightness`, `contrast`, `saturation`, `hue`: 0 to 100, 50 changes nothing.
    public static let slider: Double = 50
    public static let sliderRange: ClosedRange<Double> = 0...100
    /// `filter`: none.
    public static let filter = ""
    /// `filterStrength`: 0 to 100.
    public static let filterStrength: Double = 100
    /// `parallax`: mouse parallax on.
    public static let parallax = true
    /// The longest name of a colour table.
    public static let filterNameLimit = 64

    /// True for `""` (no filter) and for the stem of a colour table: 1 to 64 of
    /// `[A-Za-z0-9._-]`, not `.` or `..` (so no path and no way out of `materials/lut`).
    public static func isValidFilterName(_ name: String) -> Bool {
        if name.isEmpty { return true }
        guard name.utf8.count <= filterNameLimit, name != ".", name != ".." else { return false }
        return name.utf8.allSatisfy { byte in
            (byte >= 0x30 && byte <= 0x39) || (byte >= 0x41 && byte <= 0x5A) || (byte >= 0x61 && byte <= 0x7A)
                || byte == 0x2E || byte == 0x5F || byte == 0x2D
        }
    }
}

/// The optional presentation values of a scene. In `load` they say how the scene starts; in
/// `setOptions` only the values given change. A host ignores, in `load`, what it does not take,
/// and refuses it in `setOptions`.
public struct SceneOptions: Sendable, Equatable {
    /// Loudness of the scene's own sound while it is not muted, 0 to 1 (`HostTake.setVolume`).
    public var volume: Double?
    /// How fast the scene clock runs, 1 is real time (`HostTake.setRate`).
    public var rate: Double?
    /// How the scene meets the output (`HostTake.scaling`).
    public var scaling: SceneScaling?
    /// Colour of what the scene does not cover with `fit` and `center`: "r g b", components 0 to 1
    /// (`HostTake.scaling`).
    public var background: String?
    /// Mirror the picture left to right (`HostTake.flip`).
    public var flip: Bool?
    /// Share of the output's pixels the scene is drawn with before it is scaled up into the
    /// surface, above 0 up to 1 (`HostTake.scale`).
    public var scale: Double?
    /// A new frame rate for the running scene. Only in `setOptions` (`HostTake.fps`).
    public var fps: Double?

    // Wallpaper Engine's per-wallpaper options (increment 6), each with the `HostTake` of its name.

    /// «Показать настройки цвета»: the four sliders are in force while this is true.
    public var color: Bool?
    /// 0 to 100, 50 changes nothing.
    public var brightness: Double?
    public var contrast: Double?
    public var saturation: Double?
    public var hue: Double?
    /// «Фильтр изображений»: `""` for none, or the stem of a file in `assets/materials/lut`
    /// (`EngineOptionDefaults.isValidFilterName`).
    public var filter: String?
    /// 0 to 100.
    public var filterStrength: Double?
    /// Mouse parallax, for scenes whose camera follows the pointer.
    public var parallax: Bool?

    public init(volume: Double? = nil, rate: Double? = nil, scaling: SceneScaling? = nil, background: String? = nil,
                flip: Bool? = nil, scale: Double? = nil, fps: Double? = nil, color: Bool? = nil, brightness: Double? = nil,
                contrast: Double? = nil, saturation: Double? = nil, hue: Double? = nil, filter: String? = nil,
                filterStrength: Double? = nil, parallax: Bool? = nil) {
        self.volume = volume
        self.rate = rate
        self.scaling = scaling
        self.background = background
        self.flip = flip
        self.scale = scale
        self.fps = fps
        self.color = color
        self.brightness = brightness
        self.contrast = contrast
        self.saturation = saturation
        self.hue = hue
        self.filter = filter
        self.filterStrength = filterStrength
        self.parallax = parallax
    }

    public var isEmpty: Bool { self == SceneOptions() }

    /// True when one of Wallpaper Engine's per-wallpaper options is given.
    public var hasEngineOptions: Bool {
        color != nil || brightness != nil || contrast != nil || saturation != nil || hue != nil || filter != nil
            || filterStrength != nil || parallax != nil
    }

    /// The three components of a colour text "r g b", each 0 to 1, or nil when it is not one.
    public static func colour(_ text: String) -> (red: Double, green: Double, blue: Double)? {
        let parts = text.split(separator: " ", omittingEmptySubsequences: true).map { Double($0) }
        guard parts.count == 3, let red = parts[0], let green = parts[1], let blue = parts[2],
              [red, green, blue].allSatisfy({ $0.isFinite && $0 >= 0 && $0 <= 1 }) else { return nil }
        return (red, green, blue)
    }

    /// The values of `other` over these.
    public func merging(_ other: SceneOptions) -> SceneOptions {
        SceneOptions(volume: other.volume ?? volume, rate: other.rate ?? rate, scaling: other.scaling ?? scaling,
                     background: other.background ?? background, flip: other.flip ?? flip, scale: other.scale ?? scale,
                     fps: other.fps ?? fps, color: other.color ?? color, brightness: other.brightness ?? brightness,
                     contrast: other.contrast ?? contrast, saturation: other.saturation ?? saturation, hue: other.hue ?? hue,
                     filter: other.filter ?? filter, filterStrength: other.filterStrength ?? filterStrength,
                     parallax: other.parallax ?? parallax)
    }

    /// The `HostTake` names a host needs for the values that are given.
    public var takesNeeded: [String] {
        var names: [String] = []
        if volume != nil { names.append(HostTake.setVolume) }
        if rate != nil { names.append(HostTake.setRate) }
        if scaling != nil || background != nil { names.append(HostTake.scaling) }
        if flip != nil { names.append(HostTake.flip) }
        if scale != nil { names.append(HostTake.scale) }
        if fps != nil { names.append(HostTake.fps) }
        if color != nil { names.append(HostTake.color) }
        if brightness != nil { names.append(HostTake.brightness) }
        if contrast != nil { names.append(HostTake.contrast) }
        if saturation != nil { names.append(HostTake.saturation) }
        if hue != nil { names.append(HostTake.hue) }
        if filter != nil { names.append(HostTake.filter) }
        if filterStrength != nil { names.append(HostTake.filterStrength) }
        if parallax != nil { names.append(HostTake.parallax) }
        return names
    }
}

/// Wallpaper Engine's per-wallpaper options with every value filled in: what a host keeps for
/// the scene it shows, so that a change of one name keeps the others (increment 6).
public struct EngineOptions: Sendable, Equatable {
    public var color = EngineOptionDefaults.color
    public var brightness = EngineOptionDefaults.slider
    public var contrast = EngineOptionDefaults.slider
    public var saturation = EngineOptionDefaults.slider
    public var hue = EngineOptionDefaults.slider
    public var filter = EngineOptionDefaults.filter
    public var filterStrength = EngineOptionDefaults.filterStrength
    public var parallax = EngineOptionDefaults.parallax

    public init() {}

    /// The defaults with the values of `options` over them.
    public init(_ options: SceneOptions) {
        self.init()
        apply(options)
    }

    /// Takes the values that are given.
    public mutating func apply(_ options: SceneOptions) {
        if let value = options.color { color = value }
        if let value = options.brightness { brightness = value }
        if let value = options.contrast { contrast = value }
        if let value = options.saturation { saturation = value }
        if let value = options.hue { hue = value }
        if let value = options.filter { filter = value }
        if let value = options.filterStrength { filterStrength = value }
        if let value = options.parallax { parallax = value }
    }

    /// True when the colour pass changes the picture: the switch is on and a slider is not at 50.
    public var colourPassActive: Bool {
        color && [brightness, contrast, saturation, hue].contains { $0 != EngineOptionDefaults.slider }
    }

    /// True when a filter is chosen and has strength.
    public var filterActive: Bool { !filter.isEmpty && filterStrength > 0 }

    /// The values as `SceneOptions` (every one given).
    public var sceneOptions: SceneOptions {
        SceneOptions(color: color, brightness: brightness, contrast: contrast, saturation: saturation, hue: hue,
                     filter: filter, filterStrength: filterStrength, parallax: parallax)
    }
}

// MARK: - Requests (client to host)

public struct LoadParameters: Sendable, Equatable {
    /// Folder that holds `project.json`.
    public var item: String
    /// The Wallpaper Engine `assets` folder, or nil when there is none.
    public var assets: String?
    /// Output size in pixels.
    public var width: Int
    public var height: Int
    public var fps: Double
    /// User property overrides, by property name. Values are what Wallpaper Engine stores for
    /// the property type (a colour is the string "r g b", a slider a number, a checkbox a boolean).
    public var properties: [String: JSONValue]
    /// The only directory the host may use for caches. Nil: no disk cache.
    public var cacheDirectory: String?
    /// The only directory the host may use for persistent script storage. Nil: memory only.
    public var storageDirectory: String?
    /// Scene sound is played only when this is false.
    public var muted: Bool
    /// Where the scene clock starts, in seconds (wire field `time`, optional, default 0). A client
    /// that ended a host and starts another one for the same wallpaper passes the clock of the
    /// last frame it showed, so that everything driven by the clock continues instead of jumping
    /// back. A host that does not know the field starts at 0.
    public var startTime: Double
    /// The optional presentation values (wire fields `volume`, `rate`, `scaling`, `background`,
    /// `flip`, `scale`; added in increment 4). A host reads the ones it takes (`hello.takes`) and
    /// ignores the others. `fps` of this struct is not used here: the load has its own.
    public var options: SceneOptions

    public init(item: String, assets: String?, width: Int, height: Int, fps: Double = 30,
                properties: [String: JSONValue] = [:], cacheDirectory: String? = nil,
                storageDirectory: String? = nil, muted: Bool = true, startTime: Double = 0,
                options: SceneOptions = SceneOptions()) {
        self.options = options
        self.startTime = startTime
        self.item = item
        self.assets = assets
        self.width = width
        self.height = height
        self.fps = fps
        self.properties = properties
        self.cacheDirectory = cacheDirectory
        self.storageDirectory = storageDirectory
        self.muted = muted
    }
}

public enum HostRequest: Sendable, Equatable {
    case load(LoadParameters)
    case setProperties([String: JSONValue])
    case pause
    case resume
    /// Normalised position, origin at the top left, y grows downwards. `buttons` is a bit mask:
    /// 1 left, 2 right, 4 middle. A button reaches the engine only in a host that lists
    /// `HostTake.buttons`.
    case pointer(x: Double, y: Double, buttons: Int)
    /// `scale` is optional and only for a host that takes it (`HostTake.scale`).
    case resize(width: Int, height: Int, fps: Double?, scale: Double? = nil)
    /// Switches the scene's own sound off or on while it runs (optional request, see the README:
    /// a host that does not have it answers with a failed reply and the client loads again).
    case setMuted(Bool)
    /// Loudness of the scene's own sound, 0 to 1 (optional request, `HostTake.setVolume`).
    case setVolume(Double)
    /// How fast the scene clock runs (optional request, `HostTake.setRate`).
    case setRate(Double)
    /// Changes the presentation values that are given, in the running scene (optional request).
    /// It carries `scaling`, `background`, `flip`, `scale` and `fps`; `volume` and `rate` have
    /// requests of their own and are not written into this one.
    case setOptions(SceneOptions)
    /// Sound for scenes that read it (optional request, `HostTake.audio`, increment 6): the
    /// absolute path of the agent's audio ring, or nil for none, and whether the scene may hear
    /// it. Nil or `enabled` false: silence. Kept by the host across loads, resizes and unloads.
    case audio(ring: String?, enabled: Bool)
    case unload
    case quit

    public var typeName: String {
        switch self {
        case .load: return "load"
        case .setProperties: return "setProperties"
        case .pause: return "pause"
        case .resume: return "resume"
        case .pointer: return "pointer"
        case .resize: return "resize"
        case .setMuted: return "setMuted"
        case .setVolume: return "setVolume"
        case .setRate: return "setRate"
        case .setOptions: return "setOptions"
        case .audio: return "audio"
        case .unload: return "unload"
        case .quit: return "quit"
        }
    }

    /// How deeply arrays and objects nest in the encoded line, the line's own object included.
    /// Computed without recursion (see `SceneHostProtocolVersion.maximumNestingDepth`).
    public var nestingDepth: Int {
        switch self {
        case .load(let parameters): return 1 + JSONValue.object(parameters.properties).nestingDepth
        case .setProperties(let properties): return 1 + JSONValue.object(properties).nestingDepth
        default: return 1
        }
    }
}

// MARK: - Events (host to client)

public struct HelloEvent: Sendable, Equatable {
    public var protocolVersion: Int
    public var engine: String
    public var engineVersion: String
    public var pid: Int
    /// Largest output size the host accepts.
    public var maximumWidth: Int
    public var maximumHeight: Int
    /// The transport this host process will use for its surfaces.
    public var transport: SurfaceTransportKind
    /// The optional parts of protocol v1 this host implements (`HostTake` names; wire field
    /// `takes`, added in increment 4). Nil for a host that sends no list: an older host, which
    /// may still have `setMuted` (the client tries it).
    public var takes: [String]?
    /// The rates `setRate` accepts (wire fields `rateMin`, `rateMax`), when the engine has
    /// limits of its own. Nil: no limit is known.
    public var minimumRate: Double?
    public var maximumRate: Double?

    public init(protocolVersion: Int = SceneHostProtocolVersion.current, engine: String, engineVersion: String,
                pid: Int, maximumWidth: Int, maximumHeight: Int, transport: SurfaceTransportKind,
                takes: [String]? = nil, minimumRate: Double? = nil, maximumRate: Double? = nil) {
        self.takes = takes
        self.minimumRate = minimumRate
        self.maximumRate = maximumRate
        self.protocolVersion = protocolVersion
        self.engine = engine
        self.engineVersion = engineVersion
        self.pid = pid
        self.maximumWidth = maximumWidth
        self.maximumHeight = maximumHeight
        self.transport = transport
    }

    /// True when the host said it takes this optional part (`HostTake`).
    public func doesTake(_ name: String) -> Bool {
        takes?.contains(name) ?? false
    }
}

public struct ReplyEvent: Sendable, Equatable {
    public var seq: Int
    public var ok: Bool
    public var error: String?
    /// Only in the reply to `setProperties`: names of properties whose new value the engine took
    /// but cannot show in the running scene. They show after the next `load` (wire field
    /// `reload`, left out when empty).
    public var reload: [String]

    public init(seq: Int, ok: Bool, error: String? = nil, reload: [String] = []) {
        self.seq = seq
        self.ok = ok
        self.error = error
        self.reload = reload
    }
}

/// One thing that is missing or failed in a load.
public struct LoadIssue: Sendable, Equatable {
    /// What kind of thing: `model`, `material`, `shader`, `texture`, `effect`, `particle`, `puppet`,
    /// `text`, `target`, `script`, `pipeline`, `sound` or `other`.
    public var kind: String
    /// Scene object id, when known.
    public var object: Int?
    public var message: String

    public init(kind: String, object: Int? = nil, message: String) {
        self.kind = kind
        self.object = object
        self.message = message
    }
}

/// A user property as the engine sees it after the load.
public struct DeclaredProperty: Sendable, Equatable {
    public struct Option: Sendable, Equatable {
        public var label: String
        public var value: String
        public init(label: String, value: String) {
            self.label = label
            self.value = value
        }
    }

    public var name: String
    /// The Wallpaper Engine type string: `color`, `slider`, `bool`, `combo`, `textinput`, `text`,
    /// `file`, `directory`, `scenetexture`, or what the project wrote.
    public var type: String
    public var label: String
    /// The value in effect: the override if one was given, otherwise the project default.
    public var value: JSONValue
    public var minimum: Double?
    public var maximum: Double?
    public var step: Double?
    public var options: [Option]

    public init(name: String, type: String, label: String, value: JSONValue, minimum: Double? = nil,
                maximum: Double? = nil, step: Double? = nil, options: [Option] = []) {
        self.name = name
        self.type = type
        self.label = label
        self.value = value
        self.minimum = minimum
        self.maximum = maximum
        self.step = step
        self.options = options
    }
}

public struct LoadedEvent: Sendable, Equatable {
    /// `seq` of the `load` (or `resize`) request this answers.
    public var seq: Int
    public var ok: Bool
    public var error: String?
    /// Free-text notes of the engine: information and script console output.
    public var diagnostics: [String]
    /// Resource paths that were asked for and not found anywhere.
    public var unresolved: [String]
    public var issues: [LoadIssue]
    public var properties: [DeclaredProperty]
    /// Authored scene size, when the engine knows it.
    public var sceneWidth: Int?
    public var sceneHeight: Int?
    /// Objects of the scene that are meant to draw, and how many of them the engine built.
    public var drawableObjects: Int?
    public var layersBuilt: Int?

    public init(seq: Int, ok: Bool, error: String? = nil, diagnostics: [String] = [], unresolved: [String] = [],
                issues: [LoadIssue] = [], properties: [DeclaredProperty] = [], sceneWidth: Int? = nil,
                sceneHeight: Int? = nil, drawableObjects: Int? = nil, layersBuilt: Int? = nil) {
        self.seq = seq
        self.ok = ok
        self.error = error
        self.diagnostics = diagnostics
        self.unresolved = unresolved
        self.issues = issues
        self.properties = properties
        self.sceneWidth = sceneWidth
        self.sceneHeight = sceneHeight
        self.drawableObjects = drawableObjects
        self.layersBuilt = layersBuilt
    }
}

public struct SurfacesEvent: Sendable, Equatable {
    /// Counts up by one for every pool the host makes. Frames name their generation.
    public var generation: Int
    public var count: Int
    public var width: Int
    public var height: Int
    public var transport: SurfaceTransportKind
    /// Only for `global-id`: the surface ids, in pool order.
    public var ids: [UInt32]

    public init(generation: Int, count: Int, width: Int, height: Int, transport: SurfaceTransportKind,
                ids: [UInt32] = []) {
        self.generation = generation
        self.count = count
        self.width = width
        self.height = height
        self.transport = transport
        self.ids = ids
    }
}

public struct FrameEvent: Sendable, Equatable {
    public var generation: Int
    /// Index into the pool of that generation.
    public var surface: Int
    /// Counts up from 1 after every load. Also stored in the surface (see the README).
    public var frame: Int64
    /// Scene clock of this frame, in seconds.
    public var time: Double
    /// Wall time from the start of the frame to the end of GPU work, in milliseconds.
    public var renderMilliseconds: Double
    /// GPU execution time, in milliseconds. Zero when the engine cannot measure it.
    public var gpuMilliseconds: Double

    public init(generation: Int, surface: Int, frame: Int64, time: Double, renderMilliseconds: Double,
                gpuMilliseconds: Double) {
        self.generation = generation
        self.surface = surface
        self.frame = frame
        self.time = time
        self.renderMilliseconds = renderMilliseconds
        self.gpuMilliseconds = gpuMilliseconds
    }
}

public struct StatsEvent: Sendable, Equatable {
    /// Physical footprint of the host process, in bytes.
    public var footprint: UInt64
    /// Frames published per second since the previous `stats`.
    public var fps: Double
    /// Frames published since the load.
    public var frames: Int64
    /// Timer ticks since the load that did not produce a frame (late, busy or no free surface).
    public var skipped: Int64
    public var paused: Bool
    public var loaded: Bool
    /// Scene clock, in seconds.
    public var time: Double
    /// Timer ticks since the load on which the engine ran and found that the picture of the last
    /// frame is still the right one, so that nothing was published (wire field `unchanged`,
    /// optional, added in increment 4). A host whose engine draws on demand counts here; while
    /// this number grows the scene is alive although no frame arrives.
    public var unchanged: Int64
    /// Increment 6, optional (nil: the host does not say). Whether the scene shown reads the
    /// sound (the engine's mark: an audio spectrum in a shader, `registerAudioBuffers` in a
    /// script). Reported whether or not sound is delivered, so that the agent knows the demand.
    public var readsAudio: Bool?
    /// Frames of the audio ring handed to the engine since the host started (a host that takes
    /// `audio`).
    public var audioFrames: Int64?
    /// The largest of the 128 values of the engine's current spectrum, 0 to 1 (a host that
    /// takes `audio`; 0 in silence).
    public var audioPeak: Double?

    public init(footprint: UInt64, fps: Double, frames: Int64, skipped: Int64, paused: Bool, loaded: Bool,
                time: Double, unchanged: Int64 = 0, readsAudio: Bool? = nil, audioFrames: Int64? = nil,
                audioPeak: Double? = nil) {
        self.readsAudio = readsAudio
        self.audioFrames = audioFrames
        self.audioPeak = audioPeak
        self.unchanged = unchanged
        self.footprint = footprint
        self.fps = fps
        self.frames = frames
        self.skipped = skipped
        self.paused = paused
        self.loaded = loaded
        self.time = time
    }
}

public enum LogLevel: String, Sendable, Equatable {
    case debug, info, warning, error
}

public enum HostEvent: Sendable, Equatable {
    case hello(HelloEvent)
    case reply(ReplyEvent)
    case loaded(LoadedEvent)
    case surfaces(SurfacesEvent)
    case frame(FrameEvent)
    case stats(StatsEvent)
    case log(level: LogLevel, text: String)
    case error(text: String, fatal: Bool)
    /// An event type this version does not know. It is ignored, so that a newer host can add events.
    case unknown(type: String)
}

public enum ProtocolError: Error, Equatable, CustomStringConvertible {
    case notJSON
    case notAnObject
    case missingField(String)
    case badField(String)
    /// `seq` is set when the line carried one, so that the host can still answer it.
    case unknownRequest(type: String, seq: Int?)
    case lineTooLong
    case nestedTooDeeply

    public var description: String {
        switch self {
        case .notJSON: return "the line is not JSON"
        case .notAnObject: return "the line is not a JSON object"
        case .missingField(let name): return "field \"\(name)\" is missing"
        case .badField(let name): return "field \"\(name)\" has the wrong type or an impossible value"
        case .unknownRequest(let type, _): return "unknown request \"\(type)\""
        case .lineTooLong: return "the line is longer than \(SceneHostProtocolVersion.maximumLineBytes) bytes"
        case .nestedTooDeeply: return "arrays and objects in the line nest deeper than \(SceneHostProtocolVersion.maximumNestingDepth) levels"
        }
    }
}
