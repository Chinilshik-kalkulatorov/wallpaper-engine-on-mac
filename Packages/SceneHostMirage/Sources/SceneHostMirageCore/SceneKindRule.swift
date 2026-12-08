import Foundation
import WEKit

/// Which items are scenes (docs/02-architecture.md, increment 5, "A project without a type").
/// `type` decides when it is one of the kind words; a project without a usable type (absent, not
/// text, blank, or a word that names no kind) is what its `file` is: a scene when that is a
/// `.json` file or a `.pkg` package, unless the project only refers to another Workshop item
/// (`dependency`: a preset). The same rule as `Project.Kind` of Packages/WEKit, which the agent
/// and the library use, and as `SceneKindRule` of Packages/SceneHostWM with its engine.
enum SceneKindRule {
    enum Decision: Equatable {
        case scene
        /// `type` names another kind; the word as the rule read it (lower case, trimmed).
        case declaredOther(String)
        /// No usable type, and nothing else makes it a scene; the reason in words.
        case notAScene(String)
    }

    static let kindWords: Set<String> = ["scene", "video", "web", "application", "preset"]
    static let sceneExtensions: Set<String> = ["json", "pkg"]

    static func decide(project root: JSON) -> Decision {
        decide(type: root["type"].string, file: root["file"].string, dependency: namesDependency(root["dependency"]))
    }

    /// Whether the member `dependency` of a project refers to another Workshop item: text that
    /// is not blank, or a whole number that is not negative. Everything else (a negative or
    /// fractional number, a boolean, an object) names nothing and is ignored, as
    /// `Project.identifier` of Packages/WEKit reads the member; a host that took `-1` for a
    /// reference refused a scene the library lists as one. (A number arrives here as a
    /// `Double`, so the limit of 9.0e15 that WEKit has for a number written with a fraction or
    /// an exponent holds for every number: no Workshop id has sixteen digits.)
    static func namesDependency(_ value: JSON) -> Bool {
        switch value {
        case .string(let text): return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .number(let number): return number.isFinite && number >= 0 && number == number.rounded() && number < 9.0e15
        default: return false
        }
    }

    static func decide(type: String?, file: String?, dependency: Bool) -> Decision {
        let word = (type ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if word == "scene" { return .scene }
        if kindWords.contains(word) { return .declaredOther(word) }
        if dependency { return .notAScene("project.json names no type and refers to another item: a preset") }
        guard let file, !file.trimmingCharacters(in: .whitespaces).isEmpty else {
            return .notAScene("project.json names no type and no file")
        }
        guard let ext = payloadExtension(file), sceneExtensions.contains(ext) else {
            return .notAScene("project.json names no type and its file \"\(file)\" is not a scene file")
        }
        return .scene
    }

    /// The extension of the last path component, lower case, without the dot.
    static func payloadExtension(_ file: String) -> String? {
        let name = file.replacingOccurrences(of: "\\", with: "/")
        guard let last = name.split(separator: "/").last, let dot = last.lastIndex(of: ".") else { return nil }
        return last[last.index(after: dot)...].lowercased()
    }
}
