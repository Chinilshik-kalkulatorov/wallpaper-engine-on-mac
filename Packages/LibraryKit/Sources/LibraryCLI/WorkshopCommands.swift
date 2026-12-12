import Foundation
import LibraryKit

// `driftglass-library workshop …`: the Workshop catalogue from the command line (increment 11,
// round 1). `browse`, `item` and `author` read Steam's public pages signed out; `check` is the
// live shape check behind tools/workshop-live.sh; `parse` reads a saved page without any network;
// `filter` shows and changes the stored state of the Workshop tab.
//
// Only `filter`, `browse --stored` and `item --save` open the library; the other commands open
// no file of the library and no Steam folder.

extension LibraryCLI {
    /// Writes every reply the wrapped transport returns into a folder (`workshop check --save-pages`),
    /// so that a page can be read again with `workshop parse` without asking Steam twice.
    final class SavingTransport: WorkshopTransport, @unchecked Sendable {
        private let wrapped: any WorkshopTransport
        private let folder: URL
        private let lock = NSLock()
        private var number = 0

        init(wrapping wrapped: any WorkshopTransport, folder: URL) {
            self.wrapped = wrapped
            self.folder = folder
        }

        func send(_ request: WorkshopRequest) async throws -> Data {
            let data = try await wrapped.send(request)
            let index: Int = lock.withLock {
                number += 1
                return number
            }
            let name = String(format: "%02d-%@.%@", index, request.kind.rawValue, request.kind == .api ? "json" : "html")
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? data.write(to: folder.appendingPathComponent(name))
            try? Data((request.method + " " + request.url.absoluteString + "\n").utf8).write(to: folder.appendingPathComponent(name + ".request.txt"))
            return data
        }
    }

    static func exitCode(for error: WorkshopCatalogError) -> Int32 {
        switch error {
        case .formatChanged: return exitFormatChanged
        case .unavailable, .signInRequired: return exitNetwork
        case .gone: return exitNotFound
        case .refused, .invalid: return exitFailure
        }
    }

    static func workshopTransport(_ context: Context, pacing: Double? = nil, budget: Int? = nil) -> any WorkshopTransport {
        if let transport = context.environment.workshopTransport { return transport }
        var configuration = context.environment.workshopNetwork
        if let pacing {
            configuration.pacingSeconds = max(configuration.pacingSeconds, pacing)
            configuration.picturePacingSeconds = max(configuration.picturePacingSeconds, pacing)
        }
        if let budget { configuration.requestBudget = budget }
        return WorkshopNetworkTransport(configuration: configuration)
    }

    static func workshopCatalog(_ context: Context) -> WorkshopCatalog {
        var configuration = WorkshopCatalog.Configuration()
        configuration.now = context.environment.now
        return WorkshopCatalog(transport: workshopTransport(context), configuration: configuration)
    }

    static func workshop(_ raw: [String], _ context: Context) async throws {
        guard let action = raw.first else { throw UsageError(message: "workshop needs an action: browse, item, author, filter, check, parse or speed") }
        let rest = Array(raw.dropFirst())
        switch action {
        case "browse": try await workshopBrowse(rest, context)
        case "item": try await workshopItem(rest, context)
        case "author": try await workshopAuthor(rest, context)
        case "filter": try workshopFilter(rest, context)
        case "check": try await workshopCheck(rest, context)
        case "parse": try workshopParse(rest, context)
        case "speed": try await workshopSpeed(rest, context)
        default: throw UsageError(message: "unknown workshop action \(action)")
        }
    }

    // MARK: The query of a command line

    static let queryFlags: Set<String> = ["--exact", "--collections", "--stored", "--all-ratings"]
    static let queryValues: Set<String> = ["--sort", "--page", "--search", "--require", "--exclude", "--presets-of", "--created-from", "--created-until"]

    /// The query the options describe. Without `--stored` it starts from a fresh installation's
    /// filter state (only the rating Everyone, no Application, no Asset); with it, from the state
    /// and the age flag the library holds.
    static func workshopQuery(_ arguments: Arguments, _ context: Context) throws -> WorkshopQuery {
        var filter = WorkshopFilter.defaults
        var ageConfirmed = false
        if arguments.has("--stored") {
            let store = try context.openStore()
            filter = try store.workshopFilter()
            ageConfirmed = try store.ageGateConfirmed()
        }
        if let name = arguments.value("--sort") {
            guard let sort = WorkshopSort(rawValue: name) else {
                throw UsageError(message: "--sort needs one of \(WorkshopSort.allCases.map(\.rawValue).joined(separator: ", "))")
            }
            filter.sort = sort
        }
        var query = filter.query(page: try arguments.int("--page", range: 1...WorkshopQuery.maximumPage) ?? 1,
                                 searchText: WorkshopQuery.searchText(arguments.value("--search") ?? "", exactPhrase: arguments.has("--exact")),
                                 ageGateConfirmed: ageConfirmed)
        for tag in arguments.all("--require") where !query.requiredTags.contains(tag) { query.requiredTags.append(tag) }
        for tag in arguments.all("--exclude") where !query.excludedTags.contains(tag) { query.excludedTags.append(tag) }
        // A tag that is required cannot be excluded as well (Application and Asset cannot be
        // required: `normalized` keeps them excluded).
        query.excludedTags.removeAll { query.requiredTags.contains($0) && !WorkshopQuery.alwaysExcludedTags.contains($0) }
        if arguments.has("--collections") { query.section = .collections }
        if let parent = arguments.value("--presets-of") {
            guard let id = WorkshopID.fromAddressOrID(parent) else { throw UsageError(message: "--presets-of needs a Workshop id") }
            query.childOf = id
        }
        func moment(_ name: String) throws -> Int64? {
            guard let text = arguments.value(name) else { return nil }
            guard let seconds = Int64(text), seconds >= 0 else { throw UsageError(message: "\(name) needs seconds since 1970") }
            return seconds
        }
        query.createdFrom = try moment("--created-from")
        query.createdUntil = try moment("--created-until")
        return query.normalized
    }

    // MARK: browse

    static func browseLine(_ item: WorkshopBrowseItem) -> String {
        let stars = item.stars.map { String(repeating: "*", count: $0) } ?? "-"
        let size = item.fileSize.map { ByteCount.text($0) } ?? "-"
        return "\(pad(item.workshopID, 12)) \(pad(item.kind ?? "-", 8)) \(pad(item.contentRating ?? "-", 12)) \(pad(stars, 5)) \(pad(size, 10)) \(item.isApproved ? "A" : " ") \(item.title)"
    }

    static func workshopBrowse(_ raw: [String], _ context: Context) async throws {
        let arguments = try Arguments(raw, flags: queryFlags, values: queryValues)
        guard arguments.positional.isEmpty else { throw UsageError(message: "workshop browse takes options only") }
        let query = try workshopQuery(arguments, context)
        let page = try await workshopCatalog(context).browse(query)
        let out = context.output
        try out.emit(page)
        out.say(page.address)
        out.say("page \(page.currentPage) of \(page.totalPages), \(page.totalCount) results\(page.reachesSteamLimit ? " (Steam serves 1000 pages of a query)" : "")")
        for item in page.items { out.say(browseLine(item)) }
        if page.items.isEmpty { out.say("no wallpapers for this query") }
        for ignored in page.ignoredParameters { out.say("note: Steam ignored \(ignored.name): asked \"\(ignored.asked)\", served \"\(ignored.served)\"") }
        if !page.ignoredParameters.isEmpty { out.raise(exitPartial) }
    }

    // MARK: item

    static func workshopItem(_ raw: [String], _ context: Context) async throws {
        let arguments = try Arguments(raw, flags: ["--save", "--page-only"])
        guard arguments.positional.count == 1, let id = WorkshopID.fromAddressOrID(arguments.positional[0]) else {
            throw UsageError(message: "workshop item needs one Workshop id or item address")
        }
        let catalog = workshopCatalog(context)
        let out = context.output
        let details: WorkshopItemDetails
        do {
            if arguments.has("--page-only") {
                details = WorkshopItemDetails(page: try await catalog.itemPage(id: id), fetchedAt: Int64(context.environment.now().timeIntervalSince1970))
            } else {
                details = try await catalog.details(id: id)
            }
        } catch WorkshopCatalogError.gone {
            // Result 9 is worth remembering: the library keeps the title it knew.
            if arguments.has("--save") { try context.openStore().noteWorkshopGone(workshopID: id) }
            throw WorkshopCatalogError.gone(id)
        }
        if arguments.has("--save") { try context.openStore().saveWorkshop(details: details) }
        try out.emit(details)
        out.say("id: \(details.workshopID)   source: \(details.source.rawValue)\(details.pageProblem.map { " (the page was not used: \($0))" } ?? "")")
        out.say("title: \(details.title)")
        out.say("author: \(details.authorName ?? "-")\(details.creator.map { " (\($0))" } ?? "")")
        out.say("kind: \(details.kind ?? "-")   rating: \(details.contentRating ?? "-")   size: \(details.fileSize.map { ByteCount.text($0) } ?? "-")\(details.valuesAreExact ? "" : " (rounded by the page)")")
        out.say("tags: \(details.tags.isEmpty ? "-" : details.tags.joined(separator: ", "))")
        out.say("created: \(date(details.timeCreated))   updated: \(date(details.timeUpdated))")
        out.say("stars: \(details.ratingStars.map(String.init) ?? "-")   ratings: \(details.ratingCount.map(String.init) ?? "-")   subscribers: \(details.subscriptions.map(String.init) ?? "-")   favourites: \(details.favorited.map(String.init) ?? "-")   visitors: \(details.views.map(String.init) ?? "-")   comments: \(details.commentCount.map(String.init) ?? "-")   presets: \(details.presetCount.map(String.init) ?? "-")")
        out.say("previews: \(details.previews.count)")
        for required in details.requiredItems { out.say("requires: \(required.workshopID) \(required.title)") }
        if !details.descriptionText.isEmpty {
            out.say("description:")
            for line in details.descriptionText.split(separator: "\n", omittingEmptySubsequences: false) { out.say("  " + String(line)) }
        }
    }

    // MARK: author

    static func workshopAuthor(_ raw: [String], _ context: Context) async throws {
        let arguments = try Arguments(raw, values: ["--page"])
        guard arguments.positional.count == 1 else { throw UsageError(message: "workshop author needs one public Steam id (17 digits)") }
        let page = try await workshopCatalog(context).author(steamID: arguments.positional[0], page: try arguments.int("--page", range: 1...100_000) ?? 1)
        let out = context.output
        try out.emit(page)
        out.say("\(page.authorName) (\(page.profilePath)): \(page.totalCount) files, page \(page.page) of \(page.totalPages)")
        for item in page.items {
            out.say("\(pad(item.workshopID, 12)) \(pad(item.stars.map { String(repeating: "*", count: $0) } ?? "-", 5)) \(item.title)")
        }
    }

    // MARK: filter

    struct FilterDocument: Encodable {
        var sort: String
        var ageGateConfirmed: Bool
        var filtered: Bool
        var requiredTags: [String]
        var excludedTags: [String]
        var address: String
        /// The stored text, in Wallpaper Engine's shape.
        var filterinfo: String
    }

    static func groupAndTag(_ text: String) throws -> (WorkshopFilter.Group, String) {
        let parts = text.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2, let group = WorkshopFilter.Group(rawValue: parts[0]), !parts[1].isEmpty else {
            throw UsageError(message: "a box is named <group>:<tag>, with the group one of \(WorkshopFilter.Group.allCases.map(\.rawValue).joined(separator: ", "))")
        }
        return (group, parts[1])
    }

    static func workshopFilter(_ raw: [String], _ context: Context) throws {
        let arguments = try Arguments(raw, flags: ["--reset"], values: ["--sort", "--on", "--off", "--age-confirmed"])
        guard arguments.positional.isEmpty || arguments.positional == ["show"] else { throw UsageError(message: "workshop filter takes options only") }
        let store = try context.openStore()
        var filter = try store.workshopFilter()
        var changed = false
        if arguments.has("--reset") {
            filter.resetBoxes()
            changed = true
        }
        if let name = arguments.value("--sort") {
            // A sort only Steam can serve is kept as it is named; the query then uses «Популярные (Год)».
            guard WorkshopSort.menu.contains(where: { $0.name == name }) else {
                throw UsageError(message: "--sort needs one of \(WorkshopSort.menu.map(\.name).joined(separator: ", "))")
            }
            filter.sortName = name
            changed = true
        }
        for text in arguments.all("--on") {
            let (group, tag) = try groupAndTag(text)
            filter.set(tag, in: group, on: true)
            changed = true
        }
        for text in arguments.all("--off") {
            let (group, tag) = try groupAndTag(text)
            filter.set(tag, in: group, on: false)
            changed = true
        }
        if changed { try store.setWorkshopFilter(filter) }
        if let answer = arguments.value("--age-confirmed") {
            guard answer == "on" || answer == "off" else { throw UsageError(message: "--age-confirmed needs on or off") }
            try store.setAgeGateConfirmed(answer == "on")
        }
        let confirmed = try store.ageGateConfirmed()
        let query = filter.query(ageGateConfirmed: confirmed)
        let out = context.output
        try out.emit(FilterDocument(sort: filter.sortName, ageGateConfirmed: confirmed, filtered: filter.isFiltered, requiredTags: query.requiredTags,
                                    excludedTags: query.excludedTags, address: query.address(), filterinfo: try store.workshopFilterInfo()))
        out.say("sort: \(filter.sortName)\(WorkshopSort(rawValue: filter.sortName) == nil ? " (only in Steam; the query uses trend_year)" : "")   age question answered: \(confirmed ? "yes" : "no")   filtered: \(filter.isFiltered ? "yes" : "no")")
        out.say("required tags: \(query.requiredTags.isEmpty ? "-" : query.requiredTags.joined(separator: ", "))")
        out.say("excluded tags: \(query.excludedTags.isEmpty ? "-" : query.excludedTags.joined(separator: ", "))")
        out.say(query.address())
    }

    // MARK: check (the live shape check)

    static func workshopCheck(_ raw: [String], _ context: Context) async throws {
        let arguments = try Arguments(raw, values: ["--requests", "--pace", "--search", "--save-pages", "--report-json"])
        guard arguments.positional.isEmpty else { throw UsageError(message: "workshop check takes options only") }
        let limit = try arguments.int("--requests", range: 1...WorkshopShapeCheck.hardLimit) ?? WorkshopShapeCheck.hardLimit
        let pace = try arguments.double("--pace", range: 1.5...60) ?? 1.5
        var transport = workshopTransport(context, pacing: pace, budget: limit)
        if let folder = arguments.value("--save-pages") { transport = SavingTransport(wrapping: transport, folder: folderURL(folder)) }
        let out = context.output
        let live = context.environment.liveOutput
        let report = await WorkshopShapeCheck.run(transport: transport, maximumRequests: limit,
                                                  searchText: WorkshopQuery.searchText(arguments.value("--search") ?? WorkshopShapeCheck.defaultSearchText),
                                                  now: context.environment.now, progress: out.json ? nil : live)
        try out.emit(report)
        for line in report.lines { out.say(line) }
        // The same report as JSON in a file, whatever the output mode (one run serves both).
        if let path = arguments.value("--report-json") {
            let file = folderURL(path)
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            do {
                try Data((try jsonText(report) + "\n").utf8).write(to: file)
            } catch {
                throw LibraryError.io("cannot write \(file.path): \(error.localizedDescription)")
            }
        }
        if !report.ok { out.raise(report.steps.contains(where: \.ok) ? exitPartial : exitNetwork) }
    }

    // MARK: parse (a saved page; no network)

    static func workshopParse(_ raw: [String], _ context: Context) throws {
        let arguments = try Arguments(raw, flags: queryFlags, values: queryValues.union(["--id"]))
        guard arguments.positional.count == 2 else { throw UsageError(message: "workshop parse needs a kind (browse, item, author) and a file") }
        let file = folderURL(arguments.positional[1])
        guard let data = FileManager.default.contents(atPath: file.path) else { throw LibraryError.notFound("cannot read \(file.path)") }
        let out = context.output
        let seconds = Int64(context.environment.now().timeIntervalSince1970)
        switch arguments.positional[0] {
        case "browse":
            let page = try WorkshopBrowseParser.parse(data, query: try workshopQuery(arguments, context), fetchedAt: seconds)
            try out.emit(page)
            out.say("page \(page.currentPage) of \(page.totalPages), \(page.totalCount) results, \(page.items.count) on this page")
            for item in page.items { out.say(browseLine(item)) }
            for ignored in page.ignoredParameters { out.say("note: the page's query differs in \(ignored.name): asked \"\(ignored.asked)\", served \"\(ignored.served)\"") }
        case "item":
            guard let id = arguments.value("--id").flatMap({ WorkshopID.fromAddressOrID($0) }) else { throw UsageError(message: "workshop parse item needs --id <workshop id>") }
            let page = try WorkshopItemPageParser.parse(data, workshopID: id, now: context.environment.now())
            let details = WorkshopItemDetails(page: page, fetchedAt: seconds)
            try out.emit(details)
            out.say("\(page.workshopID) \(page.title)")
            let groups = page.tagGroups.map { group in group.name + ": " + group.tags.joined(separator: ", ") }
            out.say("tags: " + groups.joined(separator: "; "))
            out.say("size: \(page.fileSize.map(String.init) ?? "-")  created: \(date(page.timeCreated))  updated: \(date(page.timeUpdated))  stars: \(page.ratingStars.map(String.init) ?? "-")  ratings: \(page.ratingCount.map(String.init) ?? "-")")
            out.say("visitors: \(page.visitors.map(String.init) ?? "-")  subscribers: \(page.subscribers.map(String.init) ?? "-")  favourites: \(page.favorites.map(String.init) ?? "-")  comments: \(page.commentCount.map(String.init) ?? "-")  presets: \(page.dependantCount.map(String.init) ?? "-")  collections: \(page.collectionCount.map(String.init) ?? "-")")
            out.say("author: \(page.author?.name ?? "-") \(page.author?.steamID ?? "-") \(page.author?.profilePath ?? "-")")
            out.say("previews: \(page.previews.count)  required: \(page.requiredItems.map(\.workshopID).joined(separator: ", "))  description: \(page.descriptionText.count) characters")
        case "author":
            let page = try WorkshopAuthorPageParser.parse(data, page: try arguments.int("--page", range: 1...100_000) ?? 1, fetchedAt: seconds)
            try out.emit(page)
            out.say("\(page.authorName) (\(page.profilePath)): \(page.totalCount) files, page \(page.page) of \(page.totalPages), \(page.items.count) on this page")
            for item in page.items { out.say("\(pad(item.workshopID, 12)) \(pad(item.stars.map(String.init) ?? "-", 2)) \(item.previewURL == nil ? " " : "p") \(item.title)") }
        default:
            throw UsageError(message: "workshop parse reads browse, item or author pages")
        }
    }
}

// MARK: speed (1.1.0)

/// What `workshop speed` measured.
public struct WorkshopSpeedReport: Codable, Sendable {
    public struct Picture: Codable, Sendable {
        public var index: Int
        public var bytes: Int?
        public var fileExtension: String?
        public var milliseconds: Int
        public var fromCache: Bool
        public var error: String?
    }

    public var address: String
    public var pageMilliseconds: Int
    public var pageFromCache: Bool
    public var tiles: Int
    public var pictures: [Picture]
    /// From the first picture asked to the last one there.
    public var picturesMilliseconds: Int
    /// Attempts the transport started (every `Range` part counts); nil for a transport of a test.
    public var requestsStarted: Int?
}

extension LibraryCLI {
    static func milliseconds(_ duration: Duration) -> Int {
        Int((Double(duration.components.seconds) * 1000 + Double(duration.components.attoseconds) / 1e15).rounded())
    }

    /// One page and the first frames of its first thumbnails rated Everyone, timed through the
    /// catalogue and the real transport (two lanes, ranges). Approved is always required. With
    /// `--cache` the disk cache of that folder is used (run twice to see a warm start).
    static func workshopSpeed(_ raw: [String], _ context: Context) async throws {
        let arguments = try Arguments(raw, flags: queryFlags, values: queryValues.union(["--pictures", "--requests", "--cache"]))
        guard arguments.positional.isEmpty else { throw UsageError(message: "workshop speed takes options only") }
        var query = try workshopQuery(arguments, context)
        if !query.requiredTags.contains("Approved") { query.requiredTags.append("Approved") }
        let wanted = try arguments.int("--pictures", range: 0...29) ?? 6
        let budget = try arguments.int("--requests", range: 1...30) ?? 30
        let transport = workshopTransport(context, budget: budget)
        var configuration = WorkshopCatalog.Configuration()
        configuration.now = context.environment.now
        if let folder = arguments.value("--cache") {
            configuration.diskCache = WorkshopDiskCache(directory: URL(fileURLWithPath: (folder as NSString).expandingTildeInPath, isDirectory: true),
                                                        now: context.environment.now)
        }
        let catalog = WorkshopCatalog(transport: transport, configuration: configuration)
        let clock = ContinuousClock()
        let pageStart = clock.now
        let page = try await catalog.browse(query, policy: .normal, priority: .interactive)
        let pageTime = milliseconds(pageStart.duration(to: clock.now))
        let addresses = Array(page.items.filter { $0.contentRating == "Everyone" }.compactMap(\.thumbnailURL).prefix(wanted))
        let picturesStart = clock.now
        var pictures: [WorkshopSpeedReport.Picture] = []
        await withTaskGroup(of: WorkshopSpeedReport.Picture.self) { group in
            for (index, address) in addresses.enumerated() {
                group.addTask {
                    let held = await catalog.cachedPicture(address: address) != nil
                    let start = clock.now
                    do {
                        let picture = try await catalog.picture(address: address, purpose: .tile, priority: .visible)
                        return WorkshopSpeedReport.Picture(index: index, bytes: picture.data.count, fileExtension: picture.fileExtension,
                                                           milliseconds: LibraryCLI.milliseconds(start.duration(to: clock.now)), fromCache: held, error: nil)
                    } catch {
                        return WorkshopSpeedReport.Picture(index: index, bytes: nil, fileExtension: nil, milliseconds: LibraryCLI.milliseconds(start.duration(to: clock.now)),
                                                           fromCache: held, error: "\(error)")
                    }
                }
            }
            for await picture in group { pictures.append(picture) }
        }
        pictures.sort { $0.index < $1.index }
        let started: Int? = (transport as? WorkshopNetworkTransport) != nil ? await (transport as! WorkshopNetworkTransport).startedRequests : nil
        let report = WorkshopSpeedReport(address: page.address, pageMilliseconds: pageTime, pageFromCache: page.fromCache, tiles: page.items.count,
                                         pictures: pictures, picturesMilliseconds: milliseconds(picturesStart.duration(to: clock.now)), requestsStarted: started)
        let out = context.output
        try out.emit(report)
        out.say("page: \(report.pageMilliseconds) ms\(report.pageFromCache ? " (cache)" : ""), \(report.tiles) tiles")
        for picture in pictures {
            out.say("picture \(picture.index + 1): \(picture.milliseconds) ms, \(picture.bytes.map { "\($0) bytes" } ?? "-") \(picture.fileExtension ?? "")\(picture.fromCache ? " (cache)" : "")\(picture.error.map { " " + $0 } ?? "")")
        }
        out.say("pictures: \(report.picturesMilliseconds) ms in all; requests started: \(report.requestsStarted.map(String.init) ?? "-")")
        if pictures.contains(where: { $0.error != nil }) { out.raise(exitPartial) }
    }
}
