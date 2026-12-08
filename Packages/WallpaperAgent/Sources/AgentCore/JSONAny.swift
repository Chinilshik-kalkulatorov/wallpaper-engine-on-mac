import Foundation

/// Any JSON value as a `Codable` tree (round 3 of 1.0.0). The request shapes of the agent are read
/// and written with `JSONSerialization` objects (`PlaylistSpec.parse`, `PlaylistItem.jsonObject`);
/// a type that is also kept in the saved state or sent in a reply (an application rule, a profile,
/// a hot key) goes through this, so that what is saved and sent is exactly the request shape and
/// is read back by the same parser.
public enum JSONAny: Codable, Equatable, Sendable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONAny])
    case object([String: JSONAny])

    /// From a value produced by `JSONSerialization` (or built the same way). Nil for anything
    /// else (a date, a number that is not finite).
    public init?(foundation value: Any) {
        switch value {
        case is NSNull:
            self = .null
        case let number as NSNumber:
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                self = .bool(number.boolValue)
            } else {
                guard number.doubleValue.isFinite else { return nil }
                self = .number(number.doubleValue)
            }
        case let text as String:
            self = .string(text)
        case let list as [Any]:
            var items: [JSONAny] = []
            for element in list {
                guard let item = JSONAny(foundation: element) else { return nil }
                items.append(item)
            }
            self = .array(items)
        case let dictionary as [String: Any]:
            var fields: [String: JSONAny] = [:]
            for (key, element) in dictionary {
                guard let item = JSONAny(foundation: element) else { return nil }
                fields[key] = item
            }
            self = .object(fields)
        default:
            return nil
        }
    }

    /// The value for `JSONSerialization`. A whole number is an integer, as an author writes it.
    public var foundation: Any {
        switch self {
        case .null: return NSNull()
        case .bool(let value): return value
        case .number(let value):
            if value == value.rounded(), abs(value) < 9.0e15 { return Int64(value) }
            return value
        case .string(let value): return value
        case .array(let items): return items.map(\.foundation)
        case .object(let fields): return fields.mapValues(\.foundation)
        }
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([JSONAny].self) {
            self = .array(value)
        } else if let value = try? container.decode([String: JSONAny].self) {
            self = .object(value)
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "not a JSON value")
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let value): try container.encode(value)
        case .number(let value):
            if value == value.rounded(), abs(value) < 9.0e15 {
                try container.encode(Int64(value))
            } else {
                try container.encode(value)
            }
        case .string(let value): try container.encode(value)
        case .array(let items): try container.encode(items)
        case .object(let fields): try container.encode(fields)
        }
    }
}

/// A type whose JSON is its request shape: written with `jsonObject`, read with `parse`. Its
/// `Codable` goes through `JSONAny`, so the saved state and the replies hold that same shape.
public protocol RequestShaped: Codable {
    var jsonObject: [String: Any] { get }
    static func parse(_ raw: Any) -> Result<Self, Failure>
}

extension RequestShaped {
    public init(from decoder: any Decoder) throws {
        let tree = try JSONAny(from: decoder)
        switch Self.parse(tree.foundation) {
        case .success(let value): self = value
        case .failure(let failure):
            throw DecodingError.dataCorrupted(DecodingError.Context(codingPath: decoder.codingPath, debugDescription: failure.message))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        guard let tree = JSONAny(foundation: jsonObject) else {
            throw EncodingError.invalidValue(jsonObject, EncodingError.Context(codingPath: encoder.codingPath,
                                                                               debugDescription: "not a JSON value"))
        }
        try tree.encode(to: encoder)
    }
}
