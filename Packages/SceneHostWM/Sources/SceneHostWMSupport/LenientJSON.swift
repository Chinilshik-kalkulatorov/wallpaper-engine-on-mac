import Foundation
import SceneHostProtocol

/// JSON as Wallpaper Engine writes it (docs/02-architecture.md, increment 5): `//` and `/* */`
/// comments and a comma before a closing bracket do not make a document unreadable. The engine
/// reads the files of an item and of the assets this way (engine patch 0009); this is the same
/// reading for the one file the host reads itself, `project.json`.
public enum LenientJSON {
    /// Strict JSON first; when that fails, once more without comments and trailing commas.
    public static func parse(_ data: Data) -> JSONValue? {
        if let value = JSONValue.parse(data) { return value }
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        return JSONValue.parse(Data(cleaned(text).utf8))
    }

    /// The text without comments and without a comma that only blanks separate from the `]` or
    /// `}` after it. What stands inside a string is left alone. A block comment leaves one blank
    /// behind, so that it still separates what stood on either side of it.
    public static func cleaned(_ text: String) -> String {
        withoutTrailingCommas(withoutComments(text))
    }

    static func withoutComments(_ text: String) -> String {
        var out = String.UnicodeScalarView()
        let scalars = Array(text.unicodeScalars)
        var index = 0, inString = false, escaped = false
        while index < scalars.count {
            let scalar = scalars[index]
            if inString {
                out.append(scalar)
                if escaped { escaped = false } else if scalar == "\\" { escaped = true } else if scalar == "\"" { inString = false }
                index += 1
                continue
            }
            let next: Unicode.Scalar? = index + 1 < scalars.count ? scalars[index + 1] : nil
            if scalar == "\"" {
                inString = true
            } else if scalar == "/", next == "/" {
                while index < scalars.count, scalars[index] != "\n", scalars[index] != "\r" { index += 1 }
                continue
            } else if scalar == "/", next == "*" {
                index += 2
                while index < scalars.count, !(scalars[index] == "*" && index + 1 < scalars.count && scalars[index + 1] == "/") { index += 1 }
                index = min(scalars.count, index + 2)
                out.append(" ")
                continue
            }
            out.append(scalar)
            index += 1
        }
        return String(out)
    }

    static func withoutTrailingCommas(_ text: String) -> String {
        var out = String.UnicodeScalarView()
        let scalars = Array(text.unicodeScalars)
        var inString = false, escaped = false
        for (index, scalar) in scalars.enumerated() {
            if inString {
                out.append(scalar)
                if escaped { escaped = false } else if scalar == "\\" { escaped = true } else if scalar == "\"" { inString = false }
                continue
            }
            if scalar == "\"" { inString = true }
            if scalar == "," {
                var next = index + 1
                while next < scalars.count, scalars[next].properties.isWhitespace { next += 1 }
                if next < scalars.count, scalars[next] == "]" || scalars[next] == "}" { continue }
            }
            out.append(scalar)
        }
        return String(out)
    }
}
