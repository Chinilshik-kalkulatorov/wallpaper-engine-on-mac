import Foundation

// The three public pages of the Workshop the catalogue reads, and their parsers (increment 11
// contract, round 1): the browse page (JSON inside `<script id="valve-ssr-data">`), the classic
// item page and an author's classic page. The shapes are the ones fetched signed out on
// 2026-12-02 (`content/reports/research11/workshop/fetched`). Each parser checks the pieces it
// stands on and throws `WorkshopCatalogError.formatChanged` when one is missing, so that a change
// on Steam's side is one clear state («Steam изменил формат страницы Мастерской») and never a
// half-read page.

// MARK: The browse page

/// One tile of the browse page.
public struct WorkshopBrowseItem: Codable, Sendable, Equatable, Identifiable {
    public var workshopID: String
    public var title: String
    public var shortDescription: String
    /// The author's public Steam id (17 digits).
    public var creator: String?
    /// The author's name, from the page's `creator_player_link_details`.
    public var authorName: String?
    /// 0: a Workshop file. 2: a collection.
    public var fileType: Int
    /// The preview picture, only when it is an https address on one of Steam's picture hosts.
    public var previewURL: String?
    public var timeCreated: Int64?
    public var timeUpdated: Int64?
    public var fileSize: Int64?
    public var tags: [String]
    public var subscriptions: Int64?
    public var favorited: Int64?
    public var views: Int64?
    public var numComments: Int64?
    /// The manifest of the file's content now; the Steam client names the same number.
    public var hcontentFile: String?
    /// 0 to 5; -1: not rated yet.
    public var starRating: Double?
    public var totalVotes: Int64?
    /// How many presets build on this wallpaper.
    public var numChildren: Int64?
    /// The ids of the children (the items of a collection).
    public var children: [String]

    public var id: String { workshopID }

    public init(workshopID: String, title: String) {
        self.workshopID = workshopID
        self.title = title
        shortDescription = ""
        fileType = 0
        tags = []
        children = []
    }

    public var isCollection: Bool { fileType == 2 }
    /// The trophy: Wallpaper Engine's tag Approved.
    public var isApproved: Bool { tags.contains("Approved") }
    public var isPreset: Bool { tags.contains("Preset") }
    /// scene, video, web, application or preset, by the tags.
    public var kind: String? { WorkshopFileDetails.kind(fromTags: tags) }
    public var contentRating: String? { WorkshopFileDetails.contentRating(fromTags: tags) }
    /// 0 to 5, nil while Steam has not enough ratings.
    public var stars: Int? { starRating.flatMap { $0 >= 0 ? Int($0.rounded()) : nil } }
    /// The small picture of the tile (about 12 KB).
    public var thumbnailURL: String? { previewURL.map { WorkshopCatalog.thumbnailAddress($0) } }

    /// What the library stores about the file (`saveMetadata`).
    public func record(fetchedAt: Int64) -> WorkshopFileDetails {
        var record = WorkshopFileDetails(workshopID: workshopID, result: 1, fetchedAt: fetchedAt)
        record.title = title
        record.shortDescription = shortDescription.isEmpty ? nil : shortDescription
        record.fileSize = fileSize
        record.previewURL = previewURL
        record.timeCreated = timeCreated
        record.timeUpdated = timeUpdated
        record.tags = tags
        record.kind = kind
        record.contentRating = contentRating
        record.consumerAppID = Int(SteamGate.appID)
        // 766 is how the Web API marks a collection; `WorkshopFileDetails.status` reads it.
        if isCollection { record.creatorAppID = 766 }
        record.creator = creator
        record.subscriptions = subscriptions
        record.favorited = favorited
        record.views = views
        record.hcontentFile = hcontentFile
        record.starRating = starRating
        record.totalVotes = totalVotes
        record.numComments = numComments
        record.numChildren = numChildren
        record.authorName = authorName
        return record
    }
}

/// A parameter of the query that Steam did not take as it was asked.
public struct WorkshopIgnoredParameter: Codable, Sendable, Equatable {
    /// The name in the address: `browsesort`, `days`, `p`, `searchtext`, `requiredtags[]`,
    /// `excludedtags[]`, `section`, `childpublishedfileid`, `created_date_range_filter_start`,
    /// `created_date_range_filter_end`.
    public var name: String
    public var asked: String
    /// What Steam used instead.
    public var served: String

    public init(name: String, asked: String, served: String) {
        self.name = name
        self.asked = asked
        self.served = served
    }

    public var russianText: String {
        "Steam не учёл параметр \(name): запрошено «\(asked)», использовано «\(served)»"
    }
}

/// One page of the browse page's results.
public struct WorkshopBrowsePage: Codable, Sendable, Equatable {
    /// The query as it was sent (normalized).
    public var query: WorkshopQuery
    public var address: String
    public var currentPage: Int
    /// At most 1000: Steam serves 1000 pages of a query.
    public var totalPages: Int
    public var totalCount: Int
    public var items: [WorkshopBrowseItem]
    /// Empty when Steam's echo of the query (`serverQuery`) equals what was asked.
    public var ignoredParameters: [WorkshopIgnoredParameter]
    public var fetchedAt: Int64
    /// The page comes from the catalogue's memory (younger than ten minutes) or its disk cache.
    public var fromCache = false
    /// How old what is shown is (1.1.0): nil or `.network` when Steam was asked for it now.
    public var staleness: WorkshopStaleness?

    public init(query: WorkshopQuery, address: String, currentPage: Int, totalPages: Int, totalCount: Int, items: [WorkshopBrowseItem],
                ignoredParameters: [WorkshopIgnoredParameter] = [], fetchedAt: Int64, fromCache: Bool = false) {
        self.query = query
        self.address = address
        self.currentPage = currentPage
        self.totalPages = totalPages
        self.totalCount = totalCount
        self.items = items
        self.ignoredParameters = ignoredParameters
        self.fetchedAt = fetchedAt
        self.fromCache = fromCache
    }

    public static let steamLimitText = "Steam показывает не больше 1000 страниц одного запроса"
    public static let emptyText = "По вашему запросу обоев не найдено"

    /// The query has more results than the 1000 pages Steam serves.
    public var reachesSteamLimit: Bool {
        totalPages >= WorkshopQuery.maximumPage && totalCount > WorkshopQuery.maximumPage * WorkshopQuery.pageSize
    }

    public var isEmpty: Bool { items.isEmpty }
}

public enum WorkshopBrowseParser {
    /// The keys of one result that the catalogue reads. The live shape check prints which of
    /// them a real page carries; the parser itself insists on `required`.
    public static let expectedResultKeys = [
        "publishedfileid", "creator", "file_type", "preview_url", "title", "short_description", "time_created", "time_updated",
        "file_size", "tags", "subscriptions", "favorited", "views", "num_comments_public", "hcontent_file", "star_rating",
        "total_votes", "num_children", "children",
    ]
    public static let requiredResultKeys = ["publishedfileid", "title", "preview_url", "tags", "file_size", "time_updated"]
    public static let expectedDataKeys = ["eresult", "current_page", "total_pages", "total_count", "results", "creator_player_link_details"]
    static let scriptMarker = "id=\"valve-ssr-data\""

    static func changed(_ what: String) -> WorkshopCatalogError {
        .formatChanged("browse page: \(what)")
    }

    /// A JSON object out of a page. Brackets nested deeper than `BoundedJSON.maximumDepth` are
    /// not read (they would overflow the stack of a concurrency thread): the page is then
    /// reported like any other that is not the known JSON, as format-changed.
    static func object(_ data: Data) -> [String: Any]? {
        BoundedJSON.object(data)
    }

    static func object(_ value: Any?) -> [String: Any]? {
        if let object = value as? [String: Any] { return object }
        if let text = value as? String { return object(Data(text.utf8)) }
        return nil
    }

    /// The pieces of the page the parser and the shape check both stand on.
    struct Pieces {
        var data: [String: Any]
        var results: [[String: Any]]
        var serverQuery: [String: Any]
        /// "serverQuery" (the loader data) or "queryKey" (the browse query's own key).
        var serverQuerySource: String
    }

    static func pieces(_ page: Data) throws -> Pieces {
        guard !page.isEmpty else { throw WorkshopCatalogError.unavailable("browse page: the reply is empty") }
        let html = WorkshopHTML.Page(page)
        guard let script = html.element(startTagContaining: scriptMarker) else { throw changed("no valve-ssr-data script") }
        guard let root = object(Data(html.bytes[script.inner])) else { throw changed("the valve-ssr-data script is not a JSON object") }
        guard let context = root["renderContext"] as? [String: Any] else { throw changed("no renderContext") }
        guard let queryData = object(context["queryData"]) else { throw changed("renderContext.queryData is not JSON") }
        guard let queries = queryData["queries"] as? [Any] else { throw changed("queryData has no queries") }
        var browse: [String: Any]?
        var key: [Any] = []
        for case let query as [String: Any] in queries {
            if let queryKey = query["queryKey"] as? [Any], (queryKey.first as? String) == "workshop_browse" {
                browse = query
                key = queryKey
                break
            }
        }
        guard let browse else { throw changed("no workshop_browse query") }
        guard let state = browse["state"] as? [String: Any] else { throw changed("the workshop_browse query has no state") }
        guard let data = state["data"] as? [String: Any] else {
            let failure = state["error"]
            if (state["status"] as? String) == "error" || !(failure == nil || failure is NSNull) {
                throw WorkshopCatalogError.unavailable("browse page: Steam's own query failed")
            }
            throw changed("the workshop_browse query has no data")
        }
        guard let result = WorkshopClient.int64(data["eresult"]) else { throw changed("no eresult") }
        guard result == 1 else { throw WorkshopCatalogError.unavailable("browse page: Steam answers the query with result \(result)") }
        var results: [[String: Any]] = []
        if let list = data["results"] as? [Any] {
            for entry in list {
                guard let entry = entry as? [String: Any] else { throw changed("a result is not an object") }
                results.append(entry)
            }
        } else if data["results"] != nil || (WorkshopClient.int64(data["total_count"]) ?? 1) != 0 {
            throw changed("no results list")
        }
        // The query as Steam parsed it: the loader data's `serverQuery`, or the key of the query.
        var serverQuery: [String: Any]?
        var source = "serverQuery"
        for entry in (root["loaderData"] as? [Any]) ?? [] {
            if let loader = object(entry), let query = loader["serverQuery"] as? [String: Any] {
                serverQuery = query
                break
            }
        }
        if serverQuery == nil, key.count > 1, let query = key[1] as? [String: Any] {
            serverQuery = query
            source = "queryKey"
        }
        guard let serverQuery else { throw changed("no serverQuery") }
        return Pieces(data: data, results: results, serverQuery: serverQuery, serverQuerySource: source)
    }

    static func strings(_ value: Any?) -> [String] {
        ((value as? [Any]) ?? []).compactMap { WorkshopClient.string($0) }
    }

    /// Compares Steam's echo of the query with what was asked.
    static func ignoredParameters(asked query: WorkshopQuery, served: [String: Any]) -> [WorkshopIgnoredParameter] {
        var ignored: [WorkshopIgnoredParameter] = []
        func compare(_ name: String, _ asked: String, _ served: String) {
            if asked != served { ignored.append(WorkshopIgnoredParameter(name: name, asked: asked, served: served)) }
        }
        compare("section", query.section.rawValue, WorkshopClient.string(served["section"]) ?? "")
        compare("browsesort", query.sort.browseSort, WorkshopClient.string(served["browse_sort"]) ?? "")
        if let days = query.days {
            compare("days", String(days), WorkshopClient.string(served["trend_days"]) ?? "")
        }
        compare("p", String(query.page), WorkshopClient.string(served["page"]) ?? "")
        compare("searchtext", query.searchText, (WorkshopClient.string(served["search_text"]) ?? "").trimmingCharacters(in: .whitespacesAndNewlines))
        // The excluded tags as the address sent them (the portrait resolutions included).
        for (name, asked, key) in [("requiredtags[]", query.requiredTags, "required_tags"), ("excludedtags[]", query.sentExcludedTags, "excluded_tags")] {
            let servedTags = strings(served[key])
            if Set(asked) != Set(servedTags) {
                ignored.append(WorkshopIgnoredParameter(name: name, asked: asked.joined(separator: ", "), served: servedTags.joined(separator: ", ")))
            }
        }
        compare("childpublishedfileid", query.childOf ?? "", WorkshopClient.string(served["childpublishedfileid"]) ?? "")
        let range = served["date_range_created"] as? [String: Any]
        func stamp(_ value: Any?) -> String {
            guard let number = WorkshopClient.int64(value), number != 0 else { return "" }
            return String(number)
        }
        compare("created_date_range_filter_start", query.createdFrom.map { String($0) } ?? "", stamp(range?["timestamp_start"]))
        compare("created_date_range_filter_end", query.createdUntil.map { String($0) } ?? "", stamp(range?["timestamp_end"]))
        return ignored
    }

    static func item(_ entry: [String: Any], authors: [String: String], rules: WorkshopRequestRules) throws -> WorkshopBrowseItem {
        for key in requiredResultKeys where entry[key] == nil { throw changed("a result has no \(key)") }
        guard let id = WorkshopClient.string(entry["publishedfileid"]).flatMap({ WorkshopID.normalize($0) }) else { throw changed("a result's publishedfileid is not an id") }
        guard let title = entry["title"] as? String else { throw changed("a result's title is not text") }
        guard let tagList = entry["tags"] as? [Any] else { throw changed("a result's tags are not a list") }
        var item = WorkshopBrowseItem(workshopID: id, title: title)
        item.shortDescription = (entry["short_description"] as? String) ?? ""
        item.creator = WorkshopFileDetails.steamID(WorkshopClient.string(entry["creator"]))
        item.authorName = item.creator.flatMap { authors[$0] }
        item.fileType = Int(WorkshopClient.int64(entry["file_type"]) ?? 0)
        if let preview = entry["preview_url"] as? String, rules.isPictureAddress(preview) { item.previewURL = preview }
        item.timeCreated = WorkshopClient.int64(entry["time_created"])
        item.timeUpdated = WorkshopClient.int64(entry["time_updated"])
        item.fileSize = WorkshopClient.int64(entry["file_size"]).flatMap { WorkshopFileDetails.plausibleSize($0) }
        for case let tag as [String: Any] in tagList {
            if let name = WorkshopClient.string(tag["tag"]), !name.isEmpty { item.tags.append(name) }
        }
        item.subscriptions = WorkshopClient.int64(entry["subscriptions"])
        item.favorited = WorkshopClient.int64(entry["favorited"])
        item.views = WorkshopClient.int64(entry["views"])
        item.numComments = WorkshopClient.int64(entry["num_comments_public"])
        item.hcontentFile = WorkshopClient.string(entry["hcontent_file"]).flatMap { WorkshopID.normalize($0) }
        item.starRating = (entry["star_rating"] as? NSNumber)?.doubleValue ?? (entry["star_rating"] as? String).flatMap { Double($0) }
        item.totalVotes = WorkshopClient.int64(entry["total_votes"])
        item.numChildren = WorkshopClient.int64(entry["num_children"])
        for case let child as [String: Any] in (entry["children"] as? [Any]) ?? [] {
            if let childID = WorkshopClient.string(child["publishedfileid"]).flatMap({ WorkshopID.normalize($0) }) { item.children.append(childID) }
        }
        return item
    }

    /// Reads one browse page that was asked for with `query`.
    public static func parse(_ page: Data, query asked: WorkshopQuery, fetchedAt: Int64 = Int64(Date().timeIntervalSince1970),
                             rules: WorkshopRequestRules = WorkshopRequestRules()) throws -> WorkshopBrowsePage {
        let query = asked.normalized
        let pieces = try pieces(page)
        guard let application = WorkshopClient.int64(pieces.serverQuery["appid"]) else { throw changed("serverQuery has no appid") }
        guard String(application) == SteamGate.appID else { throw changed("the page answers for application \(application)") }
        guard let current = WorkshopClient.int64(pieces.data["current_page"]), let pages = WorkshopClient.int64(pieces.data["total_pages"]),
              let total = WorkshopClient.int64(pieces.data["total_count"]), current >= 0, pages >= 0, total >= 0 else {
            throw changed("no current_page, total_pages or total_count")
        }
        var authors: [String: String] = [:]
        for case let details as [String: Any] in (pieces.data["creator_player_link_details"] as? [Any]) ?? [] {
            guard let data = details["public_data"] as? [String: Any], let id = WorkshopFileDetails.steamID(WorkshopClient.string(data["steamid"])),
                  let name = data["persona_name"] as? String, !name.isEmpty else { continue }
            authors[id] = name
        }
        var items: [WorkshopBrowseItem] = []
        var seen: Set<String> = []
        for entry in pieces.results {
            let item = try item(entry, authors: authors, rules: rules)
            if seen.insert(item.workshopID).inserted { items.append(item) }
        }
        return WorkshopBrowsePage(query: query, address: query.address(), currentPage: Int(clamping: current), totalPages: Int(clamping: pages),
                                  totalCount: Int(clamping: total), items: items,
                                  ignoredParameters: ignoredParameters(asked: query, served: pieces.serverQuery), fetchedAt: fetchedAt)
    }
}

// MARK: The item page

/// An item another item needs (`div#RequiredItems`); for a preset, its base wallpaper.
public struct WorkshopRequiredItem: Codable, Sendable, Equatable {
    public var workshopID: String
    public var title: String

    public init(workshopID: String, title: String) {
        self.workshopID = workshopID
        self.title = title
    }
}

/// What the classic item page says.
public struct WorkshopItemPage: Codable, Sendable, Equatable {
    public struct TagGroup: Codable, Sendable, Equatable {
        /// Steam's name of the group: Type, Age Rating, Genre, Resolution, Category, Miscellaneous.
        public var name: String
        public var tags: [String]

        public init(name: String, tags: [String]) {
            self.name = name
            self.tags = tags
        }
    }

    public struct Author: Codable, Sendable, Equatable {
        public var name: String
        /// The public Steam id, from the page's mini-profile number.
        public var steamID: String?
        /// `id/<name>` or `profiles/<17 digits>`.
        public var profilePath: String?
        /// 1.1.1 touch-up: the address of the author's small picture (Steam's avatar), on a picture
        /// host; nil when the page has none.
        public var avatarURL: String?

        public init(name: String, steamID: String? = nil, profilePath: String? = nil, avatarURL: String? = nil) {
            self.name = name
            self.steamID = steamID
            self.profilePath = profilePath
            self.avatarURL = avatarURL
        }
    }

    public var workshopID: String
    public var title: String
    /// The description as plain text.
    public var descriptionText: String
    /// The pictures of the page without size parameters, the main one first.
    public var previews: [String]
    public var requiredItems: [WorkshopRequiredItem]
    public var tagGroups: [TagGroup]
    public var author: Author?
    /// "6.412 MB" as bytes: exact to the page's three decimals.
    public var fileSize: Int64?
    /// Exact to the minute (the page writes Pacific time).
    public var timeCreated: Int64?
    public var timeUpdated: Int64?
    public var visitors: Int64?
    public var subscribers: Int64?
    public var favorites: Int64?
    /// 0 to 5; nil while Steam has not enough ratings.
    public var ratingStars: Int?
    public var ratingCount: Int64?
    public var commentCount: Int64?
    /// «items that depend on this item»: the presets of a wallpaper.
    public var dependantCount: Int64?
    public var collectionCount: Int64?

    public init(workshopID: String, title: String, descriptionText: String = "", previews: [String] = [], requiredItems: [WorkshopRequiredItem] = [],
                tagGroups: [TagGroup] = [], author: Author? = nil, fileSize: Int64? = nil, timeCreated: Int64? = nil, timeUpdated: Int64? = nil,
                visitors: Int64? = nil, subscribers: Int64? = nil, favorites: Int64? = nil, ratingStars: Int? = nil, ratingCount: Int64? = nil,
                commentCount: Int64? = nil, dependantCount: Int64? = nil, collectionCount: Int64? = nil) {
        self.workshopID = workshopID
        self.title = title
        self.descriptionText = descriptionText
        self.previews = previews
        self.requiredItems = requiredItems
        self.tagGroups = tagGroups
        self.author = author
        self.fileSize = fileSize
        self.timeCreated = timeCreated
        self.timeUpdated = timeUpdated
        self.visitors = visitors
        self.subscribers = subscribers
        self.favorites = favorites
        self.ratingStars = ratingStars
        self.ratingCount = ratingCount
        self.commentCount = commentCount
        self.dependantCount = dependantCount
        self.collectionCount = collectionCount
    }

    public var tags: [String] { tagGroups.flatMap(\.tags) }
    public var previewURL: String? { previews.first }
    public var isPreset: Bool { tags.contains("Preset") }
    /// The base wallpaper of a preset: its required item.
    public var presetBaseID: String? { isPreset ? requiredItems.first?.workshopID : nil }
}

public enum WorkshopItemPageParser {
    /// What the live shape check looks for; `required` is what the parser insists on.
    public static let expectedPieces = ["file id", "application", "title", "description", "posted", "file size", "tags", "author", "preview", "stats table", "rating"]
    public static let requiredPieces = ["file id", "application", "title", "description", "posted"]
    /// The account number of a mini-profile plus this is the public Steam id.
    static let steamIDBase: Int64 = 76_561_197_960_265_728

    static func changed(_ what: String) -> WorkshopCatalogError {
        .formatChanged("item page: \(what)")
    }

    /// The text between `marker` and the next `terminator`.
    static func text(after marker: String, upTo terminator: String, in page: WorkshopHTML.Page, from: Int = 0, until: Int? = nil) -> String? {
        guard let start = page.find(marker, from: from, until: until) else { return nil }
        let begin = start + marker.utf8.count
        guard let end = page.find(terminator, from: begin, until: until), end - begin <= 4096 else { return nil }
        return page.text(begin..<end)
    }

    /// Steam's own error page (a removed or hidden file, an unknown id): its message, or nil when
    /// the page is something else.
    static func errorMessage(in page: WorkshopHTML.Page) -> String? {
        guard let message = page.element(startTagContaining: "id=\"message\"") else { return nil }
        let text = WorkshopHTML.plainText(page.text(message.inner)).replacingOccurrences(of: "\n", with: " ")
        return text.isEmpty ? "Steam shows an error page" : String(text.prefix(300))
    }

    /// The address of a picture without its size parameters, when it is on a picture host.
    static func pictureBase(_ address: String, rules: WorkshopRequestRules) -> String? {
        let decoded = WorkshopHTML.decodeEntities(address.trimmingCharacters(in: .whitespacesAndNewlines))
        let base = decoded.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? decoded
        return rules.isPictureAddress(base) ? base : nil
    }

    static func anchors(in page: WorkshopHTML.Page, of element: WorkshopHTML.Page.Element) -> [(href: String, text: String)] {
        page.elements(startTagContaining: "href=", from: element.inner.lowerBound, until: element.inner.upperBound).compactMap { anchor in
            guard let href = page.attribute("href", of: anchor.startTag) else { return nil }
            return (href, WorkshopHTML.plainText(page.text(anchor.inner)))
        }
    }

    /// Which of `expectedPieces` a page carries (for the live shape check; nothing is thrown).
    public static func presentPieces(_ data: Data) -> [String: Bool] {
        let page = WorkshopHTML.Page(data)
        var present: [String: Bool] = [:]
        present["file id"] = text(after: "SubscribeItem( '", upTo: "'", in: page) != nil || text(after: "publishedfileid = '", upTo: "'", in: page) != nil
        present["application"] = page.contains("data-miniprofile-appid=\"")
        present["title"] = page.element(startTagContaining: "class=\"workshopItemTitle\"") != nil
        present["description"] = page.element(startTagContaining: "id=\"highlightContent\"") != nil
        let labels = page.elements(startTagContaining: "class=\"detailsStatLeft\"").map { WorkshopHTML.plainText(page.text($0.inner)).lowercased() }
        present["posted"] = labels.contains { $0.hasPrefix("posted") }
        present["file size"] = labels.contains { $0.hasPrefix("file size") }
        present["tags"] = page.contains("class=\"workshopTags\"")
        present["author"] = page.contains("class=\"creatorsBlock\"")
        present["preview"] = page.contains("id=\"previewImageMain\"") || page.contains("id=\"previewImage\"")
        present["stats table"] = page.contains("class=\"stats_table\"")
        present["rating"] = page.contains("class=\"fileRatingDetails\"")
        present["required items"] = page.contains("id=\"RequiredItems\"")
        return present
    }

    /// Reads the item page of `workshopID`. `now` settles the year of a date the page writes
    /// without one.
    public static func parse(_ data: Data, workshopID: String, now: Date = Date(), rules: WorkshopRequestRules = WorkshopRequestRules()) throws -> WorkshopItemPage {
        guard let asked = WorkshopID.normalize(workshopID) else { throw WorkshopCatalogError.invalid("\(workshopID) is not a Workshop id") }
        guard !data.isEmpty else { throw WorkshopCatalogError.unavailable("item page: the reply is empty") }
        let page = WorkshopHTML.Page(data)

        // A collection has its own page; it is not a wallpaper.
        if page.contains("SubscribeCollection(") || page.contains("class=\"collectionChildren\"") {
            throw WorkshopCatalogError.invalid("\(asked) is a Workshop collection, not a wallpaper")
        }
        let subscribe = text(after: "SubscribeItem( '", upTo: ")", in: page)
        let pageID = subscribe.flatMap { WorkshopID.normalize(String($0.prefix { $0 != "'" })) }
            ?? text(after: "publishedfileid = '", upTo: "'", in: page).flatMap { WorkshopID.normalize($0) }
        guard let pageID else {
            if page.element(startTagContaining: "class=\"workshopItemTitle\"") == nil, errorMessage(in: page) != nil { throw WorkshopCatalogError.gone(asked) }
            throw changed("no file id")
        }
        guard pageID == asked else { throw changed("the page is about file \(pageID), not \(asked)") }
        // SubscribeItem( '<file>', '<application>' ): split at the quotes, the application is the third piece.
        let subscribeParts = subscribe.map { $0.split(separator: "'", omittingEmptySubsequences: false).map(String.init) } ?? []
        let application = text(after: "data-miniprofile-appid=\"", upTo: "\"", in: page) ?? (subscribeParts.count >= 4 ? subscribeParts[2] : nil)
        guard let application, WorkshopID.normalize(application) != nil else { throw changed("no application id") }
        guard application == SteamGate.appID else { throw WorkshopCatalogError.invalid("\(asked) is a file of application \(application), not of Wallpaper Engine") }

        guard let titleElement = page.element(startTagContaining: "class=\"workshopItemTitle\"") else { throw changed("no title") }
        guard let descriptionElement = page.element(startTagContaining: "id=\"highlightContent\"") else { throw changed("no description block") }
        var item = WorkshopItemPage(workshopID: asked, title: WorkshopHTML.plainText(page.text(titleElement.inner)).replacingOccurrences(of: "\n", with: " "),
                                    descriptionText: WorkshopHTML.plainText(page.text(descriptionElement.inner)), previews: [], requiredItems: [], tagGroups: [])

        // File size, Posted, Updated: two columns of the same length.
        let labels = page.elements(startTagContaining: "class=\"detailsStatLeft\"").map { WorkshopHTML.plainText(page.text($0.inner)).lowercased() }
        let values = page.elements(startTagContaining: "class=\"detailsStatRight\"").map { WorkshopHTML.plainText(page.text($0.inner)) }
        guard labels.count == values.count else { throw changed("the details columns differ in length") }
        var posted: String?
        for (label, value) in zip(labels, values) {
            if label.hasPrefix("file size") { item.fileSize = WorkshopHTML.byteCount(value) }
            if label.hasPrefix("posted") { posted = value }
            if label.hasPrefix("updated") { item.timeUpdated = WorkshopHTML.pageDate(value, now: now) }
        }
        guard let posted else { throw changed("no Posted line") }
        guard let created = WorkshopHTML.pageDate(posted, now: now) else { throw changed("the Posted date is not in the known form") }
        item.timeCreated = created

        // Visitors, subscribers, favourites.
        if let table = page.element(startTagContaining: "class=\"stats_table\"") {
            for row in page.elements(startTagContaining: "<tr", from: table.inner.lowerBound, until: table.inner.upperBound) {
                let cells = page.elements(startTagContaining: "<td", from: row.inner.lowerBound, until: row.inner.upperBound).map { WorkshopHTML.plainText(page.text($0.inner)) }
                guard cells.count == 2, let number = WorkshopHTML.count(cells[0]) else { continue }
                let label = cells[1].lowercased()
                if label.contains("visitor") { item.visitors = number }
                if label.contains("subscriber") { item.subscribers = number }
                if label.contains("favorite") { item.favorites = number }
            }
        }

        // Stars and the number of ratings.
        if let rating = page.element(startTagContaining: "class=\"fileRatingDetails\""),
           let image = page.startTags(containing: "src=", from: rating.inner.lowerBound, until: rating.inner.upperBound).first,
           let source = page.attribute("src", of: image), let file = source.split(separator: "/").last, file.contains("-star"),
           let stars = Int(file.prefix { $0.isNumber }), (0...5).contains(stars) {
            item.ratingStars = stars
        }
        if let ratings = page.element(startTagContaining: "class=\"numRatings\"") {
            item.ratingCount = WorkshopHTML.leadingCount(WorkshopHTML.plainText(page.text(ratings.inner)))
        }

        // Tags by group.
        for element in page.elements(startTagContaining: "class=\"workshopTags\"") {
            var name = ""
            if let title = page.element(startTagContaining: "class=\"workshopTagsTitle\"", from: element.inner.lowerBound, until: element.inner.upperBound) {
                name = WorkshopHTML.plainText(page.text(title.inner)).trimmingCharacters(in: CharacterSet(charactersIn: ": ").union(.whitespaces))
            }
            let tags = anchors(in: page, of: element).map(\.text).filter { !$0.isEmpty }
            if !tags.isEmpty { item.tagGroups.append(WorkshopItemPage.TagGroup(name: name, tags: tags)) }
        }

        // Required items: for a preset, its base wallpaper.
        if let required = page.element(startTagContaining: "id=\"RequiredItems\"") {
            for anchor in anchors(in: page, of: required) {
                guard let id = WorkshopID.fromAddressOrID(anchor.href), !item.requiredItems.contains(where: { $0.workshopID == id }) else { continue }
                item.requiredItems.append(WorkshopRequiredItem(workshopID: id, title: anchor.text.replacingOccurrences(of: "\n", with: " ")))
            }
        }

        // The author: the first block of «Created by».
        if let creators = page.element(startTagContaining: "class=\"creatorsBlock\""),
           let content = page.element(startTagContaining: "class=\"friendBlockContent\"", from: creators.inner.lowerBound, until: creators.inner.upperBound) {
            let inner = page.text(content.inner)
            let nameMarkup = inner.range(of: "<br", options: .caseInsensitive).map { String(inner[..<$0.lowerBound]) } ?? inner
            var author = WorkshopItemPage.Author(name: WorkshopHTML.plainText(nameMarkup).replacingOccurrences(of: "\n", with: " "))
            if let number = text(after: "data-miniprofile=\"", upTo: "\"", in: page, from: creators.inner.lowerBound, until: creators.inner.upperBound).flatMap({ Int64($0) }),
               number > 0, number <= Int64(UInt32.max) {
                author.steamID = WorkshopFileDetails.steamID(String(steamIDBase + number))
            }
            if let overlay = page.startTags(containing: "class=\"friendBlockLinkOverlay\"", from: creators.inner.lowerBound, until: creators.inner.upperBound).first,
               let href = page.attribute("href", of: overlay) {
                author.profilePath = WorkshopAuthorPageParser.profilePath(href)
                if author.steamID == nil, let path = author.profilePath, path.hasPrefix("profiles/") { author.steamID = WorkshopFileDetails.steamID(String(path.dropFirst(9))) }
            }
            // 1.1.1 touch-up: the avatar, for the details of «Установлено» (Wallpaper Engine shows it).
            if let avatar = page.element(startTagContaining: "class=\"playerAvatar", from: creators.inner.lowerBound, until: creators.inner.upperBound),
               let image = page.startTags(containing: "src=", from: avatar.inner.lowerBound, until: avatar.inner.upperBound, limit: 1).first,
               let source = page.attribute("src", of: image) {
                author.avatarURL = pictureBase(source, rules: rules)
            }
            if !author.name.isEmpty { item.author = author }
        }

        // Pictures: the main one, then the full pictures of the strip.
        var previews: [String] = []
        func add(_ address: String?) {
            guard let address, let base = pictureBase(address, rules: rules), !previews.contains(base) else { return }
            previews.append(base)
        }
        for marker in ["id=\"previewImageMain\"", "id=\"previewImage\""] {
            add(page.startTags(containing: marker, limit: 1).first.flatMap { page.attribute("src", of: $0) })
        }
        if let list = page.find("rgFullScreenshotURLs = ["), let end = page.find("];", from: list) {
            var cursor = list
            while let found = page.find("'url':", from: cursor, until: end), previews.count < 64 {
                cursor = found + 6
                add(text(after: "'", upTo: "'", in: page, from: cursor, until: end))
            }
        }
        if previews.isEmpty {
            add(page.startTags(containing: "rel=\"image_src\"", limit: 1).first.flatMap { page.attribute("href", of: $0) })
        }
        item.previews = previews

        // Comments, presets that depend on this item, collections that hold it.
        if let count = text(after: "_totalcount\">", upTo: "<", in: page) { item.commentCount = WorkshopHTML.count(count) }
        for element in page.elements(startTagContaining: "class=\"parentCollectionsNumOthers\"") {
            for anchor in anchors(in: page, of: element) {
                guard let number = WorkshopHTML.leadingCount(anchor.text) else { continue }
                if anchor.href.contains("section=collections") { item.collectionCount = number } else if anchor.href.contains("childpublishedfileid=") { item.dependantCount = number }
            }
        }
        return item
    }
}

// MARK: An author's page

/// One page of an author's Workshop files of Wallpaper Engine, newest first.
public struct WorkshopAuthorPage: Codable, Sendable, Equatable {
    public struct Item: Codable, Sendable, Equatable, Identifiable {
        public var workshopID: String
        public var title: String
        public var previewURL: String?
        /// 0 to 5; nil while Steam has not enough ratings.
        public var stars: Int?
        /// The start of the description, as the page's hover text gives it.
        public var shortDescription: String

        public init(workshopID: String, title: String, previewURL: String? = nil, stars: Int? = nil, shortDescription: String = "") {
            self.workshopID = workshopID
            self.title = title
            self.previewURL = previewURL
            self.stars = stars
            self.shortDescription = shortDescription
        }

        public var id: String { workshopID }
        public var thumbnailURL: String? { previewURL.map { WorkshopCatalog.thumbnailAddress($0) } }
    }

    public var authorName: String
    /// `id/<name>` or `profiles/<17 digits>`.
    public var profilePath: String
    public var steamID: String?
    public var page: Int
    public var totalCount: Int
    public var items: [Item]
    public var fetchedAt: Int64
    public var fromCache = false
    /// How old what is shown is (1.1.0): nil or `.network` when Steam was asked for it now.
    public var staleness: WorkshopStaleness?

    public init(authorName: String, profilePath: String, steamID: String? = nil, page: Int = 1, totalCount: Int, items: [Item], fetchedAt: Int64 = 0,
                fromCache: Bool = false) {
        self.authorName = authorName
        self.profilePath = profilePath
        self.steamID = steamID
        self.page = page
        self.totalCount = totalCount
        self.items = items
        self.fetchedAt = fetchedAt
        self.fromCache = fromCache
    }

    public var totalPages: Int { max(1, (totalCount + WorkshopQuery.pageSize - 1) / WorkshopQuery.pageSize) }
}

public enum WorkshopAuthorPageParser {
    public static let expectedPieces = ["author", "paging", "items", "item id", "item title", "item preview", "item rating", "hover text"]

    static func changed(_ what: String) -> WorkshopCatalogError {
        .formatChanged("author page: \(what)")
    }

    /// `id/<name>` or `profiles/<digits>` out of a profile address.
    static func profilePath(_ address: String) -> String? {
        guard let url = URL(string: address), let host = url.host?.lowercased(), host == "steamcommunity.com" else { return nil }
        let parts = url.path.split(separator: "/").map(String.init)
        guard parts.count >= 2, parts[0] == "id" || parts[0] == "profiles", !parts[1].isEmpty else { return nil }
        if parts[0] == "profiles", WorkshopFileDetails.steamID(parts[1]) == nil { return nil }
        return parts[0] + "/" + parts[1]
    }

    /// The numbers of "Showing 1-30 of 87 entries".
    static func numbers(in text: String) -> [Int64] {
        var result: [Int64] = []
        var run = ""
        for character in text + " " {
            if character.isASCII, character.isNumber || (character == "," && !run.isEmpty) {
                run.append(character)
            } else if !run.isEmpty {
                if let number = WorkshopHTML.count(run) { result.append(number) }
                run = ""
            }
        }
        return result
    }

    /// The longest hover object that is read, the most hover texts of a page (a page lists 30
    /// files), and how many markers without a readable object are passed before the search ends.
    static let maximumHoverBytes = 65_536
    static let maximumHoverTexts = 1000
    static let maximumHoverFailures = 64

    static func hoverTexts(in page: WorkshopHTML.Page) -> [String: String] {
        var texts: [String: String] = [:]
        var cursor = 0
        var failures = 0
        let marker = "SharedFileBindMouseHover("
        while texts.count < maximumHoverTexts, failures < maximumHoverFailures, let found = page.find(marker, from: cursor) {
            cursor = found + marker.utf8.count
            // The closer is looked for only as far as an object may reach, so that a page full of
            // markers without a closer costs a window each and not the rest of the page each.
            guard let open = page.find("{", from: cursor, until: min(page.count, cursor + 200)) else {
                failures += 1
                continue
            }
            let window = min(page.count, open + maximumHoverBytes + 4)
            guard let close = page.find("} );", from: open, until: window) ?? page.find("});", from: open, until: window),
                  close - open <= maximumHoverBytes, let object = WorkshopBrowseParser.object(Data(page.bytes[open...close])),
                  let id = WorkshopClient.string(object["id"]).flatMap({ WorkshopID.normalize($0) }) else {
                failures += 1
                continue
            }
            texts[id] = (object["description"] as? String) ?? ""
            cursor = close
        }
        return texts
    }

    public static func presentPieces(_ data: Data) -> [String: Bool] {
        let page = WorkshopHTML.Page(data)
        return [
            "author": page.contains("id=\"HeaderUserInfoName\""),
            "paging": page.contains("class=\"workshopBrowsePagingInfo\""),
            "items": page.contains("class=\"workshopItem\""),
            "item id": page.contains("data-publishedfileid=\""),
            "item title": page.contains("class=\"workshopItemTitle"),
            "item preview": page.contains("class=\"workshopItemPreviewImage"),
            "item rating": page.contains("class=\"fileRating\""),
            "hover text": page.contains("SharedFileBindMouseHover("),
        ]
    }

    /// Reads one page of an author's files. `asked` is the page number that was asked for.
    public static func parse(_ data: Data, page asked: Int = 1, fetchedAt: Int64 = Int64(Date().timeIntervalSince1970),
                             rules: WorkshopRequestRules = WorkshopRequestRules()) throws -> WorkshopAuthorPage {
        guard !data.isEmpty else { throw WorkshopCatalogError.unavailable("author page: the reply is empty") }
        let page = WorkshopHTML.Page(data)
        guard let header = page.element(startTagContaining: "id=\"HeaderUserInfoName\"") else {
            if let message = WorkshopItemPageParser.errorMessage(in: page) { throw WorkshopCatalogError.invalid("Steam shows no Workshop page for this author: \(message)") }
            throw changed("no profile header")
        }
        guard let link = WorkshopItemPageParser.anchors(in: page, of: header).first, let path = profilePath(link.href) else { throw changed("the profile header names no profile") }
        guard !link.text.isEmpty else { throw changed("the profile header names no author") }
        var result = WorkshopAuthorPage(authorName: link.text.replacingOccurrences(of: "\n", with: " "), profilePath: path, steamID: nil, page: max(1, asked), totalCount: 0, items: [], fetchedAt: fetchedAt)
        if path.hasPrefix("profiles/") { result.steamID = WorkshopFileDetails.steamID(String(path.dropFirst(9))) }

        let hover = hoverTexts(in: page)
        for element in page.elements(startTagContaining: "class=\"workshopItem\"") {
            guard let anchor = page.startTags(containing: "data-publishedfileid=\"", from: element.inner.lowerBound, until: element.inner.upperBound).first,
                  let id = page.attribute("data-publishedfileid", of: anchor).flatMap({ WorkshopID.normalize($0) }) else { throw changed("an item has no file id") }
            // The page is asked for one application; a file of another one is not a wallpaper.
            if let application = page.attribute("data-appid", of: anchor), application != SteamGate.appID { continue }
            guard let titleElement = page.element(startTagContaining: "class=\"workshopItemTitle", from: element.inner.lowerBound, until: element.inner.upperBound) else {
                throw changed("an item has no title")
            }
            var item = WorkshopAuthorPage.Item(workshopID: id, title: WorkshopHTML.plainText(page.text(titleElement.inner)).replacingOccurrences(of: "\n", with: " "),
                                               previewURL: nil, stars: nil, shortDescription: hover[id] ?? "")
            if let image = page.startTags(containing: "class=\"workshopItemPreviewImage", from: element.inner.lowerBound, until: element.inner.upperBound).first {
                item.previewURL = page.attribute("src", of: image).flatMap { WorkshopItemPageParser.pictureBase($0, rules: rules) }
            }
            if let rating = page.startTags(containing: "class=\"fileRating\"", from: element.inner.lowerBound, until: element.inner.upperBound).first,
               let file = page.attribute("src", of: rating)?.split(separator: "/").last, file.contains("-star"), let stars = Int(file.prefix { $0.isNumber }), (0...5).contains(stars) {
                item.stars = stars
            }
            if !result.items.contains(where: { $0.workshopID == id }) { result.items.append(item) }
        }
        if result.items.isEmpty, page.contains("data-publishedfileid=\"") { throw changed("the page lists files, but not in the known form") }

        if let info = page.element(startTagContaining: "class=\"workshopBrowsePagingInfo\"") {
            let found = numbers(in: WorkshopHTML.plainText(page.text(info.inner)))
            guard found.count == 3, found[0] >= 1, found[1] >= found[0], found[2] >= found[1] else { throw changed("the paging line is not «Showing a-b of n entries»") }
            result.totalCount = Int(clamping: found[2])
            result.page = Int(clamping: (found[0] - 1) / Int64(WorkshopQuery.pageSize) + 1)
        } else {
            guard result.items.isEmpty else { throw changed("no paging line") }
        }
        return result
    }
}
