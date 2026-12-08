import Foundation
import WEKit

// Wallpaper Engine's `config.json` from a Windows PC, read for «Перенести с Windows…» (increment 9).
// The shapes are those of `NOTES.md`, "Windows files": the top level holds `?installdirectory`
// and one object per Windows account name; a user object holds `general` (playlists, the
// selection per monitor, presets) and `wproperties` (per wallpaper and per monitor the values of
// its properties and of the panel's options); Wallpaper Engine 1.0 wrote `wallpaperproperties` as
// a list instead. Paths inside the file are Windows paths and are names only: nothing they name is
// ever opened. The file is parsed by WEKit's JSON reader, which has a size limit, a nesting limit
// and a limit on the number of values.

/// One playlist of `general.playlists` (or the copy of one in the selection of a monitor).
struct WEPlaylist: Sendable, Equatable {
    struct Item: Sendable, Equatable {
        var file: String
        /// `daytimeend`: the fraction of the day at which the item ends (time-of-day mode).
        var dayEnd: Double?
        /// `preset`: the name of the local preset the item plays with.
        var preset: String? = nil
    }

    var name: String
    var items: [Item]
    var settings: JSONValue
    /// Items past `WEConfig.maximumPlaylistItems` that were not read.
    var droppedItems = 0
}

/// What one monitor showed (`general.wallpaperconfig.selectedwallpapers.<key>`).
struct WEMonitorSelection: Sendable, Equatable {
    var monitor: String
    var file: String?
    var playlist: WEPlaylist?
}

/// The values of one wallpaper (`wproperties[<main file>]`), per monitor key.
struct WEWallpaperValues: Sendable, Equatable {
    struct Monitor: Sendable, Equatable {
        /// nil for a flat table without the monitor level.
        var key: String?
        var values: [JSONObjectPair]
    }

    var file: String
    var monitors: [Monitor]
}

/// The local presets of one wallpaper (`general.wpresets` of 2.x, `general.wallpaperpresets` of 1.x).
struct WEPresetGroup: Sendable, Equatable {
    struct Preset: Sendable, Equatable {
        var name: String
        var values: [JSONObjectPair]
    }

    var file: String
    var presets: [Preset]
}

struct JSONObjectPair: Sendable, Equatable {
    var key: String
    var value: JSONValue
}

/// What the transfer takes from one `config.json`.
struct WEConfig: Sendable {
    var path: String
    var user: String
    var users: [String]
    var version: String?
    var playlists: [WEPlaylist] = []
    var selection: [WEMonitorSelection] = []
    var layout: Int?
    var monitorDetection: String?
    /// `general.user.monitormap`: the monitor's `location`, by its key there (a device path).
    var monitorLocations: [String: Int] = [:]
    var values: [WEWallpaperValues] = []
    var presets: [WEPresetGroup] = []
    /// `general.browser.filterinfo.installed`: the filter and sort state of «Установлено».
    var installedFilter: JSONObject?
    /// `general.browser.viewiconsize` and `general.browser.resultsperpage`, when they hold one
    /// of the values Wallpaper Engine's window offers.
    var tileSize: TileSize?
    var resultsPerPage: Int?
    var hasDefaultProperties = false
    var notes: [WindowsNote] = []

    /// The most playlists, items of a playlist, wallpapers with values and presets that are taken.
    static let maximumPlaylists = 500
    static let maximumPlaylistItems = 5000
    static let maximumWallpapers = 20_000
    static let maximumPresets = 200

    /// Reads a parsed `config.json`. Throws `invalid` when it is not Wallpaper Engine's (no user
    /// object with `general` or `wproperties`).
    static func read(_ json: JSONValue, path: String, preferredUser: String?) throws -> WEConfig {
        guard let top = json.objectValue else { throw LibraryError.invalid("the top level is not an object") }
        var candidates: [(name: String, value: JSONValue)] = []
        for (key, value) in top.pairs where !key.hasPrefix("?") {
            guard let object = value.objectValue else { continue }
            if object["general"]?.objectValue != nil || object["wproperties"]?.objectValue != nil || object["wallpaperproperties"]?.arrayValue != nil {
                candidates.append((key, value))
            }
        }
        guard !candidates.isEmpty else {
            throw LibraryError.invalid("no user object with general or wproperties: not Wallpaper Engine's config.json")
        }
        var notes: [WindowsNote] = []
        let chosen: (name: String, value: JSONValue)
        if let preferredUser, let match = candidates.first(where: { WindowsLayout.lower($0.name) == WindowsLayout.lower(preferredUser) }) {
            chosen = match
        } else {
            // Several users: the one with the most in it (playlists, wallpapers with values,
            // selected monitors); the others are named.
            func weight(_ value: JSONValue) -> Int {
                (value["general"]["playlists"].arrayValue?.count ?? 0) + (value["wproperties"].objectValue?.count ?? 0)
                    + (value["wallpaperproperties"].arrayValue?.count ?? 0) + (value["general"]["wallpaperconfig"]["selectedwallpapers"].objectValue?.count ?? 0)
            }
            chosen = candidates.enumerated().max { (weight($0.element.value), -$0.offset) < (weight($1.element.value), -$1.offset) }!.element
            if let preferredUser {
                notes.append(WindowsNote(.otherUser, path: path, subject: preferredUser, "config.json has no user \(preferredUser); \(chosen.name) is used"))
            }
        }
        for other in candidates where other.name != chosen.name {
            notes.append(WindowsNote(.otherUser, path: path, subject: other.name,
                                     "config.json also holds the settings of the Windows user \(other.name); only \(chosen.name) is used (choose another with the user option)"))
        }
        var config = WEConfig(path: path, user: chosen.name, users: candidates.map(\.name))
        config.notes = notes
        let user = chosen.value
        switch user["version"] {
        case .int(let number): config.version = String(number)
        case .string(let text): config.version = String(text.prefix(40))
        case .double(let number): config.version = JSONValue.double(number).looseString
        default: config.version = nil
        }
        let general = user["general"]
        config.readPlaylists(general["playlists"])
        config.readSelection(general["wallpaperconfig"], userSettings: general["user"])
        config.readValues(user)
        config.readPresets(general)
        config.readBrowser(general["browser"])
        if general["defaultproperties"].objectValue.map({ !$0.isEmpty }) == true {
            config.hasDefaultProperties = true
            config.notes.append(WindowsNote(.unsupported, path: path, subject: "defaultproperties",
                                            "general.defaultproperties (Wallpaper Engine's defaults for every wallpaper) is not carried over: what it means is not confirmed"))
        }
        if let screensaver = general["wallpaperconfigscreensaver"].objectValue, screensaver["sameaswallpaper"]?.looseBool == false {
            config.notes.append(WindowsNote(.unsupported, path: path, subject: "wallpaperconfigscreensaver",
                                            "the screensaver of Wallpaper Engine had wallpapers of its own; they are not carried over"))
        }
        return config
    }

    static func playlist(_ value: JSONValue, fallbackName: String) -> WEPlaylist? {
        guard let object = value.objectValue else { return nil }
        let name = object["name"]?.looseString ?? fallbackName
        var items: [WEPlaylist.Item] = []
        let all = object["items"]?.arrayValue ?? []
        for entry in all.prefix(maximumPlaylistItems) {
            switch entry {
            case .string(let file):
                items.append(WEPlaylist.Item(file: file, dayEnd: nil))
            case .object(let item):
                if let file = item["file"]?.stringValue {
                    items.append(WEPlaylist.Item(file: file, dayEnd: item["daytimeend"]?.looseDouble.flatMap { $0.isFinite ? $0 : nil },
                                                 preset: item["preset"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }))
                }
            default:
                continue
            }
        }
        return WEPlaylist(name: name, items: items, settings: object["settings"] ?? .null, droppedItems: max(0, all.count - maximumPlaylistItems))
    }

    /// Names a playlist that had more items than are read.
    mutating func noteDropped(_ playlist: WEPlaylist) {
        guard playlist.droppedItems > 0 else { return }
        notes.append(WindowsNote(.unsupported, path: path, subject: playlist.name,
                                 "playlist \(playlist.name) has more than \(WEConfig.maximumPlaylistItems) items; the other \(playlist.droppedItems) are not read"))
    }

    mutating func readPlaylists(_ value: JSONValue) {
        guard let list = value.arrayValue else { return }
        for (index, entry) in list.prefix(WEConfig.maximumPlaylists).enumerated() {
            if let playlist = WEConfig.playlist(entry, fallbackName: "Windows playlist \(index + 1)") {
                playlists.append(playlist)
                noteDropped(playlist)
            }
        }
        if list.count > WEConfig.maximumPlaylists {
            notes.append(WindowsNote(.unsupported, path: path, subject: "playlists", "more than \(WEConfig.maximumPlaylists) playlists; the rest are not read"))
        }
    }

    mutating func readSelection(_ value: JSONValue, userSettings: JSONValue) {
        layout = value["layout"].intValue.flatMap { Int(exactly: $0) }
        if let profile = value["profile"].objectValue, !profile.isEmpty {
            notes.append(WindowsNote(.unsupported, path: path, subject: "profile", "a monitor profile (groups of monitors) is not carried over"))
        }
        if let selected = value["selectedwallpapers"].objectValue {
            for (key, entry) in selected.pairs.prefix(64) {
                guard let object = entry.objectValue else { continue }
                let file = object["file"]?.stringValue
                let copy = object["playlist"].flatMap { WEConfig.playlist($0, fallbackName: "Windows \(key)") }
                if let copy, !playlists.contains(where: { $0.name == copy.name }) { noteDropped(copy) }
                selection.append(WEMonitorSelection(monitor: key, file: file, playlist: copy))
            }
        }
        monitorDetection = userSettings["monitordetection"].stringValue
        if let map = userSettings["monitormap"].objectValue {
            for (key, entry) in map.pairs.prefix(64) {
                if let location = entry["location"].intValue.flatMap({ Int(exactly: $0) }) { monitorLocations[key] = location }
            }
        }
    }

    static func pairs(_ object: JSONObject) -> [JSONObjectPair] {
        object.pairs.map { JSONObjectPair(key: $0.key, value: $0.value) }
    }

    /// One table of values: per monitor (`{"Monitor0": {…}}`), or flat (`{"rate": 50}`).
    static func monitorTables(_ object: JSONObject) -> [WEWallpaperValues.Monitor] {
        let pairs = object.pairs
        if !pairs.isEmpty, pairs.allSatisfy({ $0.value.objectValue != nil }) {
            return pairs.compactMap { pair in pair.value.objectValue.map { WEWallpaperValues.Monitor(key: pair.key, values: WEConfig.pairs($0)) } }
        }
        return [WEWallpaperValues.Monitor(key: nil, values: pairs.filter { $0.value.objectValue == nil }.map { JSONObjectPair(key: $0.key, value: $0.value) })]
    }

    mutating func readValues(_ user: JSONValue) {
        var seen: Set<String> = []
        if let table = user["wproperties"].objectValue {
            for (file, entry) in table.pairs.prefix(WEConfig.maximumWallpapers) {
                guard let object = entry.objectValue, !object.isEmpty else { continue }
                values.append(WEWallpaperValues(file: file, monitors: WEConfig.monitorTables(object)))
                seen.insert(WindowsLayout.lower(file))
            }
        }
        // Wallpaper Engine 1.0: [{"file": …, "monitors": {<key>: {…}}}]; version-4 files carry
        // both, and the dictionary wins.
        if let list = user["wallpaperproperties"].arrayValue {
            for entry in list.prefix(WEConfig.maximumWallpapers) {
                guard let file = entry["file"].stringValue, !seen.contains(WindowsLayout.lower(file)) else { continue }
                if let monitors = entry["monitors"].objectValue {
                    values.append(WEWallpaperValues(file: file, monitors: WEConfig.monitorTables(monitors)))
                } else if let flat = entry["properties"].objectValue {
                    values.append(WEWallpaperValues(file: file, monitors: [WEWallpaperValues.Monitor(key: nil, values: WEConfig.pairs(flat))]))
                }
                seen.insert(WindowsLayout.lower(file))
            }
        }
    }

    mutating func readPresets(_ general: JSONValue) {
        func group(file: String, _ list: [JSONValue]) -> WEPresetGroup {
            var presets: [WEPresetGroup.Preset] = []
            for entry in list.prefix(WEConfig.maximumPresets) {
                guard let name = entry["name"].looseString, let properties = entry["properties"].objectValue else { continue }
                presets.append(WEPresetGroup.Preset(name: name, values: properties.pairs.map { JSONObjectPair(key: $0.key, value: $0.value) }))
            }
            return WEPresetGroup(file: file, presets: presets)
        }
        if let table = general["wpresets"].objectValue {
            for (file, entry) in table.pairs.prefix(WEConfig.maximumWallpapers) {
                if let list = entry["presets"].arrayValue { presets.append(group(file: file, list)) }
            }
        }
        if let list = general["wallpaperpresets"].arrayValue {
            for entry in list.prefix(WEConfig.maximumWallpapers) {
                if let file = entry["file"].stringValue, let inner = entry["presets"].arrayValue { presets.append(group(file: file, inner)) }
            }
        }
    }

    /// The window's state of «Установлено»: the filter column with the order, the tile size and
    /// the page size. Nothing else of `general.browser` is read.
    mutating func readBrowser(_ browser: JSONValue) {
        if let filter = browser["filterinfo"]["installed"].objectValue, !filter.isEmpty, filter.count <= 64 {
            installedFilter = filter
        }
        tileSize = browser["viewiconsize"].stringValue.flatMap { TileSize(rawValue: $0.lowercased()) }
        if let count = browser["resultsperpage"].looseDouble.flatMap({ Int(exactly: $0) }), InstalledPageSize.choices.contains(count) {
            resultsPerPage = count
        }
    }

    /// The location of a monitor key: `MonitorN` is location N; a device path is looked up in
    /// `monitormap`.
    func location(of monitor: String) -> Int? {
        if monitor.hasPrefix("Monitor"), let number = Int(monitor.dropFirst(7)), number >= 0 { return number }
        return monitorLocations[monitor]
    }
}

// MARK: Settings

/// Turns Wallpaper Engine's values of one wallpaper into the saved settings of Driftglass: the
/// wallpaper's own properties (only those its `project.json` declares, converted to their types)
/// and the options of the panel. Everything else is named.
enum WindowsSettings {
    /// The options of Wallpaper Engine's panel, stored next to the wallpaper's own properties.
    static let panelKeys: Set<String> = ["rate", "alignment", "alignmentposition", "alignmentx", "alignmenty", "alignmentz", "alignmentfliph",
                                         "cameraparallax", "audioprocessing", "schemecolor", "wec_e", "wec_brs", "wec_con", "wec_sa", "wec_hue",
                                         "wcc_v", "wcc_amt", "volume"]

    struct Converted: Sendable {
        var properties: [String: PropertyValue] = [:]
        var options = PlaybackOptions()
        var volume: Double?
        /// Each value that was not taken: the key and why.
        var refused: [(key: String, code: WindowsNote.Code, reason: String)] = []

        var isEmpty: Bool { properties.isEmpty && options.isEmpty && volume == nil }
    }

    /// The declared property a key stands for: the same name, else the same name without regard
    /// to case.
    static func declared(_ key: String, in properties: [UserProperty]) -> UserProperty? {
        let usable = properties.filter { ![.group, .text, .unknown].contains($0.kind) }
        if let exact = usable.first(where: { $0.name == key }) { return exact }
        let lowered = key.lowercased()
        return usable.first { $0.name.lowercased() == lowered }
    }

    static func convert(_ values: [JSONObjectPair], declared properties: [UserProperty]) -> Converted {
        var result = Converted()
        for pair in values {
            let key = pair.key
            let value = pair.value
            if let property = declared(key, in: properties) {
                switch WindowsSettings.value(for: value, property: property) {
                case .success(let typed): result.properties[property.name] = typed
                case .failure(let why): result.refused.append((key, .valueRefused, why.text))
                }
                continue
            }
            if panelKeys.contains(key) {
                applyPanel(key, value, to: &result)
            } else {
                result.refused.append((key, .notDeclared, "the wallpaper declares no property \(key)"))
            }
        }
        if (try? result.options.validate()) == nil {
            // Cannot happen with the checks above; kept so that nothing invalid is ever saved.
            result.refused.append(("options", .valueRefused, "the options together are not valid"))
            result.options = PlaybackOptions()
        }
        return result
    }

    struct Refusal: Error { let text: String }

    static func value(for value: JSONValue, property: UserProperty) -> Result<PropertyValue, Refusal> {
        switch property.kind {
        case .bool:
            guard let flag = value.looseBool else { return .failure(Refusal(text: "\(property.name) is a switch; \(value.typeName) is not a switch value")) }
            return .success(.bool(flag))
        case .slider:
            guard let number = value.looseDouble, number.isFinite else { return .failure(Refusal(text: "\(property.name) is a slider; the value is not a number")) }
            if let minimum = property.minimum, let maximum = property.maximum, minimum <= maximum, !(minimum...maximum).contains(number) {
                return .failure(Refusal(text: "\(property.name): \(JSONValue.double(number).looseString ?? "") is outside \(JSONValue.double(minimum).looseString ?? "") to \(JSONValue.double(maximum).looseString ?? "")"))
            }
            return .success(.number(number))
        case .color:
            guard let text = colour(value) else { return .failure(Refusal(text: "\(property.name) is a colour; the value is not three numbers from 0 to 1")) }
            return .success(.string(text))
        case .combo:
            guard let wanted = value.looseString else { return .failure(Refusal(text: "\(property.name) is a list; the value is not a choice")) }
            guard let option = property.options.first(where: { $0.value.looseString == wanted }) else {
                return .failure(Refusal(text: "\(property.name): \(wanted.prefix(64)) is not one of its choices"))
            }
            switch option.value {
            case .bool(let flag): return .success(.bool(flag))
            case .int, .double: return option.value.doubleValue.map { .success(.number($0)) } ?? .failure(Refusal(text: "\(property.name): an unusable choice"))
            default: return .success(.string(option.value.looseString ?? wanted))
            }
        case .textinput:
            guard let text = value.looseString else { return .failure(Refusal(text: "\(property.name) takes text")) }
            guard text.utf8.count <= Preset.maximumTextBytes else { return .failure(Refusal(text: "\(property.name): the text is longer than \(Preset.maximumTextBytes) bytes")) }
            return .success(.string(text))
        case .file, .directory, .scenetexture, .usershortcut, .text, .group, .unknown:
            return .failure(Refusal(text: "\(property.name) is of the type \(property.rawType ?? property.kind.rawValue), whose values are not carried over (they name files on the Windows PC)"))
        }
    }

    /// "r g b" from three numbers 0 to 1 separated by spaces (Wallpaper Engine's format), commas
    /// or tabs; nil for anything else.
    static func colour(_ value: JSONValue) -> String? {
        guard let text = value.stringValue else { return nil }
        let parts = text.split(whereSeparator: { $0 == " " || $0 == "," || $0 == "\t" }).map(String.init)
        guard parts.count == 3, parts.allSatisfy({ Double($0).map { $0.isFinite && $0 >= 0 && $0 <= 1 } ?? false }) else { return nil }
        return parts.joined(separator: " ")
    }

    /// The number of a number row of the panel: a JSON number, or a text that reads as one
    /// (real files write both). A switch value is not a number here: `true` must not become a
    /// loudness of 1 percent or a brightness of 1.
    static func panelNumber(_ value: JSONValue) -> Double? {
        if case .bool = value { return nil }
        guard let number = value.looseDouble, number.isFinite else { return nil }
        return number
    }

    static func percent(_ value: JSONValue) -> Double? {
        guard let number = panelNumber(value), PlaybackOptions.percentRange.contains(number) else { return nil }
        return number
    }

    static func applyPanel(_ key: String, _ value: JSONValue, to result: inout Converted) {
        func refuse(_ code: WindowsNote.Code, _ why: String) { result.refused.append((key, code, why)) }
        switch key {
        case "rate":
            guard let percent = panelNumber(value), PlaybackOptions.rateRange.contains(percent / 100) else {
                return refuse(.valueRefused, "rate must be 10 to 400 percent")
            }
            result.options.rate = percent / 100
        case "alignment":
            switch panelNumber(value).flatMap({ Int(exactly: $0) }) {
            case 0: result.options.scaling = "fill"
            case 2: result.options.scaling = "stretch"
            case 3: result.options.scaling = "center"
            case 4: refuse(.unsupported, "alignment 4 (free zoom and position) is named, not carried over, until the numbers are checked on the Windows PC")
            case 1: refuse(.unsupported, "alignment 1 is named, not carried over: what it means is not confirmed (Fill or Center)")
            default: refuse(.valueRefused, "alignment is not one of 0, 2, 3, 4")
            }
        case "alignmentfliph":
            guard let flag = value.looseBool else { return refuse(.valueRefused, "alignmentfliph is not a switch value") }
            result.options.flip = flag
        case "cameraparallax":
            guard let flag = value.looseBool else { return refuse(.valueRefused, "cameraparallax is not a switch value") }
            result.options.parallax = flag
        case "audioprocessing":
            guard let flag = value.looseBool else { return refuse(.valueRefused, "audioprocessing is not a switch value") }
            result.options.audio = flag
        case "wec_e":
            guard let flag = value.looseBool else { return refuse(.valueRefused, "wec_e is not a switch value") }
            result.options.color = flag
        case "wec_brs", "wec_con", "wec_sa", "wec_hue":
            guard let number = percent(value) else { return refuse(.valueRefused, "\(key) must be 0 to 100") }
            switch key {
            case "wec_brs": result.options.brightness = number
            case "wec_con": result.options.contrast = number
            case "wec_sa": result.options.saturation = number
            default: result.options.hue = number
            }
        case "volume":
            guard let number = percent(value) else { return refuse(.valueRefused, "volume must be 0 to 100") }
            result.volume = number / 100
        case "wcc_v":
            // The image filter: the stem of a colour table of `assets/materials/lut`, "" for none
            // (the list of Wallpaper Engine's interface code, `WEImageFilters`).
            guard let name = value.stringValue, PlaybackOptions.isFilterName(name) else {
                return refuse(.valueRefused, "wcc_v (image filter) is not the name of a colour table")
            }
            result.options.filter = name
        case "wcc_amt":
            guard let number = percent(value) else { return refuse(.valueRefused, "wcc_amt (filter strength) must be 0 to 100") }
            result.options.filterStrength = number
        case "alignmentposition", "alignmentx", "alignmenty":
            guard let number = percent(value) else { return refuse(.valueRefused, "\(key) must be 0 to 100") }
            switch key {
            case "alignmentposition": result.options.position = number
            case "alignmentx": result.options.panX = number
            default: result.options.panY = number
            }
        case "alignmentz":
            guard let number = panelNumber(value), PlaybackOptions.zoomRange.contains(number) else {
                return refuse(.valueRefused, "alignmentz (zoom) must be 1 to 1000 percent")
            }
            result.options.zoom = number
        case "schemecolor":
            refuse(.notDeclared, "the wallpaper declares no colour scheme (schemecolor)")
        default:
            refuse(.notDeclared, "the wallpaper declares no property \(key)")
        }
    }
}
