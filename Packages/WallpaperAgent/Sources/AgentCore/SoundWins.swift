import Foundation
import WEKit

// 1.1.0, contract rule 3 (docs/02-architecture.md, "Increment 12 contract"): «Sound wins over a
// covered desktop». A wallpaper that plays sound keeps playing its sound when another window
// covers it or is full screen; only the picture may pause. The playback rules carry it with the
// action `pause-picture` (`RuleAction.pausePicture`, `PlaybackRules.outcome`); this file holds
// what the agent needs besides: whether a scene has sound at all, and how far a scene is slowed
// down while only its picture is held.

/// What "holding only the picture" does for each kind of wallpaper (`WallpaperRenderer
/// .setPictureHeld`). Chosen so that the sound goes on without a gap:
/// - a scene: its host plays on (the engine's own pause silences the scene's sound as well, and
///   the scene-host protocol has no request that stops the drawing alone), drawing at
///   `sceneFrameRate` frames a second at most when its host takes a new frame rate while it runs
///   (`HostTake.fps`: nothing is loaded again); its own rate comes back when the picture is free;
/// - a video: plays on as it is. The decoder is hardware, the window server does not composite a
///   covered window, and anything else (disabling the video track, hiding the layer) risks a
///   gap in the sound or a black frame when the desktop comes back;
/// - a web page: plays on as it is; WebKit itself stops `requestAnimationFrame` and slows timers
///   for a window that is covered (NOTES.md, increment 3), while its media and Web Audio go on.
/// 1.1.1 touch-up (the owner's question about WindowServer, 2026-12-11): a scene is drawn at most
/// as often as the screen shows a picture. His MacBook Air M3 shows 60 a second; with the limit
/// at 120 the host drew twice as many frames as were ever seen, and WindowServer took each.
public enum SceneFrameRate {
    /// The option `fps` (or the rule's default), no higher than the screen's own rate.
    public static func effective(option: Int, displayMaximum: Int?) -> Int {
        guard let displayMaximum, displayMaximum > 0 else { return option }
        return min(option, displayMaximum)
    }
}

public enum PictureHold {
    /// The most frames a second a scene is drawn at while only its picture is held.
    public static let sceneFrameRate = 10

    /// The frame rate a scene host is asked for: `wanted`, or at most `sceneFrameRate` while the
    /// picture is held and the host can change the rate while the scene runs.
    public static func sceneFrameRate(wanted: Double, held: Bool, hostTakesFrameRate: Bool) -> Double {
        guard held, hostTakesFrameRate else { return wanted }
        return min(wanted, Double(sceneFrameRate))
    }
}

/// Whether what is shown has sound of its own that can be heard, apart from its switch and the
/// rules (`DisplaySession.playsSound` adds those): nothing is heard at a volume of 0, whatever
/// the kind (review of 1.1.0: a silent scene or page is held as with `pause`); a video needs an
/// audio track, a scene a sound layer (`SceneSound`; nil, a description that could not be read,
/// counts as one), a web page may always play sound (that cannot be known before it does), a
/// picture never does.
public enum WallpaperSound {
    public static func audible(kind: ItemKind, audioTrack: Bool = false, declaresSound: Bool? = nil, volume: Double) -> Bool {
        guard volume > 0 else { return false }
        switch kind {
        case .video: return audioTrack
        case .scene: return declaresSound ?? true
        case .web: return true
        case .image: return false
        }
    }
}

/// Whether a scene has sound of its own: an object of its scene description carries `sound`
/// (Wallpaper Engine's sound layer). Read from the loose scene file, or from the entry of the
/// package, once when the wallpaper is set; nothing else of the scene is read.
public enum SceneSound {
    /// The most bytes of a scene description that are read for this.
    public static let maximumBytes = 32 * 1024 * 1024

    /// True when an object carries `sound`, false when none does, nil when the scene
    /// description cannot be read (the agent then counts the scene as one that may sound).
    ///
    /// `payload` is the item's payload (`ResolvedItem.payload`): the package (`.pkg`) or the
    /// loose scene file. `sceneFile` is the entry of the package that holds the description
    /// (the project's `file`, or `scene.json`); a loose file of that name in the folder of the
    /// package wins, as the engines resolve it.
    public static func declares(payload: URL, sceneFile: String? = nil) -> Bool? {
        guard let data = description(payload: payload, sceneFile: sceneFile) else { return nil }
        return declares(sceneDescription: data)
    }

    /// The same for the bytes of a scene description.
    public static func declares(sceneDescription data: Data) -> Bool? {
        guard data.count <= maximumBytes, let scene = try? JSONValue.parse(data) else { return nil }
        guard let objects = scene["objects"].arrayValue else { return false }
        return objects.contains { !$0["sound"].isNull }
    }

    private static func description(payload: URL, sceneFile: String?) -> Data? {
        let name = (sceneFile?.isEmpty == false ? sceneFile : nil) ?? "scene.json"
        if payload.pathExtension.lowercased() == "pkg" {
            let folder = payload.deletingLastPathComponent()
            if let loose = SafePath.resolve(name, in: folder).url, let data = read(loose) { return data }
            guard let archive = try? PKGArchive(url: payload), let entry = archive.entry(named: name),
                  entry.length <= maximumBytes, let data = try? archive.data(for: entry) else { return nil }
            return Data(data)
        }
        return read(payload)
    }

    private static func read(_ url: URL) -> Data? {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), values.isRegularFile == true,
              (values.fileSize ?? 0) <= maximumBytes else { return nil }
        return try? Data(contentsOf: url, options: [.mappedIfSafe])
    }
}
