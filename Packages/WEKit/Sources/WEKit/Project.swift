import Foundation

/// The contents of a wallpaper's `project.json`, read tolerantly: every key is optional, values of
/// the wrong type are skipped and noted in `issues`, and unknown keys stay available through `raw`.
public struct Project: Sendable, Equatable {
    /// What kind of item the file describes.
    public enum Kind: String, Sendable, CaseIterable {
        case scene, video, web, application
        /// A Workshop preset: no wallpaper of its own, only property values for the item named by `dependency`.
        case preset
        case unknown
    }

    /// Where `kind` came from.
    public enum KindSource: String, Sendable {
        /// The `type` field named it.
        case declaredType
        /// There is no usable `type`, but a `dependency` on another Workshop item.
        case dependencyField
        /// There is no usable `type`; the extension of `file` decided.
        case fileExtension
        case none
    }

    public let kind: Kind
    public let kindSource: KindSource
    /// The `type` field as written, if it is a string.
    public let rawType: String?
    /// The payload named by `file`, as written (a relative path such as "scene.json" or "clip.mp4").
    public let file: String?
    public let title: String?
    public let description: String?
    public let preview: String?
    public let tags: [String]
    public let contentRating: String?
    public let visibility: String?
    /// The Workshop id as decimal text, whether the file wrote a string or a number.
    public let workshopID: String?
    /// The Workshop id of the item this one is built on (presets).
    public let dependency: String?
    /// The property values of a preset, in file order. Empty for ordinary wallpapers.
    public let presetValues: [PresetValue]
    /// `general.properties`, sorted by their `order` (or `index`), ties in file order.
    public let properties: [UserProperty]
    public let supportsAudioProcessing: Bool
    /// `general.localization`: language code to (token to text).
    public let localization: [String: [String: String]]
    /// The whole document.
    public let raw: JSONValue
    /// What the tolerant reader had to skip or assume.
    public let issues: [String]

    public struct PresetValue: Sendable, Equatable {
        public let name: String
        public let value: JSONValue
    }

    public static let maximumProjectBytes = 4 * 1024 * 1024

    public init(data: Data) throws {
        guard data.count <= Project.maximumProjectBytes else {
            throw WEKitError.limitExceeded("project.json of \(data.count) bytes, limit \(Project.maximumProjectBytes)")
        }
        try self.init(json: try JSONValue.parse(data))
    }

    public init(json: JSONValue) throws {
        guard case .object = json else {
            throw WEKitError.invalid("project.json holds \(json.typeName == "array" ? "an array" : "a \(json.typeName)"), not an object")
        }
        var issues: [String] = []
        raw = json

        func string(_ key: String) -> String? {
            let value = json[key]
            if let text = value.stringValue { return text }
            if !value.isNull { issues.append("\"\(key)\" is \(value.typeName), not a string; ignored") }
            return nil
        }

        title = string("title")
        description = string("description")
        preview = string("preview")
        contentRating = string("contentrating")
        visibility = string("visibility")
        rawType = string("type")

        let fileText = string("file")
        if let fileText, fileText.trimmingCharacters(in: .whitespaces).isEmpty {
            file = nil
        } else {
            file = fileText
        }

        var collectedTags: [String] = []
        switch json["tags"] {
        case .array(let items):
            for item in items {
                if let tag = item.stringValue { collectedTags.append(tag) } else { issues.append("a tag is \(item.typeName), not a string; ignored") }
            }
        case .string(let single): collectedTags = [single]
        case .null: break
        default: issues.append("\"tags\" is \(json["tags"].typeName), not an array; ignored")
        }
        tags = collectedTags

        workshopID = Project.identifier(json["workshopid"], key: "workshopid", issues: &issues)
        dependency = Project.identifier(json["dependency"], key: "dependency", issues: &issues)

        var values: [PresetValue] = []
        switch json["preset"] {
        case .object(let object):
            values = object.pairs.map { PresetValue(name: $0.key, value: $0.value) }
        case .null: break
        default: issues.append("\"preset\" is \(json["preset"].typeName), not an object; ignored")
        }
        presetValues = values

        let general = json["general"]
        if !general.isNull, general.objectValue == nil {
            issues.append("\"general\" is \(general.typeName), not an object; ignored")
        }
        supportsAudioProcessing = general["supportsaudioprocessing"].looseBool ?? false

        var parsed: [UserProperty] = []
        switch general["properties"] {
        case .object(let object):
            for (position, pair) in object.pairs.enumerated() {
                parsed.append(UserProperty(name: pair.key, json: pair.value, fileIndex: position))
            }
        case .null: break
        default: issues.append("\"general.properties\" is \(general["properties"].typeName), not an object; ignored")
        }
        // `order` is not unique in real files, so ties keep the order of the file.
        properties = parsed.sorted { a, b in
            let left = a.order ?? Double(a.fileIndex)
            let right = b.order ?? Double(b.fileIndex)
            return left != right ? left < right : a.fileIndex < b.fileIndex
        }

        var languages: [String: [String: String]] = [:]
        if case .object(let object) = general["localization"] {
            for (language, table) in object.pairs {
                guard case .object(let entries) = table else { continue }
                var texts: [String: String] = [:]
                for (token, text) in entries.pairs {
                    if let text = text.stringValue { texts[token] = text }
                }
                languages[language] = texts
            }
        }
        localization = languages

        // The kind: the declared type first, then the preset shape, then the payload's extension.
        let declared = rawType?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let resolvedKind: Kind
        let resolvedSource: KindSource
        switch declared {
        case "scene": resolvedKind = .scene; resolvedSource = .declaredType
        case "video": resolvedKind = .video; resolvedSource = .declaredType
        case "web": resolvedKind = .web; resolvedSource = .declaredType
        case "application": resolvedKind = .application; resolvedSource = .declaredType
        case "preset": resolvedKind = .preset; resolvedSource = .declaredType
        default:
            if let declared, !declared.isEmpty {
                issues.append("unknown type \(WEKitError.quoted(declared))")
            }
            if dependency != nil {
                resolvedKind = .preset
                resolvedSource = .dependencyField
            } else if let file, let inferred = Project.kind(forPayload: file) {
                resolvedKind = inferred
                resolvedSource = .fileExtension
                issues.append("no usable \"type\"; \(inferred.rawValue) assumed from the extension of \"file\"")
            } else {
                resolvedKind = .unknown
                resolvedSource = .none
            }
        }
        kind = resolvedKind
        kindSource = resolvedSource
        self.issues = issues
    }

    /// A Workshop id written as a string of digits or as a whole number.
    private static func identifier(_ value: JSONValue, key: String, issues: inout [String]) -> String? {
        switch value {
        case .null: return nil
        case .string(let text):
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { return nil }
            if !trimmed.allSatisfy({ $0.isASCII && $0.isNumber }) {
                issues.append("\"\(key)\" is not a number: \(WEKitError.quoted(trimmed))")
            }
            return trimmed
        case .int(let number):
            guard number >= 0 else {
                issues.append("\"\(key)\" is negative; ignored")
                return nil
            }
            return String(number)
        case .double(let number):
            guard number.isFinite, number >= 0, number == number.rounded(), number < 9.0e15 else {
                issues.append("\"\(key)\" is not a whole number; ignored")
                return nil
            }
            return String(Int64(number))
        default:
            issues.append("\"\(key)\" is \(value.typeName), not a string or number; ignored")
            return nil
        }
    }

    public static let videoExtensions: Set<String> = ["mp4", "m4v", "mov", "webm", "mkv", "avi", "wmv", "ogv", "mpg", "mpeg", "flv"]
    public static let webExtensions: Set<String> = ["html", "htm"]
    public static let sceneExtensions: Set<String> = ["json", "pkg"]
    public static let applicationExtensions: Set<String> = ["exe"]

    /// The kind a payload file name suggests, used only when `type` is missing.
    public static func kind(forPayload file: String) -> Kind? {
        let name = file.replacingOccurrences(of: "\\", with: "/")
        guard let last = name.split(separator: "/").last, let dot = last.lastIndex(of: ".") else { return nil }
        let ext = last[last.index(after: dot)...].lowercased()
        if videoExtensions.contains(ext) { return .video }
        if webExtensions.contains(ext) { return .web }
        if sceneExtensions.contains(ext) { return .scene }
        if applicationExtensions.contains(ext) { return .application }
        return nil
    }

    /// The text for a label. Labels that start with `ui_` are tokens resolved through
    /// `general.localization`; the language falls back to `en-us`, and an unknown token is returned as it is.
    public func localized(_ label: String, language: String = "en-us") -> String {
        guard label.hasPrefix("ui_") else { return label }
        if let text = localization[language]?[label] { return text }
        if let text = localization["en-us"]?[label] { return text }
        return label
    }
}

/// One entry of `general.properties`: a setting the wallpaper offers to its user.
public struct UserProperty: Sendable, Equatable {
    public enum Kind: String, Sendable, CaseIterable {
        case color, slider, bool, combo, textinput
        /// A label without a value.
        case text
        case file, directory, scenetexture, usershortcut
        /// A heading that groups the properties after it. A property without a `type` is one too.
        case group
        case unknown
    }

    /// A default value in the property's own type.
    public enum Value: Sendable, Equatable {
        case bool(Bool)
        case number(Double)
        /// Red, green and blue, each 0 to 1 (the file stores "r g b").
        case color(red: Double, green: Double, blue: Double)
        case string(String)
        /// A combo choice in its authored JSON type, because web pages compare it strictly.
        case choice(JSONValue)
    }

    public struct Option: Sendable, Equatable {
        public let label: String
        /// In its authored JSON type (number or string).
        public let value: JSONValue
    }

    public let name: String
    public let kind: Kind
    /// The `type` field as written.
    public let rawType: String?
    /// The `text` field: the label, possibly a `ui_` token or simple HTML.
    public let label: String?
    /// `order`, or `index` in older files.
    public let order: Double?
    /// The position in the file.
    public let fileIndex: Int
    /// The default in the property's own type, when the `value` field has that type.
    public let defaultValue: Value?
    /// The `value` field as written.
    public let rawDefault: JSONValue
    public let minimum: Double?
    public let maximum: Double?
    public let step: Double?
    public let fraction: Bool?
    public let precision: Int?
    public let options: [Option]
    /// The display condition, for example `show_clock.value == true`.
    public let condition: String?
    /// The mode of a directory property (`ondemand` or `fetchall`).
    public let mode: String?
    /// The property's own JSON.
    public let raw: JSONValue

    public init(name: String, json: JSONValue, fileIndex: Int) {
        self.name = name
        self.fileIndex = fileIndex
        raw = json
        rawType = json["type"].stringValue
        label = json["text"].stringValue
        order = json["order"].looseDouble ?? json["index"].looseDouble
        minimum = json["min"].looseDouble
        maximum = json["max"].looseDouble
        step = json["step"].looseDouble
        fraction = json["fraction"].looseBool
        precision = json["precision"].intValue.flatMap { Int(exactly: $0) }
        condition = json["condition"].stringValue
        mode = json["mode"].stringValue
        rawDefault = json["value"]

        var collected: [Option] = []
        if let items = json["options"].arrayValue {
            for item in items {
                let value = item["value"]
                guard !value.isNull else { continue }
                collected.append(Option(label: item["label"].looseString ?? value.looseString ?? "", value: value))
            }
        }
        options = collected

        let typeName = rawType?.trimmingCharacters(in: .whitespaces).lowercased()
        if let typeName, let known = Kind(rawValue: typeName), known != .unknown {
            kind = known
        } else if typeName == nil || typeName == "" {
            // A property without a type only labels the ones that follow.
            kind = json.objectValue != nil && rawDefault.isNull ? .group : .unknown
        } else {
            kind = .unknown
        }

        switch kind {
        case .bool:
            defaultValue = rawDefault.looseBool.map(Value.bool)
        case .slider:
            defaultValue = rawDefault.looseDouble.map(Value.number)
        case .color:
            defaultValue = UserProperty.color(rawDefault)
        case .combo:
            defaultValue = rawDefault.isNull ? nil : .choice(rawDefault)
        case .textinput, .text, .file, .directory, .scenetexture, .usershortcut:
            defaultValue = rawDefault.stringValue.map(Value.string)
        case .group, .unknown:
            defaultValue = nil
        }
    }

    /// "r g b" with components from 0 to 1; an array of three numbers is accepted as well.
    static func color(_ value: JSONValue) -> Value? {
        var parts: [Double] = []
        switch value {
        case .string(let text):
            for piece in text.split(whereSeparator: { $0 == " " || $0 == "," || $0 == "\t" }) {
                guard let number = Double(piece), number.isFinite else { return nil }
                parts.append(number)
            }
        case .array(let items):
            for item in items {
                guard let number = item.looseDouble, number.isFinite else { return nil }
                parts.append(number)
            }
        default:
            return nil
        }
        guard parts.count >= 3 else { return nil }
        return .color(red: parts[0], green: parts[1], blue: parts[2])
    }
}

/// A wallpaper item as it lies on disk: a folder with `project.json`, or a bare media file.
public struct WallpaperItem: Sendable, Equatable {
    /// What the player has to open.
    public enum Payload: Sendable, Equatable {
        /// A scene inside a package; `sceneFile` is the entry that holds the scene description.
        case scenePackage(URL, sceneFile: String)
        /// A scene whose JSON lies loose in the folder (editor projects).
        case looseScene(URL)
        case video(URL)
        /// The entry page of a web wallpaper.
        case web(URL)
        /// A Windows executable. It is reported and never run.
        case application(URL?)
        /// Property values for another Workshop item.
        case preset(dependency: String?)
        /// Nothing usable was found; the text says why.
        case missing(String)
    }

    /// The item folder; nil for a bare media file.
    public let folder: URL?
    public let project: Project
    public let payload: Payload
    /// The preview image, when the project names one and it exists inside the folder.
    public let previewURL: URL?
    /// True when the item is a media file without a project.json.
    public let isBareMediaFile: Bool
    /// The project's issues plus what went wrong while resolving files.
    public let issues: [String]

    public var kind: Project.Kind { project.kind }

    public static let packageNames = ["scene.pkg", "gifscene.pkg"]

    /// Reads `project.json` in `folder` and resolves the payload. The files named by the project are
    /// used only when they stay inside the folder.
    public static func load(folder: URL) throws -> WallpaperItem {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory) else {
            throw WEKitError.io("no such folder: \(folder.path)")
        }
        guard isDirectory.boolValue else {
            throw WEKitError.io("not a folder: \(folder.path)")
        }
        let projectURL = folder.appendingPathComponent("project.json")
        guard FileManager.default.fileExists(atPath: projectURL.path) else {
            throw WEKitError.notFound("project.json in \(folder.path)")
        }
        let data = try readFile(projectURL, mapped: false, maxBytes: Project.maximumProjectBytes)
        let project = try Project(data: data)
        var issues = project.issues

        /// The file a project field names, when it exists inside the folder. A path that cannot be
        /// used is noted in `issues`, and the reason is returned so that the payload can say it.
        func existing(_ name: String?, what: String) -> (url: URL?, refusal: String?) {
            guard let name else { return (nil, nil) }
            let resolved = SafePath.resolve(name, in: folder)
            guard let url = resolved.url else {
                let problem = resolved.problem ?? "unsafe path"
                issues.append("\(what): \(problem)")
                return (nil, problem)
            }
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), !isDir.boolValue else { return (nil, nil) }
            return (url, nil)
        }

        let previewURL = existing(project.preview, what: "preview").url
        let (fileURL, fileRefusal) = existing(project.file, what: "file")
        /// Why the file named by the project is not used: it was refused, or it is not there.
        func absent(_ what: String, _ name: String) -> String {
            if let fileRefusal { return "\(what) cannot be used: \(fileRefusal)" }
            return "\(what) \(WEKitError.quoted(name)) does not exist in the folder"
        }
        let packageURL = packageNames.lazy
            .map { folder.appendingPathComponent($0) }
            .first { url in
                var isDir: ObjCBool = false
                return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && !isDir.boolValue
            }

        let payload: Payload
        switch project.kind {
        case .scene:
            let sceneFile = project.file ?? "scene.json"
            if let fileURL, fileURL.pathExtension.lowercased() == "pkg" {
                payload = .scenePackage(fileURL, sceneFile: "scene.json")
            } else if let fileURL {
                payload = .looseScene(fileURL)
            } else if let packageURL {
                payload = .scenePackage(packageURL, sceneFile: sceneFile)
            } else if let fileRefusal {
                payload = .missing("the scene file cannot be used: \(fileRefusal); and the folder has no scene.pkg")
            } else {
                payload = .missing("neither \(WEKitError.quoted(sceneFile)) nor scene.pkg exists in the folder")
            }
        case .video:
            if let fileURL {
                payload = .video(fileURL)
            } else {
                payload = .missing(project.file.map { absent("the video file", $0) } ?? "the project names no file")
            }
        case .web:
            if let fileURL {
                payload = .web(fileURL)
            } else {
                payload = .missing(project.file.map { absent("the page", $0) } ?? "the project names no file")
            }
        case .application:
            payload = .application(fileURL)
        case .preset:
            payload = .preset(dependency: project.dependency)
        case .unknown:
            payload = .missing("the kind of the item is unknown")
        }
        return WallpaperItem(folder: folder, project: project, payload: payload, previewURL: previewURL,
                             isBareMediaFile: false, issues: issues)
    }

    /// Accepts an item folder or a bare media file. A media file becomes a video wallpaper with a
    /// project made up from its name.
    public static func resolve(path: URL) throws -> WallpaperItem {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path.path, isDirectory: &isDirectory) else {
            throw WEKitError.io("no such file or folder: \(path.path)")
        }
        if isDirectory.boolValue { return try load(folder: path) }
        let ext = path.pathExtension.lowercased()
        guard Project.videoExtensions.contains(ext) else {
            throw WEKitError.unsupported("\(path.lastPathComponent) is neither an item folder nor a video file")
        }
        let json: JSONValue = [
            "type": "video",
            "file": .string(path.lastPathComponent),
            "title": .string(path.deletingPathExtension().lastPathComponent),
        ]
        let project = try Project(json: json)
        return WallpaperItem(folder: nil, project: project, payload: .video(path), previewURL: nil,
                             isBareMediaFile: true, issues: [])
    }
}
