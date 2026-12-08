import AgentCore
import SceneHostKit


/// How the quality settings travel to a scene host (capability `quality`, round 2 of 1.0.0).
///
/// The contract writes `quality` in `load` and a request `setQuality`. The message types of
/// `SceneHostKit` (`LoadParameters`, `HostRequest`) are not this package's to change and have
/// no place for either, so the agent carries the settings in the one open part of a `load`: its
/// `properties`, under a name no project can declare (`propertyName`). A host that lists
/// `quality` in `hello.takes` takes that entry out before the engine sees the properties; the
/// wm host also reads the contract's own two shapes from the line (Packages/SceneHostWM/README.md,
/// "Quality"). The agent sends the entry to no other host.
public enum SceneQualityCarrier {
    /// The name a host lists in `hello.takes`.
    public static let take = "quality"
    /// The entry of `properties`. `$` is no part of a property name Wallpaper Engine's editor writes.
    public static let propertyName = "$driftglass.quality"

    public static func value(_ quality: SceneQualitySettings) -> JSONValue {
        .object(["msaa": .string(quality.msaa.rawValue), "postprocessing": .string(quality.postprocessing.rawValue),
                 "shadows": .string(quality.shadows.rawValue), "volumetrics": .string(quality.volumetrics.rawValue),
                 "reflection": .bool(quality.reflection)])
    }
}
