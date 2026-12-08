import Foundation
import SceneHostProtocol

/// Which items are scenes (docs/02-architecture.md, increment 5, "A project without a type").
/// `type` decides when it is one of the kind words; a project without a usable type (absent, not
/// text, blank, or a word that names no kind) is what its `file` is: a scene when that is a
/// `.json` file or a `.pkg` package, unless the project only refers to another Workshop item
/// (`dependency`: a preset). The same rule as `Project.Kind` of Packages/WEKit, which the agent
/// and the library use, as the engine's manifest reader (engine patch 0007) and as the mirage
/// host.
public enum SceneKindRule {
    public enum Decision: Equatable, Sendable {
        case scene
        /// `type` names another kind; the word as the rule read it (lower case, trimmed).
        case declaredOther(String)
        /// No usable type, and nothing else makes it a scene.
        case notAScene
    }

    public static let kindWords: Set<String> = ["scene", "video", "web", "application", "preset"]
    public static let sceneExtensions: Set<String> = ["json", "pkg"]

    public static func decide(type: String?, file: String?, dependency: Bool) -> Decision {
        let word = (type ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if word == "scene" { return .scene }
        if kindWords.contains(word) { return .declaredOther(word) }
        if dependency { return .notAScene }
        guard let file, let ext = payloadExtension(file), sceneExtensions.contains(ext) else { return .notAScene }
        return .scene
    }

    /// Whether the member `dependency` of a project refers to another Workshop item: text that
    /// is not blank, or a whole number that is not negative. Everything else (a negative or
    /// fractional number, a boolean, an object) names nothing and is ignored, as
    /// `Project.identifier` of Packages/WEKit reads the member; a host that took `-1` for a
    /// reference refused a scene the library lists as one. (A number arrives here as a
    /// `Double`, so the limit of 9.0e15 that WEKit has for a number written with a fraction or
    /// an exponent holds for every number: no Workshop id has sixteen digits.)
    public static func namesDependency(_ value: JSONValue) -> Bool {
        switch value {
        case .string(let text): return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .number(let number): return number.isFinite && number >= 0 && number == number.rounded() && number < 9.0e15
        default: return false
        }
    }

    /// The extension of the last path component, lower case, without the dot.
    public static func payloadExtension(_ file: String) -> String? {
        let name = file.replacingOccurrences(of: "\\", with: "/")
        guard let last = name.split(separator: "/").last, let dot = last.lastIndex(of: ".") else { return nil }
        return last[last.index(after: dot)...].lowercased()
    }

    /// Why a project without a usable type is no scene, in words.
    public static func refusal(file: String?, dependency: Bool) -> String {
        if dependency { return "project.json names no type and refers to another item: a preset" }
        guard let file, !file.trimmingCharacters(in: .whitespaces).isEmpty else {
            return "project.json names no type and no file"
        }
        return "project.json names no type and its file \"\(file)\" is not a scene file"
    }
}

/// What the host itself reads from an item's `project.json`: the type, and the user properties
/// for the `loaded` event. The engine has no call that lists them, so they are read the way the
/// engine reads them (its `ParseProjectProperties`): a property is a member of
/// `general.properties` that is an object and has a `value`. Members without a value (headings,
/// groups) are not properties.
public struct ProjectFile: Sendable, Equatable {
    public enum ReadError: Error, Equatable, CustomStringConvertible {
        case itemFolderNotFound(String)
        case unreadable(String)
        case notAScene(type: String)
        /// No usable `type`, and `file` does not make the item a scene either.
        case noTypeAndNoSceneFile(file: String?, dependency: Bool)

        /// The same wording as the mirage host, so a client sees one text per cause.
        public var description: String {
            switch self {
            case .itemFolderNotFound(let path): return "item folder not found: \(path)"
            case .unreadable(let reason): return "project.json cannot be read: \(reason)"
            case .notAScene(let type):
                return "not a scene item (project.json says type \"\(type)\")"
            case .noTypeAndNoSceneFile(let file, let dependency):
                return "not a scene item (\(SceneKindRule.refusal(file: file, dependency: dependency)))"
            }
        }
    }

    public struct Property: Sendable, Equatable {
        public var name: String
        public var type: String
        public var label: String
        public var defaultValue: JSONValue
        public var order: Double
        public var minimum: Double?
        public var maximum: Double?
        public var step: Double?
        public var options: [DeclaredProperty.Option]
    }

    /// The item folder.
    public var item: String
    /// `<item>/project.json`.
    public var path: String
    public var type: String
    public var title: String?
    /// In display order: by `order`, then by name.
    public var properties: [Property]

    /// Reads `<item>/project.json` and refuses what is not a scene.
    public static func read(item: String) throws -> ProjectFile {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: item, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw ReadError.itemFolderNotFound(item)
        }
        let path = (item as NSString).appendingPathComponent("project.json")
        guard let data = FileManager.default.contents(atPath: path) else {
            throw ReadError.unreadable("there is no readable file \(path)")
        }
        guard data.count <= 16 << 20 else { throw ReadError.unreadable("the file has \(data.count) bytes") }
        // Read as Wallpaper Engine writes it: comments and a trailing comma are no damage.
        guard let root = LenientJSON.parse(data), case .object = root else {
            throw ReadError.unreadable("the file is not a JSON object")
        }
        // The kind, by the rule of the formats library (increment 5): the declared type when it
        // is a kind word, otherwise what `file` is. The engine follows the same rule (patch 0007).
        let file = root["file"].stringValue
        let dependency = SceneKindRule.namesDependency(root["dependency"])
        switch SceneKindRule.decide(type: root["type"].stringValue, file: file, dependency: dependency) {
        case .scene: break
        case .declaredOther(let word): throw ReadError.notAScene(type: word)
        case .notAScene: throw ReadError.noTypeAndNoSceneFile(file: file, dependency: dependency)
        }
        // The type as the file writes it; "scene" for a project that is one by its file.
        let written = root["type"].stringValue ?? ""
        let type = written.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "scene" ? written : "scene"
        return ProjectFile(item: item, path: path, type: type, title: root["title"].stringValue,
                           properties: properties(in: root))
    }

    static func properties(in root: JSONValue) -> [Property] {
        guard let declared = root["general"]["properties"].objectValue else { return [] }
        var found: [Property] = []
        for (name, member) in declared {
            guard let fields = member.objectValue, let value = fields["value"] else { continue }
            let type = fields["type"]?.stringValue.map { $0.lowercased() } ?? "unknown"
            var options: [DeclaredProperty.Option] = []
            for option in fields["options"]?.arrayValue ?? [] {
                guard case .object = option else { continue }
                options.append(.init(label: text(of: option["label"]), value: text(of: option["value"])))
            }
            found.append(Property(name: name, type: type, label: label(fields["text"]?.stringValue, name: name),
                                  defaultValue: value, order: fields["order"]?.doubleValue ?? .greatestFiniteMagnitude,
                                  minimum: fields["min"]?.doubleValue, maximum: fields["max"]?.doubleValue,
                                  step: fields["step"]?.doubleValue, options: options))
        }
        return found.sorted { ($0.order, $0.name) < ($1.order, $1.name) }
    }

    /// The label as a person reads it: Wallpaper Engine's key for the scheme colour is spelled
    /// out and simple HTML tags are dropped. A property without a text is shown by its name.
    static func label(_ text: String?, name: String) -> String {
        guard let text, !text.isEmpty else { return name }
        if text == "ui_browse_properties_scheme_color" { return "Scheme Color" }
        let plain = text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return plain.isEmpty ? name : plain
    }

    private static func text(of value: JSONValue) -> String {
        switch value {
        case .string(let text): return text
        case .null: return ""
        default: return value.serialized
        }
    }

    public var propertyNames: Set<String> { Set(properties.map(\.name)) }

    /// The properties for the `loaded` event, each with the value in effect: the override when
    /// one was given, otherwise the project's default.
    public func declared(overrides: [String: JSONValue]) -> [DeclaredProperty] {
        properties.map {
            DeclaredProperty(name: $0.name, type: $0.type, label: $0.label, value: overrides[$0.name] ?? $0.defaultValue,
                             minimum: $0.minimum, maximum: $0.maximum, step: $0.step, options: $0.options)
        }
    }

    /// The overrides as the engine takes them: one flat JSON object, name to value. Nil when
    /// there is none (the engine then shows the project's defaults).
    public static func overrideDocument(_ overrides: [String: JSONValue]) -> String? {
        overrides.isEmpty ? nil : JSONValue.object(overrides).serialized
    }
}
