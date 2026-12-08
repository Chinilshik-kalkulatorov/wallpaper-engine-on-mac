import Foundation
import WEKit

/// What a wallpaper declares, read from its folder with WEKit: the kind that would be shown and the
/// user properties with their defaults. This is what the settings panel is built from while the
/// wallpaper is not on a display; for one that is, the agent's own list in the status is used.
///
/// The list has the shape of the agent's (`wallpaper.properties`): the same type names, the label
/// resolved through the item's localization, the same rule for sliders of whole numbers. A preset
/// shows the item it is built on, with the preset's values as the values in force.
public struct WallpaperDeclaration: Sendable, Equatable {
    /// The kind that is shown: for a preset, the kind of the item it depends on.
    public var kind: ItemKind
    /// Every declared property in the item's order, with the value in force when nothing was
    /// changed (the preset's value, otherwise the default).
    public var properties: [PropertyDescription]
    public var isPreset: Bool
    /// What had to be skipped, in WEKit's words.
    public var issues: [String]
    /// Properties whose value in a preset does not fit the item it is built on; that value was
    /// skipped and the item's own stays in force.
    public var skippedPresetValues: [String]

    public init(kind: ItemKind, properties: [PropertyDescription], isPreset: Bool = false, issues: [String] = [],
                skippedPresetValues: [String] = []) {
        self.kind = kind
        self.properties = properties
        self.isPreset = isPreset
        self.issues = issues
        self.skippedPresetValues = skippedPresetValues
    }

    /// Why the declaration of an item could not be read. The string table puts it into words
    /// (`Text.declarationFailed`); only what WEKit says about a file it cannot read stays in its
    /// own words.
    public enum ReadError: Error, Equatable, Sendable {
        /// `project.json` is missing or cannot be read (WEKit's words).
        case unreadable(String)
        /// A preset whose `project.json` names no Workshop item it is built on.
        case presetWithoutBase
        /// A preset of a Workshop item that is not in the library.
        case presetBaseMissing(String)
        /// A preset of an item that is itself a preset.
        case presetOfPreset(String)
    }

    /// Reads the item in `folder`. `libraryItems` is where the base item of a preset is looked for
    /// when it does not lie next to the preset (the agent looks in the same two places).
    public static func read(folder: URL, libraryItems: URL?) throws -> WallpaperDeclaration {
        let item: WallpaperItem
        do {
            item = try WallpaperItem.load(folder: folder)
        } catch {
            throw ReadError.unreadable(DisplayText.clean("\(error)", limit: 300))
        }
        guard item.kind == .preset else {
            return WallpaperDeclaration(kind: ItemKind(name: item.kind.rawValue), properties: describe(item.project, preset: []).properties,
                                        issues: remarks(item.issues))
        }
        guard let dependency = item.project.dependency, !dependency.isEmpty, dependency.count <= 32,
              dependency.allSatisfy({ $0.isASCII && $0.isNumber }) else {
            throw ReadError.presetWithoutBase
        }
        var candidates = [folder.deletingLastPathComponent().appendingPathComponent(dependency, isDirectory: true)]
        if let libraryItems { candidates.append(libraryItems.appendingPathComponent(dependency, isDirectory: true)) }
        guard let baseFolder = candidates.first(where: { FileManager.default.fileExists(atPath: $0.appendingPathComponent("project.json").path) }),
              let base = try? WallpaperItem.load(folder: baseFolder) else {
            throw ReadError.presetBaseMissing(dependency)
        }
        guard base.kind != .preset else {
            throw ReadError.presetOfPreset(dependency)
        }
        let described = describe(base.project, preset: item.project.presetValues)
        return WallpaperDeclaration(kind: ItemKind(name: base.kind.rawValue), properties: described.properties, isPreset: true,
                                    issues: remarks(item.issues + base.issues),
                                    skippedPresetValues: described.skipped.map { DisplayText.clean($0, limit: 80) })
    }

    /// WEKit's remarks about an item as the window shows them: cleaned, and without the one
    /// that is no defect (a project without a `type`: `Text.isOrdinaryItemRemark`).
    static func remarks(_ issues: [String]) -> [String] {
        issues.map { DisplayText.clean($0) }.filter { !Text.isOrdinaryItemRemark($0) }
    }

    /// The types a value can be set for (the agent's list).
    static func isSettable(_ kind: UserProperty.Kind) -> Bool {
        switch kind {
        case .color, .slider, .bool, .combo, .textinput: return true
        case .text, .file, .directory, .scenetexture, .usershortcut, .group, .unknown: return false
        }
    }

    /// Whether a slider takes fractions: it says `"fraction": true`, or, without the flag, its
    /// default, step, minimum or maximum is itself a fraction (the agent's rule).
    static func takesFractions(_ property: UserProperty) -> Bool {
        if let fraction = property.fraction { return fraction }
        var numbers = [property.step, property.minimum, property.maximum].compactMap { $0 }
        // The default may be written as a string ("0.5").
        if let value = property.rawDefault.looseDouble { numbers.append(value) }
        return numbers.contains { $0.isFinite && $0 != $0.rounded() }
    }

    static func value(_ json: JSONValue) -> PropertyValue? {
        switch json {
        case .bool(let flag): return .bool(flag)
        case .int(let number): return .number(Double(number))
        case .double(let number): return number.isFinite ? .number(number) : nil
        case .string(let text): return .string(text)
        case .null, .array, .object: return nil
        }
    }

    /// `skipped`: the names of the preset values that do not fit the item.
    static func describe(_ project: Project, preset: [Project.PresetValue]) -> (properties: [PropertyDescription], skipped: [String]) {
        var properties = project.properties.map { property -> PropertyDescription in
            let type = property.kind == .unknown ? (property.rawType ?? "unknown").lowercased() : property.kind.rawValue
            // Never a raw key of Wallpaper Engine's interface (`Text.propertyLabel`), the same
            // words as for the agent's list.
            let label = Text.propertyLabel(DisplayText.plainLabel(project.localized(property.label ?? property.name)), fallback: property.name)
            let initial = value(property.rawDefault)
            var described = PropertyDescription(
                name: property.name, type: type, label: label.isEmpty ? property.name : label, settable: isSettable(property.kind),
                value: initial, defaultValue: initial, source: "default", min: property.minimum, max: property.maximum, step: property.step,
                fraction: property.kind == .slider ? takesFractions(property) : nil,
                options: property.options.compactMap { option in
                    value(option.value).map { PropertyDescription.Option(label: Text.propertyLabel(DisplayText.plainLabel(project.localized(option.label))), value: $0) }
                })
            described.condition = property.condition
            return described
        }
        var skipped: [String] = []
        for entry in preset {
            // A preset stores either the bare value or an object that carries it.
            var raw = entry.value
            if case .object = raw, !raw["value"].isNull { raw = raw["value"] }
            // A preset may write a number or a flag as a string, like an item's default.
            guard let index = properties.firstIndex(where: { $0.name == entry.name }),
                  let candidate = PropertyDescription.typed(value(raw), type: properties[index].type),
                  let accepted = properties[index].acceptedExactly(candidate) else {
                skipped.append(entry.name)
                continue
            }
            properties[index].value = accepted
            properties[index].source = "preset"
        }
        return (properties, skipped)
    }

    /// The list with the owner's saved values in force. A saved value the item no longer takes (the
    /// property is gone, its type or its range changed) is left out and named in `dropped`.
    public func applying(_ saved: [String: PropertyValue]) -> (properties: [PropertyDescription], accepted: [String: PropertyValue], dropped: [String]) {
        var properties = self.properties
        var accepted: [String: PropertyValue] = [:]
        var dropped: [String] = []
        for name in saved.keys.sorted() {
            guard let value = saved[name], let index = properties.firstIndex(where: { $0.name == name }),
                  let fitting = properties[index].acceptedExactly(value) else {
                dropped.append(name)
                continue
            }
            properties[index].value = fitting
            properties[index].source = "override"
            accepted[name] = fitting
        }
        return (properties, accepted, dropped)
    }
}

extension PropertyDescription {
    /// Like `accepted`, but a number is not moved: a value outside the range or off the whole
    /// numbers is refused, as the agent refuses it. For values that come from a file.
    public func acceptedExactly(_ candidate: PropertyValue) -> PropertyValue? {
        if case .number(let number) = candidate {
            switch control {
            case .slider, .number:
                guard number.isFinite else { return nil }
                if let min, number < min { return nil }
                if let max, number > max { return nil }
                if fraction == false, number != number.rounded() { return nil }
                return candidate
            default:
                break
            }
        }
        return accepted(candidate)
    }
}

/// A file an item names (the `file` of its `project.json`), resolved inside the item's folder
/// with WEKit's rules for untrusted paths: nil for a name that would leave the folder.
enum ItemFiles {
    static func resolve(_ name: String, in folder: URL) -> URL? {
        SafePath.resolve(name, in: folder).url
    }
}
