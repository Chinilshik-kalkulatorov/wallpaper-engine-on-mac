import Foundation
import SceneHostProtocol

/// Wallpaper Engine's scene quality settings as this host takes them (round 2 of 1.0.0,
/// docs/02-architecture.md, "Increment 11 contract": «SceneHostWM: `quality` in `load` and as
/// `setQuality`, announced in `hello.takes`»). No engine in this file: the wire shapes, the
/// engine's numbers and the line about what is in force.
///
/// On the wire the settings are one object:
///
///     {"msaa":"none|x2|x4|x8", "postprocessing":"disabled|enabled|ultra",
///      "shadows":"disabled|low|medium|high|ultra", "volumetrics":"disabled|low|medium|high|ultra",
///      "reflection":true|false}
///
/// A name that is absent keeps the engine's default (Wallpaper Engine's first-run preset
/// «Среднее»: no multisampling, post-processing enabled, shadows and volumetrics medium,
/// reflections on). The object arrives in one of three ways, all read by this type:
///
/// - the field `quality` of a `load` line (the contract's shape);
/// - a request `{"type":"setQuality","seq":n,"quality":{...}}` (the contract's shape);
/// - the entry `$driftglass.quality` of `properties` in `load` and in `setProperties`: the only
///   one of the three the message types of `SceneHostKit` can write today, and what the agent
///   sends. The entry never reaches the engine as a property.
public struct HostQuality: Equatable, Sendable {
    /// Samples per pixel: 0, 2, 4 or 8.
    public var msaa: Int32
    /// 0 off, 1 low, 2 medium, 3 high, 4 ultra (the engine's `owe_quality_level`).
    public var shadows: Int32
    public var volumetrics: Int32
    public var reflection: Bool
    /// 0 disabled, 2 enabled, 4 ultra (the engine's `owe_post_processing`).
    public var postProcessing: Int32

    public init(msaa: Int32 = 0, shadows: Int32 = 2, volumetrics: Int32 = 2, reflection: Bool = true, postProcessing: Int32 = 2) {
        self.msaa = msaa
        self.shadows = shadows
        self.volumetrics = volumetrics
        self.reflection = reflection
        self.postProcessing = postProcessing
    }

    /// What the host lists in `hello.takes`.
    public static let take = "quality"
    /// The request of the contract.
    public static let requestType = "setQuality"
    /// The entry of `properties` that carries the object (see above).
    public static let propertyName = "$driftglass.quality"
    /// The mark of the line in a load's diagnostics that says what is in force.
    public static let diagnosticMark = "quality in force: "

    static let msaaNames: [String: Int32] = ["none": 0, "x2": 2, "x4": 4, "x8": 8]
    static let levelNames = ["disabled", "low", "medium", "high", "ultra"]
    static let postNames: [String: Int32] = ["disabled": 0, "enabled": 2, "ultra": 4]

    public struct Refusal: Error, Equatable, CustomStringConvertible {
        public let description: String
    }

    /// Reads the object over `base` (the engine's defaults, or what the host holds). A value
    /// that is not one of the names above refuses the whole object, with the reason; a name the
    /// host does not know is refused too, so that nothing is accepted and then ignored.
    public static func parse(_ value: JSONValue, over base: HostQuality = HostQuality()) -> Result<HostQuality, Refusal> {
        guard let object = value.objectValue else { return .failure(Refusal(description: "\"quality\" must be an object")) }
        var quality = base
        for (name, entry) in object {
            switch name {
            case "msaa":
                guard let text = entry.stringValue, let samples = msaaNames[text] else {
                    return .failure(Refusal(description: "quality \"msaa\" takes none, x2, x4 or x8"))
                }
                quality.msaa = samples
            case "postprocessing":
                guard let text = entry.stringValue, let level = postNames[text] else {
                    return .failure(Refusal(description: "quality \"postprocessing\" takes disabled, enabled or ultra"))
                }
                quality.postProcessing = level
            case "shadows", "volumetrics":
                guard let text = entry.stringValue, let level = levelNames.firstIndex(of: text) else {
                    return .failure(Refusal(description: "quality \"\(name)\" takes disabled, low, medium, high or ultra"))
                }
                if name == "shadows" { quality.shadows = Int32(level) } else { quality.volumetrics = Int32(level) }
            case "reflection":
                guard let flag = entry.boolValue else {
                    return .failure(Refusal(description: "quality \"reflection\" takes true or false"))
                }
                quality.reflection = flag
            default:
                return .failure(Refusal(description: "unknown quality setting \"\(name)\" (known: msaa, postprocessing, shadows, volumetrics, reflection)"))
            }
        }
        return .success(quality)
    }

    /// The `quality` object of a request line (`load` or `setQuality`), when the line has one.
    /// Nil: the line carries none (or is no JSON object, which the protocol's own decoder says).
    public static func object(inLine line: String) -> JSONValue? {
        guard let parsed = JSONValue.parse(line), parsed.objectValue != nil else { return nil }
        let value = parsed["quality"]
        // (`nil` alone would be JSON's null here: the type takes the literal.)
        return value.isNull ? Optional<JSONValue>.none : .some(value)
    }

    /// The type and the sequence number of a request line, for a request the protocol's own
    /// decoder does not know (`setQuality`).
    public static func header(ofLine line: String) -> (type: String, seq: Int)? {
        guard let parsed = JSONValue.parse(line), let type = parsed["type"].stringValue, let seq = parsed["seq"].intValue, seq >= 0 else {
            return nil
        }
        return (type, seq)
    }

    /// Takes the carrier entry out of `properties` and returns its value, when there is one.
    public static func takeCarrier(from properties: inout [String: JSONValue]) -> JSONValue? {
        guard let value = properties.removeValue(forKey: propertyName) else { return Optional<JSONValue>.none }
        return .some(value)
    }

    /// The line for a load's diagnostics: the mark and what the engine says is in force, in the
    /// names of the wire (`msaa` as the number of samples). The agent reads it
    /// (`SceneQualityStatus.inForce`).
    public var inForceLine: String {
        func level(_ value: Int32) -> String { Self.levelNames.indices.contains(Int(value)) ? Self.levelNames[Int(value)] : "disabled" }
        let post = Self.postNames.first { $0.value == postProcessing }?.key ?? (postProcessing > 2 ? "ultra" : "disabled")
        return Self.diagnosticMark + "{\"msaa\":\(msaa),\"postprocessing\":\"\(post)\",\"shadows\":\"\(level(shadows))\","
            + "\"volumetrics\":\"\(level(volumetrics))\",\"reflection\":\(reflection)}"
    }
}
