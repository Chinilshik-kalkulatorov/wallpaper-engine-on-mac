import Foundation
import LibraryKit
import Testing
@testable import DriftglassCore

@Suite struct LibraryServiceImportTests {
    @Test func addedPathsAreCopiedIntoTheLibraryAndTheSourceStays() throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        let world = LibraryWorld(sandbox: sandbox)
        // A folder that holds an item folder, a bare video, and something that is neither.
        try world.videoItem("pack/Океан", title: "Океан на закате")
        try sandbox.file("pack/clip.mp4", "video bytes")
        try sandbox.file("pack/notes.txt")
        let scene = try world.sceneItem("alone/scene", title: "Город")
        let text = try sandbox.file("other/readme.txt")
        let empty = try sandbox.folder("empty")
        let pack = sandbox.root.appendingPathComponent("pack")
        let before = world.fingerprint(pack)

        let lines = world.service.importPaths([pack.path, scene.path, text.path, empty.path, "/nonexistent/x.mp4", "relative/path"])
        // Failures first (they are known before anything is copied), then the imports in order.
        #expect(lines.map(\.outcome) == [.failed(.notAWallpaper), .failed(.emptyFolder), .failed(.missingOnDisk), .imported, .imported, .imported])
        // The children of a folder come in the order of the system's language; the single item last.
        #expect(Set(lines.suffix(3).prefix(2).map(\.title)) == ["clip", "Океан на закате"] && lines.last?.title == "Город")
        #expect(world.fingerprint(pack) == before)

        let entries = try world.entries()
        // Russian order: Cyrillic titles before Latin ones.
        #expect(entries.map(\.title) == ["Город", "Океан на закате", "clip"])
        #expect(entries.map(\.kind) == [.scene, .video, .video])
        #expect(entries.allSatisfy { $0.isPresent && $0.origin == .local && $0.id.hasPrefix("local-") })
        let clip = try #require(entries.last)
        let folder = try #require(clip.folderPath)
        #expect(folder == world.libraryRoot.appendingPathComponent("items/\(clip.id)").path)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder).sorted() == ["clip.mp4", "project.json"])
        #expect(clip.downloadCommand == nil)

        // The same paths again: nothing is copied twice.
        let again = world.service.importPaths([pack.path])
        #expect(again.map(\.outcome) == [.unchanged, .unchanged])
        #expect(try world.entries().count == 3)
    }

    @Test func theFreeSpaceFloorIsReportedWithItsNumbers() throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        let world = LibraryWorld(sandbox: sandbox)
        let clip = try sandbox.file("clip.mp4", "video bytes")
        world.space.free = (5 << 30) + 100
        let lines = world.service.importPaths([clip.path])
        guard case .failed(.noSpace(let needed, let free, let floor, let missing)) = lines.first?.outcome else {
            Issue.record("expected a refusal for space, got \(lines)")
            return
        }
        #expect(free == (5 << 30) + 100)
        #expect(floor == 5 << 30)
        #expect(needed > 100 && missing == needed - 100)
        #expect(try world.entries().isEmpty)
        let message = LibraryPresentation.importMessage(lines)
        #expect(message.isError)
        #expect(message.text.contains("свободно 5,00 ГБ") && message.text.contains("свободными должны остаться 5,00 ГБ"))
        world.space.free = 100 << 30
        #expect(world.service.importPaths([clip.path]).map(\.outcome) == [.imported])
    }

    @Test func aBaseInstallationDroppedOnTheWindowIsImportedAsTheBase() throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        let world = LibraryWorld(sandbox: sandbox)
        try sandbox.file("wallpaper_engine/assets/shaders/a.frag", "void main() {}")
        try world.videoItem("wallpaper_engine/projects/defaultprojects/waves", title: "Stock waves")
        #expect(try world.service.snapshot(filter: LibraryFilter()).base == .missing)
        let lines = world.service.importPaths([sandbox.root.appendingPathComponent("wallpaper_engine").path])
        #expect(lines.map(\.outcome) == [.base(stockItems: 1)])
        let snapshot = try world.service.snapshot(filter: LibraryFilter())
        #expect(snapshot.base == .present)
        #expect(snapshot.entries.map(\.origin) == [.stock])
        // A stock wallpaper belongs to the base files.
        #expect(world.service.remove(keys: snapshot.entries.map(\.id)).map(\.failure) == [.stockItem])
    }
}

@Suite struct LibraryServiceReadingTests {
    @Test func filtersSearchAndOrders() throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        let world = LibraryWorld(sandbox: sandbox)
        let ocean = try world.videoItem("src/a", title: "Океан на закате", tags: ["Nature", "Video"])
        let city = try world.sceneItem("src/b", title: "Город ночью")
        let alpha = try world.videoItem("src/c", title: "alpha clock")
        _ = world.service.importPaths([ocean.path])
        // The date an item was added has whole seconds.
        Thread.sleep(forTimeInterval: 1.1)
        _ = world.service.importPaths([city.path, alpha.path])
        let all = try world.entries()
        #expect(all.map(\.title) == ["Город ночью", "Океан на закате", "alpha clock"])
        let key = Dictionary(uniqueKeysWithValues: all.map { ($0.title, $0.id) })
        let oceanKey = try #require(key["Океан на закате"])
        let cityKey = try #require(key["Город ночью"])

        var filter = LibraryFilter()
        #expect(!filter.isNarrowing)
        filter.text = "закат"
        #expect(filter.isNarrowing)
        #expect(try world.entries(filter).map(\.id) == [oceanKey])
        filter.text = "nature"  // a tag, through the full-text index
        #expect(try world.entries(filter).map(\.id) == [oceanKey])
        filter.text = "\"*:("  // nothing a user types is syntax
        #expect(try world.entries(filter).isEmpty)
        filter = LibraryFilter()
        filter.kind = .scene
        #expect(try world.entries(filter).map(\.id) == [cityKey])

        #expect(try world.service.setFavourite(keys: [cityKey, oceanKey], true) == 2)
        #expect(try world.service.setFavourite(keys: [cityKey], true) == 0)
        #expect(try world.service.setFavourite(keys: [oceanKey], false) == 1)
        filter = LibraryFilter()
        filter.favouritesOnly = true
        #expect(try world.entries(filter).map(\.id) == [cityKey])
        #expect(try world.entries(filter).first?.isFavourite == true)

        try world.service.createCollection("Вечер")
        #expect(try world.service.addToCollection("Вечер", keys: [oceanKey, cityKey]) == 2)
        try world.service.renameCollection("Вечер", to: "Ночь")
        #expect(try world.service.removeFromCollection("Ночь", keys: [cityKey]) == 1)
        let snapshot = try world.service.snapshot(filter: LibraryFilter())
        #expect(snapshot.collections == [CollectionInfo(name: "Ночь", keys: [oceanKey])])
        filter = LibraryFilter()
        filter.collection = "Ночь"
        #expect(try world.entries(filter).map(\.id) == [oceanKey])
        try world.service.deleteCollection("Ночь")
        #expect(try world.service.snapshot(filter: LibraryFilter()).collections.isEmpty)

        filter = LibraryFilter()
        filter.sort = .added
        #expect(try world.entries(filter).last?.id == oceanKey)
        // Recently used: by the history of applied wallpapers.
        try world.service.recordApplied(key: oceanKey, display: 1)
        filter.sort = .recent
        #expect(try world.entries(filter).first?.id == oceanKey)

        // Present or not yet downloaded.
        try world.want("777", title: "Желаемое")
        filter = LibraryFilter()
        filter.presence = .missing
        let missing = try world.entries(filter)
        #expect(missing.map(\.id) == ["777"])
        #expect(missing.first?.isPresent == false && missing.first?.folderPath == nil && missing.first?.title == "Желаемое")
        #expect(missing.first?.downloadCommand == "workshop_download_item 431960 777")
        filter.presence = .present
        #expect(try world.entries(filter).count == 3)
        let counts = try world.service.snapshot(filter: filter)
        #expect(counts.totalCount == 4 && counts.presentCount == 3 && counts.missingCount == 1)
    }

    @Test func removingDeletesOurCopyOnly() throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        let world = LibraryWorld(sandbox: sandbox)
        let local = try world.videoItem("src/own", title: "Своё")
        let workshop = try world.videoItem("src/4242", title: "Из Мастерской")
        _ = world.service.importPaths([local.path, workshop.path])
        try world.want("888")
        let entries = try world.entries()
        let localKey = try #require(entries.first { $0.title == "Своё" }?.id)
        let before = world.fingerprint(sandbox.root.appendingPathComponent("src"))

        let removals = world.service.remove(keys: [localKey, "4242", "888", "no-such-key"])
        #expect(removals.map(\.key) == [localKey, "4242", "888"])
        #expect(removals.map(\.deletedFiles) == [true, true, false])
        #expect(removals.map(\.keptAsMissing) == [false, true, false])
        #expect(removals.allSatisfy { $0.failure == nil })
        // The sources are untouched; of the library's copies nothing is left.
        #expect(world.fingerprint(sandbox.root.appendingPathComponent("src")) == before)
        #expect(try FileManager.default.contentsOfDirectory(atPath: world.libraryRoot.appendingPathComponent("items").path).isEmpty)
        // The Workshop item stays as a wallpaper that is not downloaded; the others are gone,
        // the wanted record from its list as well.
        let left = try world.entries()
        #expect(left.map(\.id) == ["4242"])
        #expect(left.first?.isPresent == false && left.first?.downloadCommand == "workshop_download_item 431960 4242")
        #expect(try world.service.wantedSummary().lists.first?.itemCount == 0)
    }
}

@Suite struct LibraryServiceSteamTests {
    @Test func aMissingSteamFolderIsSaid() throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        let world = LibraryWorld(sandbox: sandbox)
        let look = world.service.steamLook(.watch)
        #expect(!look.status.steamFound && look.status.base == .missing && look.status.waitingCount == 0)
        #expect(Text.steamStatusLine(look.status, checked: true) == "Steam не найден · базовые файлы Wallpaper Engine: нет · ждут импорта: 0")
        #expect(LibraryPresentation.steamMessage(look, mode: .watch) == nil)
        #expect(LibraryPresentation.steamMessage(look, mode: .now) == LibraryPresentation.Summary(text: Text.steamNotFound, isError: true))
    }

    @Test func theRegularLookImportsWhatIsFinishedAndStable() throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        let world = LibraryWorld(sandbox: sandbox)
        try world.steamItem("9001", title: "Закат")
        try world.steamBaseDepot()
        try world.steamItem("9004", title: "Ещё пишется", agedSeconds: 0)
        let steamBefore = world.fingerprint(world.steamRoot)

        // Only a look: nothing is imported.
        let status = world.service.steamLook(.statusOnly).status
        #expect(status.steamFound && status.readyItems == 1 && status.baseReady && status.arriving.map(\.workshopID) == ["9004"])
        #expect(status.arriving.first?.isBase == false && (status.arriving.first?.bytes ?? 0) > 0)
        #expect(try world.entries().isEmpty)

        // The first regular look sees the downloads and waits for the next one.
        let first = world.service.steamLook(.watch)
        #expect(first.taken.isEmpty && !first.changedLibrary && first.status.waitingCount == 2)
        // The second finds them unchanged and imports: the base first, provisionally (no end was logged).
        let second = world.service.steamLook(.watch)
        #expect(second.taken.map(\.isBase) == [true, false])
        #expect(second.taken.first?.provisional == true && second.taken.first?.stockItems == 1)
        #expect(second.taken.last?.title == "Закат")
        #expect(second.status.waitingCount == 0 && second.status.arriving.count == 1)
        guard case .provisional = second.status.base else {
            Issue.record("the base should be provisional: \(second.status.base)")
            return
        }
        #expect(Text.steamStatusLine(second.status, checked: true)
            == "Steam найден · базовые файлы Wallpaper Engine: взяты предварительно · ждут импорта: 0 · загружаются: 1")
        let entries = try world.entries()
        #expect(Set(entries.map(\.id)) == ["9001", "stock-waves"])
        #expect(entries.first { $0.id == "9001" }?.origin == .workshop)
        // The Windows program of the depot is left behind.
        #expect(FileManager.default.fileExists(atPath: world.libraryRoot.appendingPathComponent("base/assets/shaders/genericimage2.frag").path))
        #expect(!FileManager.default.fileExists(atPath: world.libraryRoot.appendingPathComponent("base/bin").path))
        // A third look has nothing to say.
        let third = world.service.steamLook(.watch)
        #expect(!third.changedLibrary && LibraryPresentation.steamMessage(third, mode: .watch) == nil)

        // Steam logs the end: the base is final.
        try world.logDepotEnd()
        let confirmed = world.service.steamLook(.now)
        #expect(confirmed.baseConfirmed && confirmed.status.base == .present && confirmed.taken.isEmpty)
        #expect(LibraryPresentation.steamMessage(confirmed, mode: .now)?.text == Text.steamBaseConfirmed + " " + Text.steamArrivingCount(1))

        // The button takes a finished download at once, without waiting for a second look.
        world.age(world.steamRoot.appendingPathComponent("steamapps/workshop/content/431960/9004"), seconds: 600)
        let now = world.service.steamLook(.now)
        #expect(now.taken.map(\.title) == ["Ещё пишется"] && now.status.arriving.isEmpty)

        // Nothing in the Steam tree was written: the log is the test's own.
        let after = world.fingerprint(world.steamRoot).filter { !$0.hasPrefix("logs") && !$0.contains("/9004") }
        #expect(after == steamBefore.filter { !$0.contains("/9004") })
    }

    @Test func aRemovedCopyComesBackOnlyWhenAskedFor() throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        let world = LibraryWorld(sandbox: sandbox)
        try world.steamItem("9001", title: "Закат")
        #expect(world.service.steamLook(.now).taken.count == 1)
        #expect(world.service.remove(keys: ["9001"]).first?.keptAsMissing == true)

        let look = world.service.steamLook(.now)
        #expect(look.taken.isEmpty && look.status.removedEarlier == 1 && look.status.waitingCount == 0)
        #expect(LibraryPresentation.steamMessage(look, mode: .now)?.text == Text.steamNothingNew + " " + Text.steamRemovedEarlier(1))
        #expect(world.service.steamLook(.watch).taken.isEmpty)

        let asked = world.service.steamLook(.only(["9001", "555"]))
        #expect(asked.taken.map(\.title) == ["Закат"])
        #expect(asked.notDownloaded == ["555"] && asked.stillArriving.isEmpty && asked.status.removedEarlier == 0)
        let message = try #require(LibraryPresentation.steamMessage(asked, mode: .only(["9001", "555"])))
        #expect(message.isError && message.text.contains(Text.steamTookItems(["Закат"])) && message.text.contains(Text.steamHasNotDownloaded(["555"])))
        #expect(try world.entries().first?.isPresent == true)

        // Asked for while it is still being written.
        try world.steamItem("9007", title: "Пишется", agedSeconds: 0)
        let early = world.service.steamLook(.only(["9007"]))
        #expect(early.taken.isEmpty && early.stillArriving == ["9007"])
    }

    @Test func anImportThatIsRefusedForSpaceIsSaidOnceByTheRegularLook() throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        let world = LibraryWorld(sandbox: sandbox)
        try world.steamItem("9001", title: "Закат")
        world.space.free = (5 << 30) + 10
        _ = world.service.steamLook(.watch)
        let refused = world.service.steamLook(.watch)
        guard case .noSpace(_, let free, let floor, _) = refused.failures.first else {
            Issue.record("expected a refusal for space: \(refused.failures)")
            return
        }
        #expect(free == (5 << 30) + 10 && floor == 5 << 30)
        #expect(refused.status.failing == 1)
        #expect(Text.steamStatusLine(refused.status, checked: true).hasSuffix("не удалось импортировать: 1"))
        #expect(LibraryPresentation.steamMessage(refused, mode: .watch)?.isError == true)
        // The same refusal again is not news; the status still shows it.
        let again = world.service.steamLook(.watch)
        #expect(again.failures.isEmpty && again.status.failing == 1)
        // With room it goes through.
        world.space.free = 100 << 30
        #expect(world.service.steamLook(.watch).taken.count == 1)
    }
}

@Suite struct LibraryServiceWantedTests {
    static func catalogue(_ stub: @escaping @Sendable () -> String) -> @Sendable (WebStub.Request) -> WebStub.Reply {
        { request in
            if request.method == "GET" { return WebStub.Reply(body: WebStub.png) }
            if request.path.contains("GetCollectionDetails") {
                return WebStub.collectionReply(id: request.ids.first ?? "", children: ["9001", "9002", "9003"])
            }
            let known: [String: (String, Int64, [String])] = [
                "9001": ("Закат", 2 << 20, ["Video"]), "9002": ("Туманный лес", 3 << 20, ["Scene"]),
                "9005": ("Ночной город", 40 << 20, ["Video"]), "9006": ("Большой океан", 7 << 30, ["Scene"]),
            ]
            return WebStub.detailsReply(request.ids.map { id in
                guard let entry = known[id] else { return ["publishedfileid": id, "result": 9] }
                return WebStub.details(id: id, title: entry.0, size: entry.1, tags: entry.2, previewHost: stub())
            })
        }
    }

    final class HostBox: @unchecked Sendable {
        private let lock = NSLock()
        private var value = ""
        var host: String {
            get { lock.withLock { value } }
            set { lock.withLock { value = newValue } }
        }
    }

    final class PhaseLog: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [String] = []
        func add(_ phase: MetadataPhase, _ done: Int, _ total: Int) { lock.withLock { values.append("\(phase == .details ? "d" : "p") \(done)/\(total)") } }
        var all: [String] { lock.withLock { values } }
    }

    @Test func aCollectionBecomesAWantedListWithTitlesSizesAndPictures() async throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        let box = HostBox()
        let web = WebStub(handler: Self.catalogue { box.host })
        box.host = web.host
        let world = LibraryWorld(sandbox: sandbox, web: web)

        do {
            _ = try await world.service.importCollection("не адрес")
            Issue.record("something that is no address was accepted")
        } catch {
            #expect(LibraryFailure(error) == .notWorkshopAddress)
        }
        #expect(web.requests.isEmpty)

        let report = try await world.service.importCollection("https://steamcommunity.com/sharedfiles/filedetails/?id=900")
        #expect(report.listName == "collection-900" && report.total == 3 && report.added == 3 && report.present == 0 && report.complete == true)
        // Only ids went out, by POST, to the two methods.
        #expect(web.requests.map(\.method) == ["POST"] && web.requests.first?.ids == ["900"])
        var summary = try world.service.wantedSummary()
        #expect(summary.lists == [WantedSummary.ListInfo(name: "collection-900", kind: "collection", itemCount: 3, presentCount: 0)])
        #expect(summary.needingMetadata == 3 && summary.wantedCount == 3 && summary.unknownSizeCount == 3)
        #expect(try world.entries().map(\.title) == [Text.untitledWorkshopItem("9001"), Text.untitledWorkshopItem("9002"), Text.untitledWorkshopItem("9003")])

        let log = PhaseLog()
        let metadata = await world.service.refreshMetadata { phase, done, total in log.add(phase, done, total) }
        #expect(metadata.failure == nil && metadata.asked == 3 && metadata.answered == 3 && metadata.notPublic == 1)
        #expect(metadata.previewsWanted == 2 && metadata.previewsFetched == 2 && metadata.previewsFailed == 0)
        #expect(log.all == ["d 0/3", "d 3/3", "p 0/2", "p 1/2", "p 2/2"])
        let entries = try world.entries()
        let forest = try #require(entries.first { $0.id == "9002" })
        #expect(forest.title == "Туманный лес" && forest.kind == .scene && forest.sizeBytes == 3 << 20 && !forest.isPresent && !forest.notPublic)
        #expect(forest.previewPath?.hasSuffix("/library/cache/previews/9002.png") == true)
        #expect(entries.first { $0.id == "9003" }?.notPublic == true)
        summary = try world.service.wantedSummary()
        #expect(summary.needingMetadata == 0 && summary.needingPreviews == 0)
        #expect(summary.wantedCount == 2 && summary.wantedBytes == 5 << 20 && summary.unavailableCount == 1)

        // A second run has nothing to ask.
        let requests = web.requests.count
        let again = await world.service.refreshMetadata { _, _, _ in }
        #expect(again.asked == 0 && again.previewsWanted == 0 && web.requests.count == requests)
        #expect(LibraryPresentation.metadataMessage(again) == LibraryPresentation.Summary(text: Text.metadataNothingToDo, isError: false))
    }

    @Test func beingOfflineIsSaidAndNothingIsLost() async throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        let box = HostBox()
        let web = WebStub(handler: Self.catalogue { box.host })
        box.host = web.host
        let world = LibraryWorld(sandbox: sandbox, web: web)
        let list = try sandbox.file("ids.txt", "9005\nworkshop_download_item 431960 9006\n# a comment\nnot an id\n")
        let report = try world.service.importWantedFiles([list.path])
        #expect(report.listName == "manual" && report.total == 2 && report.rejectedLines == 1 && !report.kindGuessed)
        #expect(LibraryPresentation.wantedImportMessage(report).text
            == Text.wantedImported(list: "свой список", total: 2, added: 2, present: 0) + " " + Text.wantedRejectedLines(1))

        web.offline = true
        let offline = await world.service.refreshMetadata { _, _, _ in }
        guard case .network = offline.failure else {
            Issue.record("expected a network failure: \(String(describing: offline.failure))")
            return
        }
        let message = LibraryPresentation.metadataMessage(offline)
        #expect(message.isError && message.text.hasPrefix("Нет связи с Мастерской Steam"))
        // The list is still there and the rest of the library works.
        #expect(try world.entries().map(\.id) == ["9005", "9006"])
        #expect(try world.service.wantedSummary().needingMetadata == 2)

        web.offline = false
        let online = await world.service.refreshMetadata { _, _, _ in }
        #expect(online.failure == nil && online.answered == 2 && online.previewsFetched == 2)
        #expect(try world.entries().map(\.title) == ["Большой океан", "Ночной город"])
    }

    @Test func thePlanOrdersCommandsAndLeavesOutWhatDoesNotFit() async throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        let box = HostBox()
        let web = WebStub(handler: Self.catalogue { box.host })
        box.host = web.host
        let world = LibraryWorld(sandbox: sandbox, web: web)
        _ = try world.service.importWantedFiles([try sandbox.file("ids.txt", "9005\n9006\n9002\n").path])
        _ = await world.service.refreshMetadata { _, _, _ in }

        // 10 GiB free, 5 GiB must stay free, 827 MiB are set aside for the base files.
        world.space.free = 10 << 30
        let summary = try world.service.wantedSummary()
        #expect(summary.wantedCount == 3 && summary.unknownSizeCount == 0)
        #expect(summary.baseReserveBytes == 827 << 20 && summary.availableBytes == (5 << 30) - (827 << 20))
        #expect(summary.fitCount == 2 && summary.fitBytes == 43 << 20)
        let text = Text.wantedSummaryText(summary)
        #expect(text.contains("Не загружено: 3, всего 7,04 ГБ.") && text.contains("под базовые файлы отложено 827 МБ")
            && text.contains("Помещается сейчас: 2 из 3 с известным размером, 43,0 МБ."))

        // Scenes before video, small before large; what does not fit is left out.
        var batch = try world.service.commands(limit: 5, fittingOnly: true)
        #expect(batch.text == "workshop_download_item 431960 9002\nworkshop_download_item 431960 9005\n")
        #expect(batch.itemCount == 2 && batch.totalBytes == 43 << 20 && batch.leftOut == 1)
        // A favourite goes first.
        _ = try world.service.setFavourite(keys: ["9005"], true)
        batch = try world.service.commands(limit: 1, fittingOnly: true)
        #expect(batch.text == "workshop_download_item 431960 9005\n")

        // The whole list as a file, in plan order; never inside a Steam folder.
        let saved = sandbox.root.appendingPathComponent("commands.txt")
        let all = try world.service.saveCommands(to: saved.path)
        #expect(all.itemCount == 3)
        #expect(try String(contentsOf: saved, encoding: .utf8)
            == "workshop_download_item 431960 9005\nworkshop_download_item 431960 9002\nworkshop_download_item 431960 9006\n")
        try FileManager.default.createDirectory(at: world.steamRoot, withIntermediateDirectories: true)
        let inSteam = world.steamRoot.appendingPathComponent("commands.txt")
        do {
            _ = try world.service.saveCommands(to: inSteam.path)
            Issue.record("a file inside the Steam folder was written")
        } catch {
            guard case .steamRefused = LibraryFailure(error) else {
                Issue.record("expected a refusal: \(error)")
                return
            }
        }
        #expect(!FileManager.default.fileExists(atPath: inSteam.path))

        // When Steam has downloaded one and the import took it, it is no longer wanted.
        try world.steamItem("9002", title: "Туманный лес")
        #expect(world.service.steamLook(.now).taken.map(\.title) == ["Туманный лес"])
        #expect(try world.entries().first { $0.id == "9002" }?.isPresent == true)
        #expect(try world.service.wantedSummary().wantedCount == 2)

        // Deleting the list drops its wallpapers that are not here, except the favourite.
        #expect(try world.service.deleteWantedList("manual") == 1)
        #expect(Set(try world.entries().map(\.id)) == ["9002", "9005"])
        #expect(try world.service.wantedSummary().lists.isEmpty)
    }

    @Test func savedPagesAndTextListsAreNotMixed() throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        let world = LibraryWorld(sandbox: sandbox)
        let empty = try sandbox.file("empty.txt", "# nothing here\n")
        #expect(throws: LibraryFailure.noItemsInSource) { try world.service.importWantedFiles([empty.path]) }
        // A page whose list cannot be told is stored as a list of its own, and that is said.
        let page = try sandbox.file("page.html", """
            <!DOCTYPE html><html><body>
            <div class="workshopItem"><a href="https://steamcommunity.com/sharedfiles/filedetails/?id=4141" class="ugc" data-publishedfileid="4141">
            <div class="workshopItemTitle ellipsis">A saved item</div></a></div>
            </body></html>
            """)
        let report = try world.service.importWantedFiles([page.path])
        #expect(report.total == 1 && report.listName == "manual" && report.kindGuessed)
        #expect(LibraryPresentation.wantedImportMessage(report).text.hasSuffix(Text.wantedKindGuessed))
        let ids = try sandbox.file("ids.txt", "4242\n")
        #expect(throws: LibraryFailure.mixedSources) { try world.service.importWantedFiles([page.path, ids.path]) }
    }
}
