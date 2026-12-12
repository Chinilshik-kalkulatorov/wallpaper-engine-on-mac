import Foundation
import Testing
import LibraryCLI
@testable import LibraryKit

// Regression tests for the review of round 3 (2026-12-02): «Обновлять автоматически» in every
// importer, the author page loop, Asset tiles in the rows, the age gate for files without
// details, rules and hot keys of a removed item, large collection replies, the agent's rule name
// and the collections row's exclusions. Every value is invented; no request leaves the process
// and no real Steam folder is read.

/// A value the transport closure of a test can change between calls.
final class TestBox<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value
    init(_ value: Value) { stored = value }
    var value: Value {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}

@Suite struct RoundThreeReviewTests {
    // MARK: «Обновлять автоматически» off holds the client's update in every importer

    @Test func automaticUpdatesOffHoldsTheClientsUpdateInTheCommandLineImporters() async throws {
        let harness = Harness()
        defer { harness.scratch.remove() }
        let steam = harness.steam
        let store = try makeStore(harness.scratch, options: steam.storeOptions(free: 500 * ByteCount.gibibyte))
        steam.makeRow()
        let id = "2900000961"
        makeVideoItem(at: steam.workshopFolder(id), title: "First", payloadBytes: 1000)
        steam.writeClientManifest([.init(id: id, manifest: "5000000000000000011")])
        var session = ClientWorkshopSession(store: store, client: steam.client())
        _ = try session.pass(requireStable: false)
        #expect(try store.item(key: id)?.installedManifest == "5000000000000000011")

        #expect((await harness.run("updates", "auto", "off")).exitCode == 0)
        #expect(try !store.automaticUpdates())
        makeVideoItem(at: steam.workshopFolder(id), title: "Second", payloadBytes: 2000)
        steam.writeClientManifest([.init(id: id, manifest: "5000000000000000012")])

        // A plain importer that never heard of the flag: the pass reads the setting itself.
        var plain = SteamImporter(store: store, bridge: steam.client().bridge)
        let events = plain.pass(requireStable: false, includeBase: false).events
        #expect(events.first { $0.workshopID == id }?.kind == .skipped)
        #expect(try store.item(key: id)?.title == "First")

        // `steam import` and `steam watch` (two looks) leave the copy alone.
        let imported = try #require(try await harness.json("steam", "import", "--no-base") as? [String: Any])
        let importEvents = array(imported["events"])
        #expect(importEvents.first { $0["workshopID"] as? String == id }?["kind"] as? String == "skipped")
        let watched = await harness.run("steam", "watch", "--passes", "2", "--interval", "1")
        #expect(watched.output.contains("skipped") && watched.output.contains("«Обновлять автоматически» is off"))
        #expect(try store.item(key: id)?.title == "First" && store.item(key: id)?.installedManifest == "5000000000000000011")

        // Naming the id takes it, as «Обновить» does.
        let named = try #require(try await harness.json("steam", "import", id) as? [String: Any])
        #expect(array(named["events"]).first { $0["workshopID"] as? String == id }?["kind"] as? String == "replaced")
        #expect(try store.item(key: id)?.title == "Second")

        // On again: the next update is taken by a plain pass.
        #expect((await harness.run("updates", "auto", "on")).exitCode == 0)
        makeVideoItem(at: steam.workshopFolder(id), title: "Third", payloadBytes: 3000)
        steam.writeClientManifest([.init(id: id, manifest: "5000000000000000013")])
        var again = SteamImporter(store: store, bridge: steam.client().bridge)
        #expect(again.pass(requireStable: false, includeBase: false).events.first { $0.workshopID == id }?.kind == .replaced)
        #expect(try store.item(key: id)?.title == "Third")
    }

    // MARK: The author page loop

    @Test func anAuthorPageThatIgnoresThePageNumberIsAFormatChangeNotAThousandRequests() async throws {
        let ids = (0..<30).map { "39200001" + String(format: "%02d", $0) }
        // Every page says it is page 1 of 30,000 entries, whatever `p` asks.
        let page = WorkshopAuthorPage(authorName: "Loop", profilePath: "profiles/\(Sample.creator)", steamID: Sample.creator, page: 1, totalCount: 30_000,
                                      items: ids.map { WorkshopAuthorPage.Item(workshopID: $0, title: "L\($0.suffix(2))", stars: 3) })
        var records: [String: WorkshopFileDetails] = [:]
        for id in ids { records[id] = RoundThree.record(id, title: "L\(id.suffix(2))") }
        let table = records
        let transport = WorkshopMemoryTransport { request in
            request.kind == .page ? Data(WorkshopSamplePages.authorPage(page).utf8) : RoundThree.detailsReply(request, table)
        }
        let error = await catalogError { _ = try await testCatalog(transport).authorFiles(steamID: Sample.creator, sort: .topRated, ageGateConfirmed: false) }
        #expect(error?.code == "format-changed")
        #expect(transport.requests.count == 2 && transport.requests.allSatisfy { $0.kind == .page })
    }

    @Test func theSortedOrdersReadAtMostTenAuthorPages() async throws {
        // An author with 30,000 files whose pages are numbered right: 10 pages, 300 files.
        @Sendable func page(_ number: Int) -> WorkshopAuthorPage {
            let ids = (0..<30).map { String(format: "39%03d%05d", number, $0) }
            return WorkshopAuthorPage(authorName: "Prolific", profilePath: "profiles/\(Sample.creator)", steamID: Sample.creator, page: number, totalCount: 30_000,
                                      items: ids.map { WorkshopAuthorPage.Item(workshopID: $0, title: "P\($0)", stars: 4) })
        }
        let transport = WorkshopMemoryTransport { request in
            if request.kind == .page {
                let text = request.url.absoluteString
                let number = (1...20).last { text.contains("&p=\($0)&") || text.hasSuffix("&p=\($0)") } ?? 1
                return Data(WorkshopSamplePages.authorPage(page(number)).utf8)
            }
            let ids = request.form.filter { $0.name.hasPrefix("publishedfileids[") }.map(\.value)
            return Data(WorkshopSamplePages.fileDetailsReply(ids.map { RoundThree.record($0, title: "P\($0)") }).utf8)
        }
        let files = try await testCatalog(transport).authorFiles(steamID: Sample.creator, sort: .lastUpdated, ageGateConfirmed: false)
        #expect(files.sortedCount == WorkshopAuthorFiles.sortLimit && files.sortLimited && files.totalCount == 30_000)
        #expect(transport.requests.filter { $0.kind == .page }.count == 10 && transport.requests.filter { $0.kind == .api }.count == 3)
    }

    // MARK: Asset tiles in the rows

    @Test func anAuthorsRowLeavesOutAssetsAndUntaggedFiles() async throws {
        #expect(!WorkshopBrowseItem(workshopID: "3920000301", title: "a").isEveryoneWallpaper)
        var tile = WorkshopBrowseItem(workshopID: "3920000301", title: "a")
        tile.tags = ["Everyone", "Asset", "Scene"]
        #expect(!tile.isEveryoneWallpaper)
        tile.tags = ["Everyone", "Wallpaper", "Asset"]
        #expect(!tile.isEveryoneWallpaper)
        tile.tags = ["Everyone", "Scene"]
        #expect(!tile.isEveryoneWallpaper)
        tile.tags = ["Everyone", "Wallpaper", "Scene"]
        #expect(tile.isEveryoneWallpaper)
        // 1.1.1 touch-up (the owner's word): nothing for a portrait (phone) display in any row.
        tile.tags = ["Everyone", "Wallpaper", "Scene", "Portrait 1080 x 1920"]
        #expect(!tile.isEveryoneWallpaper)
        tile.tags = ["Everyone", "Wallpaper", "Scene"]

        var state = ExploreState()
        state.custom = [ExploreCustomRow(id: "custom:1", category: .author, value: Sample.creator, sort: .topRated, createdAt: 1)]
        let row = try #require(ExploreRows.rows(state: state, genres: [], now: Sample.now).first { $0.id == "custom:1" })
        let ids = ["3920000311", "3920000312"]
        let page = WorkshopAuthorPage(authorName: "Packs", profilePath: "profiles/\(Sample.creator)", steamID: Sample.creator, page: 1, totalCount: 2,
                                      items: ids.map { WorkshopAuthorPage.Item(workshopID: $0, title: "T\($0.suffix(1))", stars: 5) })
        let records = [ids[0]: RoundThree.record(ids[0], title: "Wall"), ids[1]: RoundThree.record(ids[1], title: "Pack", tags: ["Everyone", "Asset", "Scene"])]
        let transport = WorkshopMemoryTransport { request in
            request.kind == .page ? Data(WorkshopSamplePages.authorPage(page).utf8) : RoundThree.detailsReply(request, records)
        }
        let content = try await testCatalog(transport).exploreRow(row)
        #expect(content.items.map(\.workshopID) == [ids[0]] && content.hiddenByRating == 1)
    }

    // MARK: The age gate of an author's files

    @Test func aFileWithoutDetailsWaitsForTheAgeQuestionAndNewFilesOfAPageGetTheirDetails() async throws {
        let first = ["3920000401", "3920000402"]
        let pageBox = TestBox(WorkshopAuthorPage(authorName: "Quiet", profilePath: "profiles/\(Sample.creator)", steamID: Sample.creator, page: 1, totalCount: 2,
                                                 items: first.map { WorkshopAuthorPage.Item(workshopID: $0, title: "Q\($0.suffix(1))") }))
        // The API answers only the Mature file; the other one (for example friends-only) gets no record.
        var records = [first[0]: RoundThree.record(first[0], title: "Q1", tags: ["Scene", "Mature", "Wallpaper"])]
        records["3920000403"] = RoundThree.record("3920000403", title: "Q3", tags: ["Scene", "Mature", "Wallpaper"])
        let table = records
        let transport = WorkshopMemoryTransport { request in
            request.kind == .page ? Data(WorkshopSamplePages.authorPage(pageBox.value).utf8) : RoundThree.detailsReply(request, table)
        }
        let catalog = testCatalog(transport)
        let files = try await catalog.authorFiles(steamID: Sample.creator, ageGateConfirmed: false)
        #expect(files.items.isEmpty && files.hiddenByAge == 2)
        let sorted = try await catalog.authorFiles(steamID: Sample.creator, sort: .topRated, ageGateConfirmed: false)
        #expect(sorted.items.isEmpty && sorted.hiddenByAge == 2)

        // The author uploads: page 1 now lists a new file. It is read again (as after the page's
        // ten minutes), and the details held for the old files are not used for the new one.
        pageBox.value = WorkshopAuthorPage(authorName: "Quiet", profilePath: "profiles/\(Sample.creator)", steamID: Sample.creator, page: 1, totalCount: 3,
                                           items: (["3920000403"] + first).map { WorkshopAuthorPage.Item(workshopID: $0, title: "Q\($0.suffix(1))") })
        _ = try await catalog.author(steamID: Sample.creator, page: 1, refresh: true)
        let before = transport.requests.count
        let again = try await catalog.authorFiles(steamID: Sample.creator, ageGateConfirmed: false)
        #expect(again.items.isEmpty && again.hiddenByAge == 3)
        #expect(transport.requests.count == before + 1 && transport.requests.last?.kind == .api)
        let shown = try await catalog.authorFiles(steamID: Sample.creator, ageGateConfirmed: true)
        #expect(shown.items.map(\.workshopID) == ["3920000403"] + first && shown.items[0].tags.contains("Mature"))
    }

    // MARK: Rules and hot keys of a removed item

    @Test func removingAnItemTakesItsRulesAndHotKeysAndAStaleRuleDoesNotBlockTheEditor() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try makeStore(scratch)
        var keys: [String] = []
        for (index, name) in ["one", "two"].enumerated() {
            var options = ImportOptions()
            options.workshopID = "290000097\(index)"
            keys.append(try store.importItem(from: makeWebItem(at: scratch.sub("src/\(name)"), title: name), options: options).key)
        }
        try store.addAppRule(AppRule(app: "com.example.editor", name: "Editor", condition: .covered, action: .loadwallpaper, target: keys[0]))
        try store.addAppRule(AppRule(app: "com.example.viewer", name: "Viewer", condition: .covered, action: .loadwallpaper, target: keys[1]))
        try store.setHotkey(Hotkey(action: .wallpaper, keyCode: 35, modifiers: [.control, .option], value: keys[0]))
        try store.setHotkey(Hotkey(action: .pause, keyCode: 36, modifiers: [.control]))
        try store.remove(key: keys[0], forget: true)
        #expect(try store.appRules().map(\.name) == ["Viewer"] && store.hotkeys().map(\.action) == [.pause])
        // Removed without forgetting: the row stays, and so do its rule and hot key.
        try store.setHotkey(Hotkey(action: .wallpaper, keyCode: 37, modifiers: [.control], value: keys[1]))
        try store.remove(key: keys[1])
        #expect(try store.appRules().count == 1 && store.hotkeys().count == 2)
        #expect(try store.staleAppRules().isEmpty)

        // A rule whose target went some other way (written by an older program) is listed as
        // stale and does not stop a new, unrelated rule.
        let stale = AppRule(app: "com.example.old", name: "Old", condition: .focused, action: .loadwallpaper, target: "2900000979")
        try store.locked { try store.setMeta(AppRuleList.metaKey, JSONText.encode([stale] + (try store.appRules()))) }
        #expect(try store.staleAppRules() == [0])
        try store.addAppRule(AppRule(app: "com.example.other", name: "Other", condition: .running, action: .pause))
        #expect(try store.appRules().map(\.name) == ["Other", "Old", "Viewer"] && store.staleAppRules() == [1])
        // A new rule with a missing target is still refused.
        #expect(libraryError { try store.addAppRule(AppRule(app: "com.example.x", name: "X", condition: .focused, action: .loadwallpaper, target: "2900000978")) }?.kind == "notFound")
    }

    // MARK: The agent's rule for a rule's name

    @Test func aRuleNameIsWhatTheAgentTakes() throws {
        #expect(AppRule(app: "com.example.x", name: "").problem != nil)
        #expect(AppRule(app: "com.example.x", name: String(repeating: "я", count: 201)).problem != nil)
        #expect(AppRule(app: "com.example.x", name: "Bad\u{7}Name").problem != nil)
        #expect(AppRule(app: "com.example.x", name: String(repeating: "я", count: 200)).problem == nil)
        #expect(AppRule(app: "com.example.x", name: "Игра 2").problem == nil)
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try makeStore(scratch)
        #expect(libraryError { try store.addAppRule(AppRule(app: "com.example.x", name: "")) }?.kind == "invalid")
    }

    // MARK: A large collection reply

    @Test func aHugeCollectionReplyIsReadQuicklyAndOnlyInPart() async throws {
        let unique = (0..<12_000).map { String(format: "3930%06d", $0) }
        // Each child twice: duplicates are dropped.
        let children = unique.flatMap { [($0, false), ($0, false)] }
        let reply = Data(WorkshopSamplePages.collectionDetailsReply(collectionID: "3920000500", children: children).utf8)
        let transport = WorkshopMemoryTransport { request in
            request.url.path.contains("GetCollectionDetails") ? reply : RoundThree.detailsReply(request, [:])
        }
        let started = Date()
        let collection = try await testCatalog(transport).collection(id: "3920000500", limit: 30, ageGateConfirmed: true)
        #expect(Date().timeIntervalSince(started) < 10)
        #expect(collection.childCount == 12_000 && collection.notRead == 12_000 - 30 && collection.unavailable.count == 30)
        #expect(transport.requests.count == 2)
    }
}
