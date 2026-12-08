import Foundation
import Testing
@testable import LibraryKit

// The replies below follow the shapes the live API returned on 2026-11-18 for public items
// (see the README); the values are made up. Every request is answered inside the process.

@Suite struct WorkshopReplyTests {
    @Test func aDetailsReplyIsReadWithItsStringsAndNumbers() throws {
        let reply = detailsReply([
            detailsEntry(id: "2866512339", title: "Clean! \u{1F3B5}", size: 23_229_409, tags: ["Abstract", "Wallpaper", "Video", "1280 x 720", "Everyone"],
                         preview: "https://images.steamusercontent.com/ugc/1/AAAA/"),
            goneEntry(id: "1"),
            detailsEntry(id: "2866516092", title: "A collection", size: 218_596, tags: ["Wallpaper"], creatorApp: 766),
            detailsEntry(id: "5", title: "Another game's mod", size: 5, tags: ["Mod"], creatorApp: 480, consumerApp: 480),
            "{\"result\": 1, \"title\": \"no id\"}",
            "\"not an object\"",
        ])
        let object = try #require(try JSONSerialization.jsonObject(with: Data(reply.utf8)) as? [String: Any])
        let records = WorkshopClient.parseFileDetails(try #require(object["response"] as? [String: Any]), fetchedAt: 42)
        #expect(records.map(\.workshopID) == ["2866512339", "1", "2866516092", "5"])
        let video = records[0]
        #expect(video.status == .available)
        #expect(video.title == "Clean! \u{1F3B5}")
        #expect(video.fileSize == 23_229_409)
        #expect(video.kind == "video")
        #expect(video.contentRating == "Everyone")
        #expect(video.tags.count == 5)
        #expect(video.previewURL == "https://images.steamusercontent.com/ugc/1/AAAA/")
        #expect(video.timeUpdated == 1_650_000_000)
        #expect(video.fetchedAt == 42)
        #expect(records[1].status == .unavailable)
        #expect(records[1].result == 9)
        #expect(records[1].title == nil)
        #expect(records[2].status == .collection)
        #expect(records[3].status == .otherApp)
        // Since increment 6 the author's public id is kept (contract: «Другие работы автора»);
        // it is the author's, never the owner's.
        #expect(video.creator == "76561190000000001" && records[1].creator == nil)
    }

    @Test func aCollectionReplyKeepsTheOrderOfTheCollection() throws {
        let reply = """
            {"response": {"result": 1, "resultcount": 1, "collectiondetails": [{"publishedfileid": "900", "result": 1, "children": [
              {"publishedfileid": "30", "sortorder": 7, "filetype": 0}, {"publishedfileid": "10", "sortorder": 1, "filetype": 0},
              {"publishedfileid": "901", "sortorder": 4, "filetype": 2}, {"publishedfileid": "20", "sortorder": 4, "filetype": 0}]},
              {"publishedfileid": "77", "result": 9}]}}
            """
        let object = try #require(try JSONSerialization.jsonObject(with: Data(reply.utf8)) as? [String: Any])
        let parsed = WorkshopClient.parseCollectionDetails(try #require(object["response"] as? [String: Any]))
        #expect(parsed["900"]?.result == 1)
        #expect(parsed["900"]?.children.map(\.id) == ["10", "901", "20", "30"])
        #expect(parsed["900"]?.children.map(\.isCollection) == [false, true, false, false])
        #expect(parsed["77"]?.result == 9)
        #expect(parsed["77"]?.children.isEmpty == true)
    }

    @Test func imagesAreRecognisedByTheirFirstBytes() {
        #expect(WorkshopClient.imageExtension(Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A])) == "png")
        #expect(WorkshopClient.imageExtension(Data([0xFF, 0xD8, 0xFF, 0xE0])) == "jpg")
        #expect(WorkshopClient.imageExtension(Data("GIF89a".utf8)) == "gif")
        #expect(WorkshopClient.imageExtension(Data("RIFF0000WEBPVP8 ".utf8)) == "webp")
        #expect(WorkshopClient.imageExtension(Data("<html>".utf8)) == nil)
        #expect(WorkshopClient.imageExtension(Data()) == nil)
    }
}

@Suite struct WorkshopClientTests {
    @Test func detailsAreAskedForInBatchesOfAHundredWithNothingButIds() async throws {
        let server = StubServer { request, _ in
            .json(detailsReply(requestedIDs(request).map { detailsEntry(id: $0, title: "Item \($0)", size: 1000, tags: ["Scene"]) }))
        }
        let client = WorkshopClient(configuration: server.configuration())
        let ids = (1...250).map { String(1000 + $0) }
        let records = try await client.fileDetails(ids: ids)
        #expect(records.map(\.workshopID) == ids)
        #expect(records.allSatisfy { $0.status == .available })
        let requests = server.requests
        #expect(requests.map { requestedIDs($0).count } == [100, 100, 50])
        for request in requests {
            #expect(request.method == "POST")
            #expect(request.url.absoluteString == "https://\(server.host)/ISteamRemoteStorage/GetPublishedFileDetails/v1/")
            #expect(request.url.query == nil)
            #expect(request.headers["User-Agent"] == "driftglass-library/0.1")
            #expect(request.headers["Cookie"] == nil)
            #expect(request.headers["Authorization"] == nil)
            // The body holds the count and the ids and nothing else: no key, no account.
            let names = Set(request.fields.map { $0.name.replacingOccurrences(of: #"\[\d+\]"#, with: "[]", options: .regularExpression) })
            #expect(names == ["itemcount", "publishedfileids[]"])
            #expect(request.fields.first { $0.name == "itemcount" }?.value == String(requestedIDs(request).count))
            #expect(request.fields.allSatisfy { $0.value.allSatisfy(\.isNumber) })
        }
    }

    @Test func somethingThatIsNotAnIdIsNeverSent() async throws {
        let server = StubServer { _, _ in .json(detailsReply([])) }
        let client = WorkshopClient(configuration: server.configuration())
        for bad in ["12; DROP", "abc", "", "-5", "1 2", "123456789012345678901"] {
            #expect(await libraryErrorAsync { _ = try await client.fileDetails(ids: ["100", bad]) }?.kind == "invalid")
            #expect(await libraryErrorAsync { _ = try await client.collectionItems(id: bad) }?.kind == "invalid")
        }
        #expect(await libraryErrorAsync { _ = try await client.fileDetails(batch: (1...101).map { String($0) }) }?.kind == "invalid")
        #expect(try await client.fileDetails(ids: []).isEmpty)
        #expect(server.requests.isEmpty)
    }

    @Test func anIdTheReplyLeavesOutGetsNoRecord() async throws {
        // Review finding: a reply that left ids out used to mark them unavailable (result 0).
        let server = StubServer { _, _ in
            .json(detailsReply([detailsEntry(id: "1", title: "One", size: 1, tags: []), "{\"publishedfileid\": \"3\", \"result\": 2}"]))
        }
        let client = WorkshopClient(configuration: server.configuration())
        let records = try await client.fileDetails(ids: ["1", "2", "3"])
        #expect(records.map(\.workshopID) == ["1"])
        #expect(records.map(\.status) == [.available])
    }

    @Test func failuresAreRetriedWithGrowingWaits() async throws {
        let server = StubServer { request, number in
            switch number {
            case 1: return StubServer.Reply(status: 503)
            case 2: return StubServer.Reply(status: 429, headers: ["Retry-After": "7"])
            default: return .json(detailsReply(requestedIDs(request).map { goneEntry(id: $0) }))
            }
        }
        let client = WorkshopClient(configuration: server.configuration())
        let records = try await client.fileDetails(ids: ["5"])
        #expect(records.first?.result == 9)
        #expect(server.requests.count == 3)
        // 2 s after the first failure; after the second, the 7 s the server asked for instead of 4 s.
        #expect(server.recordedSleeps == [2, 7])
    }

    @Test func aRequestThatKeepsFailingEndsInANetworkError() async throws {
        let server = StubServer { _, _ in StubServer.Reply(status: 500) }
        let client = WorkshopClient(configuration: server.configuration())
        let error = await libraryErrorAsync { _ = try await client.fileDetails(ids: ["5"]) }
        #expect(error?.kind == "network")
        #expect(error?.description.contains("4 attempts") == true)
        #expect(server.requests.count == 4)
        #expect(server.recordedSleeps == [2, 4, 8])
    }

    @Test func aRefusalIsNotRetriedAndABadReplyIsAnError() async throws {
        let refused = StubServer { _, _ in StubServer.Reply(status: 403) }
        #expect(await libraryErrorAsync { _ = try await WorkshopClient(configuration: refused.configuration()).fileDetails(ids: ["5"]) }?.kind == "network")
        #expect(refused.requests.count == 1)
        let garbage = StubServer { _, _ in .json("<html>maintenance</html>") }
        #expect(await libraryErrorAsync { _ = try await WorkshopClient(configuration: garbage.configuration()).fileDetails(ids: ["5"]) }?.kind == "network")
        #expect(garbage.requests.count == 1)
    }

    @Test func requestsArePaced() async throws {
        let server = StubServer { request, _ in .json(detailsReply(requestedIDs(request).map { goneEntry(id: $0) })) }
        var configuration = server.configuration()
        // A long interval: the waits are measured against the real clock, and with one second
        // this test failed whenever the machine stalled for half a second between two requests
        // (seen on 2026-11-18 while a release build was starting). With thirty, a stall of
        // several seconds does not matter. Nothing really waits: the stub's sleep returns at once.
        configuration.pacingSeconds = 30.0
        configuration.batchSize = 2
        let client = WorkshopClient(configuration: configuration)
        _ = try await client.fileDetails(ids: ["1", "2", "3", "4", "5"])
        #expect(server.requests.count == 3)
        // The second request had to wait (nearly) one interval after the first, and the third
        // (nearly) two, because the slot of the second was reserved and no time has passed.
        let waits = server.recordedSleeps
        #expect(waits.count == 2)
        #expect(waits.first.map { $0 > 25 && $0 <= 30 } == true)
        #expect(waits.last.map { $0 > 55 && $0 <= 60 } == true)
    }

    @Test func aCollectionIsUnfoldedInOrderWithItsNestedCollections() async throws {
        let server = StubServer { request, _ in
            let id = request.fields.first { $0.name == "publishedfileids[0]" }?.value ?? ""
            switch id {
            case "900":
                return .json("""
                    {"response": {"result": 1, "resultcount": 1, "collectiondetails": [{"publishedfileid": "900", "result": 1, "children": [
                      {"publishedfileid": "10", "sortorder": 1, "filetype": 0}, {"publishedfileid": "901", "sortorder": 2, "filetype": 2},
                      {"publishedfileid": "902", "sortorder": 3, "filetype": 2}, {"publishedfileid": "30", "sortorder": 9, "filetype": 0},
                      {"publishedfileid": "10", "sortorder": 10, "filetype": 0}]}]}}
                    """)
            case "901":
                return .json("""
                    {"response": {"result": 1, "resultcount": 1, "collectiondetails": [{"publishedfileid": "901", "result": 1, "children": [
                      {"publishedfileid": "21", "sortorder": 1, "filetype": 0}, {"publishedfileid": "900", "sortorder": 2, "filetype": 2},
                      {"publishedfileid": "22", "sortorder": 3, "filetype": 0}]}]}}
                    """)
            default:
                return .json("{\"response\": {\"result\": 1, \"resultcount\": 1, \"collectiondetails\": [{\"publishedfileid\": \"\(id)\", \"result\": 9}]}}")
            }
        }
        let client = WorkshopClient(configuration: server.configuration())
        let contents = try await client.collectionItems(id: "900")
        #expect(contents.itemIDs == ["10", "21", "22", "30"])
        #expect(contents.nestedCollections == ["901", "902"])
        #expect(contents.notes.contains { $0.contains("902") })
        #expect(server.requests.allSatisfy { $0.url.absoluteString.hasSuffix("/ISteamRemoteStorage/GetCollectionDetails/v1/") })
        #expect(server.requests.first?.fields.map(\.name) == ["collectioncount", "publishedfileids[0]"])
        // A hidden collection, or an id that is not a collection: result 9.
        #expect(await libraryErrorAsync { _ = try await client.collectionItems(id: "555") }?.kind == "notFound")
    }

    @Test func aPreviewComesOnlyFromASteamImageHostOverHTTPS() async throws {
        let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2, 3])
        let server = StubServer { request, _ in
            request.url.path.contains("page") ? .json("<html>not an image</html>") : StubServer.Reply(status: 200, headers: [:], body: png)
        }
        let client = WorkshopClient(configuration: server.configuration())
        let preview = try await client.fetchPreview(address: "https://\(server.host)/ugc/1/ABC/")
        #expect(preview.data == png)
        #expect(preview.fileExtension == "png")
        #expect(server.requests.first?.method == "GET")
        #expect(await libraryErrorAsync { _ = try await client.fetchPreview(address: "https://\(server.host)/page") }?.kind == "network")
        let before = server.requests.count
        for refused in ["http://\(server.host)/ugc/1/ABC/", "https://example.com/a.png", "https://steamusercontent.com.evil.example/a.png",
                        "file:///etc/passwd", "not a url", "https://evilsteamusercontent.com/a.png"] {
            #expect(await libraryErrorAsync { _ = try await client.fetchPreview(address: refused) }?.kind == "invalid", "\(refused)")
        }
        #expect(server.requests.count == before)
    }
}

@Suite struct MetadataStoreTests {
    @Test func refreshedMetadataFillsItemsThatHaveNoFilesYet() async throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try makeStore(scratch)
        try store.saveWantedList(name: "subscriptions", kind: .subscriptions, source: nil, declaredTotal: nil,
                                 entries: [WantedEntry(workshopID: "11", title: "Page title"), WantedEntry(workshopID: "12"), WantedEntry(workshopID: "13")])
        try store.importItem(from: makeVideoItem(at: scratch.sub("src/14"), title: "Local title", tags: []))
        let server = StubServer { request, _ in
            .json(detailsReply(requestedIDs(request).map { id in
                switch id {
                case "11": return detailsEntry(id: id, title: "Aurora Borealis", size: 50_000_000, tags: ["Scene", "Nature", "Everyone"])
                case "12": return goneEntry(id: id)
                case "14": return detailsEntry(id: id, title: "Workshop title", size: 4096, tags: ["Video", "Mature"])
                default: return detailsEntry(id: id, title: "Web thing", size: 1000, tags: ["Web", "Questionable"])
                }
            }))
        }
        let client = WorkshopClient(configuration: server.configuration())
        let summary = try await store.refreshMetadata(ids: ["11", "12", "13", "14", "11"], client: client)
        #expect(summary.requested == 4)
        #expect(summary.available == 3)
        #expect(summary.unavailable == 1)

        let aurora = try #require(try store.item(key: "11"))
        #expect(aurora.title == "Aurora Borealis")
        #expect(aurora.kind == "scene")
        #expect(aurora.tags == ["Scene", "Nature", "Everyone"])
        #expect(aurora.contentRating == "Everyone")
        #expect(aurora.filesPresent == false)
        #expect(try store.metadata(workshopID: "11")?.fileSize == 50_000_000)
        #expect(try store.metadata(workshopID: "12")?.status == .unavailable)
        // An imported item keeps what its project.json says, and gains what it left empty.
        let local = try #require(try store.item(key: "14"))
        #expect(local.title == "Local title")
        #expect(local.tags == ["Video", "Mature"])
        // Search finds items by their Workshop text, also the imported one.
        var query = ItemQuery()
        query.text = "aurora"
        #expect(try store.search(query).map(\.key) == ["11"])
        query.text = "workshop title"
        #expect(try store.search(query).map(\.key) == ["14"])
        query = ItemQuery()
        query.kinds = ["web"]
        query.ratings = ["questionable"]
        #expect(try store.search(query).map(\.key) == ["13"])
        #expect(try store.idsNeedingMetadata(among: ["11", "12", "99"], maximumAge: nil) == ["99"])
        #expect(try store.knownWorkshopIDs() == ["11", "12", "13", "14"])
    }

    @Test func anItemThatLeavesTheWorkshopKeepsItsName() async throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try makeStore(scratch)
        try store.saveWantedList(name: "favourites", kind: .favourites, source: nil, declaredTotal: nil, entries: [WantedEntry(workshopID: "21")])
        let first = StubServer { _, _ in .json(detailsReply([detailsEntry(id: "21", title: "Short-lived", size: 777, tags: ["Video"])])) }
        _ = try await store.refreshMetadata(ids: ["21"], client: WorkshopClient(configuration: first.configuration()))
        let second = StubServer { _, _ in .json(detailsReply([goneEntry(id: "21")])) }
        let summary = try await store.refreshMetadata(ids: ["21"], client: WorkshopClient(configuration: second.configuration()))
        #expect(summary.unavailable == 1)
        let record = try #require(try store.metadata(workshopID: "21"))
        #expect(record.status == .unavailable)
        #expect(record.result == 9)
        #expect(record.title == "Short-lived")
        #expect(record.fileSize == 777)
        #expect(try store.item(key: "21")?.title == "Short-lived")
        #expect(try store.status().metadataUnavailableCount == 1)
    }

    @Test func whatWasFetchedBeforeAFailureIsKeptAndTheLibraryWorksOffline() async throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try makeStore(scratch)
        let ids = (1...5).map { String(100 + $0) }
        try store.saveWantedList(name: "subscriptions", kind: .subscriptions, source: nil, declaredTotal: nil, entries: ids.map { WantedEntry(workshopID: $0) })
        let server = StubServer { request, number in
            number == 1 ? .json(detailsReply(requestedIDs(request).map { detailsEntry(id: $0, title: "Title \($0)", size: 10, tags: ["Scene"]) }))
                        : StubServer.Reply(status: 502)
        }
        var configuration = server.configuration()
        configuration.batchSize = 2
        configuration.maximumAttempts = 2
        let error = await libraryErrorAsync { _ = try await store.refreshMetadata(ids: ids, client: WorkshopClient(configuration: configuration)) }
        #expect(error?.kind == "network")
        // The first batch is there; everything else still works without any network.
        #expect(try store.metadata(workshopID: "101")?.title == "Title 101")
        #expect(try store.metadata(workshopID: "103") == nil)
        #expect(try store.idsNeedingMetadata(among: ids, maximumAge: nil) == ["103", "104", "105"])
        #expect(try store.search().count == 5)
        let plan = try store.sizePlan(freeBytes: 100 * ByteCount.gibibyte)
        #expect(plan.wantedCount == 5)
        #expect(plan.unknownSizeCount == 3)
    }

    @Test func staleMetadataIsFoundByAge() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        var options = LibraryStore.Options()
        options.now = { Date(timeIntervalSince1970: 1_000_000) }
        let store = try LibraryStore(root: scratch.sub("library"), options: options)
        try store.saveMetadata([WorkshopFileDetails(workshopID: "1", result: 1, fetchedAt: 1_000_000 - 7200),
                                WorkshopFileDetails(workshopID: "2", result: 1, fetchedAt: 1_000_000 - 60)])
        #expect(try store.idsNeedingMetadata(among: ["1", "2", "3"], maximumAge: 3600) == ["1", "3"])
        #expect(try store.idsNeedingMetadata(among: ["1", "2", "3"], maximumAge: nil) == ["3"])
    }

    @Test func previewsAreCachedShownAndBounded() async throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try makeStore(scratch)
        try store.saveWantedList(name: "subscriptions", kind: .subscriptions, source: nil, declaredTotal: nil,
                                 entries: ["31", "32", "33", "34"].map { WantedEntry(workshopID: $0) })
        let png = Data([0x89, 0x50, 0x4E, 0x47]) + Data(repeating: 7, count: 996)
        let holder = HostHolder()
        let server = StubServer { request, _ in
            if request.method == "GET" {
                return request.url.path.contains("/33/") ? .json("oops") : StubServer.Reply(status: 200, headers: [:], body: png)
            }
            return .json(detailsReply(requestedIDs(request).map { id in
                // 34 names a host that is not a Steam image host: it must not be fetched.
                detailsEntry(id: id, title: "T\(id)", size: 1, tags: ["Scene"],
                             preview: id == "34" ? "https://example.org/x.png" : "https://\(holder.host)/ugc/\(id)/X/")
            }))
        }
        holder.host = server.host
        let client = WorkshopClient(configuration: server.configuration())
        let summary = try await store.refreshMetadata(ids: ["31", "32", "33", "34"], client: client, fetchPreviews: true)
        #expect(summary.previewsFetched == 2)
        #expect(summary.previewsFailed == 2)
        #expect(server.requests.filter { $0.method == "GET" }.count == 3)
        let cache = scratch.sub("library/cache/previews")
        #expect(try FileManager.default.contentsOfDirectory(atPath: cache.path).sorted() == ["31.png", "32.png"])
        let item = try #require(try store.item(key: "31"))
        #expect(store.previewURL(of: item)?.lastPathComponent == "31.png")
        #expect(try store.idsWithoutPreview() == ["33", "34"])

        // A second run fetches only what is missing, and a small limit drops the oldest image.
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -5000)], ofItemAtPath: cache.appendingPathComponent("31.png").path)
        let again = try await store.refreshMetadata(ids: ["31", "32"], client: client, fetchPreviews: true, previewLimitBytes: 1500)
        #expect(again.previewsFetched == 0)
        #expect(again.previewsEvicted == 1)
        #expect(try FileManager.default.contentsOfDirectory(atPath: cache.path) == ["32.png"])
        #expect(store.previewURL(of: item) == nil)
    }

    @Test func thePreviewCacheReplacesAndEvicts() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let cache = PreviewCache(directory: scratch.sub("cache"), maximumBytes: 250)
        #expect(try cache.store(workshopID: "1", data: Data(count: 100), fileExtension: "jpg") == "1.jpg")
        #expect(try cache.store(workshopID: "1", data: Data(count: 120), fileExtension: "png") == "1.png")
        #expect(try FileManager.default.contentsOfDirectory(atPath: scratch.sub("cache").path) == ["1.png"])
        _ = try cache.store(workshopID: "2", data: Data(count: 100), fileExtension: "gif")
        #expect(cache.totalBytes() == 220)
        #expect(cache.evict().isEmpty)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -100)], ofItemAtPath: scratch.sub("cache").appendingPathComponent("2.gif").path)
        _ = try cache.store(workshopID: "3", data: Data(count: 100), fileExtension: "webp")
        #expect(cache.evict() == ["2.gif"])
        #expect(cache.totalBytes() == 220)
        #expect(libraryError { _ = try cache.store(workshopID: "../x", data: Data(), fileExtension: "png") }?.kind == "invalid")
        #expect(libraryError { _ = try cache.store(workshopID: "4", data: Data(), fileExtension: "exe") }?.kind == "invalid")
    }
}

/// Lets a stub handler name its own server, which exists only after the handler was given to it.
final class HostHolder: @unchecked Sendable {
    private let lock = NSLock()
    private var value = ""
    var host: String {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
    }
}
