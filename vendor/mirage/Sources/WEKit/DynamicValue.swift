import Foundation

/// Live values of a wallpaper's user properties plus a tiny expression
/// evaluator for the JavaScript-like `condition` strings WE uses.
public final class PropertyStore {
    public private(set) var definitions: [String: WEUserProperty] = [:]
    public private(set) var values: [String: JSON] = [:]
    public var orderedProperties: [WEUserProperty]

    /// This frame's script results, when a `ScriptRuntime` is driving the scene.
    /// Held here because `DynamicValue.resolve` already takes the store, and a
    /// scripted value has to resolve everywhere an ordinary one does.
    public var scriptValues: ScriptValues?

    /// Driftglass change (k): the scene time in seconds at which keyframe-animated values are
    /// resolved, set by the renderer every frame. It does not bump `revision`: an animated
    /// value is resolved every frame anyway (`DynamicValue.isBound`).
    public var animationTime: Double = 0

    public init(properties: [WEUserProperty], overrides: [String: JSON] = [:]) {
        orderedProperties = properties
        for p in properties {
            definitions[p.name] = p
            values[p.name] = overrides[p.name] ?? p.defaultValue
        }
        for (k, v) in overrides where definitions[k] == nil { values[k] = v }
    }

    /// Bumped on every change, so a caller can skip work when nothing moved.
    public private(set) var revision = 0

    public func value(_ name: String) -> JSON? { values[name] }

    public func set(_ name: String, _ value: JSON) {
        let shaped = coerced(value, for: name)
        guard values[name] != shaped else { return }
        values[name] = shaped
        revision &+= 1
    }

    /// Merges a batch of edits, bumping the revision once.
    public func apply(_ incoming: [String: JSON]) {
        var changed = false
        for (name, value) in incoming {
            let shaped = coerced(value, for: name)
            if values[name] != shaped { values[name] = shaped; changed = true }
        }
        if changed { revision &+= 1 }
    }

    /// Reshapes an incoming value to the JSON case the property's default uses.
    ///
    /// `DynamicValue.resolve` switches on the literal's type to coerce a bound
    /// value, and `overrides` only drops a value that `==` the default, so a
    /// number written where the wallpaper stores a string would both resolve
    /// wrongly and persist forever.
    public func coerced(_ value: JSON, for name: String) -> JSON {
        guard let definition = definitions[name] else { return value }
        switch definition.defaultValue {
        case .bool: return .bool(value.bool ?? false)
        case .number: return .number(value.double ?? 0)
        case .string:
            if case .string = value { return value }
            if let d = value.double { return .string(JSON.numberString(d)) }
            if let b = value.bool { return .string(b ? "1" : "0") }
            return value
        default: return value
        }
    }

    public func reset(_ name: String) {
        if let def = definitions[name] { set(name, def.defaultValue) }
    }

    /// Values that differ from the defaults (for persistence).
    public var overrides: [String: JSON] {
        var out: [String: JSON] = [:]
        for (k, v) in values {
            if let def = definitions[k], def.defaultValue == v { continue }
            out[k] = v
        }
        return out
    }

    public func evaluateCondition(_ expression: String) -> Bool {
        ConditionEvaluator(store: self).evaluate(expression)
    }
}

/// The values scripts produced this frame, keyed by `DynamicValue.scriptID`.
///
/// A separate object rather than a field on the store so that `PropertyStore`,
/// which is pure data, never has to know that JavaScript exists.
public final class ScriptValues {
    private var values: [Int: JSON] = [:]
    private var layers: [String: [String: JSON]] = [:]

    public init() {}

    public func set(_ id: Int, _ value: JSON) { values[id] = value }

    /// A script that returned nothing keeps its previous value, so entries are
    /// only ever overwritten, never cleared between frames.
    public func value(_ id: Int) -> JSON? { values[id] }

    /// A script's writes to a layer, its own or another object's.
    ///
    /// Scripts routinely animate objects they do not drive: one controller
    /// script moves a whole group by assigning `layer.origin`. Those writes land
    /// on the JavaScript layer object, so they are read back after every frame
    /// and published here, keyed by object name and Wallpaper Engine's property
    /// name.
    public func setLayer(_ object: String, _ property: String, _ value: JSON) {
        layers[object, default: [:]][property] = value
    }

    public func layerValue(object: String, property: String) -> JSON? {
        layers[object]?[property]
    }

    public var hasLayerValues: Bool { !layers.isEmpty }

    public func removeAll() {
        values.removeAll(keepingCapacity: true)
        layers.removeAll(keepingCapacity: true)
    }
}

/// A scene value that is either a literal or bound to a user property / script.
public struct DynamicValue: Equatable {
    public let value: JSON
    public let user: String?
    public let condition: String?
    public let script: String?
    public let scriptProperties: JSON

    /// Identity for a scripted value, so the renderer can register it once and
    /// look its result up every frame. Zero when there is no script. Two
    /// `DynamicValue`s are still equal when only their ids differ: the id says
    /// which copy this is, not what it means.
    public let scriptID: Int

    public init(value: JSON, user: String? = nil, condition: String? = nil, script: String? = nil,
                scriptProperties: JSON = .null) {
        self.value = value; self.user = user; self.condition = condition; self.script = script
        self.scriptProperties = scriptProperties
        // Only the counter hands out ids, so two values can never collide.
        self.scriptID = script == nil ? 0 : DynamicValue.nextScriptID()
    }

    public static func == (a: DynamicValue, b: DynamicValue) -> Bool {
        a.value == b.value && a.user == b.user && a.condition == b.condition
            && a.script == b.script && a.scriptProperties == b.scriptProperties
            && a.animation == b.animation
    }

    private static let scriptIDLock = NSLock()
    private static var scriptIDCounter = 0

    private static func nextScriptID() -> Int {
        scriptIDLock.lock(); defer { scriptIDLock.unlock() }
        scriptIDCounter += 1
        return scriptIDCounter
    }

    /// Driftglass change (k): the keyframe animation the editor stores next to a value
    /// (`{"value": ..., "animation": {"c0": [...], "options": {...}}}`), or nil.
    public private(set) var animation: KeyframeAnimation?

    public static func parse(_ json: JSON) -> DynamicValue {
        guard case .object(let o) = json, o["user"] != nil || o["script"] != nil || o["value"] != nil else {
            return DynamicValue(value: json)
        }
        var parsed = parseBinding(json)
        parsed.animation = KeyframeAnimation(json: json["animation"])
        return parsed
    }

    private static func parseBinding(_ json: JSON) -> DynamicValue {
        var user: String? = nil
        var condition: String? = nil
        switch json["user"] {
        case .string(let s): user = s
        case .object:
            user = json["user"]["name"].string
            switch json["user"]["condition"] {
            case .string(let s): condition = s
            case .number(let n): condition = JSON.numberString(n)
            case .bool(let b): condition = b ? "true" : "false"
            default: break
            }
        default: break
        }
        return DynamicValue(value: json["value"], user: user, condition: condition,
                            script: json["script"].string, scriptProperties: json["scriptproperties"])
    }

    /// True when the value can change after load: bound to a user property or a script, or
    /// keyframe-animated (Driftglass change (k)), so it is resolved again every frame.
    public var isBound: Bool { user != nil || script != nil || animation != nil }

    /// Resolve against the property store. A scripted value takes whatever its
    /// script produced this frame, falling back to the stored default until the
    /// script has produced anything (or forever, when scripts are not running).
    /// Driftglass change (k): a keyframe-animated value that no user property binds takes
    /// its animation's value at the store's `animationTime`.
    public func resolve(_ store: PropertyStore?) -> JSON {
        if scriptID != 0, let scripted = store?.scriptValues?.value(scriptID) { return scripted }
        if user == nil, let animation, let store {
            return animation.value(at: store.animationTime, over: value)
        }
        guard let user, let store, let bound = store.value(user) else { return value }
        if let condition {
            return .bool(ConditionEvaluator.matches(propertyValue: bound, condition: condition, store: store, propertyName: user))
        }
        // Combo property values are strings ("0", "1"); convert to the literal's type.
        switch value {
        case .bool: return .bool(bound.bool ?? (value.bool ?? false))
        case .number: return .number(bound.double ?? (value.double ?? 0))
        default: return bound
        }
    }

    public func resolveBool(_ store: PropertyStore?, default def: Bool = true) -> Bool { resolve(store).bool ?? def }
    public func resolveFloat(_ store: PropertyStore?, default def: Float = 0) -> Float { resolve(store).float ?? def }
    public func resolveVec2(_ store: PropertyStore?, default def: SIMD2<Float>) -> SIMD2<Float> { resolve(store).vec2 ?? def }
    public func resolveVec3(_ store: PropertyStore?, default def: SIMD3<Float>) -> SIMD3<Float> { resolve(store).vec3 ?? def }
}

// MARK: - Condition evaluator

/// Evaluates expressions such as `bloom.value == true`, `weather.value == 1`,
/// `posy > 0.5 && showclock`, or a bare literal `1` (compared with the bound property).
public struct ConditionEvaluator {
    let store: PropertyStore

    public init(store: PropertyStore) { self.store = store }

    private static let maximumExpressionByteCount = 64 * 1024

    static func matches(propertyValue: JSON, condition: String, store: PropertyStore, propertyName: String) -> Bool {
        let trimmed = condition.trimmingCharacters(in: .whitespaces)
        // Bare literal: compare with the property value.
        if let n = Double(trimmed) {
            if let v = propertyValue.double { return v == n }
            return false
        }
        if trimmed == "true" || trimmed == "false" {
            return (propertyValue.bool ?? false) == (trimmed == "true")
        }
        if trimmed.first == "\"" || trimmed.first == "'" {
            let inner = String(trimmed.dropFirst().dropLast())
            return propertyValue.string == inner
        }
        // Driftglass change (k): a combo's condition is the value of one of its options, written
        // bare (`{"user": {"name": "backgroundmode", "condition": "spin"}}`). Read as an
        // expression, `spin` named a property that does not exist and was false, so every
        // option-bound layer and effect stayed hidden whatever the combo held.
        if let text = propertyValue.string, text == trimmed { return true }
        return ConditionEvaluator(store: store).evaluate(trimmed)
    }

    public func evaluate(_ expression: String) -> Bool {
        guard expression.utf8.count <= ConditionEvaluator.maximumExpressionByteCount else { return false }
        let tokens = Lexer(expression).tokenize()
        // The parser is recursive for unary operators and parentheses.
        guard tokens.count <= 256 else { return false }
        var parser = Parser(tokens: tokens, store: store)
        guard let v = parser.parseExpression() else { return false }
        return v.truthy
    }

    // MARK: Values

    enum Value {
        case number(Double), string(String), bool(Bool), null

        var truthy: Bool {
            switch self {
            case .number(let n): return n != 0 && !n.isNaN
            case .string(let s): return !s.isEmpty
            case .bool(let b): return b
            case .null: return false
            }
        }
        var asNumber: Double? {
            switch self {
            case .number(let n): return n
            case .bool(let b): return b ? 1 : 0
            case .string(let s): return Double(s.trimmingCharacters(in: .whitespaces))
            case .null: return nil
            }
        }
        static func looseEqual(_ a: Value, _ b: Value) -> Bool {
            switch (a, b) {
            case (.string(let x), .string(let y)): return x == y
            case (.null, .null): return true
            case (.null, _), (_, .null): return false
            default:
                if let x = a.asNumber, let y = b.asNumber { return x == y }
                if case .string(let x) = a, case .bool(let y) = b { return (x == "true") == y }
                if case .bool(let x) = a, case .string(let y) = b { return (y == "true") == x }
                return false
            }
        }
        init(_ json: JSON) {
            switch json {
            case .bool(let b): self = .bool(b)
            case .number(let n): self = .number(n)
            case .string(let s): self = .string(s)
            case .null: self = .null
            default: self = .string(json.description)
            }
        }
    }

    // MARK: Lexer

    enum Token: Equatable {
        case number(Double), string(String), ident(String), op(String), lparen, rparen, end
    }

    struct Lexer {
        let chars: [Character]
        init(_ s: String) { chars = Array(s) }

        func tokenize() -> [Token] {
            var tokens: [Token] = []
            var i = 0
            while i < chars.count {
                let c = chars[i]
                if c.isWhitespace { i += 1; continue }
                if c == "(" { tokens.append(.lparen); i += 1; continue }
                if c == ")" { tokens.append(.rparen); i += 1; continue }
                if c.isNumber || (c == "." && i + 1 < chars.count && chars[i + 1].isNumber) {
                    var j = i
                    while j < chars.count, chars[j].isNumber || chars[j] == "." { j += 1 }
                    tokens.append(.number(Double(String(chars[i..<j])) ?? 0))
                    i = j
                    continue
                }
                if c == "\"" || c == "'" {
                    var j = i + 1
                    var s = ""
                    while j < chars.count, chars[j] != c { s.append(chars[j]); j += 1 }
                    tokens.append(.string(s))
                    i = j + 1
                    continue
                }
                if c.isLetter || c == "_" || c == "$" {
                    var j = i
                    while j < chars.count, chars[j].isLetter || chars[j].isNumber || chars[j] == "_" || chars[j] == "." || chars[j] == "$" { j += 1 }
                    tokens.append(.ident(String(chars[i..<j])))
                    i = j
                    continue
                }
                // operators
                let two = i + 1 < chars.count ? String(chars[i...i + 1]) : ""
                let three = i + 2 < chars.count ? String(chars[i...i + 2]) : ""
                if three == "===" || three == "!==" { tokens.append(.op(String(three.prefix(2)))); i += 3; continue }
                if ["==", "!=", "<=", ">=", "&&", "||"].contains(two) { tokens.append(.op(two)); i += 2; continue }
                if ["<", ">", "!", "+", "-", "*", "/"].contains(String(c)) { tokens.append(.op(String(c))); i += 1; continue }
                i += 1 // skip unknown
            }
            tokens.append(.end)
            return tokens
        }
    }

    // MARK: Parser (precedence climbing)

    struct Parser {
        let tokens: [Token]
        var pos = 0
        let store: PropertyStore

        init(tokens: [Token], store: PropertyStore) { self.tokens = tokens; self.store = store }

        var peek: Token { tokens[min(pos, tokens.count - 1)] }
        mutating func next() -> Token { let t = peek; pos += 1; return t }

        mutating func parseExpression() -> Value? { parseOr() }

        mutating func parseOr() -> Value? {
            guard var left = parseAnd() else { return nil }
            while peek == .op("||") { _ = next(); guard let r = parseAnd() else { return nil }; left = .bool(left.truthy || r.truthy) }
            return left
        }
        mutating func parseAnd() -> Value? {
            guard var left = parseEquality() else { return nil }
            while peek == .op("&&") { _ = next(); guard let r = parseEquality() else { return nil }; left = .bool(left.truthy && r.truthy) }
            return left
        }
        mutating func parseEquality() -> Value? {
            guard var left = parseComparison() else { return nil }
            while true {
                if peek == .op("==") { _ = next(); guard let r = parseComparison() else { return nil }; left = .bool(Value.looseEqual(left, r)) }
                else if peek == .op("!=") { _ = next(); guard let r = parseComparison() else { return nil }; left = .bool(!Value.looseEqual(left, r)) }
                else { return left }
            }
        }
        mutating func parseComparison() -> Value? {
            guard var left = parseAdditive() else { return nil }
            while true {
                guard case .op(let o) = peek, ["<", ">", "<=", ">="].contains(o) else { return left }
                _ = next()
                guard let r = parseAdditive(), let a = left.asNumber, let b = r.asNumber else { return .bool(false) }
                switch o {
                case "<": left = .bool(a < b)
                case ">": left = .bool(a > b)
                case "<=": left = .bool(a <= b)
                default: left = .bool(a >= b)
                }
            }
        }
        mutating func parseAdditive() -> Value? {
            guard var left = parseUnary() else { return nil }
            while true {
                guard case .op(let o) = peek, o == "+" || o == "-" || o == "*" || o == "/" else { return left }
                _ = next()
                guard let r = parseUnary(), let a = left.asNumber, let b = r.asNumber else { return nil }
                switch o {
                case "+": left = .number(a + b)
                case "-": left = .number(a - b)
                case "*": left = .number(a * b)
                default: left = .number(b == 0 ? .nan : a / b)
                }
            }
        }
        mutating func parseUnary() -> Value? {
            if peek == .op("!") { _ = next(); guard let v = parseUnary() else { return nil }; return .bool(!v.truthy) }
            if peek == .op("-") { _ = next(); guard let v = parseUnary(), let n = v.asNumber else { return nil }; return .number(-n) }
            return parsePrimary()
        }
        mutating func parsePrimary() -> Value? {
            switch next() {
            case .number(let n): return .number(n)
            case .string(let s): return .string(s)
            case .lparen:
                let v = parseExpression()
                if peek == .rparen { _ = next() }
                return v
            case .ident(let name):
                switch name {
                case "true": return .bool(true)
                case "false": return .bool(false)
                case "null", "undefined": return .null
                default:
                    var key = name
                    if key.hasSuffix(".value") { key = String(key.dropLast(6)) }
                    if let v = store.value(key) { return Value(v) }
                    // Unknown identifiers evaluate to undefined.
                    return .null
                }
            default:
                return nil
            }
        }
    }
}

// MARK: - Keyframe animation (Driftglass local addition, change (k))

/// A value's keyframe animation as Wallpaper Engine's editor stores it: one curve per
/// component (`c0` to `c3`), each a list of keys `{frame, value, front, back}`, and
/// `options` with `fps`, `length` (in frames) and `mode` (`loop`, `mirror` or `single`).
///
/// The playhead is `seconds * fps` frames. A loop wraps it at `length`, a mirror runs forward
/// over one length and back over the next, a single play holds the last key. Between two keys
/// the value follows the cubic Bezier curve of the first key's outgoing handle and the second
/// key's incoming handle (`front` and `back`: `x` in frames, `y` in units of the value, each
/// used when `enabled`); without handles it is linear. Before the first key a single play
/// keeps the static value. Written for Driftglass from the file format; the editor's own
/// curve code was not available, so the easing is an inference (see PROVENANCE, change (k)).
public struct KeyframeAnimation: Equatable, Sendable {
    public enum Mode: String, Sendable { case loop, mirror, single }

    public struct Handle: Equatable, Sendable {
        public var x: Double, y: Double, enabled: Bool
    }

    public struct Key: Equatable, Sendable {
        public var frame: Double, value: Double, front: Handle?, back: Handle?
    }

    /// Curves by component index; a component without one keeps the static value.
    public let curves: [Int: [Key]]
    public let fps: Double
    public let length: Double
    public let mode: Mode

    public init?(json: JSON) {
        guard case .object = json else { return nil }
        var curves: [Int: [Key]] = [:]
        for component in 0..<4 {
            guard let entries = json["c\(component)"].array else { continue }
            var keys: [Key] = []
            for entry in entries {
                guard let frame = entry["frame"].double, frame.isFinite,
                      let value = entry["value"].double, value.isFinite else { continue }
                keys.append(Key(frame: frame, value: value,
                                front: KeyframeAnimation.handle(entry["front"]),
                                back: KeyframeAnimation.handle(entry["back"])))
            }
            // Stable, so of keys on one frame the later one in the file wins below.
            keys = keys.enumerated().sorted { ($0.element.frame, $0.offset) < ($1.element.frame, $1.offset) }.map(\.element)
            if !keys.isEmpty { curves[component] = keys }
        }
        guard !curves.isEmpty else { return nil }
        let options = json["options"]
        let fps = options["fps"].double ?? 0
        guard fps.isFinite, fps > 0 else { return nil }
        self.curves = curves
        self.fps = fps
        let lastFrame = curves.values.compactMap { $0.last?.frame }.max() ?? 0
        let length = options["length"].double ?? 0
        self.length = length.isFinite && length > 0 ? length : lastFrame
        self.mode = Mode(rawValue: options["mode"].string ?? "loop") ?? .loop
    }

    private static func handle(_ json: JSON) -> Handle? {
        guard case .object = json, let x = json["x"].double, let y = json["y"].double,
              x.isFinite, y.isFinite else { return nil }
        return Handle(x: x, y: y, enabled: json["enabled"].bool ?? true)
    }

    /// The playhead in frames at `seconds`, after looping or mirroring.
    func frame(at seconds: Double) -> Double? {
        guard seconds.isFinite, seconds >= 0 else { return nil }
        let raw = seconds * fps
        guard raw.isFinite else { return nil }
        switch mode {
        case .single:
            return raw
        case .loop:
            return length > 0 ? raw.truncatingRemainder(dividingBy: length) : raw
        case .mirror:
            guard length > 0 else { return raw }
            let position = raw.truncatingRemainder(dividingBy: 2 * length)
            return position > length ? 2 * length - position : position
        }
    }

    /// One component's value at `frame`, or nil before the first key of a single play.
    func component(_ keys: [Key], at frame: Double) -> Double? {
        guard let first = keys.first, let last = keys.last else { return nil }
        if frame < first.frame { return mode == .single ? nil : first.value }
        if frame >= last.frame { return last.value }
        // The last key at or before the playhead, and the one after it.
        var index = 0
        while index + 1 < keys.count, keys[index + 1].frame <= frame { index += 1 }
        let from = keys[index], to = keys[index + 1]
        let span = to.frame - from.frame
        guard span > 0 else { return to.value }
        let along = (frame - from.frame) / span
        let outgoing = from.front.flatMap { $0.enabled ? $0 : nil }
        let incoming = to.back.flatMap { $0.enabled ? $0 : nil }
        if outgoing == nil && incoming == nil { return from.value + (to.value - from.value) * along }
        // Control points of the time and value cubics, time in fractions of the span.
        let t1 = outgoing.map { min(max($0.x / span, 0), 1) } ?? 1.0 / 3.0
        let t2 = incoming.map { min(max(1 + $0.x / span, t1), 1) } ?? 2.0 / 3.0
        let v1 = outgoing.map { from.value + $0.y } ?? from.value + (to.value - from.value) / 3
        let v2 = incoming.map { to.value + $0.y } ?? to.value - (to.value - from.value) / 3
        // The time cubic never decreases, so bisection finds its parameter for `along`.
        var low = 0.0, high = 1.0
        for _ in 0..<48 {
            let middle = (low + high) / 2
            if KeyframeAnimation.cubic(0, t1, t2, 1, middle) < along { low = middle } else { high = middle }
        }
        return KeyframeAnimation.cubic(from.value, v1, v2, to.value, (low + high) / 2)
    }

    private static func cubic(_ p0: Double, _ p1: Double, _ p2: Double, _ p3: Double, _ s: Double) -> Double {
        let r = 1 - s
        return r * r * r * p0 + 3 * r * r * s * p1 + 3 * r * s * s * p2 + s * s * s * p3
    }

    /// The animated value at `seconds`, shaped like `staticValue`: a number stays a number, a
    /// string of numbers keeps its count of components. Components without a curve, and a
    /// value that is neither, keep the static value.
    public func value(at seconds: Double, over staticValue: JSON) -> JSON {
        guard let frame = frame(at: seconds) else { return staticValue }
        switch staticValue {
        case .number(let n):
            guard let keys = curves[0], let v = component(keys, at: frame) else { return staticValue }
            return .number(v.isFinite ? v : n)
        case .string(let text):
            var parts = text.split(whereSeparator: { $0 == " " || $0 == "\t" }).compactMap { Double($0) }
            guard !parts.isEmpty else { return staticValue }
            var changed = false
            for index in parts.indices {
                guard let keys = curves[index], let v = component(keys, at: frame), v.isFinite else { continue }
                parts[index] = v
                changed = true
            }
            return changed ? .string(parts.map { JSON.numberString($0) }.joined(separator: " ")) : staticValue
        default:
            return staticValue
        }
    }
}
