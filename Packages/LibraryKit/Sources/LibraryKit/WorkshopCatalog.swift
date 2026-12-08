import Foundation

// The Workshop catalogue (increment 11 contract, round 1): what the «Мастерская» tab shows comes
// from Steam's public pages, read signed out through a `WorkshopTransport`.
//
//   browse   one GET of the browse page per page of tiles
//   details  one GET of the item page on selection (plain-text description, further previews,
//            required items, counts); the keyless Web API is the fallback
//   author   one GET of an author's page
//   picture  one GET per picture, from the three picture hosts only
//
// Pages are kept in memory for ten minutes. Nothing is fetched that was not asked for: there is
// no crawling, no look-ahead and no refresh in the background.

/// The details of one Workshop file, from its page or, when the page cannot be used, from the
/// keyless Web API.
public struct WorkshopItemDetails: Codable, Sendable, Equatable {
    public enum Source: String, Codable, Sendable {
        case page
        case api
    }

    public var workshopID: String
    public var source: Source
    public var title: String
    /// The description as plain text.
    public var descriptionText: String
    /// Pictures without size parameters, the main one first. The API knows only the main one.
    public var previews: [String]
    /// From the page only (`div#RequiredItems`).
    public var requiredItems: [WorkshopRequiredItem]
    public var tags: [String]
    /// The tags by Steam's groups; empty from the API.
    public var tagGroups: [WorkshopItemPage.TagGroup]
    public var authorName: String?
    /// The author's public Steam id.
    public var creator: String?
    public var authorProfilePath: String?
    public var fileSize: Int64?
    public var timeCreated: Int64?
    public var timeUpdated: Int64?
    /// False when the size is the page's three decimals and the times are the page's minutes.
    public var valuesAreExact: Bool
    public var subscriptions: Int64?
    public var favorited: Int64?
    public var views: Int64?
    /// 0 to 5; nil while Steam has not enough ratings, and always nil from the API.
    public var ratingStars: Int?
    public var ratingCount: Int64?
    public var commentCount: Int64?
    /// How many presets build on this wallpaper.
    public var presetCount: Int64?
    public var collectionCount: Int64?
    /// The manifest of the content now (the API and the browse page know it, the item page does not).
    public var hcontentFile: String?
    /// Why the item page was not used, when `source` is `api`.
    public var pageProblem: String?
    public var fetchedAt: Int64
    public var fromCache = false

    public var previewURL: String? { previews.first }
    public var isPreset: Bool { tags.contains("Preset") }
    public var isApproved: Bool { tags.contains("Approved") }
    public var kind: String? { WorkshopFileDetails.kind(fromTags: tags) }
    public var contentRating: String? { WorkshopFileDetails.contentRating(fromTags: tags) }
    /// The base wallpaper of a preset; known from the item page only.
    public var presetBaseID: String? { isPreset ? requiredItems.first?.workshopID : nil }

    public init(page: WorkshopItemPage, fetchedAt: Int64) {
        workshopID = page.workshopID
        source = .page
        title = page.title
        descriptionText = page.descriptionText
        previews = page.previews
        requiredItems = page.requiredItems
        tags = page.tags
        tagGroups = page.tagGroups
        authorName = page.author?.name
        creator = page.author?.steamID
        authorProfilePath = page.author?.profilePath
        fileSize = page.fileSize
        timeCreated = page.timeCreated
        timeUpdated = page.timeUpdated
        valuesAreExact = false
        subscriptions = page.subscribers
        favorited = page.favorites
        views = page.visitors
        ratingStars = page.ratingStars
        ratingCount = page.ratingCount
        commentCount = page.commentCount
        presetCount = page.dependantCount
        collectionCount = page.collectionCount
        self.fetchedAt = fetchedAt
    }

    public init(record: WorkshopFileDetails, pageProblem: String?, rules: WorkshopRequestRules = WorkshopRequestRules()) {
        workshopID = record.workshopID
        source = .api
        title = record.title ?? ""
        descriptionText = WorkshopHTML.plainText(bbcode: record.description ?? "")
        previews = record.previewURL.flatMap { WorkshopItemPageParser.pictureBase($0, rules: rules) }.map { [$0] } ?? []
        requiredItems = []
        tags = record.tags
        tagGroups = []
        authorName = record.authorName
        creator = record.creator
        fileSize = record.fileSize
        timeCreated = record.timeCreated
        timeUpdated = record.timeUpdated
        valuesAreExact = true
        subscriptions = record.subscriptions
        favorited = record.favorited
        views = record.views
        hcontentFile = record.hcontentFile
        self.pageProblem = pageProblem
        fetchedAt = record.fetchedAt
    }

    /// The same details with the exact values of the tile it was selected from: the browse page
    /// knows the size in bytes, the times in seconds, the manifest, the votes and the author's
    /// name; the item page rounds the first two and lacks the manifest.
    public func merged(with tile: WorkshopBrowseItem?) -> WorkshopItemDetails {
        guard let tile, tile.workshopID == workshopID else { return self }
        var copy = self
        if !valuesAreExact {
            if let size = tile.fileSize { copy.fileSize = size }
            if let created = tile.timeCreated { copy.timeCreated = created }
            if let updated = tile.timeUpdated { copy.timeUpdated = updated }
            copy.valuesAreExact = tile.fileSize != nil && tile.timeCreated != nil
        }
        if copy.hcontentFile == nil { copy.hcontentFile = tile.hcontentFile }
        if copy.ratingCount == nil { copy.ratingCount = tile.totalVotes }
        if copy.ratingStars == nil { copy.ratingStars = tile.stars }
        if copy.commentCount == nil { copy.commentCount = tile.numComments }
        if copy.presetCount == nil { copy.presetCount = tile.numChildren }
        if copy.authorName == nil { copy.authorName = tile.authorName }
        if copy.creator == nil { copy.creator = tile.creator }
        if copy.previews.isEmpty, let preview = tile.previewURL { copy.previews = [preview] }
        return copy
    }

    /// What the library stores about the file (`saveWorkshop(details:)` decides what replaces
    /// an earlier, more exact value).
    public var record: WorkshopFileDetails {
        var record = WorkshopFileDetails(workshopID: workshopID, result: 1, fetchedAt: fetchedAt)
        record.title = title
        record.description = descriptionText.isEmpty ? nil : descriptionText
        record.fileSize = fileSize
        record.previewURL = previewURL
        record.timeCreated = timeCreated
        record.timeUpdated = timeUpdated
        record.tags = tags
        record.kind = kind
        record.contentRating = contentRating
        record.consumerAppID = Int(SteamGate.appID)
        record.creator = creator
        record.subscriptions = subscriptions
        record.favorited = favorited
        record.views = views
        record.hcontentFile = hcontentFile
        if let ratingStars {
            record.starRating = Double(ratingStars)
        } else if source == .page {
            record.starRating = -1
        }
        record.totalVotes = ratingCount
        record.numComments = commentCount
        record.numChildren = presetCount
        record.authorName = authorName
        return record
    }
}

/// A picture as it came from a picture host.
public struct WorkshopPicture: Sendable, Equatable {
    public var data: Data
    /// png, jpg, gif or webp, by the first bytes.
    public var fileExtension: String
}

public actor WorkshopCatalog {
    public struct Configuration: Sendable {
        public var communityBase = "https://steamcommunity.com"
        public var apiBase = "https://api.steampowered.com"
        /// The language of the pages; the classic pages are read by their English labels.
        public var language = "english"
        public var rules = WorkshopRequestRules()
        /// How long a page that was read is served from memory.
        public var cacheSeconds: Double = 600
        public var maximumCachedPages = 120
        public var maximumCachedPictureBytes = 24 * 1024 * 1024
        public var now: @Sendable () -> Date = { Date() }

        public init() {}
    }

    enum Cached {
        case browse(WorkshopBrowsePage)
        case item(WorkshopItemPage)
        case author(WorkshopAuthorPage)
        case details(WorkshopItemDetails)
        /// Round 3: an author's files read and sorted here (`authorFiles`), a collection.
        case authorFiles([WorkshopBrowseItem], authorName: String, profilePath: String, totalCount: Int, hiddenByAge: Int)
        case collection(WorkshopCollection)
    }

    public let configuration: Configuration
    private let transport: any WorkshopTransport
    private var pages: [String: (storedAt: Date, value: Cached)] = [:]
    private var pictures: [String: WorkshopPicture] = [:]
    private var pictureOrder: [String] = []
    private var pictureBytes = 0

    public init(transport: any WorkshopTransport, configuration: Configuration = Configuration()) {
        self.transport = transport
        self.configuration = configuration
    }

    /// The catalogue over the network, as rule 6 of the contract allows it.
    public static func live(configuration: Configuration = Configuration(),
                            network: WorkshopNetworkTransport.Configuration = WorkshopNetworkTransport.Configuration()) -> WorkshopCatalog {
        var network = network
        network.rules = configuration.rules
        return WorkshopCatalog(transport: WorkshopNetworkTransport(configuration: network), configuration: configuration)
    }

    // MARK: Addresses

    /// How often the item page is tried for `details` before the API is asked instead.
    public static let detailsPageAttempts = 2
    public static let thumbnailParameters = "imw=200&imh=200&ima=fit&impolicy=Letterbox&imcolor=%23000000&letterbox=true"

    /// The address of the small picture of a tile (200 by 200, letterboxed on black; about 12 KB).
    public static func thumbnailAddress(_ previewURL: String) -> String {
        let base = previewURL.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? previewURL
        return base + "?" + thumbnailParameters
    }

    /// The address of the item page as the catalogue reads it.
    public static func itemAddress(id: String, base: String = "https://steamcommunity.com", language: String = "english") -> String {
        "\(base)/sharedfiles/filedetails/?id=\(id)&l=\(WorkshopQuery.encode(language))"
    }

    /// The address of an author's files of Wallpaper Engine (30 a page, newest first).
    public static func authorAddress(steamID: String, page: Int = 1, base: String = "https://steamcommunity.com", language: String = "english") -> String {
        "\(base)/profiles/\(steamID)/myworkshopfiles/?appid=\(SteamGate.appID)&numperpage=\(WorkshopQuery.pageSize)&p=\(max(1, page))&l=\(WorkshopQuery.encode(language))"
    }

    public static func detailsAddress(base: String = "https://api.steampowered.com") -> String {
        "\(base)/ISteamRemoteStorage/GetPublishedFileDetails/v1/"
    }

    /// One request through the catalogue's transport (for the round 3 extensions in this module).
    func sendRequest(_ request: WorkshopRequest) async throws -> Data {
        try await transport.send(request)
    }

    func url(_ address: String) throws -> URL {
        guard let url = URL(string: address) else { throw WorkshopCatalogError.invalid("\(address) is not an address") }
        return url
    }

    var nowSeconds: Int64 { Int64(configuration.now().timeIntervalSince1970) }

    // MARK: Memory

    func fresh(_ key: String) -> Cached? {
        guard let entry = pages[key] else { return nil }
        let age = configuration.now().timeIntervalSince(entry.storedAt)
        guard age >= 0, age < configuration.cacheSeconds else {
            pages[key] = nil
            return nil
        }
        return entry.value
    }

    func remember(_ key: String, _ value: Cached) {
        let now = configuration.now()
        pages[key] = (now, value)
        guard pages.count > max(1, configuration.maximumCachedPages) else { return }
        // Expired pages go first, then the oldest.
        for (other, entry) in pages where now.timeIntervalSince(entry.storedAt) >= configuration.cacheSeconds { pages[other] = nil }
        while pages.count > max(1, configuration.maximumCachedPages), let oldest = pages.min(by: { $0.value.storedAt < $1.value.storedAt }) {
            pages[oldest.key] = nil
        }
    }

    /// Forgets every page and picture held in memory.
    public func clearCache() {
        pages = [:]
        pictures = [:]
        pictureOrder = []
        pictureBytes = 0
    }

    /// How many pages are held now (expired ones included until they are asked for).
    public var cachedPageCount: Int { pages.count }

    // MARK: Browse

    /// One page of tiles. `refresh` asks Steam again even when the page is in memory.
    public func browse(_ query: WorkshopQuery, refresh: Bool = false) async throws -> WorkshopBrowsePage {
        let query = query.normalized
        let address = query.address(base: configuration.communityBase, language: configuration.language)
        if !refresh, case .browse(var page)? = fresh(address) {
            page.fromCache = true
            return page
        }
        let data = try await transport.send(WorkshopRequest(kind: .page, url: try url(address)))
        var page = try WorkshopBrowseParser.parse(data, query: query, fetchedAt: nowSeconds, rules: configuration.rules)
        page.address = address
        remember(address, .browse(page))
        return page
    }

    // MARK: The item page and the details

    /// The classic page of one file.
    public func itemPage(id: String, refresh: Bool = false) async throws -> WorkshopItemPage {
        try await itemPage(id: id, refresh: refresh, attempts: nil)
    }

    /// `attempts`: see `WorkshopRequest.maximumAttempts`.
    private func itemPage(id: String, refresh: Bool, attempts: Int?) async throws -> WorkshopItemPage {
        guard let id = WorkshopID.normalize(id) else { throw WorkshopCatalogError.invalid("\(id) is not a Workshop id") }
        let key = "item:" + id
        if !refresh, case .item(let page)? = fresh(key) { return page }
        let address = WorkshopCatalog.itemAddress(id: id, base: configuration.communityBase, language: configuration.language)
        let data = try await transport.send(WorkshopRequest(kind: .page, url: try url(address), maximumAttempts: attempts))
        let page = try WorkshopItemPageParser.parse(data, workshopID: id, now: configuration.now(), rules: configuration.rules)
        remember(key, .item(page))
        return page
    }

    /// The keyless Web API's answer for at most 100 files: one record per id that got a clear
    /// answer (result 1, or 9 for a removed or hidden file).
    public func fileDetails(ids: [String]) async throws -> [WorkshopFileDetails] {
        var unique: [String] = []
        for id in ids {
            guard let normal = WorkshopID.normalize(id) else { throw WorkshopCatalogError.invalid("\(id) is not a Workshop id") }
            if !unique.contains(normal) { unique.append(normal) }
        }
        guard !unique.isEmpty else { return [] }
        guard unique.count <= 100 else { throw WorkshopCatalogError.invalid("at most 100 ids per request") }
        var form = [WorkshopRequest.Field("itemcount", String(unique.count))]
        for (index, id) in unique.enumerated() { form.append(WorkshopRequest.Field("publishedfileids[\(index)]", id)) }
        let data = try await transport.send(WorkshopRequest(kind: .api, url: try url(WorkshopCatalog.detailsAddress(base: configuration.apiBase)), form: form))
        guard let object = BoundedJSON.object(data), let response = object["response"] as? [String: Any],
              response["publishedfiledetails"] is [Any] else {
            throw WorkshopCatalogError.formatChanged("GetPublishedFileDetails: the reply is not the expected JSON")
        }
        let parsed = WorkshopClient.parseFileDetails(response, fetchedAt: nowSeconds)
        return unique.compactMap { id in parsed.first { $0.workshopID == id && ($0.result == 1 || $0.result == 9) } }
    }

    /// The details of the selected file: one GET of its page. When the page cannot be used (its
    /// format changed, Steam wants a sign-in for it, the servers fail), the keyless Web API is
    /// asked instead; `source` and `pageProblem` say so. `tile` is the browse tile the file was
    /// selected from; its exact values replace the page's rounded ones.
    ///
    /// Throws `.gone` for a file that is removed or hidden, `.invalid` for a collection or a
    /// file of another application, and otherwise the page's own error when the API fails too.
    public func details(id: String, tile: WorkshopBrowseItem? = nil, refresh: Bool = false) async throws -> WorkshopItemDetails {
        guard let id = WorkshopID.normalize(id) else { throw WorkshopCatalogError.invalid("\(id) is not a Workshop id") }
        let key = "details:" + id
        if !refresh {
            if case .item(let page)? = fresh("item:" + id) {
                var details = WorkshopItemDetails(page: page, fetchedAt: nowSeconds)
                details.fromCache = true
                return details.merged(with: tile)
            }
            if case .details(var details)? = fresh(key) {
                details.fromCache = true
                return details.merged(with: tile)
            }
        }
        let pageError: WorkshopCatalogError
        do {
            // Steam answers the page of a file that does not exist with HTTP 500 (seen live on
            // 2026-12-02 for an absent id): two attempts, then the API says what the file is.
            let page = try await itemPage(id: id, refresh: refresh, attempts: WorkshopCatalog.detailsPageAttempts)
            return WorkshopItemDetails(page: page, fetchedAt: nowSeconds).merged(with: tile)
        } catch let error as WorkshopCatalogError {
            switch error {
            case .invalid, .refused: throw error
            default: pageError = error
            }
        }
        let records: [WorkshopFileDetails]
        do {
            records = try await fileDetails(ids: [id])
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw pageError
        }
        guard let record = records.first else { throw pageError }
        guard record.result == 1 else { throw WorkshopCatalogError.gone(id) }
        switch record.status {
        case .collection: throw WorkshopCatalogError.invalid("\(id) is a Workshop collection, not a wallpaper")
        case .otherApp: throw WorkshopCatalogError.invalid("\(id) is a file of application \(record.consumerAppID ?? 0), not of Wallpaper Engine")
        case .unavailable: throw WorkshopCatalogError.gone(id)
        case .available: break
        }
        let details = WorkshopItemDetails(record: record, pageProblem: pageError.description, rules: configuration.rules)
        remember(key, .details(details))
        return details.merged(with: tile)
    }

    /// The base wallpaper of a preset, from `div#RequiredItems` of the preset's page; nil when the
    /// file is not a preset or its page names no required item.
    public func presetBase(id: String) async throws -> WorkshopRequiredItem? {
        let page = try await itemPage(id: id)
        return page.isPreset ? page.requiredItems.first : nil
    }

    // MARK: An author's files

    /// One page of an author's Wallpaper Engine files (30 a page, newest first).
    public func author(steamID: String, page: Int = 1, refresh: Bool = false) async throws -> WorkshopAuthorPage {
        guard let steamID = WorkshopFileDetails.steamID(steamID.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            throw WorkshopCatalogError.invalid("\(steamID) is not a public Steam id (17 digits)")
        }
        let number = min(max(page, 1), 100_000)
        let address = WorkshopCatalog.authorAddress(steamID: steamID, page: number, base: configuration.communityBase, language: configuration.language)
        if !refresh, case .author(var page)? = fresh(address) {
            page.fromCache = true
            return page
        }
        let data = try await transport.send(WorkshopRequest(kind: .page, url: try url(address)))
        var result = try WorkshopAuthorPageParser.parse(data, page: number, fetchedAt: nowSeconds, rules: configuration.rules)
        if result.steamID == nil { result.steamID = steamID }
        remember(address, .author(result))
        return result
    }

    // MARK: Pictures

    /// A picture from one of the three picture hosts (a thumbnail, a preview). Any other address
    /// is refused without a request. Pictures are held in memory up to
    /// `maximumCachedPictureBytes`, the oldest going first.
    public func picture(address: String) async throws -> WorkshopPicture {
        guard configuration.rules.isPictureAddress(address), let url = URL(string: address) else {
            throw WorkshopCatalogError.refused("a picture comes only over https from Steam's picture hosts")
        }
        if let held = pictures[address] { return held }
        let data = try await transport.send(WorkshopRequest(kind: .picture, url: url))
        guard let fileExtension = WorkshopClient.imageExtension(data) else {
            throw WorkshopCatalogError.unavailable("the picture is not a PNG, JPEG, GIF or WebP image")
        }
        let picture = WorkshopPicture(data: data, fileExtension: fileExtension)
        if data.count <= configuration.maximumCachedPictureBytes / 4, pictures[address] == nil {
            pictures[address] = picture
            pictureOrder.append(address)
            pictureBytes += data.count
            while pictureBytes > configuration.maximumCachedPictureBytes, !pictureOrder.isEmpty {
                let oldest = pictureOrder.removeFirst()
                if let dropped = pictures.removeValue(forKey: oldest) { pictureBytes -= dropped.data.count }
            }
        }
        return picture
    }
}

extension WorkshopHTML {
    private static let bbcodeTags: Set<String> = [
        "b", "i", "u", "s", "strike", "h1", "h2", "h3", "url", "img", "list", "olist", "*", "quote", "code", "spoiler", "noparse",
        "table", "tr", "td", "th", "hr", "previewyoutube", "c", "p",
    ]
    private static let bbcodeLineEnds: Set<String> = ["/h1", "/h2", "/h3", "/list", "/olist", "/quote", "/code", "/tr", "/table", "hr", "/p"]
    private static let bbcodeDropped: Set<String> = ["img", "previewyoutube"]

    /// The description the Web API returns (Steam's BBCode) as plain text: known tags removed,
    /// a list item behind a bullet, pictures and embedded videos dropped. A bracket that is not
    /// one of Steam's tags stays as written.
    static func plainText(bbcode source: String) -> String {
        // The API writes CR LF, which is one character to Swift: made a plain line end first.
        let bbcode = source.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        guard bbcode.contains("[") else { return tidy(bbcode) }
        var output = ""
        var rest = Substring(bbcode)
        while let open = rest.firstIndex(of: "[") {
            output += rest[..<open]
            let after = rest[rest.index(after: open)...]
            guard let close = after.firstIndex(of: "]"), after.distance(from: after.startIndex, to: close) <= 300 else {
                output.append("[")
                rest = after
                continue
            }
            let body = after[..<close].lowercased()
            let isEnd = body.hasPrefix("/")
            let name = String((isEnd ? body.dropFirst() : body[...]).prefix { $0 != "=" && $0 != " " })
            guard bbcodeTags.contains(name) else {
                output.append("[")
                rest = after
                continue
            }
            rest = after[after.index(after: close)...]
            if !isEnd, bbcodeDropped.contains(name) {
                // Everything up to the end tag is an address, not text.
                if let end = rest.range(of: "[/" + name + "]", options: .caseInsensitive) { rest = rest[end.upperBound...] }
                continue
            }
            if name == "*", !isEnd {
                if !output.isEmpty, output.last != "\n" { output.append("\n") }
                output.append("\u{2022} ")
            } else if bbcodeLineEnds.contains(isEnd ? "/" + name : name), !output.isEmpty, output.last != "\n" {
                output.append("\n")
            }
        }
        output += rest
        return tidy(output)
    }

    /// Line ends made the same, lines trimmed, at most one empty line in a row.
    static func tidy(_ text: String) -> String {
        var lines: [String] = []
        var emptyRun = 0
        for line in text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                emptyRun += 1
                if emptyRun <= 1, !lines.isEmpty { lines.append("") }
            } else {
                emptyRun = 0
                lines.append(trimmed)
            }
        }
        while lines.last == "" { lines.removeLast() }
        return lines.joined(separator: "\n")
    }
}

extension LibraryStore {
    /// Keeps what the browse page says about these files (title, tags, size, counts, the
    /// manifest, the author's name). The window calls it for the tiles it acts on (a
    /// subscription, a favourite), not for every tile he scrolls past.
    public func saveWorkshop(items: [WorkshopBrowseItem], fetchedAt: Int64? = nil) throws {
        let moment = fetchedAt ?? Int64(Date().timeIntervalSince1970)
        try saveMetadata(items.map { $0.record(fetchedAt: moment) })
    }

    /// Keeps the details of one file. Values the item page only rounds (the size, the times) do
    /// not replace exact ones that are already stored.
    public func saveWorkshop(details: WorkshopItemDetails) throws {
        var record = details.record
        if !details.valuesAreExact, let stored = try metadata(workshopID: details.workshopID) {
            if stored.fileSize != nil { record.fileSize = nil }
            if stored.timeCreated != nil { record.timeCreated = nil }
            if stored.timeUpdated != nil, let page = record.timeUpdated, let known = stored.timeUpdated, page - known < 120 { record.timeUpdated = nil }
        }
        try saveMetadata([record])
    }

    /// Records that Steam answers result 9 for a file (removed from the Workshop, or hidden): the
    /// stored title and the other fields stay. A subscription that only a wanted list names and
    /// that has no files here becomes `gone`; one the Steam client lists is left to the client's
    /// sync. Returns whether a subscription was marked.
    @discardableResult
    public func noteWorkshopGone(workshopID: String, fetchedAt: Int64? = nil) throws -> Bool {
        guard let id = WorkshopID.normalize(workshopID) else { throw LibraryError.invalid("\(workshopID) is not a Workshop id") }
        try saveMetadata([WorkshopFileDetails(workshopID: id, result: 9, fetchedAt: fetchedAt ?? Int64(Date().timeIntervalSince1970))])
        guard let subscription = try subscription(workshopID: id), subscription.state == .subscribed, subscription.source == .wanted, !subscription.filesPresent else { return false }
        try setSubscriptionState(workshopID: id, .gone)
        return true
    }
}
