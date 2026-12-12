import Foundation
import Testing
@testable import LibraryKit

// The Workshop catalogue (increment 11, round 1). Every page below is written by hand in the
// shapes of Steam's public pages; every id, name, title and address in them is invented. No
// request leaves the process: the catalogue talks to `WorkshopMemoryTransport`.

/// Invented values for the pages of these tests.
enum Sample {
    // Public Steam ids lie above 76561197960265728; these are invented.
    static let creator = "76561198000000011"
    static let otherCreator = "76561198000000022"
    static let thirdCreator = "76561198000000033"

    static func preview(_ number: Int) -> String {
        "https://images.steamusercontent.com/ugc/90000000000000000\(number)/ABCDEF0123456789ABCDEF0123456789ABCDEF0\(number)/"
    }

    static func tile(_ id: String, _ title: String, tags: [String] = ["Scene", "Everyone", "Approved", "Nature", "1920 x 1080", "Wallpaper"],
                     creator: String = Sample.creator, author: String? = "Harbour Lights", size: Int64 = 6_412_300, stars: Double = 5) -> WorkshopBrowseItem {
        var item = WorkshopBrowseItem(workshopID: id, title: title)
        item.shortDescription = "A short text about \(title)."
        item.creator = creator
        item.authorName = author
        item.previewURL = preview(Int(id.suffix(1)) ?? 0)
        item.timeCreated = 1_626_280_003
        item.timeUpdated = 1_626_366_403
        item.fileSize = size
        item.tags = tags
        item.subscriptions = 48_210
        item.favorited = 1_934
        item.views = 7_316
        item.numComments = 17
        item.hcontentFile = "42000000000000000\(id.suffix(2))"
        item.starRating = stars
        item.totalVotes = stars < 0 ? 3 : 1288
        item.numChildren = 12
        return item
    }

    static let tiles: [WorkshopBrowseItem] = [
        tile("3900000101", "Quiet Harbour"),
        tile("3900000102", "Paper Lanterns <b>& Rain</b>", tags: ["Video", "Everyone", "Relaxing", "3840 x 2160", "Wallpaper"], creator: otherCreator, author: "Mossy \"Fern\" Co", stars: -1),
        tile("3900000103", "Старый маяк", tags: ["Web", "Everyone", "Abstract", "Preset"], creator: thirdCreator, author: nil, size: 2_718_944, stars: 3),
    ]

    static func itemPage(_ id: String = "3900000101", title: String = "Quiet Harbour") -> WorkshopItemPage {
        WorkshopItemPage(
            workshopID: id, title: title, descriptionText: "Low tide at dusk.\nThe lamps can be switched off.",
            previews: [preview(1), preview(2), preview(3)], requiredItems: [],
            tagGroups: [.init(name: "Miscellaneous", tags: ["Approved", "Customizable"]), .init(name: "Type", tags: ["Scene"]), .init(name: "Age Rating", tags: ["Everyone"]),
                        .init(name: "Genre", tags: ["Nature"]), .init(name: "Resolution", tags: ["3840 x 2160"]), .init(name: "Category", tags: ["Wallpaper"])],
            author: .init(name: "Harbour Lights", steamID: creator, profilePath: "id/harbourlights"),
            fileSize: 6_412_300, timeCreated: 1_626_280_003, timeUpdated: 1_794_267_678, visitors: 7_316, subscribers: 48_210, favorites: 1_934,
            ratingStars: 5, ratingCount: 1288, commentCount: 17, dependantCount: 12, collectionCount: 1204)
    }

    static func presetPage(_ id: String = "3900000103") -> WorkshopItemPage {
        WorkshopItemPage(
            workshopID: id, title: "Старый маяк", descriptionText: "", previews: [preview(4)],
            requiredItems: [WorkshopRequiredItem(workshopID: "3900000900", title: "Lighthouse base")],
            tagGroups: [.init(name: "Type", tags: ["Web"]), .init(name: "Age Rating", tags: ["Everyone"]), .init(name: "Category", tags: ["Preset"])],
            author: .init(name: "Mossy Fern", steamID: otherCreator, profilePath: "profiles/\(otherCreator)"),
            fileSize: 2_718_944, timeCreated: 1_794_267_678, timeUpdated: nil, visitors: 1, subscribers: 1, favorites: 0,
            ratingStars: nil, ratingCount: nil, commentCount: nil, dependantCount: nil, collectionCount: nil)
    }

    /// 2026-12-02 10:00 UTC.
    static let now = Date(timeIntervalSince1970: 1_796_205_600)

    static func authorPage() -> WorkshopAuthorPage {
        WorkshopAuthorPage(authorName: "Harbour Lights", profilePath: "id/harbourlights", steamID: nil, page: 1, totalCount: 87, items: [
            .init(workshopID: "3900000201", title: "Night Ferry", previewURL: preview(5), stars: nil, shortDescription: "Three palettes. A slower tide..."),
            .init(workshopID: "3900000202", title: "Loose Ends & More", previewURL: preview(6), stars: 4, shortDescription: "Mostly \"sketches\"."),
        ], fetchedAt: 0)
    }
}

final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var moment: Date

    init(_ start: Date = Sample.now) {
        moment = start
    }

    var now: Date { lock.withLock { moment } }

    func advance(_ seconds: Double) {
        lock.withLock { moment = moment.addingTimeInterval(seconds) }
    }
}

func catalogError(_ body: () async throws -> Void) async -> WorkshopCatalogError? {
    do {
        try await body()
        return nil
    } catch let error as WorkshopCatalogError {
        return error
    } catch {
        return nil
    }
}

func catalogErrorNow(_ body: () throws -> Void) -> WorkshopCatalogError? {
    do {
        try body()
        return nil
    } catch let error as WorkshopCatalogError {
        return error
    } catch {
        return nil
    }
}

// MARK: The maps

@Suite struct WorkshopSortTests {
    @Test func everySortGoesToTheContractsBrowseSortAndDays() {
        let expected: [(WorkshopSort, String, Int?)] = [
            (.topRated, "toprated", nil), (.trendYear, "trend", 365), (.trendMonth, "trend", 30), (.trendWeek, "trend", 7), (.trendToday, "trend", 1),
            (.mostRecent, "mostrecent", nil), (.subscriptions, "totaluniquesubscribers", nil), (.lastUpdated, "lastupdated", nil),
        ]
        #expect(expected.count == WorkshopSort.allCases.count)
        for (sort, browseSort, days) in expected {
            #expect(sort.browseSort == browseSort, "\(sort.rawValue)")
            #expect(sort.days == days, "\(sort.rawValue)")
        }
        // The names are Wallpaper Engine's own, so a state carried over from Windows reads the same.
        #expect(WorkshopSort.allCases.map(\.rawValue) == ["top_rated", "trend_year", "trend_month", "trend_week", "trend_today", "most_recent", "subscriptions", "last_updated"])
    }

    @Test func theMenuShowsTheAccountSortsDisabled() {
        let disabled = WorkshopSort.menu.filter { $0.sort == nil }.map(\.name)
        #expect(disabled == ["most_up_votes", "my_favorites", "voted_up", "friends_favorites", "friends_created", "followers_created"])
        #expect(WorkshopSort.menu.filter { $0.sort != nil }.count == WorkshopSort.allCases.count)
        #expect(WorkshopSort.menu.first { $0.name == "last_updated" }?.title == "Недавно обновлено")
        #expect(WorkshopSort.steamOnlyText == "только в Steam")
    }
}

@Suite struct WorkshopAddressTests {
    /// 1.1.1 touch-up: every query for wallpapers leaves the portrait resolutions out.
    static let portrait = WorkshopFilterDefaults.portraitResolutions.map { "&excludedtags%5B%5D=" + $0.replacingOccurrences(of: " ", with: "%20") }.joined()

    @Test func noQueryForWallpapersAsksForPortraitOnes() {
        #expect(WorkshopFilterDefaults.portraitResolutions == ["Portrait Standard Definition", "Portrait 720 x 1280", "Portrait 1080 x 1920",
                                                               "Portrait 1440 x 2560", "Portrait 2160 x 3840"])
        #expect(WorkshopQuery(sort: .topRated).address().contains(Self.portrait))
        #expect(!WorkshopQuery(sort: .topRated, section: .collections).address().contains("Portrait"))
        #expect(WorkshopQuery(childOf: "3900000101").address().contains(Self.portrait + "&childpublishedfileid=3900000101"))
        // A tag the query excludes already is not named twice.
        let twice = WorkshopQuery(sort: .topRated, excludedTags: ["Portrait 720 x 1280"]).address()
        #expect(twice.components(separatedBy: "Portrait%20720%20x%201280").count == 2)
    }

    @Test func theAddressIsTheContractsWithEveryValueEncoded() {
        let query = WorkshopQuery(sort: .trendMonth, page: 3, searchText: "paper boat", requiredTags: ["Approved", "Audio responsive"], excludedTags: ["Application", "Asset", "1920 x 1080"])
        #expect(query.address() == "https://steamcommunity.com/workshop/browse/?appid=431960&section=readytouseitems&browsesort=trend&days=30&p=3"
            + "&searchtext=paper%20boat&requiredtags%5B%5D=Approved&requiredtags%5B%5D=Audio%20responsive"
            + "&excludedtags%5B%5D=Application&excludedtags%5B%5D=Asset&excludedtags%5B%5D=1920%20x%201080" + WorkshopAddressTests.portrait + "&l=english")
        // A sort without days names none; no text names no searchtext. Application and Asset are
        // excluded in every query for wallpapers, also one that names no tag.
        #expect(WorkshopQuery(sort: .topRated).address() == "https://steamcommunity.com/workshop/browse/?appid=431960&section=readytouseitems&browsesort=toprated&p=1"
            + "&excludedtags%5B%5D=Application&excludedtags%5B%5D=Asset" + WorkshopAddressTests.portrait + "&l=english")
        #expect(WorkshopQuery(sort: .subscriptions, page: 7).address().contains("browsesort=totaluniquesubscribers&p=7&excludedtags%5B%5D=Application&excludedtags%5B%5D=Asset" + WorkshopAddressTests.portrait + "&l=english"))
        #expect(WorkshopQuery(sort: .topRated, section: .collections).address() == "https://steamcommunity.com/workshop/browse/?appid=431960&section=collections&browsesort=toprated&p=1&l=english")
    }

    @Test func thePageStaysInsideOneToAThousandAndTagsAreNamedOnce() {
        #expect(WorkshopQuery(page: 0).normalized.page == 1)
        #expect(WorkshopQuery(page: -4).address().contains("&p=1&"))
        #expect(WorkshopQuery(page: 1001).normalized.page == 1000)
        #expect(WorkshopQuery(page: 1001).address().contains("&p=1000&"))
        let query = WorkshopQuery(requiredTags: ["Approved", " Approved ", ""], excludedTags: ["Anime", "Anime", "MMD"]).normalized
        #expect(query.requiredTags == ["Approved"])
        // Application and Asset are excluded whoever builds the query, first and once.
        #expect(query.excludedTags == ["Application", "Asset", "Anime", "MMD"])
    }

    @Test func theSearchTextIsTrimmedCutAtFortyAndQuotedForAnExactPhrase() {
        #expect(WorkshopQuery.searchText("  meadow \n") == "meadow")
        #expect(WorkshopQuery.searchText(String(repeating: "a", count: 60)).count == 40)
        #expect(WorkshopQuery.searchText("paper boat", exactPhrase: true) == "\"paper boat\"")
        // One word needs no quotes; quotes he typed are not doubled.
        #expect(WorkshopQuery.searchText("meadow", exactPhrase: true) == "meadow")
        #expect(WorkshopQuery.searchText("\"paper boat\"", exactPhrase: true) == "\"paper boat\"")
        #expect(WorkshopQuery(searchText: "\"paper boat\" & more").address().contains("searchtext=%22paper%20boat%22%20%26%20more"))
        #expect(WorkshopQuery(searchText: "маяк").address().contains("searchtext=%D0%BC%D0%B0%D1%8F%D0%BA"))
    }

    @Test func presetsOfAWallpaperCollectionsAndADateRangeHaveTheirParameters() {
        let presets = WorkshopQuery(sort: .subscriptions, childOf: "0003900000101")
        #expect(presets.address().contains("&childpublishedfileid=3900000101&l=english"))
        #expect(WorkshopQuery(childOf: "not an id").address().contains("childpublishedfileid") == false)
        #expect(WorkshopQuery(section: .collections).address().contains("section=collections"))
        let range = WorkshopQuery(sort: .topRated, createdFrom: 1_767_225_600, createdUntil: 1_798_761_600)
        #expect(range.address().hasSuffix("&p=1&excludedtags%5B%5D=Application&excludedtags%5B%5D=Asset" + WorkshopAddressTests.portrait + "&created_date_range_filter_start=1767225600&created_date_range_filter_end=1798761600&l=english"))
    }

    @Test func theOtherAddressesOfTheCatalogue() {
        #expect(WorkshopCatalog.itemAddress(id: "3900000101") == "https://steamcommunity.com/sharedfiles/filedetails/?id=3900000101&l=english")
        #expect(WorkshopCatalog.authorAddress(steamID: Sample.creator, page: 2)
            == "https://steamcommunity.com/profiles/76561198000000011/myworkshopfiles/?appid=431960&numperpage=30&p=2&l=english")
        #expect(WorkshopCatalog.detailsAddress() == "https://api.steampowered.com/ISteamRemoteStorage/GetPublishedFileDetails/v1/")
        // The thumbnail of the contract: 200 by 200, letterboxed on black.
        #expect(WorkshopCatalog.thumbnailAddress(Sample.preview(1)) == Sample.preview(1) + "?imw=200&imh=200&ima=fit&impolicy=Letterbox&imcolor=%23000000&letterbox=true")
        #expect(WorkshopCatalog.thumbnailAddress(Sample.preview(1) + "?imw=5000") == WorkshopCatalog.thumbnailAddress(Sample.preview(1)))
    }
}

@Suite struct WorkshopFilterTests {
    @Test func aFreshInstallationShowsOnlyEveryoneWithoutUnspecified() {
        let filter = WorkshopFilter.defaults
        #expect(filter.sort == .trendYear && filter.sortName == "trend_year")
        #expect(filter.requiredTags().isEmpty)
        // Application and Asset always; then the unchecked boxes: Questionable, Mature, Unspecified.
        #expect(filter.excludedTags(ageGateConfirmed: false) == ["Application", "Asset", "Questionable", "Mature", "Unspecified"])
        #expect(filter.excludedTags(ageGateConfirmed: true) == ["Application", "Asset", "Questionable", "Mature", "Unspecified"])
        #expect(!filter.isFiltered)
        #expect(filter.isOn("Everyone", in: .rating) && !filter.isOn("Mature", in: .rating) && !filter.isOn("Unspecified", in: .genre))
        #expect(WorkshopFilter.Group.genre.knownTags.count == 25 && WorkshopFilter.Group.resolution.knownTags.count == 25)
        let query = filter.query(ageGateConfirmed: false)
        #expect(query.address() == "https://steamcommunity.com/workshop/browse/?appid=431960&section=readytouseitems&browsesort=trend&days=365&p=1"
            + "&excludedtags%5B%5D=Application&excludedtags%5B%5D=Asset&excludedtags%5B%5D=Questionable&excludedtags%5B%5D=Mature&excludedtags%5B%5D=Unspecified" + WorkshopAddressTests.portrait + "&l=english")
    }

    @Test func anUncheckedBoxOfEveryGroupIsAnExcludedTag() {
        var filter = WorkshopFilter.defaults
        filter.set("Video", in: .type, on: false)              // Тип
        filter.set("Preset", in: .category, on: false)         // Обои / Пресет
        filter.set("Anime", in: .genre, on: false)             // Метки
        filter.set("Dual 3840 x 1080", in: .resolution, on: false)   // Разрешение
        #expect(filter.excludedTags(ageGateConfirmed: true) == ["Application", "Asset", "Video", "Preset", "Questionable", "Mature", "Anime", "Unspecified", "Dual 3840 x 1080"])
        #expect(filter.isFiltered)
        // The box Application decides nothing: checked or not, it is excluded once.
        filter.set("Application", in: .type, on: true)
        #expect(filter.excludedTags(ageGateConfirmed: true).filter { $0 == "Application" }.count == 1)
        filter.resetBoxes()
        #expect(!filter.isFiltered)
    }

    @Test func showOnlyBoxesAreRequiredTags() {
        var filter = WorkshopFilter.defaults
        filter.set("Approved", in: .utility, on: true)
        #expect(filter.requiredTags() == ["Approved"])
        filter.set("Customizable", in: .utility, on: true)
        filter.set("Audio responsive", in: .utility, on: true)
        #expect(filter.requiredTags() == ["Approved", "Audio responsive", "Customizable"])
        filter.set("Approved", in: .utility, on: false)
        #expect(filter.requiredTags() == ["Audio responsive", "Customizable"])
        // An unchecked box of «Показать только» excludes nothing.
        #expect(!filter.excludedTags(ageGateConfirmed: true).contains("Approved"))
        #expect(filter.isFiltered)
    }

    @Test func aGroupWithEveryBoxOffAddsNothing() {
        var filter = WorkshopFilter.defaults
        filter.setAll(in: .genre, on: false)
        filter.setAll(in: .resolution, on: false)
        filter.setAll(in: .type, on: false)
        filter.setAll(in: .category, on: false)
        #expect(filter.excludedTags(ageGateConfirmed: true) == ["Application", "Asset", "Questionable", "Mature"])
        // One box back on: the others of its group are excluded again.
        filter.set("Nature", in: .genre, on: true)
        let excluded = filter.excludedTags(ageGateConfirmed: true)
        #expect(excluded.count == 4 + 24 && excluded.contains("Anime") && !excluded.contains("Nature"))
        filter.setAll(in: .genre, on: true)
        #expect(filter.excludedTags(ageGateConfirmed: true) == ["Application", "Asset", "Questionable", "Mature"])
    }

    @Test func matureAndQuestionableNeedTheAnsweredAgeQuestion() {
        var filter = WorkshopFilter.defaults
        filter.set("Mature", in: .rating, on: true)
        filter.set("Questionable", in: .rating, on: true)
        // Every rating box is on: the group excludes nothing, but without the answer the two stay out.
        #expect(filter.excludedTags(ageGateConfirmed: true) == ["Application", "Asset", "Unspecified"])
        #expect(filter.excludedTags(ageGateConfirmed: false) == ["Application", "Asset", "Unspecified", "Questionable", "Mature"])
        // Every rating box off: the map adds nothing for the group; the gate still holds.
        filter.setAll(in: .rating, on: false)
        #expect(filter.excludedTags(ageGateConfirmed: true) == ["Application", "Asset", "Unspecified"])
        #expect(filter.excludedTags(ageGateConfirmed: false).suffix(2) == ["Questionable", "Mature"])
        filter.set("Mature", in: .rating, on: true)
        #expect(filter.excludedTags(ageGateConfirmed: true) == ["Application", "Asset", "Everyone", "Questionable", "Unspecified"])
    }

    @Test func theStateKeepsWallpaperEnginesShapeAndWhatItDoesNotKnow() throws {
        let windows = """
            {"categorytags":{"Preset":true,"Wallpaper":true},"descending":false,"filterTitle":true,"ratingtags":{"Everyone":true,"Mature":false,"Questionable":true},
             "resolutiontags":{"1920 x 1080":true,"Portrait 720 x 1280":false},"sort":"my_favorites","sourcetags":{"Local":true,"Official":false,"Workshop":true},
             "tags":{"Anime":false,"Nature":true,"A tag of tomorrow":false},"type":"","typetags":{"Application":false,"Scene":true,"Video":true,"Web":false},
             "utilitytags":{"Approved":true},"someNewKey":[1,2,3]}
            """
        var filter = try WorkshopFilter(json: windows)
        // A sort only Steam serves is kept by name; the query falls back to the year's trend.
        #expect(filter.sortName == "my_favorites" && filter.sort == .trendYear)
        #expect(filter.requiredTags() == ["Approved"])
        // The hidden Portrait boxes decide nothing (1.1.1 touch-up): every portrait resolution goes
        // out with every query anyway (`sentExcludedTags`).
        #expect(filter.excludedTags(ageGateConfirmed: true) == ["Application", "Asset", "Web", "Mature", "Anime", "A tag of tomorrow"])
        #expect(filter.query(ageGateConfirmed: true).sentExcludedTags.suffix(5) == ArraySlice(WorkshopFilterDefaults.portraitResolutions))
        filter.set("Web", in: .type, on: true)
        let written = try #require(try JSONSerialization.jsonObject(with: Data(filter.json.utf8)) as? [String: Any])
        #expect((written["typetags"] as? [String: Bool])?["Web"] == true)
        #expect((written["sourcetags"] as? [String: Bool]) == ["Local": true, "Official": false, "Workshop": true])
        #expect((written["someNewKey"] as? [Int]) == [1, 2, 3])
        #expect(written["sort"] as? String == "my_favorites" && written["descending"] as? Bool == false && written["filterTitle"] as? Bool == true)
        #expect(try WorkshopFilter(json: filter.json) == filter)
        #expect(!filter.json.contains("\n"))
        #expect(throws: LibraryError.self) { _ = try WorkshopFilter(json: "[1]") }
    }

    @Test func theLibraryKeepsTheStateUnderWallpaperEnginesTwoKeys() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try makeStore(scratch)
        #expect(WorkshopFilterDefaults.metaKey == "browser.filterinfo.workshop" && WorkshopFilterDefaults.ageGateKey == "browser.agegateconfirmed")
        #expect(try store.workshopFilter() == WorkshopFilter.defaults)
        #expect(try store.ageGateConfirmed() == false)
        #expect(try store.workshopQuery().excludedTags == ["Application", "Asset", "Questionable", "Mature", "Unspecified"])

        var filter = try store.workshopFilter()
        filter.sort = .topRated
        filter.set("Mature", in: .rating, on: true)
        filter.set("Approved", in: .utility, on: true)
        try store.setWorkshopFilter(filter)
        // The box is saved, but the query keeps Mature out until the age question is answered.
        #expect(try store.workshopQuery(page: 4, searchText: "pier") == WorkshopQuery(sort: .topRated, page: 4, searchText: "pier", requiredTags: ["Approved"],
                                                                                 excludedTags: ["Application", "Asset", "Questionable", "Unspecified", "Mature"]))
        try store.setAgeGateConfirmed(true)
        #expect(try store.workshopQuery().excludedTags == ["Application", "Asset", "Questionable", "Unspecified"])
        // A second store reads what the first one wrote.
        let again = try makeStore(scratch)
        #expect(try again.workshopFilter() == filter && again.ageGateConfirmed())
    }
}

// MARK: The browse page

/// A browse page typed by hand (not made by `WorkshopSamplePages`): one result, Steam's echo of
/// the query in the loader data, the query data as JSON text inside JSON.
let handWrittenBrowsePage = #"""
    <!DOCTYPE html>
    <html class=" responsive" lang="en"><head><title>Steam Workshop::Wallpaper Engine</title></head><body>
    <div id="application_root"><div>Workshop</div></div>
    <script type="application/json" id="valve-ssr-data" nonce="11111111-2222-3333-4444-555555555555">{"route":"/workshop/browse","cdn":"cdn.example.invalid","loaderData":["{\"steamid\":\"0\",\"bInsideModal\":false}","{\"app\":{\"appid\":431960},\"savedQuery\":{},\"serverQuery\":{\"appid\":431960,\"browse_sort\":\"trend\",\"section\":\"readytouseitems\",\"page\":1,\"num_per_page\":30,\"trend_days\":365,\"search_text\":\"\",\"search_text_target\":0,\"required_tags\":[\"Approved\"],\"excluded_tags\":[\"Application\",\"Asset\",\"Portrait Standard Definition\",\"Portrait 720 x 1280\",\"Portrait 1080 x 1920\",\"Portrait 1440 x 2560\",\"Portrait 2160 x 3840\"],\"childpublishedfileid\":\"\",\"required_apps_preset\":0,\"admin_view\":false}}"],"renderContext":{"localizationSettings":{},"queryData":"{\"mutations\":[],\"queries\":[{\"state\":{\"data\":{\"appid\":431960},\"status\":\"success\"},\"queryKey\":[\"apphub\",431960],\"queryHash\":\"a\"},{\"state\":{\"data\":{\"eresult\":1,\"current_page\":1,\"total_pages\":2,\"total_count\":31,\"results\":[{\"publishedfileid\":\"3900000777\",\"creator\":\"76561190000000077\",\"consumer_appid\":431960,\"file_type\":0,\"preview_url\":\"https://images.steamusercontent.com/ugc/777000777000777/AA77AA77AA77/\",\"title\":\"Tide \\u0026 Lanterns\",\"short_description\":\"Slow water \\u003cb\\u003eat dusk\\u003c/b\\u003e.\",\"workshop_accepted\":false,\"flags\":0,\"reactions\":[],\"num_children\":4,\"children\":[],\"previews\":[],\"time_created\":1700000000,\"time_updated\":1700003600,\"file_size\":\"7340032\",\"tags\":[{\"tag\":\"Scene\",\"display_name\":\"Scene\"},{\"tag\":\"Approved\",\"display_name\":\"Approved\"},{\"tag\":\"Everyone\",\"display_name\":\"Everyone\"}],\"content_descriptorids\":[],\"subscriptions\":120,\"favorited\":7,\"lifetime_subscriptions\":150,\"lifetime_favorited\":9,\"lifetime_playtime_sessions\":\"0\",\"views\":900,\"num_comments_public\":3,\"hcontent_file\":\"7700000000000000001\",\"consumer_shortcutid\":0,\"star_rating\":4,\"total_votes\":55,\"link_tags\":[]}],\"next_cursor\":\"\",\"creator_player_link_details\":[{\"public_data\":{\"steamid\":\"76561190000000077\",\"visibility_state\":3,\"profile_state\":1,\"persona_name\":\"Marlow\",\"profile_url\":\"marlow\",\"content_country_restricted\":false},\"private_data\":{}}]},\"dataUpdateCount\":1,\"error\":null,\"status\":\"success\",\"fetchStatus\":\"idle\"},\"queryKey\":[\"workshop_browse\",{\"appid\":431960,\"browse_sort\":\"trend\"},1],\"queryHash\":\"b\"}]}"},"Config":{"LANGUAGE":"english"},"UserConfig":{"logged_in":false,"steamid":"0"}}</script>
    </body></html>
    """#

@Suite struct WorkshopBrowseParserTests {
    static let asked = WorkshopQuery(sort: .trendYear, requiredTags: ["Approved"], excludedTags: ["Application", "Asset"])

    @Test func aPageTypedByHandIsReadWithEveryFieldOfTheContract() throws {
        let page = try WorkshopBrowseParser.parse(Data(handWrittenBrowsePage.utf8), query: Self.asked, fetchedAt: 77)
        #expect(page.currentPage == 1 && page.totalPages == 2 && page.totalCount == 31 && page.fetchedAt == 77)
        #expect(page.ignoredParameters.isEmpty)
        #expect(page.query == Self.asked && page.address == Self.asked.address())
        let item = try #require(page.items.first)
        #expect(page.items.count == 1)
        #expect(item.workshopID == "3900000777" && item.id == "3900000777")
        #expect(item.title == "Tide & Lanterns")
        #expect(item.shortDescription == "Slow water <b>at dusk</b>.")
        #expect(item.creator == "76561190000000077" && item.authorName == "Marlow")
        #expect(item.fileType == 0 && !item.isCollection)
        #expect(item.previewURL == "https://images.steamusercontent.com/ugc/777000777000777/AA77AA77AA77/")
        #expect(item.thumbnailURL == "https://images.steamusercontent.com/ugc/777000777000777/AA77AA77AA77/?imw=200&imh=200&ima=fit&impolicy=Letterbox&imcolor=%23000000&letterbox=true")
        #expect(item.timeCreated == 1_700_000_000 && item.timeUpdated == 1_700_003_600)
        #expect(item.fileSize == 7_340_032)
        #expect(item.tags == ["Scene", "Approved", "Everyone"])
        #expect(item.kind == "scene" && item.contentRating == "Everyone" && item.isApproved && !item.isPreset)
        #expect(item.subscriptions == 120 && item.favorited == 7 && item.views == 900 && item.numComments == 3)
        #expect(item.hcontentFile == "7700000000000000001")
        #expect(item.starRating == 4 && item.stars == 4 && item.totalVotes == 55 && item.numChildren == 4 && item.children.isEmpty)
        #expect(!page.reachesSteamLimit && !page.isEmpty)
    }

    @Test func aPageOfThreeTilesKeepsTheirOrderNamesAndRatings() throws {
        let query = WorkshopQuery(sort: .topRated, page: 2, searchText: "harbour")
        let html = WorkshopSamplePages.browsePage(query: query, items: Sample.tiles, totalCount: 2_964_731)
        let page = try WorkshopBrowseParser.parse(Data(html.utf8), query: query)
        #expect(page.items == Sample.tiles)
        #expect(page.currentPage == 2 && page.totalPages == 1000 && page.totalCount == 2_964_731)
        #expect(page.reachesSteamLimit)
        #expect(page.ignoredParameters.isEmpty)
        // Not rated yet is -1 on the page and no stars on the tile; a name the page lacks stays unknown.
        #expect(page.items[1].starRating == -1 && page.items[1].stars == nil)
        #expect(page.items[1].title == "Paper Lanterns <b>& Rain</b>" && page.items[1].authorName == "Mossy \"Fern\" Co")
        #expect(page.items[2].authorName == nil && page.items[2].isPreset && page.items[2].kind == "web")
        // What the library stores about a tile: the seven fields of schema 7 are among it.
        let record = page.items[0].record(fetchedAt: 9)
        #expect(record.hcontentFile == Sample.tiles[0].hcontentFile && record.starRating == 5 && record.totalVotes == 1288 && record.numComments == 17)
        #expect(record.numChildren == 12 && record.authorName == "Harbour Lights" && record.shortDescription == "A short text about Quiet Harbour.")
        #expect(record.status == .available && record.kind == "scene" && record.contentRating == "Everyone" && record.creator == Sample.creator)
    }

    @Test func anEmptyResultIsAPageWithoutTiles() throws {
        let query = WorkshopQuery(sort: .topRated, searchText: "zzzz")
        let page = try WorkshopBrowseParser.parse(Data(WorkshopSamplePages.browsePage(query: query, items: []).utf8), query: query)
        #expect(page.isEmpty && page.totalCount == 0 && page.ignoredParameters.isEmpty)
        #expect(WorkshopBrowsePage.emptyText == "По вашему запросу обоев не найдено")
    }

    @Test func aParameterSteamIgnoredIsReported() throws {
        func ignored(asked: WorkshopQuery, served: WorkshopQuery) throws -> [WorkshopIgnoredParameter] {
            let html = WorkshopSamplePages.browsePage(query: asked, items: Sample.tiles, served: served)
            return try WorkshopBrowseParser.parse(Data(html.utf8), query: asked).ignoredParameters
        }
        // An unknown sort: Steam falls back to the week's trend.
        #expect(try ignored(asked: WorkshopQuery(sort: .lastUpdated), served: WorkshopQuery(sort: .trendWeek))
            == [WorkshopIgnoredParameter(name: "browsesort", asked: "lastupdated", served: "trend")])
        #expect(try ignored(asked: WorkshopQuery(sort: .trendYear), served: WorkshopQuery(sort: .trendWeek))
            == [WorkshopIgnoredParameter(name: "days", asked: "365", served: "7")])
        // For a sort without days Steam echoes its default of 7; that is no difference.
        #expect(try ignored(asked: WorkshopQuery(sort: .mostRecent), served: WorkshopQuery(sort: .mostRecent)).isEmpty)
        #expect(try ignored(asked: WorkshopQuery(page: 40), served: WorkshopQuery(page: 35)) == [WorkshopIgnoredParameter(name: "p", asked: "40", served: "35")])
        #expect(try ignored(asked: WorkshopQuery(searchText: "pier"), served: WorkshopQuery()) == [WorkshopIgnoredParameter(name: "searchtext", asked: "pier", served: "")])
        #expect(try ignored(asked: WorkshopQuery(requiredTags: ["Approved", "Customizable"]), served: WorkshopQuery(requiredTags: ["Approved"]))
            == [WorkshopIgnoredParameter(name: "requiredtags[]", asked: "Approved, Customizable", served: "Approved")])
        // (every query for files also leaves out the portrait resolutions, 1.1.1 touch-up)
        let portrait = WorkshopFilterDefaults.portraitResolutions.joined(separator: ", ")
        #expect(try ignored(asked: WorkshopQuery(excludedTags: ["Anime", "MMD"]), served: WorkshopQuery())
            == [WorkshopIgnoredParameter(name: "excludedtags[]", asked: "Application, Asset, Anime, MMD, " + portrait, served: "Application, Asset, " + portrait)])
        // The order of the tags is Steam's business.
        #expect(try ignored(asked: WorkshopQuery(excludedTags: ["Anime", "MMD"]), served: WorkshopQuery(excludedTags: ["MMD", "Anime"])).isEmpty)
        #expect(try ignored(asked: WorkshopQuery(childOf: "3900000101"), served: WorkshopQuery()).map(\.name) == ["childpublishedfileid"])
        // (collections are asked without the two fixed exclusions of wallpapers)
        #expect(try ignored(asked: WorkshopQuery(section: .collections), served: WorkshopQuery()).map(\.name) == ["section", "excludedtags[]"])
        #expect(try ignored(asked: WorkshopQuery(createdFrom: 100, createdUntil: 200), served: WorkshopQuery(createdFrom: 100)).map(\.name) == ["created_date_range_filter_end"])
        #expect(try ignored(asked: WorkshopQuery(createdFrom: 100, createdUntil: 200), served: WorkshopQuery(createdFrom: 100, createdUntil: 200)).isEmpty)
        #expect(WorkshopIgnoredParameter(name: "days", asked: "365", served: "7").russianText == "Steam не учёл параметр days: запрошено «365», использовано «7»")
    }

    @Test func aPageInAnotherShapeIsFormatChanged() throws {
        let query = Self.asked
        func changed(_ html: String) -> Bool {
            guard case .formatChanged? = catalogErrorNow({ _ = try WorkshopBrowseParser.parse(Data(html.utf8), query: query) }) else { return false }
            return true
        }
        let good = WorkshopSamplePages.browsePage(query: query, items: Sample.tiles)
        #expect(!changed(good))
        // The classic page of before, any other HTML, a sign-in page: no script with the data.
        #expect(changed("<html><body><div class=\"workshopBrowseItems\"></div></body></html>"))
        #expect(changed(good.replacingOccurrences(of: "id=\"valve-ssr-data\"", with: "id=\"other-data\"")))
        #expect(changed("<html><script id=\"valve-ssr-data\">not json</script></html>"))
        #expect(changed("<html><script id=\"valve-ssr-data\">{\"renderContext\":{\"queryData\":\"{}\"}}</script></html>"))
        #expect(changed(good.replacingOccurrences(of: "workshop_browse", with: "workshop_list")))
        #expect(changed(good.replacingOccurrences(of: "renderContext", with: "render")))
        // A result without one of the fields the tile needs, or whose id is not an id.
        for key in WorkshopBrowseParser.requiredResultKeys {
            #expect(changed(WorkshopSamplePages.browsePage(query: query, items: Sample.tiles, dropResultKeys: [key])), "\(key)")
        }
        #expect(!changed(WorkshopSamplePages.browsePage(query: query, items: Sample.tiles, dropResultKeys: ["views", "favorited", "num_children", "star_rating"])))
        #expect(changed(good.replacingOccurrences(of: "3900000101", with: "not-a-number")))
        // The page answers for another application, or does not say what it was asked.
        #expect(changed(good.replacingOccurrences(of: "431960", with: "480")))
        #expect(changed(good.replacingOccurrences(of: "serverQuery", with: "theQuery").replacingOccurrences(of: "[\\\"workshop_browse\\\",{", with: "[\\\"workshop_browse\\\",7,{")))
        #expect(changed(good.replacingOccurrences(of: "total_pages", with: "pages")))
        #expect(WorkshopCatalogError.formatChanged("x").russianText == "Steam изменил формат страницы Мастерской")
        #expect(WorkshopCatalogError.formatChanged("x").code == "format-changed")
    }

    @Test func theQueryKeyStandsInWhenTheLoaderDataHasNoServerQuery() throws {
        let query = WorkshopQuery(sort: .mostRecent, page: 3)
        let html = WorkshopSamplePages.browsePage(query: query, items: Sample.tiles).replacingOccurrences(of: "serverQuery", with: "theQuery")
        let pieces = try WorkshopBrowseParser.pieces(Data(html.utf8))
        #expect(pieces.serverQuerySource == "queryKey")
        #expect(try WorkshopBrowseParser.parse(Data(html.utf8), query: query).ignoredParameters.isEmpty)
    }

    @Test func aFailedQueryOnSteamsSideIsUnavailableNotAChangedFormat() {
        let query = Self.asked
        let failed = WorkshopSamplePages.browsePage(query: query, items: [], eresult: 2)
        guard case .unavailable? = catalogErrorNow({ _ = try WorkshopBrowseParser.parse(Data(failed.utf8), query: query) }) else {
            Issue.record("result 2 should be unavailable")
            return
        }
        guard case .unavailable? = catalogErrorNow({ _ = try WorkshopBrowseParser.parse(Data(), query: query) }) else {
            Issue.record("an empty reply should be unavailable")
            return
        }
        #expect(WorkshopCatalogError.unavailable("x").russianText == "Серверы Мастерской Steam недоступны")
    }

    @Test func aPreviewOnAForeignHostIsNotKept() throws {
        var tile = Sample.tile("3900000109", "Elsewhere")
        tile.previewURL = "https://pictures.example.org/a.jpg"
        var insecure = Sample.tile("3900000108", "Plain")
        insecure.previewURL = "http://images.steamusercontent.com/ugc/1/A/"
        let query = WorkshopQuery()
        let page = try WorkshopBrowseParser.parse(Data(WorkshopSamplePages.browsePage(query: query, items: [tile, insecure]).utf8), query: query)
        #expect(page.items.map(\.previewURL) == [nil, nil])
        #expect(page.items.map(\.thumbnailURL) == [nil, nil])
    }
}

// MARK: The item page

/// An item page typed by hand: a preset with one picture, a required item, markup in the
/// description, no rating yet.
let handWrittenItemPage = """
    <!DOCTYPE html>
    <html class=" responsive" lang="en">
    <head><title>Steam Workshop::Kelp &amp; Glass</title>
    <link rel="image_src" href="https://images.steamusercontent.com/ugc/555000555000555/BB55BB55/?imw=512&amp;&amp;ima=fit&amp;impolicy=Letterbox">
    </head>
    <body>
    <script type="text/javascript">
     var SESSION_ID = '000000000000000000000000';
     var publishedfileid = '3900000555';
     var searchText = "";
    </script>
    <div class="breadcrumbs"><a href="https://steamcommunity.com/app/431960">Wallpaper Engine</a><span class="breadcrumb_separator">&nbsp;&gt;&nbsp;</span>
     <a href="https://steamcommunity.com/profiles/76561190000000055/myworkshopfiles/?appid=431960">Brine's Workshop</a></div>
    <div id="mainContents">
     <div class="bannedNotification" id="bannedNotification" style="display: none" >This item has been removed. <a href="https://help.example.invalid/">Support</a>.</div>
     <div class="workshopItemDetailsHeader">
      <div class="ratingSection">
       <div class="fileRatingDetails"><img src="https://community.example.steamstatic.com/public/images/sharedfiles/not-yet_large.png?v=2" /></div>
       Not enough ratings   </div>
      <div class="workshopItemTitle">Kelp &amp; Glass</div>
      <div style="clear:both"></div>
     </div>
     <div class="workshopItemPreviewImageEnlargeableContainer ">
      <div id="highlight_player_area">
       <a data-panel="{&quot;focusable&quot;:false}" onclick="ShowEnlargedImagePreview( 'https://images.steamusercontent.com/ugc/555000555000555/BB55BB55/?imw=5000&imh=5000&ima=fit' );"><img id="previewImage" class="workshopItemPreviewImageEnlargeable" src="https://images.steamusercontent.com/ugc/555000555000555/BB55BB55/?imw=637&imh=358&ima=fit&impolicy=Letterbox&imcolor=%23000000&letterbox=true"/><span class="zoom-icon"><img src="https://community.example.steamstatic.com/public/images/sharedfiles/zoom_icon.png"></span></a>
       <script type="text/javascript">
        var rgFullScreenshotURLs = [
        ];
       </script>
      </div>
     </div>
     <div class="rightDetailsBlock">
      <div data-panel="{&quot;type&quot;:&quot;PanelGroup&quot;}" class="workshopTags"><span class="workshopTagsTitle">Miscellaneous:&nbsp;</span><a href="https://steamcommunity.com/workshop/browse/?appid=431960&browsesort=toprated&section=readytouseitems&requiredtags%5B%5D=Audio+responsive">Audio responsive</a>, <a href="https://steamcommunity.com/workshop/browse/?appid=431960&browsesort=toprated&section=readytouseitems&requiredtags%5B%5D=Customizable">Customizable</a></div><div data-panel="{&quot;type&quot;:&quot;PanelGroup&quot;}" class="workshopTags"><span class="workshopTagsTitle">Type:&nbsp;</span><a href="https://steamcommunity.com/workshop/browse/?appid=431960&requiredtags%5B%5D=Scene">Scene</a></div><div class="workshopTags"><span class="workshopTagsTitle">Age Rating:&nbsp;</span><a href="https://steamcommunity.com/workshop/browse/?appid=431960&requiredtags%5B%5D=Everyone">Everyone</a></div><div class="workshopTags"><span class="workshopTagsTitle">Category:&nbsp;</span><a href="https://steamcommunity.com/workshop/browse/?appid=431960&requiredtags%5B%5D=Preset">Preset</a></div>   </div>
     <div class="rightDetailsBlock">
      <div class="detailsStatsContainerLeft">
       <div class="detailsStatLeft">File Size </div>
       <div class="detailsStatLeft">Posted </div>
       <div class="detailsStatLeft">Updated </div>
      </div>
      <div class="detailsStatsContainerRight">
       <div class="detailsStatRight">2.719 MB</div>
       <div class="detailsStatRight">14 Jul, 2021 @ 9:26am</div>
       <div class="detailsStatRight">9 Nov @ 3:41pm</div>
      </div>
      <div class="detailsStatNumChangeNotes">2 Change Notes <span class="change_note_link"><a href="https://steamcommunity.com/sharedfiles/filedetails/changelog/3900000555">( view )</a></span></div>
     </div>
     <div id="sharedfiles_content_ctn" data-miniprofile-appid="431960">
      <div id="rightContents" class="responsive_local_menu">
       <div class="sidebar">
        <div class="panel">
         <div class="rightSectionTopTitle condensed">Required items</div>
         <div class="rightSectionMinorText">This item requires all of the following other items</div>
         <div class="requiredItemsContainer" id="RequiredItems">
          <a href="https://steamcommunity.com/workshop/filedetails/?id=3900000500" target="_blank" data-subscribed="0">
           <div class="requiredItem">
            Glass &lt;base&gt; </div>
          </a>
         </div>
        </div>
        <div class="panel">
         <div class="rightSectionTopTitle condensed">Created by</div>
         <div class="rightDetailsBlock">
          <div class="creatorsBlock">
           <div data-panel="{&quot;flow-children&quot;:&quot;column&quot;}" class="friendBlock persona online" data-miniprofile="1839734327" >
            <a class="friendBlockLinkOverlay" href="https://steamcommunity.com/id/brine"></a>
            <div class="playerAvatar online"><img src="https://avatars.example.steamstatic.com/55_medium.jpg"></div>
            <div class="friendBlockContent">
             Brine &amp; Co<br>
             <span class="friendSmallText">Online</span>
            </div>
           </div>
          </div>
         </div>
        </div>
        <div class="panel">
         <table class="stats_table">
          <tr>
           <td>1,204</td>
           <td>Unique Visitors</td>
          </tr>
          <tr>
           <td>87</td>
           <td>Current Subscribers</td>
          </tr>
          <tr>
           <td>0</td>
           <td>Current Favorites</td>
          </tr>
         </table>
        </div>
       </div>
      </div>
      <div id="profileBlock" class="clearfix">
       <div class="game_area_purchase_game">
        <h1><span>Subscribe to download</span><br>Kelp &amp; Glass</h1>
        <a onclick="SubscribeItem( '3900000555', '431960' );" id="SubscribeItemBtn" class="btn_green_white_innerfade btn_border_2px btn_medium "><span class="subscribeText">Subscribe</span></a>
       </div>
       <div class="workshopItemDescriptionTitle">Description</div>
       <div class="workshopItemDescription" id="highlightContent">Quite <b>spare</b>.   Slow kelp.<br><br>Source: <a class="bb_link" href="https://steamcommunity.com/linkfilter/?u=https%3A%2F%2Fphotos.example.org%2F1" target="_blank" rel=" noopener" >photos.example.org/1</a><br><div class="bb_h1">Settings</div><ul class="bb_ul"><li>Clock on &amp; off</li><li>Speed &lt; 2x</li></ul><div class="bb_code">a = b &#43; c;<br>d&#x3D;1</div><script>alert('x')</script><img src="https://images.steamusercontent.com/ugc/1/A/" />Keywords: kelp, glass&nbsp;&nbsp;;)</div>
      </div>
     </div>
    </div>
    </body></html>
    """

@Suite struct WorkshopItemPageParserTests {
    @Test func aPresetPageTypedByHandGivesItsBaseAndItsPlainText() throws {
        let page = try WorkshopItemPageParser.parse(Data(handWrittenItemPage.utf8), workshopID: "3900000555", now: Sample.now)
        #expect(page.workshopID == "3900000555" && page.title == "Kelp & Glass")
        // 1.1.1 touch-up: the author's avatar, for the head of the installed details.
        #expect(page.author?.avatarURL == "https://avatars.example.steamstatic.com/55_medium.jpg")
        #expect(WorkshopItemDetails(page: page, fetchedAt: 0).authorAvatarURL == "https://avatars.example.steamstatic.com/55_medium.jpg")
        #expect(page.descriptionText == """
            Quite spare. Slow kelp.

            Source: photos.example.org/1
            Settings
            \u{2022} Clock on & off
            \u{2022} Speed < 2x
            a = b + c;
            d=1
            Keywords: kelp, glass ;)
            """)
        #expect(page.previews == ["https://images.steamusercontent.com/ugc/555000555000555/BB55BB55/"])
        #expect(page.requiredItems == [WorkshopRequiredItem(workshopID: "3900000500", title: "Glass <base>")])
        #expect(page.isPreset && page.presetBaseID == "3900000500")
        #expect(page.tagGroups.map(\.name) == ["Miscellaneous", "Type", "Age Rating", "Category"])
        #expect(page.tags == ["Audio responsive", "Customizable", "Scene", "Everyone", "Preset"])
        // 76561197960265728 + 1839734327.
        #expect(page.author == WorkshopItemPage.Author(name: "Brine & Co", steamID: "76561199800000055", profilePath: "id/brine",
                                                       avatarURL: "https://avatars.example.steamstatic.com/55_medium.jpg"))
        #expect(page.fileSize == 2_719_000)
        // 14 Jul 2021 09:26 Pacific daylight time; 9 Nov (of the running year, 2026) 15:41 Pacific standard time.
        #expect(page.timeCreated == 1_626_279_960)
        #expect(page.timeUpdated == 1_794_267_660)
        #expect(page.visitors == 1204 && page.subscribers == 87 && page.favorites == 0)
        #expect(page.ratingStars == nil && page.ratingCount == nil && page.commentCount == nil && page.dependantCount == nil && page.collectionCount == nil)
    }

    @Test func aWallpaperPageWithAStripOfPicturesAndAllCounts() throws {
        let expected = Sample.itemPage()
        let html = WorkshopSamplePages.itemPage(expected, now: Sample.now)
        let page = try WorkshopItemPageParser.parse(Data(html.utf8), workshopID: "3900000101", now: Sample.now)
        #expect(page.title == expected.title && page.descriptionText == expected.descriptionText)
        #expect(page.previews == expected.previews)
        // The sample page gives every author the same avatar (1.1.1 touch-up).
        var author = expected.author
        author?.avatarURL = "https://avatars.example.steamstatic.com/0000_medium.jpg"
        #expect(page.tagGroups == expected.tagGroups && page.author == author)
        #expect(page.requiredItems.isEmpty && !page.isPreset && page.presetBaseID == nil)
        // The page writes 6.412 MB and whole minutes.
        #expect(page.fileSize == 6_412_000)
        #expect(page.timeCreated == 1_626_279_960 && page.timeUpdated == 1_794_267_660)
        #expect(page.visitors == 7_316 && page.subscribers == 48_210 && page.favorites == 1_934)
        #expect(page.ratingStars == 5 && page.ratingCount == 1288 && page.commentCount == 17 && page.dependantCount == 12 && page.collectionCount == 1204)
        let presence = WorkshopItemPageParser.presentPieces(Data(html.utf8))
        for piece in WorkshopItemPageParser.expectedPieces { #expect(presence[piece] == true, "\(piece)") }
        #expect(presence["required items"] == false)

        let preset = try WorkshopItemPageParser.parse(Data(WorkshopSamplePages.itemPage(Sample.presetPage(), now: Sample.now).utf8), workshopID: "3900000103", now: Sample.now)
        #expect(preset.presetBaseID == "3900000900" && preset.requiredItems.first?.title == "Lighthouse base")
        #expect(preset.previews == [Sample.preview(4)] && preset.ratingStars == nil && preset.title == "Старый маяк")
        #expect(preset.author?.steamID == Sample.otherCreator && preset.author?.profilePath == "profiles/\(Sample.otherCreator)")
        // A wallpaper that needs another item is not a preset: no base.
        var needy = Sample.itemPage()
        needy.requiredItems = [WorkshopRequiredItem(workshopID: "3900000901", title: "An asset pack")]
        let parsed = try WorkshopItemPageParser.parse(Data(WorkshopSamplePages.itemPage(needy, now: Sample.now).utf8), workshopID: "3900000101", now: Sample.now)
        #expect(parsed.requiredItems.count == 1 && parsed.presetBaseID == nil)
    }

    @Test func aPageInAnotherShapeIsFormatChanged() {
        let item = Sample.itemPage()
        func error(_ html: String, id: String = "3900000101") -> WorkshopCatalogError? {
            catalogErrorNow { _ = try WorkshopItemPageParser.parse(Data(html.utf8), workshopID: id, now: Sample.now) }
        }
        func changed(_ html: String, id: String = "3900000101") -> Bool {
            if case .formatChanged? = error(html, id: id) { return true }
            return false
        }
        #expect(error(WorkshopSamplePages.itemPage(item, now: Sample.now)) == nil)
        for piece in ["title", "description", "stats", "file id", "application"] {
            #expect(changed(WorkshopSamplePages.itemPage(item, now: Sample.now, omit: [piece])), "\(piece)")
        }
        #expect(changed("<html><body><p>Something else entirely</p></body></html>"))
        // The page of another file than the one asked for.
        #expect(changed(WorkshopSamplePages.itemPage(item, now: Sample.now), id: "3900000102"))
        // A date in a form the parser does not know.
        #expect(changed(WorkshopSamplePages.itemPage(item, now: Sample.now).replacingOccurrences(of: "14 Jul, 2021 @ 9:26am", with: "2021-07-14")))
        // Not a changed format: a file of another application, a collection, Steam's error page, an empty reply.
        guard case .invalid? = error(WorkshopSamplePages.itemPage(item, application: "480", now: Sample.now)) else {
            Issue.record("a file of another application is invalid")
            return
        }
        guard case .invalid? = error("<html><div class=\"collectionChildren\"><a onclick=\"SubscribeCollection( '3900000101', '431960' );\"></a></div></html>") else {
            Issue.record("a collection is invalid")
            return
        }
        #expect(error(WorkshopSamplePages.errorPage()) == .gone("3900000101"))
        #expect(WorkshopCatalogError.gone("1").russianText == "удалено из Мастерской или скрыто")
        guard case .unavailable? = error("") else {
            Issue.record("an empty reply is unavailable")
            return
        }
        guard case .invalid? = catalogErrorNow({ _ = try WorkshopItemPageParser.parse(Data("x".utf8), workshopID: "abc") }) else {
            Issue.record("an id that is no id is invalid")
            return
        }
    }
}

// MARK: An author's page

@Suite struct WorkshopAuthorPageParserTests {
    @Test func anAuthorsPageGivesTheFilesTheTotalAndThePage() throws {
        let expected = Sample.authorPage()
        let html = WorkshopSamplePages.authorPage(expected)
        let page = try WorkshopAuthorPageParser.parse(Data(html.utf8), page: 1, fetchedAt: 5)
        #expect(page.authorName == "Harbour Lights" && page.profilePath == "id/harbourlights" && page.steamID == nil)
        #expect(page.page == 1 && page.totalCount == 87 && page.totalPages == 3 && page.fetchedAt == 5)
        #expect(page.items == expected.items)
        #expect(page.items[1].title == "Loose Ends & More" && page.items[1].stars == 4 && page.items[1].shortDescription == "Mostly \"sketches\".")
        #expect(page.items[0].stars == nil && page.items[0].thumbnailURL == WorkshopCatalog.thumbnailAddress(Sample.preview(5)))
        let presence = WorkshopAuthorPageParser.presentPieces(Data(html.utf8))
        for piece in WorkshopAuthorPageParser.expectedPieces { #expect(presence[piece] == true, "\(piece)") }

        // Page 3 of a profile that is named by its id.
        var third = expected
        third.profilePath = "profiles/\(Sample.creator)"
        third.page = 3
        third.totalCount = 1116
        let parsed = try WorkshopAuthorPageParser.parse(Data(WorkshopSamplePages.authorPage(third).utf8), page: 3)
        #expect(parsed.page == 3 && parsed.totalCount == 1116 && parsed.totalPages == 38 && parsed.steamID == Sample.creator)
    }

    @Test func anAuthorWithoutFilesIsAnEmptyPage() throws {
        var empty = Sample.authorPage()
        empty.items = []
        empty.totalCount = 0
        let page = try WorkshopAuthorPageParser.parse(Data(WorkshopSamplePages.authorPage(empty).utf8))
        #expect(page.items.isEmpty && page.totalCount == 0 && page.totalPages == 1 && page.authorName == "Harbour Lights")
    }

    @Test func aPageInAnotherShapeIsFormatChanged() {
        let author = Sample.authorPage()
        func error(_ html: String) -> WorkshopCatalogError? {
            catalogErrorNow { _ = try WorkshopAuthorPageParser.parse(Data(html.utf8)) }
        }
        func changed(_ html: String) -> Bool {
            if case .formatChanged? = error(html) { return true }
            return false
        }
        #expect(error(WorkshopSamplePages.authorPage(author)) == nil)
        for piece in ["header", "paging", "titles"] { #expect(changed(WorkshopSamplePages.authorPage(author, omit: [piece])), "\(piece)") }
        #expect(changed("<html><body>nothing of a profile</body></html>"))
        // Files are listed, but not as the parser knows them.
        #expect(changed(WorkshopSamplePages.authorPage(author).replacingOccurrences(of: "class=\"workshopItem\"", with: "class=\"workshopCard\"")))
        #expect(changed(WorkshopSamplePages.authorPage(author).replacingOccurrences(of: "Showing 1-2 of 87 entries", with: "Page 1")))
        guard case .invalid? = error(WorkshopSamplePages.errorPage(message: "The specified profile could not be found.")) else {
            Issue.record("Steam's error page for a profile is invalid, not a changed format")
            return
        }
        guard case .unavailable? = error("") else {
            Issue.record("an empty reply is unavailable")
            return
        }
    }
}

// MARK: Text

@Suite struct WorkshopTextTests {
    @Test func characterReferencesAreDecoded() {
        #expect(WorkshopHTML.decodeEntities("a &amp; b &lt;c&gt; &quot;d&quot; &#39;e&#039; &#x27;f&#X27; &nbsp;|") == "a & b <c> \"d\" 'e' 'f' \u{00A0}|")
        #expect(WorkshopHTML.decodeEntities("&unknown; & alone &#; &#xZZ; &amp") == "&unknown; & alone &#; &#xZZ; &amp")
        #expect(WorkshopHTML.decodeEntities("&#128512; &copy; &hellip;") == "\u{1F600} \u{00A9} \u{2026}")
        #expect(WorkshopHTML.decodeEntities("&amp;amp;") == "&amp;")
    }

    @Test func markupBecomesPlainText() {
        #expect(WorkshopHTML.plainText("one<br>two<br/>three<BR />four") == "one\ntwo\nthree\nfour")
        #expect(WorkshopHTML.plainText("  a \n\t b  <b>c</b>d <i> e </i>") == "a b cd e")
        #expect(WorkshopHTML.plainText("<p>first</p><p>second</p>") == "first\nsecond")
        #expect(WorkshopHTML.plainText("a<br><br><br><br>b") == "a\n\nb")
        #expect(WorkshopHTML.plainText("x<script>var a = '<b>';</script>y<style>p{}</style>z<!-- note -->!") == "xyz!")
        #expect(WorkshopHTML.plainText("1 < 2 and 3 > 2") == "1 < 2 and 3 > 2")
        #expect(WorkshopHTML.plainText("<ul><li>one</li><li>two</li></ul>after") == "\u{2022} one\n\u{2022} two\nafter")
        #expect(WorkshopHTML.plainText("") == "")
        #expect(WorkshopHTML.plainText("tail <b") == "tail <b")
    }

    @Test func theApisBBCodeBecomesPlainText() {
        #expect(WorkshopHTML.plainText(bbcode: "[h1]Title[/h1]Some [b]bold[/b] and [i]it[/i].\r\n\r\n\r\n[list][*]one[*]two[/list][url=https://example.org/x]a link[/url] [img]https://example.org/p.png[/img]end")
            == "Title\nSome bold and it.\n\n\u{2022} one\n\u{2022} two\na link end")
        // A bracket that is not one of Steam's tags stays.
        #expect(WorkshopHTML.plainText(bbcode: "array[0] and [not a tag] and [") == "array[0] and [not a tag] and [")
        #expect(WorkshopHTML.plainText(bbcode: "plain\n\n\n\ntext  ") == "plain\n\ntext")
    }

    @Test func numbersSizesAndDatesOfTheClassicPages() {
        #expect(WorkshopHTML.count("48,210") == 48_210 && WorkshopHTML.count("0") == 0 && WorkshopHTML.count("12 345") == 12_345)
        #expect(WorkshopHTML.count("") == nil && WorkshopHTML.count("1k") == nil)
        #expect(WorkshopHTML.leadingCount("1,204 collections") == 1204 && WorkshopHTML.leadingCount("12 items") == 12 && WorkshopHTML.leadingCount("items") == nil)
        #expect(WorkshopHTML.byteCount("6.412 MB") == 6_412_000 && WorkshopHTML.byteCount("512.250 MB") == 512_250_000)
        #expect(WorkshopHTML.byteCount("31.500 KB") == 31_500 && WorkshopHTML.byteCount("1.250 GB") == 1_250_000_000 && WorkshopHTML.byteCount("512 B") == 512)
        #expect(WorkshopHTML.byteCount("6.412 parsecs") == nil && WorkshopHTML.byteCount("MB") == nil)
        // The page writes Pacific time: UTC-7 in July, UTC-8 in November.
        #expect(WorkshopHTML.pageDate("14 Jul, 2021 @ 9:26am", now: Sample.now) == 1_626_279_960)
        #expect(WorkshopHTML.pageDate("9 Nov @ 3:41pm", now: Sample.now) == 1_794_267_660)
        #expect(WorkshopHTML.pageDate("Jul 14, 2021 @ 12:00am", now: Sample.now) == 1_626_246_000)
        // Without a year, a date later than now belongs to the year before.
        #expect(WorkshopHTML.pageDate("24 Dec @ 6:30pm", now: Sample.now) == 1_766_629_800)
        #expect(WorkshopHTML.pageDate("31 Feb, 2020 @ 1:00am", now: Sample.now) == nil)
        #expect(WorkshopHTML.pageDate("yesterday", now: Sample.now) == nil && WorkshopHTML.pageDate("14 Jul, 2021 @ 25:01am", now: Sample.now) == nil)
        // The sample pages write the same forms back.
        #expect(WorkshopSamplePages.dateText(1_626_280_003, now: Sample.now) == "14 Jul, 2021 @ 9:26am")
        #expect(WorkshopSamplePages.dateText(1_794_267_678, now: Sample.now) == "9 Nov @ 3:41pm")
        #expect(WorkshopSamplePages.sizeText(6_412_300) == "6.412 MB" && WorkshopSamplePages.sizeText(2_718_944) == "2.719 MB")
    }

    @Test func elementsAreFoundByAPieceOfTheirStartTag() throws {
        let page = WorkshopHTML.Page("<div id=\"a\" data-x=\"1 > 0\"><div>inner <div>deep</div></div><span>s</span></div><p class='b'>after</p><img class=\"c\" src=\"x.png\"/>")
        let outer = try #require(page.element(startTagContaining: "id=\"a\""))
        #expect(page.text(outer.inner) == "<div>inner <div>deep</div></div><span>s</span>")
        #expect(page.attribute("data-x", of: outer.startTag) == "1 > 0")
        #expect(page.attribute("x", of: outer.startTag) == nil)
        #expect(page.elements(startTagContaining: "<div", from: outer.inner.lowerBound, until: outer.inner.upperBound).count == 1)
        #expect(page.element(startTagContaining: "class='b'").map { page.text($0.inner) } == "after")
        #expect(page.startTags(containing: "class=\"c\"").first.flatMap { page.attribute("src", of: $0) } == "x.png")
        // A marker in the text is not a start tag; an element that never ends is not an element.
        #expect(WorkshopHTML.Page("say id=\"a\" aloud <b>x</b>").element(startTagContaining: "id=\"a\"") == nil)
        #expect(WorkshopHTML.Page("<div id=\"a\"><div>open").element(startTagContaining: "id=\"a\"") == nil)
    }
}

// MARK: The catalogue

/// A transport that answers from a table of addresses and counts what it was asked.
func pagesTransport(_ pages: [String: String], api: (@Sendable (WorkshopRequest) throws -> Data)? = nil) -> WorkshopMemoryTransport {
    WorkshopMemoryTransport { request in
        if request.kind == .api, let api { return try api(request) }
        guard let page = pages[request.url.absoluteString] else { throw WorkshopCatalogError.unavailable("no page for \(request.url.absoluteString)") }
        return Data(page.utf8)
    }
}

func testCatalog(_ transport: WorkshopMemoryTransport, clock: TestClock = TestClock(), pages: Int = 120) -> WorkshopCatalog {
    var configuration = WorkshopCatalog.Configuration()
    configuration.now = { clock.now }
    configuration.maximumCachedPages = pages
    return WorkshopCatalog(transport: transport, configuration: configuration)
}

@Suite struct WorkshopCatalogTests {
    @Test func aBrowsePageIsOneGetOfTheContractsAddress() async throws {
        let query = WorkshopFilter.defaults.query(ageGateConfirmed: false)
        let transport = pagesTransport([query.address(): WorkshopSamplePages.browsePage(query: query, items: Sample.tiles, totalCount: 91)])
        let catalog = testCatalog(transport)
        let page = try await catalog.browse(query)
        #expect(page.items == Sample.tiles && page.totalCount == 91 && page.totalPages == 4 && !page.fromCache)
        #expect(page.fetchedAt == Int64(Sample.now.timeIntervalSince1970))
        let request = try #require(transport.requests.first)
        #expect(transport.requests.count == 1)
        #expect(request.kind == .page && request.method == "GET" && request.form.isEmpty)
        #expect(request.url.host == "steamcommunity.com" && request.url.scheme == "https")
        #expect(request.url.absoluteString == query.address())
    }

    @Test func pagesAreKeptInMemoryForTenMinutes() async throws {
        let clock = TestClock()
        let first = WorkshopQuery(sort: .topRated)
        let second = WorkshopQuery(sort: .topRated, page: 2)
        let transport = pagesTransport([
            first.address(): WorkshopSamplePages.browsePage(query: first, items: Sample.tiles, totalCount: 60),
            second.address(): WorkshopSamplePages.browsePage(query: second, items: [Sample.tiles[2]], totalCount: 60),
        ])
        let catalog = testCatalog(transport, clock: clock)
        #expect(try await catalog.browse(first).fromCache == false)
        clock.advance(599)
        let cached = try await catalog.browse(first)
        #expect(cached.fromCache && cached.items == Sample.tiles)
        #expect(transport.requests.count == 1)
        // Another page of the same query is another request; the page number that is out of range is the same page 1.
        #expect(try await catalog.browse(second).items.count == 1)
        #expect(try await catalog.browse(WorkshopQuery(sort: .topRated, page: 0)).fromCache)
        #expect(transport.requests.count == 2)
        // Ten minutes after it was read the page is asked for again.
        clock.advance(1)
        #expect(try await catalog.browse(first).fromCache == false)
        #expect(transport.requests.count == 3)
        // «Перезагрузка» asks at once.
        #expect(try await catalog.browse(first, refresh: true).fromCache == false)
        #expect(transport.requests.count == 4)
        await catalog.clearCache()
        #expect(try await catalog.browse(second).fromCache == false)
        #expect(transport.requests.count == 5)
    }

    @Test func aFailureIsNotKeptAndTheMemoryIsBounded() async throws {
        let clock = TestClock()
        let queries = (1...4).map { WorkshopQuery(sort: .mostRecent, page: $0) }
        let transport = WorkshopMemoryTransport { _ in throw WorkshopCatalogError.unavailable("down") }
        let catalog = testCatalog(transport, clock: clock, pages: 2)
        guard case .unavailable? = await catalogError({ _ = try await catalog.browse(queries[0]) }) else {
            Issue.record("the failure should come through")
            return
        }
        #expect(await catalog.cachedPageCount == 0)
        transport.setHandler { request in
            let query = queries.first { $0.address() == request.url.absoluteString } ?? queries[0]
            return Data(WorkshopSamplePages.browsePage(query: query, items: Sample.tiles).utf8)
        }
        #expect(try await catalog.browse(queries[0]).fromCache == false)
        #expect(transport.requests.count == 2)
        // A page whose format changed is not kept either.
        transport.setHandler { _ in Data("<html></html>".utf8) }
        guard case .formatChanged? = await catalogError({ _ = try await catalog.browse(queries[1]) }) else {
            Issue.record("the changed format should come through")
            return
        }
        transport.setHandler { request in
            let query = queries.first { $0.address() == request.url.absoluteString } ?? queries[0]
            return Data(WorkshopSamplePages.browsePage(query: query, items: Sample.tiles).utf8)
        }
        for query in queries.dropFirst() {
            clock.advance(1)
            _ = try await catalog.browse(query)
        }
        // Two pages are held: the oldest went.
        #expect(await catalog.cachedPageCount == 2)
        let before = transport.requests.count
        #expect(try await catalog.browse(queries[3]).fromCache)
        #expect(try await catalog.browse(queries[0]).fromCache == false)
        #expect(transport.requests.count == before + 1)
    }

    @Test func theDetailsOfASelectedTileAreOneGetOfItsPage() async throws {
        let tile = Sample.tiles[0]
        let transport = pagesTransport([WorkshopCatalog.itemAddress(id: tile.workshopID): WorkshopSamplePages.itemPage(Sample.itemPage(), now: Sample.now)])
        let catalog = testCatalog(transport)
        let details = try await catalog.details(id: tile.workshopID)
        #expect(details.source == .page && details.pageProblem == nil && !details.fromCache)
        #expect(details.title == "Quiet Harbour" && details.descriptionText == "Low tide at dusk.\nThe lamps can be switched off.")
        #expect(details.previews.count == 3 && details.previewURL == Sample.preview(1))
        #expect(details.tags.contains("Approved") && details.isApproved && details.kind == "scene" && details.contentRating == "Everyone")
        #expect(details.authorName == "Harbour Lights" && details.creator == Sample.creator && details.authorProfilePath == "id/harbourlights")
        #expect(details.subscriptions == 48_210 && details.favorited == 1_934 && details.views == 7_316)
        #expect(details.ratingStars == 5 && details.ratingCount == 1288 && details.commentCount == 17 && details.presetCount == 12 && details.collectionCount == 1204)
        // The page rounds; the tile knows the exact size, the seconds and the manifest.
        #expect(!details.valuesAreExact && details.fileSize == 6_412_000 && details.hcontentFile == nil)
        let merged = try await catalog.details(id: tile.workshopID, tile: tile)
        #expect(merged.fromCache && merged.valuesAreExact)
        #expect(merged.fileSize == 6_412_300 && merged.timeCreated == 1_626_280_003 && merged.timeUpdated == 1_626_366_403 && merged.hcontentFile == tile.hcontentFile)
        #expect(merged.descriptionText == details.descriptionText && merged.previews.count == 3)
        #expect(transport.requests.count == 1)
        #expect(transport.requests[0].url.absoluteString == "https://steamcommunity.com/sharedfiles/filedetails/?id=3900000101&l=english")
        // The details have the API as their other way, so their page is tried twice at most; the page alone, four times.
        #expect(transport.requests[0].kind == .page && transport.requests[0].maximumAttempts == 2)
        _ = try await catalog.itemPage(id: tile.workshopID, refresh: true)
        #expect(transport.requests.count == 2 && transport.requests[1].maximumAttempts == nil)
    }

    @Test func aPresetsBaseComesFromItsRequiredItems() async throws {
        let transport = pagesTransport([
            WorkshopCatalog.itemAddress(id: "3900000103"): WorkshopSamplePages.itemPage(Sample.presetPage(), now: Sample.now),
            WorkshopCatalog.itemAddress(id: "3900000101"): WorkshopSamplePages.itemPage(Sample.itemPage(), now: Sample.now),
        ])
        let catalog = testCatalog(transport)
        #expect(try await catalog.presetBase(id: "3900000103") == WorkshopRequiredItem(workshopID: "3900000900", title: "Lighthouse base"))
        #expect(try await catalog.details(id: "3900000103").presetBaseID == "3900000900")
        #expect(try await catalog.presetBase(id: "3900000101") == nil)
        // The page of the preset was read once for both questions.
        #expect(transport.requests.count == 2)
    }

    @Test func theKeylessApiIsTheFallbackWhenThePageCannotBeUsed() async throws {
        var record = WorkshopFileDetails(workshopID: "3900000101", result: 1, fetchedAt: 0)
        record.title = "Quiet Harbour"
        record.description = "[h1]Tide[/h1]Low tide at the [b]quay[/b].\r\n[list][*]Lamps[/list]"
        record.fileSize = 6_412_300
        record.previewURL = Sample.preview(1)
        record.timeCreated = 1_626_280_003
        record.timeUpdated = 1_626_366_403
        record.tags = ["Scene", "Everyone", "Approved"]
        record.creator = Sample.creator
        record.subscriptions = 48_210
        record.favorited = 1_934
        record.views = 7_316
        record.hcontentFile = "4200000000000000123"
        let reply = WorkshopSamplePages.fileDetailsReply([record])
        // The item page lost its title block: its format changed.
        let broken = WorkshopSamplePages.itemPage(Sample.itemPage(), now: Sample.now, omit: ["title"])
        let transport = pagesTransport([WorkshopCatalog.itemAddress(id: "3900000101"): broken], api: { _ in Data(reply.utf8) })
        let catalog = testCatalog(transport)
        let details = try await catalog.details(id: "3900000101")
        #expect(details.source == .api && details.valuesAreExact)
        #expect(details.pageProblem?.hasPrefix("format-changed: item page: no title") == true)
        #expect(details.title == "Quiet Harbour" && details.descriptionText == "Tide\nLow tide at the quay.\n\u{2022} Lamps")
        #expect(details.fileSize == 6_412_300 && details.timeCreated == 1_626_280_003 && details.hcontentFile == "4200000000000000123")
        #expect(details.previews == [Sample.preview(1)] && details.requiredItems.isEmpty && details.tagGroups.isEmpty)
        #expect(details.creator == Sample.creator && details.ratingStars == nil)
        // One GET of the page, one POST to the API with the count and the id and nothing else.
        #expect(transport.requests.map(\.kind) == [.page, .api])
        let post = transport.requests[1]
        #expect(post.method == "POST" && post.url.absoluteString == "https://api.steampowered.com/ISteamRemoteStorage/GetPublishedFileDetails/v1/")
        #expect(post.form == [WorkshopRequest.Field("itemcount", "1"), WorkshopRequest.Field("publishedfileids[0]", "3900000101")])
        // The answer is kept for ten minutes like a page.
        #expect(try await catalog.details(id: "3900000101").fromCache)
        #expect(transport.requests.count == 2)
        // The page alone, without the fallback, reports the changed format.
        guard case .formatChanged? = await catalogError({ _ = try await catalog.itemPage(id: "3900000101") }) else {
            Issue.record("the page itself is format-changed")
            return
        }
    }

    @Test func aRemovedFileIsGoneAndAFailureOfBothIsThePagesError() async throws {
        let gone = WorkshopSamplePages.fileDetailsReply([WorkshopFileDetails(workshopID: "3900000404", result: 9, fetchedAt: 0)])
        let transport = pagesTransport([WorkshopCatalog.itemAddress(id: "3900000404"): WorkshopSamplePages.errorPage()], api: { _ in Data(gone.utf8) })
        let catalog = testCatalog(transport)
        #expect(await catalogError({ _ = try await catalog.details(id: "3900000404") }) == .gone("3900000404"))
        #expect(transport.requests.map(\.kind) == [.page, .api])

        // Steam answers the page of a file that does not exist with HTTP 500 (seen live): the API settles it.
        let absent = WorkshopMemoryTransport { request in
            if request.kind == .api { return Data(gone.utf8) }
            throw WorkshopCatalogError.unavailable("page steamcommunity.com/sharedfiles/filedetails: HTTP 500 (after 2 attempts)")
        }
        #expect(await catalogError({ _ = try await testCatalog(absent).details(id: "3900000404") }) == .gone("3900000404"))
        #expect(absent.requests.map(\.kind) == [.page, .api])

        // The page's format changed and the API does not answer: the first problem is reported.
        let silent = pagesTransport([WorkshopCatalog.itemAddress(id: "3900000101"): "<html></html>"], api: { _ in throw WorkshopCatalogError.unavailable("api down") })
        guard case .formatChanged? = await catalogError({ _ = try await testCatalog(silent).details(id: "3900000101") }) else {
            Issue.record("the page's error should be reported")
            return
        }
        // The servers are down for both.
        let down = WorkshopMemoryTransport { _ in throw WorkshopCatalogError.unavailable("down") }
        guard case .unavailable? = await catalogError({ _ = try await testCatalog(down).details(id: "3900000101") }) else {
            Issue.record("unavailable should be reported")
            return
        }
        // The API answers for the file, but it is a collection or another application's.
        var collection = WorkshopFileDetails(workshopID: "3900000101", result: 1, fetchedAt: 0)
        collection.creatorAppID = 766
        let collectionReply = WorkshopSamplePages.fileDetailsReply([collection])
        let asCollection = pagesTransport([:], api: { _ in Data(collectionReply.utf8) })
        guard case .invalid? = await catalogError({ _ = try await testCatalog(asCollection).details(id: "3900000101") }) else {
            Issue.record("a collection is invalid")
            return
        }
        // Something that is not an id is never sent.
        let unused = pagesTransport([:])
        guard case .invalid? = await catalogError({ _ = try await testCatalog(unused).details(id: "12; DROP") }) else {
            Issue.record("not an id")
            return
        }
        guard case .invalid? = await catalogError({ _ = try await testCatalog(unused).fileDetails(ids: ["1", "x"]) }) else {
            Issue.record("not an id")
            return
        }
        #expect(unused.requests.isEmpty)
    }

    @Test func anAuthorsFilesAreOneGetPerPage() async throws {
        let address = WorkshopCatalog.authorAddress(steamID: Sample.creator, page: 1)
        let transport = pagesTransport([address: WorkshopSamplePages.authorPage(Sample.authorPage())])
        let catalog = testCatalog(transport)
        let page = try await catalog.author(steamID: Sample.creator)
        #expect(page.items.count == 2 && page.totalCount == 87 && page.steamID == Sample.creator && !page.fromCache)
        #expect(try await catalog.author(steamID: Sample.creator).fromCache)
        #expect(transport.requests.map(\.url.absoluteString) == [address])
        guard case .invalid? = await catalogError({ _ = try await catalog.author(steamID: "harbourlights") }) else {
            Issue.record("only a public id of 17 digits names an author")
            return
        }
        #expect(transport.requests.count == 1)
    }

    @Test func picturesComeFromThePictureHostsOnly() async throws {
        let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2, 3])
        let transport = WorkshopMemoryTransport { request in
            request.url.path.contains("broken") ? Data("<html>not a picture</html>".utf8) : png
        }
        let catalog = testCatalog(transport)
        let address = WorkshopCatalog.thumbnailAddress(Sample.preview(1))
        let picture = try await catalog.picture(address: address)
        #expect(picture.data == png && picture.fileExtension == "png")
        #expect(try await catalog.picture(address: address) == picture)
        #expect(transport.requests.count == 1 && transport.requests[0].kind == .picture && transport.requests[0].method == "GET")
        for foreign in ["https://pictures.example.org/a.png", "http://images.steamusercontent.com/ugc/1/A/", "https://steamusercontent.com.example.org/a.png",
                        "https://notsteamstatic.com/a.png", "file:///etc/hosts", "https://steamcommunity.com/a.png"] {
            guard case .refused? = await catalogError({ _ = try await catalog.picture(address: foreign) }) else {
                Issue.record("\(foreign) should be refused")
                continue
            }
        }
        #expect(transport.requests.count == 1)
        guard case .unavailable? = await catalogError({ _ = try await catalog.picture(address: "https://cdn.akamai.steamstatic.com/broken.png") }) else {
            Issue.record("a reply that is no image is unavailable")
            return
        }
        #expect(try await catalog.picture(address: "https://steamuserimages-a.akamaihd.net/ugc/1/B/").fileExtension == "png")
    }
}

// MARK: What the library keeps

@Suite struct WorkshopStoreTests {
    @Test func aTileAndItsDetailsFillTheSevenFieldsOfSchemaSeven() async throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try makeStore(scratch)
        let tile = Sample.tiles[0]
        try store.saveWorkshop(items: [tile], fetchedAt: 100)
        var stored = try #require(try store.metadata(workshopID: tile.workshopID))
        #expect(stored.title == "Quiet Harbour" && stored.status == .available && stored.fetchedAt == 100)
        #expect(stored.hcontentFile == tile.hcontentFile && stored.starRating == 5 && stored.totalVotes == 1288 && stored.numComments == 17)
        #expect(stored.numChildren == 12 && stored.authorName == "Harbour Lights" && stored.shortDescription == "A short text about Quiet Harbour.")
        #expect(stored.fileSize == 6_412_300 && stored.timeCreated == 1_626_280_003 && stored.description == nil)

        // The details of the page add the description; its rounded size and minutes do not replace the exact values.
        let transport = pagesTransport([WorkshopCatalog.itemAddress(id: tile.workshopID): WorkshopSamplePages.itemPage(Sample.itemPage(), now: Sample.now)])
        let details = try await testCatalog(transport).details(id: tile.workshopID)
        try store.saveWorkshop(details: details)
        stored = try #require(try store.metadata(workshopID: tile.workshopID))
        #expect(stored.description == "Low tide at dusk.\nThe lamps can be switched off.")
        #expect(stored.fileSize == 6_412_300 && stored.timeCreated == 1_626_280_003)
        // The page names an update later than the stored one: that is news, to the minute.
        #expect(stored.timeUpdated == 1_794_267_660)
        #expect(stored.hcontentFile == tile.hcontentFile && stored.shortDescription == "A short text about Quiet Harbour.")
        #expect(stored.numComments == 17 && stored.numChildren == 12 && stored.starRating == 5)

        // A file the library never saw takes the page's rounded values.
        var other = Sample.itemPage("3900000150", title: "Elsewhere")
        other.ratingStars = nil
        try store.saveWorkshop(details: WorkshopItemDetails(page: other, fetchedAt: 200))
        let fresh = try #require(try store.metadata(workshopID: "3900000150"))
        #expect(fresh.fileSize == 6_412_300 && fresh.starRating == -1 && fresh.title == "Elsewhere")
    }

    @Test func resultNineKeepsTheTitleAndMarksAWantedSubscriptionGone() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try makeStore(scratch)
        try store.saveWorkshop(items: [Sample.tiles[0]], fetchedAt: 100)
        // Nobody subscribed: only the metadata changes.
        #expect(try store.noteWorkshopGone(workshopID: Sample.tiles[0].workshopID, fetchedAt: 300) == false)
        let stored = try #require(try store.metadata(workshopID: Sample.tiles[0].workshopID))
        #expect(stored.result == 9 && stored.status == .unavailable && stored.title == "Quiet Harbour" && stored.fetchedAt == 300)
        #expect(try store.subscription(workshopID: Sample.tiles[0].workshopID) == nil)

        // A subscription that only a wanted list names, without files: gone.
        try store.saveWantedList(name: "subs", kind: .subscriptions, source: "test", declaredTotal: nil, entries: [WantedEntry(workshopID: "3900000301", title: "Once wanted")], append: false)
        _ = try store.syncClient(FakeSteam(in: scratch).client().snapshot())
        #expect(try store.subscription(workshopID: "3900000301")?.state == .subscribed)
        #expect(try store.noteWorkshopGone(workshopID: "3900000301"))
        #expect(try store.subscription(workshopID: "3900000301")?.state == .gone)
        #expect(throws: LibraryError.self) { _ = try store.noteWorkshopGone(workshopID: "abc") }
    }
}
