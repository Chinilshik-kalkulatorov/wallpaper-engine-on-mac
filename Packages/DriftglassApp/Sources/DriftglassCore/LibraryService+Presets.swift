import Foundation
import LibraryKit

// The library side of increment 6: presets («Ваши пресеты»), «Применить ко всем обоям», and
// what the library knows of a wallpaper as a Workshop file (the details of the panel).

/// One saved preset as the window shows it.
public struct PresetInfo: Sendable, Equatable {
    public var name: String
    public var properties: [String: PropertyValue]
    /// The playback options it holds, the loudness included.
    public var options: OptionValues

    public init(name: String, properties: [String: PropertyValue] = [:], options: OptionValues = OptionValues()) {
        self.name = name
        self.properties = properties
        self.options = options
    }
}

/// What the panel shows of a wallpaper as a Workshop file, like the panel of the Windows version:
/// author, type and size, tags with the content rating, favourite.
public struct WorkshopDetails: Sendable, Equatable {
    public var workshopID: String
    /// The author's public Steam id, when the Web API named one.
    public var author: String?
    /// The size on disk of a wallpaper that is here, the Workshop's size otherwise.
    public var sizeBytes: Int64?
    /// The tags in the item's order, the content rating left out.
    public var tags: [String]
    /// `Everyone`, `Questionable`, `Mature`, as the item or the Workshop writes it.
    public var contentRating: String?
    public var isFavourite: Bool
    /// When the Workshop says the file was last updated (seconds since 1970).
    public var updated: Int64?

    public init(workshopID: String, author: String? = nil, sizeBytes: Int64? = nil, tags: [String] = [], contentRating: String? = nil,
                isFavourite: Bool = false, updated: Int64? = nil) {
        self.workshopID = workshopID
        self.author = author
        self.sizeBytes = sizeBytes
        self.tags = tags
        self.contentRating = contentRating
        self.isFavourite = isFavourite
        self.updated = updated
    }
}

extension LibraryService {
    static func presetInfo(_ preset: Preset) -> PresetInfo {
        PresetInfo(name: DisplayText.clean(preset.name, limit: 200), properties: windowValues(preset.properties),
                   options: optionValues(preset.options, volume: preset.volume))
    }

    static func workshopDetails(_ item: LibraryItem, store: LibraryStore) throws -> WorkshopDetails? {
        guard item.origin == .workshop, let id = item.workshopID else { return nil }
        let metadata = try store.metadata(workshopID: id)
        let rating = item.contentRating ?? metadata?.contentRating
        let ratings = Set(WorkshopFileDetails.ratingTags)
        var tags = item.tags.isEmpty ? (metadata?.tags ?? []) : item.tags
        tags = tags.map { DisplayText.clean($0, limit: 60) }.filter { !$0.isEmpty && !ratings.contains($0.lowercased()) }
        return WorkshopDetails(workshopID: id, author: metadata?.creator, sizeBytes: item.filesPresent ? item.sizeBytes : metadata?.fileSize,
                               tags: tags, contentRating: rating.map { DisplayText.clean($0, limit: 40) }, isFavourite: item.isFavourite,
                               updated: metadata?.timeUpdated)
    }

    public func presets(key: String) throws -> [PresetInfo] {
        try store().presets(itemKey: key).map(LibraryService.presetInfo)
    }

    /// Saves a preset; true when one of that name was replaced.
    @discardableResult
    public func savePreset(key: String, name: String, properties: [String: PropertyValue], options: OptionValues) throws -> Bool {
        try store().savePreset(itemKey: key, name: name, properties: LibraryService.libraryValues(properties), volume: options.volume,
                               options: LibraryService.playbackOptions(options)).replaced
    }

    public func deletePreset(key: String, name: String) throws {
        try store().deletePreset(itemKey: key, name: name)
    }

    /// «Применить ко всем обоям»: the shared options of this set become every wallpaper's; returns
    /// how many wallpapers changed.
    public func applyOptionsToAll(_ options: OptionValues) throws -> Int {
        try store().applyOptionsToAll(LibraryService.playbackOptions(options))
    }

    /// Every item key of the library (what «Применить ко всем обоям» touched).
    public func allKeys() throws -> [String] {
        try store().search(ItemQuery()).map(\.key)
    }
}
