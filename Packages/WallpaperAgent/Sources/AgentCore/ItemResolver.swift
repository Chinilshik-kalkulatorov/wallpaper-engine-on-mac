import Foundation
import WEKit

/// The kinds of wallpaper the agent can show.
public enum ItemKind: String, Equatable, Sendable {
    case video
    case web
    /// A scene, rendered by a scene-host process (`SceneEngines`).
    case scene
    /// Round 3 of 1.0.0 (capability `image`): a single picture file (png, jpg, heic, gif),
    /// Wallpaper Engine's «Открыть фоновое изображение». A gif plays its frames.
    case image

    /// The file name extensions of the still-picture kind (compared without regard to case).
    public static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "heic", "heif", "gif"]

    /// The kind of a bare file: a picture by its extension, a video otherwise.
    public static func ofBareFile(_ url: URL) -> ItemKind {
        imageExtensions.contains(url.pathExtension.lowercased()) ? .image : .video
    }
}

/// A preset that was resolved to the item it is built on.
public struct ResolvedPreset: Equatable, Sendable {
    /// The Workshop id of the base item.
    public let dependency: String
    /// The folder of the preset itself.
    public let folder: URL
    /// The folder of the base item, where it was found.
    public let base: URL
    /// The property values of the preset, in file order.
    public let values: [Project.PresetValue]
}

/// A wallpaper the agent can show: where it came from, what kind it is, and what to open.
public struct ResolvedItem: Equatable, Sendable {
    /// The path that was asked for (item folder, its project.json, or a media file), standardized.
    public let source: URL
    public let kind: ItemKind
    /// The folder of the item that is shown (of the base item, for a preset). Nil for a bare media file.
    public let folder: URL?
    /// What to open: the media file of a video, the entry page of a web wallpaper, the package
    /// (or the loose scene file) of a scene. A scene host is given the item folder, not this file.
    public let payload: URL
    public let title: String
    /// True when the path was an item folder with a `project.json`.
    public let fromProject: Bool
    /// The preview picture named by the project, when it exists inside the item folder.
    public let preview: URL?
    /// The project of the item that is shown (of the base item, for a preset). Nil for a bare media file.
    public let project: Project?
    public let preset: ResolvedPreset?
    /// What WEKit had to skip or assume while reading the item.
    public let issues: [String]

    /// The media file to play (video) or the entry page (web).
    public var media: URL { payload }

    /// The user properties the item declares, in its own order.
    public var properties: [UserProperty] { project?.properties ?? [] }

    public init(source: URL, kind: ItemKind, folder: URL?, payload: URL, title: String, fromProject: Bool,
                preview: URL? = nil, project: Project? = nil, preset: ResolvedPreset? = nil, issues: [String] = []) {
        self.source = source
        self.kind = kind
        self.folder = folder
        self.payload = payload
        self.title = title
        self.fromProject = fromProject
        self.preview = preview
        self.project = project
        self.preset = preset
        self.issues = issues
    }
}

public enum ItemError: Error, Equatable, Sendable, CustomStringConvertible {
    case notAbsolute(String)
    case notFound(String)
    case notARegularFile(String)
    case projectMissing(String)
    case projectUnreadable(String)
    case projectInvalid(String)
    case unsupportedType(String)
    case missingFileField
    case mediaOutsideItem(String)
    case mediaMissing(String)
    /// A preset that names no base item.
    case presetWithoutDependency
    /// The base item of a preset is not where the agent looks for it.
    case presetBaseMissing(dependency: String, searched: [String])
    /// The base item of a preset is itself a preset.
    case presetOfPreset(String)
    /// A scene item without a package and without a scene file; the text is WEKit's reason.
    case sceneMissing(String)

    /// The code a failed reply carries for this error.
    public var code: ErrorCode {
        switch self {
        case .notAbsolute: return .badRequest
        case .notFound, .mediaMissing, .presetBaseMissing, .sceneMissing: return .notFound
        case .notARegularFile: return .unsupportedMedia
        case .projectMissing, .projectUnreadable, .projectInvalid, .missingFileField, .mediaOutsideItem,
             .presetWithoutDependency: return .invalidItem
        case .unsupportedType, .presetOfPreset: return .unsupportedKind
        }
    }

    public var failure: Failure { Failure(code, description) }

    public var description: String {
        switch self {
        case .notAbsolute(let path):
            return "path is not absolute: \(path)"
        case .notFound(let path):
            return "no such file or folder: \(path)"
        case .notARegularFile(let path):
            return "not a regular file: \(path)"
        case .projectMissing(let folder):
            return "folder has no project.json, so it is not a wallpaper item: \(folder)"
        case .projectUnreadable(let reason):
            return "project.json cannot be read: \(reason)"
        case .projectInvalid(let reason):
            return "project.json is not usable: \(reason)"
        case .unsupportedType(let type):
            return "wallpaper type \"\(type)\" is not supported by the agent (video, web and scene are)"
        case .missingFileField:
            return "project.json names no \"file\" to show"
        case .mediaOutsideItem(let file):
            return "project.json points outside the item folder: \(file)"
        case .mediaMissing(let path):
            return "the file named by project.json does not exist: \(path)"
        case .presetWithoutDependency:
            return "the item is a preset, but its project.json names no \"dependency\" (the item it is built on)"
        case .presetBaseMissing(let dependency, let searched):
            return "the item is a preset of Workshop item \(dependency), which was not found (looked for "
                + searched.joined(separator: ", ") + ")"
        case .presetOfPreset(let dependency):
            return "the item is a preset of Workshop item \(dependency), which is itself a preset"
        case .sceneMissing(let reason):
            return "the scene item has nothing to show: \(reason)"
        }
    }
}

/// Resolves the path of a `set` request through WEKit: kind, payload, title, preview, user
/// properties, and for a preset the item it depends on.
public enum ItemResolver {
    /// Resolves a media file, an item folder, or the `project.json` inside an item folder.
    ///
    /// `libraryItems` is the folder that holds imported items by their key
    /// (`<run-time directory>/library/items`). The base item of a preset is looked for next to the
    /// preset (the layout of Steam's Workshop folder) and there.
    public static func resolve(path: String, libraryItems: URL? = nil,
                               fileManager: FileManager = .default) -> Result<ResolvedItem, ItemError> {
        guard path.hasPrefix("/") else { return .failure(.notAbsolute(path)) }
        let url = URL(fileURLWithPath: path).standardizedFileURL
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            return .failure(.notFound(url.path))
        }
        if isDirectory.boolValue {
            return resolveItemFolder(url, source: url, libraryItems: libraryItems, fileManager: fileManager)
        }
        if url.lastPathComponent.lowercased() == "project.json" {
            return resolveItemFolder(url.deletingLastPathComponent(), source: url, libraryItems: libraryItems,
                                     fileManager: fileManager)
        }
        // A bare media file is a video wallpaper whatever its name is: AVFoundation and ffmpeg
        // decide later whether it plays. (WEKit accepts only names with a video extension.)
        // Round 3 of 1.0.0: a picture file (png, jpg, jpeg, heic, heif, gif) is a still picture.
        guard isRegularFile(url) else { return .failure(.notARegularFile(url.path)) }
        let title = url.deletingPathExtension().lastPathComponent
        return .success(ResolvedItem(source: url, kind: ItemKind.ofBareFile(url), folder: nil, payload: url, title: title, fromProject: false))
    }

    private static func load(_ folder: URL, fileManager: FileManager) -> Result<WallpaperItem, ItemError> {
        guard fileManager.fileExists(atPath: folder.appendingPathComponent("project.json").path) else {
            return .failure(.projectMissing(folder.path))
        }
        do {
            return .success(try WallpaperItem.load(folder: folder))
        } catch let error as WEKitError {
            switch error {
            case .json:
                return .failure(.projectInvalid("not valid JSON"))
            case .io(let message):
                return .failure(.projectUnreadable(message))
            case .limitExceeded(let what):
                return .failure(.projectUnreadable(what))
            default:
                return .failure(.projectInvalid(error.description))
            }
        } catch {
            return .failure(.projectUnreadable(error.localizedDescription))
        }
    }

    private static func resolveItemFolder(_ folder: URL, source: URL, libraryItems: URL?,
                                          fileManager: FileManager) -> Result<ResolvedItem, ItemError> {
        let item: WallpaperItem
        switch load(folder, fileManager: fileManager) {
        case .success(let loaded): item = loaded
        case .failure(let error): return .failure(error)
        }

        guard item.kind == .preset else {
            return shown(item, folder: folder, source: source, title: nil, preset: nil, extraIssues: [])
        }

        // A preset shows the item it depends on, with the preset's property values.
        guard let dependency = item.project.dependency else { return .failure(.presetWithoutDependency) }
        // The id becomes a folder name, so it must be nothing but digits.
        guard !dependency.isEmpty, dependency.count <= 32, dependency.allSatisfy({ $0.isASCII && $0.isNumber }) else {
            return .failure(.projectInvalid("the \"dependency\" of the preset is not a Workshop id"))
        }
        var candidates = [folder.deletingLastPathComponent().appendingPathComponent(dependency, isDirectory: true)]
        if let libraryItems {
            candidates.append(libraryItems.appendingPathComponent(dependency, isDirectory: true))
        }
        guard let baseFolder = candidates.first(where: { candidate in
            fileManager.fileExists(atPath: candidate.appendingPathComponent("project.json").path)
        }) else {
            return .failure(.presetBaseMissing(dependency: dependency, searched: candidates.map(\.path)))
        }
        let base: WallpaperItem
        switch load(baseFolder, fileManager: fileManager) {
        case .success(let loaded): base = loaded
        case .failure(let error): return .failure(error)
        }
        guard base.kind != .preset else { return .failure(.presetOfPreset(dependency)) }
        let preset = ResolvedPreset(dependency: dependency, folder: folder, base: baseFolder, values: item.project.presetValues)
        return shown(base, folder: baseFolder, source: source, title: item.project.title, preset: preset,
                     extraIssues: item.issues.map { "preset: \($0)" })
    }

    /// Turns an item that WEKit has read into something the agent can show, or says why not.
    private static func shown(_ item: WallpaperItem, folder: URL, source: URL, title presetTitle: String?,
                              preset: ResolvedPreset?, extraIssues: [String]) -> Result<ResolvedItem, ItemError> {
        let kind: ItemKind
        let payload: URL
        switch item.payload {
        case .video(let url):
            kind = .video
            payload = url
        case .web(let url):
            kind = .web
            payload = url
        case .scenePackage(let url, _):
            kind = .scene
            payload = url
        case .looseScene(let url):
            kind = .scene
            payload = url
        case .application:
            return .failure(.unsupportedType("application"))
        case .preset:
            return .failure(.unsupportedType("preset"))
        case .missing(let reason):
            switch item.kind {
            case .scene: return .failure(.sceneMissing(reason))
            case .application: return .failure(.unsupportedType("application"))
            case .video, .web:
                // WEKit says in words why there is no payload; the agent keeps its three cases.
                guard let file = item.project.file else { return .failure(.missingFileField) }
                guard let url = SafePath.resolve(file, in: folder).url else { return .failure(.mediaOutsideItem(file)) }
                return .failure(.mediaMissing(url.path))
            case .preset:
                return .failure(.unsupportedType("preset"))
            case .unknown:
                let named = item.project.rawType.map { "unknown type \"\($0)\"" } ?? "no usable \"type\" field"
                return .failure(.projectInvalid("\(named) (\(reason))"))
            }
        }
        // A named pipe or a device would keep whoever opens it waiting forever.
        guard isRegularFile(payload) else { return .failure(.notARegularFile(payload.path)) }

        let ownTitle = item.project.title.flatMap { $0.isEmpty ? nil : $0 }
        let title = presetTitle.flatMap { $0.isEmpty ? nil : $0 } ?? ownTitle ?? folder.lastPathComponent
        return .success(ResolvedItem(source: source, kind: kind, folder: folder, payload: payload, title: title,
                                     fromProject: true, preview: item.previewURL, project: item.project,
                                     preset: preset, issues: item.issues + extraIssues))
    }

    /// True for a regular file, also when the path is a symbolic link to one (`stat` follows
    /// links; URL resource values describe the link itself).
    static func isRegularFile(_ url: URL) -> Bool {
        var info = stat()
        return stat(url.path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFREG
    }
}
