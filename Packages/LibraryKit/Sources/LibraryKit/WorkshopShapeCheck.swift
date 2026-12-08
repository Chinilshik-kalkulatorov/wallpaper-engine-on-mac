import Foundation

// The live shape check of the Workshop catalogue (increment 11 contract, "tools and bundle":
// `tools/workshop-live.sh`). It asks Steam's public pages a handful of questions, signed out, and
// says which of the keys and pieces the parsers stand on are there. It is the coordinator's
// check before a merge; the program itself never runs it.
//
// What it asks is limited on purpose: every browse query requires the tags Approved and Everyone
// and excludes Questionable and Mature, the item and author pages are those of the first result
// of such a query, and no picture is fetched. The report holds key names, counts and Steam's
// echo of the queries; it holds no title and no description.

public struct WorkshopShapeReport: Codable, Sendable, Equatable {
    public struct Step: Codable, Sendable, Equatable {
        public var name: String
        /// The method and the address that was asked (public Workshop addresses only).
        public var request: String
        public var ok: Bool
        /// The error, when the step failed.
        public var problem: String?
        /// The expected keys or pieces the reply carries.
        public var present: [String]
        public var missing: [String]
        public var notes: [String]

        public init(name: String, request: String) {
            self.name = name
            self.request = request
            ok = false
            present = []
            missing = []
            notes = []
        }
    }

    public var startedAt: Int64
    /// Requests handed to the transport (it may have tried one of them more than once).
    public var requests: Int
    public var maximumRequests: Int
    public var steps: [Step]

    public var ok: Bool { !steps.isEmpty && steps.allSatisfy(\.ok) }

    /// The report as lines of text.
    public var lines: [String] {
        var lines = ["Workshop shape check: \(steps.filter(\.ok).count) of \(steps.count) steps ok, \(requests) of at most \(maximumRequests) requests"]
        for step in steps {
            lines.append("\(step.ok ? "ok    " : "FAILED") \(step.name)")
            lines.append("       \(step.request)")
            if let problem = step.problem { lines.append("       problem: \(problem)") }
            if !step.present.isEmpty { lines.append("       present: \(step.present.joined(separator: ", "))") }
            if !step.missing.isEmpty { lines.append("       MISSING: \(step.missing.joined(separator: ", "))") }
            for note in step.notes { lines.append("       \(note)") }
        }
        return lines
    }
}

public enum WorkshopShapeCheck {
    /// The tags every query of the check requires, and the ones it excludes.
    public static let requiredTags = ["Approved", "Everyone"]
    public static let excludedTags = WorkshopFilter.alwaysExcluded + WorkshopFilter.gatedRatings
    /// Further excluded tags of the third query (many excluded tags at once).
    public static let manyExcluded = ["Unspecified", "Anime", "MMD", "Memes", "Portrait 720 x 1280", "Portrait 1080 x 1920", "Portrait 1440 x 2560",
                                      "Portrait 2160 x 3840", "Portrait Standard Definition", "Triple 4096 x 768", "Triple 5760 x 1080", "Triple 7680 x 1440",
                                      "Triple 11520 x 2160", "Triple Standard Definition", "Dual 3840 x 1080", "Dual 5120 x 1440", "Dual 7680 x 2160",
                                      "Dual Standard Definition"]
    public static let expectedDetailsKeys = ["publishedfileid", "result", "title", "description", "file_size", "hcontent_file", "preview_url", "time_created",
                                             "time_updated", "tags", "creator", "consumer_app_id", "subscriptions", "favorited", "views"]
    /// An id no Workshop file has: the API answers result 9 for it. Its page is not asked: on
    /// 2026-12-02 Steam answered it with HTTP 500 four times, which tells nothing about a shape
    /// and costs a third of the check's requests; the catalogue asks the API in that case.
    public static let absentID = "1"
    public static let hardLimit = 12
    /// The text of the check's search query.
    public static let defaultSearchText = "forest"

    private struct Runner {
        let transport: any WorkshopTransport
        let limit: Int
        var sent = 0

        mutating func send(_ request: WorkshopRequest) async throws -> Data {
            guard sent < limit else { throw WorkshopCatalogError.refused("the check's limit of \(limit) requests is used up") }
            sent += 1
            return try await transport.send(request)
        }
    }

    static func describe(_ request: WorkshopRequest) -> String {
        var text = "\(request.method) \(request.url.absoluteString)"
        if !request.form.isEmpty { text += "  [" + request.form.map { "\($0.name)=\($0.value)" }.joined(separator: "&") + "]" }
        return text
    }

    static func problem(_ error: Error) -> String {
        if let error = error as? WorkshopCatalogError { return error.description }
        return String(describing: error)
    }

    /// Runs the check. At most `maximumRequests` requests (never more than 12) are handed to the
    /// transport; the pacing is the transport's.
    public static func run(transport: any WorkshopTransport, maximumRequests: Int = hardLimit, searchText: String = defaultSearchText,
                           communityBase: String = "https://steamcommunity.com", apiBase: String = "https://api.steampowered.com",
                           now: @Sendable () -> Date = { Date() }, progress: (@Sendable (String) -> Void)? = nil) async -> WorkshopShapeReport {
        var runner = Runner(transport: transport, limit: min(max(1, maximumRequests), hardLimit))
        var report = WorkshopShapeReport(startedAt: Int64(now().timeIntervalSince1970), requests: 0, maximumRequests: runner.limit, steps: [])
        let rules = WorkshopRequestRules()

        func finish(_ step: WorkshopShapeReport.Step) {
            report.steps.append(step)
            progress?("\(step.ok ? "ok" : "FAILED") \(step.name)\(step.problem.map { ": \($0)" } ?? "")")
        }

        /// One browse query: which keys are there, and what the parser makes of the page.
        func browse(_ name: String, _ query: WorkshopQuery) async -> WorkshopBrowsePage? {
            let address = query.address(base: communityBase)
            guard let url = URL(string: address) else { return nil }
            let request = WorkshopRequest(kind: .page, url: url)
            var step = WorkshopShapeReport.Step(name: name, request: describe(request))
            defer { finish(step) }
            do {
                let data = try await runner.send(request)
                step.notes.append("\(data.count) bytes")
                let pieces = try WorkshopBrowseParser.pieces(data)
                for key in WorkshopBrowseParser.expectedDataKeys {
                    if pieces.data[key] != nil { step.present.append(key) } else { step.missing.append(key) }
                }
                step.present.append(pieces.serverQuerySource)
                for key in WorkshopBrowseParser.expectedResultKeys {
                    let count = pieces.results.filter { $0[key] != nil }.count
                    if count == pieces.results.count, count > 0 {
                        step.present.append("results." + key)
                    } else if !pieces.results.isEmpty {
                        step.missing.append("results.\(key) (in \(count) of \(pieces.results.count))")
                    }
                }
                let page = try WorkshopBrowseParser.parse(data, query: query, fetchedAt: Int64(now().timeIntervalSince1970), rules: rules)
                step.notes.append("page \(page.currentPage) of \(page.totalPages), \(page.totalCount) results, \(page.items.count) on this page")
                step.notes.append("with author name: \(page.items.filter { $0.authorName != nil }.count), with preview: \(page.items.filter { $0.previewURL != nil }.count), rated: \(page.items.filter { $0.stars != nil }.count), with manifest: \(page.items.filter { $0.hcontentFile != nil }.count)")
                // Every tile must carry the two required tags and none of the excluded ratings.
                let strays = page.items.filter { item in
                    !query.requiredTags.allSatisfy { tag in item.tags.contains(tag) } || query.excludedTags.contains { tag in item.tags.contains(tag) }
                }
                if !strays.isEmpty { step.notes.append("\(strays.count) results do not match the asked tags") }
                for ignored in page.ignoredParameters { step.notes.append("Steam ignored \(ignored.name): asked «\(ignored.asked)», served «\(ignored.served)»") }
                step.ok = step.missing.isEmpty && page.ignoredParameters.isEmpty && strays.isEmpty
                return page
            } catch {
                step.problem = problem(error)
                return nil
            }
        }

        func itemPage(_ name: String, id: String, tile: WorkshopBrowseItem?, expectPreset: Bool) async {
            guard let url = URL(string: WorkshopCatalog.itemAddress(id: id, base: communityBase)) else { return }
            let request = WorkshopRequest(kind: .page, url: url)
            var step = WorkshopShapeReport.Step(name: name, request: describe(request))
            defer { finish(step) }
            do {
                let data = try await runner.send(request)
                step.notes.append("\(data.count) bytes")
                let pieces = WorkshopItemPageParser.presentPieces(data)
                var expected = WorkshopItemPageParser.expectedPieces
                if expectPreset { expected.append("required items") }
                for piece in expected {
                    if pieces[piece] == true { step.present.append(piece) } else { step.missing.append(piece) }
                }
                let page = try WorkshopItemPageParser.parse(data, workshopID: id, now: now(), rules: rules)
                step.notes.append("description: \(page.descriptionText.count) characters, previews: \(page.previews.count), tag groups: \(page.tagGroups.map(\.name).joined(separator: "/")), required items: \(page.requiredItems.count)")
                step.notes.append("author: \(page.author == nil ? "missing" : "named")\(page.author?.steamID == nil ? "" : ", with id"), stars: \(page.ratingStars.map(String.init) ?? "none"), counts: visitors \(page.visitors == nil ? "-" : "yes"), subscribers \(page.subscribers == nil ? "-" : "yes"), favourites \(page.favorites == nil ? "-" : "yes"), comments \(page.commentCount == nil ? "-" : "yes"), presets \(page.dependantCount.map(String.init) ?? "-")")
                var agrees = true
                if let tile {
                    // The page rounds: the size to three decimals, the times to the minute (Pacific time).
                    if let exact = tile.fileSize, let rounded = page.fileSize {
                        let close = abs(exact - rounded) <= max(1, exact / 1000)
                        step.notes.append("file size against the tile: \(close ? "agrees" : "DIFFERS (\(exact) and \(rounded))")")
                        agrees = agrees && close
                    }
                    if let exact = tile.timeCreated, let minute = page.timeCreated {
                        let close = abs(exact - minute) < 60
                        step.notes.append("Posted against the tile's time_created: \(close ? "agrees to the minute" : "DIFFERS by \(exact - minute) s")")
                        agrees = agrees && close
                    }
                    if let exact = tile.timeUpdated, let minute = page.timeUpdated {
                        let close = abs(exact - minute) < 60
                        step.notes.append("Updated against the tile's time_updated: \(close ? "agrees to the minute" : "DIFFERS by \(exact - minute) s")")
                        agrees = agrees && close
                    }
                    if page.title != tile.title.trimmingCharacters(in: .whitespacesAndNewlines) { step.notes.append("the title differs from the tile's") }
                    if let creator = tile.creator, let author = page.author?.steamID, creator != author {
                        step.notes.append("the author's id DIFFERS from the tile's creator")
                        agrees = false
                    }
                }
                if expectPreset {
                    step.notes.append("preset base: \(page.presetBaseID == nil ? "MISSING" : "found")")
                    agrees = agrees && page.presetBaseID != nil
                }
                step.ok = step.missing.isEmpty && agrees
            } catch {
                step.problem = problem(error)
            }
        }

        let base = WorkshopQuery(sort: .trendYear, requiredTags: requiredTags, excludedTags: excludedTags)
        let first = await browse("browse: trend of the year, Approved and Everyone", base)

        var search = base
        search.sort = .topRated
        search.searchText = WorkshopQuery.searchText(searchText)
        _ = await browse("browse: search, top rated", search)

        var recent = base
        recent.sort = .mostRecent
        recent.page = 2
        recent.excludedTags += manyExcluded
        _ = await browse("browse: most recent, page 2, \(recent.excludedTags.count) excluded tags", recent)

        var presets = base
        presets.requiredTags.append("Preset")
        let presetPage = await browse("browse: presets", presets)

        if let tile = first?.items.first {
            await itemPage("item page of the first result", id: tile.workshopID, tile: tile, expectPreset: false)
        }
        if let preset = presetPage?.items.first {
            await itemPage("item page of an approved preset", id: preset.workshopID, tile: preset, expectPreset: true)
        } else {
            var step = WorkshopShapeReport.Step(name: "item page of an approved preset", request: "not asked")
            step.ok = presetPage != nil
            step.notes.append("no approved preset rated Everyone is listed: div#RequiredItems was not checked against a live page")
            finish(step)
        }

        // The author's page of the first result.
        if let creator = first?.items.first?.creator, let url = URL(string: WorkshopCatalog.authorAddress(steamID: creator, base: communityBase)) {
            let request = WorkshopRequest(kind: .page, url: url)
            var step = WorkshopShapeReport.Step(name: "author page of the first result", request: describe(request))
            do {
                let data = try await runner.send(request)
                step.notes.append("\(data.count) bytes")
                let pieces = WorkshopAuthorPageParser.presentPieces(data)
                for piece in WorkshopAuthorPageParser.expectedPieces {
                    if pieces[piece] == true { step.present.append(piece) } else { step.missing.append(piece) }
                }
                let page = try WorkshopAuthorPageParser.parse(data, page: 1, fetchedAt: Int64(now().timeIntervalSince1970), rules: rules)
                step.notes.append("\(page.items.count) files on the page, \(page.totalCount) in all, profile path kind: \(page.profilePath.split(separator: "/").first.map(String.init) ?? "?")")
                let listsIt = first?.items.first.map { tile in page.items.contains { $0.workshopID == tile.workshopID } } ?? false
                step.notes.append("lists the first result on page 1: \(listsIt ? "yes" : "no")")
                step.ok = step.missing.isEmpty && !page.items.isEmpty
            } catch {
                step.problem = problem(error)
            }
            finish(step)
        }

        // The keyless API: the first result, and an id that does not exist.
        if let tile = first?.items.first, let url = URL(string: WorkshopCatalog.detailsAddress(base: apiBase)) {
            let request = WorkshopRequest(kind: .api, url: url, form: [WorkshopRequest.Field("itemcount", "2"), WorkshopRequest.Field("publishedfileids[0]", tile.workshopID),
                                                                       WorkshopRequest.Field("publishedfileids[1]", absentID)])
            var step = WorkshopShapeReport.Step(name: "GetPublishedFileDetails for the first result and an absent id", request: describe(request))
            do {
                let data = try await runner.send(request)
                guard let object = BoundedJSON.object(data), let response = object["response"] as? [String: Any],
                      let entries = response["publishedfiledetails"] as? [Any] else {
                    throw WorkshopCatalogError.formatChanged("GetPublishedFileDetails: the reply is not the expected JSON")
                }
                let known = entries.compactMap { $0 as? [String: Any] }.first { WorkshopClient.string($0["publishedfileid"]) == tile.workshopID } ?? [:]
                for key in expectedDetailsKeys {
                    if known[key] != nil { step.present.append(key) } else { step.missing.append(key) }
                }
                let records = WorkshopClient.parseFileDetails(response, fetchedAt: Int64(now().timeIntervalSince1970))
                let record = records.first { $0.workshopID == tile.workshopID }
                let absent = records.first { $0.workshopID == absentID }
                let sameManifest = record?.hcontentFile != nil && record?.hcontentFile == tile.hcontentFile
                step.notes.append("manifest equals the tile's hcontent_file: \(sameManifest ? "yes" : "NO")")
                step.notes.append("size equals the tile's: \(record?.fileSize == tile.fileSize ? "yes" : "NO"), time_created equals: \(record?.timeCreated == tile.timeCreated ? "yes" : "NO")")
                step.notes.append("result for the absent id: \(absent.map { String($0.result) } ?? "no entry")")
                step.ok = step.missing.isEmpty && sameManifest && absent?.result == 9
            } catch {
                step.problem = problem(error)
            }
            finish(step)
        }

        report.requests = runner.sent
        return report
    }
}
