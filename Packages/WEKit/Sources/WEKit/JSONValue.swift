import Foundation

/// A JSON tree that keeps what Wallpaper Engine files need and `JSONSerialization` loses: the order
/// of object keys (user properties are listed in file order), the difference between `1` and `true`,
/// and exact 64-bit integers (Workshop ids).
public enum JSONValue: Sendable, Equatable {
    case null
    case bool(Bool)
    case int(Int64)
    case double(Double)
    case string(String)
    case array([JSONValue])
    case object(JSONObject)
}

/// An object whose keys keep the order of the file. A repeated key keeps its first position and
/// its last value.
public struct JSONObject: Sendable, Equatable {
    public private(set) var keys: [String] = []
    private var storage: [String: JSONValue] = [:]

    public init() {}

    public init(_ pairs: [(String, JSONValue)]) {
        for (key, value) in pairs { self[key] = value }
    }

    public var count: Int { keys.count }
    public var isEmpty: Bool { keys.isEmpty }

    public subscript(key: String) -> JSONValue? {
        get { storage[key] }
        set {
            if let newValue {
                if storage.updateValue(newValue, forKey: key) == nil { keys.append(key) }
            } else if storage.removeValue(forKey: key) != nil {
                keys.removeAll { $0 == key }
            }
        }
    }

    /// Key and value pairs in file order.
    public var pairs: [(key: String, value: JSONValue)] {
        keys.compactMap { key in storage[key].map { (key: key, value: $0) } }
    }
}

// MARK: - Access

extension JSONValue {
    /// The member of an object, or `.null` for a missing key or a value that is not an object, so
    /// that lookups chain without optionals.
    public subscript(key: String) -> JSONValue {
        if case .object(let object) = self, let value = object[key] { return value }
        return .null
    }

    public var isNull: Bool {
        if case .null = self { return true }
        return false
    }

    public var stringValue: String? {
        if case .string(let value) = self { return value }
        return nil
    }

    public var boolValue: Bool? {
        if case .bool(let value) = self { return value }
        return nil
    }

    /// A JSON number as a double. Strings are not converted; see `looseDouble`.
    public var doubleValue: Double? {
        switch self {
        case .int(let value): return Double(value)
        case .double(let value): return value
        default: return nil
        }
    }

    /// A JSON number that is a whole number within Int64.
    public var intValue: Int64? {
        switch self {
        case .int(let value): return value
        case .double(let value):
            guard value.isFinite, value == value.rounded(), abs(value) < 9.0e18 else { return nil }
            return Int64(value)
        default: return nil
        }
    }

    public var arrayValue: [JSONValue]? {
        if case .array(let value) = self { return value }
        return nil
    }

    public var objectValue: JSONObject? {
        if case .object(let value) = self { return value }
        return nil
    }

    /// A number, or a string that holds one. Wallpaper Engine files write numbers both ways.
    public var looseDouble: Double? {
        if let value = doubleValue { return value }
        if case .string(let text) = self {
            return Double(text.trimmingCharacters(in: .whitespaces))
        }
        if case .bool(let value) = self { return value ? 1 : 0 }
        return nil
    }

    /// A boolean, or one of the spellings found in the wild: 0 and 1, "true" and "false", "0" and "1".
    public var looseBool: Bool? {
        switch self {
        case .bool(let value): return value
        case .int(let value): return value != 0
        case .double(let value): return value != 0
        case .string(let text):
            switch text.trimmingCharacters(in: .whitespaces).lowercased() {
            case "true", "1", "yes": return true
            case "false", "0", "no": return false
            default: return nil
            }
        default: return nil
        }
    }

    /// A string, or a number written as its shortest text (`3` stays "3", not "3.0").
    public var looseString: String? {
        switch self {
        case .string(let value): return value
        case .int(let value): return String(value)
        case .double(let value): return JSONValue.numberText(value)
        case .bool(let value): return value ? "true" : "false"
        default: return nil
        }
    }

    public var typeName: String {
        switch self {
        case .null: return "null"
        case .bool: return "boolean"
        case .int, .double: return "number"
        case .string: return "string"
        case .array: return "array"
        case .object: return "object"
        }
    }

    static func numberText(_ value: Double) -> String {
        guard value.isFinite else { return "null" }
        if value == value.rounded(), abs(value) < 1.0e15 { return String(Int64(value)) }
        return "\(value)"
    }
}

// MARK: - Parsing

extension JSONValue {
    public static let maximumDocumentBytes = 32 * 1024 * 1024
    /// The scene and project layouts the references describe nest about ten levels deep. The
    /// parser, the writer and `==` recurse once per level and need close to 2 KB of stack for each
    /// in a debug build, so the limit also keeps them inside the 512 KiB stack of a secondary thread.
    public static let maximumNestingDepth = 64
    /// The most values (numbers, strings, arrays, objects, ...) one document may hold. The tree costs
    /// 60 to 230 bytes per value, far more than the text, so the size of the text alone does not
    /// bound the memory: 4 MiB of `0,0,0,...` took 129 MB before this limit existed.
    public static let maximumValueCount = 1_000_000

    /// Parses JSON with the tolerances real Wallpaper Engine files need: a byte order mark, UTF-16
    /// with a byte order mark, `//` and `/* */` comments, commas before `]` or `}`, raw control
    /// characters inside strings, unknown escapes, and NUL padding after the document.
    public static func parse(_ data: Data) throws -> JSONValue {
        guard data.count <= maximumDocumentBytes else {
            throw WEKitError.limitExceeded("JSON document of \(data.count) bytes, limit \(maximumDocumentBytes)")
        }
        var bytes = data
        let head = [UInt8](data.prefix(3))
        if head.count >= 2, (head[0] == 0xFF && head[1] == 0xFE) || (head[0] == 0xFE && head[1] == 0xFF) {
            guard let text = String(data: data, encoding: .utf16) else {
                throw WEKitError.json("the UTF-16 text cannot be decoded")
            }
            bytes = Data(text.utf8)
        } else if head.count == 3, head[0] == 0xEF, head[1] == 0xBB, head[2] == 0xBF {
            bytes = data.dropFirst(3)
        }
        return try bytes.withUnsafeBytes { raw -> JSONValue in
            var parser = Parser(bytes: raw.bindMemory(to: UInt8.self))
            return try parser.parseDocument()
        }
    }

    public static func parse(_ text: String) throws -> JSONValue {
        try parse(Data(text.utf8))
    }

    private struct Parser {
        let bytes: UnsafeBufferPointer<UInt8>
        var index = 0
        var depth = 0
        var valueCount = 0

        init(bytes: UnsafeBufferPointer<UInt8>) { self.bytes = bytes }

        func fail(_ message: String) -> WEKitError {
            // Line and column of the failure, counted from the start of the document.
            var line = 1
            var column = 1
            var i = 0
            let end = min(index, bytes.count)
            while i < end {
                if bytes[i] == 0x0A {
                    line += 1
                    column = 1
                } else {
                    column += 1
                }
                i += 1
            }
            return WEKitError.json("\(message) at line \(line), column \(column)")
        }

        mutating func skipTrivia() throws {
            while index < bytes.count {
                let c = bytes[index]
                if c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D {
                    index += 1
                } else if c == 0x2F, index + 1 < bytes.count, bytes[index + 1] == 0x2F {
                    index += 2
                    while index < bytes.count, bytes[index] != 0x0A { index += 1 }
                } else if c == 0x2F, index + 1 < bytes.count, bytes[index + 1] == 0x2A {
                    index += 2
                    var closed = false
                    while index + 1 < bytes.count {
                        if bytes[index] == 0x2A, bytes[index + 1] == 0x2F {
                            index += 2
                            closed = true
                            break
                        }
                        index += 1
                    }
                    if !closed { throw fail("a comment is not closed") }
                } else {
                    return
                }
            }
        }

        mutating func parseDocument() throws -> JSONValue {
            try skipTrivia()
            guard index < bytes.count else { throw fail("the document is empty") }
            let value = try parseValue()
            try skipTrivia()
            // NUL padding after the document is tolerated; anything else is not.
            while index < bytes.count, bytes[index] == 0 { index += 1 }
            try skipTrivia()
            guard index >= bytes.count else { throw fail("unexpected text after the document") }
            return value
        }

        mutating func parseValue() throws -> JSONValue {
            guard index < bytes.count else { throw fail("a value is missing") }
            valueCount += 1
            guard valueCount <= JSONValue.maximumValueCount else {
                throw WEKitError.limitExceeded("JSON document with more than \(JSONValue.maximumValueCount) values")
            }
            switch bytes[index] {
            case 0x7B: return try parseObject()
            case 0x5B: return try parseArray()
            case 0x22: return .string(try parseString())
            case 0x74: try expectWord("true"); return .bool(true)
            case 0x66: try expectWord("false"); return .bool(false)
            case 0x6E: try expectWord("null"); return .null
            case 0x2D, 0x2B, 0x2E, 0x30...0x39: return try parseNumber()
            default: throw fail("unexpected character")
            }
        }

        mutating func expectWord(_ word: StaticString) throws {
            let length = word.utf8CodeUnitCount
            guard index + length <= bytes.count else { throw fail("unexpected end of the document") }
            let matches = word.withUTF8Buffer { expected -> Bool in
                for offset in 0..<length where bytes[index + offset] != expected[offset] { return false }
                return true
            }
            guard matches else { throw fail("unexpected word") }
            index += length
        }

        mutating func enter() throws {
            depth += 1
            guard depth <= JSONValue.maximumNestingDepth else {
                throw WEKitError.limitExceeded("JSON nesting deeper than \(JSONValue.maximumNestingDepth)")
            }
        }

        mutating func parseObject() throws -> JSONValue {
            try enter()
            defer { depth -= 1 }
            index += 1
            var object = JSONObject()
            while true {
                try skipTrivia()
                guard index < bytes.count else { throw fail("an object is not closed") }
                if bytes[index] == 0x7D {
                    index += 1
                    return .object(object)
                }
                guard bytes[index] == 0x22 else { throw fail("an object key must be a string") }
                let key = try parseString()
                try skipTrivia()
                guard index < bytes.count, bytes[index] == 0x3A else { throw fail("':' expected after an object key") }
                index += 1
                try skipTrivia()
                object[key] = try parseValue()
                try skipTrivia()
                guard index < bytes.count else { throw fail("an object is not closed") }
                if bytes[index] == 0x2C {
                    index += 1
                } else if bytes[index] != 0x7D {
                    throw fail("',' or '}' expected in an object")
                }
            }
        }

        mutating func parseArray() throws -> JSONValue {
            try enter()
            defer { depth -= 1 }
            index += 1
            var items: [JSONValue] = []
            while true {
                try skipTrivia()
                guard index < bytes.count else { throw fail("an array is not closed") }
                if bytes[index] == 0x5D {
                    index += 1
                    return .array(items)
                }
                items.append(try parseValue())
                try skipTrivia()
                guard index < bytes.count else { throw fail("an array is not closed") }
                if bytes[index] == 0x2C {
                    index += 1
                } else if bytes[index] != 0x5D {
                    throw fail("',' or ']' expected in an array")
                }
            }
        }

        mutating func parseNumber() throws -> JSONValue {
            let start = index
            var isInteger = true
            while index < bytes.count {
                let c = bytes[index]
                if c >= 0x30 && c <= 0x39 {
                    index += 1
                } else if c == 0x2D || c == 0x2B {
                    index += 1
                } else if c == 0x2E || c == 0x65 || c == 0x45 {
                    isInteger = false
                    index += 1
                } else {
                    break
                }
            }
            let text = String(decoding: UnsafeBufferPointer(rebasing: bytes[start..<index]), as: UTF8.self)
            if isInteger, let value = Int64(text) { return .int(value) }
            if let value = Double(text), value.isFinite { return .double(value) }
            index = start
            throw fail("\(WEKitError.quoted(text)) is not a number")
        }

        mutating func hexQuad() -> UInt32? {
            guard index + 4 <= bytes.count else { return nil }
            var value: UInt32 = 0
            for offset in 0..<4 {
                let c = bytes[index + offset]
                let digit: UInt32
                switch c {
                case 0x30...0x39: digit = UInt32(c - 0x30)
                case 0x41...0x46: digit = UInt32(c - 0x41 + 10)
                case 0x61...0x66: digit = UInt32(c - 0x61 + 10)
                default: return nil
                }
                value = value << 4 | digit
            }
            index += 4
            return value
        }

        mutating func parseString() throws -> String {
            index += 1
            var out: [UInt8] = []
            while true {
                guard index < bytes.count else { throw fail("a string is not closed") }
                let c = bytes[index]
                if c == 0x22 {
                    index += 1
                    return String(decoding: out, as: UTF8.self)
                }
                if c != 0x5C {
                    out.append(c)
                    index += 1
                    continue
                }
                index += 1
                guard index < bytes.count else { throw fail("a string is not closed") }
                let escape = bytes[index]
                index += 1
                switch escape {
                case 0x22: out.append(0x22)
                case 0x5C: out.append(0x5C)
                case 0x2F: out.append(0x2F)
                case 0x62: out.append(0x08)
                case 0x66: out.append(0x0C)
                case 0x6E: out.append(0x0A)
                case 0x72: out.append(0x0D)
                case 0x74: out.append(0x09)
                case 0x75:
                    guard var scalar = hexQuad() else { throw fail("a \\u escape needs four hex digits") }
                    if scalar >= 0xD800, scalar < 0xDC00, index + 1 < bytes.count,
                       bytes[index] == 0x5C, bytes[index + 1] == 0x75 {
                        let saved = index
                        index += 2
                        if let low = hexQuad(), low >= 0xDC00, low < 0xE000 {
                            scalar = 0x10000 + ((scalar - 0xD800) << 10) + (low - 0xDC00)
                        } else {
                            index = saved
                        }
                    }
                    // A lone surrogate becomes U+FFFD, as a tolerant decoder would show it.
                    let unicode: Unicode.Scalar = Unicode.Scalar(scalar) ?? "\u{FFFD}"
                    out.append(contentsOf: Array(String(unicode).utf8))
                default:
                    // An unknown escape such as "\d" in a Windows path: keep both characters.
                    out.append(0x5C)
                    out.append(escape)
                }
            }
        }
    }
}

// MARK: - Writing

extension JSONValue {
    /// JSON text of this value. Keys keep their order unless `sortedKeys` is set.
    public func serialized(pretty: Bool = true, sortedKeys: Bool = false) -> String {
        var out = ""
        write(into: &out, pretty: pretty, sortedKeys: sortedKeys, indent: 0)
        return out
    }

    private func write(into out: inout String, pretty: Bool, sortedKeys: Bool, indent: Int) {
        func newline(_ level: Int) {
            guard pretty else { return }
            out += "\n"
            out += String(repeating: "  ", count: level)
        }
        switch self {
        case .null: out += "null"
        case .bool(let value): out += value ? "true" : "false"
        case .int(let value): out += String(value)
        case .double(let value): out += JSONValue.numberText(value)
        case .string(let value): JSONValue.writeString(value, into: &out)
        case .array(let items):
            if items.isEmpty {
                out += "[]"
                return
            }
            out += "["
            for (position, item) in items.enumerated() {
                if position > 0 { out += "," }
                newline(indent + 1)
                item.write(into: &out, pretty: pretty, sortedKeys: sortedKeys, indent: indent + 1)
            }
            newline(indent)
            out += "]"
        case .object(let object):
            if object.isEmpty {
                out += "{}"
                return
            }
            out += "{"
            let keys = sortedKeys ? object.keys.sorted() : object.keys
            for (position, key) in keys.enumerated() {
                if position > 0 { out += "," }
                newline(indent + 1)
                JSONValue.writeString(key, into: &out)
                out += pretty ? ": " : ":"
                (object[key] ?? .null).write(into: &out, pretty: pretty, sortedKeys: sortedKeys, indent: indent + 1)
            }
            newline(indent)
            out += "}"
        }
    }

    private static func writeString(_ text: String, into out: inout String) {
        out += "\""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default:
                // C0 controls must be escaped in JSON. DEL, the C1 controls, the line and paragraph
                // separators and the characters that reorder text for display (U+202A to U+202E,
                // U+2066 to U+2069) are escaped as well, so that the output is safe to print and
                // still carries the exact string.
                let value = scalar.value
                let isControl = value < 0x20 || (value >= 0x7F && value <= 0x9F)
                let isSeparator = value == 0x2028 || value == 0x2029
                let isBidiControl = (value >= 0x202A && value <= 0x202E) || (value >= 0x2066 && value <= 0x2069)
                if isControl || isSeparator || isBidiControl {
                    out += String(format: "\\u%04x", scalar.value)
                } else {
                    out.unicodeScalars.append(scalar)
                }
            }
        }
        out += "\""
    }
}

// MARK: - Building

extension JSONValue: ExpressibleByStringLiteral, ExpressibleByIntegerLiteral, ExpressibleByBooleanLiteral,
    ExpressibleByFloatLiteral, ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral, ExpressibleByNilLiteral {
    public init(stringLiteral value: String) { self = .string(value) }
    public init(integerLiteral value: Int64) { self = .int(value) }
    public init(booleanLiteral value: Bool) { self = .bool(value) }
    public init(floatLiteral value: Double) { self = .double(value) }
    public init(arrayLiteral elements: JSONValue...) { self = .array(elements) }
    public init(dictionaryLiteral elements: (String, JSONValue)...) { self = .object(JSONObject(elements)) }
    public init(nilLiteral: ()) { self = .null }
}
