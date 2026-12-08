import Foundation

/// JSON-lines codec of protocol v1. One message is one line: a JSON object, UTF-8, ended by a
/// line feed. `encode` returns the line without the line feed.
public enum ProtocolCodec {

    // MARK: Requests

    public static func encode(request: HostRequest, seq: Int) -> String {
        var fields: [String: JSONValue] = ["seq": .number(Double(seq)), "type": .string(request.typeName)]
        switch request {
        case .load(let parameters):
            fields["item"] = .string(parameters.item)
            fields["assets"] = parameters.assets.map(JSONValue.string) ?? .null
            fields["width"] = .number(Double(parameters.width))
            fields["height"] = .number(Double(parameters.height))
            fields["fps"] = .number(parameters.fps)
            fields["properties"] = .object(parameters.properties)
            fields["cacheDir"] = parameters.cacheDirectory.map(JSONValue.string) ?? .null
            fields["storageDir"] = parameters.storageDirectory.map(JSONValue.string) ?? .null
            fields["muted"] = .bool(parameters.muted)
            // Left out at 0, so the line stays the one a host without the field knows.
            if parameters.startTime != 0 { fields["time"] = .number(rounded(parameters.startTime, places: 6)) }
            // The optional values: only what was given, so the line stays the one an older host knows.
            write(parameters.options, into: &fields, withSoundAndClock: true, withFrameRate: false)
        case .setMuted(let muted):
            fields["muted"] = .bool(muted)
        case .setVolume(let volume):
            fields["volume"] = .number(volume)
        case .setRate(let rate):
            fields["rate"] = .number(rate)
        case .setOptions(let options):
            write(options, into: &fields, withSoundAndClock: false, withFrameRate: true)
        case .setProperties(let properties):
            fields["properties"] = .object(properties)
        case .audio(let ring, let enabled):
            fields["ring"] = ring.map(JSONValue.string) ?? .null
            fields["enabled"] = .bool(enabled)
        case .pointer(let x, let y, let buttons):
            fields["x"] = .number(x)
            fields["y"] = .number(y)
            fields["buttons"] = .number(Double(buttons))
        case .resize(let width, let height, let fps, let scale):
            fields["width"] = .number(Double(width))
            fields["height"] = .number(Double(height))
            if let fps { fields["fps"] = .number(fps) }
            if let scale { fields["scale"] = .number(scale) }
        case .pause, .resume, .unload, .quit:
            break
        }
        return JSONValue.object(fields).serialized
    }

    private static func write(_ options: SceneOptions, into fields: inout [String: JSONValue], withSoundAndClock: Bool,
                              withFrameRate: Bool) {
        if withSoundAndClock {
            if let volume = options.volume { fields["volume"] = .number(volume) }
            if let rate = options.rate { fields["rate"] = .number(rate) }
        }
        if let scaling = options.scaling { fields["scaling"] = .string(scaling.rawValue) }
        if let background = options.background { fields["background"] = .string(background) }
        if let flip = options.flip { fields["flip"] = .bool(flip) }
        if let scale = options.scale { fields["scale"] = .number(scale) }
        if withFrameRate, let fps = options.fps { fields["fps"] = .number(fps) }
        // Wallpaper Engine's per-wallpaper options (increment 6), under their own names.
        if let value = options.color { fields[HostTake.color] = .bool(value) }
        if let value = options.brightness { fields[HostTake.brightness] = .number(value) }
        if let value = options.contrast { fields[HostTake.contrast] = .number(value) }
        if let value = options.saturation { fields[HostTake.saturation] = .number(value) }
        if let value = options.hue { fields[HostTake.hue] = .number(value) }
        if let value = options.filter { fields[HostTake.filter] = .string(value) }
        if let value = options.filterStrength { fields[HostTake.filterStrength] = .number(value) }
        if let value = options.parallax { fields[HostTake.parallax] = .bool(value) }
    }

    /// A slider of 0 to 100 (`brightness`, `contrast`, `saturation`, `hue`, `filterStrength`).
    private static func slider(_ object: JSONValue, _ name: String) throws -> Double? {
        guard let value = try optionalNumber(object, name) else { return nil }
        guard value.isFinite, EngineOptionDefaults.sliderRange.contains(value) else { throw ProtocolError.badField(name) }
        return value
    }

    /// The optional values of a `load` or a `setOptions`. A value of the wrong type or outside
    /// what the protocol allows is a bad field: the request is refused as a whole.
    private static func options(_ object: JSONValue, withSoundAndClock: Bool, withFrameRate: Bool) throws -> SceneOptions {
        var options = SceneOptions()
        if withSoundAndClock {
            if let volume = try optionalNumber(object, "volume") {
                guard volume.isFinite, volume >= 0, volume <= 1 else { throw ProtocolError.badField("volume") }
                options.volume = volume
            }
            if let rate = try optionalNumber(object, "rate") {
                guard rate.isFinite, rate > 0 else { throw ProtocolError.badField("rate") }
                options.rate = rate
            }
        }
        if let name = try optionalString(object, "scaling") {
            guard let scaling = SceneScaling(rawValue: name) else { throw ProtocolError.badField("scaling") }
            options.scaling = scaling
        }
        if let background = try optionalString(object, "background") {
            guard SceneOptions.colour(background) != nil else { throw ProtocolError.badField("background") }
            options.background = background
        }
        options.flip = try optionalBool(object, "flip")
        if let scale = try optionalNumber(object, "scale") {
            guard scale.isFinite, scale > 0, scale <= 1 else { throw ProtocolError.badField("scale") }
            options.scale = scale
        }
        if withFrameRate, let fps = try optionalNumber(object, "fps") {
            guard fps.isFinite else { throw ProtocolError.badField("fps") }
            options.fps = fps
        }
        options.color = try optionalBool(object, HostTake.color)
        options.brightness = try slider(object, HostTake.brightness)
        options.contrast = try slider(object, HostTake.contrast)
        options.saturation = try slider(object, HostTake.saturation)
        options.hue = try slider(object, HostTake.hue)
        if let filter = try optionalString(object, HostTake.filter) {
            // No path, no "..", at most 64 characters: the name of a colour table and nothing else.
            guard EngineOptionDefaults.isValidFilterName(filter) else { throw ProtocolError.badField(HostTake.filter) }
            options.filter = filter
        }
        options.filterStrength = try slider(object, HostTake.filterStrength)
        options.parallax = try optionalBool(object, HostTake.parallax)
        return options
    }

    /// The longest ring path of an `audio` request.
    public static let maximumRingPathBytes = 1024

    public static func decodeRequest(_ line: String) throws -> (seq: Int, request: HostRequest) {
        let object = try parseObject(line)
        let type = try string(object, "type")
        let seq = object["seq"].intValue
        guard let seq, seq >= 0 else {
            throw object["seq"].isNull ? ProtocolError.missingField("seq") : ProtocolError.badField("seq")
        }
        switch type {
        case "load":
            let width = try integer(object, "width")
            let height = try integer(object, "height")
            let fps = try optionalNumber(object, "fps") ?? 30
            guard fps.isFinite else { throw ProtocolError.badField("fps") }
            let startTime = try optionalNumber(object, "time") ?? 0
            guard startTime.isFinite, startTime >= 0 else { throw ProtocolError.badField("time") }
            let parameters = LoadParameters(
                item: try string(object, "item"),
                assets: try optionalString(object, "assets"),
                width: width, height: height, fps: fps,
                properties: try optionalObject(object, "properties") ?? [:],
                cacheDirectory: try optionalString(object, "cacheDir"),
                storageDirectory: try optionalString(object, "storageDir"),
                muted: try optionalBool(object, "muted") ?? true,
                startTime: startTime,
                options: try options(object, withSoundAndClock: true, withFrameRate: false))
            return (seq, .load(parameters))
        case "setProperties":
            guard let properties = object["properties"].objectValue else {
                throw object["properties"].isNull ? ProtocolError.missingField("properties") : ProtocolError.badField("properties")
            }
            return (seq, .setProperties(properties))
        case "pause": return (seq, .pause)
        case "resume": return (seq, .resume)
        case "pointer":
            let x = try number(object, "x"), y = try number(object, "y")
            guard x.isFinite, y.isFinite else { throw ProtocolError.badField("x") }
            let buttons = try optionalInteger(object, "buttons") ?? 0
            return (seq, .pointer(x: x, y: y, buttons: buttons))
        case "resize":
            let fps = try optionalNumber(object, "fps")
            if let fps, !fps.isFinite { throw ProtocolError.badField("fps") }
            let scale = try optionalNumber(object, "scale")
            if let scale, !(scale.isFinite && scale > 0 && scale <= 1) { throw ProtocolError.badField("scale") }
            return (seq, .resize(width: try integer(object, "width"), height: try integer(object, "height"), fps: fps,
                                 scale: scale))
        case "setMuted": return (seq, .setMuted(try bool(object, "muted")))
        case "setVolume":
            let volume = try number(object, "volume")
            guard volume.isFinite, volume >= 0, volume <= 1 else { throw ProtocolError.badField("volume") }
            return (seq, .setVolume(volume))
        case "setRate":
            let rate = try number(object, "rate")
            guard rate.isFinite, rate > 0 else { throw ProtocolError.badField("rate") }
            return (seq, .setRate(rate))
        case "setOptions":
            return (seq, .setOptions(try options(object, withSoundAndClock: false, withFrameRate: true)))
        case "audio":
            let ring = try optionalString(object, "ring")
            if let ring {
                guard ring.hasPrefix("/"), ring.utf8.count <= maximumRingPathBytes, !ring.utf8.contains(0) else {
                    throw ProtocolError.badField("ring")
                }
            }
            return (seq, .audio(ring: ring, enabled: try bool(object, "enabled")))
        case "unload": return (seq, .unload)
        case "quit": return (seq, .quit)
        default:
            throw ProtocolError.unknownRequest(type: type, seq: seq)
        }
    }

    /// The `seq` of a line that could not be decoded as a request, when it has a usable one.
    public static func sequenceNumber(ofUndecodable line: String) -> Int? {
        guard let object = try? parseObject(line), let seq = object["seq"].intValue, seq >= 0 else { return nil }
        return seq
    }

    // MARK: Events

    public static func encode(event: HostEvent) -> String {
        var fields: [String: JSONValue] = [:]
        switch event {
        case .hello(let hello):
            fields["type"] = "hello"
            fields["protocol"] = .number(Double(hello.protocolVersion))
            fields["engine"] = .string(hello.engine)
            fields["engineVersion"] = .string(hello.engineVersion)
            fields["pid"] = .number(Double(hello.pid))
            fields["maxWidth"] = .number(Double(hello.maximumWidth))
            fields["maxHeight"] = .number(Double(hello.maximumHeight))
            fields["transport"] = .string(hello.transport.rawValue)
            if let takes = hello.takes { fields["takes"] = .array(takes.map(JSONValue.string)) }
            if let minimum = hello.minimumRate { fields["rateMin"] = .number(minimum) }
            if let maximum = hello.maximumRate { fields["rateMax"] = .number(maximum) }
        case .reply(let reply):
            fields["type"] = "reply"
            fields["seq"] = .number(Double(reply.seq))
            fields["ok"] = .bool(reply.ok)
            if let error = reply.error { fields["error"] = .string(error) }
            if !reply.reload.isEmpty { fields["reload"] = .array(reply.reload.map(JSONValue.string)) }
        case .loaded(let loaded):
            fields["type"] = "loaded"
            fields["seq"] = .number(Double(loaded.seq))
            fields["ok"] = .bool(loaded.ok)
            if let error = loaded.error { fields["error"] = .string(error) }
            fields["diagnostics"] = .array(loaded.diagnostics.map(JSONValue.string))
            fields["unresolved"] = .array(loaded.unresolved.map(JSONValue.string))
            fields["issues"] = .array(loaded.issues.map { issue in
                var entry: [String: JSONValue] = ["kind": .string(issue.kind), "message": .string(issue.message)]
                if let object = issue.object { entry["object"] = .number(Double(object)) }
                return .object(entry)
            })
            fields["properties"] = .array(loaded.properties.map { property in
                var entry: [String: JSONValue] = [
                    "name": .string(property.name), "type": .string(property.type),
                    "label": .string(property.label), "value": property.value,
                ]
                if let minimum = property.minimum { entry["min"] = .number(minimum) }
                if let maximum = property.maximum { entry["max"] = .number(maximum) }
                if let step = property.step { entry["step"] = .number(step) }
                if !property.options.isEmpty {
                    entry["options"] = .array(property.options.map {
                        .object(["label": .string($0.label), "value": .string($0.value)])
                    })
                }
                return .object(entry)
            })
            var scene: [String: JSONValue] = [:]
            if let value = loaded.sceneWidth { scene["width"] = .number(Double(value)) }
            if let value = loaded.sceneHeight { scene["height"] = .number(Double(value)) }
            if let value = loaded.drawableObjects { scene["drawableObjects"] = .number(Double(value)) }
            if let value = loaded.layersBuilt { scene["layersBuilt"] = .number(Double(value)) }
            if !scene.isEmpty { fields["scene"] = .object(scene) }
        case .surfaces(let surfaces):
            fields["type"] = "surfaces"
            fields["generation"] = .number(Double(surfaces.generation))
            fields["count"] = .number(Double(surfaces.count))
            fields["width"] = .number(Double(surfaces.width))
            fields["height"] = .number(Double(surfaces.height))
            fields["pixelFormat"] = "BGRA"
            fields["colorSpace"] = "sRGB"
            fields["transport"] = .string(surfaces.transport.rawValue)
            if surfaces.transport == .globalID {
                fields["ids"] = .array(surfaces.ids.map { .number(Double($0)) })
            }
        case .frame(let frame):
            fields["type"] = "frame"
            fields["generation"] = .number(Double(frame.generation))
            fields["surface"] = .number(Double(frame.surface))
            fields["frame"] = .number(Double(frame.frame))
            fields["time"] = .number(rounded(frame.time, places: 6))
            fields["renderMs"] = .number(rounded(frame.renderMilliseconds, places: 3))
            fields["gpuMs"] = .number(rounded(frame.gpuMilliseconds, places: 3))
        case .stats(let stats):
            fields["type"] = "stats"
            fields["footprint"] = .number(Double(stats.footprint))
            fields["fps"] = .number(rounded(stats.fps, places: 2))
            fields["frames"] = .number(Double(stats.frames))
            fields["skipped"] = .number(Double(stats.skipped))
            fields["paused"] = .bool(stats.paused)
            fields["loaded"] = .bool(stats.loaded)
            fields["time"] = .number(rounded(stats.time, places: 6))
            // Left out at 0, so the line of a host that draws every tick stays as it was.
            if stats.unchanged != 0 { fields["unchanged"] = .number(Double(stats.unchanged)) }
            // Increment 6: only from a host that says them.
            if let value = stats.readsAudio { fields["readsAudio"] = .bool(value) }
            if let value = stats.audioFrames { fields["audioFrames"] = .number(Double(value)) }
            if let value = stats.audioPeak { fields["audioPeak"] = .number(rounded(value, places: 4)) }
        case .log(let level, let text):
            fields["type"] = "log"
            fields["level"] = .string(level.rawValue)
            fields["text"] = .string(text)
        case .error(let text, let fatal):
            fields["type"] = "error"
            fields["text"] = .string(text)
            fields["fatal"] = .bool(fatal)
        case .unknown(let type):
            fields["type"] = .string(type)
        }
        return JSONValue.object(fields).serialized
    }

    public static func decodeEvent(_ line: String) throws -> HostEvent {
        let object = try parseObject(line)
        let type = try string(object, "type")
        switch type {
        case "hello":
            let transportName = try string(object, "transport")
            guard let transport = SurfaceTransportKind(rawValue: transportName) else { throw ProtocolError.badField("transport") }
            return .hello(HelloEvent(protocolVersion: try integer(object, "protocol"),
                                     engine: try string(object, "engine"),
                                     engineVersion: try string(object, "engineVersion"),
                                     pid: try integer(object, "pid"),
                                     maximumWidth: try integer(object, "maxWidth"),
                                     maximumHeight: try integer(object, "maxHeight"),
                                     transport: transport,
                                     takes: object["takes"].isNull ? nil : try strings(object, "takes"),
                                     minimumRate: try optionalNumber(object, "rateMin"),
                                     maximumRate: try optionalNumber(object, "rateMax")))
        case "reply":
            return .reply(ReplyEvent(seq: try integer(object, "seq"), ok: try bool(object, "ok"),
                                     error: try optionalString(object, "error"),
                                     reload: try strings(object, "reload")))
        case "loaded":
            var loaded = LoadedEvent(seq: try integer(object, "seq"), ok: try bool(object, "ok"),
                                     error: try optionalString(object, "error"))
            loaded.diagnostics = try strings(object, "diagnostics")
            loaded.unresolved = try strings(object, "unresolved")
            for entry in try optionalArray(object, "issues") ?? [] {
                guard case .object = entry else { throw ProtocolError.badField("issues") }
                loaded.issues.append(LoadIssue(kind: try string(entry, "kind"),
                                               object: try optionalInteger(entry, "object"),
                                               message: try string(entry, "message")))
            }
            for entry in try optionalArray(object, "properties") ?? [] {
                guard case .object = entry else { throw ProtocolError.badField("properties") }
                var property = DeclaredProperty(name: try string(entry, "name"), type: try string(entry, "type"),
                                                label: try optionalString(entry, "label") ?? "",
                                                value: entry["value"])
                property.minimum = try optionalNumber(entry, "min")
                property.maximum = try optionalNumber(entry, "max")
                property.step = try optionalNumber(entry, "step")
                for option in try optionalArray(entry, "options") ?? [] {
                    guard case .object = option else { throw ProtocolError.badField("options") }
                    property.options.append(.init(label: try string(option, "label"), value: try string(option, "value")))
                }
                loaded.properties.append(property)
            }
            let scene = object["scene"]
            if case .object = scene {
                loaded.sceneWidth = try optionalInteger(scene, "width")
                loaded.sceneHeight = try optionalInteger(scene, "height")
                loaded.drawableObjects = try optionalInteger(scene, "drawableObjects")
                loaded.layersBuilt = try optionalInteger(scene, "layersBuilt")
            } else if !scene.isNull {
                throw ProtocolError.badField("scene")
            }
            return .loaded(loaded)
        case "surfaces":
            guard try string(object, "pixelFormat") == "BGRA" else { throw ProtocolError.badField("pixelFormat") }
            let transportName = try string(object, "transport")
            guard let transport = SurfaceTransportKind(rawValue: transportName) else { throw ProtocolError.badField("transport") }
            var ids: [UInt32] = []
            for entry in try optionalArray(object, "ids") ?? [] {
                guard let value = entry.intValue, let id = UInt32(exactly: value) else { throw ProtocolError.badField("ids") }
                ids.append(id)
            }
            let count = try integer(object, "count")
            if transport == .globalID, ids.count != count { throw ProtocolError.badField("ids") }
            return .surfaces(SurfacesEvent(generation: try integer(object, "generation"), count: count,
                                           width: try integer(object, "width"), height: try integer(object, "height"),
                                           transport: transport, ids: ids))
        case "frame":
            return .frame(FrameEvent(generation: try integer(object, "generation"),
                                     surface: try integer(object, "surface"),
                                     frame: Int64(try integer(object, "frame")),
                                     time: try number(object, "time"),
                                     renderMilliseconds: try optionalNumber(object, "renderMs") ?? 0,
                                     gpuMilliseconds: try optionalNumber(object, "gpuMs") ?? 0))
        case "stats":
            let footprint = try number(object, "footprint")
            guard footprint >= 0, footprint.isFinite, footprint < 1.8e19 else { throw ProtocolError.badField("footprint") }
            let audioPeak = try optionalNumber(object, "audioPeak")
            if let audioPeak, !audioPeak.isFinite { throw ProtocolError.badField("audioPeak") }
            return .stats(StatsEvent(footprint: UInt64(footprint), fps: try number(object, "fps"),
                                     frames: Int64(try integer(object, "frames")),
                                     skipped: Int64(try integer(object, "skipped")),
                                     paused: try bool(object, "paused"),
                                     loaded: try optionalBool(object, "loaded") ?? false,
                                     time: try optionalNumber(object, "time") ?? 0,
                                     unchanged: Int64(try optionalInteger(object, "unchanged") ?? 0),
                                     readsAudio: try optionalBool(object, "readsAudio"),
                                     audioFrames: try optionalInteger(object, "audioFrames").map(Int64.init),
                                     audioPeak: audioPeak))
        case "log":
            let level = LogLevel(rawValue: try optionalString(object, "level") ?? "info") ?? .info
            return .log(level: level, text: try string(object, "text"))
        case "error":
            return .error(text: try string(object, "text"), fatal: try optionalBool(object, "fatal") ?? false)
        default:
            return .unknown(type: type)
        }
    }

    // MARK: Field access

    private static func parseObject(_ line: String) throws -> JSONValue {
        guard line.utf8.count <= SceneHostProtocolVersion.maximumLineBytes else { throw ProtocolError.lineTooLong }
        let data = Data(line.utf8)
        let limit = SceneHostProtocolVersion.maximumNestingDepth
        guard JSONValue.nestingDepth(ofText: data, stoppingAbove: limit) <= limit else { throw ProtocolError.nestedTooDeeply }
        guard let value = JSONValue.parse(data, maximumDepth: limit) else { throw ProtocolError.notJSON }
        guard case .object = value else { throw ProtocolError.notAnObject }
        return value
    }

    private static func string(_ object: JSONValue, _ name: String) throws -> String {
        let value = object[name]
        if value.isNull { throw ProtocolError.missingField(name) }
        guard let string = value.stringValue else { throw ProtocolError.badField(name) }
        return string
    }

    private static func optionalString(_ object: JSONValue, _ name: String) throws -> String? {
        let value = object[name]
        if value.isNull { return nil }
        guard let string = value.stringValue else { throw ProtocolError.badField(name) }
        return string
    }

    private static func number(_ object: JSONValue, _ name: String) throws -> Double {
        let value = object[name]
        if value.isNull { throw ProtocolError.missingField(name) }
        guard let number = value.doubleValue else { throw ProtocolError.badField(name) }
        return number
    }

    private static func optionalNumber(_ object: JSONValue, _ name: String) throws -> Double? {
        let value = object[name]
        if value.isNull { return nil }
        guard let number = value.doubleValue else { throw ProtocolError.badField(name) }
        return number
    }

    private static func integer(_ object: JSONValue, _ name: String) throws -> Int {
        let value = object[name]
        if value.isNull { throw ProtocolError.missingField(name) }
        guard let integer = value.intValue else { throw ProtocolError.badField(name) }
        return integer
    }

    private static func optionalInteger(_ object: JSONValue, _ name: String) throws -> Int? {
        let value = object[name]
        if value.isNull { return nil }
        guard let integer = value.intValue else { throw ProtocolError.badField(name) }
        return integer
    }

    private static func bool(_ object: JSONValue, _ name: String) throws -> Bool {
        let value = object[name]
        if value.isNull { throw ProtocolError.missingField(name) }
        guard let bool = value.boolValue else { throw ProtocolError.badField(name) }
        return bool
    }

    private static func optionalBool(_ object: JSONValue, _ name: String) throws -> Bool? {
        let value = object[name]
        if value.isNull { return nil }
        guard let bool = value.boolValue else { throw ProtocolError.badField(name) }
        return bool
    }

    private static func optionalObject(_ object: JSONValue, _ name: String) throws -> [String: JSONValue]? {
        let value = object[name]
        if value.isNull { return nil }
        guard let fields = value.objectValue else { throw ProtocolError.badField(name) }
        return fields
    }

    private static func optionalArray(_ object: JSONValue, _ name: String) throws -> [JSONValue]? {
        let value = object[name]
        if value.isNull { return nil }
        guard let array = value.arrayValue else { throw ProtocolError.badField(name) }
        return array
    }

    private static func strings(_ object: JSONValue, _ name: String) throws -> [String] {
        var out: [String] = []
        for entry in try optionalArray(object, name) ?? [] {
            guard let string = entry.stringValue else { throw ProtocolError.badField(name) }
            out.append(string)
        }
        return out
    }

    /// Rounds to this many decimal places. A number so large that the scaling leaves the range of
    /// a double is returned as it is: it has no decimal places to round, and writing the overflow
    /// (infinity, which JSON spells `null`) would turn it into "no value" on the other side. That
    /// happened to a `load` with a start time of 1.7e308: the host read `"time":null`, started
    /// its clock at 0 and accepted a request it would have refused.
    static func rounded(_ value: Double, places: Int) -> Double {
        guard value.isFinite else { return 0 }
        let scale = pow(10, Double(places))
        let scaled = value * scale
        guard scaled.isFinite else { return value }
        return scaled.rounded() / scale
    }
}

/// Cuts a byte stream into lines. A line longer than the protocol limit is reported once as
/// `tooLong` and the bytes up to the next line feed are dropped.
public struct LineFramer {
    public enum Output: Equatable {
        case line(String)
        case tooLong
        /// Bytes that are not valid UTF-8.
        case notText
    }

    private var buffer = Data()
    private var discarding = false
    private let limit: Int

    public init(limit: Int = SceneHostProtocolVersion.maximumLineBytes) {
        self.limit = limit
    }

    public mutating func append(_ data: Data) -> [Output] {
        var outputs: [Output] = []
        var rest = data[...]
        while let newline = rest.firstIndex(of: 0x0A) {
            let piece = rest[rest.startIndex..<newline]
            rest = rest[rest.index(after: newline)...]
            if discarding {
                discarding = false
                buffer.removeAll(keepingCapacity: true)
                continue
            }
            if buffer.count + piece.count > limit {
                buffer.removeAll(keepingCapacity: true)
                outputs.append(.tooLong)
                continue
            }
            buffer.append(piece)
            // A carriage return before the line feed is tolerated.
            if buffer.last == 0x0D { buffer.removeLast() }
            if !buffer.isEmpty {
                if let text = String(data: buffer, encoding: .utf8) {
                    outputs.append(.line(text))
                } else {
                    outputs.append(.notText)
                }
            }
            buffer.removeAll(keepingCapacity: true)
        }
        if !discarding {
            if buffer.count + rest.count > limit {
                buffer.removeAll(keepingCapacity: true)
                discarding = true
                outputs.append(.tooLong)
            } else {
                buffer.append(rest)
            }
        }
        return outputs
    }

    /// Bytes received after the last line feed.
    public var pendingByteCount: Int { buffer.count }
}
