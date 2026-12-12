import Foundation
import LibraryKit

// What the window shows of the library. The library itself (the database, the imported folders,
// the Steam bridge, the Workshop metadata) is LibraryKit; `LibraryService` is the one place that
// talks to it, and everything here is plain values that the window draws.

/// The kind of a wallpaper item, as the library records it.
public enum ItemKind: String, Sendable, CaseIterable {
    case scene, video, web, application, preset, unknown

    public init(name: String) {
        self = ItemKind(rawValue: name.lowercased()) ?? .unknown
    }
}

/// One tile of the grid: a wallpaper the library holds, or one it knows about and does not have
/// yet (a row of a wanted list, or a wallpaper whose copy was deleted).
public struct LibraryEntry: Sendable, Equatable, Identifiable {
    public enum Origin: String, Sendable {
        /// A Workshop item (the key is its Workshop id).
        case workshop
        /// A stock wallpaper of the base installation.
        case stock
        /// Anything the owner added himself: an item folder or a video file.
        case local
    }

    /// The item key of the library.
    public let id: String
    public var key: String { id }
    public let title: String
    public let kind: ItemKind
    public let origin: Origin
    public let workshopID: String?
    /// The folder the agent is given in `set`; nil while the files are not in the library.
    public let folderPath: String?
    /// The preview inside the item, or the cached Workshop preview of an item that is not here.
    public let previewPath: String?
    public let tags: [String]
    public let isFavourite: Bool
    public let isPresent: Bool
    /// On disk for a wallpaper that is here; what the Workshop reports for one that is not
    /// (nil until its metadata was fetched).
    public let sizeBytes: Int64?
    /// What the library found wrong with the item (WEKit's words), when something is.
    public let note: String?
    /// The Workshop answered "not found" for it: removed, hidden, private or friends-only.
    public let notPublic: Bool
    /// The owner saved something for it: property values, a sound choice or the network permission.
    public let hasSavedSettings: Bool
    /// The video file of a video wallpaper that is here and has no preview picture: the grid
    /// shows a frame of it instead. Nil for everything else.
    public let videoPath: String?
    /// Increment 11: the state of the subscription as the library knows it (`subscribed`,
    /// `pending-subscribe`, `pending-unsubscribe`, `unsubscribed`, `gone`); nil for what is no
    /// subscription.
    public var subscriptionState: String? = nil
    /// What the Steam client is doing about this wallpaper, or what Steam said about it («ждёт
    /// Steam», «Steam скачивает», «отписано в Steam», «нет доступа в Steam»); nil otherwise.
    public var clientNote: String? = nil
    /// Round 3: the badge «Обновление» (or «удалено из Мастерской, копия сохранена») of a present
    /// Workshop item, with what to do in the tooltip; nil without a mark.
    public var updateBadge: String? = nil
    public var updateNote: String? = nil
    /// Round 2 of increment 11, for the strip of marks on the tile: the Workshop's tag Approved,
    /// and a resolution tag for a portrait display.
    public var isApproved = false
    public var isPortrait = false
    /// 1.1.1 touch-up: the author removed it from the Workshop; the copy here is the only one
    /// (the library's mark «удалено из Мастерской, копия сохранена»). The tile carries a red mark.
    public var isGoneFromWorkshop: Bool { updateBadge == UpdateMark.goneText }

    /// «Отписаться» is offered: the owner is subscribed, or asked to be.
    public var isSubscribed: Bool { subscriptionState == "subscribed" || subscriptionState == "pending-subscribe" }

    public init(id: String, title: String, kind: ItemKind, origin: Origin, workshopID: String?, folderPath: String?,
                previewPath: String?, tags: [String], isFavourite: Bool, isPresent: Bool, sizeBytes: Int64?, note: String?,
                notPublic: Bool = false, hasSavedSettings: Bool = false, videoPath: String? = nil) {
        self.videoPath = videoPath
        self.id = id
        self.title = title
        self.kind = kind
        self.origin = origin
        self.workshopID = workshopID
        self.folderPath = folderPath
        self.previewPath = previewPath
        self.tags = tags
        self.isFavourite = isFavourite
        self.isPresent = isPresent
        self.sizeBytes = sizeBytes
        self.note = note
        self.notPublic = notPublic
        self.hasSavedSettings = hasSavedSettings
    }

    /// The console line that makes Steam download this wallpaper; nil for what is no Workshop item.
    public var downloadCommand: String? {
        guard !isPresent, let workshopID else { return nil }
        return SteamCommands.item(workshopID)
    }
}

/// What the grid is narrowed to and how it is ordered.
public struct LibraryFilter: Sendable, Equatable {
    public enum Presence: Int, Sendable, CaseIterable { case all, present, missing }
    /// `size` and `updated` (increment 6): largest first (the Workshop's size for a wallpaper
    /// that is not here), and most recently updated in the Workshop first.
    public enum Sort: Int, Sendable, CaseIterable { case title, added, recent, size, updated }

    /// Searched in the full-text index of the library (title, description, tags).
    public var text = ""
    public var kind: ItemKind?
    public var favouritesOnly = false
    public var collection: String?
    /// 1.1.1 touch-up (the owner's word, 11 Dec: playlists are places): what the grid of
    /// «Установлено» shows. «Главная»: the wallpapers in no saved playlist (one put into a
    /// playlist leaves it); «Все обои»: every one; a playlist: its wallpapers.
    public enum Place: Sendable, Equatable, Hashable {
        case main, all
        case playlist(String)

        public var playlistName: String? {
            if case .playlist(let name) = self { return name }
            return nil
        }
    }
    public var place: Place = .main
    public var presence: Presence = .all
    public var sort: Sort = .title
    /// Only this content rating (`Everyone`, `Questionable`, `Mature`); nil for any.
    public var rating: String?

    public init() {}

    /// True when anything but the order narrows the list.
    public var isNarrowing: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || kind != nil || favouritesOnly || collection != nil || place.playlistName != nil
            || presence != .all || rating != nil
    }
}

/// A collection of the owner with the keys of its wallpapers.
public struct CollectionInfo: Sendable, Equatable {
    public let name: String
    public let keys: [String]

    public init(name: String, keys: [String]) {
        self.name = name
        self.keys = keys
    }

    public var count: Int { keys.count }
    public func contains(_ key: String) -> Bool { keys.contains(key) }
}

/// Whether the library holds the Wallpaper Engine base files (depot 431961) that scenes need.
public enum BaseState: Sendable, Equatable {
    case present
    case missing
    /// Taken from a Steam download that showed no end signal; the text says why (LibraryKit's words).
    case provisional(String)

    public var isUsable: Bool { self != .missing }
}

/// Everything one reading of the library gives the window.
public struct LibrarySnapshot: Sendable, Equatable {
    /// The wallpapers the filter lets through, in the chosen order.
    public var entries: [LibraryEntry] = []
    /// Every wallpaper the library knows, with or without files.
    public var totalCount = 0
    public var presentCount = 0
    public var missingCount = 0
    public var collections: [CollectionInfo] = []
    /// The playlists of the library with their wallpapers in order.
    public var playlists: [PlaylistInfo] = []
    public var base: BaseState = .missing
    public var freeBytes: Int64?
    public var floorBytes: Int64 = 0
    /// Round 2 of increment 11: the page of «Установлено» this reading is, when it is one.
    public var installed: InstalledPageInfo?
    /// The item keys of each display's playlist, by display key (the strip of the bottom bar).
    public var stripKeys: [String: [String]] = [:]

    public init() {}
}

/// What a reading of «Установлено» is asked for besides the search field, «Избранные» and the
/// collection: the state of the filter column with its order, and the page.
public struct InstalledPageRequest: Sendable, Equatable {
    public var filter: InstalledFilter
    public var page: Int
    public var perPage: Int

    public init(filter: InstalledFilter = InstalledFilter(), page: Int = 1, perPage: Int = InstalledPageSize.standard) {
        self.filter = filter
        self.page = page
        self.perPage = perPage
    }
}

/// What a reading of «Установлено» says about itself: «Фильтры (N из M)», the pages.
public struct InstalledPageInfo: Sendable, Equatable {
    /// N: what the filter column, the search field and «Избранные» leave.
    public var filteredCount = 0
    /// M: every wallpaper of the library (of the collection, when one is chosen).
    public var totalCount = 0
    public var page = 1
    public var pageCount = 1
    public var perPage = InstalledPageSize.standard
    /// How many wallpapers have a score at all (the order «Рейтинг» means something only then).
    public var ratedCount = 0
    public var isFiltering = false
    /// The Workshop's score (0 to 5) of the wallpapers of the page that have one, by key.
    public var starRatings: [String: Double] = [:]

    public init(filteredCount: Int = 0, totalCount: Int = 0, page: Int = 1, pageCount: Int = 1, perPage: Int = InstalledPageSize.standard,
                ratedCount: Int = 0, isFiltering: Bool = false, starRatings: [String: Double] = [:]) {
        self.filteredCount = filteredCount
        self.totalCount = totalCount
        self.page = page
        self.pageCount = pageCount
        self.perPage = perPage
        self.ratedCount = ratedCount
        self.isFiltering = isFiltering
        self.starRatings = starRatings
    }
}

/// The two console commands of the Steam client the owner needs. The numbers are the application
/// (431960, Wallpaper Engine) and the depot of its base files (431961).
public enum SteamCommands {
    public static let appID = "431960"
    public static let baseDepotID = "431961"
    public static let base = "download_depot \(appID) \(baseDepotID)"
    /// The address that opens the console tab of the Steam client.
    public static let consoleAddress = "steam://open/console"

    public static func item(_ workshopID: String) -> String { "workshop_download_item \(appID) \(workshopID)" }

    /// One line per id, each ended by a line break, in the order given and without repeats.
    public static func lines(for workshopIDs: [String]) -> String {
        var seen = Set<String>()
        return workshopIDs.filter { seen.insert($0).inserted }.map { item($0) + "\n" }.joined()
    }
}

/// Text from a file or from another program made safe to show.
public enum DisplayText {
    /// Control characters, line separators and the characters that reorder text for display become
    /// spaces; runs of spaces collapse; at most `limit` characters.
    public static func clean(_ text: String, limit: Int = 200) -> String {
        var scalars = String.UnicodeScalarView()
        var lastWasSpace = true
        for scalar in text.unicodeScalars {
            let value = scalar.value
            let hostile = value < 0x20 || (0x7F...0x9F).contains(value) || value == 0x2028 || value == 0x2029
                || (0x202A...0x202E).contains(value) || (0x2066...0x2069).contains(value)
            let isSpace = hostile || scalar == " "
            if isSpace {
                if !lastWasSpace { scalars.append(" ") }
            } else {
                scalars.append(scalar)
            }
            lastWasSpace = isSpace
        }
        var result = String(scalars)
        if result.hasSuffix(" ") { result.removeLast() }
        if result.count > limit { result = String(result.prefix(max(1, limit) - 1)) + "…" }
        return result
    }

    /// A label of a wallpaper's own making as plain text: Wallpaper Engine lets a label carry simple
    /// HTML (`<b>Display</b>`, `<br>`), which is taken out, and the few entities are resolved.
    /// Only what looks like a tag is taken for one: `<` followed by a letter, or by `/` or `!` and
    /// a letter or dash, up to the next `>`. "Size (<5 or >10)" stays as it was written.
    public static func plainLabel(_ text: String, limit: Int = 120) -> String {
        let characters = Array(text)
        var plain = ""
        var index = 0
        func opensTag(at start: Int) -> Bool {
            guard start + 1 < characters.count else { return false }
            let next = characters[start + 1]
            if next.isASCII, next.isLetter { return true }
            guard next == "/" || next == "!", start + 2 < characters.count else { return false }
            let after = characters[start + 2]
            return after.isASCII && (after.isLetter || after == "-")
        }
        while index < characters.count {
            let character = characters[index]
            if character == "<", opensTag(at: index), let close = characters[index...].firstIndex(of: ">") {
                plain.append(" ")
                index = close + 1
                continue
            }
            plain.append(character)
            index += 1
        }
        for (entity, character) in [("&nbsp;", " "), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&amp;", "&")] {
            plain = plain.replacingOccurrences(of: entity, with: character)
        }
        return clean(plain, limit: limit)
    }

    /// Titles in the order of a Russian interface whatever the system language is: Cyrillic first,
    /// case ignored, digits compared as numbers.
    public static func titleOrder(_ left: String, _ right: String) -> ComparisonResult {
        left.compare(right, options: [.caseInsensitive, .numeric], range: nil, locale: Locale(identifier: "ru"))
    }
}
