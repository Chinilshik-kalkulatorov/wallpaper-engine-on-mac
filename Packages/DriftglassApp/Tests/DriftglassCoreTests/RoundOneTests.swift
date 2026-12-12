import Foundation
import LibraryKit
import Testing
@testable import DriftglassCore

// Increment 11, round 1 as amended on 2026-12-02: the window as Wallpaper Engine (stage A) and the
// tab «Мастерская» as a native grid (stage B). The agent is the one in memory (AppModelTests.swift),
// the Steam client is a tree these tests write (invented ids, manifests and log lines), the
// Workshop is `WorkshopStandIn`, and what the window would open is recorded. No test reads the
// real Steam folder, reaches the network or opens an address.

/// The row helper in memory: it answers each verb with the report a test gives it.
final class FakeRowHelper: SteamRowHelping, @unchecked Sendable {
    private let lock = NSLock()
    private var log: [SteamRowVerb] = []
    private var answers: [SteamRowVerb: SteamRowOutcome] = [:]

    var calls: [SteamRowVerb] { lock.withLock { log } }

    func answer(_ verb: SteamRowVerb, installed: Bool = true, patched: Bool, steamRunning: Bool = false, result: String, detail: String? = nil) {
        let json = """
            {"backup":null,"changeNumber":40000001,"detail":\(detail.map { "\"\($0)\"" } ?? "null"),"installed":\(installed),"launcher":"present","patched":\(patched),"result":"\(result)","steamRunning":\(steamRunning)}
            """
        lock.withLock { answers[verb] = SteamRowOutcome.parse(output: json) }
    }

    func run(_ verb: SteamRowVerb) -> SteamRowOutcome {
        lock.withLock {
            log.append(verb)
            return answers[verb] ?? .unreadable("no answer was scripted")
        }
    }
}

extension LibraryWorld {
    /// The installed row of application 431960 in the fake Steam tree: the client's app manifest
    /// and the install folder.
    func writeRow(stateFlags: Int = 4) throws {
        try sandbox.file("steam/steamapps/appmanifest_431960.acf",
                         "\"AppState\"\n{\n\t\"appid\"\t\t\"431960\"\n\t\"name\"\t\t\"Invented\"\n\t\"StateFlags\"\t\t\"\(stateFlags)\"\n\t\"installdir\"\t\t\"wallpaper_engine\"\n\t\"buildid\"\t\t\"1000\"\n}\n")
        try sandbox.file("steam/steamapps/common/wallpaper_engine/launcher.exe", "MZ")
    }

    /// The client's Workshop manifest: `installed` ids have files in the client's folder, `listed`
    /// ids are the ones the client keeps for the account.
    func writeClientManifest(listed: [String], installed: [String], manifest: String = "5000000000000000001") throws {
        var text = "\"AppWorkshop\"\n{\n\t\"appid\"\t\t\"431960\"\n\t\"SizeOnDisk\"\t\t\"1\"\n\t\"NeedsUpdate\"\t\t\"0\"\n\t\"NeedsDownload\"\t\t\"0\"\n\t\"WorkshopItemsInstalled\"\n\t{\n"
        for id in installed {
            text += "\t\t\"\(id)\"\n\t\t{\n\t\t\t\"size\"\t\t\"1000\"\n\t\t\t\"timeupdated\"\t\t\"1700000000\"\n\t\t\t\"manifest\"\t\t\"\(manifest)\"\n\t\t}\n"
        }
        text += "\t}\n\t\"WorkshopItemDetails\"\n\t{\n"
        for id in listed {
            text += "\t\t\"\(id)\"\n\t\t{\n\t\t\t\"manifest\"\t\t\"\(manifest)\"\n\t\t\t\"timeupdated\"\t\t\"1700000000\"\n\t\t\t\"latest_timeupdated\"\t\t\"1700000000\"\n\t\t\t\"latest_manifest\"\t\t\"\(manifest)\"\n\t\t}\n"
        }
        text += "\t}\n}\n"
        try sandbox.file("steam/steamapps/workshop/appworkshop_431960.acf", text)
    }

    /// The client's Workshop log, with CR LF as the client writes it; each line is stamped now.
    func writeWorkshopLog(_ lines: [String]) throws {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let stamp = "[" + formatter.string(from: Date()) + "]"
        try sandbox.file("steam/logs/workshop_log.txt", lines.map { "\(stamp) [AppID 431960] \($0)" }.joined(separator: "\r\n") + "\r\n")
    }
}

@MainActor
func look(_ model: AppModel) async {
    await model.perform(.steamWatch).value
    await model.waitUntilIdle()
}

@Suite struct LaunchRequestTests {
    @Test func theCommandLineNamesAPlaceOrAsksToClose() {
        #expect(LaunchRequest.parse([]) == LaunchRequest())
        for place in ShowPlace.allCases {
            #expect(LaunchRequest.parse(["--show", place.rawValue]).show == place)
        }
        // Round 3: `explore` («Рекомендации», where `workshop` leads too) and `browse` («Мастерская»).
        #expect(ShowPlace.allCases.map(\.rawValue) == ["installed", "workshop", "screensaver", "monitors", "settings", "explore", "browse"])
        #expect(LaunchRequest.parse(["-psn_0_1", "--show", "Workshop"]).show == .workshop)
        let unknown = LaunchRequest.parse(["--show", "editor"])
        #expect(unknown.show == nil && unknown.unknownPlace == "editor")
        #expect(LaunchRequest.parse(["--show"]).show == nil)
        #expect(LaunchRequest.parse(["--quit-window"]).quitWindow)
        // 1.1.1 touch-up: Steam's «ЗАКРЫТЬ» (window closed, wallpapers stopped).
        let close = LaunchRequest.parse(["--steam-close"])
        #expect(close.steamClose && !close.quitWindow && close.bringsNothingForward && close.handOver == ["steam-close": "1"])
        #expect(LaunchRequest.received(["steam-close": "1"]).steamClose && !LaunchRequest.received(["steam-close": "0"]).steamClose)
        #expect(LaunchRequest.steamCloseArgument == "--steam-close" && !LaunchRequest.parse(["--show", "installed"]).bringsNothingForward)
        #expect(!LaunchRequest.parse(["--quit"]).quitWindow)
    }

    @Test func whatASecondStartHandsOverIsReadBack() {
        let show = LaunchRequest(show: .settings)
        #expect(show.handOver == ["show": "settings"])
        #expect(LaunchRequest.received(show.handOver) == show)
        let quit = LaunchRequest(quitWindow: true)
        #expect(quit.handOver == ["quit-window": "1"])
        #expect(LaunchRequest.received(quit.handOver).quitWindow)
        #expect(LaunchRequest.received(["pid": 12]) == LaunchRequest())
        #expect(LaunchRequest.received(nil) == LaunchRequest())
        #expect(LaunchRequest.received(["show": "nowhere"]).show == nil)
    }
}

@Suite struct SteamClientAddressTests {
    @Test func onlyTheAddressesOfTheContractAreAllowed() {
        #expect(SteamClientAddresses.exit == "steam://exit")
        let allowed = [
            "steam://exit", "steam://open/console", "steam://url/CommunityFilePage/2900000101",
            "steam://openurl/https://steamcommunity.com/my/myworkshopfiles/?appid=431960&browsefilter=mysubscriptions",
            "steam://openurl/https://steamcommunity.com/profiles/76561190000000001/myworkshopfiles/?appid=431960",
            "steam://openurl/https://steamcommunity.com/workshop/browse/?appid=431960&browsesort=trend",
            "steam://openurl/https://steamcommunity.com/app/431960/workshop/?appid=431960",
        ]
        for address in allowed { #expect(SteamClientAddresses.isAllowed(address), "\(address)") }
        let refused = [
            "steam://run/431960", "steam://install/431960", "steam://exit/now", "steam://url/CommunityFilePage/abc", "steam://url/StoreAppPage/431960",
            "steam://openurl/https://steamcommunity.com/workshop/browse/?appid=480",
            "steam://openurl/https://steamcommunity.com/workshop/browse/",
            "steam://openurl/https://example.com/workshop/browse/?appid=431960",
            "steam://openurl/https://steamcommunity.com/profiles/123/myworkshopfiles/?appid=431960",
            "steam://openurl/https://steamcommunity.com/login/home/?appid=431960",
            "steam://openurl/https://steamcommunity.com/workshop/browse/?appid=431960&next=https://example.com",
            "https://steamcommunity.com/workshop/browse/?appid=431960",
        ]
        for address in refused { #expect(!SteamClientAddresses.isAllowed(address), "\(address)") }
        #expect(SteamClientAddresses.itemPage("2900000101")?.absoluteString == "steam://url/CommunityFilePage/2900000101")
        #expect(SteamClientAddresses.itemPage("x1") == nil)
    }
}

@Suite struct SteamRowReadingTests {
    @Test func theAgentsStateCarriesTheRowAndTheSnapshot() throws {
        let line = """
            {"ok":true,"state":{"version":2,"pid":7,"capabilities":["snapshot","steam-row"],"displays":[],\
            "steamRow":{"installed":true,"patched":false,"steamRunning":true,"lastRunAt":1790000000.5,"lastResult":"steam-running","lastDetail":"a client runs","launcher":"present","changeNumber":40000001,"runs":3},\
            "snapshot":{"takenAt":1790000001,"layout":"separate","entries":1}}}
            """
        let state = try #require(try AgentReply.parse(line: line).state)
        #expect(state.steamRow == SteamRowStatus(installed: true, patched: false, steamRunning: true, lastRunAt: 1_790_000_000.5, lastResult: "steam-running",
                                                 lastDetail: "a client runs", launcher: "present", changeNumber: 40_000_001))
        #expect(state.steamRow?.isKnown == true)
        #expect(state.heldSnapshot == HeldSnapshot(takenAt: 1_790_000_001, layout: "separate", entries: 1))
        // An agent of before reports neither.
        let older = try #require(try AgentReply.parse(line: #"{"ok":true,"state":{"version":2,"displays":[]}}"#).state)
        #expect(older.steamRow == nil && older.heldSnapshot == nil)
        // The agent's own words about a helper it could not run are not knowledge about the row.
        for word in ["not-run", "disabled", "helper-missing", "helper-failed"] {
            #expect(!SteamRowStatus(installed: false, patched: false, steamRunning: false, lastResult: word).isKnown)
        }
        #expect(!SteamRowStatus(installed: false, patched: false, steamRunning: false).isKnown)
    }

    @Test func theSnapshotRequestIsTheContractsShape() {
        #expect(AgentRequest.snapshot(.take).line == #"{"action":"take","request":"snapshot"}"#)
        #expect(AgentRequest.snapshot(.restore).line == #"{"action":"restore","request":"snapshot"}"#)
        #expect(AgentRequest.snapshot(.drop).line == #"{"action":"drop","request":"snapshot"}"#)
        // `restore` shows wallpapers the way a start does: as much time as a `set`.
        #expect(AgentRequest.snapshot(.restore).defaultTimeout == AgentRequest.set(path: "/x", display: nil, muted: true).defaultTimeout)
    }

    @Test func theHelpersOneLineIsRead() {
        let outcome = SteamRowOutcome.parse(output: """
            some noise first
            {"backup":"/tmp/x/steam-backup/appinfo-20261202T040000Z-40000001.vdf","changeNumber":40000001,"detail":null,"installed":true,"launcher":"written","patched":true,"result":"patched","steamRunning":false}

            """)
        let report = outcome.report
        #expect(report?.installed == true && report?.patched == true && report?.steamRunning == false && report?.result == .patched)
        #expect(report?.launcher == .written && report?.changeNumber == 40_000_001)
        #expect(SteamRowOutcome.parse(output: "usage: …").report == nil)
        #expect(SteamRowOutcome.parse(output: "{\"result\":\"ok\"}").report == nil)
        #expect(SteamRowOutcome.parse(output: "") == .unreadable(""))
    }

    @Test func theHelperIsRunWithTheSupportFolderAndANamedRootOnly() {
        let support = URL(fileURLWithPath: "/tmp/dg-support")
        var helper = ProcessSteamRowHelper(path: "/nonexistent/driftglass-steamrow", supportDirectory: support)
        #expect(helper.arguments(.patch) == ["patch", "--json", "--support-dir", "/tmp/dg-support"])
        #expect(helper.arguments(.status) == ["status", "--json", "--support-dir", "/tmp/dg-support"])
        helper.steamRoot = URL(fileURLWithPath: "/tmp/fake-steam")
        #expect(helper.arguments(.unpatch) == ["unpatch", "--json", "--support-dir", "/tmp/dg-support", "--steam-root", "/tmp/fake-steam"])
        // A helper that is not there is said, never run.
        #expect(helper.run(.status) == .unreadable(Text.steamRowHelperMissing))
        #expect(ProcessSteamRowHelper.executableName == "driftglass-steamrow")
    }
}

@Suite struct SteamBarTests {
    private func client(_ world: LibraryWorld) -> ClientWorkshopState {
        ClientWorkshopState(snapshot: world.service.clientWorkshop().snapshot())
    }

    @Test func theBarSaysTheOneThingThatMatters() throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        let world = LibraryWorld(sandbox: sandbox)
        // Before the first look, and without a Steam folder.
        #expect(SteamBar.make(row: nil, client: nil, jobs: [], restart: nil, helperAvailable: true).text == Text.steamBarChecking)
        var bar = SteamBar.make(row: nil, client: client(world), jobs: [], restart: nil, helperAvailable: true)
        #expect(bar.text == Text.steamBarNoSteam && bar.isWarning && bar.button == nil)
        // A Steam folder without the installed row.
        try sandbox.folder("steam/steamapps")
        bar = SteamBar.make(row: nil, client: client(world), jobs: [], restart: nil, helperAvailable: true)
        #expect(bar.text == "Запись Wallpaper Engine в Steam не установлена" && bar.isWarning && bar.button == nil)
        // The row installed, Steam not running.
        try world.writeRow()
        try world.writeClientManifest(listed: ["2900000101", "2900000102"], installed: ["2900000101"])
        bar = SteamBar.make(row: nil, client: client(world), jobs: [], restart: nil, helperAvailable: true)
        #expect(bar.text == "Steam не запущен" && !bar.isWarning && bar.button == nil && bar.tip == Text.steamBarNotRunningTip)
        // Steam's newer record switched the button off: the one thing to do is «Перезапустить Steam».
        let off = SteamRowStatus(installed: true, patched: false, steamRunning: true, lastRunAt: 1, lastResult: "steam-running")
        world.steamRunning.value = true
        bar = SteamBar.make(row: off, client: client(world), jobs: [], restart: nil, helperAvailable: true)
        #expect(bar.text == "Кнопка «ЗАПУСТИТЬ» в Steam выключена: Steam обновил запись Wallpaper Engine" && bar.button == .restartSteam && bar.isWarning)
        // Without the helper (a development build) the button is not offered and the reason is the tip.
        bar = SteamBar.make(row: off, client: client(world), jobs: [], restart: nil, helperAvailable: false)
        #expect(bar.button == nil && bar.tip == Text.steamRowHelperMissing)
        // A helper that could not be run says nothing about the row.
        bar = SteamBar.make(row: SteamRowStatus(installed: false, patched: false, steamRunning: true, lastResult: "helper-missing"), client: client(world),
                            jobs: [], restart: nil, helperAvailable: true)
        #expect(bar.button == nil && bar.text == Text.steamBarIdle(listed: 2, noAccess: 0))
        // While the restart runs the bar says the step and offers nothing.
        for phase in [SteamRestartPhase.quitting, .patching, .starting] {
            bar = SteamBar.make(row: off, client: client(world), jobs: [], restart: phase, helperAvailable: true)
            #expect(bar.busy && bar.button == nil && bar.text == Text.steamRestartPhase(phase))
        }
    }

    @Test func theBarCountsWhatSteamDownloadsAndWhatWaits() throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        let world = LibraryWorld(sandbox: sandbox)
        try world.writeRow()
        try world.writeClientManifest(listed: [], installed: [])
        world.steamRunning.value = true
        let store = try world.service.store()
        _ = try store.requestSubscribe(workshopID: "2900000201")
        _ = try store.requestSubscribe(workshopID: "2900000202")
        var jobs = try store.downloads(activeOnly: true)
        let on = SteamRowStatus(installed: true, patched: true, steamRunning: true, lastRunAt: 1, lastResult: "already")
        var bar = SteamBar.make(row: on, client: client(world), jobs: jobs, restart: nil, helperAvailable: true)
        #expect(bar.text == "Ждут подписки в Steam: 2" && bar.button == nil && !bar.isWarning)
        // The client lists one and has begun to download it.
        try world.writeClientManifest(listed: ["2900000201"], installed: [])
        try sandbox.file("steam/steamapps/workshop/downloads/431960/2900000201/part.bin", String(repeating: "d", count: 300))
        _ = try store.syncClient(world.service.clientWorkshop().snapshot())
        jobs = try store.downloads(activeOnly: true)
        #expect(jobs.first { $0.workshopID == "2900000201" }?.state == .downloading)
        bar = SteamBar.make(row: on, client: client(world), jobs: jobs, restart: nil, helperAvailable: true)
        #expect(bar.text == "Steam скачивает 1 · ждут подписки в Steam: 1")
        // Steam not running: what waits is said with it.
        world.steamRunning.value = false
        bar = SteamBar.make(row: on, client: client(world), jobs: jobs, restart: nil, helperAvailable: true)
        #expect(bar.text == "Steam не запущен · ждут загрузки: 2")
    }

    @Test func theWordsOfAJobAreTheTilesWords() throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        let world = LibraryWorld(sandbox: sandbox)
        let store = try world.service.store()
        var job = try store.requestSubscribe(workshopID: "2900000301")
        #expect(job.state == .pendingSubscribe && Text.downloadState(job) == "ждёт подписки в Steam")
        job.state = .waiting
        job.reasonCode = "steam"
        #expect(Text.downloadState(job) == "ждёт Steam")
        job.reasonCode = "row"
        #expect(Text.downloadState(job) == "запись Wallpaper Engine в Steam не установлена")
        job.state = .downloading
        #expect(Text.downloadState(job) == "Steam скачивает")
        job.state = .importing
        #expect(Text.downloadState(job) == "Импорт")
        job.state = .failed
        job.reasonCode = "access-denied"
        #expect(Text.downloadState(job) == "нет доступа в Steam")
        job.reasonCode = "no-connection"
        job.reasonText = "No Connection"
        #expect(Text.downloadState(job) == "Steam: No Connection")
    }
}

@Suite struct WorkshopValueTests {
    @Test func thePagerShowsTheNeighboursTheEndsAndTheGaps() {
        typealias Entry = WorkshopPager.Entry
        #expect(WorkshopPager.entries(current: 1, total: 0).isEmpty)
        #expect(WorkshopPager.entries(current: 1, total: 1) == [.page(1)])
        #expect(WorkshopPager.entries(current: 1, total: 5) == (1...5).map { Entry.page($0) })
        #expect(WorkshopPager.entries(current: 1, total: 20) == (1...5).map { Entry.page($0) } + [.gap, .page(20)])
        #expect(WorkshopPager.entries(current: 10, total: 20) == [.page(1), .gap] + (6...14).map { Entry.page($0) } + [.gap, .page(20)])
        #expect(WorkshopPager.entries(current: 6, total: 20) == (1...10).map { Entry.page($0) } + [.gap, .page(20)])
        #expect(WorkshopPager.entries(current: 1000, total: 1000) == [.page(1), .gap] + (996...1000).map { Entry.page($0) })
        // A current page outside the range is brought into it.
        #expect(WorkshopPager.entries(current: 99, total: 3) == (1...3).map { Entry.page($0) })
        #expect(WorkshopPager.page(typed: " 17 ", total: 557) == 17)
        #expect(WorkshopPager.page(typed: "9999", total: 557) == 557)
        #expect(WorkshopPager.page(typed: "0", total: 557) == 1)
        #expect(WorkshopPager.page(typed: "two", total: 557) == nil)
        #expect(WorkshopPager.page(typed: "3", total: 0) == nil)
    }

    @Test func theAgeIsCountedInWholeYears() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        let day = calendar.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: 12)) ?? Date()
        #expect(AgeQuestion.age(birthYear: 2008, month: 12, day: 2, on: day, calendar: calendar) == 18)
        #expect(AgeQuestion.age(birthYear: 2008, month: 12, day: 3, on: day, calendar: calendar) == 17)
        #expect(AgeQuestion.age(birthYear: 1990, month: 1, day: 1, on: day, calendar: calendar) == 36)
        #expect(AgeQuestion.age(birthYear: 2027, month: 1, day: 1, on: day, calendar: calendar) == nil)
        #expect(AgeQuestion.age(birthYear: 2000, month: 13, day: 1, on: day, calendar: calendar) == nil)
        #expect(AgeQuestion.age(birthYear: 1700, month: 1, day: 1, on: day, calendar: calendar) == nil)
    }

    @Test func theFilterPanelIsInWallpaperEnginesOrder() {
        let panel = WorkshopFilterPanel(WorkshopFilter.defaults)
        #expect(panel.sections.map(\.title).reduce(into: [String]()) { if $0.last != $1 { $0.append($1) } }
            == ["Показать только", "Тип", "Обои / Пресет", "Возрастной рейтинг", "Разрешение экрана", "Жанр"])
        #expect(!panel.isFiltered)
        let boxes = { (group: WorkshopFilter.Group) in panel.sections.filter { $0.group == group }.flatMap(\.boxes) }
        #expect(boxes(.utility).map(\.title) == ["Рекомендованные", "Реагирует на звук", "Настраиваемые"] && boxes(.utility).allSatisfy { !$0.on })
        // Windows programs are never asked for: no box for them.
        #expect(boxes(.type).map(\.tag) == ["Scene", "Video", "Web"] && boxes(.type).allSatisfy(\.on))
        #expect(boxes(.category).map(\.title) == ["Обои", "Пресет"])
        #expect(boxes(.rating).map(\.tag) == ["Everyone", "Questionable", "Mature"] && boxes(.rating).map(\.on) == [true, false, false])
        // «Разрешение» in its five parts and the two that stand alone, each with «Все» / «Ничего».
        let parts = panel.sections.filter { $0.group == .resolution }
        // 1.1.1 touch-up: no part for portrait displays (those wallpapers are hidden everywhere).
        #expect(parts.map(\.subtitle) == ["Широкий экран", "Широкий экран «Ультра»", "Два монитора", "Три монитора", "Другое"])
        #expect(parts.map(\.boxes.count) == [6, 3, 4, 5, 2] && parts.allSatisfy(\.hasAllNone))
        #expect(boxes(.genre).count == 25 && boxes(.genre).last?.title == "Неопределенный жанр" && boxes(.genre).last?.on == false)
        #expect(panel.sections.last?.hasAllNone == true)
        var changed = WorkshopFilter.defaults
        changed.set("Anime", in: .genre, on: false)
        #expect(WorkshopFilterPanel(changed).isFiltered)
        // 1.1.1 touch-up: no counts or words on the button; a filter in force is its tint and tip.
        #expect(Text.workshopFiltersButton(filtered: true) == "Фильтры" && Text.filtersButtonTip(filtering: true) == "Фильтры: часть обоев скрыта")
        #expect(Text.workshopTag("Ultrawide 3440 x 1440") == "3440 x 1440" && Text.workshopTag("A tag nobody knows") == "A tag nobody knows")
    }

    @Test func theWindowsStateIsKeptInItsOwnFile() throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        let file = sandbox.root.appendingPathComponent("window-state.json")
        #expect(WindowState.load(from: file) == WindowState(lastSelectedMonitor: nil, openSteamPageOnSubscribe: true))
        // The file holds the switch only: the display is kept in the library (`browser.lastselectedmonitor`).
        let state = WindowState(lastSelectedMonitor: "37D8832A-0000-0000-0000-000000000002", openSteamPageOnSubscribe: false)
        #expect(state.save(to: file))
        #expect(WindowState.load(from: file) == WindowState(lastSelectedMonitor: nil, openSteamPageOnSubscribe: false))
        let text = try String(contentsOf: file, encoding: .utf8)
        #expect(!text.contains("browser.lastselectedmonitor") && text.contains("\"workshop.opensteampageonsubscribe\""))
        #expect((try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int) == 0o600)
        // A file that is not this state gives the defaults.
        try Data("not json".utf8).write(to: file)
        #expect(WindowState.load(from: file) == WindowState())
        // A file a build of round 1 wrote: its display is read, to be moved into the library, and
        // stays in the file until the library has it.
        try Data(#"{"browser.lastselectedmonitor":"id:5"}"#.utf8).write(to: file)
        let older = WindowState.load(from: file)
        #expect(older == WindowState(lastSelectedMonitor: "id:5", openSteamPageOnSubscribe: true, monitorFromFile: "id:5"))
        #expect(older.save(to: file) && WindowState.load(from: file).monitorFromFile == "id:5")
        #expect(WindowState.monitorKey == "browser.lastselectedmonitor")
        #expect(sandbox.paths.windowState.lastPathComponent == "window-state.json")
    }

    @Test func theNameIsWallpaperEngineAndEverydayWordsDoNotSayAgent() {
        #expect(Text.appName == "Wallpaper Engine")
        #expect(Text.menuAbout == "О программе Wallpaper Engine" && Text.menuQuit == "Завершить Wallpaper Engine" && Text.menuHide == "Скрыть Wallpaper Engine")
        #expect(Text.tabLibrary == "Установлено" && Text.tabWorkshop == "Мастерская")
        #expect(Text.engineBanner("причина") == "Обои не запущены: причина" && Text.buttonStartAgent == "Запустить")
        #expect(Text.aboutCredits.contains("Личная программа для этого Mac") && Text.aboutCredits.contains("Не продукт авторов Wallpaper Engine"))
        let everyday = [Text.agentNotRunning, Text.agentStarted, Text.agentAlreadyRunning, Text.agentNotRunningError, Text.rulesIntro, Text.rulesNeedAgent,
                        Text.optionsNeedAgent, Text.enginesNeedAgent, Text.playlistNeedsAgent, Text.monitorsNeedAgent, Text.screensaverNeedsAgent,
                        Text.displaysNeedAgent, Text.audioNeedsAgent, Text.loginItemOn, Text.agentRefusal(code: nil, words: "x"),
                        Text.agentRefusal(code: "busy", words: nil), Text.agentRefusal(code: "not-found", words: "gone"), Text.rendererNotes(["a"]),
                        Text.windowsApplyNeedsAgent, Text.cancelNeedsEngine, Text.cancelNotSupported, Text.engineNoAnswer]
        for text in everyday {
            #expect(!text.lowercased().contains("агент"), "\(text)")
            #expect(!text.contains("Driftglass"), "\(text)")
        }
    }
}

@Suite @MainActor struct SkeletonModelTests {
    private func second() -> DisplayInfo {
        var display = DisplayInfo(id: 2, name: "Second Display", pointWidth: 1920, pointHeight: 1080, playing: false, pauseReasons: [], wallpaper: nil, error: nil)
        display.uuid = "37D8832A-0000-0000-0000-000000000002"
        display.isMain = false
        return display
    }

    @Test func theGridActsOnOneDisplayAndRemembersIt() async throws {
        let fixture = try ModelFixture()
        defer { fixture.sandbox.remove() }
        fixture.agent.capabilities = ["layout"]
        await fixture.model.start(startAgent: false)
        // One display: nothing to choose, no header, `set` names no display.
        #expect(fixture.model.targetDisplay == nil && fixture.model.targetHeader == nil)
        fixture.agent.otherDisplays = [second()]
        await fixture.model.refresh(includeJob: false)
        // Several: the main one until he chooses.
        #expect(fixture.model.targetDisplay == 1)
        #expect(fixture.model.targetHeader == "Монитор 1 · " + Text.displayNameWithSize("Built-in Retina Display", 1470, 956))
        await fixture.model.perform(.setTargetDisplay(2)).value
        #expect(fixture.model.targetDisplay == 2 && fixture.model.targetHeader == "Монитор 2 · " + Text.displayNameWithSize("Second Display", 1920, 1080))
        // Kept where Wallpaper Engine keeps it: in the library, under its own name; not in the file.
        let store = try fixture.world.service.store()
        #expect(try store.browserValue("browser.lastselectedmonitor") == "37D8832A-0000-0000-0000-000000000002")
        #expect(WindowState.load(from: fixture.sandbox.paths.windowState).monitorFromFile == nil)
        // A click on a tile goes to that display.
        fixture.model.tileClicked("100")
        await fixture.model.waitUntilIdle()
        #expect(fixture.agent.actions == [AgentRequest.set(path: fixture.folder("100"), display: 2, muted: true).line])
        // The next run of the window finds the same display.
        let again = AppModel(paths: fixture.sandbox.paths, transport: fixture.agent, jobs: fixture.jobs, library: fixture.world.service, pollInterval: 0.01, startTimeout: 0.3)
        await again.start(startAgent: false)
        #expect(again.targetDisplay == 2)
        // «Все мониторы» is remembered too; a display that is gone is refused.
        await again.perform(.setTargetDisplay(nil)).value
        #expect(again.targetDisplay == nil && again.targetHeader == Text.targetHeaderAll)
        #expect(try store.browserValue("browser.lastselectedmonitor") == "all")
        await again.perform(.setTargetDisplay(9)).value
        #expect(again.message?.text == Text.targetDisplayGone && again.targetDisplay == nil)
        // The chosen display unplugged: the main one again, without forgetting the choice.
        await fixture.model.perform(.setTargetDisplay(2)).value
        fixture.agent.otherDisplays = []
        await fixture.model.refresh(includeJob: false)
        #expect(fixture.model.targetDisplay == nil)
        fixture.agent.otherDisplays = [second()]
        await fixture.model.refresh(includeJob: false)
        #expect(fixture.model.targetDisplay == 2)
    }

    @Test func aClickOnAnInstalledTileShowsItAndOnlyTheLatestClickIsSentNext() async throws {
        let fixture = try ModelFixture()
        defer { fixture.sandbox.remove() }
        fixture.agent.refused = [:]
        await fixture.model.start(startAgent: false)
        // The first `set` takes its time; three more clicks arrive meanwhile.
        fixture.agent.holdNextSet()
        fixture.model.tileClicked("100")
        for _ in 0..<400 where !fixture.agent.setIsHeld { try await Task.sleep(nanoseconds: 5_000_000) }
        #expect(fixture.agent.setIsHeld)
        fixture.model.tileClicked("300")
        fixture.model.tileClicked("200")
        fixture.model.tileClicked("300")
        fixture.agent.releaseHeldSet()
        await fixture.model.waitUntilIdle()
        #expect(fixture.agent.actions == [AgentRequest.set(path: fixture.folder("100"), display: nil, muted: true).line,
                                          AgentRequest.set(path: fixture.folder("300"), display: nil, muted: true).line])
        #expect(fixture.model.displays.first?.wallpaper?.source == fixture.folder("300"))
        // What shows already is not set again.
        fixture.model.tileClicked("300")
        await fixture.model.waitUntilIdle()
        #expect(fixture.agent.actions.count == 2)
        // The history holds what was shown.
        let shown = Set(try fixture.world.history().map(\.key))
        #expect(shown == ["100", "300"])
    }

    @Test func aTileWithoutFilesOrOfAWindowsProgramIsOnlySelected() async throws {
        let fixture = try ModelFixture()
        defer { fixture.sandbox.remove() }
        try fixture.world.want("9001", title: "Не скачано")
        let program = try fixture.sandbox.folder("sources/400")
        try Data(#"{"type":"application","file":"app.exe","title":"Программа","workshopid":"400"}"#.utf8).write(to: program.appendingPathComponent("project.json"))
        try Data("MZ".utf8).write(to: program.appendingPathComponent("app.exe"))
        _ = fixture.world.service.importPaths([program.path])
        await fixture.model.start(startAgent: false)
        #expect(fixture.entry("9001")?.isPresent == false && fixture.entry("400")?.kind == .application)
        fixture.model.tileClicked("9001")
        fixture.model.tileClicked("400")
        fixture.model.tileClicked("nothing")
        await fixture.model.waitUntilIdle()
        #expect(fixture.agent.actions.isEmpty && fixture.model.message == nil)
    }

    @Test func cancelPutsBackWhatTheDisplaysShowedWhenTheWindowOpened() async throws {
        let fixture = try ModelFixture()
        defer { fixture.sandbox.remove() }
        fixture.agent.capabilities = ["snapshot", "mute"]
        _ = try fixture.agent.send(.set(path: fixture.folder("100"), display: nil, muted: true), timeout: 1)
        await fixture.model.start(startAgent: false)
        #expect(fixture.model.cancelBlocked == Text.cancelNotYetTaken)
        // The window opens: one `take`, and only one.
        await fixture.model.takeSnapshot()
        await fixture.model.takeSnapshot()
        #expect(fixture.agent.actions.filter { $0.contains("snapshot") } == [AgentRequest.snapshot(.take).line])
        #expect(fixture.model.snapshotTaken && fixture.model.cancelBlocked == nil && fixture.model.snapshot?.heldSnapshot?.entries == 1)
        // He clicks through two wallpapers, then «Отмена».
        fixture.model.tileClicked("300")
        await fixture.model.waitUntilIdle()
        #expect(fixture.model.displays.first?.wallpaper?.source == fixture.folder("300"))
        await fixture.model.perform(.cancelChanges).value
        #expect(fixture.agent.actions.last == AgentRequest.snapshot(.restore).line)
        #expect(fixture.model.displays.first?.wallpaper?.source == fixture.folder("100"))
        #expect(fixture.model.message?.text == Text.changesCancelled && fixture.model.message?.isError == false)
        // «ОК» lets the snapshot go, once.
        await fixture.model.perform(.acceptChanges).value
        await fixture.model.perform(.acceptChanges).value
        #expect(fixture.agent.actions.filter { $0 == AgentRequest.snapshot(.drop).line }.count == 1 && !fixture.model.snapshotTaken)
    }

    @Test func anAgentWithoutTheCapabilityIsNotAskedForASnapshot() async throws {
        let fixture = try ModelFixture()
        defer { fixture.sandbox.remove() }
        fixture.agent.capabilities = ["mute"]
        await fixture.model.start(startAgent: false)
        await fixture.model.takeSnapshot()
        await fixture.model.perform(.cancelChanges).value
        await fixture.model.perform(.acceptChanges).value
        #expect(fixture.agent.actions.isEmpty)
        #expect(fixture.model.cancelBlocked == Text.cancelNotSupported && !fixture.model.snapshotTaken)
        // No wallpapers running: «Отмена» has nothing to put back either.
        fixture.agent.running = false
        await fixture.model.refresh(includeJob: false)
        #expect(fixture.model.cancelBlocked == Text.cancelNeedsEngine)
    }

    @Test func anAgentThatStartedAnewHasNothingToRestore() async throws {
        let fixture = try ModelFixture()
        defer { fixture.sandbox.remove() }
        fixture.agent.capabilities = ["snapshot"]
        await fixture.model.start(startAgent: false)
        await fixture.model.takeSnapshot()
        // The agent lost its slot (it holds the snapshot in memory only).
        _ = try fixture.agent.send(.snapshot(.drop), timeout: 1)
        await fixture.model.perform(.cancelChanges).value
        #expect(fixture.model.message?.text == Text.cancelNothingTaken && fixture.model.message?.isError == false && !fixture.model.snapshotTaken)
    }

    @Test func aFailedStartIsOneBannerWithTheReason() async throws {
        let fixture = try ModelFixture(agentRunning: false)
        defer { fixture.sandbox.remove() }
        // Before the first look there is no banner; with wallpapers running there is none.
        #expect(fixture.model.engineBanner == nil)
        fixture.jobs.ensureError = .launchctl(command: "launchctl bootstrap", status: 5, output: "Input/output error")
        await fixture.model.start(startAgent: true)
        let banner = try #require(fixture.model.engineBanner)
        #expect(banner.text.hasPrefix("Обои не запущены: ") && banner.text.contains("Input/output error") && banner.canStart)
        // «Запустить» works once the cause is gone; the banner goes, and the snapshot is taken then.
        fixture.jobs.ensureError = nil
        fixture.agent.capabilities = ["snapshot"]
        await fixture.model.perform(.startAgent).value
        #expect(fixture.model.engineBanner == nil && fixture.model.snapshot != nil)
        #expect(fixture.agent.actions == [AgentRequest.snapshot(.take).line] && fixture.model.snapshotTaken)
        // An agent that simply does not answer: the plain reason.
        let quiet = try ModelFixture(agentRunning: false)
        defer { quiet.sandbox.remove() }
        await quiet.model.start(startAgent: false)
        #expect(quiet.model.engineBanner == AppModel.EngineBanner(text: "Обои не запущены: программа обоев не отвечает", canStart: true))
    }

    @Test func restartSteamQuitsPatchesAndStartsAgain() async throws {
        let fixture = try ModelFixture()
        defer { fixture.sandbox.remove() }
        try fixture.world.writeRow()
        try fixture.world.writeClientManifest(listed: [], installed: [])
        fixture.agent.capabilities = ["steam-row"]
        fixture.agent.steamRow = SteamRowStatus(installed: true, patched: false, steamRunning: true, lastRunAt: 5, lastResult: "steam-running")
        fixture.world.steamRunning.value = true
        let helper = FakeRowHelper()
        helper.answer(.patch, patched: true, result: "patched")
        fixture.model.steamRowHelper = helper
        fixture.model.steamExitPoll = 0.01
        var started = 0
        fixture.model.startSteam = {
            started += 1
            return true
        }
        // The recorded opener stands in for Steam: asked to exit, the client "ends".
        let recorder = fixture.recorder
        let running = fixture.world.steamRunning
        fixture.model.openAddress = { address in
            recorder.opened.append(address)
            if address.absoluteString == "steam://exit" { running.value = false }
            return true
        }
        await fixture.model.start(startAgent: false)
        await look(fixture.model)
        #expect(fixture.model.steamBar.button == .restartSteam)
        await fixture.model.perform(.restartSteam).value
        #expect(fixture.recorder.opened.map(\.absoluteString) == ["steam://exit"])
        #expect(helper.calls == [.patch] && started == 1)
        #expect(fixture.model.message?.text == Text.steamRestartDone && fixture.model.message?.isError == false && fixture.model.steamRestart == nil)
        // The window's own run of the helper is newer than the agent's: the button is on, the bar is quiet.
        #expect(fixture.model.steamRow?.patched == true && fixture.model.steamBar.button == nil)
        #expect(fixture.model.steamRowLines.contains("Кнопка «ЗАПУСТИТЬ» в Steam включена."))
        // Every address that was asked to open is one the application may open.
        #expect(fixture.recorder.opened.allSatisfy { SteamClientAddresses.isAllowed($0.absoluteString) })
    }

    @Test func restartSteamGivesUpWhenSteamStaysAndAsksNothingWithoutTheHelper() async throws {
        let fixture = try ModelFixture()
        defer { fixture.sandbox.remove() }
        fixture.world.steamRunning.value = true
        var started = 0
        fixture.model.startSteam = {
            started += 1
            return true
        }
        await fixture.model.start(startAgent: false)
        // No helper (a development build): Steam is not even asked to quit.
        await fixture.model.perform(.restartSteam).value
        #expect(fixture.recorder.opened.isEmpty && started == 0 && fixture.model.message?.text == Text.steamRowHelperMissing)
        // A Steam that does not quit: the record is not touched and Steam is not started.
        let helper = FakeRowHelper()
        fixture.model.steamRowHelper = helper
        fixture.model.steamExitTimeout = 0.05
        fixture.model.steamExitPoll = 0.01
        await fixture.model.perform(.restartSteam).value
        #expect(fixture.recorder.opened.map(\.absoluteString) == ["steam://exit"] && helper.calls.isEmpty && started == 0)
        #expect(fixture.model.message?.text == Text.steamDidNotQuit(seconds: 0) && fixture.model.message?.isError == true && fixture.model.steamRestart == nil)
        // The helper refuses (Steam's file changed its format): said, and Steam is started again all the same.
        fixture.world.steamRunning.value = false
        helper.answer(.patch, patched: false, result: "format-changed", detail: "magic 0x1")
        await fixture.model.perform(.restartSteam).value
        #expect(helper.calls == [.patch] && started == 1)
        #expect(fixture.model.message?.isError == true && fixture.model.message?.text.contains("Steam изменил формат своего файла") == true
            && fixture.model.message?.text.hasSuffix(Text.steamStarted) == true)
    }
}

@Suite @MainActor struct ClientFollowTests {
    @Test func subscribeMakesTheLibraryWaitAndOpensThePageInHisSteam() async throws {
        let fixture = try ModelFixture()
        defer { fixture.sandbox.remove() }
        try fixture.world.writeRow()
        try fixture.world.writeClientManifest(listed: [], installed: [])
        await fixture.model.start(startAgent: false)
        await fixture.model.perform(.workshopSubscribe(["2900000401"])).value
        #expect(fixture.recorder.opened.map(\.absoluteString) == ["steam://url/CommunityFilePage/2900000401"])
        #expect(fixture.model.waitingForSubscription.map(\.workshopID) == ["2900000401"])
        #expect(fixture.model.message?.isError == false && fixture.model.message?.text.contains("нажмите там «Подписаться»") == true)
        let store = try fixture.world.service.store()
        #expect(try store.subscription(workshopID: "2900000401")?.state == .pendingSubscribe)
        // The tile of «Установлено» says what it waits for.
        let tile = try #require(fixture.entry("2900000401"))
        #expect(!tile.isPresent && tile.clientNote == "ждёт подписки в Steam" && tile.isSubscribed)
        // With «Открывать страницу в Steam при подписке» off nothing is opened.
        await fixture.model.perform(.setOpenSteamPageOnSubscribe(false)).value
        await fixture.model.perform(.workshopSubscribe(["2900000402"])).value
        #expect(fixture.recorder.opened.count == 1 && fixture.model.waitingForSubscription.count == 2)
        #expect(WindowState.load(from: fixture.sandbox.paths.windowState).openSteamPageOnSubscribe == false)
        // Several at once: all wait, no page is opened by itself, each can be opened from the list.
        await fixture.model.perform(.setOpenSteamPageOnSubscribe(true)).value
        await fixture.model.perform(.workshopSubscribe(["2900000403", "2900000404", "2900000403"])).value
        #expect(fixture.recorder.opened.count == 1 && fixture.model.waitingForSubscription.count == 4)
        #expect(fixture.model.message?.text.hasPrefix("Ждут подписки в Steam: 2") == true)
        await fixture.model.perform(.workshopOpenInSteam("2900000403")).value
        #expect(fixture.recorder.opened.last?.absoluteString == "steam://url/CommunityFilePage/2900000403")
        // «Отменить загрузку» ends the wait and the subscription that was only asked for here.
        await fixture.model.perform(.workshopCancelDownload("2900000404")).value
        let cancelled = try store.subscription(workshopID: "2900000404")
        #expect(fixture.model.waitingForSubscription.count == 3 && cancelled == nil)
        // Something that is no Workshop id is refused before anything is written or opened.
        await fixture.model.perform(.workshopSubscribe(["not-an-id"])).value
        #expect(fixture.model.message?.text == Text.workshopNothingSelected && fixture.recorder.opened.count == 2)
    }

    @Test func theTileFollowsTheClientAndTheSelectedArrivalIsShown() async throws {
        let fixture = try ModelFixture()
        defer { fixture.sandbox.remove() }
        try fixture.world.writeRow()
        try fixture.world.writeClientManifest(listed: [], installed: [])
        fixture.world.steamRunning.value = true
        await fixture.model.start(startAgent: false)
        await fixture.model.perform(.workshopSubscribe(["2900000501"])).value
        // He keeps the tile selected in «Установлено».
        await fixture.model.perform(.showSettings(itemID: "2900000501")).value
        await look(fixture.model)
        #expect(fixture.entry("2900000501")?.clientNote == "ждёт подписки в Steam")
        // The click on Steam's button happened: the client lists it.
        try fixture.world.writeClientManifest(listed: ["2900000501"], installed: [])
        await look(fixture.model)
        #expect(fixture.entry("2900000501")?.clientNote == "ждёт Steam")
        // The client downloads.
        try fixture.sandbox.file("steam/steamapps/workshop/downloads/431960/2900000501/part.bin", String(repeating: "d", count: 400))
        await look(fixture.model)
        #expect(fixture.entry("2900000501")?.clientNote == "Steam скачивает")
        #expect(fixture.model.steamBar.text == "Steam скачивает 1")
        // The files arrive; the regular look takes them when two looks found them unchanged.
        try FileManager.default.removeItem(at: fixture.sandbox.root.appendingPathComponent("steam/steamapps/workshop/downloads/431960/2900000501"))
        _ = try fixture.world.steamItem("2900000501", title: "Пришедшие обои")
        try fixture.world.writeClientManifest(listed: ["2900000501"], installed: ["2900000501"])
        await look(fixture.model)
        await look(fixture.model)
        let arrived = try #require(fixture.entry("2900000501"))
        #expect(arrived.isPresent && arrived.clientNote == nil && arrived.title == "Пришедшие обои")
        // It was still the selected tile: it is shown, on every display (one display, no target).
        #expect(fixture.agent.actions.last == AgentRequest.set(path: fixture.folder("2900000501"), display: nil, muted: true).line)
        #expect(fixture.model.waitingForSubscription.isEmpty && fixture.model.downloadJobs.isEmpty)
        // An arrival nobody has selected is imported and not shown.
        await fixture.model.perform(.workshopSubscribe(["2900000502"])).value
        await fixture.model.perform(.showSettings(itemID: "100")).value
        _ = try fixture.world.steamItem("2900000502", title: "Вторые")
        try fixture.world.writeClientManifest(listed: ["2900000501", "2900000502"], installed: ["2900000501", "2900000502"])
        let before = fixture.agent.actions.count
        await look(fixture.model)
        await look(fixture.model)
        #expect(fixture.entry("2900000502")?.isPresent == true && fixture.agent.actions.count == before)
    }

    @Test func unsubscribeClearsDisplaysAndPlaylistsAndTheCopyGoesWhenSteamDropsIt() async throws {
        let fixture = try ModelFixture()
        defer { fixture.sandbox.remove() }
        fixture.agent.refused = [:]
        try fixture.world.writeRow()
        try fixture.world.writeClientManifest(listed: ["100", "300"], installed: [])
        await fixture.model.start(startAgent: false)
        await look(fixture.model)
        // Written before playlists were places (1.1.1 touch-up): the grid shows «Все обои».
        await fixture.model.showEverything()
        #expect(fixture.entry("100")?.isSubscribed == true && fixture.entry("200")?.isSubscribed == false)
        await fixture.model.perform(.createPlaylist("Вечер", adding: ["100", "300"])).value
        await fixture.model.perform(.apply(itemID: "100", display: nil)).value
        // The question names what happens.
        let question = await fixture.model.unsubscribeQuestion(id: "100")
        #expect(question.title == "Отписаться от «Океан»?" && question.button == "Отписаться")
        #expect(question.text.contains("будет удалена, когда Steam уберёт обои из списка подписок") && !question.text.contains("зависят пресеты"))
        await fixture.model.perform(.workshopUnsubscribe("100")).value
        #expect(fixture.agent.actions.contains(AgentRequest.stop(display: 1).line) && fixture.model.displays.first?.wallpaper == nil)
        #expect(fixture.recorder.opened.map(\.absoluteString) == ["steam://url/CommunityFilePage/100"])
        #expect(fixture.model.playlists.first?.keys == ["300"])
        let store = try fixture.world.service.store()
        #expect(try store.subscription(workshopID: "100")?.state == .pendingUnsubscribe)
        // The copy is still here: Steam has not dropped the file yet.
        #expect(fixture.entry("100")?.isPresent == true)
        try fixture.world.writeClientManifest(listed: ["300"], installed: [])
        // The first look that misses the id is not believed yet (the client may be rewriting its
        // list): the copy stays until a look at least ten seconds later misses it too.
        await look(fixture.model)
        #expect(fixture.entry("100")?.isPresent == true)
        #expect(try store.subscription(workshopID: "100")?.state == .pendingUnsubscribe)
        fixture.world.clock.advance(11)
        await look(fixture.model)
        #expect(fixture.entry("100")?.isPresent == false)
        #expect(fixture.model.message?.text == Text.unsubscribedCopiesRemoved(1))
        // A file Steam itself dropped keeps its copy, marked; again at the second look.
        try fixture.world.writeClientManifest(listed: [], installed: [])
        await look(fixture.model)
        #expect(fixture.entry("300")?.isSubscribed == true)
        fixture.world.clock.advance(11)
        await look(fixture.model)
        let kept = try #require(fixture.entry("300"))
        #expect(kept.isPresent && kept.clientNote == "отписано в Steam" && kept.subscriptionState == "unsubscribed" && !kept.isSubscribed)
        #expect(fixture.model.message?.text.hasPrefix("Отписано в Steam: «Stock»") == true)
    }

    @Test func withoutAnInstalledRowTheCopyGoesAtOnceAndPresetsAreNamed() async throws {
        let fixture = try ModelFixture()
        defer { fixture.sandbox.remove() }
        let preset = try fixture.sandbox.folder("sources/500")
        try Data(#"{"title":"Пресет города","dependency":"200","preset":{"speed":2},"workshopid":"500"}"#.utf8).write(to: preset.appendingPathComponent("project.json"))
        _ = fixture.world.service.importPaths([preset.path])
        await fixture.model.start(startAgent: false)
        let question = await fixture.model.unsubscribeQuestion(id: "200")
        #expect(question.text.contains("будет удалена сразу") && question.text.contains("От них зависят пресеты: «Пресет города»"))
        await fixture.model.perform(.workshopUnsubscribe("200")).value
        #expect(fixture.entry("200")?.isPresent == false)
        #expect(fixture.model.message?.text.contains("Копия удалена.") == true)
        #expect(fixture.recorder.opened.map(\.absoluteString) == ["steam://url/CommunityFilePage/200"])
    }

    @Test func aSubscriptionKeepsItsRecordWhenAWantedListThatNamedItGoes() async throws {
        let fixture = try ModelFixture(items: false)
        defer { fixture.sandbox.remove() }
        try fixture.world.want("2900000701", title: "Из списка и по подписке")
        try fixture.world.want("2900000702", title: "Только из списка")
        await fixture.model.start(startAgent: false)
        await fixture.model.perform(.setOpenSteamPageOnSubscribe(false)).value
        await fixture.model.perform(.workshopSubscribe(["2900000701"])).value
        await fixture.model.perform(.deleteWantedList("manual")).value
        // What he asked to be subscribed to stays (the Steam client's download is taken when it
        // arrives); what only the list named goes with the list, as before.
        #expect(fixture.entry("2900000701") != nil && fixture.entry("2900000702") == nil)
        #expect(fixture.model.waitingForSubscription.map(\.workshopID) == ["2900000701"])
    }

    @Test func accessDeniedIsSaidAndNotCountedAsWaiting() async throws {
        let fixture = try ModelFixture(items: false)
        defer { fixture.sandbox.remove() }
        try fixture.world.writeRow()
        try fixture.world.writeClientManifest(listed: ["2900000601"], installed: [])
        try fixture.world.writeWorkshopLog(["skipping item 2900000601 because item entry result = Access Denied (15)"])
        fixture.world.steamRunning.value = true
        await fixture.model.start(startAgent: false)
        await look(fixture.model)
        let tile = try #require(fixture.entry("2900000601"))
        #expect(tile.clientNote == "нет доступа в Steam" && !tile.isPresent)
        #expect(fixture.model.steamBar.text == "Steam: подписок 1 · нет доступа в Steam: 1")
    }
}

@Suite @MainActor struct WorkshopGridModelTests {
    /// 65 invented files: page 1 and 2 full, page 3 with five.
    private func files() -> [WorkshopBrowseItem] {
        (1...65).map { number in
            var tags = ["Scene", "Everyone", "Wallpaper", number % 2 == 0 ? "Anime" : "Nature", "1920 x 1080"]
            if number % 5 == 0 { tags.append("Approved") }
            if number == 7 { tags = ["Video", "Mature", "Wallpaper", "Anime", "1920 x 1080"] }
            return WorkshopStandIn.file(String(2_910_000_000 + number), number == 3 ? "Night harbour lights" : "Invented \(number)", tags: tags)
        }
    }

    private func fixture(_ stand: WorkshopStandIn) throws -> ModelFixture {
        let fixture = try ModelFixture(catalog: stand.transport)
        fixture.model.workshopSearchDelay = 0.01
        fixture.model.workshopSaveDelay = 0.01
        // 1.1.0: a box waits 300 ms for the next click; these steps look at one click at a time.
        fixture.model.workshopFilterDelay = 0.01
        return fixture
    }

    @Test func theFirstLookAsksOnePageWithTheStoredFilter() async throws {
        let stand = WorkshopStandIn(files: files())
        let fixture = try fixture(stand)
        defer { fixture.sandbox.remove() }
        await fixture.model.start(startAgent: false)
        #expect(stand.transport.requests.isEmpty)
        await fixture.model.perform(.workshopOpen).value
        await fixture.model.perform(.workshopOpen).value
        // One request: the year's trend, Application and Asset excluded, only Everyone.
        #expect(stand.browseQueries.count == 1)
        let query = try #require(stand.browseQueries.first)
        #expect(query.sort == .trendYear && query.page == 1 && query.searchText.isEmpty && query.requiredTags.isEmpty)
        // 1.1.1 touch-up: the address also leaves out every portrait resolution (Steam echoes it).
        #expect(query.excludedTags == ["Application", "Asset", "Questionable", "Mature", "Unspecified"] + WorkshopFilterDefaults.portraitResolutions)
        let state = fixture.model.workshop
        #expect(state.opened && !state.loading && state.failure == nil && state.tiles.count == 30 && state.emptyText == nil)
        // The Mature file is not among the 64 that are found.
        #expect(state.result?.totalCount == 64 && state.result?.totalPages == 3 && state.notes.isEmpty)
        #expect(state.tiles.allSatisfy { !$0.mark.installed && $0.mark.subscription == nil && $0.jobText == nil })
        // Pages: the next one is one more request; the same page again comes from the catalogue's memory.
        await fixture.model.perform(.workshopPage(3)).value
        #expect(fixture.model.workshop.tiles.count == 4 && fixture.model.workshop.page == 3 && stand.browseQueries.last?.page == 3)
        await fixture.model.perform(.workshopPage(1)).value
        #expect(stand.browseQueries.count == 2 && fixture.model.workshop.tiles.count == 30)
        // «Перезагрузка» asks Steam again.
        await fixture.model.perform(.workshopReload).value
        #expect(stand.browseQueries.count == 3)
        // A page past the last one is brought into the range.
        await fixture.model.perform(.workshopPage(40)).value
        #expect(fixture.model.workshop.page == 3)
    }

    @Test func typingSearchesAfterTheLastKeyAndSwitchesTheOrder() async throws {
        let stand = WorkshopStandIn(files: files())
        let fixture = try fixture(stand)
        defer { fixture.sandbox.remove() }
        await fixture.model.start(startAgent: false)
        await fixture.model.perform(.workshopOpen).value
        fixture.model.workshopSearchDelay = 0.15
        // Three keys in a row: one query, for the last text, from page 1, in «Лидеры рейтинга».
        fixture.model.perform(.workshopSearch("ni"))
        fixture.model.perform(.workshopSearch("night"))
        fixture.model.perform(.workshopSearch("night harbour"))
        await fixture.model.waitUntilIdle()
        #expect(stand.browseQueries.count == 2)
        #expect(stand.browseQueries.last?.searchText == "night harbour" && stand.browseQueries.last?.sort == .topRated && stand.browseQueries.last?.page == 1)
        #expect(fixture.model.workshop.tiles.map(\.item.title) == ["Night harbour lights"] && fixture.model.workshop.filter.sort == .topRated)
        // «Точная фраза» is offered for a text with a space and wraps it in quotes.
        #expect(fixture.model.workshop.offersExactPhrase)
        await fixture.model.perform(.workshopExactPhrase(true)).value
        #expect(stand.browseQueries.last?.searchText == "\"night harbour\"")
        // At most 40 characters go into a query.
        fixture.model.workshopSearchDelay = 0.01
        await fixture.model.perform(.workshopSearch(String(repeating: "a", count: 55))).value
        #expect(fixture.model.workshop.searchText.count == 40 && stand.browseQueries.last?.searchText.count == 40)
        #expect(!fixture.model.workshop.offersExactPhrase && fixture.model.workshop.emptyText == "По вашему запросу обоев не найдено")
        // Emptied: the order of before comes back; the order typing switched to was never stored.
        // That page was read a moment ago: it comes from the catalogue's memory, not from Steam.
        let asked = stand.browseQueries.count
        await fixture.model.perform(.workshopSearch("")).value
        let back = fixture.model.workshop.result
        #expect(fixture.model.workshop.filter.sort == .trendYear && back?.query.sort == .trendYear && back?.query.searchText == "" && back?.fromCache == true)
        #expect(stand.browseQueries.count == asked && fixture.model.workshop.tiles.count == 30)
        #expect(try fixture.world.service.workshopFilterState().filter.sort == .trendYear)
    }

    @Test func aBoxIsAQueryAtOnceAndIsStoredAfterTheLastChange() async throws {
        let stand = WorkshopStandIn(files: files())
        let fixture = try fixture(stand)
        defer { fixture.sandbox.remove() }
        await fixture.model.start(startAgent: false)
        await fixture.model.perform(.workshopOpen).value
        fixture.model.workshopSaveDelay = 1.0
        await fixture.model.perform(.workshopFilterBox(group: "tags", tag: "Anime", on: false)).value
        #expect(stand.browseQueries.last?.excludedTags.contains("Anime") == true && fixture.model.workshop.result?.totalCount == 32)
        #expect(fixture.model.workshopFilterPanel.isFiltered && fixture.model.workshopFilterUnsaved)
        // Not stored yet: the second passes first.
        #expect(try fixture.world.service.workshopFilterState().filter.isOn("Anime", in: .genre))
        await fixture.model.perform(.workshopFilterBox(group: "utilitytags", tag: "Approved", on: true)).value
        #expect(stand.browseQueries.last?.requiredTags == ["Approved"] && fixture.model.workshop.tiles.count == 7)
        await fixture.model.waitUntilIdle()
        let stored = try fixture.world.service.workshopFilterState().filter
        #expect(!stored.isOn("Anime", in: .genre) && stored.isOn("Approved", in: .utility) && !fixture.model.workshopFilterUnsaved)
        // The order is part of the state; an order only Steam serves is refused in words.
        await fixture.model.perform(.workshopSort("subscriptions")).value
        #expect(stand.browseQueries.last?.sort == .subscriptions)
        let requests = stand.browseQueries.count
        await fixture.model.perform(.workshopSort("most_up_votes")).value
        #expect(stand.browseQueries.count == requests && fixture.model.message?.text == Text.workshopSortSteamOnly("Больше всего оценок"))
        // «Ничего» and «Все» of «Метки». With either «Неопределенный жанр» ends off in this tab,
        // also when its own box had switched it on (Wallpaper Engine: «всегда остаётся выключенным»).
        let genres = WorkshopFilter.Group.genre.knownTags
        await fixture.model.perform(.workshopFilterAll(group: "tags", tags: genres, on: false)).value
        #expect(genres.allSatisfy { !fixture.model.workshop.filter.isOn($0, in: .genre) })
        await fixture.model.perform(.workshopFilterAll(group: "tags", tags: genres, on: true)).value
        #expect(fixture.model.workshop.filter.isOn("Anime", in: .genre) && !fixture.model.workshop.filter.isOn("Unspecified", in: .genre))
        await fixture.model.perform(.workshopFilterBox(group: "tags", tag: "Unspecified", on: true)).value
        #expect(fixture.model.workshop.filter.isOn("Unspecified", in: .genre) && fixture.model.workshop.result?.query.excludedTags.contains("Unspecified") == false)
        await fixture.model.perform(.workshopFilterAll(group: "tags", tags: genres, on: true)).value
        #expect(!fixture.model.workshop.filter.isOn("Unspecified", in: .genre) && genres.filter { $0 != "Unspecified" }.allSatisfy { fixture.model.workshop.filter.isOn($0, in: .genre) })
        // «Сбросить фильтры»: the boxes of a fresh installation; the order stays.
        await fixture.model.perform(.workshopResetFilters).value
        await fixture.model.waitUntilIdle()
        #expect(!fixture.model.workshopFilterPanel.isFiltered && fixture.model.workshop.filter.sort == .subscriptions)
        #expect(try fixture.world.service.workshopFilterState().filter.sort == .subscriptions)
        // A change of the last moment is stored when the window closes.
        fixture.model.workshopSaveDelay = 30
        fixture.model.perform(.workshopFilterBox(group: "typetags", tag: "Video", on: false))
        for _ in 0..<400 where !fixture.model.workshopFilterUnsaved { try await Task.sleep(nanoseconds: 5_000_000) }
        await fixture.model.saveWorkshopFilterNow()
        let videoOn = try fixture.world.service.workshopFilterState().filter.isOn("Video", in: .type)
        #expect(!videoOn)
    }

    @Test func theFirst18PlusBoxAsksForABirthDateAndStoresOnlyTheAnswer() async throws {
        let stand = WorkshopStandIn(files: files())
        let fixture = try fixture(stand)
        defer { fixture.sandbox.remove() }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let day = calendar.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: 12)) ?? Date()
        fixture.model.today = { day }
        await fixture.model.start(startAgent: false)
        await fixture.model.perform(.workshopOpen).value
        let requests = stand.browseQueries.count
        await fixture.model.perform(.workshopFilterBox(group: "ratingtags", tag: "Mature", on: true)).value
        // The question is up; nothing was asked of Steam and the box is still off.
        #expect(fixture.model.workshop.ageQuestion == AgeQuestion(tag: "Mature") && stand.browseQueries.count == requests)
        #expect(!fixture.model.workshop.filter.isOn("Mature", in: .rating))
        // Too young: refused, nothing stored.
        await fixture.model.perform(.workshopAgeAnswer(year: 2010, month: 5, day: 5)).value
        #expect(fixture.model.message?.text == Text.ageTooYoung && fixture.model.workshop.ageQuestion == nil && stand.browseQueries.count == requests)
        let confirmedEarly = try fixture.world.service.workshopFilterState().ageGateConfirmed
        #expect(!confirmedEarly)
        // «Отмена» of the question changes nothing either.
        await fixture.model.perform(.workshopFilterBox(group: "ratingtags", tag: "Mature", on: true)).value
        await fixture.model.perform(.workshopAgeCancel).value
        #expect(fixture.model.workshop.ageQuestion == nil && !fixture.model.workshop.ageGateConfirmed)
        // An adult: the flag is stored, the box goes on, the query no longer excludes the rating.
        await fixture.model.perform(.workshopFilterBox(group: "ratingtags", tag: "Mature", on: true)).value
        await fixture.model.perform(.workshopAgeAnswer(year: 1990, month: 1, day: 1)).value
        await fixture.model.waitUntilIdle()
        #expect(fixture.model.workshop.ageGateConfirmed && fixture.model.workshop.filter.isOn("Mature", in: .rating))
        #expect(stand.browseQueries.last?.excludedTags.contains("Mature") == false && fixture.model.workshop.result?.totalCount == 65)
        let stored = try fixture.world.service.workshopFilterState()
        #expect(stored.ageGateConfirmed && stored.filter.isOn("Mature", in: .rating))
        // Only the flag is in the library: no date anywhere in the stored state.
        #expect(!stored.filter.json.contains("1990"))
        // The second box of the kind asks nothing.
        await fixture.model.perform(.workshopFilterBox(group: "ratingtags", tag: "Questionable", on: true)).value
        #expect(fixture.model.workshop.ageQuestion == nil && fixture.model.workshop.filter.isOn("Questionable", in: .rating))
    }

    @Test func selectingATileAsksItsPageOnceAndShowsTheDetails() async throws {
        let stand = WorkshopStandIn(files: files())
        stand.setDescription("First line.\n\nSecond line of the invented description.", for: "2910000003")
        stand.setRequired(WorkshopRequiredItem(workshopID: "2910000001", title: "Invented 1"), for: "2910000005")
        let fixture = try fixture(stand)
        defer { fixture.sandbox.remove() }
        await fixture.model.start(startAgent: false)
        await fixture.model.perform(.workshopOpen).value
        #expect(fixture.model.workshopDetailsView == nil && stand.itemRequests.isEmpty)
        await fixture.model.perform(.workshopSelect(["2910000003"])).value
        #expect(stand.itemRequests == ["2910000003"])
        let view = try #require(fixture.model.workshopDetailsView)
        #expect(view.title == "Night harbour lights" && view.author == "Invented Author" && view.kindAndSize.hasPrefix("Сцена · "))
        #expect(view.description == "First line.\n\nSecond line of the invented description." && view.note == nil)
        #expect(view.rating == "★★★★☆ (120)" && view.subscribers == "Подписчиков: 3 210" && view.tags.contains("Природа") && view.tags.contains("Для всех"))
        #expect(view.step == .subscribe && view.stepTitle == "Подписаться" && !view.isFavourite && view.statusText == nil)
        #expect(view.previewAddress?.hasPrefix("https://images.steamusercontent.com/ugc/2910000003/") == true)
        // The same tile again: no second request. Several tiles: no details, no request.
        await fixture.model.perform(.workshopSelect(["2910000003"])).value
        await fixture.model.perform(.workshopSelect(["2910000003", "2910000005"])).value
        #expect(stand.itemRequests == ["2910000003"] && fixture.model.workshopDetailsView == nil && fixture.model.workshop.selection.count == 2)
        // A preset names the wallpaper it needs (Steam itself asks about it at the subscription).
        await fixture.model.perform(.workshopSelect(["2910000005"])).value
        #expect(fixture.model.workshopDetailsView?.required?.contains("«Invented 1»") == true)
        // A file that is gone: said, and remembered in the library.
        stand.setGone("2910000009")
        await fixture.model.perform(.workshopSelect(["2910000009"])).value
        #expect(fixture.model.workshopDetailsView?.note?.contains("удалено из Мастерской или скрыто") == true)
        #expect(try fixture.world.service.store().metadata(workshopID: "2910000009")?.result == 9)
        // Our heart and the link.
        await fixture.model.perform(.workshopFavourite(["2910000003"], true)).value
        #expect(fixture.model.workshop.tile("2910000003")?.mark.favourite == true && fixture.entry("2910000003")?.isFavourite == true)
        await fixture.model.perform(.workshopCopyLink("2910000003")).value
        #expect(fixture.recorder.copied == ["https://steamcommunity.com/sharedfiles/filedetails/?id=2910000003"])
        await fixture.model.perform(.workshopFavourite(["2910000003"], false)).value
        #expect(fixture.model.workshop.tile("2910000003")?.mark.favourite == false)
    }

    @Test func theButtonOfATileFollowsTheSubscription() async throws {
        let stand = WorkshopStandIn(files: files())
        let fixture = try fixture(stand)
        defer { fixture.sandbox.remove() }
        try fixture.world.writeRow()
        try fixture.world.writeClientManifest(listed: [], installed: [])
        fixture.world.steamRunning.value = true
        await fixture.model.start(startAgent: false)
        await fixture.model.perform(.workshopOpen).value
        let id = "2910000002"
        await fixture.model.perform(.workshopSelect([id])).value
        await fixture.model.perform(.workshopSubscribe([id])).value
        var tile = try #require(fixture.model.workshop.tile(id))
        #expect(tile.step == .cancelDownload && tile.jobText == "ждёт подписки в Steam" && tile.showsRing && tile.errorText == nil)
        #expect(fixture.model.workshopDetailsView?.stepTitle == "Отменить загрузку" && fixture.model.workshopDetailsView?.statusText == "ждёт подписки в Steam")
        #expect(fixture.recorder.opened.map(\.absoluteString) == ["steam://url/CommunityFilePage/\(id)"])
        // What the tile said about the file was kept for the library.
        #expect(try fixture.world.service.store().metadata(workshopID: id)?.title == "Invented 2")
        // The client downloads, the files arrive, the selected tile is shown.
        _ = try fixture.world.steamItem(id, title: "Invented 2")
        try fixture.world.writeClientManifest(listed: [id], installed: [id])
        await look(fixture.model)
        await look(fixture.model)
        tile = try #require(fixture.model.workshop.tile(id))
        #expect(tile.mark.installed && tile.mark.subscription == .subscribed && tile.step == .unsubscribe && tile.jobText == nil && !tile.showsRing)
        #expect(fixture.model.workshopDetailsView?.statusText == Text.workshopInstalled && fixture.model.workshopDetailsView?.stepTitle == "Отписаться…")
        #expect(fixture.agent.actions.last == AgentRequest.set(path: fixture.folder(id), display: nil, muted: true).line)
        // Access Denied shows across the tile as an error, without the ring.
        try fixture.world.writeClientManifest(listed: [id, "2910000004"], installed: [id])
        try fixture.world.writeWorkshopLog(["skipping item 2910000004 because item entry result = Access Denied (15)"])
        await look(fixture.model)
        let refused = try #require(fixture.model.workshop.tile("2910000004"))
        #expect(refused.errorText == "нет доступа в Steam" && !refused.showsRing)
    }

    @Test func aSilentSteamAndAChangedFormatEachOfferTheirOneThing() async throws {
        let stand = WorkshopStandIn(files: files())
        let fixture = try fixture(stand)
        defer { fixture.sandbox.remove() }
        await fixture.model.start(startAgent: false)
        stand.mode = .unavailable
        await fixture.model.perform(.workshopOpen).value
        guard case .unavailable(let text)? = fixture.model.workshop.failure else {
            Issue.record("the failure is \(String(describing: fixture.model.workshop.failure))")
            return
        }
        #expect(text.hasPrefix("Серверы Мастерской Steam недоступны") && fixture.model.workshop.tiles.isEmpty && fixture.model.workshop.emptyText == text)
        // «Перезагрузка» once Steam answers again.
        stand.mode = .answering
        await fixture.model.perform(.workshopReload).value
        #expect(fixture.model.workshop.failure == nil && fixture.model.workshop.tiles.count == 30)
        // A page in a shape the parser does not know: the pages of Steam can be shown here instead.
        stand.mode = .formatChanged
        await fixture.model.perform(.workshopReload).value
        guard case .formatChanged(let changed)? = fixture.model.workshop.failure else {
            Issue.record("the failure is \(String(describing: fixture.model.workshop.failure))")
            return
        }
        #expect(changed.hasPrefix("Steam изменил формат страницы Мастерской") && !fixture.model.workshop.showsSteamPages)
        await fixture.model.perform(.workshopShowSteamPages(true)).value
        #expect(fixture.model.workshop.showsSteamPages)
        await fixture.model.perform(.workshopShowSteamPages(false)).value
        #expect(!fixture.model.workshop.showsSteamPages)
        // A parameter Steam ignored is said under the grid.
        stand.mode = .answering
        stand.serveSort(.mostRecent)
        await fixture.model.perform(.workshopReload).value
        #expect(fixture.model.workshop.notes.contains { $0.hasPrefix("Steam не учёл параметр browsesort") } && fixture.model.workshop.tiles.count == 30)
    }

    @Test func theLastPageOfALargeQuerySaysWhereSteamStops() async throws {
        // 30 030 results: more than the 1000 pages Steam serves.
        let many = (1...30).map { WorkshopStandIn.file(String(2_920_000_000 + $0), "Many \($0)") }
        let stand = WorkshopStandIn(files: many)
        let fixture = try fixture(stand)
        defer { fixture.sandbox.remove() }
        let limit = WorkshopBrowsePage(query: WorkshopQuery(page: 1000), address: "", currentPage: 1000, totalPages: 1000, totalCount: 30_030, items: many, fetchedAt: 0)
        var state = WorkshopTabState()
        state.result = limit
        state.tiles = many.map { WorkshopTile(item: $0) }
        #expect(state.notes == ["Steam показывает не больше 1000 страниц одного запроса"])
        state.result?.currentPage = 999
        #expect(state.notes.isEmpty)
        #expect(Text.workshopCount(30_030, page: 1000, pages: 1000) == "Найдено: 30030 · страница 1000 из 1000")
    }

    @Test func theBarOfTheSteamPagesSubscribes() {
        var bar = WorkshopBar(id: "2910000001", subject: .checking, presence: WorkshopPresence())
        #expect(!bar.canSubscribe && bar.subscribeDisabledReason == Text.workshopBarChecking)
        bar.subject = .known(WorkshopFacts(id: "2910000001", kind: .wallpaper, title: "Invented", itemKind: "scene", sizeBytes: 10))
        #expect(bar.canSubscribe && bar.subscribeDisabledReason == nil)
        // On the old download list or not: that no longer matters for «Подписаться».
        bar.presence.lists = [WantedSummary.ListInfo(name: WorkshopBar.listName, kind: "custom", itemCount: 1, presentCount: 0)]
        #expect(bar.canSubscribe && !bar.canAdd)
        bar.presence.downloaded = true
        #expect(!bar.canSubscribe && bar.subscribeDisabledReason == Text.workshopAddAlreadyDownloaded)
        bar.presence = WorkshopPresence()
        bar.subject = .known(WorkshopFacts(id: "2910000001", kind: .collection, title: "Invented", itemKind: nil, sizeBytes: nil))
        #expect(!bar.canSubscribe)
    }
}

@Suite @MainActor struct UninstallRowTests {
    @Test func theFoldersOfSteamBackupsAndSteamCMDBelongToTheApplication() throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        let paths = sandbox.paths
        guard case .success(let known) = UninstallGuard.knownNames(paths) else {
            Issue.record("the names of the support folder could not be made")
            return
        }
        #expect(known[.steam] == ["steam-backup", "steamcmd"] && known[.state]?.contains("window-state.json") == true)
        #expect(UninstallGuard.category(of: "steam-backup", known: known) == .steam)
        #expect(UninstallGuard.category(of: "steamcmd", known: known) == .steam)
        // The backups made by hand on the day the row was made are named after that day.
        #expect(UninstallGuard.category(of: "steam-backup-2026-12-02", known: known) == .steam)
        #expect(UninstallGuard.category(of: "window-state.json", known: known) == .state)
        #expect(UninstallGuard.category(of: "steam-backups-of-mine", known: known) == .foreign)
        #expect(UninstallGuard.category(of: "steam", known: known) == .foreign)
        #expect(UninstallCategory.shownOrder.contains(.steam))
        #expect(Text.uninstallCategoryName(.steam).contains("steamcmd") && Text.uninstallCategoryName(.steam).contains("сохранённым входом"))
    }

    @Test func theRemovalAsksForSteamToBeQuitFirstAndThenTakesTheButtonBack() async throws {
        let world = try UninstallWorld()
        defer { world.sandbox.remove() }
        try world.sandbox.file("Driftglass/steam-backup/patch-record.json", "{}")
        try world.sandbox.file("Driftglass/steamcmd/steamcmd.sh", "#!/bin/sh\n")
        try world.sandbox.file("Driftglass/window-state.json", "{}")
        let helper = FakeRowHelper()
        helper.answer(.status, patched: true, steamRunning: true, result: "ok")
        var target = world.target()
        target.rowHelper = helper
        // The sheet: the button goes, Steam must be quit first, SteamCMD and the backups go with the folder.
        let survey = UninstallSurvey.make(target)
        #expect(survey.rowGoes && survey.row?.steamRunning == true)
        #expect(survey.entries(.steam).map(\.name).sorted() == ["steam-backup", "steamcmd"])
        var state = UninstallState()
        state.survey = survey
        let view = UninstallView.make(state, available: true, fileWork: false)
        #expect(view.goes.map(\.text).contains(Text.uninstallRowLine(steamRunning: true)))
        #expect(view.stays.map(\.text).contains(Text.uninstallStaysShortcut) && Text.uninstallStaysShortcut.contains("«Удалить» самого Steam"))
        // While Steam runs nothing goes at all: the job stays loaded, the folder stays as it is.
        let before = world.names()
        let refused = await Uninstaller.perform(target, includeLibrary: false)
        #expect(!refused.completed && refused.failure == Text.uninstallRowSteamRunning && !refused.unloaded && world.names() == before)
        #expect(helper.calls == [.status, .status])
        // Steam quit: the helper takes back what it added, then the folder is emptied.
        helper.answer(.status, patched: true, steamRunning: false, result: "ok")
        helper.answer(.unpatch, patched: false, result: "unpatched")
        let done = await Uninstaller.perform(target, includeLibrary: false)
        #expect(done.completed && done.lines.contains(Text.uninstallRowUnpatched), "\(done.failure ?? "") \(done.lines)")
        #expect(Array(helper.calls.suffix(2)) == [.status, .unpatch])
        let left = world.names()
        #expect(!left.contains("steam-backup") && !left.contains("steamcmd") && !left.contains("window-state.json") && left.contains("library"))
    }

    @Test func aRowThatCannotBeTakenBackDoesNotStopTheRemoval() async throws {
        let world = try UninstallWorld()
        defer { world.sandbox.remove() }
        let helper = FakeRowHelper()
        helper.answer(.status, patched: true, steamRunning: false, result: "ok")
        helper.answer(.unpatch, patched: true, result: "format-changed", detail: "magic 0x1")
        var target = world.target()
        target.rowHelper = helper
        let report = await Uninstaller.perform(target, includeLibrary: false)
        #expect(report.completed, "\(report.failure ?? "")")
        #expect(report.lines.contains { $0.hasPrefix("Запись Wallpaper Engine в Steam не изменена (Steam изменил формат своего файла") })
        // No helper at all (a run outside a bundle): the removal is the one of before.
        let plain = try UninstallWorld()
        defer { plain.sandbox.remove() }
        let survey = UninstallSurvey.make(plain.target())
        #expect(survey.row == nil && !survey.rowGoes)
        let other = await Uninstaller.perform(plain.target(), includeLibrary: false)
        #expect(other.completed && !other.lines.contains(Text.uninstallRowUnpatched) && !other.lines.contains(Text.uninstallRowNothing))
    }
}
