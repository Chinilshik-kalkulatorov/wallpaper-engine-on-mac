import Foundation

// Capability `quality` (docs/02-architecture.md, "Increment 11 contract", round 2): what a scene
// renderer says about the settings `msaa`, `postprocessing`, `shadows`, `volumetrics` and
// `reflection` for the scene that shows (`renderer.scene.quality`). The settings themselves are
// rules (`AgentRules`, `SceneQualitySettings`).

/// What the engine reports it really draws the loaded scene with. The wm engine answers after a
/// load: multisampling only for a scene with 3D models, shadows only where the scene has lights
/// that cast them, volumetrics only where it has volumetric lights.
public struct SceneQualityInForce: Codable, Equatable, Sendable {
    /// Samples per pixel: 0 (none), 2, 4 or 8.
    public var msaa: Int
    public var postprocessing: String
    public var shadows: String
    public var volumetrics: String
    public var reflection: Bool

    public init(msaa: Int, postprocessing: String, shadows: String, volumetrics: String, reflection: Bool) {
        self.msaa = msaa
        self.postprocessing = postprocessing
        self.shadows = shadows
        self.volumetrics = volumetrics
        self.reflection = reflection
    }

    /// The names whose value in force is not the one that was asked for: accepted by the host
    /// and without effect on this scene (it has nothing the setting could change), or lowered by
    /// the engine.
    public func differences(from asked: SceneQualitySettings) -> [String] {
        var names: [String] = []
        if msaa != asked.msaa.samples { names.append("msaa") }
        if postprocessing != asked.postprocessing.rawValue { names.append("postprocessing") }
        if shadows != asked.shadows.rawValue { names.append("shadows") }
        if volumetrics != asked.volumetrics.rawValue { names.append("volumetrics") }
        if reflection != asked.reflection { names.append("reflection") }
        return names
    }
}

/// `renderer.scene.quality`.
public struct SceneQualityStatus: Codable, Equatable, Sendable {
    /// `host`: the scene host takes the settings (it lists `quality` in `hello.takes`) and was
    /// given them with the load. `none`: this host has no quality settings (the mirage host);
    /// the rules are accepted and change nothing for this scene.
    public var support: String
    /// What the host was given. Absent with `none`.
    public var asked: SceneQualitySettings?
    /// What the engine says it draws this scene with. Absent with `none`, and when the host did
    /// not say.
    public var inForce: SceneQualityInForce?
    /// The settings that are accepted and not in force as asked for this scene: every name with
    /// `none`; with `host`, the names `inForce` differs in (or every name when the host did not
    /// say what is in force).
    public var withoutEffect: [String]
    /// The rule `textureResolution` as it is in force: the share of the pixels the scene is
    /// drawn with (the rule `sceneScale` times 1 or 0.5). Textures are not reduced.
    public var sceneScale: Double

    public init(support: String, asked: SceneQualitySettings?, inForce: SceneQualityInForce?, withoutEffect: [String], sceneScale: Double) {
        self.support = support
        self.asked = asked
        self.inForce = inForce
        self.withoutEffect = withoutEffect
        self.sceneScale = sceneScale
    }

    public static let supportHost = "host"
    public static let supportNone = "none"

    /// The line a host that takes `quality` puts into the diagnostics of a load: this mark and
    /// a JSON object `{"msaa":0,"postprocessing":"enabled","shadows":"disabled",
    /// "volumetrics":"disabled","reflection":true}`.
    public static let diagnosticMark = "quality in force: "

    /// Reads the host's line out of the diagnostics of a load, or nil when there is none.
    public static func inForce(diagnostics: [String]) -> SceneQualityInForce? {
        for line in diagnostics.reversed() where line.hasPrefix(diagnosticMark) {
            let text = String(line.dropFirst(diagnosticMark.count))
            if let parsed = try? JSONDecoder().decode(SceneQualityInForce.self, from: Data(text.utf8)) { return parsed }
        }
        return nil
    }

    /// The status for a scene. `takes`: the host lists `quality`; `asked`: what the load carried.
    public static func make(takes: Bool, asked: SceneQualitySettings?, diagnostics: [String], sceneScale: Double) -> SceneQualityStatus {
        guard takes, let asked else {
            return SceneQualityStatus(support: supportNone, asked: nil, inForce: nil, withoutEffect: SceneQualitySettings.names,
                                      sceneScale: sceneScale)
        }
        let inForce = inForce(diagnostics: diagnostics)
        return SceneQualityStatus(support: supportHost, asked: asked, inForce: inForce,
                                  withoutEffect: inForce?.differences(from: asked) ?? SceneQualitySettings.names, sceneScale: sceneScale)
    }
}
