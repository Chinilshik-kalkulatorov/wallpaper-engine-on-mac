import Foundation
import Testing
@testable import LibraryKit

// What the window app needs from the library beyond the command-line tool: a bare video file as an
// item of its own, the "recently used" order, taking an id off the wanted lists, and progress while
// metadata and previews arrive.

/// Collects progress calls from a background task.
final class ProgressLog: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [[Int]] = []

    func add(_ done: Int, _ total: Int) { lock.withLock { values.append([done, total]) } }
    var all: [[Int]] { lock.withLock { values } }
}

@Suite struct VideoFileImportTests {
    @Test func aBareVideoFileBecomesALocalItemWithAGeneratedProject() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try makeStore(scratch)
        let source = scratch.sub("clips").appendingPathComponent("Закат над морем.MP4")
        write(Data(repeating: 0x5A, count: 5000), to: source)
        let before = try FileTree.snapshot(root: scratch.sub("clips").path)

        #expect(LibraryStore.isVideoFile(source))
        let result = try store.importVideoFile(from: source)
        #expect(result.action == .imported)
        #expect(result.key.hasPrefix("local-"))
        #expect(result.kind == "video")
        #expect(result.title == "Закат над морем")
        #expect(result.fileCount == 2)
        #expect(result.clonedFiles + result.copiedFiles == 1)
        #expect(result.notes.count == 1)

        let item = try #require(try store.item(key: result.key))
        #expect(item.origin == .local)
        #expect(item.filesPresent)
        #expect(item.payloadFile == "Закат над морем.MP4")
        #expect(item.workshopID == nil)
        let folder = try #require(store.folder(of: item))
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() == ["project.json", "Закат над морем.MP4"].sorted())
        #expect(try Data(contentsOf: folder.appendingPathComponent("Закат над морем.MP4")) == Data(repeating: 0x5A, count: 5000))
        let project = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: folder.appendingPathComponent("project.json"))) as? [String: String])
        #expect(project == ["type": "video", "file": "Закат над морем.MP4", "title": "Закат над морем"])
        // The source is only read, and nothing was written beside it.
        #expect(try FileTree.snapshot(root: scratch.sub("clips").path) == before)
        // The copy and the generated file are both on record.
        let report = try store.verify(key: result.key)
        #expect(report.ok)
        #expect(report.checkedFiles == 2)
        // It is found by its title.
        var query = ItemQuery()
        query.text = "закат"
        #expect(try store.search(query).map(\.key) == [result.key])
    }

    @Test func theSameFileAgainKeepsItsKeyAndIsCopiedOnlyWhenItChanged() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try makeStore(scratch)
        let source = scratch.sub("clips").appendingPathComponent("loop.webm")
        write(Data(repeating: 1, count: 300), to: source)
        let first = try store.importVideoFile(from: source)
        let second = try store.importVideoFile(from: source)
        #expect(second.action == .unchanged)
        #expect(second.key == first.key)
        write(Data(repeating: 2, count: 400), to: source)
        let third = try store.importVideoFile(from: source)
        #expect(third.action == .replaced)
        #expect(third.key == first.key)
        let item = try #require(try store.item(key: first.key))
        #expect(try Data(contentsOf: try #require(store.folder(of: item)).appendingPathComponent("loop.webm")) == Data(repeating: 2, count: 400))
        #expect(try store.search().count == 1)
        // Removing it removes our copy only.
        try store.remove(key: first.key, forget: true)
        #expect(try store.item(key: first.key) == nil)
        #expect(exists(source))
    }

    @Test func whatIsNoVideoFileIsRefusedAndTheFloorHolds() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try makeStore(scratch)
        let text = scratch.sub("other").appendingPathComponent("notes.txt")
        write("x", to: text)
        #expect(!LibraryStore.isVideoFile(text))
        #expect(libraryError { _ = try store.importVideoFile(from: text) }?.kind == "invalid")
        #expect(libraryError { _ = try store.importVideoFile(from: scratch.sub("other")) }?.kind == "invalid")
        #expect(libraryError { _ = try store.importVideoFile(from: scratch.sub("other").appendingPathComponent("gone.mp4")) }?.kind == "notFound")
        // A file inside the library itself is not a source.
        let inside = scratch.sub("library").appendingPathComponent("x.mp4")
        write(Data(repeating: 3, count: 10), to: inside)
        #expect(libraryError { _ = try store.importVideoFile(from: inside) }?.kind == "invalid")

        // The free-space floor: a byte-for-byte copy of 5000 bytes with 5100 free and a floor of 4000.
        var options = LibraryStore.Options()
        options.freeSpace = { _ in 5100 }
        options.minimumFreeBytes = 4000
        let tight = try LibraryStore(root: scratch.sub("tight"), options: options)
        let clip = scratch.sub("clips").appendingPathComponent("big.mp4")
        write(Data(repeating: 9, count: 5000), to: clip)
        var copyOnly = ImportOptions()
        copyOnly.allowClone = false
        let error = libraryError { _ = try tight.importVideoFile(from: clip, options: copyOnly) }
        #expect(error?.kind == "insufficientSpace")
        #expect((error?.missingBytes ?? 0) > 0)
        #expect(try tight.search().isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: scratch.sub("tight/items").path).isEmpty)
    }
}

@Suite struct RecentAndWantedTests {
    @Test func theRecentOrderFollowsTheHistory() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try makeStore(scratch)
        for (name, title) in [("a", "Alpha"), ("b", "Beta"), ("c", "Gamma")] {
            try store.importItem(from: makeVideoItem(at: scratch.sub("src/\(name)"), title: title))
        }
        let keys = Dictionary(uniqueKeysWithValues: try store.search().map { ($0.title, $0.key) })
        let beta = try #require(keys["Beta"])
        let gamma = try #require(keys["Gamma"])
        try store.recordApplied(key: beta, display: "1", at: Date(timeIntervalSince1970: 1000))
        try store.recordApplied(key: gamma, display: "1", at: Date(timeIntervalSince1970: 2000))
        try store.recordApplied(key: beta, display: "1", at: Date(timeIntervalSince1970: 3000))
        var query = ItemQuery()
        query.sort = .recent
        // Beta was applied last, Gamma before it, Alpha never.
        let titles = try store.search(query).map(\.title)
        #expect(titles == ["Beta", "Gamma", "Alpha"])
        let applied = try store.lastApplied()
        #expect(applied == [beta: 3000, gamma: 2000])
        #expect(ItemQuery.Sort(rawValue: "recent") == .recent)
    }

    @Test func anIdIsTakenOffEveryWantedListAndTheRowCanThenBeForgotten() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try makeStore(scratch)
        try store.saveWantedList(name: "subscriptions", kind: .subscriptions, source: nil, declaredTotal: nil,
                                 entries: ["41", "42"].map { WantedEntry(workshopID: $0) })
        try store.saveWantedList(name: "manual", kind: .custom, source: nil, declaredTotal: nil, entries: [WantedEntry(workshopID: "41")])
        #expect(try store.dropWanted(workshopID: "41") == 2)
        #expect(try store.wantedItems(list: "subscriptions").map(\.workshopID) == ["42"])
        #expect(try store.wantedItems(list: "manual").isEmpty)
        // The row itself stays until it is forgotten; forgotten, it does not come back.
        #expect(try store.item(key: "41") != nil)
        try store.remove(key: "41", forget: true)
        #expect(try store.item(key: "41") == nil)
        // An id that is still listed comes back as a row without files when it is forgotten.
        try store.remove(key: "42", forget: true)
        #expect(try store.item(key: "42")?.filesPresent == false)
    }
}

@Suite struct ProgressTests {
    @Test func metadataReportsProgressBatchByBatch() async throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try makeStore(scratch)
        let ids = (1...5).map { String(500 + $0) }
        try store.saveWantedList(name: "manual", kind: .custom, source: nil, declaredTotal: nil, entries: ids.map { WantedEntry(workshopID: $0) })
        let server = StubServer { request, _ in
            .json(detailsReply(requestedIDs(request).map { detailsEntry(id: $0, title: "T\($0)", size: 10, tags: ["Video"]) }))
        }
        var configuration = server.configuration()
        configuration.batchSize = 2
        let log = ProgressLog()
        let summary = try await store.refreshMetadata(ids: ids, client: WorkshopClient(configuration: configuration)) { done, total in log.add(done, total) }
        #expect(summary.available == 5)
        #expect(log.all == [[2, 5], [4, 5], [5, 5]])
    }

    @Test func missingPreviewsAreFetchedWithoutAskingTheAPIAgain() async throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try makeStore(scratch)
        let ids = ["61", "62", "63"]
        try store.saveWantedList(name: "manual", kind: .custom, source: nil, declaredTotal: nil, entries: ids.map { WantedEntry(workshopID: $0) })
        let png = Data([0x89, 0x50, 0x4E, 0x47]) + Data(repeating: 7, count: 96)
        let holder = HostHolder()
        let server = StubServer { request, _ in
            if request.method == "GET" {
                return request.url.path.contains("/62/") ? .json("oops") : StubServer.Reply(status: 200, headers: [:], body: png)
            }
            return .json(detailsReply(requestedIDs(request).map { detailsEntry(id: $0, title: "T\($0)", size: 10, tags: ["Scene"], preview: "https://\(holder.host)/ugc/\($0)/X/") }))
        }
        holder.host = server.host
        let client = WorkshopClient(configuration: server.configuration())
        _ = try await store.refreshMetadata(ids: ids, client: client)
        #expect(try store.idsWithoutPreview() == ids)
        let posts = server.requests.filter { $0.method == "POST" }.count

        let log = ProgressLog()
        let summary = try await store.fetchMissingPreviews(client: client) { done, total in log.add(done, total) }
        #expect(summary.requested == 3)
        #expect(summary.previewsFetched == 2)
        #expect(summary.previewsFailed == 1)
        #expect(log.all == [[1, 3], [2, 3], [3, 3]])
        #expect(server.requests.filter { $0.method == "POST" }.count == posts)
        #expect(try store.idsWithoutPreview() == ["62"])
        let item = try #require(try store.item(key: "61"))
        #expect(store.previewURL(of: item)?.lastPathComponent == "61.png")
        // Restricted to ids: nothing to do for one that has its image.
        let none = try await store.fetchMissingPreviews(ids: ["61"], client: client)
        #expect(none.requested == 0)
    }

    @Test func previewsStopAfterFailuresInARow() async throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try makeStore(scratch)
        let ids = (1...6).map { String(700 + $0) }
        try store.saveWantedList(name: "manual", kind: .custom, source: nil, declaredTotal: nil, entries: ids.map { WantedEntry(workshopID: $0) })
        let holder = HostHolder()
        let server = StubServer { request, _ in
            if request.method == "GET" { return StubServer.Reply(status: 404, headers: [:], body: Data()) }
            return .json(detailsReply(requestedIDs(request).map { detailsEntry(id: $0, title: "T\($0)", size: 10, tags: ["Scene"], preview: "https://\(holder.host)/ugc/\($0)/X/") }))
        }
        holder.host = server.host
        let client = WorkshopClient(configuration: server.configuration())
        _ = try await store.refreshMetadata(ids: ids, client: client)
        let summary = try await store.fetchMissingPreviews(client: client, stopAfterFailures: 2)
        #expect(summary.previewsFailed == 2)
        #expect(summary.previewsFetched == 0)
        #expect(server.requests.filter { $0.method == "GET" }.count == 2)
        #expect(summary.problems.last?.contains("4 previews are left") == true)
    }
}
