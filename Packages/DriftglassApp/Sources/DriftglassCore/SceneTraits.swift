import Foundation
import WEKit

/// What the settings panel needs to know of a scene's own description, read with WEKit: whether
/// it offers «Параллакс мыши» (increment 6, option `parallax`).
///
/// Wallpaper Engine lists mouse parallax only for a scene whose camera follows the pointer: its
/// `general.cameraparallax` is on and its `general.cameraparallaxmouseinfluence` is not 0 (both as
/// measured by the authors of the WallpaperMachine engine, `docs/features/wallpaper-properties.md`,
/// section "Wallpaper Engine options"; the code here is written anew). A value may be a plain
/// boolean or number, a string, or an object that carries it as `value` (a property binding). A
/// scene that cannot be read offers no switch. Of the seventeen real scenes on this Mac none
/// turns it on (eight declare it off, nine do not declare it).
public struct SceneTraits: Sendable, Equatable {
    public var offersParallax: Bool

    public init(offersParallax: Bool) {
        self.offersParallax = offersParallax
    }

    /// The largest scene description read (WEKit's own limit for a JSON document).
    static let maximumSceneBytes = JSONValue.maximumDocumentBytes

    /// Reads the traits of the scene in `folder`; nil for anything that is not a scene or whose
    /// description cannot be read.
    public static func read(folder: URL) -> SceneTraits? {
        guard let item = try? WallpaperItem.load(folder: folder), item.kind == .scene else { return nil }
        let data: Data?
        switch item.payload {
        case .looseScene(let url):
            data = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int).flatMap { size in
                size <= maximumSceneBytes ? try? Data(contentsOf: url) : nil
            }
        case .scenePackage(let url, let sceneFile):
            guard let archive = try? PKGArchive(url: url), let entry = archive.entry(named: sceneFile), entry.length <= maximumSceneBytes else { return nil }
            data = try? archive.data(for: entry)
        default:
            return nil
        }
        guard let data else { return nil }
        return traits(sceneData: data)
    }

    /// The traits of a scene description as its bytes; nil when it is not JSON WEKit reads.
    public static func traits(sceneData: Data) -> SceneTraits? {
        (try? JSONValue.parse(sceneData)).map(traits(of:))
    }

    /// The traits of a parsed scene description.
    public static func traits(of scene: JSONValue) -> SceneTraits {
        let general = scene["general"]
        func plain(_ value: JSONValue) -> JSONValue {
            if case .object = value, !value["value"].isNull { return value["value"] }
            return value
        }
        let on = plain(general["cameraparallax"]).looseBool ?? false
        let influence = plain(general["cameraparallaxmouseinfluence"]).looseDouble ?? 0
        return SceneTraits(offersParallax: on && influence.isFinite && influence != 0)
    }
}
