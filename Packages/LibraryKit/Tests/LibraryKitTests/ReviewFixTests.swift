import Foundation
import Testing
import LibraryCLI
@testable import LibraryKit

// Regression tests for the findings of the review of 2026-11-18. Each test names the finding.

/// Counts failures from several threads.
final class FailureBox: @unchecked Sendable {
    private let lock = NSLock()
    private var messages: [String] = []
    func add(_ message: String) { lock.withLock { messages.append(message) } }
    var all: [String] { lock.withLock { messages } }
}

@Suite struct OpeningTests {
    @Test func aNewLibraryOpenedByManyAtOnceIsCreatedOnce() throws {
        // Finding: the first open raced ("database is locked", "table meta already exists").
        let failures = FailureBox()
        for _ in 0..<5 {
            let scratch = Scratch()
            defer { scratch.remove() }
            let root = scratch.sub("fresh")
            DispatchQueue.concurrentPerform(iterations: 8) { _ in
                do {
                    var options = LibraryStore.Options()
                    options.steamGate = SteamGate(steamRoot: scratch.sub("no-steam"))
                    let store = try LibraryStore(root: root, options: options)
                    if store.schemaVersion != Schema.currentVersion { failures.add("schema \(store.schemaVersion)") }
                } catch {
                    failures.add("\(error)")
                }
            }
        }
        #expect(failures.all.isEmpty, "\(failures.all)")
    }

    @Test func aStepAnotherConnectionAppliedIsSkipped() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let path = scratch.url.appendingPathComponent("library.sqlite").path
        let first = try SQLiteDatabase(path: path)
        #expect(try Schema.migrate(first, upTo: 1) == [1])
        // A second connection brings the database up to date in the meantime.
        let second = try SQLiteDatabase(path: path)
        #expect(try Schema.migrate(second) == Array(2...Schema.currentVersion))
        // The first one reads the version again inside each step and has nothing left to do.
        #expect(try Schema.migrate(first).isEmpty)
        #expect(try Schema.version(of: first) == Schema.currentVersion)
    }
}

@Suite struct SteamFolderGuardTests {
    /// A Steam root whose libraryfolders.vdf names a second library folder.
    func steamWithSecondLibrary(_ harness: Harness) -> URL {
        let second = harness.scratch.sub("lib2")
        try? FileManager.default.createDirectory(at: second.appendingPathComponent("steamapps"), withIntermediateDirectories: true)
        harness.steam.writeLibraryFolders([second])
        return second
    }

    @Test func nothingIsWrittenIntoALibraryFolderOfSteam() async throws {
        // Finding: the guard knew only the Steam root and the bundle folder.
        var harness = Harness()
        defer { harness.scratch.remove() }
        let second = steamWithSecondLibrary(harness)
        for root in [second.appendingPathComponent("steamapps/workshop/content/431960/evil"), second.appendingPathComponent("mylibrary")] {
            let result = await harness.run("--library", root.path, "status")
            #expect(result.exitCode == LibraryCLI.exitSteamDenied, "\(root.path)")
            #expect(!exists(root))
        }
        harness.environment.libraryRoot = harness.scratch.sub("library")
        _ = await harness.run("wanted", "import", harness.file("ids.txt", "222\n"))
        let out = await harness.run("wanted", "commands", "--out", second.appendingPathComponent("lists").path)
        #expect(out.exitCode == LibraryCLI.exitSteamDenied)
        #expect(!exists(second.appendingPathComponent("lists")))
        // Finding: a SteamCMD install folder inside a Steam folder was accepted.
        for folder in [harness.steam.root, second] {
            let script = await harness.run("wanted", "commands", "--format", "steamcmd", "--install-dir", folder.path, "--out", harness.scratch.sub("cmds").path)
            #expect(script.exitCode == LibraryCLI.exitSteamDenied, "\(folder.path)")
        }
        #expect(await harness.run("wanted", "commands", "--format", "steamcmd", "--install-dir", harness.scratch.sub("ext").path,
                                  "--out", harness.scratch.sub("cmds").path).exitCode == 0)
    }

    @Test func aLibraryFolderThatHoldsTheHomeFolderIsIgnored() {
        let scratch = Scratch()
        defer { scratch.remove() }
        let steam = FakeSteam(in: scratch)
        steam.writeLibraryFolders([URL(fileURLWithPath: "/"), URL(fileURLWithPath: "/Users")])
        var gate = SteamGate(steamRoot: steam.root)
        let notes = gate.addLibraryFolders()
        #expect(gate.roots.map(\.kind) == [.steamRoot, .bundleInternal])
        #expect(notes.filter { $0.contains("holds the home folder") }.count == 2)
        #expect(gate.classify(scratch.sub("library")) == .outside)
    }

    @Test func aFolderThatHoldsASteamFolderIsNotImported() throws {
        // Finding: importing an ancestor of a Steam folder copied its token files.
        let scratch = Scratch()
        defer { scratch.remove() }
        let ancestor = makeVideoItem(at: scratch.sub("anc"), title: "anc")
        let steam = FakeSteam(in: scratch, name: "anc/Steam")
        let store = try makeStore(scratch, options: steam.storeOptions(free: 500 * ByteCount.gibibyte))
        let error = libraryError { _ = try store.importItem(from: ancestor) }
        #expect(error?.kind == "steamAccessDenied")
        #expect(try FileManager.default.contentsOfDirectory(atPath: scratch.sub("library/items").path).isEmpty)
        // The real Steam folder of the account is guarded the same way (by path only; nothing
        // in it is opened): its parent folders cannot be imported as a whole.
        let real = SteamGate.defaultSteamRoot.deletingLastPathComponent()
        #expect(SteamGate.standard.steamFolder(inside: real) != nil)
        // A folder that holds the library is refused as well.
        let holder = makeVideoItem(at: scratch.sub("holder"), title: "holder")
        let inner = try makeStore(scratch, name: "holder/library")
        #expect(libraryError { _ = try inner.importItem(from: holder) }?.kind == "invalid")
    }
}

@Suite struct WorkshopReplyGuardTests {
    func plan(_ store: LibraryStore) throws -> SizePlan { try store.sizePlan(freeBytes: 100 * ByteCount.gibibyte) }

    @Test func aBadReplyNeverOverwritesWhatIsKnown() async throws {
        // Finding: an empty reply marked every item unavailable and emptied the download lists.
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try makeStore(scratch)
        try store.saveWantedList(name: "subscriptions", kind: .subscriptions, source: nil, declaredTotal: nil,
                                 entries: [WantedEntry(workshopID: "111"), WantedEntry(workshopID: "222")])
        let good = StubServer { request, _ in .json(detailsReply(requestedIDs(request).map { detailsEntry(id: $0, title: "T\($0)", size: 10, tags: ["Scene"]) })) }
        #expect(try await store.refreshMetadata(ids: ["111", "222"], client: WorkshopClient(configuration: good.configuration())).available == 2)
        let fetchedBefore = try #require(try store.metadata(workshopID: "222")?.fetchedAt)
        #expect(try LibraryStore.downloadCommands(plan: plan(store)).itemCount == 2)

        for reply in ["{\"response\":{\"result\":1,\"resultcount\":0}}", detailsReply([]), "{\"response\":{\"publishedfiledetails\": \"x\"}}"] {
            let bad = StubServer { _, _ in .json(reply) }
            let error = await libraryErrorAsync { _ = try await store.refreshMetadata(ids: ["111", "222"], client: WorkshopClient(configuration: bad.configuration())) }
            #expect(error?.kind == "network", "\(reply)")
        }
        // A reply that answers one id of two stores that one and leaves the other alone.
        let partial = StubServer { _, _ in .json(detailsReply([detailsEntry(id: "111", title: "T111", size: 10, tags: ["Scene"])])) }
        let summary = try await store.refreshMetadata(ids: ["111", "222"], client: WorkshopClient(configuration: partial.configuration()))
        #expect(summary.available == 1)
        #expect(summary.unanswered == 1)
        #expect(summary.problems.contains { $0.contains("222") })
        #expect(try store.metadata(workshopID: "222")?.result == 1)
        #expect(try store.metadata(workshopID: "222")?.fetchedAt == fetchedBefore)
        let after = try plan(store)
        #expect(after.rows.map(\.status) == [.wanted, .wanted])
        #expect(try LibraryStore.downloadCommands(plan: after).itemCount == 2)
    }

    @Test func aRecordWithoutAClearAnswerIsAskedForAgain() throws {
        // Records with result 0, written by the earlier version for ids a reply left out.
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try makeStore(scratch)
        try store.saveWantedList(name: "subscriptions", kind: .subscriptions, source: nil, declaredTotal: nil, entries: [WantedEntry(workshopID: "5")])
        try store.saveMetadata([WorkshopFileDetails(workshopID: "5", result: 0, fetchedAt: 1)])
        #expect(try store.idsNeedingMetadata(among: ["5"], maximumAge: nil) == ["5"])
        #expect(try store.sizePlan(freeBytes: ByteCount.gibibyte).rows.map(\.status) == [.wanted])
        #expect(try store.status().metadataUnavailableCount == 0)
    }

    @Test func sizesOutsideTheRangeOfAWallpaperAreUnknown() throws {
        // Finding: 1e30 became Int64.max and "-7" was stored; the plan trapped or went negative.
        let reply = detailsReply([
            "{\"publishedfileid\": \"1\", \"result\": 1, \"file_size\": 1e30}",
            "{\"publishedfileid\": \"2\", \"result\": 1, \"file_size\": \"-7\"}",
            "{\"publishedfileid\": \"3\", \"result\": 1, \"file_size\": \"2199023255552\"}",
            "{\"publishedfileid\": \"4\", \"result\": 1, \"file_size\": \"1000\"}",
            "{\"publishedfileid\": \"5\", \"result\": 1, \"file_size\": 2.5}",
        ])
        let object = try #require(try JSONSerialization.jsonObject(with: Data(reply.utf8)) as? [String: Any])
        let records = WorkshopClient.parseFileDetails(try #require(object["response"] as? [String: Any]), fetchedAt: 1)
        #expect(records.map(\.fileSize) == [nil, nil, nil, 1000, nil])

        // Damaged records already in a database cannot break the plan either.
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try makeStore(scratch)
        let ids = ["31", "32", "33", "34"]
        try store.saveWantedList(name: "x", kind: .custom, source: nil, declaredTotal: nil, entries: ids.map { WantedEntry(workshopID: $0) })
        let sizes: [Int64] = [Int64.max, Int64.max, Int64.min, -5_000_000_000]
        try store.saveMetadata(zip(ids, sizes).map { id, size in
            var record = WorkshopFileDetails(workshopID: id, result: 1, fetchedAt: 1)
            record.fileSize = size
            return record
        })
        let plan = try store.sizePlan(freeBytes: 10 * ByteCount.gibibyte, floorBytes: 0, baseReserveBytes: 0)
        #expect(plan.unknownSizeCount == 4)
        #expect(plan.fitBytes == 0)
        #expect(plan.wantedBytes == 0)
        #expect(try LibraryStore.downloadCommands(plan: plan).itemCount == 4)
        #expect(ByteCount.text(Int64.min).hasPrefix("-"))
        #expect(ByteCount.sum(Int64.max, 1) == Int64.max)
        #expect(ByteCount.sum(Int64.min, -1) == Int64.min)
    }

    @Test func anOversizedReplyIsRefusedWithoutBeingKept() async throws {
        // Finding: the whole body was buffered before the limit was checked.
        let big = StubServer { _, _ in StubServer.Reply(status: 200, headers: [:], body: Data(repeating: 0x20, count: 50_000)) }
        var configuration = big.configuration()
        configuration.maximumReplyBytes = 10_000
        let error = await libraryErrorAsync { _ = try await WorkshopClient(configuration: configuration).fileDetails(ids: ["5"]) }
        #expect(error?.kind == "network")
        #expect(error?.description.contains("larger than 10000 bytes") == true)
        #expect(big.requests.count == 1)        // not tried again

        // An announced length over the limit is refused before the body is read.
        let announced = StubServer { _, _ in StubServer.Reply(status: 200, headers: ["Content-Length": "900000000"], body: Data("{}".utf8)) }
        let early = await libraryErrorAsync { _ = try await WorkshopClient(configuration: announced.configuration()).fileDetails(ids: ["5"]) }
        #expect(early?.description.contains("larger than") == true)

        let png = Data([0x89, 0x50, 0x4E, 0x47]) + Data(repeating: 1, count: 5000)
        let previews = StubServer { _, _ in StubServer.Reply(status: 200, headers: [:], body: png) }
        var previewConfiguration = previews.configuration()
        previewConfiguration.maximumPreviewBytes = 1000
        let client = WorkshopClient(configuration: previewConfiguration)
        #expect(await libraryErrorAsync { _ = try await client.fetchPreview(address: "https://\(previews.host)/ugc/1/A/") }?.description.contains("larger than 1000 bytes") == true)
        // Within the limit a reply arrives whole.
        previewConfiguration.maximumPreviewBytes = 10_000
        #expect(try await WorkshopClient(configuration: previewConfiguration).fetchPreview(address: "https://\(previews.host)/ugc/1/A/").data == png)
    }
}

@Suite struct NotPublicTests {
    @Test func notFoundItemsOfTheOwnersOwnListsStayInTheDownloadLists() throws {
        // Finding: private or friends-only items (result 9) were called gone and left out.
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try makeStore(scratch)
        try store.saveWantedList(name: "own", kind: .own, source: nil, declaredTotal: nil, entries: [WantedEntry(workshopID: "333")])
        try store.saveWantedList(name: "subscriptions", kind: .subscriptions, source: nil, declaredTotal: nil, entries: [WantedEntry(workshopID: "334")])
        try store.saveWantedList(name: "someone's collection", kind: .collection, source: nil, declaredTotal: nil,
                                 entries: [WantedEntry(workshopID: "444"), WantedEntry(workshopID: "334")])
        try store.saveMetadata(["333", "334", "444"].map { WorkshopFileDetails(workshopID: $0, result: 9, fetchedAt: 1) })
        let plan = try store.sizePlan(freeBytes: 100 * ByteCount.gibibyte)
        let status = Dictionary(uniqueKeysWithValues: plan.rows.map { ($0.workshopID, $0.status) })
        #expect(status == ["333": .notPublic, "334": .notPublic, "444": .unavailable])
        #expect(plan.notPublicCount == 2)
        #expect(plan.unavailableCount == 1)
        let commands = try LibraryStore.downloadCommands(plan: plan)
        #expect(commands.itemCount == 2)
        #expect(commands.notPublicIncluded == 2)
        #expect(commands.files.first?.text.contains("431960 333\n") == true)
        #expect(commands.files.first?.text.contains("444") == false)
    }

    @Test func thePlanSaysWhyTheyAreIncluded() async throws {
        let harness = Harness()
        defer { harness.scratch.remove() }
        _ = await harness.run("wanted", "import", "--kind", "own", harness.file("own.txt", "333\n"))
        let store = try LibraryStore(root: harness.scratch.sub("library"), options: harness.steam.storeOptions(free: 500 * ByteCount.gibibyte))
        try store.saveMetadata([WorkshopFileDetails(workshopID: "333", result: 9, fetchedAt: 1)])
        let plan = await harness.run("wanted", "plan")
        #expect(plan.output.contains("not public: 1"))
        #expect(plan.output.contains("priv"))
        let commands = await harness.run("wanted", "commands")
        #expect(commands.output.contains("workshop_download_item 431960 333"))
    }
}

@Suite struct DepotCompletenessTests {
    @Test func aDepotWithoutALoggedEndWaitsLongAndIsProvisional() throws {
        // Finding: a stalled depot download was imported as complete after 60 s.
        let scratch = Scratch()
        defer { scratch.remove() }
        let steam = FakeSteam(in: scratch)
        steam.makeBaseDepot(logEnd: false)
        write(Data(count: 65536), to: steam.baseDepotFolder().appendingPathComponent("assets/shaders/big.frag"))
        let waiting = try #require(steam.bridge(later: 3000).scan().downloads.first { $0.kind == .baseDepot })
        #expect(waiting.isComplete == false)
        #expect(waiting.reasons.contains { $0.contains("no end of the download is logged") })

        let store = try makeStore(scratch, options: steam.storeOptions())
        var importer = SteamImporter(store: store, bridge: steam.bridge(later: 3000))
        #expect(importer.pass(requireStable: false).events.first { $0.isBase }?.kind == .waiting)
        #expect(try store.status().basePresent == false)

        // After the long quiet period it is taken, marked as provisional.
        var late = SteamImporter(store: store, bridge: steam.bridge(later: 4000))
        let taken = try #require(late.pass(requireStable: false).events.first { $0.isBase })
        #expect(taken.kind == .imported)
        #expect(taken.detail.contains("provisional"))
        #expect(try store.status().baseProvisional != nil)

        // Steam logs the end later: the mark goes, the copy stays.
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        steam.writeLog("content_log.txt", "[\(formatter.string(from: Date().addingTimeInterval(1)))] AppID 431960 finished update, 1 mounted depots (BuildID 1)\n")
        let confirmed = try #require(late.pass(requireStable: false).events.first { $0.isBase })
        #expect(confirmed.detail.contains("no longer provisional"))
        #expect(try store.status().baseProvisional == nil)
    }

    @Test func aLoggedEndBeforeTheLastChangeDoesNotCount() {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        var input = SteamBridge.CompletenessInput(kind: .baseDepot, hasProject: false, isBase: true, newestChange: now.addingTimeInterval(-300),
                                                  partialFiles: [], totalBytes: 1, manifestPresent: false, manifestEntry: nil, itemEvent: nil,
                                                  appUpdateStartedAt: nil, appUpdateInProgress: false, now: now)
        input.appUpdateEndedAt = now.addingTimeInterval(-3600)
        #expect(SteamBridge.decide(input, policy: SteamBridge.Policy()).complete == false)
        input.appUpdateEndedAt = now.addingTimeInterval(-299)
        let decision = SteamBridge.decide(input, policy: SteamBridge.Policy())
        #expect(decision.complete)
        #expect(decision.endSignal)
    }
}

@Suite struct OwnerCopyTests {
    @Test func lockedFilesOfTheSourceDoNotLockOurCopy() throws {
        // Finding: clonefile copied `uchg`, and remove then failed halfway.
        let scratch = Scratch()
        defer { scratch.remove() }
        let source = makeVideoItem(at: scratch.sub("src/locked"), title: "Locked")
        write("hi", to: source.appendingPathComponent("sub/locked.txt"))
        let lockedPath = source.appendingPathComponent("sub/locked.txt").path
        #expect(chflags(lockedPath, UInt32(UF_IMMUTABLE)) == 0)
        let store = try makeStore(scratch)
        let result = try store.importItem(from: source)
        var info = stat()
        #expect(lstat(scratch.sub("library/items/\(result.key)/sub/locked.txt").path, &info) == 0)
        #expect(info.st_flags & UInt32(UF_IMMUTABLE) == 0)
        try store.remove(key: result.key)
        #expect(!exists(scratch.sub("library/items/\(result.key)")))
        #expect(try FileManager.default.contentsOfDirectory(atPath: scratch.sub("library/items").path).isEmpty)
        #expect(try store.item(key: result.key)?.filesPresent == false)
        // The source keeps its flag.
        #expect(lstat(lockedPath, &info) == 0)
        #expect(info.st_flags & UInt32(UF_IMMUTABLE) != 0)
    }

    @Test func aLockedFileInsideTheLibraryCanStillBeRemoved() throws {
        // A library made by the earlier version may already hold a locked copy.
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try makeStore(scratch)
        let result = try store.importItem(from: makeVideoItem(at: scratch.sub("src/a"), title: "A"))
        #expect(chflags(scratch.sub("library/items/\(result.key)/clip.mp4").path, UInt32(UF_IMMUTABLE)) == 0)
        try store.remove(key: result.key, forget: true)
        #expect(try FileManager.default.contentsOfDirectory(atPath: scratch.sub("library/items").path).isEmpty)
        #expect(try store.item(key: result.key) == nil)
    }

    @Test func anEditedCopyAndSteamsCopyDoNotReplaceEachOther() throws {
        // Finding: a folder whose project.json names Workshop id 111 replaced Steam's 111, and back.
        let scratch = Scratch()
        defer { scratch.remove() }
        let steam = FakeSteam(in: scratch)
        makeVideoItem(at: steam.workshopFolder("111"), title: "Item 111")
        let store = try makeStore(scratch, options: steam.storeOptions(free: 500 * ByteCount.gibibyte))
        var importer = SteamImporter(store: store, bridge: steam.bridge())
        #expect(importer.pass(requireStable: false).events.map(\.kind) == [.imported])

        let edit = makeVideoItem(at: scratch.sub("src/myedit"), title: "My edited 111", workshopID: "111")
        let result = try store.importItem(from: edit)
        #expect(result.key.hasPrefix("local-"))
        #expect(result.notes.contains { $0.contains("already holds") })
        #expect(try store.item(key: "111")?.title == "Item 111")
        #expect(try store.item(key: result.key)?.workshopID == "111")
        #expect(importer.pass(requireStable: false).events.map(\.kind) == [.unchanged])
        // Imported again, the edited folder keeps its own key.
        makeVideoItem(at: edit, title: "My edited 111, again", workshopID: "111")
        #expect(try store.importItem(from: edit).key == result.key)
    }

    @Test func aCopyImportedByHandIsNotReplacedBySteamsUnlessNamed() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let steam = FakeSteam(in: scratch)
        let store = try makeStore(scratch, options: steam.storeOptions(free: 500 * ByteCount.gibibyte))
        let edit = makeVideoItem(at: scratch.sub("src/myedit"), title: "My edited 111", workshopID: "111")
        #expect(try store.importItem(from: edit).key == "111")
        makeVideoItem(at: steam.workshopFolder("111"), title: "Item 111")
        var importer = SteamImporter(store: store, bridge: steam.bridge())
        let events = importer.pass(requireStable: false).events
        #expect(events.map(\.kind) == [.skipped])
        #expect(events.first?.detail.contains("imported by hand") == true)
        #expect(try store.item(key: "111")?.title == "My edited 111")
        // Named by id it is replaced.
        #expect(importer.pass(requireStable: false, onlyIDs: ["111"]).events.map(\.kind) == [.replaced])
        #expect(try store.item(key: "111")?.title == "Item 111")
    }

    @Test func aForgottenItemIsNotPulledInAgainByItself() throws {
        // Finding: `remove --forget` was undone by the next steam import.
        let scratch = Scratch()
        defer { scratch.remove() }
        let steam = FakeSteam(in: scratch)
        makeVideoItem(at: steam.workshopFolder("501"))
        let store = try makeStore(scratch, options: steam.storeOptions(free: 500 * ByteCount.gibibyte))
        var importer = SteamImporter(store: store, bridge: steam.bridge())
        _ = importer.pass(requireStable: false)
        try store.remove(key: "501", forget: true)
        #expect(try store.item(key: "501") == nil)
        #expect(importer.pass(requireStable: false).events.map(\.kind) == [.skipped])
        #expect(try store.item(key: "501") == nil)
        // Named, it comes back, and is then an ordinary item again.
        #expect(importer.pass(requireStable: false, onlyIDs: ["501"]).events.map(\.kind) == [.imported])
        #expect(importer.pass(requireStable: false).events.map(\.kind) == [.unchanged])
        // Forgotten again; when Steam's copy changes, it is new and comes in.
        try store.remove(key: "501", forget: true)
        makeVideoItem(at: steam.workshopFolder("501"), title: "Updated", payloadBytes: 5000)
        #expect(importer.pass(requireStable: false).events.map(\.kind) == [.imported])
    }
}

@Suite struct SearchIndexTests {
    @Test func everyItemHasExactlyOneSearchRow() throws {
        // Finding: replacing a row scanned the whole index. Rows are now found by rowid; this
        // checks that they are still replaced, not added.
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try makeStore(scratch)
        let ids = (1...300).map { String(10_000 + $0) }
        try store.saveWantedList(name: "x", kind: .custom, source: nil, declaredTotal: nil, entries: ids.map { WantedEntry(workshopID: $0, title: "Title \($0)") })
        try store.saveMetadata(ids.map { id in
            var record = WorkshopFileDetails(workshopID: id, result: 1, fetchedAt: 1)
            record.title = "Workshop \(id)"
            return record
        })
        func count(_ sql: String) throws -> Int64 { try store.locked { try store.database.scalarInt(sql) ?? -1 } }
        #expect(try count("SELECT COUNT(*) FROM items_fts") == 300)
        #expect(try count("SELECT COUNT(*) FROM search_rows") == 300)
        #expect(try count("SELECT COUNT(*) FROM items_fts f JOIN search_rows s ON s.id = f.rowid WHERE s.key = f.key") == 300)
        var query = ItemQuery()
        query.text = "workshop 10007"
        #expect(try store.search(query).map(\.key) == ["10007"])
        try store.rebuildSearchIndex()
        #expect(try count("SELECT COUNT(*) FROM items_fts") == 300)
        try store.deleteWantedList(name: "x")
        let item = try store.importItem(from: makeVideoItem(at: scratch.sub("src/10007"), title: "Imported"))
        #expect(item.key == "10007")
        try store.remove(key: "10007", forget: true)
        #expect(try count("SELECT COUNT(*) FROM items_fts") == 299)
        #expect(try count("SELECT COUNT(*) FROM search_rows WHERE key = '10007'") == 0)
    }

    @Test func noTextReachesFTSAsSyntax() throws {
        // Finding: a letter that forms one character with a following quote let the quote through.
        #expect(LibraryStore.ftsQuery("\u{0D4E}\"\u{0D4E}:x") == "\"\u{0D4E}\"* \"\u{0D4E}\"* \"x\"*")
        #expect(LibraryStore.ftsQuery("e\u{0301}te\u{0301}") == "\"\u{00E9}t\u{00E9}\"*")
        #expect(LibraryStore.ftsQuery("\"\":*()") == nil)
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try makeStore(scratch)
        try store.saveWantedList(name: "x", kind: .custom, source: nil, declaredTotal: nil, entries: [WantedEntry(workshopID: "5", title: "hello \u{0D4E}")])
        for text in ["\u{0D4E}\"\u{0D4E}:x", "\u{0D4E}\"", "a\u{0301}\"", "\u{0D4E}\u{0022}OR\u{0022}", "x\u{200D}\"y"] {
            var query = ItemQuery()
            query.text = text
            #expect(throws: Never.self, "\(text)") { _ = try store.search(query) }
        }
        var query = ItemQuery()
        query.text = "hello\""
        #expect(try store.search(query).map(\.key) == ["5"])
    }

    @Test func aLargeSavedPageIsReadInOnePass() {
        // Finding: ids were de-duplicated with Array.contains. 20 000 links with repeats.
        var html = "<!doctype html><html><body>"
        for index in 0..<20_000 {
            html += "<a href=\"https://steamcommunity.com/sharedfiles/filedetails/?id=\(100_000 + index % 15_000)\">x</a>"
        }
        html += "</body></html>"
        let page = WantedSource.parsePage(html: html)
        #expect(page.entries.count == 15_000)
        #expect(page.entries.first?.workshopID == "100000")
    }
}
