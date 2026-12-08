import Foundation
import WEKit

// «Поделиться JSON'ом» and «Вставить» of «Ваши пресеты» in Wallpaper Engine's own form (round 2
// of 1.0.0): one flat JSON object `{key: value}` that holds the wallpaper's own properties by
// their names next to the built-in rows of the panel under Wallpaper Engine's key names; «Копировать»
// puts Base64 of that text on the clipboard. The same object is what a Workshop preset's
// `project.json` carries and what `-control applyProperties` takes.
//
// Source of the form: the interface code of Wallpaper Engine 2.8.42 as read by the research of
// 2026-12-01 (`content/reports/research11/behaviour/report.txt`, «Поделиться JSON'ом»), and the
// key names of real `config.json` files (`NOTES.md`, "Windows files"). Written anew here.
//
// The built-in rows and their values:
//
//   volume             0…100            the loudness × 100
//   rate               10…400           the rate × 100
//   cameraparallax     true/false       parallax
//   audioprocessing    true/false       audio
//   alignment          0, 2, 3          scaling fill, stretch, center (1 and 4 are not carried
//                                       until the numbers are checked on his PC: `fit` and `free`
//                                       are not written, 1 and 4 are named and skipped)
//   alignmentposition  0…100            position
//   alignmentx, alignmenty  0…100       panX, panY
//   alignmentz         1…1000           zoom
//   alignmentfliph     true/false       flip
//   wcc_v, wcc_amt     name, 0…100      filter, filterStrength
//   wec_e              true/false       color
//   wec_brs, wec_con, wec_sa, wec_hue  0…100   brightness, contrast, saturation, hue
//
// The colour of the bars and the frame-rate limit have no row in Wallpaper Engine and are not
// written. Driftglass's own document of before (`"format": "driftglass-preset"`) is still read.

/// What a pasted preset holds.
public struct WEPresetValues: Sendable, Equatable {
    public enum Format: String, Sendable, Codable {
        /// Wallpaper Engine's flat object.
        case wallpaperEngine = "wallpaper-engine"
        /// Driftglass's own document of before round 2.
        case driftglass
    }

    public struct Skipped: Sendable, Equatable, Codable {
        public var key: String
        public var reason: String
    }

    public var format: Format
    /// The text was Base64 and was decoded first.
    public var wasBase64 = false
    /// The wallpaper's own values, by property name. What the wallpaper does not declare is the
    /// window's business (it skips and names such values when the preset is loaded).
    public var properties: [String: PropertyValue] = [:]
    /// The names of `properties` in the order of the text.
    public var propertyOrder: [String] = []
    public var options = PlaybackOptions()
    /// The loudness, 0 to 1; nil when the text does not set it.
    public var volume: Double?
    /// Members that were not taken, each with the reason.
    public var skipped: [Skipped] = []
    /// Only in Driftglass's own document: the name and what it was made for.
    public var name: String?
    public var wallpaperTitle: String?
    public var wallpaperKind: String?
    public var workshopID: String?

    public var isEmpty: Bool { properties.isEmpty && options.isEmpty && volume == nil }
}

public enum WEPresetJSON {
    /// The largest text that is read (as the window's own document of before).
    public static let maximumBytes = 256 * 1024
    public static let maximumDepth = 8
    public static let maximumProperties = Preset.maximumProperties
    public static let maximumTextBytes = Preset.maximumTextBytes
    public static let driftglassFormat = "driftglass-preset"
    public static let driftglassVersion = 1

    /// Why a text is not a preset.
    public enum ReadError: Error, Equatable, Sendable, CustomStringConvertible {
        case tooLarge(bytes: Int)
        case tooDeep
        /// Neither JSON nor Base64 of JSON.
        case notJSON
        case notAnObject
        case tooManyValues(Int)
        /// Driftglass's own document with a version this version does not know.
        case unknownVersion(String)
        /// Driftglass's own document with a member of the wrong type.
        case wrongType(field: String)
        /// Driftglass's own document with a value its option does not take.
        case optionRefused(String)

        public var description: String {
            switch self {
            case .tooLarge(let bytes): return "the text is too large (\(bytes) bytes; at most \(WEPresetJSON.maximumBytes))"
            case .tooDeep: return "the text is nested deeper than \(WEPresetJSON.maximumDepth) levels"
            case .notJSON: return "the text is neither JSON nor Base64 of JSON"
            case .notAnObject: return "the JSON is not an object of names and values"
            case .tooManyValues(let count): return "too many values (\(count); at most \(WEPresetJSON.maximumProperties))"
            case .unknownVersion(let version): return "the preset version \(version) is not known (known: \(WEPresetJSON.driftglassVersion))"
            case .wrongType(let field): return "\(field) has the wrong type"
            case .optionRefused(let name): return "the value of the option \(name) is not one it takes"
            }
        }
    }

    /// Wallpaper Engine's built-in keys, in the order they are written.
    public static let builtInKeys = ["volume", "rate", "cameraparallax", "audioprocessing", "alignment", "alignmentposition", "alignmentx", "alignmenty",
                                     "alignmentz", "alignmentfliph", "wcc_v", "wcc_amt", "wec_e", "wec_brs", "wec_sa", "wec_con", "wec_hue"]

    /// Wallpaper Engine's `alignment` number of a scaling, where it is settled.
    static let alignmentNumbers: [String: Int64] = ["fill": 0, "stretch": 2, "center": 3]

    // MARK: Writing

    static func number(_ value: Double) -> JSONValue {
        if value == value.rounded(), abs(value) < 9e15 { return .int(Int64(value)) }
        return .double(value)
    }

    /// A number that came out of a multiplication, without the noise of binary fractions
    /// (0.7 × 100 is written 70, not 70.00000000000001).
    static func scaled(_ value: Double) -> JSONValue {
        number((value * 1e6).rounded() / 1e6)
    }

    static func json(_ value: PropertyValue) -> JSONValue {
        switch value {
        case .bool(let flag): return .bool(flag)
        case .number(let number): return WEPresetJSON.number(number)
        case .string(let text): return .string(text)
        }
    }

    /// The flat object of one wallpaper's values as text with indentation, as Wallpaper Engine
    /// shows it in «Поделиться пресетом»: first the wallpaper's own properties (in `order`; names
    /// that `order` leaves out follow by name), then the built-in rows that are set. A property
    /// that has the name of a built-in row wins: the row is then not written. `notWritten` names
    /// what has no place in this form (the colour of the bars, the frame-rate limit, the scalings
    /// `fit` and `free`).
    public static func encode(properties: [String: PropertyValue], order: [String] = [], volume: Double?, options: PlaybackOptions) -> (json: String, notWritten: [String]) {
        var pairs: [(String, JSONValue)] = []
        var written = Set<String>()
        for name in order + properties.keys.sorted() where written.insert(name).inserted {
            if let value = properties[name] { pairs.append((name, json(value))) }
        }
        var notWritten: [String] = []
        func row(_ key: String, _ value: JSONValue?) {
            guard let value, !written.contains(key) else { return }
            pairs.append((key, value))
        }
        row("volume", volume.map { scaled($0 * 100) })
        row("rate", options.rate.map { scaled($0 * 100) })
        row("cameraparallax", options.parallax.map { .bool($0) })
        row("audioprocessing", options.audio.map { .bool($0) })
        if let scaling = options.scaling {
            if let number = alignmentNumbers[scaling] {
                row("alignment", .int(number))
            } else {
                notWritten.append("scaling \(scaling)")
            }
        }
        row("alignmentposition", options.position.map(number))
        row("alignmentx", options.panX.map(number))
        row("alignmenty", options.panY.map(number))
        row("alignmentz", options.zoom.map(number))
        row("alignmentfliph", options.flip.map { .bool($0) })
        row("wcc_v", options.filter.map { .string($0) })
        row("wcc_amt", options.filterStrength.map(number))
        row("wec_e", options.color.map { .bool($0) })
        row("wec_brs", options.brightness.map(number))
        row("wec_sa", options.saturation.map(number))
        row("wec_con", options.contrast.map(number))
        row("wec_hue", options.hue.map(number))
        if options.background != nil { notWritten.append("background") }
        if options.fps != nil { notWritten.append("fps") }
        return (JSONValue.object(JSONObject(pairs)).serialized(pretty: true), notWritten)
    }

    /// What «Копировать» puts on the clipboard: Base64 of the text (its UTF-8 bytes; Wallpaper
    /// Engine's own `btoa` gives the same for a text without letters beyond Latin-1's ASCII half
    /// and fails for Cyrillic, which this does not).
    public static func base64(_ json: String) -> String {
        Data(json.utf8).base64EncodedString()
    }

    // MARK: Reading

    /// The deepest nesting of arrays and objects in a JSON text, counted without parsing it
    /// (brackets inside strings do not count). Stops counting past `limit`.
    static func depth(of bytes: [UInt8], limit: Int) -> Int {
        var depth = 0
        var deepest = 0
        var inString = false
        var escaped = false
        for byte in bytes {
            if inString {
                if escaped { escaped = false } else if byte == UInt8(ascii: "\\") { escaped = true } else if byte == UInt8(ascii: "\"") { inString = false }
                continue
            }
            switch byte {
            case UInt8(ascii: "\""): inString = true
            case UInt8(ascii: "{"), UInt8(ascii: "["):
                depth += 1
                deepest = max(deepest, depth)
                if deepest > limit { return deepest }
            case UInt8(ascii: "}"), UInt8(ascii: "]"): depth -= 1
            default: break
            }
        }
        return deepest
    }

    /// The text behind a Base64 line; nil when it is not Base64 of a text that begins like a
    /// JSON object. UTF-8 first; bytes that are not UTF-8 are read as Latin-1, which is what
    /// Wallpaper Engine's `btoa` wrote them from.
    static func textFromBase64(_ text: String) -> String? {
        let compact = String(text.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) })
        guard !compact.isEmpty, compact.utf8.allSatisfy({ byte in
            (byte >= 0x30 && byte <= 0x39) || (byte >= 0x41 && byte <= 0x5A) || (byte >= 0x61 && byte <= 0x7A) || byte == 0x2B || byte == 0x2F || byte == 0x3D
                || byte == 0x2D || byte == 0x5F
        }) else { return nil }
        var standard = compact.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while standard.utf8.count % 4 != 0 { standard.append("=") }
        guard let data = Data(base64Encoded: standard), !data.isEmpty else { return nil }
        let decoded = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1)
        guard let decoded, decoded.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("{") else { return nil }
        return decoded
    }

    static func value(_ json: JSONValue) -> PropertyValue? {
        switch json {
        case .bool(let flag): return .bool(flag)
        case .int(let number): return .number(Double(number))
        case .double(let number): return number.isFinite ? .number(number) : nil
        case .string(let text): return .string(text)
        default: return nil
        }
    }

    /// Reads a preset from a text: Wallpaper Engine's flat object, Base64 of it, or Driftglass's
    /// own document (also as Base64).
    ///
    /// `declared`: the names of the properties the wallpaper declares. A member with such a name
    /// is the wallpaper's own value even when a built-in row has the same name. nil: not known;
    /// every member that is not a built-in row is taken as a property.
    ///
    /// The whole text is refused (`ReadError`) when it is too large, too deep, not JSON, not an
    /// object, or holds too many values. Inside a flat object a single member that cannot be
    /// used (a list, a number out of its row's range, an `alignment` that is not carried) is
    /// skipped and named in `skipped`; the rest is taken, as Wallpaper Engine takes the keys it
    /// knows.
    public static func decode(_ text: String, declared: Set<String>? = nil) throws(ReadError) -> WEPresetValues {
        guard text.utf8.count <= maximumBytes else { throw .tooLarge(bytes: text.utf8.count) }
        var source = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if source.hasPrefix("\u{FEFF}") { source.removeFirst() }
        var wasBase64 = false
        if !source.hasPrefix("{") {
            guard let decoded = textFromBase64(source) else { throw .notJSON }
            source = decoded
            wasBase64 = true
        }
        let bytes = Array(source.utf8)
        guard bytes.count <= maximumBytes else { throw .tooLarge(bytes: bytes.count) }
        guard depth(of: bytes, limit: maximumDepth) <= maximumDepth else { throw .tooDeep }
        guard let parsed = try? JSONValue.parse(Data(bytes)) else { throw .notJSON }
        guard let object = parsed.objectValue else { throw .notAnObject }
        var result: WEPresetValues
        if object["format"]?.stringValue == driftglassFormat {
            result = try readOwnDocument(object)
        } else {
            result = try readFlat(object, declared: declared)
        }
        result.wasBase64 = wasBase64
        return result
    }

    static func readFlat(_ object: JSONObject, declared: Set<String>?) throws(ReadError) -> WEPresetValues {
        guard object.count <= maximumProperties + builtInKeys.count else { throw .tooManyValues(object.count) }
        var result = WEPresetValues(format: .wallpaperEngine)
        var panel: [JSONObjectPair] = []
        for (key, raw) in object.pairs {
            func skip(_ reason: String) { result.skipped.append(WEPresetValues.Skipped(key: String(key.prefix(80)), reason: reason)) }
            guard !key.isEmpty, key.utf8.count <= 200 else {
                skip("a name must be 1 to 200 bytes")
                continue
            }
            let isBuiltIn = builtInKeys.contains(key) && declared?.contains(key) != true
            if isBuiltIn {
                panel.append(JSONObjectPair(key: key, value: raw))
                continue
            }
            guard let typed = value(raw) else {
                skip("the value is not true, false, a number or a text")
                continue
            }
            if case .string(let found) = typed, found.utf8.count > maximumTextBytes {
                skip("the text is longer than \(maximumTextBytes) bytes")
                continue
            }
            guard result.properties.count < maximumProperties else { throw .tooManyValues(object.count) }
            if result.properties.updateValue(typed, forKey: key) == nil { result.propertyOrder.append(key) }
        }
        var converted = WindowsSettings.Converted()
        for pair in panel {
            WindowsSettings.applyPanel(pair.key, pair.value, to: &converted)
        }
        result.options = converted.options
        result.volume = converted.volume
        for refusal in converted.refused {
            result.skipped.append(WEPresetValues.Skipped(key: refusal.key, reason: refusal.reason))
        }
        if (try? result.options.validate()) == nil {
            result.options = PlaybackOptions()
            result.skipped.append(WEPresetValues.Skipped(key: "options", reason: "the options together are not valid"))
        }
        return result
    }

    /// Driftglass's own document of before round 2: `{"format": "driftglass-preset", "version":
    /// 1, "name", "wallpaper": {"title", "kind", "workshopId"}, "properties": {…}, "options":
    /// {…}}`. Strict about the shape, as the window's reader was: a member of the wrong type, an
    /// unknown version and a value an option does not take refuse the whole document; an option
    /// name this version does not know is skipped and named.
    static func readOwnDocument(_ object: JSONObject) throws(ReadError) -> WEPresetValues {
        switch object["version"] {
        case .int(let number)? where number == Int64(driftglassVersion): break
        case .double(let number)? where number == Double(driftglassVersion): break
        case let other?: throw .unknownVersion(String((other.looseString ?? other.typeName).prefix(20)))
        case nil: throw .unknownVersion("—")
        }
        func string(_ value: JSONValue?, field: String) throws(ReadError) -> String? {
            guard let value, !value.isNull else { return nil }
            guard let found = value.stringValue, found.utf8.count <= 200 else { throw .wrongType(field: field) }
            return found
        }
        var result = WEPresetValues(format: .driftglass)
        result.name = try string(object["name"], field: "name")
        if let wallpaper = object["wallpaper"], !wallpaper.isNull {
            guard let members = wallpaper.objectValue else { throw .wrongType(field: "wallpaper") }
            result.wallpaperTitle = try string(members["title"], field: "wallpaper.title")
            result.wallpaperKind = try string(members["kind"], field: "wallpaper.kind")
            result.workshopID = try string(members["workshopId"], field: "wallpaper.workshopId")
            if let id = result.workshopID, !(id.utf8.count <= 20 && !id.isEmpty && id.allSatisfy({ $0.isASCII && $0.isNumber })) {
                throw .wrongType(field: "wallpaper.workshopId")
            }
        }
        if let raw = object["properties"], !raw.isNull {
            guard let members = raw.objectValue else { throw .wrongType(field: "properties") }
            guard members.count <= maximumProperties else { throw .tooManyValues(members.count) }
            for (key, entry) in members.pairs {
                let field = "properties.\(key.prefix(60))"
                guard !key.isEmpty, key.utf8.count <= 200, let typed = value(entry) else { throw .wrongType(field: field) }
                if case .string(let found) = typed, found.utf8.count > maximumTextBytes { throw .wrongType(field: field) }
                if result.properties.updateValue(typed, forKey: key) == nil { result.propertyOrder.append(key) }
            }
        }
        if let raw = object["options"], !raw.isNull {
            guard let members = raw.objectValue else { throw .wrongType(field: "options") }
            guard members.count <= 64 else { throw .tooManyValues(members.count) }
            for (key, entry) in members.pairs.sorted(by: { $0.key < $1.key }) {
                guard let typed = value(entry) else { throw .wrongType(field: "options.\(key.prefix(60))") }
                switch takeOwnOption(key, typed, into: &result) {
                case .taken: break
                case .unknown: result.skipped.append(WEPresetValues.Skipped(key: String(key.prefix(60)), reason: "this version does not know the option"))
                case .refused: throw .optionRefused(String(key.prefix(60)))
                }
            }
        }
        return result
    }

    enum OwnOptionOutcome { case taken, unknown, refused }

    /// One member of `options` of Driftglass's own document, by the agent's option names.
    static func takeOwnOption(_ name: String, _ value: PropertyValue, into result: inout WEPresetValues) -> OwnOptionOutcome {
        func number(_ range: ClosedRange<Double>) -> Double? {
            guard case .number(let found) = value, found.isFinite, range.contains(found) else { return nil }
            return found
        }
        func flag() -> Bool? {
            guard case .bool(let found) = value else { return nil }
            return found
        }
        func text() -> String? {
            guard case .string(let found) = value else { return nil }
            return found
        }
        func set<T>(_ found: T?, _ write: (T) -> Void) -> OwnOptionOutcome {
            guard let found else { return .refused }
            write(found)
            return .taken
        }
        let percent = PlaybackOptions.percentRange
        switch name {
        case "volume": return set(number(0...1)) { result.volume = $0 }
        case "rate": return set(number(PlaybackOptions.rateRange)) { result.options.rate = $0 }
        case "scaling": return set(text().flatMap { PlaybackOptions.scalings.contains($0) ? $0 : nil }) { result.options.scaling = $0 }
        case "background": return set(text().flatMap { PlaybackOptions.colourComponents($0) == nil ? nil : $0 }) { result.options.background = $0 }
        case "flip": return set(flag()) { result.options.flip = $0 }
        case "fps":
            return set(number(Double(PlaybackOptions.fpsRange.lowerBound)...Double(PlaybackOptions.fpsRange.upperBound)).flatMap { Int(exactly: $0) }) { result.options.fps = $0 }
        case "color": return set(flag()) { result.options.color = $0 }
        case "brightness": return set(number(percent)) { result.options.brightness = $0 }
        case "contrast": return set(number(percent)) { result.options.contrast = $0 }
        case "saturation": return set(number(percent)) { result.options.saturation = $0 }
        case "hue": return set(number(percent)) { result.options.hue = $0 }
        case "filter": return set(text().flatMap { PlaybackOptions.isFilterName($0) ? $0 : nil }) { result.options.filter = $0 }
        case "filterStrength": return set(number(percent)) { result.options.filterStrength = $0 }
        case "parallax": return set(flag()) { result.options.parallax = $0 }
        case "audio": return set(flag()) { result.options.audio = $0 }
        case "position": return set(number(percent)) { result.options.position = $0 }
        case "panX": return set(number(percent)) { result.options.panX = $0 }
        case "panY": return set(number(percent)) { result.options.panY = $0 }
        case "zoom": return set(number(PlaybackOptions.zoomRange)) { result.options.zoom = $0 }
        default: return .unknown
        }
    }
}

/// Wallpaper Engine's «Фильтр изображений»: the 25 numbered entries of its list, in its order.
/// `stem` is the value of `wcc_v` and the name of the colour table in `assets/materials/lut`;
/// the window shows «N название». Source: the interface code of Wallpaper Engine 2.8.42
/// (`content/reports/research11/behaviour/report.txt`).
public enum WEImageFilters {
    public struct Entry: Sendable, Equatable {
        /// 1 to 25.
        public var number: Int
        public var stem: String
        public var russianName: String
    }

    public static let numbered: [Entry] = [
        ("k23_b", "Яркий контраст"), ("lutx32_adventure", "Кромешная тьма"), ("lutx32_coloration", "Насыщенные цвета"),
        ("simple_film", "Насыщенность теней"), ("lutx32_bluenavy", "Лунный свет"), ("80s_post-apocalyptic_action", "Ночь"),
        ("desert_4", "Пустыня"), ("desperado", "Полдень"), ("lutx32_dusk", "Рассвет"), ("lutx32_honeyb", "Мед"),
        ("lutx32_sandyskyd", "Осень"), ("lutx32_slate", "Современная сепия"), ("lutx32_westernf", "Вестерн"), ("setting_sun", "Закат"),
        ("tower", "Взрыв цвета"), ("lutx32_amber", "Янтарь"), ("aliens_2", "Ядовитый зеленый"), ("lutx32_daisy", "Ромашки"),
        ("lutx32_emeraldd", "Изумруд"), ("lutx32_ferne", "Облачность"), ("lutx32_backsea", "Синева"), ("lutx32_beach", "Пляж"),
        ("lutx32_studio", "Студийный свет"), ("sharp_wasteland", "Пустошь"), ("gamebob_2", "Ретроигры"),
    ].enumerated().map { Entry(number: $0.offset + 1, stem: $0.element.0, russianName: $0.element.1) }

    /// The entry of a stem, case ignored; nil for a table that is not one of the 25.
    public static func entry(stem: String) -> Entry? {
        let wanted = stem.lowercased()
        return numbered.first { $0.stem == wanted }
    }
}
