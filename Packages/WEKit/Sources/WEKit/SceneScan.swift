import Foundation

/// The section stamps of an `.mdl` file (puppet-warp and 3D models): "MDLV0023", "MDLS0001", ...
/// Only the stamps are read. The model itself is not parsed.
public struct MDLStamps: Sendable, Equatable {
    /// The model stamp at the start of the file, for example "MDLV0023"; nil when the file starts differently.
    public let model: String?
    /// The skeleton stamp ("MDLS...."), when one occurs.
    public let skeleton: String?
    /// The animation stamp ("MDLA...."), when one occurs.
    public let animation: String?
    /// The attachment stamp ("MDAT...."), when one occurs.
    public let attachments: String?

    /// All stamps that were found, in the order model, skeleton, attachments, animation.
    public var all: [String] { [model, skeleton, attachments, animation].compactMap { $0 } }

    public init(data: Data) {
        model = MDLStamps.stamp(at: data.startIndex, in: data, prefix: "MDLV")
        skeleton = MDLStamps.find("MDLS", in: data)
        animation = MDLStamps.find("MDLA", in: data)
        attachments = MDLStamps.find("MDAT", in: data)
    }

    /// Four letters and four digits at `index`.
    private static func stamp(at index: Int, in data: Data, prefix: String) -> String? {
        guard index >= data.startIndex, data.endIndex - index >= 8 else { return nil }
        let bytes = data[index..<(index + 8)]
        guard bytes.starts(with: Array(prefix.utf8)), bytes.dropFirst(4).allSatisfy({ $0 >= 0x30 && $0 <= 0x39 }) else { return nil }
        return String(decoding: bytes, as: UTF8.self)
    }

    /// The first place where the prefix is followed by four digits.
    private static func find(_ prefix: String, in data: Data) -> String? {
        let pattern = Data(prefix.utf8)
        var from = data.startIndex
        while from < data.endIndex, let range = data.range(of: pattern, in: from..<data.endIndex) {
            if let found = stamp(at: range.lowerBound, in: data, prefix: prefix) { return found }
            from = range.lowerBound + 1
        }
        return nil
    }
}

/// A static summary of a scene for compatibility triage. It lists what a scene uses; it renders nothing.
public struct SceneScan: Sendable, Equatable {
    public struct PackageInfo: Sendable, Equatable {
        public let name: String
        public let version: String
        public let entryCount: Int
        public let payloadBytes: Int
    }

    public struct KindCount: Sendable, Equatable {
        public var count = 0
        public var bytes = 0
    }

    public struct ShaderUse: Sendable, Equatable {
        public let name: String
        /// True when the item carries the shader source itself (`shaders/<name>.frag` or `.vert`);
        /// false when it has to come from the shared assets tree.
        public let isInItem: Bool
        /// True when the shader source could be read (from the item or from the assets root).
        public let wasInspected: Bool
    }

    public struct ModelFile: Sendable, Equatable {
        public let name: String
        public let stamps: MDLStamps
        /// True when a model JSON names the file as its puppet.
        public let isPuppet: Bool
    }

    public struct TextureSummary: Sendable, Equatable {
        public var count = 0
        /// "TEXB0003" and so on, to the number of textures.
        public var containerVersions: [String: Int] = [:]
        /// Pixel format name to the number of textures.
        public var formats: [String: Int] = [:]
        public var sprites = 0
        public var videos = 0
        public var embeddedImages = 0
        /// Textures whose TEXB0004 integer is not zero.
        public var nonZeroTEXB4 = 0
        /// Textures this package could not parse, with the reason.
        public var failures: [String: String] = [:]
    }

    public struct AudioEvidence: Sendable, Hashable {
        public enum Kind: String, Sendable {
            /// A shader declares or uses a `g_AudioSpectrum...` uniform.
            case shaderUniform
            /// A SceneScript calls `registerAudioBuffers`.
            case script
            /// A JSON object sets `audioprocessingmode` to something other than 0.
            case audioProcessingMode
        }
        public let kind: Kind
        /// The file in which it was found.
        public let file: String
        public let detail: String
    }

    /// What was scanned (a path's last component, never a full path).
    public var source = ""
    public var projectKind: Project.Kind?
    public var packages: [PackageInfo] = []
    /// Entry kind ("json", "texture", "shader", "model", "audio", "video", "font", "image", "other") to count and bytes.
    public var entriesByKind: [String: KindCount] = [:]
    public var entryCount = 0

    /// The scene description that was read, when one was found.
    public var sceneFile: String?
    /// The `version` field of the scene description.
    public var sceneVersion: Int?
    public var objectCount = 0
    /// Object kind ("image", "particle", "sound", "text", "light", "model", "shape", "camera", "group") to count.
    public var objectKinds: [String: Int] = [:]

    public var shaders: [ShaderUse] = []
    /// Effect file to the number of objects that use it.
    public var effects: [String: Int] = [:]
    public var materials: [String] = []
    public var particleFiles: [String] = []
    public var soundFiles: [String] = []
    public var fonts: [String] = []
    public var modelFiles: [ModelFile] = []
    public var textures = TextureSummary()
    /// Texture names used by materials and effect passes that are render targets (`_rt_...`).
    public var renderTargets: [String] = []
    /// Referenced files that the item does not contain and that were not found in the assets root.
    public var unresolvedReferences: [String] = []

    /// How many values are driven by SceneScript.
    public var scriptCount = 0
    /// How many values are bound to user properties.
    public var userBindingCount = 0
    public var audioEvidence: [AudioEvidence] = []
    /// Referenced shaders whose source was not available, so audio response could not be ruled out.
    public var uninspectedShaderCount = 0

    public var hasScripts: Bool { scriptCount > 0 }
    public var hasParticles: Bool { (objectKinds["particle"] ?? 0) > 0 }
    public var hasPuppets: Bool { modelFiles.contains { $0.isPuppet } }
    public var hasTextLayers: Bool { (objectKinds["text"] ?? 0) > 0 }
    public var has3DModels: Bool { (objectKinds["model"] ?? 0) > 0 }
    public var hasSound: Bool { (objectKinds["sound"] ?? 0) > 0 }
    public var hasAudioResponse: Bool { !audioEvidence.isEmpty }
    /// The version strings of every `.mdl` file, without duplicates.
    public var mdlVersions: [String] { Array(Set(modelFiles.flatMap { $0.stamps.all })).sorted() }

    public var issues: [String] = []

    public static let maximumJSONBytes = 32 * 1024 * 1024
    public static let maximumTextBytes = 8 * 1024 * 1024
    public static let maximumFollowedFiles = 20_000
    public static let maximumLooseFiles = 50_000
    /// The most audio response findings kept per file. One is enough to answer the question; a
    /// file that produces more than this is noted in `issues`.
    public static let maximumAudioEvidencePerFile = 64

    // MARK: Entry points

    /// Scans an item folder (with or without `project.json`) or a `.pkg` file.
    ///
    /// - Parameter assetsRoot: The shared `assets` folder of a Wallpaper Engine installation, when
    ///   one is available. Shaders, materials and effects that the item does not carry are then read
    ///   from there; without it they are reported as unresolved or not inspected.
    public static func scan(path: URL, assetsRoot: URL? = nil) throws -> SceneScan {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path.path, isDirectory: &isDirectory) else {
            throw WEKitError.io("no such file or folder: \(path.path)")
        }
        var scan = SceneScan()
        scan.source = path.lastPathComponent
        var sources: [FileSource] = []
        var sceneName = "scene.json"

        if isDirectory.boolValue {
            let projectURL = path.appendingPathComponent("project.json")
            if FileManager.default.fileExists(atPath: projectURL.path) {
                do {
                    let item = try WallpaperItem.load(folder: path)
                    scan.projectKind = item.kind
                    if item.kind == .scene, let file = item.project.file, file.lowercased().hasSuffix(".json") { sceneName = file }
                    if item.kind != .scene {
                        scan.issues.append("the project is of kind \(item.kind.rawValue); only scenes have a scene description")
                    }
                } catch let error as WEKitError {
                    scan.issues.append("project.json: \(error.description)")
                }
            } else {
                scan.issues.append("the folder has no project.json")
            }
            // Loose files win over the package, as the players resolve them.
            sources.append(try DirectorySource(root: path, issues: &scan.issues))
            for name in WallpaperItem.packageNames {
                let url = path.appendingPathComponent(name)
                var isDir: ObjCBool = false
                guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), !isDir.boolValue else { continue }
                do {
                    let archive = try PKGArchive(url: url)
                    scan.packages.append(PackageInfo(name: name, version: archive.version, entryCount: archive.entries.count, payloadBytes: archive.payloadSize))
                    sources.append(PackageSource(archive: archive, issues: &scan.issues))
                } catch let error as WEKitError {
                    scan.issues.append("\(name): \(error.description)")
                }
            }
        } else {
            let archive = try PKGArchive(url: path)
            scan.packages.append(PackageInfo(name: path.lastPathComponent, version: archive.version, entryCount: archive.entries.count, payloadBytes: archive.payloadSize))
            sources.append(PackageSource(archive: archive, issues: &scan.issues))
        }

        var assets: FileSource?
        if let assetsRoot {
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: assetsRoot.path, isDirectory: &isDir), isDir.boolValue {
                assets = LazyDirectorySource(root: assetsRoot)
            } else {
                scan.issues.append("the assets root is not a folder; ignored")
            }
        }
        scan.run(sources: sources, assets: assets, sceneName: sceneName)
        return scan
    }

    /// Scans an already opened package.
    public static func scan(archive: PKGArchive, name: String = "package", assetsRoot: URL? = nil) -> SceneScan {
        var scan = SceneScan()
        scan.source = name
        scan.packages.append(PackageInfo(name: name, version: archive.version, entryCount: archive.entries.count, payloadBytes: archive.payloadSize))
        let source = PackageSource(archive: archive, issues: &scan.issues)
        scan.run(sources: [source], assets: assetsRoot.map { LazyDirectorySource(root: $0) }, sceneName: "scene.json")
        return scan
    }

    // MARK: Sources

    /// A set of files addressed by relative path, compared without regard to case.
    fileprivate protocol FileSource {
        /// Every file with its size; empty for a source that cannot be listed cheaply.
        var files: [(name: String, size: Int)] { get }
        func read(_ name: String, limit: Int) -> Data?
        func contains(_ name: String) -> Bool
    }

    fileprivate static func key(_ name: String) -> String {
        PKGArchive.normalized(name).lowercased()
    }

    fileprivate struct PackageSource: FileSource {
        let archive: PKGArchive
        let files: [(name: String, size: Int)]

        init(archive: PKGArchive, issues: inout [String]) {
            self.archive = archive
            var list: [(name: String, size: Int)] = []
            var outside = 0
            for entry in archive.entries {
                if entry.isInsideFile { list.append((entry.name, entry.length)) } else { outside += 1 }
            }
            if outside > 0 { issues.append("\(outside) package entries lie outside the file and were left out") }
            files = list
        }

        func read(_ name: String, limit: Int) -> Data? {
            guard let entry = archive.entry(named: name), entry.isInsideFile, entry.length <= limit else { return nil }
            return try? archive.data(for: entry)
        }

        func contains(_ name: String) -> Bool { archive.entry(named: name)?.isInsideFile ?? false }
    }

    /// A folder that is listed once. Packages are left to `PackageSource`. A symbolic link to a file
    /// inside the folder is listed under the name of the link, as `WallpaperItem` resolves it; linked
    /// folders are not walked, and links that lead out of the folder are left out.
    fileprivate struct DirectorySource: FileSource {
        let root: URL
        let files: [(name: String, size: Int)]
        private let index: [String: String]

        init(root: URL, issues: inout [String]) throws {
            self.root = root
            var list: [(name: String, size: Int)] = []
            var index: [String: String] = [:]
            let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
            // The real path is listed: a folder reached through a link is still walked, and /var and
            // /private/var cannot disagree when names are made relative.
            let base = SafePath.canonicalPath(root)
            let prefix = base.hasSuffix("/") ? base : base + "/"
            guard let walker = FileManager.default.enumerator(at: URL(fileURLWithPath: base, isDirectory: true),
                                                              includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else {
                throw WEKitError.io("cannot list \(root.path)")
            }
            for case let url as URL in walker {
                guard let values = try? url.resourceValues(forKeys: Set(keys)) else { continue }
                let full: String
                var size = values.fileSize ?? 0
                if values.isSymbolicLink == true {
                    // The enumerator does not walk into a linked folder by itself. (Asking it to skip
                    // the descendants of a link that is a file made it drop the rest of the folder.)
                    var target = stat()
                    guard SafePath.canonicalPath(url).hasPrefix(prefix), stat(url.path, &target) == 0,
                          target.st_mode & S_IFMT == S_IFREG else { continue }
                    // The name is where the link lies; the size is that of the file it leads to.
                    full = (SafePath.canonicalPath(url.deletingLastPathComponent()) as NSString).appendingPathComponent(url.lastPathComponent)
                    size = Int(target.st_size)
                } else {
                    guard values.isRegularFile == true else { continue }
                    full = SafePath.canonicalPath(url)
                }
                guard full.hasPrefix(prefix) else { continue }
                let name = String(full.dropFirst(prefix.count))
                if WallpaperItem.packageNames.contains(name.lowercased()) { continue }
                if list.count >= SceneScan.maximumLooseFiles {
                    issues.append("the folder has more than \(SceneScan.maximumLooseFiles) files; the rest was not listed")
                    break
                }
                list.append((name, size))
                index[SceneScan.key(name)] = name
            }
            files = list
            self.index = index
        }

        func read(_ name: String, limit: Int) -> Data? {
            guard let actual = index[SceneScan.key(name)] else { return nil }
            let resolved = SafePath.resolve(actual, in: root)
            guard let url = resolved.url else { return nil }
            return try? readFile(url, mapped: true, maxBytes: limit)
        }

        func contains(_ name: String) -> Bool { index[SceneScan.key(name)] != nil }
    }

    /// A large folder (the shared assets tree) that is not listed; files are looked up one by one.
    fileprivate struct LazyDirectorySource: FileSource {
        let root: URL
        var files: [(name: String, size: Int)] { [] }

        private func url(_ name: String) -> URL? {
            let resolved = SafePath.resolve(name, in: root)
            guard let url = resolved.url else { return nil }
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), !isDir.boolValue else { return nil }
            return url
        }

        func read(_ name: String, limit: Int) -> Data? {
            guard let url = url(name) else { return nil }
            return try? readFile(url, mapped: true, maxBytes: limit)
        }

        func contains(_ name: String) -> Bool { url(name) != nil }
    }

    // MARK: The scan

    private static func entryKind(_ name: String) -> String {
        let lower = name.lowercased()
        guard let dot = lower.lastIndex(of: "."), !lower[dot...].contains("/") else { return "other" }
        switch lower[lower.index(after: dot)...] {
        case "json": return "json"
        case "tex": return "texture"
        case "frag", "vert", "h", "glsl": return "shader"
        case "mdl": return "model"
        case "mp3", "ogg", "wav", "flac", "m4a", "aac", "opus", "wma": return "audio"
        case "mp4", "webm", "mov", "m4v", "mkv", "avi", "wmv", "ogv": return "video"
        case "ttf", "otf", "ttc": return "font"
        case "png", "jpg", "jpeg", "gif", "bmp", "tga", "webp", "tif", "tiff": return "image"
        default: return "other"
        }
    }

    private mutating func run(sources: [FileSource], assets: FileSource?, sceneName: String) {
        func readLocal(_ name: String, limit: Int) -> Data? {
            for source in sources {
                if let data = source.read(name, limit: limit) { return data }
            }
            return nil
        }
        func isLocal(_ name: String) -> Bool { sources.contains { $0.contains(name) } }

        // 1. What the item holds.
        var seen: Set<String> = []
        var allFiles: [(name: String, size: Int)] = []
        for source in sources {
            for file in source.files where seen.insert(SceneScan.key(file.name)).inserted {
                allFiles.append(file)
            }
        }
        entryCount = allFiles.count
        for file in allFiles {
            let kind = SceneScan.entryKind(file.name)
            entriesByKind[kind, default: KindCount()].count += 1
            entriesByKind[kind, default: KindCount()].bytes += file.size
        }

        // 2. Textures: the container tables only, no pixels.
        for file in allFiles where SceneScan.entryKind(file.name) == "texture" {
            textures.count += 1
            guard let data = readLocal(file.name, limit: Int.max) else {
                textures.failures[file.name] = "could not be read"
                continue
            }
            do {
                let texture = try TEXImage(data: data)
                textures.containerVersions[String(format: "TEXB%04d", texture.bodyVersion), default: 0] += 1
                textures.formats[texture.format.displayName, default: 0] += 1
                if texture.isSprite { textures.sprites += 1 }
                if let extra = texture.texb4Extra, extra != 0 { textures.nonZeroTEXB4 += 1 }
                switch try texture.payloadWithoutExpanding() {
                case .video: textures.videos += 1
                case .imageFile: textures.embeddedImages += 1
                case .pixels, nil: break
                }
            } catch let error as WEKitError {
                textures.failures[file.name] = error.description
            } catch {
                textures.failures[file.name] = "unexpected error"
            }
        }

        // 3. Models: the stamps only.
        var puppetNames: Set<String> = []
        var modelStamps: [(name: String, stamps: MDLStamps)] = []
        for file in allFiles where SceneScan.entryKind(file.name) == "model" {
            guard let data = readLocal(file.name, limit: 512 * 1024 * 1024) else { continue }
            modelStamps.append((file.name, MDLStamps(data: data)))
        }

        // 4. The scene description and every JSON file it leads to.
        var shaderNames: [String: String] = [:]
        var materialSet: Set<String> = []
        var particleSet: Set<String> = []
        var soundSet: Set<String> = []
        var fontSet: Set<String> = []
        var renderTargetSet: Set<String> = []
        var unresolved: Set<String> = []
        var visited: Set<String> = []
        var queue: [String] = []

        func enqueue(_ reference: String) {
            let key = SceneScan.key(reference)
            guard !key.isEmpty, visited.count < SceneScan.maximumFollowedFiles, visited.insert(key).inserted else { return }
            queue.append(reference)
        }

        // Findings are kept in the order they are met; the set makes the duplicate test cheap, and
        // the count per file keeps a crafted file from filling the report.
        var audioSeen: Set<AudioEvidence> = []
        var audioPerFile: [String: Int] = [:]
        func noteAudio(_ kind: AudioEvidence.Kind, _ file: String, _ detail: String) {
            let evidence = AudioEvidence(kind: kind, file: file, detail: detail)
            guard !audioSeen.contains(evidence) else { return }
            let count = audioPerFile[file, default: 0]
            if count == SceneScan.maximumAudioEvidencePerFile {
                issues.append("\(file): more than \(SceneScan.maximumAudioEvidencePerFile) audio response findings; the rest was left out")
            }
            audioPerFile[file] = count + 1
            guard count < SceneScan.maximumAudioEvidencePerFile else { return }
            audioSeen.insert(evidence)
            audioEvidence.append(evidence)
        }

        func visitObject(_ object: JSONObject, file: String) {
            if object["script"]?.stringValue != nil {
                scriptCount += 1
                if let text = object["script"]?.stringValue, text.contains("registerAudioBuffers") {
                    noteAudio(.script, file, "registerAudioBuffers")
                }
            }
            if let user = object["user"], !user.isNull, object["value"] != nil || user.stringValue != nil || user.objectValue != nil {
                userBindingCount += 1
            }
            if let mode = object["audioprocessingmode"], (mode.looseDouble ?? 0) != 0 {
                noteAudio(.audioProcessingMode, file, "audioprocessingmode \(mode.looseString ?? "set")")
            }
        }

        /// `key` is the key a string sits under; `container` is the key under which the object that
        /// holds it was found.
        func visitString(_ text: String, key: String, container: String?) {
            let lower = text.lowercased()
            switch key {
            case "shader":
                if !text.isEmpty { shaderNames[lower] = text }
            case "material":
                if lower.hasSuffix(".json") {
                    materialSet.insert(text)
                    enqueue(text)
                }
            case "image", "model", "particle", "file":
                // "file" names an effect; like the others it is followed only when it is JSON.
                if lower.hasSuffix(".json") {
                    if key == "particle" { particleSet.insert(text) }
                    enqueue(text)
                }
            case "name":
                // A child particle system: {"children": [{"name": "particles/x.json"}]}. Names
                // elsewhere are labels, even when they end in ".json".
                if container == "children", lower.hasSuffix(".json") { enqueue(text) }
            case "puppet":
                puppetNames.insert(SceneScan.key(text))
            case "font":
                if !text.isEmpty { fontSet.insert(text) }
            case "sound":
                if !text.isEmpty { soundSet.insert(text) }
            case "textures", "usertextures":
                if text.hasPrefix("_rt_") || text.hasPrefix("_alias_") { renderTargetSet.insert(text) }
            case "dependencies":
                if lower.hasSuffix(".json") { enqueue(text) }
            default:
                break
            }
        }

        /// Visits every object and every string of a document, parents before children and in file
        /// order. The work list is explicit: the depth of the document comes from an untrusted file
        /// and must not become the depth of the call stack (a scan may run on a thread with a small
        /// stack). Arrays pass the key and the container of their place on to their items.
        func walk(_ root: JSONValue, file: String) {
            struct Pending {
                let value: JSONValue
                let key: String?
                let container: String?
            }
            func push(_ value: JSONValue, key: String?, container: String?, onto stack: inout [Pending]) {
                switch value {
                case .object, .array: stack.append(Pending(value: value, key: key, container: container))
                case .string: if key != nil { stack.append(Pending(value: value, key: key, container: container)) }
                default: break
                }
            }
            var stack: [Pending] = []
            push(root, key: nil, container: nil, onto: &stack)
            while let next = stack.popLast() {
                switch next.value {
                case .object(let object):
                    visitObject(object, file: file)
                    // Pushed in reverse so that the first member is taken up first.
                    for pair in object.pairs.reversed() {
                        push(pair.value, key: pair.key, container: next.key, onto: &stack)
                    }
                case .array(let items):
                    for item in items.reversed() {
                        push(item, key: next.key, container: next.container, onto: &stack)
                    }
                case .string(let text):
                    if let key = next.key { visitString(text, key: key, container: next.container) }
                default:
                    break
                }
            }
        }

        var sceneJSON: JSONValue?
        if let data = readLocal(sceneName, limit: SceneScan.maximumJSONBytes) {
            do {
                sceneJSON = try JSONValue.parse(data)
                sceneFile = sceneName
                visited.insert(SceneScan.key(sceneName))
            } catch let error as WEKitError {
                issues.append("\(sceneName): \(error.description)")
            } catch {
                issues.append("\(sceneName): unexpected error")
            }
        } else if projectKind == nil || projectKind == .scene {
            issues.append("no scene description (\(sceneName)) was found")
        }

        if let sceneJSON {
            sceneVersion = sceneJSON["version"].intValue.flatMap { Int(exactly: $0) }
            if let objects = sceneJSON["objects"].arrayValue {
                objectCount = objects.count
                for object in objects {
                    objectKinds[SceneScan.objectKind(object), default: 0] += 1
                    if let attached = object["effects"].arrayValue {
                        for effect in attached {
                            if let file = effect["file"].stringValue, !file.isEmpty { effects[file, default: 0] += 1 }
                        }
                    }
                }
            } else {
                issues.append("\(sceneName) has no \"objects\" array")
            }
            walk(sceneJSON, file: sceneName)
        }

        var nextInQueue = 0
        while nextInQueue < queue.count {
            let reference = queue[nextInQueue]
            nextInQueue += 1
            let data: Data
            if let local = readLocal(reference, limit: SceneScan.maximumJSONBytes) {
                data = local
            } else if let shared = assets?.read(reference, limit: SceneScan.maximumJSONBytes) {
                data = shared
            } else {
                unresolved.insert(reference)
                continue
            }
            do {
                walk(try JSONValue.parse(data), file: reference)
            } catch let error as WEKitError {
                issues.append("\(reference): \(error.description)")
            } catch {
                issues.append("\(reference): unexpected error")
            }
        }

        // 5. Shader sources: every one the item carries, plus the referenced ones the assets root has.
        func inspectShader(_ data: Data, file: String) {
            // One more than is kept, so that the note about the limit still appears.
            for uniform in SceneScan.audioUniforms(in: data, limit: SceneScan.maximumAudioEvidencePerFile + 1) {
                noteAudio(.shaderUniform, file, uniform)
            }
        }

        for file in allFiles where SceneScan.entryKind(file.name) == "shader" {
            if let data = readLocal(file.name, limit: SceneScan.maximumTextBytes) { inspectShader(data, file: file.name) }
        }
        var uses: [ShaderUse] = []
        for (_, name) in shaderNames.sorted(by: { $0.key < $1.key }) {
            let candidates = ["shaders/\(name).frag", "shaders/\(name).vert"]
            let local = candidates.contains { isLocal($0) }
            var inspected = local
            if !local, let assets {
                for candidate in candidates {
                    if let data = assets.read(candidate, limit: SceneScan.maximumTextBytes) {
                        inspectShader(data, file: candidate)
                        inspected = true
                    }
                }
            }
            if !inspected { uninspectedShaderCount += 1 }
            uses.append(ShaderUse(name: name, isInItem: local, wasInspected: inspected))
        }
        shaders = uses

        materials = materialSet.sorted()
        particleFiles = particleSet.sorted()
        soundFiles = soundSet.sorted()
        fonts = fontSet.sorted()
        renderTargets = renderTargetSet.sorted()
        unresolvedReferences = unresolved.sorted()
        modelFiles = modelStamps
            .map { ModelFile(name: $0.name, stamps: $0.stamps, isPuppet: puppetNames.contains(SceneScan.key($0.name))) }
            .sorted { $0.name < $1.name }
    }

    /// The different `g_AudioSpectrum...` names in a shader source: the first `limit` of them in the
    /// order of the text, then sorted. The bytes are searched once from start to end.
    static func audioUniforms(in data: Data, limit: Int) -> [String] {
        let pattern = Array("g_AudioSpectrum".utf8)
        var found: Set<String> = []
        data.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) in
            guard let base = buffer.baseAddress else { return }
            let count = buffer.count
            var at = 0
            while found.count < limit, count - at >= pattern.count,
                  let hit = memmem(base + at, count - at, pattern, pattern.count) {
                let start = base.distance(to: UnsafeRawPointer(hit))
                var end = start + pattern.count
                while end < count {
                    let byte = buffer[end]
                    let isLetter = (byte >= 0x41 && byte <= 0x5A) || (byte >= 0x61 && byte <= 0x7A)
                    guard isLetter || (byte >= 0x30 && byte <= 0x39) else { break }
                    end += 1
                }
                found.insert(String(decoding: UnsafeRawBufferPointer(rebasing: buffer[start..<end]), as: UTF8.self))
                at = end
            }
        }
        return found.sorted()
    }

    /// The kind of a scene object, told by which key it carries (the order of the checks matters for
    /// objects that carry several).
    static func objectKind(_ object: JSONValue) -> String {
        guard object.objectValue != nil else { return "invalid" }
        for key in ["image", "shape", "particle", "sound", "light", "text", "model", "camera"] where !object[key].isNull {
            return key
        }
        return "group"
    }
}
