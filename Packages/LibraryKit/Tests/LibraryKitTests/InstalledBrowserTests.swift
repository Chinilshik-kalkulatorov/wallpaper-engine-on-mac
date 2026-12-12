import Foundation
import Testing
import WEKit
@testable import LibraryKit

// Schema 8 (round 2 of 1.0.0): the tab «Установлено» as Wallpaper Engine keeps it.

@Suite struct InstalledFilterTests {
    /// `general.browser.filterinfo.installed` as Wallpaper Engine 2.8.42 writes it for a fresh
    /// installation: the members and their names, written here by hand.
    static let windowsDefault = """
        {"categorytags":{"Preset":true,"Wallpaper":true},"descending":false,\
        "ratingtags":{"Everyone":true,"Mature":true,"Questionable":true},\
        "resolutiontags":{"1280 x 720":true,"1366 x 768":true,"1920 x 1080":true,"2560 x 1440":true,"3840 x 2160":true,\
        "Dual 3840 x 1080":true,"Dual 5120 x 1440":true,"Dual 7680 x 2160":true,"Dual Standard Definition":true,"Dynamic resolution":true,\
        "Other resolution":true,"Portrait 1080 x 1920":true,"Portrait 1440 x 2560":true,"Portrait 2160 x 3840":true,"Portrait 720 x 1280":true,\
        "Portrait Standard Definition":true,"Standard Definition":true,"Triple 11520 x 2160":true,"Triple 4096 x 768":true,\
        "Triple 5760 x 1080":true,"Triple 7680 x 1440":true,"Triple Standard Definition":true,"Ultrawide 2560 x 1080":true,\
        "Ultrawide 3440 x 1440":true,"Ultrawide Standard Definition":true},"sort":"name",\
        "sourcetags":{"Local":true,"Official":true,"Workshop":true},\
        "tags":{"Abstract":true,"Animal":true,"Anime":true,"CGI":true,"Cartoon":true,"Cyberpunk":true,"Fantasy":true,"Game":true,"Girls":true,\
        "Guys":true,"Landscape":true,"MMD":true,"Medieval":true,"Memes":true,"Music":true,"Nature":true,"Pixel art":true,"Relaxing":true,\
        "Retro":true,"Sci-Fi":true,"Sports":true,"Technology":true,"Television":true,"Unspecified":true,"Vehicle":true},"type":"",\
        "typetags":{"Application":true,"Scene":true,"Video":true,"Web":true},"utilitytags":{}}
        """

    static func tree(_ json: String) throws -> JSONValue { try JSONValue.parse(json) }

    @Test func theDefaultStateIsWallpaperEnginesOwnObject() throws {
        #expect(try Self.tree(InstalledFilter.defaultJSON) == Self.tree(Self.windowsDefault))
        #expect(!InstalledFilter.defaultJSON.contains("'") && !InstalledFilter.defaultJSON.contains("\n"))
        let fresh = InstalledFilter()
        #expect(fresh.sort == .name && !fresh.descending && fresh.type.isEmpty && !fresh.isFiltering && fresh.utilitytags.isEmpty)
        #expect(InstalledFilter.Group.categorytags.names == ["Wallpaper", "Preset"] && InstalledFilter.Group.typetags.names == ["Scene", "Video", "Web", "Application"])
        #expect(InstalledFilter.Group.ratingtags.names == ["Everyone", "Questionable", "Mature"] && InstalledFilter.Group.sourcetags.names == ["Official", "Workshop", "Local"])
        #expect(InstalledFilter.Group.resolutiontags.names.count == 25 && InstalledFilter.Group.tags.names.count == 25 && InstalledFilter.Group.tags.names.last == "Unspecified")
        #expect(InstalledFilter.Group.presencetags.names == ["Downloaded", "Missing"])
        #expect(InstalledFilter.Sort.allCases.map(\.rawValue) == ["name", "rating", "favorite", "filesize", "subscriptiondate", "updatedate"])
        // Reading Wallpaper Engine's text gives the same state, and writing it gives the same object.
        #expect(try InstalledFilter(json: Self.windowsDefault) == fresh)
        #expect(try Self.tree(InstalledFilter(json: Self.windowsDefault).json) == Self.tree(Self.windowsDefault))
    }

    @Test func aChangedStateRoundTripsInWallpaperEnginesShape() throws {
        var filter = InstalledFilter()
        filter.sort = .subscriptiondate
        filter.descending = true
        filter.tags["Anime"] = false
        filter.ratingtags["Mature"] = false
        filter[.typetags]["Application"] = false
        filter.resolutiontags["Other resolution"] = false
        filter.utilitytags["Approved"] = 1
        filter.presencetags["Missing"] = false
        #expect(filter.isFiltering && !filter.isOn(.tags, "Anime") && filter.isOn(.tags, "Music") && filter.isOn(.tags, "No such tag"))
        let object = try #require(try Self.tree(filter.json).objectValue)
        #expect(object["sort"] == .string("subscriptiondate") && object["descending"] == .bool(true) && object["type"] == .string(""))
        #expect(object["tags"]?["Anime"] == .bool(false) && object["tags"]?["Music"] == .bool(true) && object["tags"]?.objectValue?.count == 25)
        #expect(object["ratingtags"]?["Mature"] == .bool(false) && object["typetags"]?["Application"] == .bool(false))
        #expect(object["utilitytags"] == .object(JSONObject([("Approved", .int(1))])))
        // Driftglass's own group is written only when it hides something.
        #expect(object["presencetags"] == .object(JSONObject([("Downloaded", .bool(true)), ("Missing", .bool(false))])))
        #expect(try InstalledFilter(json: filter.json) == filter)
        #expect(try Self.tree(InstalledFilter().json).objectValue?["presencetags"] == nil)

        // «Сбросить фильтры» keeps the order; a start forgets the utility tags.
        let reset = filter.resettingFilters()
        #expect(!reset.isFiltering && reset.sort == .subscriptiondate && reset.descending && reset.tags == InstalledFilter().tags)
        #expect(filter.clearingUtilityTags().utilitytags.isEmpty && filter.clearingUtilityTags().tags["Anime"] == false)
        // As an Encodable it is the same object.
        let encoded = try JSONEncoder().encode(filter)
        #expect(try JSONValue.parse(encoded).serialized(pretty: false, sortedKeys: true) == Self.tree(filter.json).serialized(pretty: false, sortedKeys: true))
    }

    @Test func readingIsForgivingInsideTheObjectAndStrictAboutTheObject() throws {
        // Members of the wrong type read as defaults; a box that is missing is on; an unknown
        // order is by name; unknown members and unknown boxes are kept.
        let odd = """
            {"sort":"MostLoved","descending":"yes","type":7,"tags":{"Anime":false,"Brand new":false,"Music":"no","Nature":12},
             "typetags":[1,2],"ratingtags":null,"utilitytags":{"Approved":true,"Customizable":2,"Audio responsive":9,"X":"1"},
             "futureThing":{"a":[1,2,{"b":null}]},"filterTitle":true}
            """
        let filter = try InstalledFilter(json: odd)
        #expect(filter.sort == .name && filter.descending && filter.type.isEmpty)
        #expect(filter.tags["Anime"] == false && filter.tags["Brand new"] == false && filter.tags["Music"] == false && filter.tags["Nature"] == true)
        #expect(filter.tags.count == 26 && filter.typetags == InstalledFilter().typetags && filter.ratingtags == InstalledFilter().ratingtags)
        #expect(filter.utilitytags == ["Approved": 1, "Customizable": 2, "X": 1])
        let written = try #require(try Self.tree(filter.json).objectValue)
        #expect(written["futureThing"] == (try Self.tree(odd))["futureThing"] && written["filterTitle"] == .bool(true))
        #expect(written["tags"]?["Brand new"] == .bool(false))
        #expect(try InstalledFilter(json: filter.json) == filter)

        // Not an object, not JSON, too large, too deep, too many values.
        for bad in ["[1]", "\"sort\"", "12", "null", "", "{", "{\"sort\":}", String(repeating: "[", count: 200_000)] {
            #expect(libraryError { _ = try InstalledFilter(json: bad) }?.kind == "invalid", "\(bad.prefix(20))")
        }
        let huge = "{\"type\":\"" + String(repeating: "x", count: InstalledFilter.maximumBytes) + "\"}"
        #expect(libraryError { _ = try InstalledFilter(json: huge) }?.kind == "invalid")
        // Many unknown members and boxes are cut, not kept without end.
        let many = "{" + (0..<2000).map { "\"m\($0)\":1" }.joined(separator: ",") + ",\"tags\":{" + (0..<1000).map { "\"t\($0)\":false" }.joined(separator: ",") + "}}"
        let cut = try InstalledFilter(json: many)
        #expect(cut.others.count == 32 && cut.tags.count <= 25 + 256 && cut.json.utf8.count < InstalledFilter.maximumBytes)
    }

    static func facts(_ key: String, kind: String = "scene", origin: ItemOrigin = .workshop, rating: String? = "Everyone", tags: [String] = [],
                      present: Bool = true, favourite: Bool = false, size: Int64 = 0, score: Double? = nil, subscribed: Int64 = 0, updated: Int64 = 0,
                      title: String? = nil, baseKind: String? = nil, audio: Bool = false, customizable: Bool = false) -> InstalledFacts {
        InstalledFacts(key: key, title: title ?? key, kind: kind, baseKind: baseKind, origin: origin, rating: rating, tags: tags, filesPresent: present,
                       isFavourite: favourite, sizeBytes: size, starRating: score, subscribedAt: subscribed, updatedAt: updated, audioResponsive: audio,
                       customizable: customizable)
    }

    @Test func aBoxThatIsOffHidesTheWallpapersThatCarryItsTag() {
        let scene = Self.facts("scene", tags: ["Anime", "1920 x 1080"])
        let video = Self.facts("video", kind: "video", rating: "Mature", tags: ["Nature"])
        let web = Self.facts("web", kind: "web", origin: .local, rating: nil)
        let stock = Self.facts("stock", origin: .stock, rating: nil, tags: ["Abstract"])
        let preset = Self.facts("preset", kind: "preset", tags: ["Anime"], baseKind: "web")
        let orphan = Self.facts("orphan", kind: "preset")
        let placeholder = Self.facts("placeholder", kind: "unknown", rating: nil, present: false)
        let all = [scene, video, web, stock, preset, orphan, placeholder]
        func shown(_ change: (inout InstalledFilter) -> Void) -> [String] {
            var filter = InstalledFilter()
            change(&filter)
            return all.filter(filter.accepts).map(\.key)
        }
        #expect(shown { _ in } == all.map(\.key))
        // «Тип»: a preset falls under the type of its wallpaper; a kind that is not known is never hidden.
        #expect(shown { $0.typetags["Scene"] = false } == ["video", "web", "preset", "orphan", "placeholder"])
        #expect(shown { $0.typetags["Web"] = false } == ["scene", "video", "stock", "orphan", "placeholder"])
        // «Обои; Пресет».
        #expect(shown { $0.categorytags["Preset"] = false } == ["scene", "video", "web", "stock", "placeholder"])
        #expect(shown { $0.categorytags["Wallpaper"] = false } == ["preset", "orphan"])
        // «Возрастной рейтинг»: stock and own files without one count as Everyone; a Workshop row without one has none.
        #expect(shown { $0.ratingtags["Everyone"] = false } == ["video", "placeholder"])
        #expect(shown { $0.ratingtags["Mature"] = false } == ["scene", "web", "stock", "preset", "orphan", "placeholder"])
        // «Источник».
        #expect(shown { $0.sourcetags["Workshop"] = false } == ["web", "stock"])
        #expect(shown { $0.sourcetags["Official"] = false; $0.sourcetags["Local"] = false } == ["scene", "video", "preset", "orphan", "placeholder"])
        // «Метки» and «Разрешение»: a wallpaper without a tag of the group is not hidden by it.
        #expect(shown { $0.tags["Anime"] = false } == ["video", "web", "stock", "orphan", "placeholder"])
        #expect(shown { $0.tags["anime"] = false } == ["video", "web", "stock", "orphan", "placeholder"])
        #expect(shown { $0.resolutiontags["1920 x 1080"] = false } == ["video", "web", "stock", "preset", "orphan", "placeholder"])
        #expect(shown { for name in InstalledFilter.Group.tags.names { $0.tags[name] = false } } == ["web", "orphan", "placeholder"])
        // «Загруженные / Не загруженные».
        #expect(shown { $0.presencetags["Missing"] = false } == ["scene", "video", "web", "stock", "preset", "orphan"])
        #expect(shown { $0.presencetags["Downloaded"] = false } == ["placeholder"])
    }

    @Test func showOnlyAsksForATag() {
        let approved = Self.facts("approved", tags: ["Approved", "Audio responsive"])
        let sound = Self.facts("sound", audio: true)
        let custom = Self.facts("custom", customizable: true)
        let plain = Self.facts("plain")
        let all = [approved, sound, custom, plain]
        func shown(_ tags: [String: Int]) -> [String] {
            var filter = InstalledFilter()
            filter.utilitytags = tags
            return all.filter(filter.accepts).map(\.key)
        }
        #expect(shown(["Approved": 1]) == ["approved"])
        #expect(shown(["Audio responsive": 1]) == ["approved", "sound"])
        #expect(shown(["Customizable": 1]) == ["custom"])
        #expect(shown(["Approved": 2]) == ["sound", "custom", "plain"])
        #expect(shown(["Approved": 0]) == all.map(\.key))
        #expect(shown(["Approved": 1, "Customizable": 1]).isEmpty)
    }

    /// 1.1.1 touch-up (2026-12-11): a hyphen or an apostrophe does not put a wallpaper before
    /// every other name; quotes and brackets keep their place before the letters (invented titles).
    @Test func theNameOrderPassesOverHyphensAndApostrophes() {
        let titles = ["-Tomoe Rei [ some game ] - 4K", "\"Quiet Harbour\"", "(2019) Orchard", "[4k] NeonCity", "Amber Field",
                      "'Twas a night", "Tangerine", "Zebra", "— Dash first"]
        var filter = InstalledFilter()
        filter.sort = .name
        let order = filter.ordered(titles.enumerated().map { Self.facts("k\($0.offset)", title: $0.element) }).map(\.title)
        #expect(order == ["\"Quiet Harbour\"", "(2019) Orchard", "[4k] NeonCity", "Amber Field", "— Dash first", "Tangerine",
                          "-Tomoe Rei [ some game ] - 4K", "'Twas a night", "Zebra"], "\(order)")
        #expect(InstalledFilter.sortingTitle(" -Tomoe - 4K ") == "Tomoe  4K")
        // Digits on both sides of a hyphen stay apart: «1920-1080» is not the number 19201080.
        #expect(InstalledFilter.sortingTitle("Clock 1920-1080") == "Clock 1920 1080")
        let numbers = filter.ordered([Self.facts("a", title: "Clock 1920-1080"), Self.facts("b", title: "Clock 300")]).map(\.title)
        #expect(numbers == ["Clock 300", "Clock 1920-1080"], "\(numbers)")
    }

    @Test func theSixOrdersAndTheirDirection() {
        let a = Self.facts("a", favourite: true, size: 10, score: 3, subscribed: 300, updated: 30, title: "яблоко")
        let b = Self.facts("b", size: 30, score: nil, subscribed: 100, updated: 20, title: "Арбуз")
        let c = Self.facts("c", favourite: true, size: 20, score: 5, subscribed: 200, updated: 10, title: "banana 10")
        let d = Self.facts("d", size: 20, score: nil, subscribed: 200, updated: 40, title: "Banana 9")
        func order(_ sort: InstalledFilter.Sort, descending: Bool = false) -> [String] {
            var filter = InstalledFilter()
            filter.sort = sort
            filter.descending = descending
            return filter.ordered([d, c, b, a]).map(\.key)
        }
        // By name as a Russian interface orders names (the app's own order since 0.2): Cyrillic
        // before Latin, case ignored, numbers by value; descending turns it round.
        #expect(order(.name) == ["b", "a", "d", "c"] && order(.name, descending: true) == ["c", "d", "a", "b"])
        // Favourites first; ties by name.
        #expect(order(.favorite) == ["a", "c", "b", "d"] && order(.favorite, descending: true) == ["b", "d", "a", "c"])
        // The largest first.
        #expect(order(.filesize) == ["b", "d", "c", "a"] && order(.filesize, descending: true) == ["a", "d", "c", "b"])
        // The newest subscription first; the newest update first.
        #expect(order(.subscriptiondate) == ["a", "d", "c", "b"] && order(.subscriptiondate, descending: true) == ["b", "d", "c", "a"])
        #expect(order(.updatedate) == ["d", "a", "b", "c"] && order(.updatedate, descending: true) == ["c", "b", "a", "d"])
        // The best first; a wallpaper without a score comes after those with one in both directions.
        #expect(order(.rating) == ["c", "a", "b", "d"] && order(.rating, descending: true) == ["a", "c", "b", "d"])
    }
}

@Suite struct InstalledListingTests {
    /// A library of rows: Workshop scenes with Workshop records, a stock video, an own page, a
    /// preset of the first scene and a subscription without files.
    func library(_ scratch: Scratch) throws -> LibraryStore {
        let store = try makeStore(scratch)
        try store.locked {
            func item(_ key: String, origin: String, kind: String, title: String, tags: String, rating: String?, present: Bool, size: Int64, added: Int64,
                      dependency: String? = nil, summary: String? = nil) throws {
                try store.database.run("""
                    INSERT INTO items(key, origin, workshop_id, kind, title, tags, content_rating, files_present, size_bytes, dependency, scan_summary, added_at, updated_at)
                    VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """, [.text(key), .text(origin), origin == "workshop" ? .text(key) : .null, .text(kind), .text(title), .text(tags), .optional(rating),
                          .bool(present), .integer(size), .optional(dependency), .optional(summary), .integer(added), .integer(added)])
            }
            try item("3000000001", origin: "workshop", kind: "scene", title: "Rain harbour", tags: "[\"Anime\"]", rating: "Everyone", present: true, size: 300, added: 10,
                     summary: "{\"supportsAudioProcessing\":true,\"propertyCount\":4}")
            try item("3000000002", origin: "workshop", kind: "video", title: "city lights", tags: "[\"Nature\"]", rating: "Mature", present: true, size: 900, added: 20,
                     summary: "not json")
            try item("3000000003", origin: "workshop", kind: "preset", title: "Rain harbour at night", tags: "[]", rating: nil, present: true, size: 5, added: 30,
                     dependency: "3000000001")
            try item("3000000004", origin: "workshop", kind: "unknown", title: "", tags: "[]", rating: nil, present: false, size: 0, added: 40)
            try item("stock-deep_space", origin: "stock", kind: "video", title: "Deep space", tags: "[]", rating: nil, present: true, size: 50, added: 1)
            try item("local-page", origin: "local", kind: "web", title: "Моя страница", tags: "[]", rating: nil, present: true, size: 7, added: 50)
            try store.database.run("INSERT INTO favourites(item_key, position, added_at) VALUES('3000000002', 1, 1)")
            try store.database.run("INSERT INTO subscriptions(workshop_id, state, time_subscribed, last_seen, source) VALUES('3000000001', 'subscribed', 5000, 1, 'client')")
        }
        var first = WorkshopFileDetails(workshopID: "3000000001", result: 1, fetchedAt: 1)
        first.tags = ["Scene", "Anime", "1920 x 1080", "Approved", "Everyone"]
        first.starRating = 4.5
        first.timeUpdated = 900
        var second = WorkshopFileDetails(workshopID: "3000000002", result: 1, fetchedAt: 1)
        second.tags = ["Video", "Nature", "3840 x 2160"]
        second.starRating = -1
        second.timeUpdated = 100
        var gone = WorkshopFileDetails(workshopID: "3000000004", result: 9, fetchedAt: 1)
        gone.starRating = 5
        gone.timeUpdated = 99_999
        try store.saveMetadata([first, second, gone])
        try store.rebuildSearchIndex()
        return store
    }

    @Test func theFactsComeFromTheWallpaperAndTheWorkshop() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try library(scratch)
        let facts = Dictionary(uniqueKeysWithValues: try store.installedFacts().map { ($0.key, $0) })
        #expect(facts.count == 6)
        let scene = try #require(facts["3000000001"])
        #expect(scene.tags == ["Anime", "Scene", "1920 x 1080", "Approved", "Everyone"] && scene.starRating == 4.5 && scene.updatedAt == 900)
        #expect(scene.subscribedAt == 5000 && scene.audioResponsive && scene.customizable && scene.typeTag == "Scene" && scene.sourceTag == "Workshop")
        let video = try #require(facts["3000000002"])
        // -1 is "not rated yet": no score. A summary that is not JSON reads as nothing.
        #expect(video.starRating == nil && video.isFavourite && video.subscribedAt == 20 && !video.audioResponsive && !video.customizable && video.ratingTag == "Mature")
        let preset = try #require(facts["3000000003"])
        #expect(preset.category == "Preset" && preset.baseKind == "scene" && preset.typeTag == "Scene" && preset.ratingTag == nil)
        // A record of a file that is gone from the Workshop says nothing about score or update time.
        let placeholder = try #require(facts["3000000004"])
        #expect(placeholder.tags.isEmpty && placeholder.starRating == nil && placeholder.updatedAt != 99_999 && !placeholder.filesPresent && placeholder.typeTag == nil)
        #expect(facts["stock-deep_space"]?.sourceTag == "Official" && facts["stock-deep_space"]?.ratingTag == "Everyone")
        #expect(facts["local-page"]?.sourceTag == "Local" && facts["local-page"]?.typeTag == "Web")
    }

    @Test func aWallpaperForAPortraitDisplayIsNotListedButKept() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try library(scratch)
        // 1.1.1 touch-up (the owner's word): a phone wallpaper is hidden everywhere; its files stay.
        var phone = WorkshopFileDetails(workshopID: "3000000002", result: 1, fetchedAt: 2)
        phone.tags = ["Video", "Nature", "Portrait 1080 x 1920"]
        try store.saveMetadata([phone])
        let facts = try store.installedFacts()
        #expect(facts.count == 6 && facts.first { $0.key == "3000000002" }?.isPortrait == true && facts.filter(\.isPortrait).count == 1)
        let listing = try store.installedListing(InstalledQuery())
        #expect(!listing.items.map(\.key).contains("3000000002") && listing.totalCount == 5 && listing.filteredCount == 5, "\(listing.items.map(\.key))")
        #expect(try store.installedListing(InstalledQuery(text: "city")).filteredCount == 0)
        #expect(WorkshopFilterDefaults.isPortrait("Portrait Standard Definition") && !WorkshopFilterDefaults.isPortrait("1920 x 1080"))
        // Review fix: a file gone from the Workshop keeps its portrait mark, and stays hidden: it
        // was a phone wallpaper (result 1, its tags), then its author deleted it (result 9).
        var listed = WorkshopFileDetails(workshopID: "3000000004", result: 1, fetchedAt: 3)
        listed.tags = ["Scene", "Portrait 720 x 1280"]
        try store.saveMetadata([listed])
        try store.saveMetadata([WorkshopFileDetails(workshopID: "3000000004", result: 9, fetchedAt: 4)])
        let after = try store.installedFacts()
        #expect(after.first { $0.key == "3000000004" }?.isPortrait == true && after.first { $0.key == "3000000004" }?.starRating == nil)
        #expect(try store.installedListing(InstalledQuery()).totalCount == 4)
        // The hidden Portrait boxes make no filter, here and in the Workshop's.
        var filter = InstalledFilter()
        filter.resolutiontags["Portrait 1080 x 1920"] = false
        #expect(!filter.isFiltering)
        filter.resolutiontags["1920 x 1080"] = false
        #expect(filter.isFiltering)
        var workshop = WorkshopFilter.defaults
        workshop.set("Portrait 1080 x 1920", in: .resolution, on: false)
        #expect(!workshop.isFiltered && workshop.excludedTags(ageGateConfirmed: true) == WorkshopFilter.defaults.excludedTags(ageGateConfirmed: true))
    }

    @Test func aSavedPlaylistIsAPlaceAndItsWallpapersLeaveTheMainOne() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try library(scratch)
        // 1.1.1 touch-up (the owner's word): a wallpaper put into a playlist leaves «Главная»; it
        // can be in two playlists; «Все обои» keeps everything.
        _ = try store.createPlaylist(name: "Море")
        _ = try store.addToPlaylist(.saved("Море"), keys: ["3000000001", "stock-deep_space"])
        _ = try store.createPlaylist(name: "Ночь")
        _ = try store.addToPlaylist(.saved("Ночь"), keys: ["stock-deep_space"])
        let main = try store.installedListing(InstalledQuery(outsidePlaylists: true))
        #expect(Set(main.items.map(\.key)) == ["3000000002", "3000000003", "3000000004", "local-page"] && main.totalCount == 4)
        let sea = try store.installedListing(InstalledQuery(playlist: "Море"))
        #expect(Set(sea.items.map(\.key)) == ["3000000001", "stock-deep_space"] && sea.totalCount == 2)
        #expect(try store.installedListing(InstalledQuery(playlist: "ночь")).items.map(\.key) == ["stock-deep_space"], "the case of a name does not count")
        #expect(try store.installedListing(InstalledQuery(playlist: "Нет такого")).totalCount == 0)
        #expect(try store.installedListing(InstalledQuery()).totalCount == 6)
        // A display's own playlist (the strip) takes nothing out of «Главная».
        _ = try store.addToPlaylist(.display("display-1"), keys: ["3000000002"])
        #expect(try store.installedListing(InstalledQuery(outsidePlaylists: true)).totalCount == 4)
        // Taken out of «Море», a wallpaper in no other playlist is back on «Главная».
        _ = try store.removeFromPlaylist(.saved("Море"), keys: ["3000000001", "stock-deep_space"])
        let after = try store.installedListing(InstalledQuery(outsidePlaylists: true))
        #expect(after.totalCount == 5 && after.items.map(\.key).contains("3000000001") && !after.items.map(\.key).contains("stock-deep_space"))
    }

    @Test func aPageShowsWhatTheStateLeavesInItsOrder() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try library(scratch)
        var listing = try store.installedListing(InstalledQuery())
        // By name: the untitled row first, then Cyrillic, then Latin.
        #expect(listing.items.map(\.key) == ["3000000004", "local-page", "3000000002", "stock-deep_space", "3000000001", "3000000003"])
        #expect(listing.filteredCount == 6 && listing.totalCount == 6 && listing.page == 1 && listing.pageCount == 1 && listing.perPage == 100)
        #expect(listing.ratedCount == 1 && !listing.isFiltering && listing.starRatings == ["3000000001": 4.5])
        #expect(listing.items[2].isFavourite && listing.items[2].title == "city lights")

        var filter = InstalledFilter()
        filter.resolutiontags["1920 x 1080"] = false
        filter.presencetags["Missing"] = false
        filter.sort = .filesize
        listing = try store.installedListing(InstalledQuery(filter: filter))
        // The Workshop's resolution tag hides the scene; its preset has no such tag of its own.
        #expect(listing.items.map(\.key) == ["3000000002", "stock-deep_space", "local-page", "3000000003"])
        #expect(listing.filteredCount == 4 && listing.totalCount == 6 && listing.isFiltering)

        // The search field and «Избранные» are of the moment.
        #expect(try store.installedListing(InstalledQuery(text: "rain")).items.map(\.key) == ["3000000001", "3000000003"])
        #expect(try store.installedListing(InstalledQuery(text: "страниц")).items.map(\.key) == ["local-page"])
        #expect(try store.installedListing(InstalledQuery(text: "3000000004")).items.map(\.key) == ["3000000004"])
        #expect(try store.installedListing(InstalledQuery(text: "\" OR 1=1 --")).filteredCount == 0)
        #expect(try store.installedListing(InstalledQuery(text: "   ")).filteredCount == 6)
        let favourites = try store.installedListing(InstalledQuery(favouritesOnly: true))
        #expect(favourites.items.map(\.key) == ["3000000002"] && favourites.totalCount == 6 && favourites.filteredCount == 1)
        // A collection is a list of its own: M counts the collection.
        try store.createCollection(name: "Ночь")
        try store.addToCollection(name: "Ночь", keys: ["3000000001", "local-page"])
        let night = try store.installedListing(InstalledQuery(collection: "Ночь"))
        #expect(night.items.map(\.key) == ["local-page", "3000000001"] && night.totalCount == 2)
        #expect(libraryError { _ = try store.installedListing(InstalledQuery(collection: "Нет")) }?.kind == "notFound")
        #expect(libraryError { _ = try store.installedListing(InstalledQuery(perPage: 75)) }?.kind == "invalid")
    }

    /// Bundle stage of round 2: «Размер файла» orders a wallpaper whose files are not here by the
    /// Workshop's size, the size its tile shows; one that is here by its own files.
    @Test func theSizeOrderUsesTheWorkshopsSizeForAWallpaperWithoutFiles() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try library(scratch)
        var first = WorkshopFileDetails(workshopID: "3000000001", result: 1, fetchedAt: 2)
        first.fileSize = 1
        var gone = WorkshopFileDetails(workshopID: "3000000004", result: 9, fetchedAt: 2)
        gone.fileSize = 4000
        try store.saveMetadata([first, gone])
        let facts = Dictionary(uniqueKeysWithValues: try store.installedFacts().map { ($0.key, $0) })
        #expect(facts["3000000004"]?.sizeBytes == 4000 && facts["3000000001"]?.sizeBytes == 300 && facts["3000000002"]?.sizeBytes == 900)
        var filter = InstalledFilter()
        filter.sort = .filesize
        // Not descending is the largest first (Wallpaper Engine's arrow ▲).
        #expect(try store.installedListing(InstalledQuery(filter: filter)).items.map(\.key).first == "3000000004")
        filter.descending = true
        #expect(try store.installedListing(InstalledQuery(filter: filter)).items.map(\.key).last == "3000000004")
    }

    @Test func pagesOfFiftyAHundredAndTwoHundred() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try makeStore(scratch)
        try addRows(store, (1...230).map { String(format: "p%03d", $0) })
        for (perPage, pages, last) in [(50, 5, 30), (100, 3, 30), (200, 2, 30)] {
            let first = try store.installedListing(InstalledQuery(perPage: perPage))
            #expect(first.items.count == perPage && first.pageCount == pages && first.filteredCount == 230 && first.items.first?.key == "p001")
            let end = try store.installedListing(InstalledQuery(page: pages, perPage: perPage))
            #expect(end.items.count == last && end.items.last?.key == "p230" && end.page == pages)
            // A page past the end is the last one; a page before the first is the first.
            #expect(try store.installedListing(InstalledQuery(page: 99, perPage: perPage)).page == pages)
            #expect(try store.installedListing(InstalledQuery(page: -3, perPage: perPage)).page == 1)
        }
        let second = try store.installedListing(InstalledQuery(page: 2, perPage: 50))
        #expect(second.items.first?.key == "p051" && second.items.last?.key == "p100")
        // An empty library has one empty page.
        var none = InstalledFilter()
        none.sourcetags["Workshop"] = false
        let empty = try store.installedListing(InstalledQuery(filter: none))
        #expect(empty.items.isEmpty && empty.pageCount == 1 && empty.page == 1 && empty.filteredCount == 0 && empty.totalCount == 230)
    }

    @Test func theStateIsStoredUnderWallpaperEnginesKeys() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try makeStore(scratch)
        #expect(try store.installedFilterInfo() == InstalledFilter.defaultJSON && store.tileSize() == .medium && store.resultsPerPage() == 100)
        var filter = InstalledFilter()
        filter.sort = .rating
        filter.descending = true
        filter.tags["Anime"] = false
        try store.setInstalledFilter(filter)
        try store.setTileSize(.large)
        try store.setResultsPerPage(200)
        let again = try makeStore(scratch)
        #expect(try again.installedFilter() == filter && again.tileSize() == .large && again.resultsPerPage() == 200)
        // The door of round 1 for `browser.` keys reads the same values.
        #expect(try again.browserValue("browser.viewiconsize") == "large" && again.browserValue("browser.resultsperpage") == "200")
        #expect(try again.browserValue("browser.filterinfo.installed") == filter.json)
        // As JSON: Wallpaper Engine's object in, the same state out.
        try store.setInstalledFilterInfo("{\"sort\":\"filesize\",\"tags\":{\"Music\":false}}")
        #expect(try store.installedFilter().sort == .filesize && store.installedFilter().tags["Music"] == false && store.installedFilter().tags["Anime"] == true)
        #expect(libraryError { try store.setInstalledFilterInfo("[]") }?.kind == "invalid")
        #expect(libraryError { try store.setResultsPerPage(75) }?.kind == "invalid")
        #expect(try store.installedFilter().sort == .filesize && store.resultsPerPage() == 200)
        // Stored values that cannot be read give the defaults instead of an error.
        try store.setBrowserValue("browser.filterinfo.installed", "{broken")
        try store.setBrowserValue("browser.viewiconsize", "huge")
        try store.setBrowserValue("browser.resultsperpage", "7")
        #expect(try store.installedFilter() == InstalledFilter() && store.tileSize() == .medium && store.resultsPerPage() == 100)
        #expect(TileSize.allCases.map(\.rawValue) == ["small", "medium", "large"] && InstalledPageSize.choices == [50, 100, 200])
    }
}
