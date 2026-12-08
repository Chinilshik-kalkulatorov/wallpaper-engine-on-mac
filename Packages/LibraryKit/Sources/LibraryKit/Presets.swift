import Foundation

// Presets («Ваши пресеты», increment 6): named sets of one wallpaper's property values and
// playback options, kept in the library (schema 6). A preset belongs to one item; its name is
// unique for that item (case ignored in every script). The library only keeps them: what a preset
// holds that the wallpaper does not declare is the window's business (it skips and names such
// values when the preset is loaded).
//
// Also here: «Применить ко всем обоям», which copies one wallpaper's shared options (the
// options of the increment 6 table plus scaling and flip; `PlaybackOptions.sharedPart`) to the
// saved settings of every wallpaper of the library in one transaction. A wallpaper's own
// properties are never copied to another.

/// One saved preset of a wallpaper.
public struct Preset: Codable, Sendable, Equatable {
    public var id: Int64
    public var itemKey: String
    public var name: String
    public var properties: [String: PropertyValue]
    /// The loudness, 0 to 1; nil when the preset does not set it.
    public var volume: Double?
    public var options: PlaybackOptions
    public var createdAt: Int64
    public var updatedAt: Int64

    public init(id: Int64 = 0, itemKey: String, name: String, properties: [String: PropertyValue] = [:], volume: Double? = nil,
                options: PlaybackOptions = PlaybackOptions(), createdAt: Int64 = 0, updatedAt: Int64 = 0) {
        self.id = id
        self.itemKey = itemKey
        self.name = name
        self.properties = properties
        self.volume = volume
        self.options = options
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    /// The most presets one wallpaper keeps.
    public static let maximumPerItem = 200
    /// The most property values one preset holds.
    public static let maximumProperties = 500
    /// The longest text value of a property, in bytes.
    public static let maximumTextBytes = 4096
}

extension LibraryStore {
    static func preset(from row: SQLRow) -> Preset {
        Preset(id: row.int("id") ?? 0, itemKey: row.string("item_key") ?? "", name: row.string("name") ?? "",
               properties: JSONText.decode([String: PropertyValue].self, from: row.string("properties")) ?? [:],
               volume: row.double("volume"),
               options: JSONText.decode(PlaybackOptions.self, from: row.string("options")) ?? PlaybackOptions(),
               createdAt: row.int("created_at") ?? 0, updatedAt: row.int("updated_at") ?? 0)
    }

    /// The presets of one wallpaper, by name (Russian order is the window's; here by the name's
    /// key, which is stable).
    public func presets(itemKey: String) throws -> [Preset] {
        try locked {
            try database.query("SELECT * FROM presets WHERE item_key = ? ORDER BY name COLLATE NOCASE, id", [.text(itemKey)]).map(LibraryStore.preset(from:))
        }
    }

    /// The preset of this name of a wallpaper, case ignored; nil when there is none.
    public func preset(itemKey: String, name: String) throws -> Preset? {
        try locked {
            let wanted = LibraryStore.playlistNameKey(name)
            return try database.query("SELECT * FROM presets WHERE item_key = ?", [.text(itemKey)]).map(LibraryStore.preset(from:))
                .first { LibraryStore.playlistNameKey($0.name) == wanted }
        }
    }

    /// Checks what a preset may hold: the same rules as the saved settings of an item.
    static func validatePreset(properties: [String: PropertyValue], volume: Double?, options: PlaybackOptions) throws {
        if let volume, !(volume >= 0 && volume <= 1) {
            throw LibraryError.invalid("the volume must be between 0 and 1")
        }
        guard properties.count <= Preset.maximumProperties else {
            throw LibraryError.invalid("a preset holds at most \(Preset.maximumProperties) property values")
        }
        for (name, value) in properties {
            if name.isEmpty || name.utf8.count > 200 { throw LibraryError.invalid("a property name must be 1 to 200 bytes") }
            switch value {
            case .number(let number) where !number.isFinite:
                throw LibraryError.invalid("the value of \(name) is not a finite number")
            case .string(let text) where text.utf8.count > Preset.maximumTextBytes:
                throw LibraryError.invalid("the value of \(name) is longer than \(Preset.maximumTextBytes) bytes")
            default:
                break
            }
        }
        try options.validate()
    }

    /// Saves a preset under a name. A preset of the same name (case ignored) is replaced and
    /// `replaced` says so. Returns the preset as it is stored.
    @discardableResult
    public func savePreset(itemKey: String, name: String, properties: [String: PropertyValue], volume: Double?,
                           options: PlaybackOptions) throws -> (preset: Preset, replaced: Bool) {
        try locked {
            _ = try requireItem(key: itemKey)
            let name = try LibraryStore.validName(name, what: "a preset")
            try LibraryStore.validatePreset(properties: properties, volume: volume, options: options)
            let moment = nowSeconds
            return try database.transaction { () -> (preset: Preset, replaced: Bool) in
                let wanted = LibraryStore.playlistNameKey(name)
                let existing = try database.query("SELECT id, name FROM presets WHERE item_key = ?", [.text(itemKey)])
                if let row = existing.first(where: { LibraryStore.playlistNameKey($0.string("name") ?? "") == wanted }), let id = row.int("id") {
                    try database.run("UPDATE presets SET name = ?, properties = ?, volume = ?, options = ?, updated_at = ? WHERE id = ?",
                                     [.text(name), .text(JSONText.encode(properties)), .optional(volume), .text(JSONText.encode(options)),
                                      .integer(moment), .integer(id)])
                    let created = try database.scalarInt("SELECT created_at FROM presets WHERE id = ?", [.integer(id)]) ?? moment
                    return (Preset(id: id, itemKey: itemKey, name: name, properties: properties, volume: volume, options: options,
                                   createdAt: created, updatedAt: moment), true)
                }
                guard existing.count < Preset.maximumPerItem else {
                    throw LibraryError.invalid("a wallpaper keeps at most \(Preset.maximumPerItem) presets")
                }
                try database.run("""
                    INSERT INTO presets(item_key, name, properties, volume, options, created_at, updated_at) VALUES(?, ?, ?, ?, ?, ?, ?)
                    """, [.text(itemKey), .text(name), .text(JSONText.encode(properties)), .optional(volume), .text(JSONText.encode(options)),
                          .integer(moment), .integer(moment)])
                return (Preset(id: database.lastInsertRowID, itemKey: itemKey, name: name, properties: properties, volume: volume, options: options,
                               createdAt: moment, updatedAt: moment), false)
            }
        }
    }

    /// Deletes the preset of this name of a wallpaper; throws `notFound` when there is none.
    public func deletePreset(itemKey: String, name: String) throws {
        try locked {
            guard let found = try preset(itemKey: itemKey, name: name) else {
                throw LibraryError.notFound("no preset named \(name) for \(itemKey)")
            }
            try database.run("DELETE FROM presets WHERE id = ?", [.integer(found.id)])
        }
    }

    /// «Применить ко всем обоям»: the shared part of `options` (rate, the colour switch and its
    /// sliders, the filter and its strength, parallax, scaling, flip) becomes the saved value of
    /// every wallpaper of the library, exactly, a name left at its default included. The
    /// loudness, the colour of the bars, the frame-rate limit, the sound, the network switch, the
    /// engine and the wallpaper's own properties stay as each wallpaper has them. One
    /// transaction: all or nothing. Returns the number of wallpapers whose saved options changed.
    @discardableResult
    public func applyOptionsToAll(_ options: PlaybackOptions) throws -> Int {
        try locked {
            let shared = options.sharedPart
            try shared.validate()
            let moment = nowSeconds
            return try database.transaction { () -> Int in
                var changed = 0
                for row in try database.query("SELECT key FROM items ORDER BY key") {
                    guard let key = row.string("key") else { continue }
                    let current = try database.query("SELECT options FROM item_settings WHERE item_key = ?", [.text(key)]).first
                    let before = current.flatMap { JSONText.decode(PlaybackOptions.self, from: $0.string("options")) } ?? PlaybackOptions()
                    let after = before.replacingSharedPart(with: shared)
                    guard after != before else { continue }
                    if current == nil {
                        try database.run("""
                            INSERT INTO item_settings(item_key, properties, volume, network_allowed, updated_at, muted, options, engine)
                            VALUES(?, '{}', NULL, 0, ?, NULL, ?, NULL)
                            """, [.text(key), .integer(moment), .text(JSONText.encode(after))])
                    } else {
                        try database.run("UPDATE item_settings SET options = ?, updated_at = ? WHERE item_key = ?",
                                         [.text(JSONText.encode(after)), .integer(moment), .text(key)])
                    }
                    changed += 1
                }
                return changed
            }
        }
    }
}
