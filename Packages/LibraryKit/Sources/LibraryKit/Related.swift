import Foundation

// Related wallpapers (increment 11 contract, round 3): «Связанные обои ▸ Просмотр (N) пресетов»
// through `childpublishedfileid` with `total_count` as N; «Просмотреть всё от {author} (N)» from
// the author's public page (newest first; the other two orders of Wallpaper Engine sorted here
// over at most 300 files); a collection as a list («Загрузить все»); and the local author block
// list («Заблок. {author}», the stub tile «Заблокированных обоев: N»).

/// The words of the related views.
public enum RelatedTexts {
    /// The banner over the Workshop grid while it shows the presets of one wallpaper.
    public static func presetsBanner(title: String) -> String { "Смотрим все пресеты для \(title)" }
    /// The banner while it shows one author's files.
    public static func authorBanner(author: String) -> String { "Смотрим все обои от \(author)" }
    /// «Связанные обои ▸ Просмотр (N) пресетов»; nil count: «?» until the count is known.
    public static func presetsMenuTitle(count: Int?) -> String { "Просмотр (\(count.map(String.init) ?? "?")) пресетов" }
    /// «Связанные обои ▸ Просмотреть всё от {author} (N)».
    public static func authorMenuTitle(author: String, count: Int?) -> String { "Просмотреть всё от \(author) (\(count.map(String.init) ?? "?"))" }
    public static let relatedMenuTitle = "Связанные обои"
    public static func blockMenuTitle(author: String) -> String { "Заблок. \(author)" }
    public static func unblockMenuTitle(author: String) -> String { "Разблок. \(author)" }
    /// The stub tile that stands for the hidden files of blocked authors.
    public static func blockedStub(count: Int) -> String { "Заблокированных обоев: \(count). Нажмите чтобы увидеть их." }
    public static let blockListTitle = "Заблокированные авторы"
    public static let blockListEmpty = "У вас нет заблокированных пользователей."
    public static let downloadAll = "Загрузить все"
}

extension WorkshopQuery {
    /// The presets of one wallpaper as a query of the Workshop tab (`childpublishedfileid`):
    /// the filter state's sort and boxes, except that the category «Пресет» is never excluded
    /// (the result is presets). `total_count` of page 1 is the N of «Просмотр (N) пресетов».
    public static func presets(of workshopID: String, filter: WorkshopFilter, ageGateConfirmed: Bool, page: Int = 1) throws -> WorkshopQuery {
        guard let id = WorkshopID.normalize(workshopID) else { throw LibraryError.invalid("\(workshopID) is not a Workshop id") }
        var query = filter.query(page: page, ageGateConfirmed: ageGateConfirmed)
        query.excludedTags.removeAll { $0 == "Preset" || $0 == "Wallpaper" }
        query.requiredTags.removeAll { $0 == "Approved" }
        query.childOf = id
        return query.normalized
    }
}

/// The order of an author's files, Wallpaper Engine's three (`filterAuthor.sort`); the first is
/// the author page's own order, the other two are sorted here.
public enum AuthorFilesSort: String, Codable, Sendable, CaseIterable {
    /// «Недавно добавленные»: the author page's order, page by page.
    case newest = "published_desc"
    /// «Лидеры рейтинга»: by stars, then by subscribers; over at most 300 files.
    case topRated = "published_votes"
    /// «Недавно обновлено»: by the time of the last update; over at most 300 files.
    case lastUpdated = "last_updated"

    public var title: String {
        switch self {
        case .newest: return "Недавно добавленные"
        case .topRated: return "Лидеры рейтинга"
        case .lastUpdated: return "Недавно обновлено"
        }
    }
}

/// One page of an author's Wallpaper Engine files as the related view shows it.
public struct WorkshopAuthorFiles: Codable, Sendable, Equatable {
    /// The most files read for an order other than the newest (10 author pages).
    public static let sortLimit = 300

    public var steamID: String
    public var authorName: String
    /// `id/<name>` or `profiles/<17 digits>`.
    public var profilePath: String
    public var sort: AuthorFilesSort
    /// 1-based; for the local orders a page of the sorted list.
    public var page: Int
    public var totalPages: Int
    /// The author's count on Steam: the N of «Просмотреть всё от {author} (N)».
    public var totalCount: Int
    /// For the local orders: how many files were read and sorted (at most 300).
    public var sortedCount: Int?
    /// The files of the page (at most 30), with tags, sizes, dates and counts from the keyless
    /// details where Steam gave them and the stars of the author page.
    public var items: [WorkshopBrowseItem]
    /// Files left out because their rating needs the answered age question.
    public var hiddenByAge: Int
    /// The local order covers only the first 300 of more files.
    public var sortLimited: Bool
    /// Requests this call made (0: everything from memory).
    public var requests: Int
    public var fetchedAt: Int64
}

/// A Workshop collection opened as a grid.
public struct WorkshopCollection: Codable, Sendable, Equatable {
    public static let maximumItems = 1000
    /// The most children of a `GetCollectionDetails` reply that are read; the rest count in
    /// `notRead` (and in `childCount`).
    public static let childReadLimit = 10 * maximumItems

    public var collectionID: String
    /// From the keyless details of the collection itself.
    public var title: String?
    public var creator: String?
    public var previewURL: String?
    /// How many files and collections the collection names.
    public var childCount: Int
    /// Its files in the collection's order (at most `limit`), with what the keyless details say.
    public var items: [WorkshopBrowseItem]
    /// Collections inside it (not opened here; each can be opened by itself).
    public var nestedCollections: [String]
    /// Files the Workshop answers with result 9 (removed or hidden).
    public var unavailable: [String]
    /// Files left out because their rating needs the answered age question.
    public var hiddenByAge: Int
    /// Files past `limit` that were not read, and children past `childReadLimit`.
    public var notRead: Int
    public var requests: Int
    public var fetchedAt: Int64
    public var fromCache = false

    /// The ids of the files «Загрузить все» asks for: those in `items`.
    public var itemIDs: [String] { items.map(\.workshopID) }
}

extension WorkshopCatalog {
    public static func collectionDetailsAddress(base: String = "https://api.steampowered.com") -> String {
        "\(base)/ISteamRemoteStorage/GetCollectionDetails/v1/"
    }

    /// The N of «Просмотр (N) пресетов»: `total_count` of page 1 of the presets query (one
    /// request, held ten minutes).
    public func presetCount(_ query: WorkshopQuery) async throws -> Int {
        guard query.childOf != nil else { throw WorkshopCatalogError.invalid("the query names no wallpaper whose presets it counts") }
        var first = query
        first.page = 1
        return try await browse(first).totalCount
    }

    /// The keyless details of many files, 100 a request, in the order asked; ids without an
    /// answer are left out. Returns the records and the number of requests.
    func fileDetails(many ids: [String]) async throws -> (records: [WorkshopFileDetails], requests: Int) {
        var records: [WorkshopFileDetails] = []
        var requests = 0
        var index = 0
        while index < ids.count {
            let batch = Array(ids[index..<min(ids.count, index + 100)])
            index += 100
            records += try await fileDetails(ids: batch)
            requests += 1
        }
        return (records, requests)
    }

    /// Without the answered age question a tile is hidden when its tags name Questionable or
    /// Mature, and also when they name no rating at all (the keyless details gave no record for
    /// it, for example a friends-only file, or a record without a rating): the gate fails closed.
    static func hiddenByAge(_ item: WorkshopBrowseItem, ageGateConfirmed: Bool) -> Bool {
        guard !ageGateConfirmed else { return false }
        if item.tags.contains(where: { WorkshopFilter.gatedRatings.contains($0) }) { return true }
        return !item.tags.contains { WorkshopFileDetails.ratingTags.contains($0.lowercased()) }
    }

    /// A tile of an author page made exact with the keyless details of the same file.
    static func authorTile(_ item: WorkshopAuthorPage.Item, record: WorkshopFileDetails?, steamID: String, authorName: String,
                           rules: WorkshopRequestRules) -> WorkshopBrowseItem {
        var tile = record.map { WorkshopBrowseItem(record: $0, rules: rules) } ?? WorkshopBrowseItem(workshopID: item.workshopID, title: item.title)
        if tile.title.isEmpty { tile.title = item.title }
        if tile.previewURL == nil { tile.previewURL = item.previewURL }
        if tile.shortDescription.isEmpty { tile.shortDescription = item.shortDescription }
        if let stars = item.stars { tile.starRating = Double(stars) }
        tile.creator = tile.creator ?? steamID
        tile.authorName = authorName
        return tile
    }

    /// «Просмотреть всё от {author}»: one page of the author's Wallpaper Engine files.
    ///
    /// - `newest`: page `page` of the author's own page (one request) plus the keyless details of
    ///   its files (one more), so that tags and ratings are known.
    /// - `topRated`, `lastUpdated`: the author's pages up to 300 files (one request each, held
    ///   ten minutes) and their details (one request per 100), sorted here and held ten minutes;
    ///   `page` is a page of 30 of that list.
    ///
    /// Without the answered age question files rated Questionable or Mature are left out
    /// (`hiddenByAge`).
    public func authorFiles(steamID: String, sort: AuthorFilesSort = .newest, page: Int = 1, ageGateConfirmed: Bool,
                            refresh: Bool = false) async throws -> WorkshopAuthorFiles {
        guard let steamID = WorkshopFileDetails.steamID(steamID.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            throw WorkshopCatalogError.invalid("\(steamID) is not a public Steam id (17 digits)")
        }
        let rules = configuration.rules
        let size = WorkshopQuery.pageSize
        if sort == .newest {
            let wanted = max(1, page)
            let cachedBefore = fresh(WorkshopCatalog.authorAddress(steamID: steamID, page: wanted, base: configuration.communityBase, language: configuration.language)) != nil && !refresh
            let authorPage = try await author(steamID: steamID, page: wanted, refresh: refresh)
            // Keyed by the files of the page, not by its number: a page that lists other files
            // than the last time (a new upload moves every page) gets their details asked.
            let detailsKey = "author-details:\(steamID):" + authorPage.items.map(\.workshopID).sorted().joined(separator: ",")
            var records: [WorkshopFileDetails]
            var requests = cachedBefore ? 0 : 1
            if !refresh, case .authorFiles(let held, _, _, _, _)? = fresh(detailsKey) {
                records = held.map { $0.record(fetchedAt: nowSeconds) }
            } else {
                let fetched = try await fileDetails(many: authorPage.items.map(\.workshopID))
                records = fetched.records
                requests += fetched.requests
                remember(detailsKey, .authorFiles(records.filter { $0.result == 1 }.map { WorkshopBrowseItem(record: $0, rules: rules) },
                                                  authorName: authorPage.authorName, profilePath: authorPage.profilePath,
                                                  totalCount: authorPage.totalCount, hiddenByAge: 0))
            }
            var byID: [String: WorkshopFileDetails] = [:]
            for record in records where record.result == 1 { byID[record.workshopID] = record }
            let tiles = authorPage.items.map { WorkshopCatalog.authorTile($0, record: byID[$0.workshopID], steamID: steamID, authorName: authorPage.authorName, rules: rules) }
            let shown = tiles.filter { !WorkshopCatalog.hiddenByAge($0, ageGateConfirmed: ageGateConfirmed) }
            return WorkshopAuthorFiles(steamID: steamID, authorName: authorPage.authorName, profilePath: authorPage.profilePath, sort: sort,
                                       page: authorPage.page, totalPages: authorPage.totalPages, totalCount: authorPage.totalCount, sortedCount: nil,
                                       items: shown, hiddenByAge: tiles.count - shown.count, sortLimited: false, requests: requests, fetchedAt: authorPage.fetchedAt)
        }

        let key = "author-files:\(steamID):\(sort.rawValue)"
        var requests = 0
        var all: [WorkshopBrowseItem]
        var authorName = ""
        var profilePath = ""
        var totalCount = 0
        if !refresh, case .authorFiles(let held, let name, let path, let total, _)? = fresh(key) {
            all = held
            authorName = name
            profilePath = path
            totalCount = total
        } else {
            var listed: [WorkshopAuthorPage.Item] = []
            var seen: Set<String> = []
            var number = 1
            let maximumPages = WorkshopAuthorFiles.sortLimit / size
            while true {
                let address = WorkshopCatalog.authorAddress(steamID: steamID, page: number, base: configuration.communityBase, language: configuration.language)
                if refresh || fresh(address) == nil { requests += 1 }
                let authorPage = try await author(steamID: steamID, page: number, refresh: refresh)
                // A page that is not the one asked for (Steam ignored `p`, or the page changed)
                // would repeat files without end: the format has changed, said at once.
                if !authorPage.items.isEmpty, authorPage.page != number {
                    throw WorkshopCatalogError.formatChanged("author page: page \(number) asked, page \(authorPage.page) served")
                }
                authorName = authorPage.authorName
                profilePath = authorPage.profilePath
                totalCount = authorPage.totalCount
                for item in authorPage.items where seen.insert(item.workshopID).inserted { listed.append(item) }
                if authorPage.items.isEmpty || number >= authorPage.totalPages || listed.count >= WorkshopAuthorFiles.sortLimit
                    || number >= maximumPages { break }
                number += 1
            }
            listed = Array(listed.prefix(WorkshopAuthorFiles.sortLimit))
            let fetched = try await fileDetails(many: listed.map(\.workshopID))
            requests += fetched.requests
            var byID: [String: WorkshopFileDetails] = [:]
            for record in fetched.records where record.result == 1 { byID[record.workshopID] = record }
            let tiles = listed.map { WorkshopCatalog.authorTile($0, record: byID[$0.workshopID], steamID: steamID, authorName: authorName, rules: rules) }
            // A stable order: ties keep the author page's order (newest first).
            let indexed = Array(tiles.enumerated())
            switch sort {
            case .topRated:
                all = indexed.sorted { left, right in
                    let a = left.element.starRating ?? -1, b = right.element.starRating ?? -1
                    if a != b { return a > b }
                    let s = left.element.subscriptions ?? 0, t = right.element.subscriptions ?? 0
                    if s != t { return s > t }
                    return left.offset < right.offset
                }.map(\.element)
            case .lastUpdated, .newest:
                all = indexed.sorted { left, right in
                    let a = left.element.timeUpdated ?? 0, b = right.element.timeUpdated ?? 0
                    return a != b ? a > b : left.offset < right.offset
                }.map(\.element)
            }
            remember(key, .authorFiles(all, authorName: authorName, profilePath: profilePath, totalCount: totalCount, hiddenByAge: 0))
        }
        let visible = all.filter { !WorkshopCatalog.hiddenByAge($0, ageGateConfirmed: ageGateConfirmed) }
        let pages = max(1, (visible.count + size - 1) / size)
        let number = min(max(1, page), pages)
        let slice = Array(visible.dropFirst((number - 1) * size).prefix(size))
        return WorkshopAuthorFiles(steamID: steamID, authorName: authorName, profilePath: profilePath, sort: sort, page: number, totalPages: pages,
                                   totalCount: totalCount, sortedCount: all.count, items: slice, hiddenByAge: all.count - visible.count,
                                   sortLimited: totalCount > all.count, requests: requests, fetchedAt: nowSeconds)
    }

    /// A collection as a list: `GetCollectionDetails` (one request) for its children in the
    /// collection's order, then the keyless details of the collection and its first `limit`
    /// files (one request per 100). Nested collections are named, not opened. Without the
    /// answered age question files rated Questionable or Mature are left out. Held ten minutes.
    public func collection(id: String, limit: Int = WorkshopCollection.maximumItems, ageGateConfirmed: Bool, refresh: Bool = false) async throws -> WorkshopCollection {
        guard let id = WorkshopID.fromAddressOrID(id) else { throw WorkshopCatalogError.invalid("\(id) is not a Workshop id") }
        let limit = min(max(1, limit), WorkshopCollection.maximumItems)
        let key = "collection:\(id):\(limit)"
        var collection: WorkshopCollection
        if !refresh, case .collection(let held)? = fresh(key) {
            collection = held
            collection.requests = 0
            collection.fromCache = true
        } else {
            let form = [WorkshopRequest.Field("collectioncount", "1"), WorkshopRequest.Field("publishedfileids[0]", id)]
            let data = try await sendRequest(WorkshopRequest(kind: .api, url: try url(WorkshopCatalog.collectionDetailsAddress(base: configuration.apiBase)), form: form))
            guard let object = BoundedJSON.object(data), let response = object["response"] as? [String: Any],
                  let list = response["collectiondetails"] as? [Any] else {
                throw WorkshopCatalogError.formatChanged("GetCollectionDetails: the reply is not the expected JSON")
            }
            var entry: [String: Any]?
            for case let candidate as [String: Any] in list where WorkshopClient.string(candidate["publishedfileid"]) == id { entry = candidate }
            guard let entry else { throw WorkshopCatalogError.formatChanged("GetCollectionDetails: the reply does not name the collection") }
            let result = WorkshopClient.int64(entry["result"]) ?? 0
            guard result == 1 else {
                if result == 9 { throw WorkshopCatalogError.gone(id) }
                throw WorkshopCatalogError.invalid("\(id) is not a Workshop collection (result \(result))")
            }
            // At most `childReadLimit` children are read (in the reply's order); the rest are
            // counted, not read, so that a huge or hostile reply cannot hold the catalogue.
            var children: [(id: String, order: Int64, nested: Bool)] = []
            var seenChildren: Set<String> = []
            var childrenNotRead = 0
            for case let child as [String: Any] in (entry["children"] as? [Any]) ?? [] {
                guard let childID = WorkshopClient.string(child["publishedfileid"]).flatMap({ WorkshopID.normalize($0) }),
                      seenChildren.insert(childID).inserted else { continue }
                guard children.count < WorkshopCollection.childReadLimit else {
                    childrenNotRead += 1
                    continue
                }
                children.append((childID, WorkshopClient.int64(child["sortorder"]) ?? Int64(children.count), (WorkshopClient.int64(child["filetype"]) ?? 0) == 2))
            }
            children = children.enumerated().sorted { $0.element.order != $1.element.order ? $0.element.order < $1.element.order : $0.offset < $1.offset }.map(\.element)
            let files = children.filter { !$0.nested }.map(\.id)
            let read = Array(files.prefix(limit))
            let fetched = try await fileDetails(many: [id] + read)
            var byID: [String: WorkshopFileDetails] = [:]
            for record in fetched.records { byID[record.workshopID] = record }
            let rules = configuration.rules
            var items: [WorkshopBrowseItem] = []
            var unavailable: [String] = []
            for fileID in read {
                guard let record = byID[fileID], record.result == 1, record.status == .available else {
                    unavailable.append(fileID)
                    continue
                }
                items.append(WorkshopBrowseItem(record: record, rules: rules))
            }
            let own = byID[id]
            collection = WorkshopCollection(collectionID: id, title: own?.title, creator: WorkshopFileDetails.steamID(own?.creator),
                                            previewURL: own?.previewURL.flatMap { rules.isPictureAddress($0) ? $0 : nil }, childCount: children.count + childrenNotRead,
                                            items: items, nestedCollections: children.filter(\.nested).map(\.id), unavailable: unavailable, hiddenByAge: 0,
                                            notRead: files.count - read.count + childrenNotRead, requests: 1 + fetched.requests, fetchedAt: nowSeconds)
            remember(key, .collection(collection))
        }
        let visible = collection.items.filter { !WorkshopCatalog.hiddenByAge($0, ageGateConfirmed: ageGateConfirmed) }
        collection.hiddenByAge = collection.items.count - visible.count
        collection.items = visible
        return collection
    }
}

// MARK: The author block list

/// An author on the local block list.
public struct BlockedAuthor: Codable, Sendable, Equatable, Identifiable {
    /// The public Steam id (17 digits).
    public var steamID: String
    /// The name shown when he blocked the author.
    public var name: String
    public var blockedAt: Int64

    public var id: String { steamID }
}

extension LibraryStore {
    /// «Заблок. {author}»: puts the author on the block list (again: the name and the moment are
    /// renewed). The author's files are then hidden in the Workshop grid and the rows.
    @discardableResult
    public func blockAuthor(steamID: String, name: String) throws -> BlockedAuthor {
        guard let id = WorkshopFileDetails.steamID(steamID.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            throw LibraryError.invalid("an author is named by a public Steam id of 17 digits")
        }
        let clean = String(name.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.filter { $0.value >= 0x20 && $0.value != 0x7F }.prefix(200).map(Character.init))
        let moment = nowSeconds
        _ = try locked {
            try database.run("""
                INSERT INTO blocked_authors(steam_id, name, blocked_at) VALUES(?, ?, ?)
                ON CONFLICT(steam_id) DO UPDATE SET name = excluded.name, blocked_at = excluded.blocked_at
                """, [.text(id), .text(clean), .integer(moment)])
        }
        return BlockedAuthor(steamID: id, name: clean, blockedAt: moment)
    }

    /// «Разблок. {author}» or «Удалить» in the list; returns whether the author was blocked.
    @discardableResult
    public func unblockAuthor(steamID: String) throws -> Bool {
        try locked {
            let before = try database.scalarInt("SELECT COUNT(*) FROM blocked_authors WHERE steam_id = ?", [.text(steamID)]) ?? 0
            try database.run("DELETE FROM blocked_authors WHERE steam_id = ?", [.text(steamID)])
            return before > 0
        }
    }

    /// The block list, newest first.
    public func blockedAuthors() throws -> [BlockedAuthor] {
        try locked {
            try database.query("SELECT steam_id, name, blocked_at FROM blocked_authors ORDER BY blocked_at DESC, steam_id").map {
                BlockedAuthor(steamID: $0.string("steam_id") ?? "", name: $0.string("name") ?? "", blockedAt: $0.int("blocked_at") ?? 0)
            }
        }
    }

    public func blockedAuthorIDs() throws -> Set<String> { Set(try blockedAuthors().map(\.steamID)) }

    public func isAuthorBlocked(_ steamID: String) throws -> Bool {
        try locked { try database.scalarInt("SELECT 1 FROM blocked_authors WHERE steam_id = ?", [.text(steamID)]) != nil }
    }

    /// The presets query of a wallpaper made from the stored filter and age flag
    /// (`WorkshopQuery.presets(of:…)`).
    public func presetsQuery(of workshopID: String, page: Int = 1) throws -> WorkshopQuery {
        try WorkshopQuery.presets(of: workshopID, filter: try workshopFilter(), ageGateConfirmed: try ageGateConfirmed(), page: page)
    }

    /// «Загрузить все» of a collection (or any multi-selection): `requestSubscribe` for each id
    /// in order. The window then opens the collection's page in his Steam client, where Steam's
    /// own «Подписаться на все» subscribes to every file at once.
    public func requestSubscribeAll(workshopIDs: [String], applyDisplay: String? = nil) throws -> [DownloadJob] {
        var jobs: [DownloadJob] = []
        var seen: Set<String> = []
        for id in workshopIDs {
            guard let normal = WorkshopID.normalize(id), seen.insert(normal).inserted else { continue }
            jobs.append(try requestSubscribe(workshopID: normal, applyDisplay: applyDisplay))
        }
        return jobs
    }
}

/// Splits tiles into those shown and those of blocked authors (Wallpaper Engine sorts these
/// last and hides them behind one stub tile; a click on it shows them dimmed).
public enum AuthorBlock {
    public static func partition(_ items: [WorkshopBrowseItem], blocked: Set<String>) -> (shown: [WorkshopBrowseItem], hidden: [WorkshopBrowseItem]) {
        var shown: [WorkshopBrowseItem] = []
        var hidden: [WorkshopBrowseItem] = []
        for item in items {
            if let creator = item.creator, blocked.contains(creator) { hidden.append(item) } else { shown.append(item) }
        }
        return (shown, hidden)
    }
}
