import Foundation

/// The JSON document of «Поделиться JSON'ом» (increment 6), which «Загрузить» reads back from a
/// file or from the clipboard:
///
/// ```json
/// {
///   "format": "driftglass-preset",
///   "version": 1,
///   "name": "Вечер",
///   "wallpaper": {"title": "Ночное небо", "kind": "scene", "workshopId": "2900000001"},
///   "properties": {"schemecolor": "0.2 0.4 1", "speed": 3, "clouds": true},
///   "options": {"rate": 0.5, "color": true, "brightness": 60, "filter": "lutx32_daisy", "volume": 0.4}
/// }
/// ```
///
/// `wallpaper` only says what the preset was made for (`workshopId` only for a Workshop file);
/// `properties` are the wallpaper's own values (true, false, a number or text); `options` carries
/// the names of the agent's playback options. Reading is strict about the shape and refuses, with
/// words, what could only be a mistake or an attack: a text over 256 KiB, nesting deeper than 8,
/// another `format`, a `version` this version does not know, a field of the wrong type, more than
/// 500 properties, a text value over 4096 bytes, a number that is not finite. An option name this
/// version does not know is skipped and named (a newer version may add options); a value of a
/// known option that the option does not take is refused.
public struct PresetDocument: Sendable, Equatable {
    public static let format = "driftglass-preset"
    public static let version = 1
    public static let maximumBytes = 256 * 1024
    public static let maximumDepth = 8
    public static let maximumProperties = 500
    public static let maximumTextBytes = 4096

    public var name: String?
    public var wallpaperTitle: String?
    public var wallpaperKind: String?
    public var workshopID: String?
    public var properties: [String: PropertyValue]
    public var options: OptionValues
    /// Option names of the document that this version does not know (skipped).
    public var unknownOptions: [String] = []

    public init(name: String?, wallpaperTitle: String?, wallpaperKind: String?, workshopID: String?, properties: [String: PropertyValue],
                options: OptionValues) {
        self.name = name
        self.wallpaperTitle = wallpaperTitle
        self.wallpaperKind = wallpaperKind
        self.workshopID = workshopID
        self.properties = properties
        self.options = options
    }

    /// Why a text is not a preset of this format, in words for the owner.
    public enum ReadError: Error, Equatable, Sendable {
        case tooLarge(bytes: Int)
        case tooDeep
        case notJSON
        case notAnObject
        case otherFormat
        case unknownVersion(String)
        case wrongType(field: String)
        case tooManyProperties(Int)
        case textTooLong(field: String)
        case notFinite(field: String)
        case optionRefused(String)

        public var text: String { Text.presetDocumentRefused(self) }
    }

    // MARK: Writing

    /// The document as text: keys sorted, two spaces of indentation, slashes unescaped.
    public func encoded() -> String {
        var wallpaper: [String: Any] = [:]
        if let wallpaperTitle { wallpaper["title"] = wallpaperTitle }
        if let wallpaperKind { wallpaper["kind"] = wallpaperKind }
        if let workshopID { wallpaper["workshopId"] = workshopID }
        var object: [String: Any] = ["format": PresetDocument.format, "version": PresetDocument.version,
                                     "properties": properties.mapValues(\.jsonObject), "options": options.requestValues.mapValues(\.jsonObject)]
        if let name { object["name"] = name }
        if !wallpaper.isEmpty { object["wallpaper"] = wallpaper }
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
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

    /// A text from outside (the clipboard) cut to what `read` needs to judge it: unchanged up to
    /// `maximumBytes`; a longer one is cut at the first whole character past the limit, so that it
    /// still reads as too large (a cut in the middle of a character of several bytes, such as
    /// Cyrillic, must not turn it into an empty or a different text).
    public static func bounded(_ text: String) -> String {
        let utf8 = text.utf8
        guard var end = utf8.index(utf8.startIndex, offsetBy: maximumBytes + 1, limitedBy: utf8.endIndex), end < utf8.endIndex else {
            return text
        }
        while end < utf8.endIndex, end.samePosition(in: text.unicodeScalars) == nil { end = utf8.index(after: end) }
        return String(String.UnicodeScalarView(text.unicodeScalars[..<end]))
    }

    public static func read(_ text: String) throws(ReadError) -> PresetDocument {
        let bytes = Array(text.utf8)
        guard bytes.count <= maximumBytes else { throw .tooLarge(bytes: bytes.count) }
        guard depth(of: bytes, limit: maximumDepth) <= maximumDepth else { throw .tooDeep }
        guard let parsed = try? JSONSerialization.jsonObject(with: Data(bytes), options: []) else { throw .notJSON }
        guard let object = parsed as? [String: Any] else { throw .notAnObject }
        guard object["format"] as? String == format else { throw .otherFormat }
        // The version must be the whole number this version writes; anything else is unknown.
        guard let number = object["version"] as? NSNumber, !Lenient.isBoolean(number) else {
            throw .unknownVersion(object["version"].map { "\($0)" } ?? "—")
        }
        guard number.doubleValue == Double(version) else { throw .unknownVersion(number.stringValue) }

        func string(_ value: Any?, field: String) throws(ReadError) -> String? {
            guard let value, !(value is NSNull) else { return nil }
            guard let found = value as? String else { throw .wrongType(field: field) }
            guard found.utf8.count <= 200 else { throw .textTooLong(field: field) }
            return found
        }
        let name = try string(object["name"], field: "name")
        var title: String?
        var kind: String?
        var workshopID: String?
        if let raw = object["wallpaper"], !(raw is NSNull) {
            guard let wallpaper = raw as? [String: Any] else { throw .wrongType(field: "wallpaper") }
            title = try string(wallpaper["title"], field: "wallpaper.title")
            kind = try string(wallpaper["kind"], field: "wallpaper.kind")
            workshopID = try string(wallpaper["workshopId"], field: "wallpaper.workshopId")
            if let id = workshopID, !(id.utf8.count <= 20 && !id.isEmpty && id.allSatisfy({ $0.isASCII && $0.isNumber })) { throw .wrongType(field: "wallpaper.workshopId") }
        }

        var properties: [String: PropertyValue] = [:]
        if let raw = object["properties"], !(raw is NSNull) {
            guard let values = raw as? [String: Any] else { throw .wrongType(field: "properties") }
            guard values.count <= maximumProperties else { throw .tooManyProperties(values.count) }
            for (key, value) in values {
                let field = "properties.\(DisplayText.clean(key, limit: 60))"
                guard !key.isEmpty, key.utf8.count <= 200 else { throw .wrongType(field: field) }
                guard let typed = PropertyValue(json: value) else { throw .wrongType(field: field) }
                switch typed {
                case .number(let number) where !number.isFinite: throw .notFinite(field: field)
                case .string(let found) where found.utf8.count > maximumTextBytes: throw .textTooLong(field: field)
                default: break
                }
                properties[key] = typed
            }
        }

        var options = OptionValues()
        var unknown: [String] = []
        if let raw = object["options"], !(raw is NSNull) {
            guard let values = raw as? [String: Any] else { throw .wrongType(field: "options") }
            guard values.count <= 64 else { throw .tooManyProperties(values.count) }
            for (key, value) in values.sorted(by: { $0.key < $1.key }) {
                guard let option = OptionName(rawValue: key) else {
                    unknown.append(DisplayText.clean(key, limit: 60))
                    continue
                }
                guard let typed = PropertyValue(json: value) else { throw .wrongType(field: "options.\(key)") }
                if case .number(let number) = typed, !number.isFinite { throw .notFinite(field: "options.\(key)") }
                // In range exactly, as the agent takes it: a number is not moved.
                guard let accepted = OptionValues.accepted(option, typed), accepted == typed || PresetDocument.sameNumber(accepted, typed) else {
                    throw .optionRefused(key)
                }
                options[option] = accepted
            }
        }
        var document = PresetDocument(name: name, wallpaperTitle: title, wallpaperKind: kind, workshopID: workshopID, properties: properties, options: options)
        document.unknownOptions = unknown
        return document
    }

    /// Two numbers that differ only by the noise of decimal writing.
    static func sameNumber(_ left: PropertyValue, _ right: PropertyValue) -> Bool {
        guard case .number(let a) = left, case .number(let b) = right else { return false }
        return abs(a - b) < 1e-9
    }
}
