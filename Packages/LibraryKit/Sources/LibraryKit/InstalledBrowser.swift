import Foundation
import WEKit

// The tab «Установлено» as Wallpaper Engine keeps it (schema 8, round 2 of 1.0.0): the filter
// column with its groups, six sort orders with a direction, pages of 50, 100 or 200 and three
// tile sizes. The state lives in `meta` under Wallpaper Engine's own names:
//
//   browser.filterinfo.installed   JSON in the shape of `general.browser.filterinfo.installed`
//   browser.viewiconsize           small | medium | large
//   browser.resultsperpage         50 | 100 | 200
//
// Source of the shape, the names and the rules: the interface code of Wallpaper Engine 2.8.42 as
// read by the research of 2026-12-01 (`content/reports/research11/behaviour/report.txt`) and the
// key names of a real `config.json` of that version.
//
// How the filter works there, and here: a box that is switched off hides the wallpapers that
// carry its tag. A wallpaper without a tag of a group is never hidden by that group. «Показать
// только» (the utility tags) is the other way round: a tag that is asked for must be there.
// The age rating of a wallpaper is the strictest one that its `project.json` or the Workshop's
// tags name (`InstalledFacts.strictestRating`): a wallpaper the Workshop tags Mature is hidden by
// the box Mature also when its own file says Everyone.

/// The size of the tiles (`browser.viewiconsize`, «Вид ▸»).
public enum TileSize: String, Codable, Sendable, CaseIterable {
    case small, medium, large

    public static let metaKey = "browser.viewiconsize"
}

/// How many tiles a page of «Установлено» holds (`browser.resultsperpage`).
public enum InstalledPageSize {
    public static let metaKey = "browser.resultsperpage"
    public static let choices = [50, 100, 200]
    public static let standard = 100
}

/// The filter and sort state of «Установлено», in Wallpaper Engine's shape.
public struct InstalledFilter: Sendable, Equatable {
    public static let metaKey = "browser.filterinfo.installed"
    /// The largest text the store takes for the state.
    public static let maximumBytes = 65_536

    /// The six orders of the list. Not descending means: `name` from the beginning of the
    /// alphabet (as a Russian interface orders names, and as the window has ordered them since
    /// 0.2: Cyrillic before Latin, case ignored, numbers by value); `favorite` favourites
    /// first; `rating` the best first; `filesize` the largest first; `subscriptiondate` and
    /// `updatedate` the newest first. Descending turns each of them round. Ties go by name.
    public enum Sort: String, Codable, Sendable, CaseIterable {
        case name, rating, favorite, filesize, subscriptiondate, updatedate
    }

    /// The groups of check boxes. `presencetags` is Driftglass's own («Загруженные / Не
    /// загруженные»); the others are Wallpaper Engine's.
    public enum Group: String, Codable, Sendable, CaseIterable {
        case categorytags, typetags, ratingtags, resolutiontags, sourcetags, tags, presencetags

        /// The boxes of the group in the order Wallpaper Engine shows them.
        public var names: [String] {
            switch self {
            case .categorytags: return ["Wallpaper", "Preset"]
            case .typetags: return ["Scene", "Video", "Web", "Application"]
            case .ratingtags: return ["Everyone", "Questionable", "Mature"]
            case .resolutiontags: return WorkshopFilterDefaults.resolutions
            case .sourcetags: return ["Official", "Workshop", "Local"]
            case .tags: return WorkshopFilterDefaults.genres
            case .presencetags: return ["Downloaded", "Missing"]
            }
        }
    }

    /// «Показать только»: 0 not asked for, 1 the tag must be there, 2 it must not (Wallpaper
    /// Engine's code knows 2; its window never sets it). Wallpaper Engine forgets these three at
    /// every start (`clearingUtilityTags`).
    public static let utilityNames = ["Approved", "Audio responsive", "Customizable"]

    public var sort: Sort = .name
    public var descending = false
    /// Wallpaper Engine's `type`, a text without a control in its window; kept as it is.
    public var type = ""
    public var categorytags: [String: Bool]
    public var typetags: [String: Bool]
    public var ratingtags: [String: Bool]
    public var resolutiontags: [String: Bool]
    public var sourcetags: [String: Bool]
    public var tags: [String: Bool]
    public var utilitytags: [String: Int] = [:]
    public var presencetags: [String: Bool]
    /// Members of the stored object this version does not know, kept as they are.
    var others: [JSONObjectPair] = []

    /// Wallpaper Engine's state of a fresh installation: everything shown, by name, ascending.
    public init() {
        func all(_ group: Group) -> [String: Bool] { Dictionary(uniqueKeysWithValues: group.names.map { ($0, true) }) }
        categorytags = all(.categorytags)
        typetags = all(.typetags)
        ratingtags = all(.ratingtags)
        resolutiontags = all(.resolutiontags)
        sourcetags = all(.sourcetags)
        tags = all(.tags)
        presencetags = all(.presencetags)
    }

    public subscript(group: Group) -> [String: Bool] {
        get {
            switch group {
            case .categorytags: return categorytags
            case .typetags: return typetags
            case .ratingtags: return ratingtags
            case .resolutiontags: return resolutiontags
            case .sourcetags: return sourcetags
            case .tags: return tags
            case .presencetags: return presencetags
            }
        }
        set {
            switch group {
            case .categorytags: categorytags = newValue
            case .typetags: typetags = newValue
            case .ratingtags: ratingtags = newValue
            case .resolutiontags: resolutiontags = newValue
            case .sourcetags: sourcetags = newValue
            case .tags: tags = newValue
            case .presencetags: presencetags = newValue
            }
        }
    }

    /// Whether a box is on. A name the state does not hold is on.
    public func isOn(_ group: Group, _ name: String) -> Bool { self[group][name] ?? true }

    /// True when the state hides anything: a box that is off, or a utility tag that is asked for.
    /// (The window then writes «Фильтры (N из M)».) The order does not count.
    public var isFiltering: Bool {
        // 1.1.1 touch-up (review fix): the hidden Portrait boxes hide nothing more (those wallpapers
        // are never listed), so they do not make a filter.
        Group.allCases.contains { group in
            self[group].contains { name, on in !on && !(group == .resolutiontags && WorkshopFilterDefaults.isPortrait(name)) }
        } || utilitytags.values.contains { $0 != 0 }
    }

    /// «Сбросить фильтры»: everything shown again; the order and its direction stay.
    public func resettingFilters() -> InstalledFilter {
        var fresh = InstalledFilter()
        fresh.sort = sort
        fresh.descending = descending
        fresh.type = type
        fresh.others = others
        return fresh
    }

    /// The state as Wallpaper Engine has it after a start: the utility tags are forgotten.
    public func clearingUtilityTags() -> InstalledFilter {
        var copy = self
        copy.utilitytags = [:]
        return copy
    }

    // MARK: JSON

    /// The default state as one line of JSON without a single quote in it (it is written into an
    /// SQL text): exactly the members and values Wallpaper Engine 2.8.42 writes for a fresh
    /// installation.
    public static let defaultJSON: String = InstalledFilter().json

    /// Reads a state. Throws `invalid` for a text that is larger than `maximumBytes` or is not
    /// a JSON object. Inside the object the reading is forgiving: a member of the wrong type
    /// reads as its default, a box that is missing is on, an unknown order is `name`; unknown
    /// members are kept.
    public init(json: String) throws {
        guard json.utf8.count <= InstalledFilter.maximumBytes else {
            throw LibraryError.invalid("the filter state is larger than \(InstalledFilter.maximumBytes) bytes")
        }
        guard let parsed = try? JSONValue.parse(json), let object = parsed.objectValue else {
            throw LibraryError.invalid("the filter state must be a JSON object")
        }
        self.init(object: object)
    }

    init(object: JSONObject) {
        self.init()
        for (key, value) in object.pairs {
            switch key {
            case "sort":
                sort = value.stringValue.flatMap { Sort(rawValue: $0.lowercased()) } ?? .name
            case "descending":
                descending = value.looseBool ?? false
            case "type":
                type = String((value.stringValue ?? "").prefix(64))
            case "utilitytags":
                guard let members = value.objectValue else { continue }
                for (name, state) in members.pairs.prefix(64) where name.utf8.count <= 64 {
                    switch state {
                    case .bool(let on): utilitytags[name] = on ? 1 : 0
                    default:
                        if let number = state.looseDouble, let whole = Int(exactly: number), (0...2).contains(whole) { utilitytags[name] = whole }
                    }
                }
            default:
                if let group = Group(rawValue: key) {
                    guard let members = value.objectValue else { continue }
                    var boxes = self[group]
                    for (name, state) in members.pairs.prefix(256) where name.utf8.count <= 64 {
                        if let on = state.looseBool { boxes[name] = on }
                    }
                    self[group] = boxes
                } else if others.count < 32, key.utf8.count <= 64 {
                    others.append(JSONObjectPair(key: key, value: value))
                }
            }
        }
        utilitytags = utilitytags.filter { $0.value != 0 }
    }

    /// The state as JSON on one line: Wallpaper Engine's members in its order (by name), then
    /// `presencetags` when one of its boxes is off (a state that hides nothing by it is exactly
    /// Wallpaper Engine's shape), then the members this version does not know.
    public var json: String {
        func boxes(_ group: Group) -> JSONValue {
            let held = self[group]
            let members: [(String, JSONValue)] = held.keys.sorted().map { ($0, JSONValue.bool(held[$0] ?? true)) }
            return .object(JSONObject(members))
        }
        let asked: [(String, JSONValue)] = utilitytags.filter { $0.value != 0 }.sorted { $0.key < $1.key }.map { ($0.key, JSONValue.int(Int64($0.value))) }
        var pairs: [(String, JSONValue)] = [
            ("categorytags", boxes(.categorytags)),
            ("descending", .bool(descending)),
            ("ratingtags", boxes(.ratingtags)),
            ("resolutiontags", boxes(.resolutiontags)),
            ("sort", .string(sort.rawValue)),
            ("sourcetags", boxes(.sourcetags)),
            ("tags", boxes(.tags)),
            ("type", .string(type)),
            ("typetags", boxes(.typetags)),
            ("utilitytags", .object(JSONObject(asked))),
        ]
        if presencetags.values.contains(false) { pairs.append(("presencetags", boxes(.presencetags))) }
        let taken = Set(pairs.map(\.0))
        for other in others where !taken.contains(other.key) { pairs.append((other.key, other.value)) }
        return JSONValue.object(JSONObject(pairs)).serialized(pretty: false)
    }

    // MARK: Matching

    private static func lowered(_ boxes: [String: Bool]) -> [String: Bool] {
        // Two spellings of one tag: off wins, whatever order the dictionary gives them in.
        var result: [String: Bool] = [:]
        for (name, on) in boxes { result[name.lowercased()] = (result[name.lowercased()] ?? true) && on }
        return result
    }

    /// Whether the state shows a wallpaper.
    public func accepts(_ facts: InstalledFacts) -> Bool {
        if categorytags[facts.category] == false { return false }
        if let type = facts.typeTag, typetags[type] == false { return false }
        if let rating = facts.ratingTag, ratingtags[rating] == false { return false }
        if sourcetags[facts.sourceTag] == false { return false }
        if presencetags[facts.filesPresent ? "Downloaded" : "Missing"] == false { return false }
        let own = Set(facts.tags.map { $0.lowercased() })
        if tags.values.contains(false) || resolutiontags.values.contains(false) {
            let genres = InstalledFilter.lowered(tags)
            let resolutions = InstalledFilter.lowered(resolutiontags)
            for tag in own where genres[tag] == false || resolutions[tag] == false { return false }
        }
        for (name, state) in utilitytags where state != 0 {
            let lower = name.lowercased()
            let has = own.contains(lower) || (lower == "audio responsive" && facts.audioResponsive) || (lower == "customizable" && facts.customizable)
            if state == 1, !has { return false }
            if state == 2, has { return false }
        }
        return true
    }

    private static let nameLocale = Locale(identifier: "ru")
    private static let nameOptions: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive, .widthInsensitive, .numeric]

    /// Hyphens, dashes and apostrophes, which the name order passes over (1.1.1 touch-up,
    /// 2026-12-11), as the "word sort" of Windows does: «-Tomoe Rei» stands under «T», not
    /// before every other name.
    static let nameIgnored: Set<Unicode.Scalar> = ["\u{2D}", "\u{AD}", "\u{2010}", "\u{2011}", "\u{2012}", "\u{2013}", "\u{2014}",
                                                   "\u{2015}", "\u{2212}", "\u{27}", "\u{2019}"]

    /// The title as the name order reads it: without `nameIgnored`, without the spaces that
    /// leaves at the ends.
    static func sortingTitle(_ title: String) -> String {
        var scalars = String.UnicodeScalarView()
        let all = Array(title.unicodeScalars)
        for (index, scalar) in all.enumerated() {
            guard nameIgnored.contains(scalar) else {
                scalars.append(scalar)
                continue
            }
            // Between two digits the mark keeps them apart («1920-1080», «2026-12-11»), as a
            // space, so that the numeric order does not read them as one number.
            let before = scalars.last.map { CharacterSet.decimalDigits.contains($0) } ?? false
            let after = all[(index + 1)...].first { !nameIgnored.contains($0) }.map { CharacterSet.decimalDigits.contains($0) } ?? false
            if before && after { scalars.append(" ") }
        }
        return String(scalars).trimmingCharacters(in: .whitespaces)
    }

    static func nameOrder(_ left: InstalledFacts, _ right: InstalledFacts) -> ComparisonResult {
        let byTitle = sortingTitle(left.title).compare(sortingTitle(right.title), options: nameOptions, range: nil, locale: nameLocale)
        if byTitle != .orderedSame { return byTitle }
        let whole = left.title.compare(right.title, options: nameOptions, range: nil, locale: nameLocale)
        if whole != .orderedSame { return whole }
        return left.key < right.key ? .orderedAscending : (left.key == right.key ? .orderedSame : .orderedDescending)
    }

    /// The wallpapers in the order of the state (`Sort`). A wallpaper without a score comes after
    /// those with one, whatever the direction.
    public func ordered(_ facts: [InstalledFacts]) -> [InstalledFacts] {
        func primary(_ left: InstalledFacts, _ right: InstalledFacts) -> ComparisonResult {
            func larger<T: Comparable>(_ a: T, _ b: T) -> ComparisonResult { a > b ? .orderedAscending : (a < b ? .orderedDescending : .orderedSame) }
            switch sort {
            case .name: return .orderedSame
            case .favorite: return larger(left.isFavourite ? 1 : 0, right.isFavourite ? 1 : 0)
            case .filesize: return larger(left.sizeBytes, right.sizeBytes)
            case .subscriptiondate: return larger(left.subscribedAt, right.subscribedAt)
            case .updatedate: return larger(left.updatedAt, right.updatedAt)
            case .rating: return larger(left.starRating ?? -1, right.starRating ?? -1)
            }
        }
        return facts.sorted { left, right in
            if sort == .rating, (left.starRating == nil) != (right.starRating == nil) { return left.starRating != nil }
            var first = primary(left, right)
            if sort == .name { first = InstalledFilter.nameOrder(left, right) }
            if first != .orderedSame { return descending ? first == .orderedDescending : first == .orderedAscending }
            return InstalledFilter.nameOrder(left, right) == .orderedAscending
        }
    }
}

/// A JSON tree as an `Encodable`, so that Wallpaper Engine's own object can stand inside a
/// document as it is.
struct JSONValueBox: Encodable {
    var value: JSONValue

    func encode(to encoder: Encoder) throws {
        switch value {
        case .null:
            var container = encoder.singleValueContainer()
            try container.encodeNil()
        case .bool(let flag):
            var container = encoder.singleValueContainer()
            try container.encode(flag)
        case .int(let number):
            var container = encoder.singleValueContainer()
            try container.encode(number)
        case .double(let number):
            var container = encoder.singleValueContainer()
            try container.encode(number)
        case .string(let text):
            var container = encoder.singleValueContainer()
            try container.encode(text)
        case .array(let elements):
            var container = encoder.unkeyedContainer()
            for element in elements { try container.encode(JSONValueBox(value: element)) }
        case .object(let object):
            var container = encoder.container(keyedBy: Name.self)
            for (key, member) in object.pairs { try container.encode(JSONValueBox(value: member), forKey: Name(stringValue: key)) }
        }
    }

    struct Name: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }
}

/// Encodes as the object of `json` (Wallpaper Engine's shape), for documents that hold a state.
extension InstalledFilter: Encodable {
    public func encode(to encoder: Encoder) throws {
        let tree = (try? JSONValue.parse(json)) ?? .object(JSONObject())
        try JSONValueBox(value: tree).encode(to: encoder)
    }
}

/// What the filter and the orders of «Установлено» need to know about one wallpaper.
public struct InstalledFacts: Sendable, Equatable {
    /// 1.1.1 touch-up: a wallpaper for a portrait display (one of the Portrait resolution tags);
    /// «Установлено» does not list it (its files stay).
    public var isPortrait: Bool { tags.contains(where: WorkshopFilterDefaults.isPortrait) }

    public var key: String
    public var title: String
    /// WEKit's kind: scene, video, web, application, preset, unknown.
    public var kind: String
    /// For a preset: the kind of the wallpaper it builds on, when the library holds it.
    public var baseKind: String?
    public var origin: ItemOrigin
    /// The age rating: the strictest of what the wallpaper's `project.json` and the Workshop's
    /// record name (`strictestRating`); nil when neither names one.
    public var rating: String?
    /// The wallpaper's own tags and the Workshop's, together.
    public var tags: [String]
    public var filesPresent: Bool
    public var isFavourite: Bool
    public var sizeBytes: Int64
    /// The Workshop's score, 0 to 5; nil when it gave none (not rated yet, or never asked).
    public var starRating: Double?
    /// When the subscription began where Steam said so, else when the library first knew it.
    public var subscribedAt: Int64
    /// The Workshop's time of the last update where it is known, else the library's own.
    public var updatedAt: Int64
    /// The wallpaper declares that it reads the sound (`supportsaudioprocessing`).
    public var audioResponsive: Bool
    /// The wallpaper declares more than one property of its own.
    public var customizable: Bool

    public init(key: String, title: String = "", kind: String = "unknown", baseKind: String? = nil, origin: ItemOrigin = .workshop, rating: String? = nil,
                tags: [String] = [], filesPresent: Bool = true, isFavourite: Bool = false, sizeBytes: Int64 = 0, starRating: Double? = nil,
                subscribedAt: Int64 = 0, updatedAt: Int64 = 0, audioResponsive: Bool = false, customizable: Bool = false) {
        self.key = key
        self.title = title
        self.kind = kind
        self.baseKind = baseKind
        self.origin = origin
        self.rating = rating
        self.tags = tags
        self.filesPresent = filesPresent
        self.isFavourite = isFavourite
        self.sizeBytes = sizeBytes
        self.starRating = starRating
        self.subscribedAt = subscribedAt
        self.updatedAt = updatedAt
        self.audioResponsive = audioResponsive
        self.customizable = customizable
    }

    /// «Обои» or «Пресет».
    public var category: String { kind == "preset" ? "Preset" : "Wallpaper" }

    static func typeName(_ kind: String?) -> String? {
        switch kind {
        case "scene": return "Scene"
        case "video": return "Video"
        case "web": return "Web"
        case "application": return "Application"
        default: return nil
        }
    }

    /// The box of «Тип» the wallpaper falls under; a preset falls under the type of the
    /// wallpaper it builds on. nil: none (a kind that is not known is never hidden by «Тип»).
    public var typeTag: String? { InstalledFacts.typeName(kind == "preset" ? baseKind : kind) }

    /// The age ratings from the mildest to the strictest, as the boxes spell them.
    static let ratingNames = ["Everyone", "Questionable", "Mature"]

    /// The strictest age rating among these texts (Mature over Questionable over Everyone, case
    /// ignored); nil when none of them is a rating. A wallpaper whose `project.json` says
    /// Everyone while the Workshop tags it Mature is Mature: the box that is switched off must
    /// hide it whichever of the two says so.
    public static func strictestRating(_ names: [String?]) -> String? {
        var strictest: Int?
        for name in names {
            guard let name, let rank = ratingNames.firstIndex(where: { $0.caseInsensitiveCompare(name.trimmingCharacters(in: .whitespaces)) == .orderedSame }) else { continue }
            strictest = max(strictest ?? rank, rank)
        }
        return strictest.map { ratingNames[$0] }
    }

    /// The box of «Возрастной рейтинг»: the strictest of `rating` and of the ratings among
    /// `tags` (the Workshop names the rating as a tag). Stock wallpapers and own files without
    /// a rating count as Everyone, as in Wallpaper Engine; a Workshop row without one has none.
    public var ratingTag: String? {
        if let named = InstalledFacts.strictestRating([rating] + tags) { return named }
        return origin == .workshop ? nil : "Everyone"
    }

    /// The box of «Источник».
    public var sourceTag: String {
        switch origin {
        case .stock: return "Official"
        case .workshop: return "Workshop"
        case .local: return "Local"
        }
    }
}

/// What one page of «Установлено» is asked for.
public struct InstalledQuery: Sendable, Equatable {
    public var filter: InstalledFilter
    /// The search field; nil or empty: no search. Never stored.
    public var text: String?
    /// «Избранные»: only favourites. A filter of the moment, never stored.
    public var favouritesOnly = false
    /// Only the wallpapers of this collection.
    public var collection: String?
    /// 1.1.1 touch-up (the owner's word: playlists are places): only the wallpapers of this saved
    /// playlist.
    public var playlist: String?
    /// 1.1.1 touch-up: only the wallpapers that are in no saved playlist («Главная»: a wallpaper put
    /// into a playlist leaves it).
    public var outsidePlaylists = false
    /// Counted from 1. A page past the end is the last one.
    public var page = 1
    /// 50, 100 or 200.
    public var perPage = InstalledPageSize.standard

    public init(filter: InstalledFilter = InstalledFilter(), text: String? = nil, favouritesOnly: Bool = false, collection: String? = nil,
                playlist: String? = nil, outsidePlaylists: Bool = false, page: Int = 1, perPage: Int = InstalledPageSize.standard) {
        self.playlist = playlist
        self.outsidePlaylists = outsidePlaylists
        self.filter = filter
        self.text = text
        self.favouritesOnly = favouritesOnly
        self.collection = collection
        self.page = page
        self.perPage = perPage
    }
}

/// One page of «Установлено».
public struct InstalledListing: Sendable, Equatable {
    /// The wallpapers of the page, in order.
    public var items: [LibraryItem]
    /// The Workshop's score of the wallpapers of the page that have one, by key.
    public var starRatings: [String: Double]
    /// N of «Фильтры (N из M)»: what the filter, the search and «Избранные» leave.
    public var filteredCount: Int
    /// M: every wallpaper of the library (of the collection, when one was asked for).
    public var totalCount: Int
    /// The page shown, from 1.
    public var page: Int
    public var pageCount: Int
    public var perPage: Int
    /// How many wallpapers of the library have a score: the order «Рейтинг» says something
    /// only where this is not 0.
    public var ratedCount: Int
    /// Whether the state hides anything (`InstalledFilter.isFiltering`).
    public var isFiltering: Bool
}

extension LibraryStore {
    // MARK: The state

    /// The filter and sort state of «Установлено». A stored text that cannot be read gives the
    /// default state.
    public func installedFilter() throws -> InstalledFilter {
        try locked {
            guard let text = try meta(InstalledFilter.metaKey) else { return InstalledFilter() }
            return (try? InstalledFilter(json: text)) ?? InstalledFilter()
        }
    }

    public func setInstalledFilter(_ filter: InstalledFilter) throws {
        try locked { try setMeta(InstalledFilter.metaKey, filter.json) }
    }

    /// The state as JSON in Wallpaper Engine's shape.
    public func installedFilterInfo() throws -> String { try installedFilter().json }

    /// Stores a state given as JSON (`invalid` for a text that is not a JSON object or is too
    /// large). It is stored as this version writes it, with unknown members kept.
    public func setInstalledFilterInfo(_ json: String) throws {
        try setInstalledFilter(try InstalledFilter(json: json))
    }

    /// The size of the tiles; `medium` until it is chosen.
    public func tileSize() throws -> TileSize {
        try locked { try meta(TileSize.metaKey).flatMap { TileSize(rawValue: $0) } ?? .medium }
    }

    public func setTileSize(_ size: TileSize) throws {
        try locked { try setMeta(TileSize.metaKey, size.rawValue) }
    }

    /// The page size: 50, 100 or 200; 100 until it is chosen.
    public func resultsPerPage() throws -> Int {
        try locked {
            guard let stored = try meta(InstalledPageSize.metaKey).flatMap({ Int($0) }), InstalledPageSize.choices.contains(stored) else {
                return InstalledPageSize.standard
            }
            return stored
        }
    }

    public func setResultsPerPage(_ count: Int) throws {
        guard InstalledPageSize.choices.contains(count) else {
            throw LibraryError.invalid("a page holds \(InstalledPageSize.choices.map(String.init).joined(separator: ", ")) wallpapers")
        }
        try locked { try setMeta(InstalledPageSize.metaKey, String(count)) }
    }

    // MARK: The list

    /// The keys the search field finds: the words in title, description and tags (the full-text
    /// index), or the text anywhere in the title, or the key itself. nil: no search.
    private func keysMatching(text: String?) throws -> Set<String>? {
        let text = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !text.isEmpty else { return nil }
        let like = LibraryStore.likePattern(String(text.prefix(200)))
        var keys = Set(try database.query("SELECT key FROM items WHERE title LIKE ? ESCAPE '\\' OR key = ?", [.text(like), .text(text)]).compactMap { $0.string("key") })
        if let match = LibraryStore.ftsQuery(text) {
            keys.formUnion(try database.query("SELECT key FROM items_fts WHERE items_fts MATCH ?", [.text(match)]).compactMap { $0.string("key") })
        }
        return keys
    }

    /// What the filter needs to know about every wallpaper of the library (of a collection).
    public func installedFacts(collection: String? = nil, playlist: String? = nil, outsidePlaylists: Bool = false) throws -> [InstalledFacts] {
        try locked {
            var sql = """
                SELECT i.key, i.title, i.kind, i.origin, i.content_rating, i.tags, i.files_present, i.size_bytes, i.added_at, i.updated_at,
                       (f.item_key IS NOT NULL) AS is_favourite, m.tags AS meta_tags, m.file_size AS meta_size, m.star_rating, m.time_updated, m.content_rating AS meta_rating,
                       m.result AS meta_result, s.time_subscribed, d.kind AS base_kind,
                       CASE WHEN json_valid(i.scan_summary) THEN json_extract(i.scan_summary, '$.supportsAudioProcessing') END AS audio,
                       CASE WHEN json_valid(i.scan_summary) THEN json_extract(i.scan_summary, '$.propertyCount') END AS property_count
                FROM items i LEFT JOIN favourites f ON f.item_key = i.key
                     LEFT JOIN workshop_metadata m ON m.workshop_id = i.workshop_id
                     LEFT JOIN subscriptions s ON s.workshop_id = i.workshop_id
                     LEFT JOIN items d ON d.key = i.dependency
                """
            var parameters: [SQLValue] = []
            var conditions: [String] = []
            if let collection {
                let id = try collectionID(named: collection)
                conditions.append("EXISTS (SELECT 1 FROM collection_items ci WHERE ci.item_key = i.key AND ci.collection_id = ?)")
                parameters.append(.integer(id))
            }
            // 1.1.1 touch-up: a saved playlist as a place, and «Главная» (in no saved playlist).
            if let playlist {
                // By its id (a name is found with its case ignored); a playlist that is gone holds nothing.
                conditions.append("EXISTS (SELECT 1 FROM playlist_items pi WHERE pi.item_key = i.key AND pi.playlist_id = ?)")
                parameters.append(.integer(try findPlaylistID(named: playlist) ?? -1))
            }
            if outsidePlaylists {
                conditions.append("""
                    NOT EXISTS (SELECT 1 FROM playlist_items pi JOIN playlists p ON p.id = pi.playlist_id
                                WHERE pi.item_key = i.key AND p.kind = 'saved')
                    """)
            }
            if !conditions.isEmpty { sql += " WHERE " + conditions.joined(separator: " AND ") }
            return try database.query(sql + " ORDER BY i.key", parameters).map { row in
                var tags = JSONText.strings(row.string("tags"))
                let known = (row.int("meta_result") ?? 0) == 1
                // A record of a file gone from the Workshop keeps its tags: its portrait mark still
                // counts (1.1.1 touch-up, review fix: such a phone wallpaper stays hidden).
                for tag in JSONText.strings(row.string("meta_tags")) where !tags.contains(tag) && (known || WorkshopFilterDefaults.isPortrait(tag)) {
                    tags.append(tag)
                }
                let score = known ? row.double("star_rating").flatMap { $0 >= 0 ? $0 : nil } : nil
                // The rating: the strictest of the wallpaper's own and the Workshop's, also of a
                // record whose file has gone from the Workshop since (it keeps its tags).
                let rating = InstalledFacts.strictestRating([row.string("content_rating"), row.string("meta_rating")] + JSONText.strings(row.string("meta_tags")))
                return InstalledFacts(
                    key: row.string("key") ?? "", title: row.string("title") ?? "", kind: row.string("kind") ?? "unknown",
                    baseKind: row.string("base_kind"), origin: ItemOrigin(rawValue: row.string("origin") ?? "") ?? .local,
                    rating: rating, tags: tags,
                    filesPresent: row.bool("files_present"), isFavourite: row.bool("is_favourite"),
                    // A wallpaper whose files are not here is as large as the Workshop says (the
                    // size its tile shows); one that is here, as large as its files.
                    sizeBytes: row.bool("files_present") ? (row.int("size_bytes") ?? 0) : (row.int("meta_size") ?? row.int("size_bytes") ?? 0),
                    starRating: score, subscribedAt: row.int("time_subscribed") ?? row.int("added_at") ?? 0,
                    updatedAt: (known ? row.int("time_updated") : nil) ?? row.int("updated_at") ?? 0,
                    audioResponsive: row.bool("audio"), customizable: (row.int("property_count") ?? 0) > 1)
            }
        }
    }

    /// One page of «Установлено»: the wallpapers the state shows, in its order.
    public func installedListing(_ query: InstalledQuery) throws -> InstalledListing {
        try locked {
            guard InstalledPageSize.choices.contains(query.perPage) else {
                throw LibraryError.invalid("a page holds \(InstalledPageSize.choices.map(String.init).joined(separator: ", ")) wallpapers")
            }
            // 1.1.1 touch-up: wallpapers for a portrait display are not listed (the owner's word).
            let all = try installedFacts(collection: query.collection, playlist: query.playlist, outsidePlaylists: query.outsidePlaylists)
                .filter { !$0.isPortrait }
            let found = try keysMatching(text: query.text)
            let shown = query.filter.ordered(all.filter { facts in
                if query.favouritesOnly, !facts.isFavourite { return false }
                if let found, !found.contains(facts.key) { return false }
                return query.filter.accepts(facts)
            })
            let pageCount = max(1, (shown.count + query.perPage - 1) / query.perPage)
            let page = min(max(1, query.page), pageCount)
            let slice = Array(shown.dropFirst((page - 1) * query.perPage).prefix(query.perPage))
            var byKey: [String: LibraryItem] = [:]
            if !slice.isEmpty {
                let marks = slice.map { _ in "?" }.joined(separator: ", ")
                for item in try database.query("SELECT \(LibraryStore.itemColumns) FROM \(LibraryStore.itemFrom) WHERE i.key IN (\(marks))", slice.map { .text($0.key) })
                    .map(LibraryStore.item(from:)) {
                    byKey[item.key] = item
                }
            }
            var scores: [String: Double] = [:]
            for facts in slice { if let score = facts.starRating { scores[facts.key] = score } }
            return InstalledListing(items: slice.compactMap { byKey[$0.key] }, starRatings: scores, filteredCount: shown.count, totalCount: all.count,
                                    page: page, pageCount: pageCount, perPage: query.perPage, ratedCount: all.filter { $0.starRating != nil }.count,
                                    isFiltering: query.filter.isFiltering)
        }
    }
}
