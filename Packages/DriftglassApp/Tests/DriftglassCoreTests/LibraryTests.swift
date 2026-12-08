import Foundation
import LibraryKit
import Testing
@testable import DriftglassCore

/// A throw-away folder with wallpaper items in the layout of Wallpaper Engine.
struct Sandbox {
    let root: URL

    init() throws {
        root = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("dgt-" + UUID().uuidString.prefix(8)).standardizedFileURL
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
    }

    func remove() {
        try? FileManager.default.removeItem(at: root)
    }

    @discardableResult
    func folder(_ name: String) throws -> URL {
        let url = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @discardableResult
    func file(_ name: String, _ text: String = "x") throws -> URL {
        let url = root.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        return url
    }

    /// An item folder with a project.json.
    @discardableResult
    func item(_ name: String, json: String, files: [String] = []) throws -> URL {
        let url = try folder(name)
        try file(name + "/project.json", json)
        for extra in files { try file(name + "/" + extra) }
        return url
    }

    var paths: AppPaths {
        AppPaths(supportDirectory: root, isOverridden: true,
                 loginAgentsDirectory: root.appendingPathComponent("LaunchAgents", isDirectory: true))
    }
}

@Suite struct DisplayTextTests {
    @Test func textFromFilesIsMadeSafeToShow() {
        #expect(DisplayText.clean("  A\u{0}B\nC\t\tD  ") == "A B C D")
        #expect(DisplayText.clean("safe\u{202E}gnp.exe") == "safe gnp.exe")
        #expect(DisplayText.clean("a\u{2028}b\u{2066}c\u{1B}[31m") == "a b c [31m")
        #expect(DisplayText.clean(String(repeating: "я", count: 500)).count == 200)
        #expect(DisplayText.clean(String(repeating: "я", count: 500), limit: 400).count == 400)
        #expect(DisplayText.clean("") == "")
    }

    @Test func titlesAreOrderedTheRussianWay() {
        let sorted = ["beta", "Яблоко", "alpha 10", "арбуз", "alpha 9", "Ёлка"].sorted { DisplayText.titleOrder($0, $1) == .orderedAscending }
        #expect(sorted == ["арбуз", "Ёлка", "Яблоко", "alpha 9", "alpha 10", "beta"])
    }

    @Test func kindsAndCommands() {
        #expect(ItemKind(name: "Scene") == .scene && ItemKind(name: "hologram") == .unknown && ItemKind(name: "") == .unknown)
        #expect(SteamCommands.base == "download_depot 431960 431961")
        #expect(SteamCommands.item("123") == "workshop_download_item 431960 123")
        #expect(SteamCommands.consoleAddress == "steam://open/console")
        // One line each, in the order given, without repeats.
        #expect(SteamCommands.lines(for: ["3", "1", "3", "2"]) == "workshop_download_item 431960 3\nworkshop_download_item 431960 1\nworkshop_download_item 431960 2\n")
        #expect(SteamCommands.lines(for: []) == "")
        let missing = LibraryEntry(id: "77", title: "T", kind: .scene, origin: .workshop, workshopID: "77", folderPath: nil, previewPath: nil,
                                   tags: [], isFavourite: false, isPresent: false, sizeBytes: nil, note: nil)
        #expect(missing.downloadCommand == "workshop_download_item 431960 77")
        let local = LibraryEntry(id: "local-1", title: "T", kind: .video, origin: .local, workshopID: nil, folderPath: nil, previewPath: nil,
                                 tags: [], isFavourite: false, isPresent: false, sizeBytes: nil, note: nil)
        #expect(local.downloadCommand == nil)
    }
}

@Suite struct LibraryWordingTests {
    @Test func sizesAndDurations() {
        #expect(Text.bytes(0) == "0 Б")
        #expect(Text.bytes(900) == "900 Б")
        #expect(Text.bytes(4186) == "4 КБ")
        #expect(Text.bytes(43 << 20) == "43,0 МБ")
        #expect(Text.bytes(827 << 20) == "827 МБ")
        #expect(Text.bytes(5 << 30) == "5,00 ГБ")
        #expect(Text.bytes((7 << 30) + (43 << 20)) == "7,04 ГБ")
        #expect(Text.duration(12.9) == "12 с" && Text.duration(600) == "10 мин" && Text.duration(7260) == "2 ч 1 мин" && Text.duration(-5) == "0 с")
        #expect(Text.titles(["a"]) == "«a»" && Text.titles(["a", "b", "c", "d", "e"]) == "«a», «b», «c» и ещё 2")
    }

    @Test func theFreeSpaceFloorInPlainWordsWithTheNumbers() {
        let text = Text.failure(.noSpace(needed: 3 << 30, free: 6 << 30, floor: 5 << 30, missing: 2 << 30))
        #expect(text == "Не хватает места на диске: для копии нужно 3,00 ГБ, свободно 6,00 ГБ, а свободными должны остаться 5,00 ГБ. Не хватает 2,00 ГБ.")
        // The library's own failure is put into the same words.
        #expect(LibraryFailure(LibraryError.insufficientSpace(needed: 3 << 30, free: 6 << 30, floor: 5 << 30))
            == .noSpace(needed: 3 << 30, free: 6 << 30, floor: 5 << 30, missing: 2 << 30))
        #expect(LibraryFailure(LibraryError.busy("x")) == .busy)
        #expect(LibraryFailure(LibraryError.schemaTooNew(found: 9, supported: 4)) == .newerDatabase(found: 9, supported: 4))
        #expect(LibraryFailure(LibraryError.invalid("bad\ninput")) == .other("bad input"))
        #expect(LibraryFailure(LibraryFailure.emptyFolder) == .emptyFolder)
        for failure in [LibraryFailure.sourceChanged, .steamRefused("d"), .busy, .newerDatabase(found: 9, supported: 4), .network("d"), .verificationFailed("d"),
                        .notFound("d"), .other("d"), .notAWallpaper, .emptyFolder, .missingOnDisk, .stockItem, .notWorkshopAddress, .noItemsInSource,
                        .mixedSources, .cannotWrite(path: "/p", reason: "r")] {
            #expect(!Text.failure(failure).isEmpty)
        }
    }

    @Test func theSteamStatusLine() {
        var status = SteamStatus()
        #expect(Text.steamStatusLine(status, checked: false) == Text.steamChecking)
        #expect(Text.steamStatusLine(status, checked: true) == "Steam не найден · базовые файлы Wallpaper Engine: нет · ждут импорта: 0")
        status.steamFound = true
        status.base = .provisional("taken after 61 min")
        status.readyItems = 3
        #expect(Text.steamStatusLine(status, checked: true) == "Steam найден · базовые файлы Wallpaper Engine: взяты предварительно · ждут импорта: 3")
        #expect(Text.steamStatusTip(status).contains("taken after 61 min"))
        status.base = .present
        status.baseReady = true
        status.arriving = [SteamArrival(isBase: false, workshopID: "5", bytes: 1 << 20, fileCount: 3, quietSeconds: 4)]
        status.removedEarlier = 2
        status.failing = 1
        #expect(status.waitingCount == 4)
        #expect(Text.steamStatusLine(status, checked: true)
            == "Steam найден · базовые файлы Wallpaper Engine: в библиотеке · ждут импорта: 4 (обоев 3 и базовые файлы) · загружаются: 1 · удалены вами из библиотеки: 2 · не удалось импортировать: 1")
        status.readyItems = 0
        #expect(Text.steamStatusLine(status, checked: true).contains("ждут импорта: 1 (базовые файлы)"))
    }

    @Test func theLiveLineSaysWhatIsArriving() {
        var status = SteamStatus()
        #expect(Text.steamLiveLine(status, checked: false, lastNote: nil, depotQuietMinutes: 60) == Text.steamChecking)
        #expect(Text.steamLiveLine(status, checked: true, lastNote: nil, depotQuietMinutes: 60) == Text.steamNotFound)
        status.steamFound = true
        #expect(Text.steamLiveLine(status, checked: true, lastNote: nil, depotQuietMinutes: 60) == "Сейчас в папках Steam нет незавершённых загрузок Wallpaper Engine.")
        status.arriving = [SteamArrival(isBase: true, workshopID: nil, bytes: 812 << 20, fileCount: 5310, quietSeconds: 720),
                           SteamArrival(isBase: false, workshopID: "123", bytes: 40 << 20, fileCount: 7, quietSeconds: 3)]
        status.readyItems = 2
        let line = Text.steamLiveLine(status, checked: true, lastNote: "«Закат».", depotQuietMinutes: 60)
        #expect(line == """
            Steam загружает: базовые файлы — 812 МБ, файлов: 5310, без изменений 12 мин (без отметки Steam об окончании берутся после 60 мин тишины); обои 123 — 40,0 МБ, файлов: 7, без изменений 3 с.
            Готово к импорту: 2. Wallpaper Engine возьмёт это сам при следующем просмотре папок или по кнопке «Импортировать из Steam».
            Последний импорт: «Закат».
            """)
    }

    @Test func theWantedSummaryCountsSizesAndWhatFits() {
        var summary = WantedSummary()
        #expect(Text.wantedSummaryText(summary) == "Плана нет: сначала импортируйте список.")
        #expect(Text.wantedListsText(summary) == "Списков пока нет.")
        summary.lists = [WantedSummary.ListInfo(name: "favourites", kind: "favourites", itemCount: 120, presentCount: 3),
                         WantedSummary.ListInfo(name: "collection-900", kind: "collection", itemCount: 10, presentCount: 0),
                         WantedSummary.ListInfo(name: "manual", kind: "custom", itemCount: 2, presentCount: 2)]
        #expect(Text.wantedListsText(summary) == "• избранное: обоев 120, из них загружено 3\n• коллекция 900: обоев 10, из них загружено 0\n• свой список: обоев 2, из них загружено 2")
        summary.wantedCount = 127
        summary.wantedBytes = 41 << 30
        summary.unknownSizeCount = 12
        summary.freeBytes = 8 << 30
        summary.floorBytes = 5 << 30
        summary.baseReserveBytes = 827 << 20
        summary.availableBytes = (3 << 30) - (827 << 20)
        summary.fitCount = 14
        summary.fitBytes = 2 << 30
        summary.notPublicCount = 4
        #expect(Text.wantedSummaryText(summary) == """
            Не загружено: 127, всего 41,00 ГБ (размер ещё неизвестен у 12: обновите сведения).
            Свободно 8,00 ГБ; свободными должны остаться 5,00 ГБ, под базовые файлы отложено 827 МБ: под обои остаётся 2,19 ГБ.
            Помещается сейчас: 14 из 115 с известным размером, 2,00 ГБ.
            Нет в открытом доступе: 4. Это ваши скрытые обои или удалённые из Мастерской; в список команд они входят, размер их неизвестен.
            """)
        #expect(Text.metadataNeeded(summary) == "Сведения и картинки получены.")
        summary.needingMetadata = 12
        #expect(Text.metadataNeeded(summary) == "Не хватает сведений: 12, картинок: 0.")
        // Nothing fits: said with the numbers.
        summary.fitCount = 0
        #expect(Text.noCommandsFit(summary) == "Сейчас не помещаются никакие обои из плана: свободно 8,00 ГБ, свободными должны остаться 5,00 ГБ, под базовые файлы отложено 827 МБ.")
        summary.unknownSizeCount = 127
        #expect(Text.noCommandsFit(summary) == "Размеры обоев ещё неизвестны: нажмите «Обновить сведения и картинки».")
        summary.wantedCount = 0
        #expect(Text.noCommandsFit(summary) == "Всё из списков уже загружено: копировать нечего.")
    }

    @Test func whatAnImportDidInOneMessage() {
        #expect(LibraryPresentation.importMessage([]) == LibraryPresentation.Summary(text: Text.nothingToImport, isError: false))
        let lines = [
            ImportLine(path: "/src/a", title: "Океан", key: "local-1", outcome: .imported, bytes: 10),
            ImportLine(path: "/src/b", title: "Город", key: "200", outcome: .replaced, bytes: 10),
            ImportLine(path: "/src/c", title: "Лес", key: "300", outcome: .unchanged, bytes: 10),
            ImportLine(path: "/src/we", title: "base", key: nil, outcome: .base(stockItems: 12), bytes: 827 << 20),
            ImportLine(path: "/src/readme.txt", title: "readme.txt", key: nil, outcome: .failed(.notAWallpaper)),
        ]
        let message = LibraryPresentation.importMessage(lines)
        #expect(message.isError)
        #expect(message.text == "Добавлено в библиотеку (1): «Океан». Базовые файлы Wallpaper Engine добавлены в библиотеку (827 МБ, стандартных обоев: 12). "
            + "Обновлено в библиотеке (1): «Город». Уже в библиотеке без изменений (1): «Лес». "
            + "Не добавлено: /src/readme.txt — это не видеофайл и не папка обоев (в папке обоев лежит файл project.json).")
        // Many refusals are cut short.
        let many = (1...7).map { ImportLine(path: "/x/\($0)", title: "\($0)", key: nil, outcome: .failed(.missingOnDisk)) }
        #expect(LibraryPresentation.importMessage(many).text.hasSuffix("и ещё 3"))
    }

    @Test func whatARemovalDidInOneMessage() {
        let removals = [
            LibraryService.Removal(key: "local-1", title: "Своё", deletedFiles: true, keptAsMissing: false, failure: nil),
            LibraryService.Removal(key: "4242", title: "Из Мастерской", deletedFiles: true, keptAsMissing: true, failure: nil),
            LibraryService.Removal(key: "888", title: "", deletedFiles: false, keptAsMissing: false, failure: nil),
            LibraryService.Removal(key: "stock-waves", title: "Волны", deletedFiles: false, keptAsMissing: false, failure: .stockItem),
        ]
        let message = LibraryPresentation.removalMessage(removals, stoppedDisplays: 1)
        #expect(message.isError)
        #expect(message.text == "Удалено из библиотеки (2): «Своё», «Из Мастерской». Исходные файлы и папка Steam не тронуты. Обои Мастерской остались в сетке как «не загружено». "
            + "Убрано из списков незагруженных: 1. Эти обои показывались на дисплее и были с него сняты. "
            + "Не удалено «Волны»: Стандартные обои входят в базовые файлы Wallpaper Engine и по отдельности не удаляются.")
        #expect(LibraryPresentation.removalMessage([], stoppedDisplays: 0) == LibraryPresentation.Summary(text: Text.itemGone, isError: true))
        // The question before files are deleted names what goes and what stays.
        #expect(Text.confirmRemoveTitle(["Океан"]) == "Удалить «Океан» из библиотеки?" && Text.confirmRemoveTitle(["a", "b"]) == "Удалить обои из библиотеки (2)?")
        #expect(Text.confirmRemoveText(copies: 2, bytes: 3 << 20, workshop: 1, records: 1, folder: "~/Library/Application Support/Driftglass/library")
            == "Будет удалена только копия Wallpaper Engine в ~/Library/Application Support/Driftglass/library (обоев: 2, 3,0 МБ). Исходные файлы и папка Steam не затрагиваются. "
            + "Обои Мастерской (1) останутся в сетке как «не загружено»: отметки, коллекции и настройки сохранятся. "
            + "Записи о незагруженных обоях (1) будут убраны из сетки и из списков желаемого.")
    }

    @Test func whatALookAtSteamDidInOneMessage() throws {
        var look = SteamLook()
        look.status.steamFound = true
        #expect(LibraryPresentation.steamMessage(look, mode: .watch) == nil)
        #expect(LibraryPresentation.steamMessage(look, mode: .now)?.text == Text.steamNothingNew)
        look.taken = [SteamLook.Taken(isBase: false, title: "Закат", replaced: false, provisional: false, stockItems: 0),
                      SteamLook.Taken(isBase: true, title: "", replaced: false, provisional: true, stockItems: 12)]
        look.failures = [.noSpace(needed: 3 << 30, free: 6 << 30, floor: 5 << 30, missing: 2 << 30)]
        look.status.arriving = [SteamArrival(isBase: false, workshopID: "5", bytes: 1, fileCount: 1, quietSeconds: 1)]
        let message = try #require(LibraryPresentation.steamMessage(look, mode: .watch))
        #expect(message.isError)
        #expect(message.text == Text.steamTookBase(provisional: true, stockItems: 12) + " " + Text.steamTookItems(["Закат"]) + " "
            + Text.steamImportFailed(Text.failure(.noSpace(needed: 3 << 30, free: 6 << 30, floor: 5 << 30, missing: 2 << 30))))
        #expect(look.changedLibrary)
        #expect(LibraryPresentation.steamTakenNote(look) == Text.steamTookBase(provisional: true, stockItems: 12) + " " + Text.steamTookItems(["Закат"]))
        // A provisional or missing base is named as the reason when a scene cannot play.
        #expect(Text.sceneBaseReason(.present) == nil)
        // The agent's own code for missing base files is answered by the meaning of that code; nothing is added.
        #expect(Text.sceneBaseReason(.missing, code: "assets-missing") == nil)
        #expect(Text.agentCodeMeaning("assets-missing")?.contains("нет базовых файлов Wallpaper Engine") == true)
        #expect(Text.sceneBaseReason(.missing)?.hasPrefix("Кроме того, в библиотеке нет базовых файлов Wallpaper Engine") == true)
        #expect(Text.sceneBaseReason(.provisional("x"))?.contains("взяты предварительно") == true)
        #expect(Text.sceneBaseReason(.provisional("x"), code: "unsupported-kind") == nil)
        #expect(Text.sceneTileNote(.present) == nil && Text.sceneTileNote(.missing) != nil && Text.sceneTileNote(.provisional("x")) != nil)
        #expect(BaseState.provisional("x").isUsable && !BaseState.missing.isUsable)
    }

    @Test func whatAWantedImportAndAMetadataRunDidInOneMessage() {
        var report = WantedImportReport(listName: "favourites", kind: "favourites", total: 40, added: 30, present: 2, favouritesMarked: 30)
        report.declaredTotal = 120
        report.complete = false
        report.missingPages = [2, 3, 4]
        let message = LibraryPresentation.wantedImportMessage(report)
        #expect(message.isError)
        #expect(message.text == "Список импортирован (избранное): обоев 40, новых 30, уже загружено 2. Отмечено как избранное: 30. "
            + "Список неполный: страницы говорят о 120, найдено 40. Не хватает страниц: 2, 3, 4.")
        report.complete = true
        #expect(!LibraryPresentation.wantedImportMessage(report).isError)

        var metadata = MetadataReport()
        #expect(LibraryPresentation.metadataMessage(metadata).text == Text.metadataNothingToDo)
        metadata.asked = 10
        metadata.answered = 9
        metadata.notPublic = 2
        metadata.unanswered = 1
        metadata.previewsWanted = 7
        metadata.previewsFetched = 6
        metadata.previewsFailed = 1
        #expect(LibraryPresentation.metadataMessage(metadata) == LibraryPresentation.Summary(
            text: "Сведения из Мастерской: получено 9 из 10, нет в открытом доступе 2, без ясного ответа 1 (спросим в следующий раз). Картинки: получено 6 из 7, не получено 1.",
            isError: true))
        var offline = MetadataReport()
        offline.asked = 10
        offline.failure = .network("GetPublishedFileDetails: no route")
        #expect(LibraryPresentation.metadataMessage(offline) == LibraryPresentation.Summary(
            text: "Нет связи с Мастерской Steam (GetPublishedFileDetails: no route). Проверьте подключение к интернету. Уже полученное сохранено; всё остальное работает без сети.",
            isError: true))
    }

    @Test func theListOfShownWallpapersIsCounted() {
        #expect(Text.itemCount(shown: 7, present: 7, missing: 0) == "обоев в библиотеке: 7")
        #expect(Text.itemCount(shown: 2, present: 10, missing: 4) == "обоев в библиотеке: 10, не загружено: 4 · показано: 2")
        #expect(Text.wantedListName("collection-900", kind: "collection") == "коллекция 900" && Text.wantedListName("own", kind: "own") == "свои работы")
        #expect(Text.wantedListName("subscriptions", kind: "subscriptions") == "подписки" && Text.wantedListName("x", kind: "custom") == "список «x»")
    }
}

@Suite struct AppPathsTests {
    @Test func theRealFolderAndTheOverride() {
        let home = URL(fileURLWithPath: "/Users/someone", isDirectory: true)
        let real = AppPaths.resolve(environment: [:], home: home)
        #expect(!real.isOverridden)
        #expect(real.supportDirectory.path == "/Users/someone/Library/Application Support/Driftglass")
        #expect(real.socket.path == "/Users/someone/Library/Application Support/Driftglass/agent.sock")
        #expect(real.libraryRoot.path == "/Users/someone/Library/Application Support/Driftglass/library")
        #expect(real.launchLog.lastPathComponent == "launch.log")
        #expect(real.jobDescription(label: "a.b").path == "/Users/someone/Library/Application Support/Driftglass/launchd/a.b.plist")
        #expect(real.loginJobDescription(label: "a.b").path == "/Users/someone/Library/LaunchAgents/a.b.plist")

        let moved = AppPaths.resolve(environment: ["DRIFTGLASS_RUNTIME_DIR": "/tmp/dg-x/", "DRIFTGLASS_LOGIN_AGENTS_DIR": "/tmp/dg-x/LA"], home: home)
        #expect(moved.isOverridden)
        #expect(moved.supportDirectory.path == "/tmp/dg-x")
        #expect(moved.loginJobDescription(label: "l").path == "/tmp/dg-x/LA/l.plist")
        // The library moves with the folder: a development run never opens the real one.
        #expect(moved.libraryRoot.path == "/tmp/dg-x/library")
        let environment = LibraryEnvironment.standard(paths: moved, environment: ["DRIFTGLASS_STEAM_ROOT": "/tmp/fake-steam/", "OTHER": "x"])
        #expect(environment.libraryRoot.path == "/tmp/dg-x/library" && environment.steamRoot.path == "/tmp/fake-steam")
        // A relative name is not an override: the Steam folder of the account stays.
        #expect(LibraryEnvironment.standard(paths: real, environment: ["DRIFTGLASS_STEAM_ROOT": "relative"]).steamRoot.path
            .hasSuffix("/Library/Application Support/Steam"))
        // The client name that goes to the Steam Web API says nothing about this Mac or its owner.
        #expect(environment.workshop.userAgent == "driftglass/0.4")
        // A relative path is not an override.
        #expect(!AppPaths.resolve(environment: ["DRIFTGLASS_RUNTIME_DIR": "relative"], home: home).isOverridden)
    }

    /// A development run with a moved folder must not leave a job file in the real
    /// ~/Library/LaunchAgents when someone ticks the login switch.
    @Test func aMovedFolderAlsoMovesTheLoginFolder() {
        let home = URL(fileURLWithPath: "/Users/someone", isDirectory: true)
        let moved = AppPaths.resolve(environment: ["DRIFTGLASS_RUNTIME_DIR": "/tmp/dg-y"], home: home)
        #expect(moved.loginAgentsDirectory.path == "/tmp/dg-y/LaunchAgents")
        #expect(moved.loginJobDescription(label: "local.driftglass.agent.dev-1").path
            == "/tmp/dg-y/LaunchAgents/local.driftglass.agent.dev-1.plist")
        #expect(!moved.loginAgentsDirectory.path.hasPrefix("/Users/someone"))
        // The real folder only when it is named explicitly.
        let explicit = AppPaths.resolve(environment: ["DRIFTGLASS_RUNTIME_DIR": "/tmp/dg-y",
                                                      "DRIFTGLASS_LOGIN_AGENTS_DIR": "/Users/someone/Library/LaunchAgents"], home: home)
        #expect(explicit.loginAgentsDirectory.path == "/Users/someone/Library/LaunchAgents")
        // A relative login folder is ignored like a relative run-time folder.
        let relative = AppPaths.resolve(environment: ["DRIFTGLASS_RUNTIME_DIR": "/tmp/dg-y", "DRIFTGLASS_LOGIN_AGENTS_DIR": "LA"], home: home)
        #expect(relative.loginAgentsDirectory.path == "/tmp/dg-y/LaunchAgents")
        #expect(AppPaths.realLoginAgentsDirectory(home: home).path == "/Users/someone/Library/LaunchAgents")
    }

    @Test func prepareCreatesAnOwnerOnlyFolder() throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        let paths = AppPaths(supportDirectory: sandbox.root.appendingPathComponent("a/Driftglass"), isOverridden: true,
                             loginAgentsDirectory: sandbox.root)
        try paths.prepare()
        let mode = try #require(try FileManager.default.attributesOfItem(atPath: paths.supportDirectory.path)[.posixPermissions] as? NSNumber)
        #expect(mode.intValue == 0o700)
        try paths.prepare()  // an existing folder is fine
        let blocked = AppPaths(supportDirectory: try sandbox.file("plain-file").appendingPathComponent("x"), isOverridden: true,
                               loginAgentsDirectory: sandbox.root)
        #expect(throws: AppPaths.PrepareError.self) { try blocked.prepare() }
    }
}
