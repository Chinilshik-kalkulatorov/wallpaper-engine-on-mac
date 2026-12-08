import Foundation

/// The colour tables of «Фильтр изображений» (increment 6, option `filter`): the `.tex` files
/// directly in `assets/materials/lut` of the library's base files, read at run time. Nothing here
/// names a table: the list and the names come from the files.
///
/// A table's readable name is its file name in words, as Wallpaper Engine shows it: a leading
/// `lutx<digits>_` (the size of the table) is dropped, underscores become spaces and the first
/// letter is capitalised (`lutx32_daisy` reads «Daisy», `80s_post-apocalyptic_action` reads
/// «80s post-apocalyptic action»). The names stay in English, as Wallpaper Engine leaves them.
/// The file's own stem is what the agent is told and is the tooltip.
public struct ColourTable: Sendable, Equatable {
    /// The stem of the file: what `filter` carries.
    public var stem: String
    /// The name the menu shows.
    public var name: String

    public init(stem: String, name: String) {
        self.stem = stem
        self.name = name
    }
}

public enum ColourTables {
    /// The most tables listed; the folder of the real base files holds 28.
    public static let maximumCount = 256

    /// A name the agent takes for `filter`: "" (none) or 1 to 64 of `[A-Za-z0-9._-]`, never a
    /// path (contract table of increment 6).
    public static func isTableName(_ text: String) -> Bool {
        if text.isEmpty { return true }
        guard text.utf8.count <= 64, text != ".", text != ".." else { return false }
        return text.unicodeScalars.allSatisfy { scalar in
            (scalar.value >= 0x30 && scalar.value <= 0x39) || (scalar.value >= 0x41 && scalar.value <= 0x5A)
                || (scalar.value >= 0x61 && scalar.value <= 0x7A) || scalar == "." || scalar == "_" || scalar == "-"
        }
    }

    /// The readable name of a table's stem (see the type's comment).
    public static func readableName(_ stem: String) -> String {
        var words = Substring(stem)
        // `lutx<digits>_`, case ignored.
        if words.lowercased().hasPrefix("lutx") {
            let rest = words.dropFirst(4)
            let digits = rest.prefix { $0.isASCII && $0.isNumber }
            if !digits.isEmpty, rest.dropFirst(digits.count).first == "_" {
                words = rest.dropFirst(digits.count + 1)
            }
        }
        let spaced = words.replacingOccurrences(of: "_", with: " ").split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
        guard let first = spaced.first else { return stem }
        return first.uppercased() + spaced.dropFirst()
    }

    /// The tables in a base installation's `assets` folder, sorted by name without regard to
    /// case; empty when the folder is missing. Only regular `.tex` files directly in
    /// `materials/lut` whose stem the agent would take are listed.
    public static func read(assets: URL) -> [ColourTable] {
        let folder = assets.appendingPathComponent("materials/lut", isDirectory: true)
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return [] }
        var tables: [ColourTable] = []
        for file in names where file.lowercased().hasSuffix(".tex") {
            let stem = String(file.dropLast(4))
            guard !stem.isEmpty, isTableName(stem) else { continue }
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: folder.appendingPathComponent(file).path, isDirectory: &isDirectory), !isDirectory.boolValue else { continue }
            tables.append(ColourTable(stem: stem, name: readableName(stem)))
        }
        tables.sort { left, right in
            let order = left.name.localizedCaseInsensitiveCompare(right.name)
            return order == .orderedSame ? left.stem < right.stem : order == .orderedAscending
        }
        return Array(tables.prefix(maximumCount))
    }
}
