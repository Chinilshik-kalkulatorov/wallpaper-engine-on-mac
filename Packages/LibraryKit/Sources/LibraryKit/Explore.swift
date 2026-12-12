import Foundation

// «Рекомендации» (Wallpaper Engine's Discover tab), increment 11 contract, round 3. Rows of
// tiles made from public browse queries only, each one request, 20 of its 30 items; always the
// tags Wallpaper and Everyone. Wallpaper Engine's own server-made rows are not available
// (contract, "Not in 1.0.0"). What he does with the rows (follow, like, dislike, his own rows) is
// kept locally in `meta` `browser.explore`, in Wallpaper Engine's shape.
//
// Shapes learned live on 2026-12-08 (8 signed-out requests, `NOTES.md`, "Round 3: the live
// shapes"): required tags are all required at once (every result carried every one); `days=90`
// is echoed as `trend_days` 90; the created-date range is echoed as `date_range_created
// {timestamp_start, timestamp_end}`; `section=collections` answers with `file_type` 2 results
// that carry their children's ids; `GetCollectionDetails` answers `{response: {result,
// resultcount, collectiondetails: [{publishedfileid, result, children: [{publishedfileid,
// sortorder, filetype}]}]}}`.

/// The state of «Рекомендации» as Wallpaper Engine keeps it in `general.browser.explore`:
/// followed rows (★, `favorites`), liked and disliked rows, his own rows (`custom`), and whether
/// he has ever liked a row. Stored in the library's `meta` table under `browser.explore`.
public struct ExploreState: Codable, Sendable, Equatable {
    public static let metaKey = "browser.explore"
    /// A fresh state, one line of JSON without a single quote (it is written into SQL).
    public static let defaultJSON = "{\"custom\":[],\"disliked\":[],\"favorites\":[],\"hasLikedAny\":false,\"liked\":[]}"
    /// At most this many rows of his own.
    public static let maximumCustomRows = 50

    /// Row ids he follows (★ «Подписаться на список»): the rows of «Подписки».
    public var favorites: [String]
    public var liked: [String]
    public var disliked: [String]
    public var custom: [ExploreCustomRow]
    public var hasLikedAny: Bool

    public init(favorites: [String] = [], liked: [String] = [], disliked: [String] = [], custom: [ExploreCustomRow] = [], hasLikedAny: Bool = false) {
        self.favorites = favorites
        self.liked = liked
        self.disliked = disliked
        self.custom = custom
        self.hasLikedAny = hasLikedAny
    }

    enum CodingKeys: String, CodingKey { case favorites, liked, disliked, custom, hasLikedAny }

    /// Reads a state with missing keys (each is empty then); entries that are not rows are left out.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        favorites = (try? container.decodeIfPresent([String].self, forKey: .favorites)) ?? []
        liked = (try? container.decodeIfPresent([String].self, forKey: .liked)) ?? []
        disliked = (try? container.decodeIfPresent([String].self, forKey: .disliked)) ?? []
        custom = ((try? container.decodeIfPresent([LossyRow].self, forKey: .custom)) ?? []).compactMap(\.row)
        hasLikedAny = (try? container.decodeIfPresent(Bool.self, forKey: .hasLikedAny)) ?? false
    }

    private struct LossyRow: Decodable {
        var row: ExploreCustomRow?
        init(from decoder: Decoder) throws { row = try? ExploreCustomRow(from: decoder) }
    }

    public enum Rating: String, Codable, Sendable, CaseIterable {
        case none, like, dislike
    }

    public func rating(of rowID: String) -> Rating {
        if liked.contains(rowID) { return .like }
        if disliked.contains(rowID) { return .dislike }
        return .none
    }

    /// 👍 / 👎: the two are exclusive; `.none` takes either back.
    public mutating func rate(_ rowID: String, _ rating: Rating) {
        liked.removeAll { $0 == rowID }
        disliked.removeAll { $0 == rowID }
        switch rating {
        case .like:
            liked.append(rowID)
            hasLikedAny = true
        case .dislike: disliked.append(rowID)
        case .none: break
        }
    }

    public func isFollowed(_ rowID: String) -> Bool { favorites.contains(rowID) }

    /// ★: follows or unfollows a row.
    public mutating func follow(_ rowID: String, _ on: Bool) {
        favorites.removeAll { $0 == rowID }
        if on { favorites.append(rowID) }
    }

    /// The state as one line of JSON, keys sorted.
    public var json: String { JSONText.encode(self) }
}

/// One of his own rows («+» on «Подписки»: «Создать новый запрос»): a keyword, an author or a
/// collection, as Wallpaper Engine's `explore.custom` holds them.
public struct ExploreCustomRow: Codable, Sendable, Equatable, Identifiable {
    public enum Category: String, Codable, Sendable, CaseIterable {
        /// «Ключевое слово».
        case keyword
        /// «Автор»: a public Steam id of 17 digits.
        case author
        /// «Коллекция»: a Workshop id of a collection.
        case collection

        public var title: String {
            switch self {
            case .keyword: return "Ключевое слово"
            case .author: return "Автор"
            case .collection: return "Коллекция"
            }
        }

        /// The orders Wallpaper Engine offers for the category, its default first. A collection
        /// has its own order.
        public var sorts: [WorkshopSort] {
            switch self {
            case .keyword: return [.trendYear, .trendWeek, .mostRecent, .subscriptions]
            case .author: return [.topRated, .mostRecent]
            case .collection: return []
            }
        }
    }

    /// `custom:<number>`, stable for the life of the row and never given again in this library.
    public var id: String
    public var category: Category
    /// The keyword (as `WorkshopQuery.searchText` makes it), the author's public Steam id or the
    /// collection's Workshop id.
    public var value: String
    /// One of `category.sorts`; nil for a collection.
    public var sort: WorkshopSort?
    /// The name to show: the keyword, or the author's name or the collection's title once a
    /// fetch has learned it (`ExploreRowContent.learnedTitle`).
    public var title: String?
    public var createdAt: Int64

    public init(id: String, category: Category, value: String, sort: WorkshopSort?, title: String? = nil, createdAt: Int64) {
        self.id = id
        self.category = category
        self.value = value
        self.sort = sort
        self.title = title
        self.createdAt = createdAt
    }

    /// The value checked and made normal for its category; nil when it is not one.
    public static func normalizedValue(_ text: String, category: Category) -> String? {
        switch category {
        case .keyword:
            let words = WorkshopQuery.searchText(text)
            return words.unicodeScalars.contains(where: { CharacterSet.alphanumerics.contains($0) }) ? words : nil
        case .author:
            return WorkshopFileDetails.steamID(text.trimmingCharacters(in: .whitespacesAndNewlines))
        case .collection:
            return WorkshopID.fromAddressOrID(text)
        }
    }
}

/// One row of «Рекомендации»: what it shows and how it is asked for. Rows are made by
/// `ExploreRows.rows` (no network); `WorkshopCatalog.exploreRow` fetches one.
public struct ExploreRow: Codable, Sendable, Equatable, Identifiable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        /// «Последние одобренные обои»: Approved, newest first.
        case recentApproved = "recent-approved"
        /// «Сейчас популярно»: trend of 7 days.
        case popularNow = "popular-now"
        /// «Популярные обои в жанре X»: trend of 90 days, one row per genre he has enabled.
        case genre
        /// «Лучшее за {год}»: top rated among the files created in that year.
        case bestOfYear = "best-of-year"
        /// «Больше всего подписчиков».
        case mostSubscribed = "most-subscribed"
        /// «Недавно обновлено».
        case recentlyUpdated = "recently-updated"
        /// «Коллекции»: collections (`section=collections`), trend of 90 days.
        case collections
        /// His own rows.
        case keyword, author, collection
    }

    /// `recent-approved`, `popular-now`, `genre:<tag>`, `best-of:<year>`, `most-subscribed`,
    /// `recently-updated`, `collections`, or the id of his own row (`custom:<n>`). The id is
    /// what `browser.explore` remembers.
    public var id: String
    public var kind: Kind
    /// The Russian title of the row.
    public var title: String
    /// The browse query of the row (page 1); nil for an author's or a collection's row.
    public var query: WorkshopQuery?
    /// For an author's row: the public Steam id; the row is the author's newest files.
    public var authorID: String?
    /// For a collection's row.
    public var collectionID: String?
    /// For a genre row: the tag (`Anime`).
    public var genre: String?
    /// For «Лучшее за {год}».
    public var year: Int?
    /// For an author's row: the order of his own row (`top_rated` sorts the newest page by stars).
    public var sort: WorkshopSort?
    public var isCustom: Bool
    /// ★ «Подписаться на список»; his own rows are always followed.
    public var followed: Bool
    public var rating: ExploreState.Rating
    /// Disliked rows are dimmed and go last.
    public var dimmed: Bool { rating == .dislike }

    /// «Больше»: the row as a query of the Workshop tab (page 1), for every row made of a browse
    /// query. An author's row opens the author's files instead (`WorkshopCatalog.authorFiles`),
    /// a collection's row the collection (`WorkshopCatalog.collection`).
    public var moreQuery: WorkshopQuery? { query.map { var copy = $0; copy.page = 1; return copy.normalized } }

    /// How many tiles a row shows.
    public static let tilesPerRow = 20
}

/// The rows of «Рекомендации» and the queries behind them.
public enum ExploreRows {
    /// Every row asks for these: «Обои» and «Для всех» (Wallpaper Engine's Discover does the same).
    public static let requiredTags = ["Wallpaper", "Everyone"]
    /// And leaves these out. Application and Asset are added by `WorkshopQuery.normalized` for
    /// the item rows, and by `query` here for the collections row (which `normalized` leaves
    /// alone), so every row excludes them.
    public static let excludedTags = ["Unspecified"]
    /// The days of the genre trend and of the collections row.
    public static let genreTrendDays = 90

    /// The Russian names of the 25 genres in Wallpaper Engine 2.8.42's interface.
    public static func genreTitle(_ tag: String) -> String {
        switch tag {
        case "Abstract": return "Абстракция"
        case "Animal": return "Животные"
        case "Anime": return "Аниме"
        case "CGI": return "Комп. графика"
        case "Cartoon": return "Мультфильм"
        case "Cyberpunk": return "Киберпанк"
        case "Fantasy": return "Фантастика"
        case "Game": return "Игра"
        case "Girls": return "Девушки"
        case "Guys": return "Парни"
        case "Landscape": return "Пейзаж"
        case "MMD": return "MikuMikuDance (анимация)"
        case "Medieval": return "Средневековье"
        case "Memes": return "Мемы"
        case "Music": return "Музыка"
        case "Nature": return "Природа"
        case "Pixel art": return "Пиксель-арт"
        case "Relaxing": return "Расслабляющий"
        case "Retro": return "Ретро"
        case "Sci-Fi": return "Научная фантастика"
        case "Sports": return "Спорт"
        case "Technology": return "Технологии"
        case "Television": return "Телевидение"
        case "Vehicle": return "Транспорт"
        default: return tag
        }
    }

    static func query(sort: WorkshopSort, required extra: [String] = [], section: WorkshopQuery.Section = .items,
                      trendDays: Int? = nil, createdFrom: Int64? = nil, createdUntil: Int64? = nil, searchText: String = "") -> WorkshopQuery {
        let excluded = section == .collections ? WorkshopQuery.alwaysExcludedTags + excludedTags : excludedTags
        return WorkshopQuery(sort: sort, page: 1, searchText: searchText, requiredTags: extra + requiredTags, excludedTags: excluded, section: section,
                      createdFrom: createdFrom, createdUntil: createdUntil, trendDays: trendDays).normalized
    }

    /// The first and the last second of a calendar year in UTC.
    public static func yearRange(_ year: Int) -> (start: Int64, end: Int64) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        let start = calendar.date(from: DateComponents(year: year, month: 1, day: 1)) ?? Date(timeIntervalSince1970: 0)
        let next = calendar.date(from: DateComponents(year: year + 1, month: 1, day: 1)) ?? start
        return (Int64(start.timeIntervalSince1970), Int64(next.timeIntervalSince1970) - 1)
    }

    /// The year of «Лучшее за {год}»: the current year (UTC) of `now`.
    public static func bestOfYear(now: Date) -> Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        return calendar.component(.year, from: now)
    }

    /// The genres a genre row is made for: the boxes of «Метки» that are on in the Workshop
    /// tab's filter, in the panel's order, without «Неопределенный жанр».
    public static func enabledGenres(_ filter: WorkshopFilter) -> [String] {
        filter.tags(of: .genre).filter { $0 != "Unspecified" && WorkshopFilterDefaults.genres.contains($0) && filter.isOn($0, in: .genre) }
    }

    /// Every row in the order shown. The built-in rows first («Последние одобренные обои»,
    /// «Сейчас популярно», «Лучшее за {год}», «Больше всего подписчиков», «Недавно обновлено»,
    /// «Коллекции», then one «Популярные обои в жанре X» per enabled genre), his own rows after
    /// them; then liked rows move to the front (in the order he liked them) and disliked rows to
    /// the end. Nothing here asks Steam.
    ///
    /// - `followedOnly`: «Подписки»: the rows he follows and his own rows.
    public static func rows(state: ExploreState, genres: [String], now: Date, followedOnly: Bool = false) -> [ExploreRow] {
        func row(_ id: String, _ kind: ExploreRow.Kind, _ title: String, _ query: WorkshopQuery?) -> ExploreRow {
            ExploreRow(id: id, kind: kind, title: title, query: query, isCustom: false, followed: state.isFollowed(id), rating: state.rating(of: id))
        }
        let year = bestOfYear(now: now)
        let range = yearRange(year)
        var built: [ExploreRow] = [
            row("recent-approved", .recentApproved, "Последние одобренные обои", query(sort: .mostRecent, required: ["Approved"])),
            row("popular-now", .popularNow, "Сейчас популярно", query(sort: .trendWeek)),
        ]
        var best = row("best-of:\(year)", .bestOfYear, "Лучшее за \(year)", query(sort: .topRated, createdFrom: range.start, createdUntil: range.end))
        best.year = year
        built.append(best)
        built.append(row("most-subscribed", .mostSubscribed, "Больше всего подписчиков", query(sort: .subscriptions)))
        built.append(row("recently-updated", .recentlyUpdated, "Недавно обновлено", query(sort: .lastUpdated)))
        built.append(row("collections", .collections, "Коллекции", query(sort: .trendYear, section: .collections, trendDays: genreTrendDays)))
        for genre in genres {
            var genreRow = row("genre:\(genre)", .genre, "Популярные обои в жанре \(genreTitle(genre))",
                               query(sort: .trendYear, required: [genre], trendDays: genreTrendDays))
            genreRow.genre = genre
            built.append(genreRow)
        }
        for custom in state.custom {
            var made = ExploreRow(id: custom.id, kind: .keyword, title: custom.title ?? custom.value, query: nil, isCustom: true, followed: true,
                                  rating: state.rating(of: custom.id))
            switch custom.category {
            case .keyword:
                made.kind = .keyword
                made.title = "«\(custom.title ?? custom.value)»"
                made.query = query(sort: custom.sort ?? .trendYear, searchText: custom.value)
                made.sort = custom.sort ?? .trendYear
            case .author:
                made.kind = .author
                made.authorID = custom.value
                made.sort = custom.sort ?? .topRated
                made.title = custom.title.map { "Автор: \($0)" } ?? "Автор \(custom.value)"
            case .collection:
                made.kind = .collection
                made.collectionID = custom.value
                made.title = custom.title.map { "Коллекция: \($0)" } ?? "Коллекция \(custom.value)"
            }
            built.append(made)
        }
        if followedOnly { built = built.filter(\.followed) }
        let liked = built.filter { $0.rating == .like }.sorted { (state.liked.firstIndex(of: $0.id) ?? 0) < (state.liked.firstIndex(of: $1.id) ?? 0) }
        let neutral = built.filter { $0.rating == .none }
        let disliked = built.filter { $0.rating == .dislike }
        return liked + neutral + disliked
    }

    /// The 20 tiles a row shows out of what one request returned: the files of blocked authors
    /// left out, then 20 chosen at random, the same 20 all day for the same row (Wallpaper
    /// Engine shows "up to 20 random wallpapers" of a row), in the order Steam gave them.
    public static func choose<T>(_ items: [T], rowID: String, day: Int64, count: Int = ExploreRow.tilesPerRow) -> [T] {
        guard items.count > count else { return items }
        var generator = SeededGenerator(seed: stableHash(rowID) ^ (UInt64(bitPattern: day) &* 0x9E37_79B9_7F4A_7C15))
        var indices = Array(items.indices)
        indices.shuffle(using: &generator)
        return indices.prefix(count).sorted().map { items[$0] }
    }

    static func stableHash(_ text: String) -> UInt64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return hash
    }
}

/// A small generator (SplitMix64) so that a row's choice is the same on every run of a day.
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}

/// What one fetch of a row gives.
public struct ExploreRowContent: Codable, Sendable, Equatable {
    public var rowID: String
    /// At most 20 tiles, files of blocked authors left out.
    public var items: [WorkshopBrowseItem]
    /// How many results the query has on Steam (an author's or a collection's whole count).
    public var totalCount: Int
    /// Files of blocked authors that were left out of what Steam returned.
    public var hiddenByBlock: Int
    /// Files left out because they are not rated Everyone or are not wallpapers (an author's or
    /// a collection's row, whose source cannot be asked for these tags).
    public var hiddenByRating: Int
    /// The author's name or the collection's title, learned by this fetch (his own rows store it
    /// with `LibraryStore.setExploreCustomTitle`).
    public var learnedTitle: String?
    /// How many requests the fetch made (0 when everything came from memory).
    public var requests: Int
    public var fetchedAt: Int64
    public var fromCache: Bool

    /// A row without tiles is not shown (Wallpaper Engine removes empty rows).
    public var isEmpty: Bool { items.isEmpty }
}

extension WorkshopBrowseItem {
    /// Rated Everyone and tagged Wallpaper, and neither a preset, a Windows program nor an editor
    /// asset (`WorkshopQuery.alwaysExcludedTags`): what a row of «Рекомендации» may show. The
    /// same as every row's query asks of Steam (required Wallpaper and Everyone).
    public var isEveryoneWallpaper: Bool {
        tags.contains("Everyone") && tags.contains("Wallpaper") && !tags.contains("Preset")
            && !tags.contains { WorkshopQuery.alwaysExcludedTags.contains($0) }
            // 1.1.1 touch-up: nothing for a portrait display.
            && !tags.contains(where: WorkshopFilterDefaults.isPortrait)
    }

    /// A tile made from what the keyless API says about a file.
    public init(record: WorkshopFileDetails, rules: WorkshopRequestRules = WorkshopRequestRules()) {
        self.init(workshopID: record.workshopID, title: record.title ?? "")
        shortDescription = record.shortDescription ?? ""
        creator = WorkshopFileDetails.steamID(record.creator)
        authorName = record.authorName
        fileType = record.status == .collection ? 2 : 0
        if let preview = record.previewURL, rules.isPictureAddress(preview) { previewURL = preview }
        timeCreated = record.timeCreated
        timeUpdated = record.timeUpdated
        fileSize = record.fileSize
        tags = record.tags
        subscriptions = record.subscriptions
        favorited = record.favorited
        views = record.views
        hcontentFile = record.hcontentFile
        starRating = record.starRating
        totalVotes = record.totalVotes
        numComments = record.numComments
        numChildren = record.numChildren
    }
}

extension WorkshopCatalog {
    /// One row of «Рекомендации».
    ///
    /// - A row of a browse query: one request (page 1, 30 results), the files of `blocked`
    ///   authors left out, 20 chosen (`ExploreRows.choose`).
    /// - An author's row: the author's newest page (one request) and the keyless details of its
    ///   files (one more), because the author's page carries no tags: only wallpapers rated
    ///   Everyone are shown. `top_rated` orders them by stars.
    /// - A collection's row: `GetCollectionDetails` and the details of its first 30 files (two
    ///   requests), wallpapers rated Everyone only.
    ///
    /// Throws what the catalogue throws (`WorkshopCatalogError`); a row that fails is shown with
    /// the error's `russianText` and «Перезагрузка».
    public func exploreRow(_ row: ExploreRow, blocked: Set<String> = [], refresh: Bool = false) async throws -> ExploreRowContent {
        let now = configuration.now()
        let day = Int64(now.timeIntervalSince1970) / 86_400
        if let query = row.query {
            let page = try await browse(query, refresh: refresh)
            let visible = page.items.filter { !blocked.contains($0.creator ?? "") }
            return ExploreRowContent(rowID: row.id, items: ExploreRows.choose(visible, rowID: row.id, day: day), totalCount: page.totalCount,
                                     hiddenByBlock: page.items.count - visible.count, hiddenByRating: 0, learnedTitle: nil,
                                     requests: page.fromCache ? 0 : 1, fetchedAt: page.fetchedAt, fromCache: page.fromCache)
        }
        if let authorID = row.authorID {
            let files = try await authorFiles(steamID: authorID, sort: .newest, page: 1, ageGateConfirmed: false, refresh: refresh)
            var items = files.items.filter(\.isEveryoneWallpaper)
            let hiddenByRating = files.items.count - items.count
            let visible = blocked.contains(authorID) ? [] : items
            items = visible
            if row.sort == .topRated {
                items = items.enumerated().sorted { left, right in
                    let a = left.element.starRating ?? -1, b = right.element.starRating ?? -1
                    return a != b ? a > b : left.offset < right.offset
                }.map(\.element)
                items = Array(items.prefix(ExploreRow.tilesPerRow))
            } else {
                items = ExploreRows.choose(items, rowID: row.id, day: day)
            }
            return ExploreRowContent(rowID: row.id, items: items, totalCount: files.totalCount, hiddenByBlock: files.items.count - hiddenByRating - visible.count,
                                     hiddenByRating: hiddenByRating + files.hiddenByAge, learnedTitle: files.authorName, requests: files.requests,
                                     fetchedAt: files.fetchedAt, fromCache: files.requests == 0)
        }
        if let collectionID = row.collectionID {
            let collection = try await self.collection(id: collectionID, limit: WorkshopQuery.pageSize, ageGateConfirmed: false, refresh: refresh)
            let everyone = collection.items.filter(\.isEveryoneWallpaper)
            let visible = everyone.filter { !blocked.contains($0.creator ?? "") }
            return ExploreRowContent(rowID: row.id, items: ExploreRows.choose(visible, rowID: row.id, day: day), totalCount: collection.childCount,
                                     hiddenByBlock: everyone.count - visible.count, hiddenByRating: collection.items.count - everyone.count + collection.hiddenByAge,
                                     learnedTitle: collection.title, requests: collection.requests, fetchedAt: collection.fetchedAt,
                                     fromCache: collection.requests == 0)
        }
        throw WorkshopCatalogError.invalid("the row \(row.id) names no query, author or collection")
    }
}

extension LibraryStore {
    /// The state of «Рекомендации» (`browser.explore`). A stored text that cannot be read gives
    /// a fresh state (the text is left alone until something is saved).
    public func exploreState() throws -> ExploreState {
        try locked { JSONText.decode(ExploreState.self, from: try meta(ExploreState.metaKey)) ?? ExploreState() }
    }

    public func setExploreState(_ state: ExploreState) throws {
        guard state.custom.count <= ExploreState.maximumCustomRows else {
            throw LibraryError.invalid("at most \(ExploreState.maximumCustomRows) rows of his own")
        }
        let text = state.json
        guard text.utf8.count <= 65_536 else { throw LibraryError.invalid("the state of «Рекомендации» is larger than 64 KiB") }
        try locked { try setMeta(ExploreState.metaKey, text) }
    }

    /// Changes the stored state in one step under the store's lock.
    @discardableResult
    public func updateExploreState(_ change: (inout ExploreState) throws -> Void) throws -> ExploreState {
        try locked {
            var state = try exploreState()
            try change(&state)
            try setExploreState(state)
            return state
        }
    }

    /// ★ «Подписаться на список» / «Отписаться от списка».
    @discardableResult
    public func followExploreRow(_ rowID: String, _ on: Bool) throws -> ExploreState {
        try updateExploreState { $0.follow(rowID, on) }
    }

    /// 👍 / 👎 (exclusive); `.none` takes the mark back.
    @discardableResult
    public func rateExploreRow(_ rowID: String, _ rating: ExploreState.Rating) throws -> ExploreState {
        try updateExploreState { $0.rate(rowID, rating) }
    }

    /// «Создать новый запрос»: a row of his own. The value is checked for its category (a
    /// keyword of letters, a public Steam id of 17 digits, a Workshop id or address of a
    /// collection); the sort must be one of `category.sorts` (nil: the first). The same
    /// category and value twice is refused.
    @discardableResult
    public func addExploreCustomRow(category: ExploreCustomRow.Category, value: String, sort: WorkshopSort? = nil) throws -> ExploreCustomRow {
        guard let normal = ExploreCustomRow.normalizedValue(value, category: category) else {
            switch category {
            case .keyword: throw LibraryError.invalid("a keyword needs at least one letter or digit")
            case .author: throw LibraryError.invalid("an author is named by a public Steam id of 17 digits")
            case .collection: throw LibraryError.invalid("a collection is named by its Workshop id or address")
            }
        }
        let chosen: WorkshopSort?
        if category.sorts.isEmpty {
            chosen = nil
        } else if let sort {
            guard category.sorts.contains(sort) else {
                throw LibraryError.invalid("the order of a row of this kind is one of \(category.sorts.map(\.rawValue).joined(separator: ", "))")
            }
            chosen = sort
        } else {
            chosen = category.sorts.first
        }
        var made: ExploreCustomRow?
        try updateExploreState { state in
            if state.custom.contains(where: { $0.category == category && $0.value.lowercased() == normal.lowercased() }) {
                throw LibraryError.invalid("this row exists already")
            }
            guard state.custom.count < ExploreState.maximumCustomRows else {
                throw LibraryError.invalid("at most \(ExploreState.maximumCustomRows) rows of his own")
            }
            let used = state.custom.compactMap { Int($0.id.dropFirst("custom:".count)) }.max() ?? 0
            let counter = max(used, Int(try meta(LibraryStore.exploreCounterKey) ?? "0") ?? 0) + 1
            try setMeta(LibraryStore.exploreCounterKey, String(counter))
            let row = ExploreCustomRow(id: "custom:\(counter)", category: category, value: normal, sort: chosen,
                                       title: category == .keyword ? normal : nil, createdAt: nowSeconds)
            state.custom.append(row)
            made = row
        }
        guard let made else { throw LibraryError.database("the row was not stored") }
        return made
    }

    /// 🗑 of his own row: removes it with its marks. Throws `notFound` for an unknown id.
    @discardableResult
    public func removeExploreCustomRow(_ rowID: String) throws -> ExploreState {
        try updateExploreState { state in
            guard state.custom.contains(where: { $0.id == rowID }) else { throw LibraryError.notFound("no row of his own with the id \(rowID)") }
            state.custom.removeAll { $0.id == rowID }
            state.favorites.removeAll { $0 == rowID }
            state.liked.removeAll { $0 == rowID }
            state.disliked.removeAll { $0 == rowID }
        }
    }

    /// Keeps the name a fetch learned for his own author or collection row (`learnedTitle`).
    public func setExploreCustomTitle(_ rowID: String, _ title: String?) throws {
        try updateExploreState { state in
            guard let index = state.custom.firstIndex(where: { $0.id == rowID }) else { return }
            let clean = title.map { String($0.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200)) }.flatMap { $0.isEmpty ? nil : $0 }
            if state.custom[index].category != .keyword { state.custom[index].title = clean }
        }
    }

    static let exploreCounterKey = "browser.explore.counter"

    /// The rows of «Рекомендации» as the library's state makes them (genres from the Workshop
    /// tab's filter). `followedOnly`: «Подписки».
    public func exploreRows(now: Date? = nil, followedOnly: Bool = false) throws -> [ExploreRow] {
        let filter = try workshopFilter()
        return ExploreRows.rows(state: try exploreState(), genres: ExploreRows.enabledGenres(filter), now: now ?? options.now(), followedOnly: followedOnly)
    }
}
