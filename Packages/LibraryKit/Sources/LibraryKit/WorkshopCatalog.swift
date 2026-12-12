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
// Pages are kept in memory for ten minutes and, with a disk cache (1.1.0), on disk with the
// lifetimes of `WorkshopDiskCache.Lifetimes`; pictures are held and never asked twice. Nothing is
// fetched that the window did not ask for: the look-ahead (`prefetch`, details at `prefetch`
// priority) is the window's call, there is no crawling and no refresh in the background.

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
    /// 1.1.1 touch-up: the author's avatar (the item page only).
    public var authorAvatarURL: String?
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
    /// How old what is shown is (1.1.0): nil or `.network` when Steam was asked for it now.
    public var staleness: WorkshopStaleness?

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
        authorAvatarURL = page.author?.avatarURL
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

/// Where the catalogue may take a page from (1.1.0).
public enum WorkshopCachePolicy: String, Sendable, Codable {
    /// Memory or disk while younger than the fresh lifetime, else Steam.
    case normal
    /// Steam, whatever is held («Перезагрузка», page buttons that must be current).
    case refresh
    /// What is held, fresh or stale, never Steam; `.unavailable` when nothing is held.
    case cacheOnly
}

/// How old a page or a set of details is when the catalogue hands it out (1.1.0).
public enum WorkshopStaleness: Codable, Sendable, Equatable {
    /// Asked of Steam just now.
    case network
    /// From memory or disk, younger than its fresh lifetime: Steam is not asked again.
    case fresh(age: Double)
    /// From disk, older than its fresh lifetime and younger than its usable one: shown at once and
    /// asked again (`policy: .normal`).
    case stale(age: Double)

    public var isStale: Bool {
        if case .stale = self { return true }
        return false
    }

    public var age: Double {
        switch self {
        case .network: return 0
        case .fresh(let age), .stale(let age): return age
        }
    }
}

/// What a picture is for: a tile's small picture or the large one of the details. They are kept in
/// separate folders with their own limits and lifetimes.
public enum WorkshopPicturePurpose: String, Sendable, Codable {
    case tile
    case preview

    var diskKind: WorkshopDiskCache.PictureKind { self == .tile ? .tile : .preview }
}

/// What `prefetch` did.
public struct WorkshopPrefetch: Sendable, Equatable {
    public var page: WorkshopBrowsePage
    /// Pictures asked of Steam.
    public var picturesFetched: Int
    /// Pictures that were held already.
    public var picturesHeld: Int
    public var pictureFailures: Int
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
        /// Replies on disk (1.1.0): pages and pictures survive a relaunch. Nil keeps everything in
        /// memory only, as in 1.0.0.
        public var diskCache: WorkshopDiskCache?
        /// Pictures are asked with `firstFrame` and a GIF is kept cut behind its first frame (1.1.0).
        public var firstFrameOnly = true
        public var now: @Sendable () -> Date = { Date() }

        public init() {}
    }

    enum Cached: Codable, Sendable {
        case browse(WorkshopBrowsePage)
        case item(WorkshopItemPage)
        case author(WorkshopAuthorPage)
        case details(WorkshopItemDetails)
        /// Round 3: an author's files read and sorted here (`authorFiles`), a collection.
        case authorFiles([WorkshopBrowseItem], authorName: String, profilePath: String, totalCount: Int, hiddenByAge: Int)
        case collection(WorkshopCollection)

        /// The lifetimes a page of this kind gets on disk.
        var diskKind: WorkshopDiskCache.PageKind {
            switch self {
            case .browse, .collection: return .browse
            case .item, .details: return .item
            case .author, .authorFiles: return .author
            }
        }
    }

    /// A request in flight that later callers of the same thing join.
    private struct Flight {
        let id: UInt64
        let task: Task<any Sendable, Error>
        var waiters: Set<UInt64>
    }

    public let configuration: Configuration
    private let transport: any WorkshopTransport
    private var pages: [String: (storedAt: Date, value: Cached)] = [:]
    private var pictures: [String: WorkshopPicture] = [:]
    private var pictureOrder: [String] = []
    private var pictureBytes = 0
    private var flights: [String: Flight] = [:]
    private var flightNumber: UInt64 = 0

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

    /// The address of the small picture of a tile (200 by 200, letterboxed on black).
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

    // MARK: Memory and disk

    /// A page held under `key` that is younger than its fresh lifetime: from memory (younger than
    /// `cacheSeconds`), else from the disk cache (younger than the kind's fresh lifetime).
    func fresh(_ key: String) -> Cached? {
        freshEntry(key)?.value
    }

    private func freshEntry(_ key: String) -> (value: Cached, storedAt: Date)? {
        let now = configuration.now()
        if let entry = pages[key] {
            let age = now.timeIntervalSince(entry.storedAt)
            if age >= 0, age < configuration.cacheSeconds { return (entry.value, entry.storedAt) }
            pages[key] = nil
        }
        guard let disk = configuration.diskCache, let held = disk.page(key: key, as: Cached.self) else { return nil }
        let age = now.timeIntervalSince(held.storedAt)
        guard age >= 0, age < disk.lifetimes.fresh(held.kind) else { return nil }
        // Into memory with the moment it was stored, so that memory never makes it younger.
        if age < configuration.cacheSeconds { hold(key, held.value, storedAt: held.storedAt) }
        return (held.value, held.storedAt)
    }

    /// A page held under `key`, fresh or stale (disk: younger than its kind's usable lifetime).
    private func usableEntry(_ key: String) -> (value: Cached, staleness: WorkshopStaleness)? {
        let now = configuration.now()
        if let fresh = freshEntry(key) { return (fresh.value, .fresh(age: max(0, now.timeIntervalSince(fresh.storedAt)))) }
        guard let disk = configuration.diskCache, let held = disk.page(key: key, as: Cached.self) else { return nil }
        let age = now.timeIntervalSince(held.storedAt)
        // Stored under a clock that was ahead (within the cache's tolerance): stale, as
        // `freshEntry` and `browse(.normal)` treat it, so that it is asked again.
        guard age >= 0 else { return (held.value, .stale(age: 0)) }
        return (held.value, age < disk.lifetimes.fresh(held.kind) ? .fresh(age: age) : .stale(age: age))
    }

    private func hold(_ key: String, _ value: Cached, storedAt: Date) {
        let now = configuration.now()
        pages[key] = (storedAt, value)
        guard pages.count > max(1, configuration.maximumCachedPages) else { return }
        // Expired pages go first, then the oldest.
        for (other, entry) in pages where now.timeIntervalSince(entry.storedAt) >= configuration.cacheSeconds { pages[other] = nil }
        while pages.count > max(1, configuration.maximumCachedPages), let oldest = pages.min(by: { $0.value.storedAt < $1.value.storedAt }) {
            pages[oldest.key] = nil
        }
    }

    /// Keeps what Steam answered: in memory and, with a disk cache, on disk.
    func remember(_ key: String, _ value: Cached) {
        let now = configuration.now()
        hold(key, value, storedAt: now)
        configuration.diskCache?.storePage(value, key: key, kind: value.diskKind, storedAt: now)
    }

    /// Forgets every page and picture held in memory (the disk cache stays; see
    /// `WorkshopDiskCache.removeAll`).
    public func clearCache() {
        pages = [:]
        pictures = [:]
        pictureOrder = []
        pictureBytes = 0
    }

    /// How many pages are held in memory now (expired ones included until they are asked for).
    public var cachedPageCount: Int { pages.count }

    // MARK: Requests in flight

    /// Runs `operation` once for every caller that asks for `key` while it runs: a later caller
    /// joins the request in flight instead of sending its own. When every caller waiting for it is
    /// cancelled, the request is cancelled (one that has not started sends nothing). A joining
    /// caller does not change the request's priority.
    func shared<T: Sendable>(_ key: String, _ operation: @escaping @Sendable () async throws -> T) async throws -> T {
        flightNumber += 1
        let waiter = flightNumber
        let flight: Flight
        if let existing = flights[key] {
            flight = existing
        } else {
            flightNumber += 1
            flight = Flight(id: flightNumber, task: Task { try await operation() as any Sendable }, waiters: [])
            flights[key] = flight
        }
        flights[key]?.waiters.insert(waiter)
        let id = flight.id
        defer { landed(key, id: id) }
        let value = try await withTaskCancellationHandler {
            try await flight.task.value
        } onCancel: {
            Task { await self.abandon(key, id: id, waiter: waiter) }
        }
        guard let typed = value as? T else { throw WorkshopCatalogError.invalid("two requests share the key \(key)") }
        return typed
    }

    private func abandon(_ key: String, id: UInt64, waiter: UInt64) {
        guard var flight = flights[key], flight.id == id else { return }
        flight.waiters.remove(waiter)
        if flight.waiters.isEmpty {
            flight.task.cancel()
            flights[key] = nil
        } else {
            flights[key] = flight
        }
    }

    private func landed(_ key: String, id: UInt64) {
        if flights[key]?.id == id { flights[key] = nil }
    }

    /// How many requests are in flight now (tests).
    public var requestsInFlight: Int { flights.count }

    // MARK: Browse

    /// One page of tiles. `refresh` asks Steam again even when the page is held.
    public func browse(_ query: WorkshopQuery, refresh: Bool = false) async throws -> WorkshopBrowsePage {
        try await browse(query, policy: refresh ? .refresh : .normal, priority: .interactive)
    }

    /// One page of tiles, from memory, disk or Steam as `policy` says (1.1.0).
    public func browse(_ query: WorkshopQuery, policy: WorkshopCachePolicy, priority: WorkshopRequest.Priority = .interactive) async throws -> WorkshopBrowsePage {
        let query = query.normalized
        let address = query.address(base: configuration.communityBase, language: configuration.language)
        switch policy {
        case .cacheOnly:
            guard let page = cachedBrowse(query) else { throw WorkshopCatalogError.unavailable("the page is not held: \(address)") }
            return page
        case .normal:
            if let entry = freshEntry(address), case .browse(var page) = entry.value {
                page.fromCache = true
                page.staleness = .fresh(age: max(0, configuration.now().timeIntervalSince(entry.storedAt)))
                return page
            }
        case .refresh:
            break
        }
        let url = try url(address)
        let transport = self.transport
        let rules = configuration.rules
        return try await shared("browse:" + address) {
            let data = try await transport.send(WorkshopRequest(kind: .page, url: url, priority: priority))
            var page = try WorkshopBrowseParser.parse(data, query: query, fetchedAt: await self.nowSeconds, rules: rules)
            page.address = address
            await self.remember(address, .browse(page))
            return page
        }
    }

    /// The page as held, fresh or stale, without asking Steam; nil when nothing is held. Its
    /// `staleness` says whether it should be asked again.
    public func cachedBrowse(_ query: WorkshopQuery) -> WorkshopBrowsePage? {
        let address = query.normalized.address(base: configuration.communityBase, language: configuration.language)
        guard let entry = usableEntry(address), case .browse(var page) = entry.value else { return nil }
        page.fromCache = true
        page.staleness = entry.staleness
        return page
    }

    /// The next page of a query and the pictures of its tiles, at `prefetch` priority: what he may
    /// look at next. A page beyond the last is not asked: when the page before it is held (memory
    /// or disk, fresh or stale) and says it is the last, this throws `.unavailable` without a
    /// request. When that page is not held the catalogue cannot know, so the window still asks
    /// only for a page its shown page names (`currentPage < totalPages`). Cancelling the caller's
    /// task cancels everything not yet sent.
    public func prefetch(_ query: WorkshopQuery, pictures: Bool = true) async throws -> WorkshopPrefetch {
        let query = query.normalized
        if query.page > 1 {
            var previous = query
            previous.page = query.page - 1
            if let shown = cachedBrowse(previous), query.page > min(shown.totalPages, WorkshopQuery.maximumPage) {
                throw WorkshopCatalogError.unavailable("page \(query.page) is beyond the last page (\(shown.totalPages)); not asked")
            }
        }
        let page = try await browse(query, policy: .normal, priority: .prefetch)
        guard pictures else { return WorkshopPrefetch(page: page, picturesFetched: 0, picturesHeld: 0, pictureFailures: 0) }
        let addresses = page.items.compactMap(\.thumbnailURL)
        let outcome = await self.pictures(addresses, purpose: .tile, priority: .prefetch)
        return WorkshopPrefetch(page: page, picturesFetched: outcome.fetched, picturesHeld: outcome.held, pictureFailures: outcome.failed)
    }

    // MARK: The item page and the details

    /// The classic page of one file.
    public func itemPage(id: String, refresh: Bool = false) async throws -> WorkshopItemPage {
        try await itemPage(id: id, refresh: refresh, attempts: nil, priority: .interactive)
    }

    /// `attempts`: see `WorkshopRequest.maximumAttempts`.
    private func itemPage(id: String, refresh: Bool, attempts: Int?, priority: WorkshopRequest.Priority) async throws -> WorkshopItemPage {
        guard let id = WorkshopID.normalize(id) else { throw WorkshopCatalogError.invalid("\(id) is not a Workshop id") }
        let key = "item:" + id
        if !refresh, case .item(let page)? = fresh(key) { return page }
        let address = WorkshopCatalog.itemAddress(id: id, base: configuration.communityBase, language: configuration.language)
        let url = try url(address)
        let transport = self.transport
        let rules = configuration.rules
        let now = configuration.now
        return try await shared("item:\(id):\(attempts ?? 0)") {
            let data = try await transport.send(WorkshopRequest(kind: .page, url: url, maximumAttempts: attempts, priority: priority))
            let page = try WorkshopItemPageParser.parse(data, workshopID: id, now: now(), rules: rules)
            await self.remember(key, .item(page))
            return page
        }
    }

    /// The keyless Web API's answer for at most 100 files: one record per id that got a clear
    /// answer (result 1, or 9 for a removed or hidden file).
    public func fileDetails(ids: [String]) async throws -> [WorkshopFileDetails] {
        try await fileDetails(ids: ids, priority: .interactive)
    }

    func fileDetails(ids: [String], priority: WorkshopRequest.Priority) async throws -> [WorkshopFileDetails] {
        var unique: [String] = []
        for id in ids {
            guard let normal = WorkshopID.normalize(id) else { throw WorkshopCatalogError.invalid("\(id) is not a Workshop id") }
            if !unique.contains(normal) { unique.append(normal) }
        }
        guard !unique.isEmpty else { return [] }
        guard unique.count <= 100 else { throw WorkshopCatalogError.invalid("at most 100 ids per request") }
        var form = [WorkshopRequest.Field("itemcount", String(unique.count))]
        for (index, id) in unique.enumerated() { form.append(WorkshopRequest.Field("publishedfileids[\(index)]", id)) }
        let data = try await transport.send(WorkshopRequest(kind: .api, url: try url(WorkshopCatalog.detailsAddress(base: configuration.apiBase)), form: form, priority: priority))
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
        try await details(id: id, tile: tile, policy: refresh ? .refresh : .normal, priority: .interactive)
    }

    /// The details as `policy` says (1.1.0). `priority: .prefetch` is for an item the pointer
    /// rests on.
    public func details(id: String, tile: WorkshopBrowseItem? = nil, policy: WorkshopCachePolicy, priority: WorkshopRequest.Priority = .interactive) async throws -> WorkshopItemDetails {
        guard let id = WorkshopID.normalize(id) else { throw WorkshopCatalogError.invalid("\(id) is not a Workshop id") }
        switch policy {
        case .cacheOnly:
            guard let details = cachedDetails(id: id, tile: tile) else { throw WorkshopCatalogError.unavailable("the details of \(id) are not held") }
            return details
        case .normal:
            let now = configuration.now()
            if let entry = freshEntry("item:" + id), case .item(let page) = entry.value {
                var details = WorkshopItemDetails(page: page, fetchedAt: nowSeconds)
                details.fromCache = true
                details.staleness = .fresh(age: max(0, now.timeIntervalSince(entry.storedAt)))
                return details.merged(with: tile)
            }
            if let entry = freshEntry("details:" + id), case .details(var details) = entry.value {
                details.fromCache = true
                details.staleness = .fresh(age: max(0, now.timeIntervalSince(entry.storedAt)))
                return details.merged(with: tile)
            }
        case .refresh:
            break
        }
        let refresh = policy == .refresh
        let details = try await shared("details:\(id):\(refresh)") {
            try await self.detailsFromSteam(id: id, refresh: refresh, priority: priority)
        }
        return details.merged(with: tile)
    }

    private func detailsFromSteam(id: String, refresh: Bool, priority: WorkshopRequest.Priority) async throws -> WorkshopItemDetails {
        let pageError: WorkshopCatalogError
        do {
            // Steam answers the page of a file that does not exist with HTTP 500 (seen live on
            // 2026-12-02 for an absent id): two attempts, then the API says what the file is.
            let page = try await itemPage(id: id, refresh: refresh, attempts: WorkshopCatalog.detailsPageAttempts, priority: priority)
            return WorkshopItemDetails(page: page, fetchedAt: nowSeconds)
        } catch let error as WorkshopCatalogError {
            switch error {
            case .invalid, .refused: throw error
            default: pageError = error
            }
        }
        let records: [WorkshopFileDetails]
        do {
            records = try await fileDetails(ids: [id], priority: priority)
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
        remember("details:" + id, .details(details))
        return details
    }

    /// The details as held, fresh or stale, without asking Steam; nil when nothing is held.
    public func cachedDetails(id: String, tile: WorkshopBrowseItem? = nil) -> WorkshopItemDetails? {
        guard let id = WorkshopID.normalize(id) else { return nil }
        if let entry = usableEntry("item:" + id), case .item(let page) = entry.value {
            var details = WorkshopItemDetails(page: page, fetchedAt: nowSeconds)
            details.fromCache = true
            details.staleness = entry.staleness
            return details.merged(with: tile)
        }
        if let entry = usableEntry("details:" + id), case .details(var details) = entry.value {
            details.fromCache = true
            details.staleness = entry.staleness
            return details.merged(with: tile)
        }
        return nil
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
        try await author(steamID: steamID, page: page, policy: refresh ? .refresh : .normal, priority: .interactive)
    }

    public func author(steamID: String, page: Int = 1, policy: WorkshopCachePolicy, priority: WorkshopRequest.Priority = .interactive) async throws -> WorkshopAuthorPage {
        guard let steamID = WorkshopFileDetails.steamID(steamID.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            throw WorkshopCatalogError.invalid("\(steamID) is not a public Steam id (17 digits)")
        }
        let number = min(max(page, 1), 100_000)
        let address = WorkshopCatalog.authorAddress(steamID: steamID, page: number, base: configuration.communityBase, language: configuration.language)
        switch policy {
        case .cacheOnly:
            guard let held = cachedAuthor(steamID: steamID, page: number) else { throw WorkshopCatalogError.unavailable("the author's page is not held") }
            return held
        case .normal:
            if let entry = freshEntry(address), case .author(var held) = entry.value {
                held.fromCache = true
                held.staleness = .fresh(age: max(0, configuration.now().timeIntervalSince(entry.storedAt)))
                return held
            }
        case .refresh:
            break
        }
        let url = try url(address)
        let transport = self.transport
        let rules = configuration.rules
        return try await shared("author:" + address) {
            let data = try await transport.send(WorkshopRequest(kind: .page, url: url, priority: priority))
            var result = try WorkshopAuthorPageParser.parse(data, page: number, fetchedAt: await self.nowSeconds, rules: rules)
            if result.steamID == nil { result.steamID = steamID }
            await self.remember(address, .author(result))
            return result
        }
    }

    /// The author's page as held, fresh or stale, without asking Steam.
    public func cachedAuthor(steamID: String, page: Int = 1) -> WorkshopAuthorPage? {
        guard let steamID = WorkshopFileDetails.steamID(steamID.trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
        let address = WorkshopCatalog.authorAddress(steamID: steamID, page: min(max(page, 1), 100_000), base: configuration.communityBase, language: configuration.language)
        guard let entry = usableEntry(address), case .author(var held) = entry.value else { return nil }
        held.fromCache = true
        held.staleness = entry.staleness
        return held
    }

    // MARK: Pictures

    /// A picture from one of the three picture hosts (a thumbnail, a preview). Any other address
    /// is refused without a request. Pictures are held in memory up to
    /// `maximumCachedPictureBytes`, the oldest going first, and on disk when there is a disk cache;
    /// one that is held is never asked again.
    public func picture(address: String) async throws -> WorkshopPicture {
        try await picture(address: address, purpose: .tile, priority: .visible)
    }

    /// The same with its purpose (the folder and lifetime on disk) and its place in the picture lane.
    public func picture(address: String, purpose: WorkshopPicturePurpose, priority: WorkshopRequest.Priority) async throws -> WorkshopPicture {
        guard configuration.rules.isPictureAddress(address), let url = URL(string: address) else {
            throw WorkshopCatalogError.refused("a picture comes only over https from Steam's picture hosts")
        }
        if let held = cachedPicture(address: address, purpose: purpose) { return held }
        let transport = self.transport
        let firstFrame = configuration.firstFrameOnly
        let disk = configuration.diskCache
        return try await shared("picture:" + address) {
            let data = try await transport.send(WorkshopRequest(kind: .picture, url: url, priority: priority, firstFrame: firstFrame))
            guard let fileExtension = WorkshopClient.imageExtension(data) else {
                throw WorkshopCatalogError.unavailable("the picture is not a PNG, JPEG, GIF or WebP image")
            }
            // A transport that sends the whole file (the in-memory one, a host without ranges) is
            // cut here.
            let bytes = firstFrame && fileExtension == "gif" ? (GIFFirstFrame.cut(data) ?? data) : data
            let picture = WorkshopPicture(data: bytes, fileExtension: fileExtension)
            disk?.storePicture(picture, address: address, kind: purpose.diskKind)
            await self.holdPicture(picture, address: address)
            return picture
        }
    }

    /// The picture as held in memory or on disk, without asking Steam.
    public func cachedPicture(address: String, purpose: WorkshopPicturePurpose = .tile) -> WorkshopPicture? {
        if let held = pictures[address] { return held }
        guard let disk = configuration.diskCache, let held = disk.picture(address: address, kind: purpose.diskKind) else { return nil }
        holdPicture(held, address: address)
        return held
    }

    /// Forgets a picture in memory and on disk (the window could not decode it): the next ask
    /// fetches it again.
    public func forgetPicture(address: String) {
        if let dropped = pictures.removeValue(forKey: address) {
            pictureBytes -= dropped.data.count
            pictureOrder.removeAll { $0 == address }
        }
        configuration.diskCache?.removePicture(address: address, kind: .tile)
        configuration.diskCache?.removePicture(address: address, kind: .preview)
    }

    /// Many pictures at once: the picture lane of the transport decides how many run together
    /// (6 per host). Failures are counted, not thrown.
    public func pictures(_ addresses: [String], purpose: WorkshopPicturePurpose = .tile, priority: WorkshopRequest.Priority) async -> (fetched: Int, held: Int, failed: Int) {
        var wanted: [String] = []
        var held = 0
        for address in addresses where !wanted.contains(address) {
            if cachedPicture(address: address, purpose: purpose) != nil { held += 1 } else { wanted.append(address) }
        }
        let results = await withTaskGroup(of: Bool.self, returning: [Bool].self) { group in
            for address in wanted {
                group.addTask {
                    (try? await self.picture(address: address, purpose: purpose, priority: priority)) != nil
                }
            }
            var all: [Bool] = []
            for await result in group { all.append(result) }
            return all
        }
        let fetched = results.filter { $0 }.count
        return (fetched, held, results.count - fetched)
    }

    private func holdPicture(_ picture: WorkshopPicture, address: String) {
        guard picture.data.count <= configuration.maximumCachedPictureBytes / 4, pictures[address] == nil else { return }
        pictures[address] = picture
        pictureOrder.append(address)
        pictureBytes += picture.data.count
        while pictureBytes > configuration.maximumCachedPictureBytes, !pictureOrder.isEmpty {
            let oldest = pictureOrder.removeFirst()
            if let dropped = pictures.removeValue(forKey: oldest) { pictureBytes -= dropped.data.count }
        }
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
