import Foundation

/// The display condition of a user property (`"condition"` in `project.json`): Wallpaper Engine
/// shows a property only while its condition holds, for example `effect.value === 'visor'` or
/// `scene.value !== 'cartoon' && scene.value !== 'ram'`. The conditions are written in
/// JavaScript; this reads the part of it that such conditions are made of, without running any
/// script of a wallpaper inside the application:
///
///     or         = and { "||" and }
///     and        = comparison { "&&" comparison }
///     comparison = unary [ ( "===" | "!==" | "==" | "!=" | "<" | "<=" | ">" | ">=" ) unary ]
///     unary      = "!" unary | operand
///     operand    = "(" or ")" | text | number | "true" | "false" | reference
///
/// `!` binds to the operand behind it, as in JavaScript: `!a.value === false` is
/// `(!a.value) === false`, not `!(a.value === false)`.
///     reference  = name ".value" [ "." ( "startsWith" | "endsWith" | "includes" ) "(" text ")" ]
///
/// A condition it does not understand, or one that names a property the wallpaper does not
/// have, gives nil, and the property is then shown: a control too many is better than a
/// setting that cannot be reached.
public enum PropertyCondition {
    indirect enum Value: Equatable {
        case bool(Bool)
        case number(Double)
        case text(String)

        var isTrue: Bool {
            switch self {
            case .bool(let flag): return flag
            case .number(let number): return number != 0 && !number.isNaN
            case .text(let text): return !text.isEmpty
            }
        }

        var number: Double? {
            switch self {
            case .bool(let flag): return flag ? 1 : 0
            case .number(let number): return number
            case .text(let text): return Double(text.trimmingCharacters(in: .whitespaces))
            }
        }
    }

    /// Whether the property is to be shown, given the values in force of the wallpaper's
    /// properties by name. nil: the condition is not understood.
    public static func evaluate(_ expression: String, values: [String: PropertyValue]) -> Bool? {
        guard expression.count <= 2000 else { return nil }
        var parser = Parser(characters: Array(expression), values: values)
        guard let result = parser.parseOr() else { return nil }
        parser.skipSpaces()
        return parser.index == parser.characters.count ? result.isTrue : nil
    }

    /// The properties to show: those without a condition, those whose condition holds, and
    /// those whose condition is not understood.
    public static func visible(_ properties: [PropertyDescription]) -> [PropertyDescription] {
        var values: [String: PropertyValue] = [:]
        for property in properties { if let value = property.value { values[property.name] = value } }
        return properties.filter { property in
            guard let condition = property.condition?.trimmingCharacters(in: .whitespacesAndNewlines), !condition.isEmpty else { return true }
            return evaluate(condition, values: values) ?? true
        }
    }

    struct Parser {
        let characters: [Character]
        let values: [String: PropertyValue]
        var index = 0
        var depth = 0

        mutating func skipSpaces() {
            while index < characters.count, characters[index].isWhitespace { index += 1 }
        }

        mutating func take(_ token: String) -> Bool {
            skipSpaces()
            let wanted = Array(token)
            guard index + wanted.count <= characters.count, Array(characters[index..<index + wanted.count]) == wanted else { return false }
            index += wanted.count
            return true
        }

        mutating func parseOr() -> Value? {
            guard var left = parseAnd() else { return nil }
            while take("||") {
                guard let right = parseAnd() else { return nil }
                left = .bool(left.isTrue || right.isTrue)
            }
            return left
        }

        mutating func parseAnd() -> Value? {
            guard var left = parseComparison() else { return nil }
            while take("&&") {
                guard let right = parseComparison() else { return nil }
                left = .bool(left.isTrue && right.isTrue)
            }
            return left
        }

        mutating func parseUnary() -> Value? {
            skipSpaces()
            if index < characters.count, characters[index] == "!", !(index + 1 < characters.count && characters[index + 1] == "=") {
                index += 1
                depth += 1
                defer { depth -= 1 }
                guard depth < 64, let value = parseUnary() else { return nil }
                return .bool(!value.isTrue)
            }
            return parseOperand()
        }

        mutating func parseComparison() -> Value? {
            guard let left = parseUnary() else { return nil }
            // The longer spelling of each operator first.
            for name in ["===", "!==", "==", "!=", "<=", ">=", "<", ">"] where take(name) {
                guard let right = parseUnary() else { return nil }
                switch name {
                case "===": return .bool(left == right)
                case "!==": return .bool(left != right)
                case "==": return .bool(Self.looselyEqual(left, right))
                case "!=": return .bool(!Self.looselyEqual(left, right))
                default:
                    // Two texts compare as texts; anything else as numbers, as JavaScript does.
                    if case .text(let a) = left, case .text(let b) = right {
                        return .bool(name == "<" ? a < b : name == "<=" ? a <= b : name == ">" ? a > b : a >= b)
                    }
                    guard let a = left.number, let b = right.number else { return .bool(false) }
                    return .bool(name == "<" ? a < b : name == "<=" ? a <= b : name == ">" ? a > b : a >= b)
                }
            }
            return left
        }

        static func looselyEqual(_ left: Value, _ right: Value) -> Bool {
            if case .text(let a) = left, case .text(let b) = right { return a == b }
            guard let a = left.number, let b = right.number else { return false }
            return a == b
        }

        mutating func parseOperand() -> Value? {
            skipSpaces()
            guard index < characters.count else { return nil }
            let first = characters[index]
            if first == "(" {
                index += 1
                depth += 1
                defer { depth -= 1 }
                guard depth < 64, let inner = parseOr(), take(")") else { return nil }
                return inner
            }
            if first == "'" || first == "\"" { return parseText().map(Value.text) }
            if first.isNumber || (first == "-" && index + 1 < characters.count && characters[index + 1].isNumber) {
                var text = String(first)
                index += 1
                while index < characters.count, characters[index].isNumber || characters[index] == "." {
                    text.append(characters[index])
                    index += 1
                }
                return Double(text).map(Value.number)
            }
            guard let name = parseName() else { return nil }
            if name == "true" { return .bool(true) }
            if name == "false" { return .bool(false) }
            // A property is only ever asked for its value.
            guard take(".value"), let stored = values[name] else { return nil }
            let value: Value
            switch stored {
            case .bool(let flag): value = .bool(flag)
            case .number(let number): value = .number(number)
            case .string(let text): value = .text(text)
            }
            for method in ["startsWith", "endsWith", "includes"] where take("." + method) {
                guard take("("), let argument = parseTextOperand(), take(")"), case .text(let text) = value else { return nil }
                switch method {
                case "startsWith": return .bool(text.hasPrefix(argument))
                case "endsWith": return .bool(text.hasSuffix(argument))
                default: return .bool(argument.isEmpty || text.contains(argument))
                }
            }
            return value
        }

        mutating func parseTextOperand() -> String? {
            skipSpaces()
            guard index < characters.count, characters[index] == "'" || characters[index] == "\"" else { return nil }
            return parseText()
        }

        /// A text in single or double quotes. One with an escape is not understood.
        mutating func parseText() -> String? {
            let quote = characters[index]
            index += 1
            var text = ""
            while index < characters.count, characters[index] != quote {
                if characters[index] == "\\" { return nil }
                text.append(characters[index])
                index += 1
            }
            guard index < characters.count else { return nil }
            index += 1
            return text
        }

        mutating func parseName() -> String? {
            var name = ""
            while index < characters.count, characters[index].isLetter || characters[index].isNumber || characters[index] == "_" || characters[index] == "$" {
                name.append(characters[index])
                index += 1
            }
            return name.isEmpty ? nil : name
        }
    }
}
