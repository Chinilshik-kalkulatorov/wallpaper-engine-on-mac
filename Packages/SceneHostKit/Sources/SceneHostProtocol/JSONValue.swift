import Foundation

/// A JSON value. User property values travel through the protocol unchanged, so the protocol
/// needs a type for "any JSON".
public enum JSONValue: Sendable, Equatable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    public var stringValue: String? { if case .string(let value) = self { return value }; return nil }
    public var doubleValue: Double? { if case .number(let value) = self { return value }; return nil }
    public var boolValue: Bool? { if case .bool(let value) = self { return value }; return nil }
    public var arrayValue: [JSONValue]? { if case .array(let value) = self { return value }; return nil }
    public var objectValue: [String: JSONValue]? { if case .object(let value) = self { return value }; return nil }
    public var isNull: Bool { self == .null }

    /// An integer, when the number is integral and exactly representable.
    public var intValue: Int? {
        guard case .number(let value) = self, value.isFinite, value == value.rounded(),
              abs(value) <= 9_007_199_254_740_992 else { return nil }
        return Int(value)
    }

    public subscript(key: String) -> JSONValue {
        if case .object(let fields) = self { return fields[key] ?? .null }
        return .null
    }

    // MARK: Parsing

    /// Parses one JSON document. Returns nil when the text is not valid JSON, or when arrays and
    /// objects nest deeper than `maximumDepth`.
    public static func parse(_ text: String, maximumDepth: Int = SceneHostProtocolVersion.maximumNestingDepth) -> JSONValue? {
        parse(Data(text.utf8), maximumDepth: maximumDepth)
    }

    public static func parse(_ data: Data, maximumDepth: Int = SceneHostProtocolVersion.maximumNestingDepth) -> JSONValue? {
        // The depth is checked on the raw text first, without recursion: both JSONSerialization
        // and the conversion below recurse once per level, and a few hundred levels are enough to
        // overflow the 512 KiB stack of a dispatch worker thread (a crash, not an error).
        guard nestingDepth(ofText: data, stoppingAbove: maximumDepth) <= maximumDepth else { return nil }
        guard let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
            return nil
        }
        return JSONValue(foundation: object, maximumDepth: maximumDepth)
    }

    /// The deepest nesting of arrays and objects in JSON text: 0 for a scalar, 1 for `[]` or `{}`.
    /// Brackets inside strings do not count. Works on any bytes, valid JSON or not, without
    /// recursion. Stops counting as soon as the depth exceeds `limit` and returns `limit + 1`.
    public static func nestingDepth(ofText data: Data, stoppingAbove limit: Int = .max) -> Int {
        var depth = 0, deepest = 0
        var inString = false, escaped = false
        for byte in data {
            if inString {
                if escaped { escaped = false }
                else if byte == 0x5C { escaped = true }          // backslash
                else if byte == 0x22 { inString = false }       // quote
                continue
            }
            switch byte {
            case 0x22: inString = true
            case 0x5B, 0x7B:                                    // [ {
                depth += 1
                if depth > deepest {
                    deepest = depth
                    if deepest > limit { return deepest }
                }
            case 0x5D, 0x7D: depth = max(0, depth - 1)         // ] }
            default: break
            }
        }
        return deepest
    }

    /// The deepest nesting of arrays and objects in this value: 0 for a scalar. Computed without
    /// recursion, so it is safe on a value of any depth.
    public var nestingDepth: Int {
        var deepest = 0
        var stack: [(JSONValue, Int)] = [(self, 0)]
        while let entry = stack.popLast() {
            let (value, level) = entry
            switch value {
            case .array(let values):
                deepest = max(deepest, level + 1)
                for element in values { stack.append((element, level + 1)) }
            case .object(let fields):
                deepest = max(deepest, level + 1)
                for element in fields.values { stack.append((element, level + 1)) }
            default:
                break
            }
        }
        return deepest
    }

    /// Converts what JSONSerialization produces. Nil for anything else, and for arrays and
    /// objects nested deeper than `maximumDepth`.
    public init?(foundation object: Any, maximumDepth: Int = SceneHostProtocolVersion.maximumNestingDepth) {
        self.init(foundation: object, level: 0, maximumDepth: maximumDepth)
    }

    private init?(foundation object: Any, level: Int, maximumDepth: Int) {
        switch object {
        case is NSNull:
            self = .null
        case let number as NSNumber:
            // A JSON boolean arrives as the CFBoolean singleton; every other NSNumber is a number.
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                self = .bool(number.boolValue)
            } else {
                self = .number(number.doubleValue)
            }
        case let string as String:
            self = .string(string)
        case let array as [Any]:
            guard level < maximumDepth else { return nil }
            var values: [JSONValue] = []
            values.reserveCapacity(array.count)
            for element in array {
                guard let value = JSONValue(foundation: element, level: level + 1, maximumDepth: maximumDepth) else { return nil }
                values.append(value)
            }
            self = .array(values)
        case let dictionary as [String: Any]:
            guard level < maximumDepth else { return nil }
            var fields: [String: JSONValue] = [:]
            for (key, element) in dictionary {
                guard let value = JSONValue(foundation: element, level: level + 1, maximumDepth: maximumDepth) else { return nil }
                fields[key] = value
            }
            self = .object(fields)
        default:
            return nil
        }
    }

    // MARK: Writing

    /// Compact JSON on a single line: keys sorted, no raw control characters, so the result can
    /// always be sent as one protocol line.
    public var serialized: String {
        var out = ""
        write(to: &out)
        return out
    }

    private func write(to out: inout String) {
        switch self {
        case .null:
            out += "null"
        case .bool(let value):
            out += value ? "true" : "false"
        case .number(let value):
            out += JSONValue.format(value)
        case .string(let value):
            JSONValue.writeString(value, to: &out)
        case .array(let values):
            out += "["
            for (index, value) in values.enumerated() {
                if index > 0 { out += "," }
                value.write(to: &out)
            }
            out += "]"
        case .object(let fields):
            out += "{"
            for (index, key) in fields.keys.sorted().enumerated() {
                if index > 0 { out += "," }
                JSONValue.writeString(key, to: &out)
                out += ":"
                fields[key]!.write(to: &out)
            }
            out += "}"
        }
    }

    /// JSON has no NaN or infinity: they are written as null.
    static func format(_ value: Double) -> String {
        guard value.isFinite else { return "null" }
        if value == value.rounded(), abs(value) < 1e15 { return String(Int64(value)) }
        return "\(value)"
    }

    private static func writeString(_ value: String, to out: inout String) {
        out += "\""
        for scalar in value.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default:
                // Control characters, and the two Unicode line separators that some JSON readers
                // treat as line ends, are always escaped.
                if scalar.value < 0x20 || scalar.value == 0x7F || scalar.value == 0x2028 || scalar.value == 0x2029 {
                    out += String(format: "\\u%04x", scalar.value)
                } else {
                    out.unicodeScalars.append(scalar)
                }
            }
        }
        out += "\""
    }
}

extension JSONValue: ExpressibleByStringLiteral, ExpressibleByBooleanLiteral, ExpressibleByFloatLiteral,
    ExpressibleByIntegerLiteral, ExpressibleByNilLiteral {
    public init(stringLiteral value: String) { self = .string(value) }
    public init(booleanLiteral value: Bool) { self = .bool(value) }
    public init(floatLiteral value: Double) { self = .number(value) }
    public init(integerLiteral value: Int) { self = .number(Double(value)) }
    public init(nilLiteral: ()) { self = .null }
}

extension JSONValue: ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral {
    public init(arrayLiteral elements: JSONValue...) { self = .array(elements) }
    public init(dictionaryLiteral elements: (String, JSONValue)...) {
        self = .object(Dictionary(elements, uniquingKeysWith: { _, last in last }))
    }
}
