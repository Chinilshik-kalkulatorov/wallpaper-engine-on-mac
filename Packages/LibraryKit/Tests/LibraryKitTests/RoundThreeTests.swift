import Foundation
import Testing
import LibraryCLI
@testable import LibraryKit

// Round 3 of 1.0.0: «Рекомендации», related wallpapers, the author block list, updates, the
// subscription check, profiles, hot keys, application rules and the wizard. Every page and reply
// is written here in Steam's shapes with invented values (the live shapes of 2026-12-08 are in
// NOTES.md); no request leaves the process and no real Steam folder is read.

enum RoundThree {
    static let blocked = "76561198000000099"

    /// Thirty tiles of three authors, the last three by `blocked`.
    static func tiles(_ prefix: String = "39100001") -> [WorkshopBrowseItem] {
        (0..<30).map { index in
            Sample.tile(prefix + String(format: "%02d", index), "Tile \(index)",
                        creator: index >= 27 ? blocked : (index % 2 == 0 ? Sample.creator : Sample.otherCreator))
        }
    }

    static func record(_ id: String, title: String, tags: [String] = ["Scene", "Everyone", "Wallpaper", "Nature"], creator: String = Sample.creator,
                       hcontent: String? = nil, updated: Int64 = 1_700_000_000, subscriptions: Int64 = 10, result: Int = 1) -> WorkshopFileDetails {
        var record = WorkshopFileDetails(workshopID: id, result: result, fetchedAt: 1)
        guard result == 1 else { return record }
        record.title = title
        record.tags = tags
        record.creator = creator
        record.consumerAppID = 431960
        record.creatorAppID = 431960
        record.fileSize = 1000
        record.timeCreated = 1_600_000_000
        record.timeUpdated = updated
        record.subscriptions = subscriptions
        record.hcontentFile = hcontent ?? "71000000000000000\(id.suffix(2))"
        record.previewURL = Sample.preview(Int(id.suffix(1)) ?? 0)
        return record
    }

    /// Answers `GetPublishedFileDetails` from a table of records (ids it does not know are left out).
    static func detailsReply(_ request: WorkshopRequest, _ records: [String: WorkshopFileDetails]) -> Data {
        let ids = request.form.filter { $0.name.hasPrefix("publishedfileids[") }.map(\.value)
        return Data(WorkshopSamplePages.fileDetailsReply(ids.compactMap { records[$0] }).utf8)
    }
}

// MARK: «Рекомендации»

@Suite struct ExploreTests {
    @Test func theRowsAreThePublicQueriesInWallpaperEnginesOrder() throws {
        let rows = ExploreRows.rows(state: ExploreState(), genres: ["Anime", "Nature"], now: Sample.now)
        #expect(rows.map(\.id) == ["recent-approved", "popular-now", "best-of:2026", "most-subscribed", "recently-updated", "collections", "genre:Anime", "genre:Nature"])
        #expect(rows.map(\.title) == ["Последние одобренные обои", "Сейчас популярно", "Лучшее за 2026", "Больше всего подписчиков", "Недавно обновлено", "Коллекции",
                                      "Популярные обои в жанре Аниме", "Популярные обои в жанре Природа"])
        let byID = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })
        // Always Wallpaper and Everyone; never Application, Asset or Unspecified.
        for row in rows {
            let query = try #require(row.query)
            #expect(query.requiredTags.contains("Wallpaper") && query.requiredTags.contains("Everyone"), "\(row.id)")
            #expect(query.excludedTags.contains("Unspecified") && query.page == 1, "\(row.id)")
            #expect(row.moreQuery == query && !row.isCustom && !row.followed && row.rating == .none)
        }
        let recent = try #require(byID["recent-approved"]?.query)
        #expect(recent.sort == .mostRecent && recent.requiredTags == ["Approved", "Wallpaper", "Everyone"] && recent.excludedTags == ["Application", "Asset", "Unspecified"])
        #expect(recent.address().contains("browsesort=mostrecent&p=1&requiredtags%5B%5D=Approved&requiredtags%5B%5D=Wallpaper&requiredtags%5B%5D=Everyone"))
        let popular = try #require(byID["popular-now"]?.query)
        #expect(popular.sort == .trendWeek && popular.days == 7 && popular.address().contains("browsesort=trend&days=7&"))
        let anime = try #require(byID["genre:Anime"])
        #expect(anime.genre == "Anime" && anime.query?.requiredTags == ["Anime", "Wallpaper", "Everyone"] && anime.query?.days == 90)
        #expect(anime.query?.address().contains("browsesort=trend&days=90&") == true)
        let best = try #require(byID["best-of:2026"])
        #expect(best.year == 2026 && best.query?.sort == .topRated && best.query?.createdFrom == 1_767_225_600 && best.query?.createdUntil == 1_798_761_599)
        #expect(best.query?.address().contains("created_date_range_filter_start=1767225600&created_date_range_filter_end=1798761599") == true)
        #expect(byID["most-subscribed"]?.query?.sort == .subscriptions && byID["recently-updated"]?.query?.sort == .lastUpdated)
        let collections = try #require(byID["collections"]?.query)
        #expect(collections.section == .collections && collections.days == 90 && collections.excludedTags == ["Application", "Asset", "Unspecified"])
        #expect(ExploreRows.yearRange(2027).start == 1_798_761_600)
    }

    @Test func likedRowsComeFirstDislikedLastAndFollowedOnesMakeTheirOwnPage() throws {
        var state = ExploreState()
        state.rate("collections", .like)
        state.rate("popular-now", .dislike)
        state.follow("genre:Anime", true)
        state.custom = [ExploreCustomRow(id: "custom:1", category: .keyword, value: "ocean waves", sort: .mostRecent, title: "ocean waves", createdAt: 1)]
        let rows = ExploreRows.rows(state: state, genres: ["Anime"], now: Sample.now)
        #expect(rows.map(\.id) == ["collections", "recent-approved", "best-of:2026", "most-subscribed", "recently-updated", "genre:Anime", "custom:1", "popular-now"])
        #expect(rows.last?.dimmed == true && rows.first?.rating == .like && state.hasLikedAny)
        let keyword = try #require(rows.first { $0.id == "custom:1" })
        #expect(keyword.isCustom && keyword.followed && keyword.kind == .keyword && keyword.title == "«ocean waves»")
        #expect(keyword.query?.searchText == "ocean waves" && keyword.query?.sort == .mostRecent && keyword.query?.requiredTags == ["Wallpaper", "Everyone"])
        #expect(ExploreRows.rows(state: state, genres: ["Anime"], now: Sample.now, followedOnly: true).map(\.id) == ["genre:Anime", "custom:1"])
        // Like and dislike exclude each other; none takes the mark back.
        state.rate("collections", .dislike)
        #expect(state.liked.isEmpty && state.disliked == ["popular-now", "collections"])
        state.rate("collections", .none)
        #expect(state.rating(of: "collections") == .none)
    }

    @Test func theGenresAreTheEnabledBoxesOfTheWorkshopFilter() {
        var filter = WorkshopFilter.defaults
        #expect(ExploreRows.enabledGenres(filter).count == 24 && !ExploreRows.enabledGenres(filter).contains("Unspecified"))
        filter.set("Anime", in: .genre, on: false)
        filter.set("Unspecified", in: .genre, on: true)
        let genres = ExploreRows.enabledGenres(filter)
        #expect(genres.count == 23 && !genres.contains("Anime") && genres.first == "Abstract")
    }

    @Test func aRowIsOneRequestAndShowsTwentyOfItsThirtyWithoutBlockedAuthors() async throws {
        let row = try #require(ExploreRows.rows(state: ExploreState(), genres: [], now: Sample.now).first)
        let query = try #require(row.query)
        let tiles = RoundThree.tiles()
        let transport = pagesTransport([query.address(): WorkshopSamplePages.browsePage(query: query, items: tiles, totalCount: 16_628)])
        let catalog = testCatalog(transport)
        let content = try await catalog.exploreRow(row, blocked: [RoundThree.blocked])
        #expect(content.items.count == 20 && content.totalCount == 16_628 && content.hiddenByBlock == 3 && content.requests == 1 && !content.fromCache)
        #expect(!content.items.contains { $0.creator == RoundThree.blocked })
        // In Steam's order, and the same twenty again (from memory, no request).
        let order = tiles.map(\.workshopID)
        let positions = content.items.compactMap { order.firstIndex(of: $0.workshopID) }
        #expect(positions == positions.sorted())
        let again = try await catalog.exploreRow(row, blocked: [RoundThree.blocked])
        #expect(again.items == content.items && again.fromCache && again.requests == 0 && transport.requests.count == 1)
        // The choice is the same all day and depends on the row.
        #expect(ExploreRows.choose(order, rowID: "a", day: 5) == ExploreRows.choose(order, rowID: "a", day: 5))
        #expect(ExploreRows.choose(order, rowID: "a", day: 5).count == 20 && ExploreRows.choose(Array(order.prefix(7)), rowID: "a", day: 5).count == 7)
        let request = try #require(transport.requests.first)
        #expect(request.kind == .page && request.url.absoluteString == query.address())
    }

    @Test func aGenreRowAsksForNinetyDaysAndSteamEchoesThem() async throws {
        let row = try #require(ExploreRows.rows(state: ExploreState(), genres: ["Anime"], now: Sample.now).first { $0.kind == .genre })
        let query = try #require(row.query)
        let transport = pagesTransport([query.address(): WorkshopSamplePages.browsePage(query: query, items: Array(RoundThree.tiles().prefix(5)), totalCount: 5)])
        let page = try await testCatalog(transport).browse(query)
        #expect(page.ignoredParameters.isEmpty && page.query.days == 90)
        // Steam that answered with seven days instead is named.
        var served = query
        served.trendDays = nil
        let other = pagesTransport([query.address(): WorkshopSamplePages.browsePage(query: query, items: [], totalCount: 0, served: served)])
        let ignored = try await testCatalog(other).browse(query).ignoredParameters
        #expect(ignored.contains { $0.name == "days" && $0.asked == "90" && $0.served == "365" })
        // Only a trend sort has days, and only Steam's values pass.
        #expect(WorkshopQuery(sort: .topRated, trendDays: 90).normalized.days == nil && WorkshopQuery(sort: .trendYear, trendDays: 5).normalized.days == 365)
    }

    @Test func anAuthorsRowAndACollectionsRowShowOnlyWallpapersForEveryone() async throws {
        var state = ExploreState()
        state.custom = [ExploreCustomRow(id: "custom:1", category: .author, value: Sample.creator, sort: .topRated, createdAt: 1),
                        ExploreCustomRow(id: "custom:2", category: .collection, value: "3910000900", sort: nil, createdAt: 1)]
        let rows = ExploreRows.rows(state: state, genres: [], now: Sample.now)
        let author = try #require(rows.first { $0.id == "custom:1" })
        let collection = try #require(rows.first { $0.id == "custom:2" })
        #expect(author.kind == .author && author.authorID == Sample.creator && author.query == nil && author.moreQuery == nil)
        #expect(collection.kind == .collection && collection.collectionID == "3910000900" && collection.title == "Коллекция 3910000900")

        let ids = ["3910000101", "3910000102", "3910000103", "3910000104"]
        let page = WorkshopAuthorPage(authorName: "Harbour Lights", profilePath: "profiles/\(Sample.creator)", steamID: Sample.creator, page: 1, totalCount: 4,
                                      items: ids.enumerated().map { WorkshopAuthorPage.Item(workshopID: $0.element, title: "Work \($0.offset)", previewURL: Sample.preview($0.offset), stars: $0.offset + 1) })
        var records: [String: WorkshopFileDetails] = [:]
        records[ids[0]] = RoundThree.record(ids[0], title: "Work 0")
        records[ids[1]] = RoundThree.record(ids[1], title: "Work 1", tags: ["Scene", "Mature", "Wallpaper"])
        records[ids[2]] = RoundThree.record(ids[2], title: "Work 2", tags: ["Web", "Everyone", "Preset"])
        records[ids[3]] = RoundThree.record(ids[3], title: "Work 3")
        var collectionRecord = RoundThree.record("3910000900", title: "Invented collection")
        collectionRecord.creatorAppID = 766
        records["3910000900"] = collectionRecord
        let snapshot = records
        let transport = WorkshopMemoryTransport { request in
            if request.kind == .page { return Data(WorkshopSamplePages.authorPage(page).utf8) }
            if request.url.path.contains("GetCollectionDetails") {
                return Data(WorkshopSamplePages.collectionDetailsReply(collectionID: "3910000900", children: ids.map { ($0, false) }).utf8)
            }
            return RoundThree.detailsReply(request, snapshot)
        }
        let catalog = testCatalog(transport)
        let authorContent = try await catalog.exploreRow(author)
        // The Mature file and the preset are left out; top rated: by stars, highest first.
        #expect(authorContent.items.map(\.workshopID) == [ids[3], ids[0]] && authorContent.hiddenByRating == 2 && authorContent.requests == 2)
        #expect(authorContent.learnedTitle == "Harbour Lights" && authorContent.items.first?.tags.contains("Everyone") == true)
        let collectionContent = try await catalog.exploreRow(collection)
        #expect(collectionContent.items.map(\.workshopID) == [ids[0], ids[3]] && collectionContent.learnedTitle == "Invented collection")
        #expect(collectionContent.requests == 2 && collectionContent.totalCount == 4)
        #expect(transport.requests.map(\.kind) == [.page, .api, .api, .api])
    }

    @Test func theStateIsKeptInTheLibraryInWallpaperEnginesShape() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try makeStore(scratch)
        let keyword = try store.addExploreCustomRow(category: .keyword, value: "  ocean waves  ")
        #expect(keyword.id == "custom:1" && keyword.value == "ocean waves" && keyword.sort == .trendYear && keyword.title == "ocean waves")
        let author = try store.addExploreCustomRow(category: .author, value: Sample.creator, sort: .mostRecent)
        let collection = try store.addExploreCustomRow(category: .collection, value: "https://steamcommunity.com/sharedfiles/filedetails/?id=3910000900")
        #expect(author.id == "custom:2" && collection.value == "3910000900" && collection.sort == nil)
        #expect(libraryError { _ = try store.addExploreCustomRow(category: .author, value: "12345") }?.kind == "invalid")
        #expect(libraryError { _ = try store.addExploreCustomRow(category: .keyword, value: "  !! ") }?.kind == "invalid")
        #expect(libraryError { _ = try store.addExploreCustomRow(category: .keyword, value: "Ocean Waves") }?.kind == "invalid")
        #expect(libraryError { _ = try store.addExploreCustomRow(category: .author, value: Sample.otherCreator, sort: .trendWeek) }?.kind == "invalid")
        try store.followExploreRow("genre:Anime", true)
        try store.rateExploreRow("custom:2", .like)
        try store.setExploreCustomTitle("custom:2", "Harbour Lights")
        try store.setExploreCustomTitle("custom:1", "not kept for a keyword")
        var state = try store.exploreState()
        #expect(state.favorites == ["genre:Anime"] && state.liked == ["custom:2"] && state.hasLikedAny && state.custom.count == 3)
        #expect(state.custom[1].title == "Harbour Lights" && state.custom[0].title == "ocean waves")
        // The JSON is Wallpaper Engine's: favorites, liked, disliked, custom, hasLikedAny.
        let stored = try #require(try store.locked { try store.meta("browser.explore") })
        let object = try #require(try JSONSerialization.jsonObject(with: Data(stored.utf8)) as? [String: Any])
        #expect(Set(object.keys) == ["favorites", "liked", "disliked", "custom", "hasLikedAny"])
        // 🗑 takes the row and its marks; the number is not given again.
        try store.removeExploreCustomRow("custom:2")
        state = try store.exploreState()
        #expect(state.liked.isEmpty && state.custom.map(\.id) == ["custom:1", "custom:3"])
        #expect(try store.addExploreCustomRow(category: .author, value: Sample.otherCreator).id == "custom:4")
        #expect(libraryError { try store.removeExploreCustomRow("custom:2") }?.kind == "notFound")
        // The rows of the store: the genres of the stored filter, then his rows.
        let rows = try store.exploreRows(now: Sample.now)
        #expect(rows.count == 6 + 24 + 3 && rows.filter(\.isCustom).map(\.id) == ["custom:1", "custom:3", "custom:4"])
        #expect(try store.exploreRows(now: Sample.now, followedOnly: true).map(\.id) == ["genre:Anime", "custom:1", "custom:3", "custom:4"])
        // A damaged state reads as a fresh one; a missing key is empty.
        try store.locked { try store.setMeta("browser.explore", "not json") }
        #expect(try store.exploreState() == ExploreState())
        try store.locked { try store.setMeta("browser.explore", "{\"liked\":[\"a\"],\"custom\":[{\"bad\":1}]}") }
        #expect(try store.exploreState() == ExploreState(liked: ["a"]))
    }
}

// MARK: Related

@Suite struct RelatedTests {
    @Test func thePresetsOfAWallpaperAreOneQueryAndItsTotalIsN() async throws {
        var filter = WorkshopFilter.defaults
        filter.set("Preset", in: .category, on: false)
        filter.set("Approved", in: .utility, on: true)
        let query = try WorkshopQuery.presets(of: "3910000101", filter: filter, ageGateConfirmed: false)
        #expect(query.childOf == "3910000101" && !query.excludedTags.contains("Preset") && !query.requiredTags.contains("Approved"))
        #expect(query.excludedTags.contains("Mature") && query.address().contains("childpublishedfileid=3910000101"))
        #expect(libraryError { _ = try WorkshopQuery.presets(of: "x", filter: filter, ageGateConfirmed: false) }?.kind == "invalid")
        let transport = pagesTransport([query.address(): WorkshopSamplePages.browsePage(query: query, items: Array(Sample.tiles.prefix(2)), totalCount: 137)])
        let catalog = testCatalog(transport)
        #expect(try await catalog.presetCount(query) == 137)
        #expect(try await catalog.presetCount(query) == 137 && transport.requests.count == 1)
        #expect(RelatedTexts.presetsMenuTitle(count: 137) == "Просмотр (137) пресетов" && RelatedTexts.presetsMenuTitle(count: nil) == "Просмотр (?) пресетов")
        #expect(RelatedTexts.presetsBanner(title: "Море") == "Смотрим все пресеты для Море" && RelatedTexts.authorBanner(author: "Мира") == "Смотрим все обои от Мира")
        #expect(RelatedTexts.authorMenuTitle(author: "Мира", count: 12) == "Просмотреть всё от Мира (12)")
        // The store's version uses the stored filter.
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try makeStore(scratch)
        #expect(try store.presetsQuery(of: "3910000101").childOf == "3910000101")
    }

    @Test func anAuthorsNewestFilesAreTheirPageWithTheDetailsOfItsFiles() async throws {
        let ids = ["3910000201", "3910000202", "3910000203"]
        let page = WorkshopAuthorPage(authorName: "Harbour Lights", profilePath: "id/harbourlights", steamID: nil, page: 1, totalCount: 3,
                                      items: ids.enumerated().map { WorkshopAuthorPage.Item(workshopID: $0.element, title: "Work \($0.offset)", stars: 4) })
        let records = [ids[0]: RoundThree.record(ids[0], title: "Work 0"), ids[1]: RoundThree.record(ids[1], title: "Work 1", tags: ["Scene", "Mature", "Wallpaper"])]
        let transport = WorkshopMemoryTransport { request in
            request.kind == .page ? Data(WorkshopSamplePages.authorPage(page).utf8) : RoundThree.detailsReply(request, records)
        }
        let catalog = testCatalog(transport)
        let files = try await catalog.authorFiles(steamID: Sample.creator, ageGateConfirmed: false)
        // The Mature file, and the file the API gave no details for (its rating is unknown), wait
        // for the age question.
        #expect(files.items.map(\.workshopID) == [ids[0]] && files.hiddenByAge == 2 && files.totalCount == 3 && files.requests == 2)
        #expect(files.authorName == "Harbour Lights" && files.profilePath == "id/harbourlights" && files.sort == .newest && files.sortedCount == nil)
        // The details make the tile exact; a file the API did not answer keeps the page's values.
        #expect(files.items[0].tags.contains("Everyone") && files.items[0].starRating == 4 && files.items[0].hcontentFile != nil && files.items[0].creator == Sample.creator)
        // With the age question answered the Mature file is there; from memory, no request.
        let all = try await catalog.authorFiles(steamID: Sample.creator, ageGateConfirmed: true)
        #expect(all.items.count == 3 && all.requests == 0 && transport.requests.count == 2)
        #expect(all.items[2].title == "Work 2" && all.items[2].tags.isEmpty && all.items[2].authorName == "Harbour Lights")
        #expect(transport.requests[0].url.absoluteString == WorkshopCatalog.authorAddress(steamID: Sample.creator, page: 1))
        await #expect(throws: WorkshopCatalogError.self) { _ = try await catalog.authorFiles(steamID: "123", ageGateConfirmed: false) }
    }

    @Test func otherOrdersAreSortedHereOverTheAuthorsPages() async throws {
        let ids = (0..<35).map { "39100003" + String(format: "%02d", $0) }
        @Sendable func page(_ number: Int) -> WorkshopAuthorPage {
            let slice = number == 1 ? Array(ids.prefix(30)) : Array(ids.dropFirst(30))
            return WorkshopAuthorPage(authorName: "Many", profilePath: "profiles/\(Sample.creator)", steamID: Sample.creator, page: number, totalCount: 35,
                                      items: slice.map { id in WorkshopAuthorPage.Item(workshopID: id, title: "W\(id.suffix(2))", stars: (Int(id.suffix(2)) ?? 0) % 6) })
        }
        var records: [String: WorkshopFileDetails] = [:]
        for (index, id) in ids.enumerated() {
            records[id] = RoundThree.record(id, title: "W\(id.suffix(2))", updated: 1_700_000_000 + Int64((index * 7) % 35) * 100, subscriptions: Int64(index))
        }
        let table = records
        let transport = WorkshopMemoryTransport { request in
            if request.kind == .page {
                let number = request.url.absoluteString.contains("&p=2&") ? 2 : 1
                return Data(WorkshopSamplePages.authorPage(page(number)).utf8)
            }
            return RoundThree.detailsReply(request, table)
        }
        let catalog = testCatalog(transport)
        let top = try await catalog.authorFiles(steamID: Sample.creator, sort: .topRated, ageGateConfirmed: false)
        #expect(top.items.count == 30 && top.totalPages == 2 && top.sortedCount == 35 && !top.sortLimited && top.requests == 3)
        let stars = top.items.map { $0.starRating ?? -1 }
        #expect(stars == stars.sorted(by: >) && stars.first == 5)
        // Among equal stars more subscribers first.
        let fives = top.items.filter { $0.starRating == 5 }.map { $0.subscriptions ?? 0 }
        #expect(fives == fives.sorted(by: >))
        let second = try await catalog.authorFiles(steamID: Sample.creator, sort: .topRated, page: 2, ageGateConfirmed: false)
        #expect(second.items.count == 5 && second.requests == 0 && transport.requests.count == 3)
        let updated = try await catalog.authorFiles(steamID: Sample.creator, sort: .lastUpdated, ageGateConfirmed: false)
        let times = updated.items.map { $0.timeUpdated ?? 0 }
        #expect(times == times.sorted(by: >) && updated.requests == 1)
        #expect(AuthorFilesSort.allCases.map(\.title) == ["Недавно добавленные", "Лидеры рейтинга", "Недавно обновлено"])
    }

    @Test func aCollectionOpensAsAListInItsOwnOrder() async throws {
        let children: [(id: String, nested: Bool)] = [("3910000403", false), ("3910000409", true), ("3910000402", false), ("3910000401", false)]
        var records: [String: WorkshopFileDetails] = [:]
        records["3910000403"] = RoundThree.record("3910000403", title: "Third first")
        records["3910000402"] = RoundThree.record("3910000402", title: "", result: 9)
        records["3910000401"] = RoundThree.record("3910000401", title: "Grown up", tags: ["Video", "Mature", "Wallpaper"])
        var own = RoundThree.record("3910000400", title: "Invented collection")
        own.creatorAppID = 766
        records["3910000400"] = own
        let table = records
        let transport = WorkshopMemoryTransport { request in
            if request.url.path.contains("GetCollectionDetails") {
                return Data(WorkshopSamplePages.collectionDetailsReply(collectionID: "3910000400", children: children).utf8)
            }
            return RoundThree.detailsReply(request, table)
        }
        let catalog = testCatalog(transport)
        let collection = try await catalog.collection(id: "https://steamcommunity.com/sharedfiles/filedetails/?id=3910000400", ageGateConfirmed: false)
        #expect(collection.title == "Invented collection" && collection.childCount == 4 && collection.nestedCollections == ["3910000409"])
        #expect(collection.items.map(\.workshopID) == ["3910000403"] && collection.unavailable == ["3910000402"] && collection.hiddenByAge == 1 && collection.requests == 2)
        #expect(collection.itemIDs == ["3910000403"] && collection.notRead == 0)
        let first = try #require(transport.requests.first)
        #expect(first.kind == .api && first.url.absoluteString == WorkshopCatalog.collectionDetailsAddress())
        #expect(first.form.map { "\($0.name)=\($0.value)" } == ["collectioncount=1", "publishedfileids[0]=3910000400"])
        let all = try await catalog.collection(id: "3910000400", ageGateConfirmed: true)
        #expect(all.items.map(\.workshopID) == ["3910000403", "3910000401"] && all.fromCache && all.requests == 0)
        let limited = try await testCatalog(transport).collection(id: "3910000400", limit: 1, ageGateConfirmed: true)
        #expect(limited.items.map(\.workshopID) == ["3910000403"] && limited.notRead == 2)
        // A collection Steam does not know any more.
        let gone = WorkshopMemoryTransport { _ in Data(WorkshopSamplePages.collectionDetailsReply(collectionID: "3910000400", children: [], result: 9).utf8) }
        await #expect(throws: WorkshopCatalogError.gone("3910000400")) { _ = try await testCatalog(gone).collection(id: "3910000400", ageGateConfirmed: false) }
        let odd = WorkshopMemoryTransport { _ in Data("{\"response\":{}}".utf8) }
        let error = await catalogError { _ = try await testCatalog(odd).collection(id: "3910000400", ageGateConfirmed: false) }
        #expect(error?.code == "format-changed")
    }

    @Test func theBlockListIsLocalAndHidesTheAuthorsFiles() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try makeStore(scratch)
        #expect(try store.blockedAuthors().isEmpty)
        let first = try store.blockAuthor(steamID: Sample.creator, name: " Harbour\u{7}Lights ")
        #expect(first.name == "HarbourLights" && first.steamID == Sample.creator)
        try store.blockAuthor(steamID: Sample.otherCreator, name: "Other")
        try store.blockAuthor(steamID: Sample.creator, name: "Renamed")
        #expect(try store.blockedAuthors().count == 2 && store.isAuthorBlocked(Sample.creator) && store.blockedAuthorIDs() == [Sample.creator, Sample.otherCreator])
        #expect(try store.blockedAuthors().first { $0.steamID == Sample.creator }?.name == "Renamed")
        #expect(libraryError { _ = try store.blockAuthor(steamID: "42", name: "x") }?.kind == "invalid")
        let split = AuthorBlock.partition(Sample.tiles, blocked: [Sample.creator])
        #expect(split.shown.map(\.workshopID) == ["3900000102", "3900000103"] && split.hidden.map(\.workshopID) == ["3900000101"])
        #expect(try store.unblockAuthor(steamID: Sample.creator) && !store.unblockAuthor(steamID: Sample.creator))
        #expect(try store.blockedAuthorIDs() == [Sample.otherCreator])
        #expect(RelatedTexts.blockedStub(count: 3) == "Заблокированных обоев: 3. Нажмите чтобы увидеть их." && RelatedTexts.blockMenuTitle(author: "A") == "Заблок. A")
        // «Загрузить все»: one pending subscription per id, each once.
        let jobs = try store.requestSubscribeAll(workshopIDs: ["3910000501", "3910000502", "3910000501", "bad"])
        #expect(jobs.map(\.workshopID) == ["3910000501", "3910000502"] && jobs.allSatisfy { $0.state == .pendingSubscribe })
    }
}

// MARK: Updates and the subscription check

@Suite struct UpdateTests {
    @Test func theClientsNewerVersionMarksTheItemAndWithoutAutomaticUpdatesWaitsForUpdate() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let steam = FakeSteam(in: scratch)
        let store = try makeStore(scratch, options: steam.storeOptions(free: 500 * ByteCount.gibibyte))
        steam.makeRow()
        let id = "2900000951"
        makeVideoItem(at: steam.workshopFolder(id), title: "First", payloadBytes: 1000)
        steam.writeClientManifest([.init(id: id, manifest: "5000000000000000001")])
        var session = ClientWorkshopSession(store: store, client: steam.client())
        _ = try session.pass(requireStable: false)
        #expect(try store.item(key: id)?.installedManifest == "5000000000000000001")
        #expect(try store.updateMarks(snapshot: steam.client().snapshot()).isEmpty && store.automaticUpdates())

        // The client knows a newer version and has not fetched it yet.
        steam.writeClientManifest([.init(id: id, manifest: "5000000000000000001", latest: "5000000000000000002")])
        var marks = try store.updateMarks(snapshot: steam.client().snapshot())
        #expect(marks.count == 1 && marks[0].state == .update && marks[0].source == .client && marks[0].clientHolds && !marks[0].held)
        #expect(marks[0].latestManifest == "5000000000000000002" && marks[0].text == "Обновление: Steam скачает его сам" && marks[0].key == id)
        // While it fetches.
        write(Data(repeating: 1, count: 64), to: steam.downloadsFolder(id).appendingPathComponent("part.bin"))
        marks = try store.updateMarks(snapshot: steam.client().snapshot())
        #expect(marks.map(\.state) == [.updating] && marks[0].text == "Steam скачивает обновление")
        try FileManager.default.removeItem(at: steam.downloadsFolder(id))

        // The new files are there; «Обновлять автоматически» is off: the copy stays.
        try store.setAutomaticUpdates(false)
        #expect(try !store.automaticUpdates())
        makeVideoItem(at: steam.workshopFolder(id), title: "Second", payloadBytes: 2000)
        steam.writeClientManifest([.init(id: id, manifest: "5000000000000000002")])
        var pass = try session.pass(requireStable: false)
        #expect(pass.events.first { $0.workshopID == id }?.kind == .skipped)
        #expect(try store.item(key: id)?.title == "First" && store.item(key: id)?.installedManifest == "5000000000000000001")
        marks = try store.updateMarks(snapshot: pass.snapshot)
        #expect(marks.count == 1 && marks[0].held && marks[0].state == .update && marks[0].text.contains("«Обновить»"))
        #expect(try store.downloads(activeOnly: true).allSatisfy { $0.workshopID != id || $0.state != .importing })
        // «Обновить» takes it now.
        pass = try session.applyUpdate(workshopID: id)
        #expect(pass.events.first { $0.workshopID == id }?.kind == .replaced)
        #expect(try store.item(key: id)?.title == "Second" && store.item(key: id)?.installedManifest == "5000000000000000002")
        #expect(try store.updateMarks(snapshot: pass.snapshot).isEmpty)
        // With automatic updates on again the next one is taken by the pass itself.
        try store.setAutomaticUpdates(true)
        makeVideoItem(at: steam.workshopFolder(id), title: "Third", payloadBytes: 3000)
        steam.writeClientManifest([.init(id: id, manifest: "5000000000000000003")])
        pass = try session.pass(requireStable: false)
        #expect(try pass.events.first { $0.workshopID == id }?.kind == .replaced && store.item(key: id)?.title == "Third")
    }

    @Test func itemsTheClientDoesNotHoldAreAskedOfTheWorkshop() async throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let steam = FakeSteam(in: scratch)
        let clock = TestClock(Date())
        var options = steam.storeOptions(free: 500 * ByteCount.gibibyte)
        options.now = { clock.now }
        let store = try makeStore(scratch, options: options)
        steam.makeRow()
        steam.writeClientManifest([])
        let ids = ["2900000961", "2900000962", "2900000963", "2900000964", "2900000965"]
        for id in ids {
            var importOptions = ImportOptions()
            importOptions.workshopID = id
            _ = try store.importItem(from: makeWebItem(at: scratch.sub("src/\(id)"), title: "Item \(id.suffix(2))"), options: importOptions)
        }
        let imported = try #require(try store.item(key: ids[0])?.importedAt)
        try store.setInstalledManifest(key: ids[0], "6000000000000000001")
        try store.setInstalledManifest(key: ids[4], "6000000000000000005")
        var records: [String: WorkshopFileDetails] = [:]
        records[ids[0]] = RoundThree.record(ids[0], title: "Item 61", hcontent: "6000000000000000099", updated: imported + 50)
        records[ids[1]] = RoundThree.record(ids[1], title: "", result: 9)
        records[ids[2]] = RoundThree.record(ids[2], title: "Item 63", hcontent: "6000000000000000003", updated: imported - 500)
        records[ids[3]] = RoundThree.record(ids[3], title: "Item 64", hcontent: "6000000000000000004", updated: imported + 500)
        records[ids[4]] = RoundThree.record(ids[4], title: "Item 65", hcontent: "6000000000000000005", updated: imported - 10)
        let table = records
        let transport = WorkshopMemoryTransport { request in RoundThree.detailsReply(request, table) }
        var configuration = WorkshopCatalog.Configuration()
        configuration.now = { clock.now }
        let catalog = WorkshopCatalog(transport: transport, configuration: configuration)
        #expect(try store.updateCheckDue())

        let report = try await store.checkUpdates(client: steam.client(), catalog: catalog)
        #expect(report.present == 5 && report.clientHeld == 0 && report.clientRead && report.askedAPI == 5 && report.requests == 1 && report.failure == nil)
        #expect(report.baselinesSet == [ids[2]] && report.gone == [ids[1]] && report.automatic)
        let byID = Dictionary(uniqueKeysWithValues: report.marks.map { ($0.workshopID, $0) })
        #expect(byID[ids[0]]?.state == .update && byID[ids[0]]?.source == .api && byID[ids[0]]?.clientHolds == false && byID[ids[0]]?.latestManifest == "6000000000000000099")
        #expect(byID[ids[0]]?.text.contains("подпишитесь в Steam") == true)
        #expect(byID[ids[1]]?.state == .gone && byID[ids[1]]?.text == "удалено из Мастерской, копия сохранена")
        #expect(byID[ids[2]] == nil && byID[ids[4]] == nil)
        #expect(byID[ids[3]]?.state == .update && byID[ids[3]]?.installedManifest == nil)
        #expect(report.updateCount == 2)
        // Result 9 keeps the files; the baseline is stored; the details are kept.
        #expect(try store.item(key: ids[1])?.filesPresent == true && store.metadata(workshopID: ids[1])?.result == 9)
        #expect(try store.item(key: ids[2])?.installedManifest == "6000000000000000003")
        #expect(try store.metadata(workshopID: ids[0])?.hcontentFile == "6000000000000000099")
        // One request with the five ids; nothing else.
        #expect(transport.requests.count == 1 && transport.requests[0].form.filter { $0.name.hasPrefix("publishedfileids") }.count == 5)
        #expect(try store.lastUpdateCheck() == Int64(clock.now.timeIntervalSince1970) && !store.updateCheckDue())
        clock.advance(86_400)
        #expect(try store.updateCheckDue())
        // The marks need no request.
        #expect(try store.updateMarks(snapshot: nil).count == 3)
    }

    @Test func aFailureOfTheWorkshopIsReportedAndTheCheckStaysDue() async throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try makeStore(scratch)
        var importOptions = ImportOptions()
        importOptions.workshopID = "2900000971"
        _ = try store.importItem(from: makeWebItem(at: scratch.sub("src/2900000971")), options: importOptions)
        let down = WorkshopMemoryTransport { _ in throw WorkshopCatalogError.unavailable("down") }
        let report = try await store.checkUpdates(client: nil, catalog: WorkshopCatalog(transport: down))
        #expect(report.failure == WorkshopCatalogError.unavailableText && report.requests == 0 && !report.clientRead)
        #expect(try store.lastUpdateCheck() == nil && store.updateCheckDue())
        let offline = try await store.checkUpdates(client: nil, catalog: nil)
        #expect(offline.failure?.contains("Мастерская не спрошена") == true)
        // A library without Workshop items has nothing to ask and the check counts.
        let empty = try makeStore(scratch, name: "empty")
        let none = try await empty.checkUpdates(client: nil, catalog: WorkshopCatalog(transport: down))
        #expect(try none.failure == nil && none.askedAPI == 0 && empty.lastUpdateCheck() != nil)
    }

    @Test func theSubscriptionCheckFollowsTheClientAndDeletesNothing() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let steam = FakeSteam(in: scratch)
        var options = steam.storeOptions(free: 500 * ByteCount.gibibyte)
        options.clientAbsenceSeconds = 0
        let store = try makeStore(scratch, options: options)
        steam.makeRow()
        let here = "2900000981", missing = "2900000982", denied = "2900000983"
        makeWebItem(at: steam.workshopFolder(here), title: "Here")
        steam.writeClientManifest([.init(id: here), .init(id: missing, installed: false), .init(id: denied, installed: false)])
        steam.writeWorkshopLog(["\(FakeSteam.stamp(-30)) [AppID 431960] skipping item \(denied) because item entry result = Access Denied (15)"])
        var session = ClientWorkshopSession(store: store, client: steam.client())
        var report = try session.checkSubscriptions()
        #expect(report.problem == nil && report.manifestRead && report.rowInstalled && report.listed == 3)
        #expect(report.added == [here, missing, denied] && Set(report.queued) == [here, missing, denied])
        #expect(report.noAccess == [denied] && Set(report.missing) == [here, missing] && report.left.isEmpty)
        // The second look imports what was stable.
        session = ClientWorkshopSession(store: store, client: steam.client(later: 150))
        _ = try session.checkSubscriptions()
        report = try session.checkSubscriptions()
        #expect(try store.item(key: here)?.filesPresent == true && report.missing == [missing])

        // He unsubscribed in Steam: marked, the copy stays, nothing is deleted.
        steam.writeClientManifest([.init(id: missing, installed: false), .init(id: denied, installed: false)])
        report = try session.checkSubscriptions()
        #expect(report.left == [here] && report.unsubscribedWithCopy == [here] && report.counts.unsubscribed == 1)
        #expect(try store.item(key: here)?.filesPresent == true && store.subscription(workshopID: here)?.statusText == "отписано в Steam")

        // Without the client's list the check says so and changes nothing.
        try FileManager.default.removeItem(at: steam.root.appendingPathComponent("steamapps/workshop/appworkshop_431960.acf"))
        report = try session.checkSubscriptions()
        #expect(!report.manifestRead && report.problem?.contains("не прочитан") == true && report.left.isEmpty)
        #expect(try store.subscription(workshopID: missing)?.state == .subscribed)
    }
}

// MARK: Profiles, hot keys, application rules

@Suite struct ProfileTests {
    func storeWithItems(_ scratch: Scratch) throws -> (LibraryStore, [String]) {
        let store = try makeStore(scratch)
        var keys: [String] = []
        for (index, name) in ["one", "two", "three"].enumerated() {
            var options = ImportOptions()
            options.workshopID = "290000099\(index)"
            keys.append(try store.importItem(from: makeWebItem(at: scratch.sub("src/\(name)"), title: name), options: options).key)
        }
        return (store, keys)
    }

    @Test func aProfileKeepsTheLayoutAndWhatEachDisplayShows() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let (store, keys) = try storeWithItems(scratch)
        let first = "37d8832a-2d66-02ca-b9f7-8f30a301b230"
        let second = "id:2"
        try store.savePlaylist(.display(second), settings: PlaylistSettings(order: .sequence, mode: .timer, intervalSeconds: 600), keys: [keys[0], keys[1], keys[0]])
        let entries = try store.entries(of: .display(second))
        _ = try store.savePreset(itemKey: keys[1], name: "Тихо", properties: [:], volume: nil, options: PlaybackOptions())
        try store.setEntryPreset(in: .display(second), entryID: entries[1].entryID, presetName: "Тихо")
        let fromStrip = try #require(try store.profileDisplay(fromDisplayPlaylist: second))
        #expect(fromStrip.playlist?.entries.map(\.itemKey) == [keys[0], keys[1], keys[0]] && fromStrip.playlist?.entries[1].presetName == "Тихо")
        #expect(try store.profileDisplay(fromDisplayPlaylist: "id:9") == nil)

        let saved = try store.saveProfile(name: "Работа", layout: .separate, displays: [
            WallpaperProfile.Display(display: first, wallpaper: keys[2], presetName: "Ярко"), fromStrip,
        ])
        #expect(!saved.replaced && saved.profile.displays.map(\.display) == ["37D8832A-2D66-02CA-B9F7-8F30A301B230", "id:2"])
        // The same name in other letters overwrites it.
        let again = try store.saveProfile(name: "РАБОТА", layout: .separate, displays: [WallpaperProfile.Display(display: first, wallpaper: keys[2])])
        #expect(try again.replaced && again.profile.id == saved.profile.id && again.profile.name == "РАБОТА" && store.profiles().count == 1)
        try store.saveProfile(name: "Работа", layout: .separate, displays: saved.profile.displays)

        // Wrong ones are refused.
        #expect(libraryError { try store.saveProfile(name: "x", layout: .separate, displays: [WallpaperProfile.Display(display: "id:1", wallpaper: "missing")]) }?.kind == "notFound")
        #expect(libraryError { try store.saveProfile(name: "x", layout: .separate, displays: [WallpaperProfile.Display(display: "id:1", wallpaper: keys[0], playlist: fromStrip.playlist)]) }?.kind == "invalid")
        #expect(libraryError { try store.saveProfile(name: "x", layout: .clone, displays: [WallpaperProfile.Display(display: "all", wallpaper: keys[0]), fromStrip]) }?.kind == "invalid")
        #expect(libraryError { try store.saveProfile(name: "x", layout: .separate, displays: [fromStrip, fromStrip]) }?.kind == "invalid")
        #expect(libraryError { try store.saveProfile(name: " ", layout: .separate, displays: []) }?.kind == "invalid")
        try store.saveProfile(name: "Всё", layout: .span, displays: [WallpaperProfile.Display(display: "all", wallpaper: keys[1])])
        #expect(try store.profiles().map(\.name) == ["Всё", "Работа"])

        // Loading makes the display's playlist the profile's again.
        try store.clearPlaylist(.display(second))
        try store.remove(key: keys[1], forget: true)
        let load = try store.loadProfile(name: "работа")
        #expect(load.profile.layout == .separate && load.missingKeys == [keys[1]])
        #expect(load.strips.count == 1 && load.strips[0].entries.map(\.itemKey) == [keys[0], keys[0]] && load.strips[0].playlist?.settings.intervalSeconds == 600)
        #expect(try store.strip(display: second).entries.map(\.itemKey) == [keys[0], keys[0]])
        #expect(libraryError { _ = try store.loadProfile(name: "nothing") }?.kind == "notFound")

        // A hot key and a rule follow the profile's name, and go with it.
        try store.setHotkey(Hotkey(action: .profile, keyCode: 18, modifiers: [.control, .option], value: "Работа"))
        try store.addAppRule(AppRule(app: "com.example.game", name: "Game", condition: .fullscreen, action: .loadprofile, target: "Работа"))
        try store.renameProfile(from: "Работа", to: "Офис")
        #expect(try store.hotkeys().first?.value == "Офис" && store.appRules().first?.target == "Офис")
        #expect(libraryError { try store.renameProfile(from: "Офис", to: "всё") }?.kind == "invalid")
        try store.deleteProfile(name: "офис")
        #expect(try store.hotkeys().isEmpty && store.appRules().isEmpty && store.profiles().map(\.name) == ["Всё"])
    }

    @Test func hotKeysAreWallpaperEnginesWithMacKeyCodes() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try makeStore(scratch)
        try store.setHotkey(Hotkey(action: .pause, keyCode: 35, modifiers: [.shift, .control, .shift]))
        var list = try store.hotkeys()
        #expect(list.count == 1 && list[0].modifiers == [.control, .shift] && list[0].carbonModifiers == (1 << 12 | 1 << 9) && list[0].combination == "⌃⇧#35")
        // The same keys for another action take them away from the first.
        var change = try store.setHotkey(Hotkey(action: .mute, keyCode: 35, modifiers: [.control, .shift]))
        #expect(change.displaced.map(\.action) == [.pause] && change.replaced == nil && change.hotkeys.map(\.action) == [.mute])
        // A new key for the same target replaces the old one.
        change = try store.setHotkey(Hotkey(action: .mute, keyCode: 46, modifiers: [.command, .option]))
        #expect(try change.replaced?.keyCode == 35 && change.displaced.isEmpty && store.hotkeys().count == 1)
        // A function key alone is allowed; a letter alone is not; values where they belong.
        try store.setHotkey(Hotkey(action: .screensaver, keyCode: 96, modifiers: []))
        #expect(libraryError { try store.setHotkey(Hotkey(action: .pause, keyCode: 35, modifiers: [])) }?.kind == "invalid")
        #expect(libraryError { try store.setHotkey(Hotkey(action: .wallpaper, keyCode: 1, modifiers: [.control])) }?.kind == "invalid")
        #expect(libraryError { try store.setHotkey(Hotkey(action: .pause, keyCode: 1, modifiers: [.control], value: "x")) }?.kind == "invalid")
        #expect(libraryError { try store.setHotkey(Hotkey(action: .pause, keyCode: 300, modifiers: [.control])) }?.kind == "invalid")
        #expect(libraryError { try store.setHotkey(Hotkey(action: .wallpaper, keyCode: 2, modifiers: [.control], value: "k", location: "bad display!")) }?.kind == "invalid")
        // Wallpaper and playlist keys per display.
        try store.setHotkey(Hotkey(action: .wallpaper, keyCode: 2, modifiers: [.control], value: "2900000990", location: "37d8832a-2d66-02ca-b9f7-8f30a301b230", title: "One"))
        try store.setHotkey(Hotkey(action: .wallpaper, keyCode: 3, modifiers: [.control], value: "2900000990", location: "id:2"))
        list = try store.hotkeys()
        #expect(list.count == 4 && list.contains { $0.location == "37D8832A-2D66-02CA-B9F7-8F30A301B230" })
        #expect(try store.hotkey(action: .wallpaper, value: "2900000990", location: "id:2")?.keyCode == 3)
        #expect(try store.removeHotkey(action: .wallpaper, value: "2900000990", location: "id:2") == 1 && store.removeHotkey(action: .stop) == 0)
        // The whole list at once is checked as a whole.
        #expect(libraryError { try store.setHotkeys([Hotkey(action: .pause, keyCode: 1, modifiers: [.control]), Hotkey(action: .stop, keyCode: 1, modifiers: [.control])]) }?.kind == "invalid")
        // A saved playlist's key follows its name and goes with it.
        try store.createPlaylist(name: "Вечер")
        try store.setHotkey(Hotkey(action: .playlist, keyCode: 4, modifiers: [.option], value: "Вечер", location: "id:2"))
        try store.renamePlaylist(from: "Вечер", to: "Ночь")
        #expect(try store.hotkey(action: .playlist, value: "ночь", location: "id:2") != nil)
        try store.deletePlaylist(name: "Ночь")
        #expect(try store.hotkeys().allSatisfy { $0.action != .playlist })
        // The JSON is a list of objects with Wallpaper Engine's action words.
        let text = try #require(try store.locked { try store.meta("hotkeys") })
        let objects = try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [[String: Any]])
        #expect(objects.contains { $0["action"] as? String == "screensaver" && $0["keyCode"] as? Int == 96 })
        #expect(HotkeyList.groups.flatMap(\.actions).count == Hotkey.Action.allCases.count)
    }

    @Test func applicationRulesAreCheckedAndTheFirstIsTheNewest() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let (store, keys) = try storeWithItems(scratch)
        try store.addAppRule(AppRule(app: "com.example.game", name: "Game"))
        try store.addAppRule(AppRule(app: "com.example.player", name: "Player", condition: .playingaudio, action: .mute))
        #expect(try store.appRules().map(\.name) == ["Player", "Game"] && store.appRules()[1].condition == .running && store.appRules()[1].action == .pause)
        #expect(libraryError { try store.addAppRule(AppRule(app: "com.example.x", name: "X", condition: .running, action: .run)) }?.kind == "invalid")
        #expect(libraryError { try store.addAppRule(AppRule(app: "com.example.x", name: "X", condition: .playingaudio, action: .stop)) }?.kind == "invalid")
        #expect(libraryError { try store.addAppRule(AppRule(app: "com.example.x", name: "X", condition: .focused, action: .loadplaylist)) }?.kind == "invalid")
        #expect(libraryError { try store.addAppRule(AppRule(app: "com.example.x", name: "X", condition: .focused, action: .loadplaylist, target: "none")) }?.kind == "notFound")
        #expect(libraryError { try store.addAppRule(AppRule(app: "not a bundle", name: "X")) }?.kind == "invalid")
        #expect(libraryError { try store.addAppRule(AppRule(app: "com.example.x", name: "X", action: .pause, target: "x")) }?.kind == "invalid")
        try store.addAppRule(AppRule(app: "com.example.editor", name: "Editor", condition: .covered, action: .loadwallpaper, target: keys[0]))
        try store.createPlaylist(name: "Тихо")
        try store.addAppRule(AppRule(app: "com.example.call", name: "Call", condition: .focused, action: .loadplaylist, target: "Тихо"))
        #expect(try store.appRules().map(\.name) == ["Call", "Editor", "Player", "Game"])
        #expect(try store.moveAppRule(from: 3, to: 0).map(\.name) == ["Game", "Call", "Editor", "Player"])
        #expect(try store.replaceAppRule(at: 0, with: AppRule(app: "com.example.game", name: "Game", condition: .fullscreen, action: .pauseall))[0].action == .pauseall)
        #expect(try store.removeAppRule(at: 3).map(\.name) == ["Game", "Call", "Editor"])
        #expect(libraryError { _ = try store.removeAppRule(at: 9) }?.kind == "notFound")
        // A playlist that goes takes its rule.
        try store.deletePlaylist(name: "Тихо")
        #expect(try store.appRules().map(\.name) == ["Game", "Editor"])
        #expect(AppRule.Condition.running.title == "Запущено" && AppRule.Action.stop.title == "Остановить (освободить память)")
        #expect(AppRule.activeBanner(name: "Game") == "Правило для приложения Game сейчас активно и перекрывает ваши настройки обоев.")
        // The JSON is the agent's shape.
        let text = try #require(try store.locked { try store.meta("apprules") })
        let objects = try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [[String: Any]])
        #expect(Set(objects[1].keys) == ["app", "name", "condition", "action", "target"] && objects[1]["target"] as? String == keys[0])
    }
}

// MARK: The commands

@Suite struct RoundThreeCommandTests {
    @Test func exploreRelatedUpdatesAndProfilesFromTheCommandLine() async throws {
        var harness = Harness()
        defer { harness.scratch.remove() }
        let rowsQuery = try #require(ExploreRows.rows(state: ExploreState(), genres: [], now: Date().addingTimeInterval(120)).first?.query)
        let presetsQuery = try WorkshopQuery.presets(of: "3910000101", filter: .defaults, ageGateConfirmed: false)
        let pages = [rowsQuery.address(): WorkshopSamplePages.browsePage(query: rowsQuery, items: RoundThree.tiles(), totalCount: 30),
                     presetsQuery.address(): WorkshopSamplePages.browsePage(query: presetsQuery, items: [], totalCount: 41)]
        harness.environment.workshopTransport = pagesTransport(pages) { request in RoundThree.detailsReply(request, [:]) }

        let rows = try #require(try await harness.json("explore") as? [[String: Any]])
        #expect(rows.count == 6 + 24 && rows.first?["id"] as? String == "recent-approved")
        #expect((await harness.run("related", "block", RoundThree.blocked, "--name", "Nobody")).exitCode == 0)
        let fetched = dictionary(try await harness.json("explore", "fetch", "recent-approved"))
        #expect(array(fetched["items"]).count == 20 && fetched["hiddenByBlock"] as? Int == 3)
        #expect((await harness.run("explore", "fetch", "nothing")).exitCode == LibraryCLI.exitNotFound)
        let added = dictionary(try await harness.json("explore", "add", "keyword", "ocean", "--sort", "most_recent"))
        #expect(added["id"] as? String == "custom:1" && added["sort"] as? String == "most_recent")
        #expect((await harness.run("explore", "add", "author", "123")).exitCode == LibraryCLI.exitFailure)
        let state = dictionary(try await harness.json("explore", "follow", "custom:1", "on"))
        #expect(state["favorites"] as? [String] == ["custom:1"])
        #expect((await harness.run("explore", "rate", "custom:1", "like")).exitCode == 0)
        #expect((await harness.run("explore", "remove", "custom:1")).exitCode == 0)
        #expect(dictionary(try await harness.json("explore", "state"))["custom"] as? [Any] != nil)

        let count = dictionary(try await harness.json("related", "presets", "3910000101", "--count"))
        #expect(count["count"] as? Int == 41 && count["title"] as? String == "Просмотр (41) пресетов")
        #expect(array(try await harness.json("related", "blocked")).count == 1)
        #expect((await harness.run("related", "unblock", RoundThree.blocked)).exitCode == 0)
        #expect((await harness.run("related", "unblock", RoundThree.blocked)).exitCode == LibraryCLI.exitNotFound)

        // updates: an item without a manifest, the Workshop answers with the same version.
        let source = makeWebItem(at: harness.scratch.sub("src/2900000999"), title: "Mine")
        #expect((await harness.run("import", source.path, "--workshop-id", "2900000999")).exitCode == 0)
        #expect(array(try await harness.json("updates")).isEmpty)
        let report = dictionary(try await harness.json("updates", "check"))
        #expect(report["askedAPI"] as? Int == 1 && report["requests"] as? Int == 1 && report["failure"] == nil)
        #expect(dictionary(try await harness.json("updates", "auto", "off"))["automatic"] as? Bool == false)
        #expect((await harness.run("updates", "auto", "maybe")).exitCode == LibraryCLI.exitUsage)
        let offline = await harness.run("updates", "check", "--no-api")
        #expect(offline.exitCode == LibraryCLI.exitNetwork && offline.output.contains("Мастерская не спрошена"))

        // profiles, hot keys, rules, the wizard
        let saved = dictionary(try await harness.json("profiles", "save", "Work", "--wallpaper", "id:1=2900000999@Тихо"))
        #expect(saved["name"] as? String == "Work" && array(saved["displays"]).first?["presetName"] as? String == "Тихо")
        #expect(array(try await harness.json("profiles")).count == 1)
        let load = dictionary(try await harness.json("profiles", "load", "work"))
        #expect(dictionary(load["profile"])["layout"] as? String == "separate")
        let keys = array(try await harness.json("profiles", "hotkeys", "set", "--action", "profile", "--key", "18", "--mod", "control", "--value", "Work"))
        #expect(keys.count == 1 && keys[0]["modifiers"] as? [String] == ["control"])
        let rules = array(try await harness.json("profiles", "apprules", "add", "--app", "com.example.game", "--condition", "fullscreen", "--action", "loadprofile", "--target", "Work"))
        #expect(rules.count == 1 && rules[0]["target"] as? String == "Work")
        #expect((await harness.run("profiles", "rename", "Work", "Play")).exitCode == 0)
        #expect(array(try await harness.json("profiles", "apprules")).first?["target"] as? String == "Play")
        #expect((await harness.run("profiles", "delete", "Play")).exitCode == 0)
        #expect(array(try await harness.json("profiles", "hotkeys")).isEmpty)
        #expect(dictionary(try await harness.json("profiles", "wizard"))["shown"] as? Bool == false)
        #expect(dictionary(try await harness.json("profiles", "wizard", "set", "on"))["shown"] as? Bool == true)

        // subscriptions check without a client list
        let check = await harness.run("subscriptions", "check")
        #expect(check.exitCode == LibraryCLI.exitPartial && check.output.contains("не прочитан"))
    }
}
