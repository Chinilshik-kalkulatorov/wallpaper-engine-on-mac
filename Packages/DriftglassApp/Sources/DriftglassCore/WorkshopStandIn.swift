import Foundation
import LibraryKit

/// A Workshop in memory for the self-test and the tests of the tab «Мастерская»: it answers the
/// catalogue's requests from a list of invented files, in Steam's own page shapes
/// (`WorkshopSamplePages` of LibraryKit), and counts what was asked. A normal run never makes
/// one: its catalogue asks Steam's public pages (`WorkshopCatalog.live`).
public final class WorkshopStandIn: @unchecked Sendable {
    public enum Mode: Sendable, Equatable {
        case answering
        /// The servers do not answer («Серверы Мастерской Steam недоступны»).
        case unavailable
        /// The browse page comes in a shape the parser does not know («Steam изменил формат…»).
        case formatChanged
    }

    private let lock = NSLock()
    private var files: [WorkshopBrowseItem]
    private var descriptions: [String: String] = [:]
    private var required: [String: WorkshopRequiredItem] = [:]
    private var gone: Set<String> = []
    private var picture: Data
    private var currentMode = Mode.answering
    /// What Steam "used" instead of the sort that was asked, to show an ignored parameter.
    private var servedSort: WorkshopSort?
    /// Round 3: invented collections, by id: their title and their files in order.
    private var collections: [String: (title: String, children: [String])] = [:]

    public init(files: [WorkshopBrowseItem], picture: Data = Data()) {
        self.files = files
        self.picture = picture
    }

    public var mode: Mode {
        get { lock.withLock { currentMode } }
        set { lock.withLock { currentMode = newValue } }
    }

    public func setDescription(_ text: String, for id: String) { lock.withLock { descriptions[id] = text } }
    public func setRequired(_ item: WorkshopRequiredItem, for id: String) { lock.withLock { required[id] = item } }
    public func setGone(_ id: String) { lock.withLock { _ = gone.insert(id) } }
    public func serveSort(_ sort: WorkshopSort?) { lock.withLock { servedSort = sort } }
    /// A file as the Workshop now has it (a new `hcontent_file` after an update, …); a file of
    /// another id is added.
    public func setFile(_ file: WorkshopBrowseItem) {
        lock.withLock {
            if let index = files.firstIndex(where: { $0.workshopID == file.workshopID }) { files[index] = file } else { files.append(file) }
        }
    }
    /// Round 3: a collection the stand-in answers `GetCollectionDetails` and the details for.
    public func setCollection(_ id: String, title: String, children: [String]) { lock.withLock { collections[id] = (title, children) } }

    public lazy var transport: WorkshopMemoryTransport = WorkshopMemoryTransport { [weak self] request in
        guard let self else { throw WorkshopCatalogError.unavailable("the stand-in is gone") }
        return try self.answer(request)
    }

    static let browsePath = "/workshop/browse"
    static let itemPath = "/sharedfiles/filedetails"

    /// The path of an address without the slash at its end (`URL.path` drops it on some systems
    /// and keeps it on others).
    static func path(of url: URL) -> String {
        var path = url.path
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        return path
    }

    /// The browse requests that were sent, as queries.
    public var browseQueries: [WorkshopQuery] {
        transport.requests.filter { $0.kind == .page && WorkshopStandIn.path(of: $0.url) == WorkshopStandIn.browsePath }.compactMap { WorkshopStandIn.query(of: $0.url) }
    }

    /// The ids whose item page was asked for.
    public var itemRequests: [String] {
        transport.requests.filter { $0.kind == .page && WorkshopStandIn.path(of: $0.url) == WorkshopStandIn.itemPath }.compactMap { WorkshopStandIn.value("id", of: $0.url) }
    }

    public var pictureRequests: Int { transport.requests.filter { $0.kind == .picture }.count }

    static func values(_ name: String, of url: URL) -> [String] {
        (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []).filter { $0.name == name }.compactMap(\.value)
    }

    static func value(_ name: String, of url: URL) -> String? { values(name, of: url).first }

    /// The query an address of the browse page stands for.
    public static func query(of url: URL) -> WorkshopQuery? {
        guard let sortName = value("browsesort", of: url) else { return nil }
        let days = value("days", of: url).flatMap(Int.init)
        guard let sort = WorkshopSort.allCases.first(where: { $0.browseSort == sortName && ($0.days == nil || $0.days == days) }) else { return nil }
        var query = WorkshopQuery(sort: sort, page: value("p", of: url).flatMap(Int.init) ?? 1, searchText: value("searchtext", of: url) ?? "",
                                  requiredTags: values("requiredtags[]", of: url), excludedTags: values("excludedtags[]", of: url))
        query.childOf = value("childpublishedfileid", of: url)
        if value("section", of: url) == WorkshopQuery.Section.collections.rawValue { query.section = .collections }
        return query
    }

    /// The files a query lets through, in the stand-in's order (it does not sort).
    func matching(_ query: WorkshopQuery) -> [WorkshopBrowseItem] {
        var text = query.searchText.lowercased()
        if text.hasPrefix("\""), text.hasSuffix("\""), text.count >= 2 { text = String(text.dropFirst().dropLast()) }
        return lock.withLock { files }.filter { file in
            if !text.isEmpty, !file.title.lowercased().contains(text) { return false }
            if query.requiredTags.contains(where: { !file.tags.contains($0) }) { return false }
            return !query.excludedTags.contains(where: { file.tags.contains($0) })
        }
    }

    private func answer(_ request: WorkshopRequest) throws -> Data {
        let mode = self.mode
        if mode == .unavailable { throw WorkshopCatalogError.unavailable("HTTP 503 after 4 attempts") }
        switch (request.kind, WorkshopStandIn.path(of: request.url)) {
        case (.page, WorkshopStandIn.browsePath):
            guard let query = WorkshopStandIn.query(of: request.url) else { throw WorkshopCatalogError.invalid("not a browse address") }
            if mode == .formatChanged { return Data("<html><body>no data script here</body></html>".utf8) }
            let found = matching(query)
            let start = min(found.count, (max(1, query.page) - 1) * WorkshopQuery.pageSize)
            let page = Array(found[start..<min(found.count, start + WorkshopQuery.pageSize)])
            var served: WorkshopQuery?
            if let sort = lock.withLock({ servedSort }), sort != query.sort {
                served = query
                served?.sort = sort
            }
            return Data(WorkshopSamplePages.browsePage(query: query, items: page, totalCount: found.count, served: served).utf8)
        case (.page, WorkshopStandIn.itemPath):
            guard let id = WorkshopStandIn.value("id", of: request.url) else { throw WorkshopCatalogError.invalid("no id") }
            let state = lock.withLock { (files.first { $0.workshopID == id }, descriptions[id], required[id], gone.contains(id)) }
            guard let file = state.0, !state.3 else { return Data(WorkshopSamplePages.errorPage().utf8) }
            var groups: [WorkshopItemPage.TagGroup] = []
            if !file.tags.isEmpty { groups.append(WorkshopItemPage.TagGroup(name: "Miscellaneous", tags: file.tags)) }
            let page = WorkshopItemPage(workshopID: id, title: file.title, descriptionText: state.1 ?? file.shortDescription,
                                        previews: file.previewURL.map { [$0] } ?? [], requiredItems: state.2.map { [$0] } ?? [], tagGroups: groups,
                                        author: file.authorName.map { WorkshopItemPage.Author(name: $0, steamID: file.creator) },
                                        fileSize: file.fileSize, timeCreated: file.timeCreated, timeUpdated: file.timeUpdated,
                                        visitors: file.views, subscribers: file.subscriptions, favorites: file.favorited,
                                        ratingStars: file.stars, ratingCount: file.totalVotes, commentCount: file.numComments)
            return Data(WorkshopSamplePages.itemPage(page).utf8)
        case (.page, let path) where path.hasPrefix("/profiles/") && path.hasSuffix("/myworkshopfiles"):
            // Round 3: an author's public page, newest first (the stand-in keeps its own order).
            let steamID = path.split(separator: "/").dropFirst().first.map(String.init) ?? ""
            let mine = lock.withLock { files }.filter { $0.creator == steamID }
            guard !mine.isEmpty else { return Data(WorkshopSamplePages.errorPage().utf8) }
            let number = max(1, WorkshopStandIn.value("p", of: request.url).flatMap(Int.init) ?? 1)
            let start = min(mine.count, (number - 1) * WorkshopQuery.pageSize)
            let items = mine[start..<min(mine.count, start + WorkshopQuery.pageSize)].map { file in
                WorkshopAuthorPage.Item(workshopID: file.workshopID, title: file.title, previewURL: file.previewURL, stars: file.stars,
                                        shortDescription: file.shortDescription)
            }
            let page = WorkshopAuthorPage(authorName: mine.first?.authorName ?? "Invented Author", profilePath: "profiles/\(steamID)", steamID: steamID,
                                          page: number, totalCount: mine.count, items: Array(items))
            return Data(WorkshopSamplePages.authorPage(page).utf8)
        case (.api, let path) where path.contains("GetCollectionDetails"):
            // Round 3: the children of an invented collection.
            let id = request.form.first { $0.name.hasPrefix("publishedfileids") }?.value ?? ""
            guard let collection = lock.withLock({ collections[id] }) else {
                return Data(WorkshopSamplePages.collectionDetailsReply(collectionID: id, children: [], result: 9).utf8)
            }
            return Data(WorkshopSamplePages.collectionDetailsReply(collectionID: id, children: collection.children.map { ($0, false) }).utf8)
        case (.api, _):
            // The fallback of the details: result 9 for a file that is gone, nothing else is known here.
            var records: [WorkshopFileDetails] = []
            for field in request.form where field.name.hasPrefix("publishedfileids") {
                if let collection = lock.withLock({ collections[field.value] }) {
                    var item = WorkshopBrowseItem(workshopID: field.value, title: collection.title)
                    item.fileType = 2
                    item.tags = []
                    records.append(item.record(fetchedAt: 0))
                    continue
                }
                let isGone = lock.withLock { gone.contains(field.value) || !files.contains { $0.workshopID == field.value } }
                if let file = lock.withLock({ files.first { $0.workshopID == field.value } }), !isGone {
                    records.append(file.record(fetchedAt: 0))
                } else {
                    records.append(WorkshopFileDetails(workshopID: field.value, result: 9, fetchedAt: 0))
                }
            }
            return Data(WorkshopSamplePages.fileDetailsReply(records).utf8)
        case (.picture, _):
            let data = lock.withLock { picture }
            guard !data.isEmpty else { throw WorkshopCatalogError.unavailable("no picture") }
            return data
        default:
            throw WorkshopCatalogError.unavailable("no page for \(request.url.absoluteString)")
        }
    }

    /// An invented Workshop file. `number` makes the id and the preview address.
    public static func file(_ id: String, _ title: String, tags: [String] = ["Scene", "Everyone", "Wallpaper", "Nature", "1920 x 1080"],
                            size: Int64 = 4_200_000, stars: Double = 4, votes: Int64 = 120) -> WorkshopBrowseItem {
        var item = WorkshopBrowseItem(workshopID: id, title: title)
        item.shortDescription = "Invented description of \(title)."
        item.creator = "76561190000000001"
        item.authorName = "Invented Author"
        item.previewURL = "https://images.steamusercontent.com/ugc/\(id)/0000000000000000000000000000000000000000/"
        item.timeCreated = 1_700_000_000
        item.timeUpdated = 1_710_000_000
        item.fileSize = size
        item.tags = tags
        item.subscriptions = 3_210
        item.favorited = 45
        item.views = 9_876
        item.numComments = 3
        item.hcontentFile = "7000000000000000\(id.suffix(3))"
        item.starRating = stars
        item.totalVotes = votes
        item.numChildren = 0
        return item
    }
}
