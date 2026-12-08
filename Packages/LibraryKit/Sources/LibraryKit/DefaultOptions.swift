import Foundation

// «Применить ко всем обоям» of round 2 (schema 8): a check box per shared option, and what was
// applied to every wallpaper becomes the default for new ones, as in Wallpaper Engine («Применить
// ко всем обоям и установить значения по умолчанию»). The defaults live in `meta` under
// `defaults.options`.
//
// Wallpaper Engine lists its built-in rows there: alignment, position, playback rate (off by
// default), volume, mouse parallax and the scheme colour (off by default). Here the list is the
// library's shared options; the scheme colour is a property of each wallpaper and is not one of
// them.

/// One option that «Применить ко всем» can copy: a name of `PlaybackOptions`, or the loudness.
public enum SharedOption: String, Codable, Sendable, CaseIterable {
    case scaling, position, panX, panY, zoom, flip, rate, volume, parallax, audio
    case color, brightness, contrast, saturation, hue, filter, filterStrength

    /// The name of the same row in Wallpaper Engine's files (`wproperties`, a preset's JSON).
    public var windowsKey: String {
        switch self {
        case .scaling: return "alignment"
        case .position: return "alignmentposition"
        case .panX: return "alignmentx"
        case .panY: return "alignmenty"
        case .zoom: return "alignmentz"
        case .flip: return "alignmentfliph"
        case .rate: return "rate"
        case .volume: return "volume"
        case .parallax: return "cameraparallax"
        case .audio: return "audioprocessing"
        case .color: return "wec_e"
        case .brightness: return "wec_brs"
        case .contrast: return "wec_con"
        case .saturation: return "wec_sa"
        case .hue: return "wec_hue"
        case .filter: return "wcc_v"
        case .filterStrength: return "wcc_amt"
        }
    }

    /// Whether the box is ticked when the sheet opens. Wallpaper Engine leaves the playback rate
    /// unticked.
    public var checkedByDefault: Bool { self != .rate }
}

/// The values «Применить ко всем» made the default for wallpapers without a choice of their own.
/// Only the options that were applied are set; the others are nil.
public struct DefaultOptions: Codable, Sendable, Equatable {
    public static let metaKey = "defaults.options"

    /// Only shared options are ever set here (never the colour of the bars or the frame limit).
    public var options: PlaybackOptions
    /// The loudness, 0 to 1.
    public var volume: Double?

    public init(options: PlaybackOptions = PlaybackOptions(), volume: Double? = nil) {
        self.options = options
        self.volume = volume
    }

    public var isEmpty: Bool { options.isEmpty && volume == nil }

    /// The options that have a default.
    public var names: Set<SharedOption> {
        Set(SharedOption.allCases.filter { DefaultOptions.isSet($0, options, volume) })
    }

    static func isSet(_ name: SharedOption, _ options: PlaybackOptions, _ volume: Double?) -> Bool {
        switch name {
        case .scaling: return options.scaling != nil
        case .position: return options.position != nil
        case .panX: return options.panX != nil
        case .panY: return options.panY != nil
        case .zoom: return options.zoom != nil
        case .flip: return options.flip != nil
        case .rate: return options.rate != nil
        case .volume: return volume != nil
        case .parallax: return options.parallax != nil
        case .audio: return options.audio != nil
        case .color: return options.color != nil
        case .brightness: return options.brightness != nil
        case .contrast: return options.contrast != nil
        case .saturation: return options.saturation != nil
        case .hue: return options.hue != nil
        case .filter: return options.filter != nil
        case .filterStrength: return options.filterStrength != nil
        }
    }

    /// Copies one option from one pair of values to another, nil included.
    static func copy(_ name: SharedOption, from source: PlaybackOptions, _ sourceVolume: Double?, to target: inout PlaybackOptions, _ targetVolume: inout Double?) {
        switch name {
        case .scaling: target.scaling = source.scaling
        case .position: target.position = source.position
        case .panX: target.panX = source.panX
        case .panY: target.panY = source.panY
        case .zoom: target.zoom = source.zoom
        case .flip: target.flip = source.flip
        case .rate: target.rate = source.rate
        case .volume: targetVolume = sourceVolume
        case .parallax: target.parallax = source.parallax
        case .audio: target.audio = source.audio
        case .color: target.color = source.color
        case .brightness: target.brightness = source.brightness
        case .contrast: target.contrast = source.contrast
        case .saturation: target.saturation = source.saturation
        case .hue: target.hue = source.hue
        case .filter: target.filter = source.filter
        case .filterStrength: target.filterStrength = source.filterStrength
        }
    }

    /// The defaults with the named options taken from `options` and `volume` (a value that is
    /// nil there removes the default).
    public func taking(_ names: Set<SharedOption>, from options: PlaybackOptions, volume: Double?) -> DefaultOptions {
        var result = self
        for name in names { DefaultOptions.copy(name, from: options, volume, to: &result.options, &result.volume) }
        return result
    }

    /// Saved settings with every shared option the owner did not choose for this wallpaper
    /// filled in from the defaults. What he chose stays.
    public func filling(_ settings: ItemSettings) -> ItemSettings {
        var result = settings
        for name in names where !DefaultOptions.isSet(name, settings.options, settings.volume) {
            DefaultOptions.copy(name, from: options, volume, to: &result.options, &result.volume)
        }
        return result
    }

    /// Throws `invalid` for a value the saved settings of a wallpaper would refuse, and for an
    /// option that is not a shared one.
    public func validate() throws {
        try options.validate()
        if let volume, !(volume.isFinite && volume >= 0 && volume <= 1) {
            throw LibraryError.invalid("the volume must be between 0 and 1")
        }
        guard options.background == nil, options.fps == nil else {
            throw LibraryError.invalid("the colour of the bars and the frame-rate limit are not shared options")
        }
    }
}

/// Which wallpapers «Применить ко всем» writes to.
public enum ApplyScope: Sendable, Equatable {
    /// «Обновить все обои и значения по умолчанию»: every wallpaper of the library, and the
    /// defaults for new ones.
    case allAndDefaults
    /// «Обновить выбранные обои»: only these keys; the defaults stay.
    case selection([String])
}

extension LibraryStore {
    /// The defaults for wallpapers without a choice of their own; empty until «Применить ко
    /// всем» set some. A stored text that cannot be read gives none.
    public func defaultOptions() throws -> DefaultOptions {
        try locked {
            guard let found = JSONText.decode(DefaultOptions.self, from: try meta(DefaultOptions.metaKey)), (try? found.validate()) != nil else {
                return DefaultOptions()
            }
            return found
        }
    }

    public func setDefaultOptions(_ defaults: DefaultOptions) throws {
        try defaults.validate()
        try locked { try setMeta(DefaultOptions.metaKey, JSONText.encode(defaults)) }
    }

    /// The saved settings of a wallpaper with the defaults filled in for every shared option
    /// he did not choose for it: what the wallpaper plays with. (`settings(key:)` gives the
    /// saved row alone.)
    public func effectiveSettings(key: String) throws -> ItemSettings {
        try locked { try defaultOptions().filling(try settings(key: key)) }
    }

    /// «Применить ко всем обоям» with a check box per option: the named options of `options`
    /// (and `volume` for `.volume`) become the saved value of every wallpaper in the scope,
    /// exactly, a value that is nil (the agent's default) included. With `.allAndDefaults` they
    /// also become the defaults for wallpapers that come later. Options that are not named, a
    /// wallpaper's own properties, the sound switch, the network switch and the engine stay as
    /// each wallpaper has them. One transaction: all or nothing. Returns the number of
    /// wallpapers whose saved settings changed.
    @discardableResult
    public func applyToAll(_ names: Set<SharedOption>, options: PlaybackOptions, volume: Double?, scope: ApplyScope = .allAndDefaults) throws -> Int {
        try locked {
            var chosen = DefaultOptions().taking(names, from: options, volume: volume)
            try chosen.validate()
            guard !names.isEmpty else { return 0 }
            let moment = nowSeconds
            return try database.transaction { () -> Int in
                let keys: [String]
                switch scope {
                case .allAndDefaults:
                    keys = try database.query("SELECT key FROM items ORDER BY key").compactMap { $0.string("key") }
                case .selection(let selected):
                    var seen = Set<String>()
                    keys = selected.filter { seen.insert($0).inserted }
                    for key in keys { _ = try requireItem(key: key) }
                }
                var changed = 0
                for key in keys {
                    let current = try database.query("SELECT options, volume FROM item_settings WHERE item_key = ?", [.text(key)]).first
                    let before = current.flatMap { JSONText.decode(PlaybackOptions.self, from: $0.string("options")) } ?? PlaybackOptions()
                    let volumeBefore = current?.double("volume")
                    var after = before
                    var volumeAfter = volumeBefore
                    for name in names { DefaultOptions.copy(name, from: chosen.options, chosen.volume, to: &after, &volumeAfter) }
                    guard after != before || volumeAfter != volumeBefore else { continue }
                    if current == nil {
                        try database.run("""
                            INSERT INTO item_settings(item_key, properties, volume, network_allowed, updated_at, muted, options, engine)
                            VALUES(?, '{}', ?, 0, ?, NULL, ?, NULL)
                            """, [.text(key), .optional(volumeAfter), .integer(moment), .text(JSONText.encode(after))])
                    } else {
                        try database.run("UPDATE item_settings SET options = ?, volume = ?, updated_at = ? WHERE item_key = ?",
                                         [.text(JSONText.encode(after)), .optional(volumeAfter), .integer(moment), .text(key)])
                    }
                    changed += 1
                }
                if scope == .allAndDefaults {
                    chosen = try defaultOptions().taking(names, from: options, volume: volume)
                    try setMeta(DefaultOptions.metaKey, JSONText.encode(chosen))
                }
                return changed
            }
        }
    }
}
