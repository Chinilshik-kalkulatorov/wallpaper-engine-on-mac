import Foundation

/// Wallpaper Engine shaders are authored against HLSL rules and compiled to
/// HLSL on Windows, so many of them rely on conversions GLSL rejects:
/// truncating a larger vector to a smaller one in a binary operation or an
/// assignment, mixing `int`/`uint`/`float`, `%` on floats, and functions that
/// fall off the end without returning.
///
/// Rather than guessing with blanket regexes, we let glslang point at the exact
/// line and column and apply one targeted edit per diagnostic, recompiling until
/// the shader is accepted or no further repair applies.
public enum ShaderRepair {

    // MARK: Diagnostics

    public struct Diagnostic {
        public let isError: Bool
        public let line: Int          // as reported by glslang (1-based over the whole source string)
        public let column: Int        // 1-based, 0 when unknown
        public let token: String      // the quoted token, e.g. "*", "=", ""
        public let message: String
    }

    private static let diagRegex = try! NSRegularExpression(
        pattern: #"^(ERROR|WARNING):\s*\d+:(\d+)(?::(\d+))?:\s*'([^']*)'\s*:\s*(.*)$"#)

    public static func parse(log: String) -> [Diagnostic] {
        var out: [Diagnostic] = []
        for raw in log.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard let m = diagRegex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) else { continue }
            func group(_ i: Int) -> String? { Range(m.range(at: i), in: line).map { String(line[$0]) } }
            guard let severity = group(1), let lineNo = group(2).flatMap(Int.init) else { continue }
            out.append(Diagnostic(isError: severity == "ERROR", line: lineNo,
                                  column: group(3).flatMap(Int.init) ?? 0,
                                  token: group(4) ?? "", message: group(5) ?? ""))
        }
        return out
    }

    // MARK: GLSL type descriptors

    struct TypeInfo {
        let components: Int
        let base: String     // "float" | "int" | "uint" | "bool"
        let isMatrix: Bool

        var glslName: String {
            if isMatrix { return "mat\(components)" }
            switch (base, components) {
            case (_, 1): return base
            case ("float", let n): return "vec\(n)"
            case ("int", let n): return "ivec\(n)"
            case ("uint", let n): return "uvec\(n)"
            case ("bool", let n): return "bvec\(n)"
            default: return base
            }
        }

        var swizzle: String { components >= 4 ? "" : "." + String("xyzw".prefix(components)) }
    }

    /// Parses glslang's human-readable type strings, e.g.
    /// `" temp highp 2-component vector of float"`, `" const float"`,
    /// `"layout( location=1) smooth in highp 4-component vector of float"`.
    static func parseType(_ text: String) -> TypeInfo? {
        let base: String
        if text.contains("of float") || text.hasSuffix("float") { base = "float" }
        else if text.contains("of uint") || text.hasSuffix("uint") { base = "uint" }
        else if text.contains("of int") || text.hasSuffix("int") { base = "int" }
        else if text.contains("of bool") || text.hasSuffix("bool") { base = "bool" }
        else { return nil }

        if let r = text.range(of: #"(\d+)-component vector"#, options: .regularExpression) {
            let digits = text[r].prefix { $0.isNumber }
            return TypeInfo(components: Int(digits) ?? 1, base: base, isMatrix: false)
        }
        if let r = text.range(of: #"(\d+)X(\d+) matrix"#, options: .regularExpression) {
            let digits = text[r].prefix { $0.isNumber }
            return TypeInfo(components: Int(digits) ?? 4, base: base, isMatrix: true)
        }
        return TypeInfo(components: 1, base: base, isMatrix: false)
    }

    // MARK: Expression scanning

    /// Characters that can appear inside a primary expression's identifier part.
    private static func isIdentChar(_ c: Character) -> Bool { c.isLetter || c.isNumber || c == "_" || c == "." }

    /// Start index of the primary expression that ends just before `end`.
    static func scanLeftPrimary(_ chars: [Character], end: Int) -> Int? {
        var i = end - 1
        while i >= 0, chars[i] == " " || chars[i] == "\t" { i -= 1 }
        guard i >= 0 else { return nil }
        var start = i + 1
        var guard_ = 0
        while i >= 0, guard_ < 4096 {
            guard_ += 1
            let c = chars[i]
            if c == ")" || c == "]" {
                let open: Character = c == ")" ? "(" : "["
                var depth = 0
                while i >= 0 {
                    if chars[i] == c { depth += 1 }
                    else if chars[i] == open {
                        depth -= 1
                        if depth == 0 { break }
                    }
                    i -= 1
                }
                guard i >= 0 else { return nil }
                start = i
                i -= 1
                // A function call: the identifier before '(' belongs to the expression.
                let parenthesis = start
                while i >= 0, isIdentChar(chars[i]) { start = i; i -= 1 }
                // Driftglass change (g): `return(a) * b` is no call of a function `return`.
                if ShaderRepair.statementKeywords.contains(String(chars[start..<parenthesis])) {
                    start = parenthesis
                    break
                }
                continue
            }
            if isIdentChar(c) {
                while i >= 0, isIdentChar(chars[i]) { start = i; i -= 1 }
                continue
            }
            break
        }
        return start < end ? start : nil
    }

    /// End index (exclusive) of the primary expression beginning at or after `start`.
    static func scanRightPrimary(_ chars: [Character], start: Int) -> Int? {
        var i = start
        while i < chars.count, chars[i] == " " || chars[i] == "\t" { i += 1 }
        while i < chars.count, chars[i] == "-" || chars[i] == "+" || chars[i] == "!" || chars[i] == "~" {
            i += 1
            while i < chars.count, chars[i] == " " { i += 1 }
        }
        guard i < chars.count else { return nil }
        var guard_ = 0
        var sawSomething = false
        while i < chars.count, guard_ < 4096 {
            guard_ += 1
            let c = chars[i]
            if isIdentChar(c) {
                while i < chars.count, isIdentChar(chars[i]) { i += 1 }
                sawSomething = true
                continue
            }
            if c == "(" || c == "[" {
                let close: Character = c == "(" ? ")" : "]"
                var depth = 0
                while i < chars.count {
                    if chars[i] == c { depth += 1 }
                    else if chars[i] == close {
                        depth -= 1
                        if depth == 0 { i += 1; break }
                    }
                    i += 1
                }
                sawSomething = true
                continue
            }
            break
        }
        return sawSomething ? i : nil
    }

    /// Index of `token` on `line` nearest to the reported (1-based) column.
    static func locate(_ token: String, in line: [Character], column: Int) -> Int? {
        guard !token.isEmpty else { return nil }
        let t = Array(token)
        var hits: [Int] = []
        var i = 0
        while i + t.count <= line.count {
            if Array(line[i..<(i + t.count)]) == t {
                // Skip compound operators: "==", "<=", "*=", "!=" and friends.
                let nextOK = i + t.count >= line.count || line[i + t.count] != "="
                let prevOK = token != "=" || i == 0 || !"<>!=+-*/%&|^".contains(line[i - 1])
                if nextOK && prevOK { hits.append(i) }
            }
            i += 1
        }
        guard !hits.isEmpty else { return nil }
        let target = max(0, column - 1)
        return hits.min(by: { abs($0 - target) < abs($1 - target) })
    }

    // MARK: Repairs

    /// Applies one repair for the first actionable error. Returns the edited
    /// source, or nil when nothing could be done.
    public static func apply(diagnostics: [Diagnostic], to source: String) -> (String, String)? {
        var lines = source.components(separatedBy: "\n")
        let samplers = sampler2DNames(in: lines)
        for diag in diagnostics where diag.isError {
            // glslang counts from 1, but has been observed to report the index of
            // the line as well; try the exact line first, then its neighbours.
            for candidate in [diag.line - 1, diag.line, diag.line - 2] {
                guard candidate >= 0, candidate < lines.count else { continue }
                if let (edited, note) = repair(diag, line: lines[candidate], samplers2D: samplers) {
                    lines[candidate] = edited
                    return (lines.joined(separator: "\n"), "line \(candidate + 1): \(note)")
                }
            }
            // Whole-source repairs.
            if let (edited, note) = repairWholeSource(diag, lines: lines) {
                return (edited.joined(separator: "\n"), note)
            }
        }
        return nil
    }

    private static func repair(_ diag: Diagnostic, line: String, samplers2D: Set<String>) -> (String, String)? {
        if diag.message.contains("wrong operand types") {
            return repairBinaryOperator(diag, line: line)
        }
        if ShaderRepair.assignmentTokens.contains(diag.token) && diag.message.contains("cannot convert from") {
            return repairAssignment(diag, line: line)
        }
        if diag.token == "[]" && diag.message.contains("scalar integer expression required") {
            return repairFloatIndex(diag, line: line)
        }
        if ShaderRepair.samplingFunctions.contains(diag.token) && diag.message.contains("no matching overloaded function found") {
            return repairSampleCoordinate(diag, line: line, samplers2D: samplers2D)
        }
        return nil
    }

    // MARK: Driftglass change (g)

    /// `uniform sampler2D NAME` declarations of the source, after the preprocessor's rewrite.
    static func sampler2DNames(in lines: [String]) -> Set<String> {
        var names = Set<String>()
        for line in lines {
            guard let r = line.range(of: #"uniform\s+(?:(?:lowp|mediump|highp)\s+)?sampler2D\s+([A-Za-z_]\w*)"#,
                                     options: .regularExpression) else { continue }
            if let name = line[r].split(whereSeparator: { $0 == " " || $0 == "\t" }).last { names.insert(String(name)) }
        }
        return names
    }

    /// Index of the bracket or parenthesis that closes the one opened at `open`, or nil.
    private static func matchingClose(_ chars: [Character], open: Int) -> Int? {
        let opening = chars[open]
        let closing: Character = opening == "[" ? "]" : ")"
        var depth = 0
        var i = open
        while i < chars.count {
            if chars[i] == opening { depth += 1 }
            else if chars[i] == closing {
                depth -= 1
                if depth == 0 { return i }
            }
            i += 1
        }
        return nil
    }

    /// HLSL indexes an array with a float and truncates it; GLSL wants an integer:
    /// `a[f]` becomes `a[int(f)]` for the subscript nearest the reported column.
    private static func repairFloatIndex(_ diag: Diagnostic, line: String) -> (String, String)? {
        var chars = Array(line)
        let opens = chars.indices.filter { chars[$0] == "[" }
        let target = max(0, diag.column - 1)
        for open in opens.sorted(by: { abs($0 - target) < abs($1 - target) }) {
            guard let close = matchingClose(chars, open: open), close > open + 1 else { continue }
            let inner = String(chars[(open + 1)..<close]).trimmingCharacters(in: .whitespaces)
            guard !inner.isEmpty, !inner.hasPrefix("int(") else { continue }
            chars.replaceSubrange((open + 1)..<close, with: Array("int(\(inner))"))
            return (String(chars), "cast array index to int")
        }
        return nil
    }

    /// A shader that defines a function with the name and parameter types of a GLSL built-in
    /// (`float mod(float x, float y)`; Wallpaper Engine's HLSL has no `mod`) is refused by glslang
    /// ("overloaded functions must have the same parameter precision qualifiers"): its
    /// parameters take the default precision, the built-in's have none. In Wallpaper Engine
    /// every call of that name reaches the shader's own function, so the definition and every
    /// call of the name in this stage are renamed to `we_user_<name>`.
    private static func repairBuiltInRedefinition(_ diag: Diagnostic, lines: [String]) -> ([String], String)? {
        let header = try! NSRegularExpression(pattern: #"^\s*(?:(?:lowp|mediump|highp)\s+)?[A-Za-z_]\w*\s+([A-Za-z_]\w*)\s*\("#)
        for candidate in [diag.line - 1, diag.line, diag.line - 2] {
            guard candidate >= 0, candidate < lines.count else { continue }
            let line = lines[candidate]
            guard let m = header.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
                  let r = Range(m.range(at: 1), in: line) else { continue }
            let name = String(line[r])
            guard !name.hasPrefix("we_") else { return nil }
            let call = try! NSRegularExpression(pattern: "(?<![A-Za-z0-9_.])\(NSRegularExpression.escapedPattern(for: name))(\\s*\\()")
            let edited = lines.map { text in
                call.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text),
                                              withTemplate: "we_user_\(name)$1")
            }
            guard edited != lines else { return nil }
            return (edited, "rename the shader's own \(name)() that redefines a built-in")
        }
        return nil
    }

    /// HLSL lets a pixel shader assign to its inputs; GLSL does not ("l-value required … can't
    /// modify shader input"). The input is renamed `<name>_we_in` and a global of the old name,
    /// copied from it at the top of `main`, takes the writes.
    private static func repairWrittenInput(_ diag: Diagnostic, lines: [String]) -> ([String], String)? {
        guard let r = diag.message.range(of: #"l-value required "([A-Za-z_]\w*)""#, options: .regularExpression) else { return nil }
        let name = String(diag.message[r].dropFirst("l-value required \"".count).dropLast())
        let escaped = NSRegularExpression.escapedPattern(for: name)
        let declaration = try! NSRegularExpression(
            pattern: #"^(\s*layout\s*\([^)]*\)\s*(?:flat\s+|smooth\s+|noperspective\s+)?in\s+([A-Za-z_]\w*)\s+)"# + escaped + #"\s*;\s*$"#)
        var edited = lines
        var found = false
        for (index, line) in lines.enumerated() {
            guard let m = declaration.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
                  let head = Range(m.range(at: 1), in: line), let type = Range(m.range(at: 2), in: line) else { continue }
            edited[index] = "\(line[head])\(name)_we_in;\n\(line[type]) \(name);"
            found = true
            break
        }
        guard found else { return nil }
        let main = try! NSRegularExpression(pattern: #"void\s+main\s*\(\s*(?:void)?\s*\)\s*\{"#)
        for (index, line) in edited.enumerated() {
            guard let m = main.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
                  let r = Range(m.range, in: line) else { continue }
            var text = line
            text.replaceSubrange(r, with: String(line[r]) + "\n\(name) = \(name)_we_in;")
            edited[index] = text
            return (edited, "copy the input \(name), which the shader writes, into a global")
        }
        return nil
    }

    /// Words that can stand before a parenthesis without being the name of a called function.
    static let statementKeywords: Set<String> = ["return", "if", "while", "for", "switch", "else", "case", "do"]

    /// glslang's names of the sampling calls the prelude's `texSample2D` family expands to.
    static let samplingFunctions: Set<String> = ["texture", "textureLod", "textureGrad"]

    /// HLSL's `tex2D` takes a float3 or float4 coordinate and uses its first two components;
    /// GLSL's `texture(sampler2D, …)` takes a vec2 only. For the sampling call nearest the
    /// reported column whose sampler is a declared `sampler2D`, the coordinate gets `.xy`.
    private static func repairSampleCoordinate(_ diag: Diagnostic, line: String, samplers2D: Set<String>) -> (String, String)? {
        var chars = Array(line)
        let name = Array(diag.token)
        var starts: [Int] = []
        var i = 0
        while i + name.count < chars.count {
            if Array(chars[i..<(i + name.count)]) == name,
               i == 0 || !(chars[i - 1].isLetter || chars[i - 1].isNumber || chars[i - 1] == "_"),
               chars[i + name.count] == "(" {
                starts.append(i)
            }
            i += 1
        }
        let target = max(0, diag.column - 1)
        for start in starts.sorted(by: { abs($0 - target) < abs($1 - target) }) {
            let open = start + name.count
            guard let close = matchingClose(chars, open: open) else { continue }
            // Split the arguments at depth zero.
            var arguments: [(Int, Int)] = []
            var depth = 0
            var from = open + 1
            for j in (open + 1)..<close {
                let c = chars[j]
                if c == "(" || c == "[" { depth += 1 } else if c == ")" || c == "]" { depth -= 1 }
                else if c == ",", depth == 0 { arguments.append((from, j)); from = j + 1 }
            }
            arguments.append((from, close))
            guard arguments.count >= 2 else { continue }
            let sampler = String(chars[arguments[0].0..<arguments[0].1]).trimmingCharacters(in: .whitespaces)
            guard samplers2D.contains(sampler) else { continue }
            let coordinate = String(chars[arguments[1].0..<arguments[1].1]).trimmingCharacters(in: .whitespaces)
            guard !coordinate.isEmpty, !coordinate.hasSuffix(".xy") else { continue }
            chars.replaceSubrange(arguments[1].0..<arguments[1].1, with: Array(" (\(coordinate)).xy"))
            return (String(chars), "take the first two components of the coordinate of \(diag.token)()")
        }
        return nil
    }

    /// glslang names a declaration initializer `'='` and a statement assignment `'assign'`.
    static let assignmentTokens: Set<String> = ["=", "assign", "+=", "-=", "*=", "/=", "%="]

    private static let convertRegex = try! NSRegularExpression(pattern: #"cannot convert from '([^']*)' to '([^']*)'"#)
    private static let operandRegex = try! NSRegularExpression(
        pattern: #"left-hand operand of type '([^']*)' and a right operand of type '([^']*)'"#)

    /// `a OP b` where the operand vector sizes or base types disagree.
    private static func repairBinaryOperator(_ diag: Diagnostic, line: String) -> (String, String)? {
        let ns = diag.message as NSString
        guard let m = operandRegex.firstMatch(in: diag.message, range: NSRange(location: 0, length: ns.length)),
              let leftType = parseType(ns.substring(with: m.range(at: 1))),
              let rightType = parseType(ns.substring(with: m.range(at: 2))),
              !leftType.isMatrix, !rightType.isMatrix else { return nil }
        var chars = Array(line)
        guard let opIndex = locate(diag.token, in: chars, column: diag.column) else { return nil }
        let opLength = diag.token.count
        guard let leftStart = scanLeftPrimary(chars, end: opIndex),
              let rightEnd = scanRightPrimary(chars, start: opIndex + opLength) else { return nil }
        let rightStart = { () -> Int in
            var i = opIndex + opLength
            while i < chars.count, chars[i] == " " || chars[i] == "\t" { i += 1 }
            return i
        }()

        // Driftglass change (g): HLSL computes with bools as numbers (`(f >= 0) * (f < 1)`);
        // GLSL has no arithmetic on bool. A bool operand of an arithmetic operator becomes a
        // float of its width.
        if ["*", "/", "+", "-"].contains(diag.token), leftType.base == "bool" || rightType.base == "bool" {
            var out = chars
            if rightType.base == "bool" {
                let name = TypeInfo(components: rightType.components, base: "float", isMatrix: false).glslName
                out.replaceSubrange(rightStart..<rightEnd, with: Array("\(name)(" + String(chars[rightStart..<rightEnd]) + ")"))
            }
            if leftType.base == "bool" {
                let name = TypeInfo(components: leftType.components, base: "float", isMatrix: false).glslName
                let gap = leftStart > 0 && (chars[leftStart - 1].isLetter || chars[leftStart - 1].isNumber || chars[leftStart - 1] == "_") ? " " : ""
                out.replaceSubrange(leftStart..<opIndex, with: Array(gap + "\(name)(" + String(chars[leftStart..<opIndex]).trimmingCharacters(in: .whitespaces) + ") "))
            }
            return (String(out), "make bool operands of '\(diag.token)' numbers")
        }

        // `%` needs integers in GLSL; WE relies on HLSL's float modulo.
        if diag.token == "%" && (leftType.base == "float" || rightType.base == "float") {
            var out = chars
            if rightType.base == "float" {
                out.replaceSubrange(rightStart..<rightEnd, with: Array("int(" + String(chars[rightStart..<rightEnd]) + ")"))
            }
            if leftType.base == "float" {
                out.replaceSubrange(leftStart..<opIndex, with: Array("int(" + String(chars[leftStart..<opIndex]).trimmingCharacters(in: .whitespaces) + ") "))
            }
            return (String(out), "cast operands of '%' to int")
        }

        // Different vector widths: HLSL truncates to the narrower one.
        if leftType.components != rightType.components,
           leftType.components > 0, rightType.components > 0,
           min(leftType.components, rightType.components) >= 1 {
            let target = min(leftType.components, rightType.components)
            let swizzle = "." + String("xyzw".prefix(target))
            if leftType.components > rightType.components {
                let text = String(chars[leftStart..<opIndex])
                let trimmed = text.trimmingCharacters(in: .whitespaces)
                guard !trimmed.isEmpty else { return nil }
                chars.replaceSubrange(leftStart..<opIndex, with: Array(trimmed + swizzle + " "))
                return (String(chars), "truncate left operand of '\(diag.token)' to \(target) components")
            } else {
                let text = String(chars[rightStart..<rightEnd])
                guard !text.isEmpty else { return nil }
                chars.replaceSubrange(rightStart..<rightEnd, with: Array(text + swizzle))
                return (String(chars), "truncate right operand of '\(diag.token)' to \(target) components")
            }
        }

        // Same width, different base type: promote the narrower operand.
        if leftType.base != rightType.base {
            let rank = ["bool": 0, "int": 1, "uint": 2, "float": 3]
            let promote = (rank[leftType.base] ?? 0) > (rank[rightType.base] ?? 0)
            let targetName = promote ? leftType.glslName : rightType.glslName
            if promote {
                let text = String(chars[rightStart..<rightEnd])
                chars.replaceSubrange(rightStart..<rightEnd, with: Array("\(targetName)(\(text))"))
                return (String(chars), "promote right operand of '\(diag.token)' to \(targetName)")
            } else {
                let text = String(chars[leftStart..<opIndex]).trimmingCharacters(in: .whitespaces)
                chars.replaceSubrange(leftStart..<opIndex, with: Array("\(targetName)(\(text)) "))
                return (String(chars), "promote left operand of '\(diag.token)' to \(targetName)")
            }
        }
        return nil
    }

    /// `T name = expr;` / `name = expr;` where `expr` has the wrong shape.
    private static func repairAssignment(_ diag: Diagnostic, line: String) -> (String, String)? {
        let ns = diag.message as NSString
        guard let m = convertRegex.firstMatch(in: diag.message, range: NSRange(location: 0, length: ns.length)),
              let target = parseType(ns.substring(with: m.range(at: 2))), !target.isMatrix else { return nil }
        var chars = Array(line)
        // Compound assignments carry the operator in the line, not in the token. Pick the
        // candidate nearest the reported column rather than the first in the list, so a
        // line like `a *= b; c = d;` repairs the operator the diagnostic actually names.
        var eq: Int? = nil
        var bestDistance = Int.max
        let column = max(0, diag.column - 1)
        for op in ["*=", "/=", "+=", "-=", "%="] {
            guard let i = locate(op, in: chars, column: diag.column) else { continue }
            let distance = abs(i - column)
            if distance < bestDistance { bestDistance = distance; eq = i + 1 }
        }
        if let plain = locate("=", in: chars, column: diag.column), abs(plain - column) < bestDistance {
            eq = plain
        }
        guard let eq, eq + 1 < chars.count else { return nil }
        // The initializer runs to the next `,` or `;` at paren depth zero. If neither is on
        // this line the statement continues on the next one; wrapping the fragment we can
        // see would silently change the arithmetic, so refuse the repair instead.
        var i = eq + 1
        var depth = 0
        var end: Int? = nil
        while i < chars.count {
            let c = chars[i]
            if c == "(" || c == "[" { depth += 1 }
            else if c == ")" || c == "]" { depth -= 1 }
            else if depth == 0 && (c == ";" || c == ",") { end = i; break }
            i += 1
        }
        guard let end else { return nil }
        let expr = String(chars[(eq + 1)..<end]).trimmingCharacters(in: .whitespaces)
        guard !expr.isEmpty, !expr.hasPrefix("{") else { return nil }
        chars.replaceSubrange((eq + 1)..<end, with: Array(" \(target.glslName)(\(expr))"))
        return (String(chars), "coerce initializer to \(target.glslName)")
    }

    private static let functionHeadRegex = try! NSRegularExpression(
        pattern: #"^\s*(?:(?:lowp|mediump|highp)\s+)?([A-Za-z_]\w*)\s+([A-Za-z_]\w*)\s*\([^;]*\)\s*\{?\s*$"#)

    /// `function does not return a value: NAME`, HLSL tolerates it, GLSL does not.
    private static func repairWholeSource(_ diag: Diagnostic, lines: [String]) -> ([String], String)? {
        if diag.message.contains("overloaded functions must have the same parameter precision qualifiers") {
            return repairBuiltInRedefinition(diag, lines: lines)
        }
        if diag.message.contains("can't modify shader input") {
            return repairWrittenInput(diag, lines: lines)
        }
        guard let range = diag.message.range(of: "function does not return a value:") else { return nil }
        let name = diag.message[range.upperBound...].trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return nil }

        for (index, line) in lines.enumerated() {
            guard let m = functionHeadRegex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
                  let typeRange = Range(m.range(at: 1), in: line), let nameRange = Range(m.range(at: 2), in: line),
                  String(line[nameRange]) == name else { continue }
            let returnType = String(line[typeRange])
            guard returnType != "void" else { return nil }
            // Walk to the matching closing brace of the body.
            var depth = 0
            var started = false
            for j in index..<lines.count {
                for c in lines[j] {
                    if c == "{" { depth += 1; started = true }
                    else if c == "}" { depth -= 1 }
                }
                if started && depth == 0 {
                    var edited = lines
                    let zero = returnType == "float" ? "0.0" : (returnType == "int" ? "0" : (returnType == "uint" ? "0u" : (returnType == "bool" ? "false" : "\(returnType)(0.0)")))
                    edited.insert("    return \(zero);", at: j)
                    return (edited, "add fallback return to \(name)()")
                }
            }
        }
        return nil
    }
}
