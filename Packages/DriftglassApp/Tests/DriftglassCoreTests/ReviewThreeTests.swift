import Foundation
import LibraryKit
import Testing
@testable import DriftglassCore

// Regression tests for the review of increment 3 of the window app. Each test is the scenario of
// one finding, as the review ran it, with what must hold now.

/// A process id that no process has.
private func deadProcessID() -> Int32 {
    var candidate: Int32 = 99_990
    while candidate > 90_000 {
        if kill(candidate, 0) != 0, errno == ESRCH { return candidate }
        candidate -= 1
    }
    return candidate
}

@Suite @MainActor struct RecordRemovalTests {
    @Test func aRecordThatCarriesMarksIsDroppedOnlyAfterAQuestion() async throws {
        let fixture = try ModelFixture()
        defer { fixture.sandbox.remove() }
        await fixture.model.start(startAgent: false)
        // Workshop item 100: a favourite, in a collection, with saved settings.
        await fixture.model.execute(.setFavourite(keys: ["100"], true))
        await fixture.model.execute(.createCollection("Мои", adding: ["100"]))
        _ = await fixture.model.library.run { service in
            try service.changeSettings(key: "100") { saved in
                saved.properties = ["speed": .number(4)]
                saved.soundOn = true
                saved.networkAllowed = true
            }
        }
        await fixture.model.execute(.reloadLibraryQuietly)
        #expect(fixture.entry("100")?.hasSavedSettings == true && fixture.entry("200")?.hasSavedSettings == false)

        // Its copy is deleted (the window asks; the question promises that everything stays).
        let copy = fixture.model.removalPlan(for: ["100"])
        #expect(copy.needsConfirmation && copy.copies.map(\.id) == ["100"] && !copy.recordsCarryMarks && copy.localCopies == 0)
        await fixture.model.execute(.removeItems(["100"]))
        #expect(fixture.entry("100")?.isPresent == false && fixture.entry("100")?.isFavourite == true)
        #expect(fixture.model.collections == [CollectionInfo(name: "Мои", keys: ["100"])])

        // What is left is a record. It carries marks, so dropping it needs a question that names them.
        let plan = fixture.model.removalPlan(for: ["100"])
        #expect(plan.records.map(\.id) == ["100"] && plan.copies.isEmpty)
        #expect(plan.needsConfirmation && plan.recordsCarryMarks)
        #expect(plan.recordFavourites == 1 && plan.recordsInCollections == 1 && plan.recordsWithSettings == 1)
        #expect(plan.recordMarks == "отметка «избранное» (1), места в коллекциях (1), сохранённые настройки (1)")
        #expect(Text.removeTitle(dropsOnlyRecords: true, asks: plan.recordsCarryMarks) == "Убрать из списка…")
        let question = Text.confirmDropText(records: plan.records.count, recordMarks: plan.recordMarks ?? "")
        #expect(question.contains("отметка «избранное» (1)") && question.contains("места в коллекциях (1)")
            && question.contains("сохранённые настройки (1)") && question.contains("Вернуть это будет нельзя."))
        #expect(Text.confirmDropTitle(["Океан"]) == "Убрать «Океан» из списка?")

        // Declined (nothing is performed): everything the owner made is still there.
        let kept = try fixture.world.service.savedSettings(key: "100")
        #expect(kept == SavedSettings(properties: ["speed": .number(4)], soundOn: true, networkAllowed: true))
        #expect(fixture.entry("100")?.isFavourite == true)

        // Accepted: the record goes, and the message says that its marks went with it.
        await fixture.model.execute(.removeItems(plan.keys))
        #expect(fixture.entry("100") == nil)
        #expect(fixture.model.message?.text == Text.removedRecords(1, withMarks: 1))
        #expect(fixture.model.message?.text.contains("Вместе с ними убраны их отметки, места в коллекциях и настройки") == true)
        #expect(fixture.model.collections == [CollectionInfo(name: "Мои", keys: [])])
    }

    @Test func aBareRecordStillGoesWithoutAQuestionAndEachMarkAloneAsks() async throws {
        let fixture = try ModelFixture(items: false)
        defer { fixture.sandbox.remove() }
        for id in ["1", "2", "3", "4"] { try fixture.world.want(id, title: "Wanted \(id)") }
        await fixture.model.start(startAgent: false)
        await fixture.model.execute(.setFavourite(keys: ["2"], true))
        await fixture.model.execute(.createCollection("К", adding: ["3"]))
        _ = await fixture.model.library.run { try $0.changeSettings(key: "4") { $0.soundOn = false } }
        await fixture.model.execute(.reloadLibraryQuietly)

        let bare = fixture.model.removalPlan(for: ["1"])
        #expect(bare.records.count == 1 && !bare.needsConfirmation && bare.recordMarks == nil)
        #expect(Text.removeTitle(dropsOnlyRecords: true, asks: bare.recordsCarryMarks) == Text.buttonDropRecord)
        #expect(fixture.model.removalPlan(for: ["2"]).needsConfirmation && fixture.model.removalPlan(for: ["2"]).recordMarks == "отметка «избранное» (1)")
        #expect(fixture.model.removalPlan(for: ["3"]).needsConfirmation && fixture.model.removalPlan(for: ["3"]).recordMarks == "места в коллекциях (1)")
        #expect(fixture.model.removalPlan(for: ["4"]).needsConfirmation && fixture.model.removalPlan(for: ["4"]).recordMarks == "сохранённые настройки (1)")
        let all = fixture.model.removalPlan(for: ["1", "2", "3", "4"])
        #expect(all.recordFavourites == 1 && all.recordsInCollections == 1 && all.recordsWithSettings == 1 && all.needsConfirmation)

        await fixture.model.execute(.removeItems(["1"]))
        #expect(fixture.entry("1") == nil && fixture.model.message?.text == Text.removedRecords(1))
        #expect(Text.removedRecords(1) == "Убрано из списков незагруженных: 1.")
    }

    @Test func theQuestionBeforeCopiesGoSaysWhatHappensToEachKind() {
        let text = Text.confirmRemoveText(copies: 3, bytes: 3 << 20, workshop: 1, records: 2, folder: "~/lib", local: 2,
                                          recordMarks: Text.recordMarks(favourites: 1, collections: 0, settings: 2))
        #expect(text == "Будет удалена только копия Wallpaper Engine в ~/lib (обоев: 3, 3,0 МБ). Исходные файлы и папка Steam не затрагиваются. "
            + "Обои Мастерской (1) останутся в сетке как «не загружено»: отметки, коллекции и настройки сохранятся. "
            + "Свои обои (2) уходят из библиотеки целиком, вместе с отметками, местами в коллекциях и настройками. "
            + "Записи о незагруженных обоях (2) будут убраны из сетки и из списков желаемого. "
            + "С ними пропадут: отметка «избранное» (1), сохранённые настройки (2). Вернуть это будет нельзя.")
        #expect(Text.recordMarks(favourites: 0, collections: 0, settings: 0) == nil)
    }

    @Test func aCopyIsNotDeletedUnderAWallpaperTheAgentDidNotTakeOff() async throws {
        let fixture = try ModelFixture()
        defer { fixture.sandbox.remove() }
        await fixture.model.start(startAgent: false)
        await fixture.model.execute(.apply(itemID: "100", display: nil))
        fixture.agent.refusesStop = true
        await fixture.model.execute(.removeItems(["100", "300"]))
        // The one that is playing stays, with its files; the other one went.
        #expect(fixture.entry("100")?.isPresent == true && FileManager.default.fileExists(atPath: fixture.folder("100") + "/loop.mp4"))
        #expect(fixture.entry("300")?.isPresent == false)
        #expect(fixture.model.displays.first?.wallpaper?.source == fixture.folder("100"))
        let message = try #require(fixture.model.message)
        #expect(message.isError && message.text.contains(Text.removeFailedLine("Океан", Text.failure(.stillShowing)))
            && !message.text.contains(Text.removedWasShowing))
        // Once the agent takes it off, the copy goes.
        fixture.agent.refusesStop = false
        await fixture.model.execute(.removeItems(["100"]))
        #expect(fixture.entry("100")?.isPresent == false && fixture.model.message?.text.contains(Text.removedWasShowing) == true)
        // An agent that is not running shows nothing: the copy goes without it.
        fixture.agent.running = false
        await fixture.model.execute(.removeItems(["200"]))
        #expect(fixture.entry("200")?.isPresent == false && fixture.model.message?.isError == false)
    }

    @Test func deletingAWantedListKeepsARecordWithSavedSettings() async throws {
        let fixture = try ModelFixture(items: false)
        defer { fixture.sandbox.remove() }
        try fixture.world.want("71", title: "Plain")
        try fixture.world.want("72", title: "With settings")
        _ = try fixture.world.service.changeSettings(key: "72") { $0.properties = ["speed": .number(3)] }
        #expect(try fixture.world.service.deleteWantedList("manual") == 1)
        #expect(try fixture.world.entries().map(\.id) == ["72"])
        #expect(try fixture.world.service.savedSettings(key: "72").properties == ["speed": .number(3)])
    }
}

@Suite @MainActor struct StockSoundTests {
    @Test func theSoundSwitchOfADisplayIsSavedForAStockWallpaper() async throws {
        let fixture = try ModelFixture()
        defer { fixture.sandbox.remove() }
        // The base installation with a stock wallpaper in the default group and one in another.
        try fixture.sandbox.file("wallpaper_engine/assets/shaders/a.frag", "void main() {}")
        try fixture.world.videoItem("wallpaper_engine/projects/defaultprojects/waves", title: "Stock waves")
        try fixture.world.videoItem("wallpaper_engine/projects/extras/rain", title: "Stock rain")
        #expect(fixture.world.service.importPaths([fixture.sandbox.root.appendingPathComponent("wallpaper_engine").path]).map(\.outcome) == [.base(stockItems: 2)])
        fixture.agent.capabilities = ["video", "mute"]
        await fixture.model.start(startAgent: false)
        let waves = try #require(fixture.entry("stock-waves"))
        let rain = try #require(fixture.entry("stock-extras-rain"))
        #expect(waves.folderPath == fixture.world.libraryRoot.appendingPathComponent("base/projects/defaultprojects/waves").path)

        // The folder of a stock wallpaper leads back to its key, whatever its group.
        let service = fixture.world.service
        #expect(try service.key(forFolder: try #require(waves.folderPath)) == "stock-waves")
        #expect(try service.key(forFolder: try #require(rain.folderPath)) == "stock-extras-rain")
        #expect(try service.key(forFolder: fixture.folder("100")) == "100")
        #expect(try service.key(forFolder: fixture.world.libraryRoot.appendingPathComponent("base/projects/defaultprojects").path) == nil)
        #expect(try service.key(forFolder: fixture.world.libraryRoot.appendingPathComponent("base/projects/waves").path) == nil)
        #expect(try service.key(forFolder: fixture.world.libraryRoot.path) == nil)

        // The review's steps: apply the stock wallpaper, switch the sound on in the display row.
        await fixture.model.execute(.apply(itemID: "stock-waves", display: 1))
        #expect(fixture.model.displays.first?.wallpaper?.muted == true)
        await fixture.model.execute(.sound(display: 1, on: true))
        #expect(fixture.model.message?.text == Text.doneSoundOn && fixture.model.displays.first?.wallpaper?.muted == false)
        #expect(try service.savedSettings(key: "stock-waves").soundOn == true)
        // So the next Apply of it has its sound, and the other group works the same.
        await fixture.model.execute(.apply(itemID: "100", display: 1))
        await fixture.model.execute(.apply(itemID: "stock-waves", display: 1))
        #expect(fixture.agent.actions.last == AgentRequest.set(path: try #require(waves.folderPath), display: 1, muted: false).line)
        await fixture.model.execute(.apply(itemID: "stock-extras-rain", display: 1))
        await fixture.model.execute(.sound(display: 1, on: true))
        #expect(try service.savedSettings(key: "stock-extras-rain").soundOn == true)
    }
}

@Suite @MainActor struct QuitDuringFileWorkTests {
    @Test func aQuitDuringAnImportIsHeldBackUntilTheCopyIsIn() async throws {
        let fixture = try ModelFixture(items: false)
        defer { fixture.sandbox.remove() }
        await fixture.model.start(startAgent: false)
        #expect(!fixture.model.fileWorkRunning && fixture.model.answerQuit() == .now && !fixture.model.quitHeld)

        let source = try fixture.world.personalItem("own/ролик", title: "Долгий импорт")
        var ready = 0
        fixture.model.onQuitReady = { ready += 1 }
        fixture.world.space.hold()
        let importing = fixture.model.perform(.addPaths([source.path]))
        #expect(await fixture.world.space.waitUntilHolding())
        // The import is in the middle of its work: the library has its files open.
        #expect(fixture.model.fileWorkRunning && fixture.model.importRunning && fixture.world.service.fileWorkInProgress)

        #expect(fixture.model.answerQuit() == .afterFileWork)
        #expect(fixture.model.quitHeld && fixture.model.message?.text == Text.quitWaitsForFileWork && fixture.model.message?.isError == false)
        // The regular look starts no new import while the application waits to end.
        await fixture.model.execute(.steamWatch)
        #expect(!fixture.model.steamChecked)
        try await Task.sleep(nanoseconds: 100_000_000)
        #expect(ready == 0 && fixture.model.items.isEmpty)
        // Asked a second time, it is not held back again (what that cuts short is cleared up at the next start).
        #expect(fixture.model.answerQuit() == .now)

        fixture.world.space.release()
        await importing.value
        for _ in 0..<200 where ready == 0 { try await Task.sleep(nanoseconds: 10_000_000) }
        #expect(ready == 1 && !fixture.model.quitHeld && !fixture.model.fileWorkRunning)
        #expect(fixture.model.items.map(\.title) == ["Долгий импорт"])
        // Nothing half-made is in the library.
        let left = try FileManager.default.contentsOfDirectory(atPath: fixture.world.libraryRoot.appendingPathComponent("items").path)
        #expect(left.filter { $0.hasPrefix(".") }.isEmpty && left.count == 1)
        // With the work done, the next request goes through at once.
        #expect(fixture.model.answerQuit() == .now)
    }

    @Test func aRemovalCountsAsFileWorkToo() async throws {
        let fixture = try ModelFixture()
        defer { fixture.sandbox.remove() }
        await fixture.model.start(startAgent: false)
        var during: [Bool] = []
        fixture.model.onChange = { during.append(fixture.model.fileWorkCount > 0) }
        await fixture.model.execute(.removeItems(["300"]))
        #expect(during.contains(true) && !fixture.model.fileWorkRunning && fixture.model.fileWorkCount == 0)
    }
}

@Suite @MainActor struct KilledImportTests {
    /// What a process that was killed in the middle of an import leaves in the library folder.
    func plant(in libraryRoot: URL) throws -> (half: URL, orphanKey: String) {
        let items = libraryRoot.appendingPathComponent("items", isDirectory: true)
        let half = items.appendingPathComponent(".staging-\(deadProcessID())-0badf00d", isDirectory: true)
        try FileManager.default.createDirectory(at: half, withIntermediateDirectories: true)
        try Data(repeating: 1, count: 8192).write(to: half.appendingPathComponent("loop.mp4"))
        let key = "local-" + UUID().uuidString.lowercased()
        let orphan = items.appendingPathComponent(key, isDirectory: true)
        try FileManager.default.createDirectory(at: orphan, withIntermediateDirectories: true)
        try Data(#"{"type":"video","file":"loop.mp4","title":"Прерванный"}"#.utf8).write(to: orphan.appendingPathComponent("project.json"))
        try Data(repeating: 2, count: 4096).write(to: orphan.appendingPathComponent("loop.mp4"))
        return (half, key)
    }

    @Test func openingTheLibraryClearsUpWhatAKilledImportLeft() async throws {
        let first = try ModelFixture()
        defer { first.sandbox.remove() }
        _ = try first.world.entries()
        let planted = try plant(in: first.world.libraryRoot)

        // The next start of the application: a new service on the same library.
        let service = LibraryService(environment: first.world.service.environment)
        let model = AppModel(paths: first.sandbox.paths, transport: first.agent, jobs: first.jobs, library: service, pollInterval: 0.01, startTimeout: 0.3)
        model.soundDefault = .silent
        await model.start(startAgent: false)
        #expect(!FileManager.default.fileExists(atPath: planted.half.path))
        let adopted = try #require(model.items.first { $0.id == planted.orphanKey })
        #expect(adopted.isPresent && adopted.origin == .local && adopted.title == "Прерванный")
        #expect(model.items.count == 4 && model.presentCount == 4)
        #expect(model.message == AppModel.Message(text: Text.recovered(RecoveryReport(removedLeftovers: 1, adopted: ["Прерванный"])), isError: false,
                                                  serial: model.message?.serial ?? 0))
        #expect(model.message?.text == "Прошлый импорт был прерван; его готовые копии найдены в папке библиотеки и возвращены в сетку (1): «Прерванный». "
            + "Из папки библиотеки убраны остатки прерванного копирования или удаления (1).")
        // Said once: asking again finds nothing.
        #expect(try service.takeRecovery() == nil)
        // The adopted wallpaper is a real one: it can be applied.
        await model.execute(.apply(itemID: planted.orphanKey, display: nil))
        #expect(model.message?.isError == false && model.displays.first?.wallpaper?.source == adopted.folderPath)
    }

    @Test func reloadClearsUpToo() async throws {
        let fixture = try ModelFixture()
        defer { fixture.sandbox.remove() }
        await fixture.model.start(startAgent: false)
        #expect(fixture.model.message == nil)
        // The review's probe: a reload and three looks at Steam left the staging folder where it was.
        let planted = try plant(in: fixture.world.libraryRoot)
        await fixture.model.execute(.steamWatch)
        #expect(FileManager.default.fileExists(atPath: planted.half.path))
        await fixture.model.execute(.reloadLibrary)
        #expect(!FileManager.default.fileExists(atPath: planted.half.path))
        #expect(fixture.entry(planted.orphanKey)?.isPresent == true)
        #expect(fixture.model.message?.text == Text.recovered(RecoveryReport(removedLeftovers: 1, adopted: ["Прерванный"])) + " "
            + Text.libraryReloaded(present: 4, missing: 0))
        // Nothing to clear up: the reload says only what it read.
        await fixture.model.execute(.reloadLibrary)
        #expect(fixture.model.message?.text == Text.libraryReloaded(present: 4, missing: 0))
    }
}

@Suite struct SteamFolderByHandTests {
    @Test func aDepotThatIsStillArrivingIsNotTakenAsTheBase() throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        let world = LibraryWorld(sandbox: sandbox)
        // Changed 200 s ago, no end logged: the bridge waits (60 min, then provisional).
        let depot = try world.steamBaseDepot(agedSeconds: 200)
        let steamBefore = world.fingerprint(world.steamRoot)
        let status = world.service.steamLook(.statusOnly).status
        #expect(status.base == .missing && !status.baseReady && status.arriving.map(\.isBase) == [true])

        // "Добавить…" or a drop of that folder.
        let lines = world.service.importPaths([depot.path])
        #expect(lines.count == 1)
        guard case .failed(.steamUnfinished(let why, let reasons)) = lines.first?.outcome else {
            Issue.record("expected a refusal for an unfinished download: \(lines)")
            return
        }
        #expect(why.contains("no end of the download is logged"))
        // Increment 5: the reasons come in parts too, and the message says them in Russian.
        #expect(reasons.map(\.code) == [.noEndLogged] && reasons.first?.waitSeconds == 3600)
        let message = LibraryPresentation.importMessage(lines)
        #expect(message.isError && message.text.contains("Steam ещё не закончил загрузку этой папки"))
        #expect(message.text.contains("Steam нигде не записал окончание загрузки") && !message.text.contains("no end of the download"), "\(message.text)")
        // Nothing was imported, and nothing says that the base files are there.
        let after = world.service.steamLook(.statusOnly).status
        #expect(after.base == .missing && after.arriving.count == 1)
        #expect(try world.service.snapshot(filter: LibraryFilter()).base == .missing)
        #expect(Text.steamStatusLine(after, checked: true) == "Steam найден · базовые файлы Wallpaper Engine: нет · ждут импорта: 0 · загружаются: 1")
        #expect(world.fingerprint(world.steamRoot) == steamBefore)
    }

    @Test func aQuietDepotAddedByHandIsProvisionalUntilSteamLogsTheEnd() throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        let world = LibraryWorld(sandbox: sandbox)
        let depot = try world.steamBaseDepot(agedSeconds: 7200)
        let lines = world.service.importPaths([depot.path])
        #expect(lines.map(\.outcome) == [.base(stockItems: 1)] && lines.first?.provisional == true)
        guard case .provisional = try world.service.snapshot(filter: LibraryFilter()).base else {
            Issue.record("the base should be provisional")
            return
        }
        let message = LibraryPresentation.importMessage(lines)
        #expect(!message.isError && message.text.contains("Они взяты предварительно: Steam не отметил окончание загрузки."))
        #expect(Text.steamStatusLine(world.service.steamLook(.statusOnly).status, checked: true)
            == "Steam найден · базовые файлы Wallpaper Engine: взяты предварительно · ждут импорта: 0")

        // With the end logged, adding it again makes it final.
        try world.logDepotEnd()
        let again = world.service.importPaths([depot.path])
        #expect(again.map(\.outcome) == [.base(stockItems: 1)] && again.first?.provisional == false)
        #expect(try world.service.snapshot(filter: LibraryFilter()).base == .present)
    }

    @Test func aWorkshopFolderOfSteamAddedByHandFollowsTheBridge() throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        let world = LibraryWorld(sandbox: sandbox)
        let finished = try world.steamItem("9001", title: "Закат")
        let arriving = try world.steamItem("9004", title: "Ещё пишется", agedSeconds: 0)
        let lines = world.service.importPaths([finished.path, arriving.path])
        #expect(lines.first?.outcome == .imported && lines.first?.key == "9001" && lines.first?.title == "Закат")
        guard case .failed(.steamUnfinished) = lines.last?.outcome else {
            Issue.record("expected the arriving download to be refused: \(lines)")
            return
        }
        #expect(try world.entries().map(\.id) == ["9001"])
        #expect(world.service.importPaths([finished.path]).map(\.outcome) == [.unchanged])
        // The content folder itself: its downloads, listed through the gate.
        let content = world.steamRoot.appendingPathComponent("steamapps/workshop/content/431960")
        let all = world.service.importPaths([content.path])
        #expect(all.count == 2 && all.first?.outcome == .unchanged)
        // A folder there that is no download of Wallpaper Engine.
        try sandbox.file("steam/steamapps/workshop/content/431960/notes/readme.txt")
        #expect(world.service.importPaths([content.appendingPathComponent("notes").path]).map(\.outcome) == [.failed(.steamNotADownload)])
    }
}

@Suite struct SteamGateFirstTests {
    @Test func aFolderOfSteamOffTheAllowListIsRefusedBeforeItIsLookedInto() throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        let world = LibraryWorld(sandbox: sandbox)
        try world.steamItem("9001", title: "Закат")
        try sandbox.file("steam/config/config.vdf", "secret")
        // A wallpaper planted where the allow-list does not reach must not be found by a listing.
        try world.videoItem("steam/config/planted", title: "Planted")
        try world.videoItem("steam/steamapps/planted", title: "Planted too")
        let steamBefore = world.fingerprint(world.steamRoot)

        for folder in ["steam", "steam/steamapps", "steam/config", "steam/config/planted", "steam/steamapps/workshop"] {
            let expanded = world.service.expand(sandbox.root.appendingPathComponent(folder).path)
            guard case .steamRefused = expanded.failure else {
                Issue.record("\(folder): expected a refusal by the gate, got \(String(describing: expanded.failure)) with \(expanded.sources)")
                continue
            }
            #expect(expanded.sources.isEmpty)
        }
        // A link that leads into the Steam folder is judged by where it leads.
        let link = sandbox.root.appendingPathComponent("link-to-steam")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: world.steamRoot)
        guard case .steamRefused = world.service.expand(link.path).failure else {
            Issue.record("a link into the Steam folder must be refused")
            return
        }
        // An allow-listed file that is no wallpaper.
        try sandbox.file("steam/logs/content_log.txt", "")
        #expect(world.service.expand(sandbox.root.appendingPathComponent("steam/logs/content_log.txt").path).failure == .notAWallpaper)

        // A folder that holds the Steam folder next to a wallpaper: the wallpaper is found, the
        // Steam folder is not looked into.
        try world.personalItem("mine", title: "Своё")
        let expanded = world.service.expand(sandbox.root.path)
        #expect(expanded.failure == nil && expanded.sources == [sandbox.root.appendingPathComponent("mine").path])
        let lines = world.service.importPaths([world.steamRoot.path, sandbox.root.appendingPathComponent("steam/steamapps").path])
        #expect(lines.count == 2 && lines.allSatisfy { if case .failed(.steamRefused) = $0.outcome { return true } else { return false } })
        #expect(try world.entries().isEmpty)
        #expect(world.fingerprint(world.steamRoot).filter { !$0.hasPrefix("logs") } == steamBefore)
    }
}

@Suite struct SpaceRefusalTests {
    @Test func aRefusalForSpaceIsSaidOnceAlthoughItsNumbersMove() throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        let world = LibraryWorld(sandbox: sandbox)
        try world.steamItem("9001", title: "Закат")
        // Just below the floor, and less with every reading (the swap files of this Mac).
        world.space.free = (5 << 30) + 10
        world.space.drift = -(12 << 20)
        _ = world.service.steamLook(.watch)
        var said = 0
        var numbers = Set<Int64>()
        for look in 1...5 {
            let result = world.service.steamLook(.watch)
            said += result.failures.count
            #expect(result.status.failing == 1)
            // The numbers of the moment are in the status (for the tooltip), every time.
            guard case .noSpace(_, let free, let floor, let missing)? = result.status.spaceRefusal else {
                Issue.record("look \(look): the status should carry the refusal for space")
                continue
            }
            #expect(floor == 5 << 30 && missing > 0)
            numbers.insert(free)
            #expect(Text.steamStatusTip(result.status).contains("Не импортировано из Steam. Не хватает места на диске"))
            if look > 1 { #expect(LibraryPresentation.steamMessage(result, mode: .watch) == nil) }
        }
        #expect(said == 1)
        #expect(numbers.count == 5)
        // The button says it every time it is pressed.
        #expect(world.service.steamLook(.now).failures.count == 1)
        // With room it goes through, and the refusal is over.
        world.space.drift = 0
        world.space.free = 100 << 30
        let taken = world.service.steamLook(.watch)
        #expect(taken.taken.count == 1 && taken.status.spaceRefusal == nil && taken.status.failing == 0)
    }
}

@Suite @MainActor struct DigitNamedFolderTests {
    @Test func aPersonalFolderNamedWithDigitsIsNotAWorkshopItem() async throws {
        let fixture = try ModelFixture(items: false)
        defer { fixture.sandbox.remove() }
        await fixture.model.start(startAgent: false)
        let first = try fixture.world.personalItem("Мои ролики/2024", title: "Отпуск")
        let second = try fixture.world.personalItem("Другие/2024", title: "Зима")
        await fixture.model.execute(.addPaths([first.path, second.path]))
        #expect(fixture.model.message?.isError == false)
        // Two wallpapers of his own: neither replaced the other, neither is Workshop item 2024.
        #expect(fixture.model.items.map(\.title) == ["Зима", "Отпуск"])
        #expect(fixture.model.items.allSatisfy { $0.origin == .local && $0.id.hasPrefix("local-") && $0.workshopID == nil && $0.downloadCommand == nil })
        #expect(fixture.entry("2024") == nil)
        // Nothing would be asked of the Workshop about it.
        #expect(fixture.model.wanted.needingMetadata == 0)

        // Removed, it goes entirely: no tile that offers a download command for an unrelated file.
        let key = try #require(fixture.model.items.first { $0.title == "Отпуск" }?.id)
        await fixture.model.execute(.removeItems([key]))
        #expect(fixture.model.items.map(\.title) == ["Зима"])
        #expect(fixture.model.message?.text.contains("остались в сетке") == false)
        // A published item, whose project.json names the id of its folder, is still a Workshop item.
        let published = try fixture.world.videoItem("downloads/4242", title: "Из Мастерской")
        await fixture.model.execute(.addPaths([published.path]))
        #expect(fixture.entry("4242")?.origin == .workshop)
    }
}

@Suite struct ValueEdgeTests {
    func slider(min: Double? = 0, max: Double? = 1, step: Double? = nil, fraction: Bool? = true) -> PropertyDescription {
        PropertyDescription(name: "s", type: "slider", label: "S", settable: true, min: min, max: max, step: step, fraction: fraction)
    }

    @Test func theEndsOfASliderCanAlwaysBeChosen() {
        // The review's cases: the right end of the slider must be reachable.
        #expect(slider(step: 0.3).accepted(.number(1)) == .number(1))
        #expect(slider(max: 255, step: 10).accepted(.number(255)) == .number(255))
        #expect(slider(step: 0.3).accepted(.number(7)) == .number(1))
        // Between the last step and the end, the nearer of the two.
        #expect(slider(step: 0.3).accepted(.number(0.97)) == .number(1))
        #expect(slider(step: 0.3).accepted(.number(0.92)) == .number(0.9))
        #expect(slider(max: 255, step: 10).accepted(.number(253)) == .number(255))
        #expect(slider(max: 255, step: 10).accepted(.number(251)) == .number(250))
        // Everything else as before.
        #expect(slider(step: 0.3).accepted(.number(0)) == .number(0))
        #expect(slider(step: 0.3).accepted(.number(0.31)) == .number(0.3))
        #expect(slider(max: 10, step: 0.25).accepted(.number(2.6)) == .number(2.5))
        #expect(slider(max: 10, step: 0.25).accepted(.number(10)) == .number(10))
        #expect(slider(min: 0.1, max: 1, step: 0.1).accepted(.number(0.31)) == .number(0.3))
        // What `accepted` gives, the agent's rule (`acceptedExactly`) takes.
        for (property, value) in [(slider(step: 0.3), 1.0), (slider(max: 255, step: 10), 255), (slider(step: 0.3), 0.97)] {
            let fitted = property.accepted(.number(value))
            #expect(fitted != nil && fitted.flatMap { property.acceptedExactly($0) } == fitted)
        }
    }

    @Test func aSliderOfWholeNumbersNeverLeavesItsRange() {
        // A range that holds no whole number takes no value at all, instead of 0.
        #expect(slider(min: 0.5, max: 0.9, fraction: false).accepted(.number(0.7)) == nil)
        #expect(slider(min: 0.5, max: 0.9, fraction: false).accepted(.number(5)) == nil)
        #expect(slider(min: 0.5, max: 0.9, fraction: false).accepted(.number(-5)) == nil)
        #expect(slider(min: 0.5, max: 3.5, fraction: false).accepted(.number(3.4)) == .number(3))
        #expect(slider(min: 0.5, max: 3.5, fraction: false).accepted(.number(0.1)) == .number(1))
        #expect(slider(min: 1, max: 400, fraction: false).accepted(.number(120.4)) == .number(120))
        #expect(slider(min: 1, max: 400, fraction: false).accepted(.number(900)) == .number(400))
    }

    @Test func onlyWhatLooksLikeATagIsTakenOutOfALabel() {
        #expect(DisplayText.plainLabel("Size (<5 or >10)") == "Size (<5 or >10)")
        #expect(DisplayText.plainLabel("a < b > c") == "a < b > c")
        #expect(DisplayText.plainLabel("1<2 and 3>2") == "1<2 and 3>2")
        #expect(DisplayText.plainLabel("<b>Display</b>") == "Display")
        #expect(DisplayText.plainLabel("Line<br/>two &amp; three") == "Line two & three")
        #expect(DisplayText.plainLabel("<span style=\"color:red\">Warm</span> light <!-- note -->") == "Warm light")
        #expect(DisplayText.plainLabel("Speed &lt;fast&gt;") == "Speed <fast>")
        #expect(DisplayText.plainLabel("open <b never closed") == "open <b never closed")
        #expect(DisplayText.plainLabel("<") == "<" && DisplayText.plainLabel("") == "")
        // Hostile characters are still taken out.
        #expect(DisplayText.plainLabel("a\u{202E}b\u{0007}c") == "a b c")
    }
}

@Suite @MainActor struct DeclarationWordingTests {
    /// True when the text holds a run of three or more Latin letters outside the named exceptions.
    func hasEnglish(_ text: String, allowing exceptions: [String]) -> Bool {
        var rest = text
        for exception in exceptions { rest = rest.replacingOccurrences(of: exception, with: "") }
        return rest.range(of: "[A-Za-z]{3,}", options: .regularExpression) != nil
    }

    @Test func aPresetThatCannotBeShownIsExplainedInTheOwnersLanguage() async throws {
        #expect(Text.declarationFailed(.presetWithoutBase) == "Свойства этих обоев не прочитаны: это пресет, но в его project.json не названы обои Мастерской, на которых он построен.")
        #expect(Text.declarationFailed(.presetBaseMissing("400")).hasPrefix("Свойства этих обоев не прочитаны: это пресет обоев Мастерской 400, а их в библиотеке нет."))
        #expect(Text.declarationFailed(.presetBaseMissing("400")).contains("workshop_download_item 431960 400"))
        #expect(Text.declarationFailed(.presetOfPreset("400")) == "Свойства этих обоев не прочитаны: это пресет обоев Мастерской 400, а они сами являются пресетом.")
        for error in [WallpaperDeclaration.ReadError.presetWithoutBase, .presetBaseMissing("400"), .presetOfPreset("400")] {
            #expect(!hasEnglish(Text.declarationFailed(error), allowing: ["project.json", "workshop_download_item", "Steam"]))
        }
        #expect(Text.presetValuesSkipped(["count", "nothere"]) == "Значения пресета не подходят обоям, на которых он построен, и пропущены: count, nothere.")

        // The three failures as they are read from folders.
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        let world = LibraryWorld(sandbox: sandbox)
        try world.webItem("items/400")
        let lonely = try sandbox.item("elsewhere/501", json: #"{"dependency":"400","preset":{"speed":1}}"#)
        let nameless = try sandbox.item("elsewhere/502", json: #"{"type":"preset","preset":{"speed":1}}"#)
        try sandbox.item("items/503", json: #"{"dependency":"400","preset":{"speed":1}}"#)
        let nested = try sandbox.item("items/504", json: #"{"dependency":"503","preset":{"speed":1}}"#)
        #expect(throws: WallpaperDeclaration.ReadError.presetBaseMissing("400")) { try WallpaperDeclaration.read(folder: lonely, libraryItems: nil) }
        #expect(throws: WallpaperDeclaration.ReadError.presetWithoutBase) { try WallpaperDeclaration.read(folder: nameless, libraryItems: nil) }
        #expect(throws: WallpaperDeclaration.ReadError.presetOfPreset("503")) { try WallpaperDeclaration.read(folder: nested, libraryItems: nil) }
    }

    @Test func thePanelSaysWhyAPresetHasNoProperties() async throws {
        let fixture = try ModelFixture(items: false)
        defer { fixture.sandbox.remove() }
        // A preset whose base item is not in the library, imported as Workshop item 501.
        let preset = try fixture.sandbox.item("downloads/501", json: #"{"dependency":"400","title":"Пресет","workshopid":"501","preset":{"speed":1}}"#)
        _ = fixture.world.service.importPaths([preset.path])
        await fixture.model.start(startAgent: false)
        await fixture.model.execute(.showSettings(itemID: "501"))
        let view = try #require(fixture.model.settingsView)
        #expect(view.note == Text.declarationFailed(.presetBaseMissing("400")))
        #expect(!hasEnglish(view.note ?? "", allowing: ["project.json", "workshop_download_item", "Steam"]))

        // A preset value that does not fit is named in the owner's language as well.
        let page = try fixture.world.webItem("downloads/400")
        let odd = try fixture.sandbox.item("downloads/505", json: #"{"dependency":"400","title":"Пресет 2","workshopid":"505","preset":{"count":2.5,"speed":3}}"#)
        _ = fixture.world.service.importPaths([page.path, odd.path])
        await fixture.model.execute(.reloadLibraryQuietly)
        await fixture.model.execute(.showSettings(itemID: "505"))
        let second = try #require(fixture.model.settingsView)
        #expect(second.note?.contains(Text.presetValuesSkipped(["count"])) == true)
        #expect(second.note?.contains("preset value") == false)
        #expect(second.properties.first { $0.name == "speed" }?.value == .number(3))
    }
}

@Suite struct BoundedCacheTests {
    @Test func theCostsNeverAddUpToMoreThanTheLimit() {
        var cache = BoundedCache<String, Int>(costLimit: 100, countLimit: 50)
        var allKept = true
        var withinBound = true
        for index in 0..<40 {
            if !cache.insert(index, for: "k\(index)", cost: 30) { allKept = false }
            if cache.totalCost > 100 { withinBound = false }
        }
        #expect(allKept && withinBound)
        // Three of thirty fit; the last three are the ones kept.
        #expect(cache.count == 3 && cache.totalCost == 90)
        #expect(cache.contains("k39") && cache.contains("k38") && cache.contains("k37") && !cache.contains("k36") && !cache.contains("k0"))
        // The measured case of the review: 600 pictures of 921 KB must stay within the bound.
        var pictures = BoundedCache<Int, Int>(costLimit: 48 << 20, countLimit: 256)
        for index in 0..<600 { pictures.insert(index, for: index, cost: 921_600) }
        #expect(pictures.totalCost <= 48 << 20 && pictures.count == (48 << 20) / 921_600)
        let newest = pictures.value(for: 599)
        let oldest = pictures.value(for: 0)
        #expect(newest == 599 && oldest == nil)
    }

    @Test func whatWasUsedLongestAgoGoesFirst() {
        var cache = BoundedCache<String, String>(costLimit: 3, countLimit: 10)
        cache.insert("a", for: "a", cost: 1)
        cache.insert("b", for: "b", cost: 1)
        cache.insert("c", for: "c", cost: 1)
        // "a" is used again, so "b" is now the oldest.
        let used = cache.value(for: "a")
        #expect(used == "a")
        cache.insert("d", for: "d", cost: 1)
        #expect(cache.contains("a") && !cache.contains("b") && cache.contains("c") && cache.contains("d"))
        // The same key again replaces its value and its cost.
        cache.insert("A", for: "a", cost: 2)
        let replaced = cache.value(for: "a")
        #expect(replaced == "A" && cache.totalCost <= 3 && cache.count == 2)
        // More than the whole limit is not kept at all, and what was there under that key goes.
        let kept = cache.insert("huge", for: "a", cost: 4)
        #expect(!kept && !cache.contains("a") && cache.totalCost <= 3)
        cache.removeAll()
        #expect(cache.count == 0 && cache.totalCost == 0)
    }

    @Test func theNumberOfEntriesIsBoundedToo() {
        var cache = BoundedCache<Int, Int>(costLimit: 1_000_000, countLimit: 4)
        for index in 0..<10 { cache.insert(index, for: index, cost: 1) }
        #expect(cache.count == 4 && cache.totalCost == 4 && cache.contains(9) && !cache.contains(5))
        var none = BoundedCache<Int, Int>(costLimit: 10, countLimit: 0)
        let kept = none.insert(1, for: 1, cost: 1)
        #expect(!kept && none.count == 0)
    }
}
