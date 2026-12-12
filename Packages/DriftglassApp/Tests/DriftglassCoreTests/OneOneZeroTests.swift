import Foundation
import LibraryKit
import Testing
@testable import DriftglassCore

// 1.1.0 (docs/02-architecture.md, "Increment 12 contract"): the skins, the panels that hide and are
// remembered, «Внешний вид» and the new value of the sound rule, the fast Workshop (a held page at
// once, placeholders, one request for quick clicks, what is asked ahead), one-click «Подписаться»
// and «Отписаться» through a scripted helper. No network, no helper started, no address opened.

/// A transport that holds every request while its gate is shut.
final class GatedTransport: WorkshopTransport, @unchecked Sendable {
    let inner: any WorkshopTransport
    private let lock = NSLock()
    private var shut = false
    init(_ inner: any WorkshopTransport) { self.inner = inner }
    var isShut: Bool {
        get { lock.withLock { shut } }
        set { lock.withLock { shut = newValue } }
    }
    func send(_ request: WorkshopRequest) async throws -> Data {
        while isShut {
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        return try await inner.send(request)
    }
}

/// The helper of one-click subscriptions, scripted: every call recorded, answers by action.
final class ScriptedUGCRunner: SteamUGCHelperRunning, @unchecked Sendable {
    private let lock = NSLock()
    private var calls: [[String]] = []
    var answer: (_ action: String, _ id: String?) -> SteamUGCResult = { _, id in
        SteamUGCResult(result: .ok, eresult: 1, id: id, state: SteamUGCItemState(raw: 1 | 32), bytesDownloaded: 0, bytesTotal: 1000)
    }
    var recorded: [[String]] { lock.withLock { calls } }
    /// The lines of a `--follow` run, and how it ends; nil: 25 %, then the file is installed.
    var followLines: ((_ id: String) -> [SteamUGCResult])?
    var followExit = SteamUGCHelperExit(status: 0)

    func run(arguments: [String], limit: Double, line: @escaping @Sendable (String) -> Void) async -> SteamUGCHelperExit {
        lock.withLock { calls.append(arguments) }
        let action = arguments.first ?? ""
        let ids = arguments.dropFirst().prefix { $0 != "--follow" && $0 != "--json" }
        for id in ids {
            let result = answer(action, String(id))
            line(result.json)
            if result.id == nil { break }
        }
        if let index = arguments.firstIndex(of: "--follow"), index + 1 < arguments.count {
            let id = arguments[index + 1]
            if let followLines {
                for result in followLines(id) { line(result.json) }
                return followExit
            }
            line(SteamUGCResult(result: .ok, id: id, state: SteamUGCItemState(raw: 1 | 16), bytesDownloaded: 250, bytesTotal: 1000).json)
            line(SteamUGCResult(result: .ok, id: id, state: SteamUGCItemState(raw: 1 | 4), bytesDownloaded: 1000, bytesTotal: 1000).json)
        }
        return SteamUGCHelperExit(status: 0)
    }
}

@Suite struct WindowSkinTests {
    private func day(_ year: Int, _ month: Int, _ dayOfMonth: Int, _ hour: Int = 12, _ minute: Int = 0) -> (Date, Calendar) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Tashkent") ?? .current
        let date = calendar.date(from: DateComponents(year: year, month: month, day: dayOfMonth, hour: hour, minute: minute)) ?? Date()
        return (date, calendar)
    }

    @Test func theSeasonIsDecemberToTheEndOfFebruary() {
        let cases: [((Int, Int, Int, Int, Int), WindowSkin)] = [
            ((2026, 11, 30, 23, 59), .plain), ((2026, 12, 1, 0, 0), .winter), ((2027, 1, 15, 12, 0), .winter),
            ((2028, 2, 29, 23, 59), .winter), ((2028, 3, 1, 0, 0), .plain), ((2027, 7, 1, 12, 0), .plain),
        ]
        for (parts, expected) in cases {
            let (date, calendar) = day(parts.0, parts.1, parts.2, parts.3, parts.4)
            #expect(WindowSkin.effective(choice: "seasonal", date: date, calendar: calendar) == expected, "\(parts)")
        }
        let (july, calendar) = day(2027, 7, 1)
        #expect(WindowSkin.effective(choice: "winter", date: july, calendar: calendar) == .winter)
        let (december, _) = day(2026, 12, 9)
        #expect(WindowSkin.effective(choice: "plain", date: december, calendar: calendar) == .plain)
        #expect(WindowSkin.defaultChoice == "seasonal" && WindowSkin.choices == ["plain", "winter", "seasonal"])
    }

    @Test func theSkinTheSnowAndThePanelsAreKeptWithTheirDefaults() throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        let file = sandbox.root.appendingPathComponent("window-state.json")
        let fresh = WindowState.load(from: file)
        #expect(fresh.skin == "seasonal" && fresh.snowfall && fresh.panels.isEmpty)
        var state = WindowState()
        state.skin = "winter"
        state.snowfall = false
        state.panels = ["installed.right": false, "workshop.left": false]
        #expect(state.save(to: file))
        let text = try String(contentsOf: file, encoding: .utf8)
        #expect(text.contains("\"window.skin\"") && text.contains("\"window.winter.snowfall\"") && text.contains("\"window.panels\""))
        let back = WindowState.load(from: file)
        #expect(back.skin == "winter" && !back.snowfall && back.panels == ["installed.right": false, "workshop.left": false])
        // An unknown skin gives the default; an unknown panel key is ignored; a missing key is the default.
        try Data(#"{"window.skin":"sepia","window.panels":{"installed.left":true,"sidebar.middle":false}}"#.utf8).write(to: file)
        let odd = WindowState.load(from: file)
        #expect(odd.skin == "seasonal" && odd.snowfall && odd.panels == ["installed.left": true])
        #expect(PanelKey.allCases.filter(\.shownByDefault) == [.installedRight, .workshopLeft, .workshopRight])
    }

    @Test func theSoundRuleOffersThePictureOnlyPauseWithTheCapability() {
        guard case .choice(let with) = EngineSetting.whenFullscreen.kind(pausePicture: true),
              case .choice(let without) = EngineSetting.whenCovered.kind(pausePicture: false),
              case .choice(let focused) = EngineSetting.whenFocused.kind(pausePicture: true) else {
            Issue.record("not a choice")
            return
        }
        #expect(with == ["run", "mute", "pause-picture", "pause", "stop"] && without == ["run", "mute", "pause", "stop"] && !focused.contains("pause-picture"))
        #expect(EngineSetting.whenFullscreen.standard(pausePicture: true) == .string("pause-picture"))
        #expect(EngineSetting.whenCovered.standard(pausePicture: true) == .string("run"))
        #expect(EngineSetting.whenCovered.standard(pausePicture: false) == .string("pause"))
        #expect(EngineSetting.whenFullscreen.accepted(.string("pause-picture"), pausePicture: false) == nil)
        #expect(EngineSetting.whenFullscreen.accepted(.string("pause-picture")) == .string("pause-picture"))
        #expect(Text.settingChoice(.whenCovered, "pause-picture") == "Пауза изображения (звук продолжается)")
    }

    @Test func theDownloadSharePutsItsWordsOnTheTile() {
        #expect(WorkshopDownloadProgress().text == "Подписка оформлена: Steam скачивает")
        #expect(WorkshopDownloadProgress(state: SteamUGCItemState(raw: 1 | 32)).text == "Steam: в очереди загрузки")
        #expect(WorkshopDownloadProgress(state: SteamUGCItemState(raw: 1 | 16), downloaded: 421, total: 1000).text == "Steam скачивает: 42 %")
        #expect(WorkshopDownloadProgress(state: SteamUGCItemState(raw: 1 | 16)).text == "Steam скачивает")
        #expect(WorkshopDownloadProgress(state: SteamUGCItemState(raw: 1 | 4)).settled)
        #expect(WorkshopDownloadProgress(state: SteamUGCItemState(raw: 1 | 4)).text == "Steam скачал файлы: импорт…")
        #expect(Text.buttonHeart(true) == "В избранном" && Text.buttonHeart(false) == "В избранное" && Text.installedMenuWallpapers == "Настроить обои")
    }
}

@Suite @MainActor struct LookModelTests {
    @Test func panelsHideAreRememberedAndComeBackAtTheNextStart() async throws {
        let fixture = try ModelFixture()
        defer { fixture.sandbox.remove() }
        await fixture.model.start(startAgent: false)
        #expect(!fixture.model.panelShown(.installedLeft) && fixture.model.panelShown(.installedRight))
        #expect(fixture.model.panelShown(.workshopLeft) && fixture.model.panelShown(.workshopRight))
        await fixture.model.perform(.togglePanel("installed.right")).value
        await fixture.model.perform(.installedToggleFilterPanel).value
        await fixture.model.perform(.workshopToggleFilterPanel).value
        await fixture.model.perform(.togglePanel("workshop.right")).value
        await fixture.model.perform(.togglePanel("no.such.panel")).value
        let saved = WindowState.load(from: fixture.sandbox.paths.windowState).panels
        #expect(saved == ["installed.right": false, "installed.left": true, "workshop.left": false, "workshop.right": false])
        // A new start of the window reads them back.
        let again = AppModel(paths: fixture.sandbox.paths, transport: fixture.agent, jobs: fixture.jobs, library: fixture.world.service)
        #expect(again.panelShown(.installedLeft) && !again.panelShown(.installedRight) && !again.panelShown(.workshopLeft) && !again.panelShown(.workshopRight))
        #expect(again.installed.panelShown && !again.workshop.filterPanelShown)
    }

    @Test func theAppearanceSectionComesFirstAndCancelPutsTheSkinBack() async throws {
        let fixture = try ModelFixture()
        defer { fixture.sandbox.remove() }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let december = calendar.date(from: DateComponents(year: 2026, month: 12, day: 9, hour: 12)) ?? Date()
        let june = calendar.date(from: DateComponents(year: 2027, month: 6, day: 9, hour: 12)) ?? Date()
        fixture.model.today = { december }
        var themeChanges = 0
        fixture.model.onThemeChange = { themeChanges += 1 }
        await fixture.model.start(startAgent: false)
        #expect(fixture.model.windowState.skin == "seasonal" && fixture.model.effectiveSkin == .winter && fixture.model.wantsSnowfall)
        var view = fixture.model.settingsWindowView
        let section = try #require(view.general.first)
        #expect(section.id == "appearance" && section.title == "Внешний вид" && section.rows.map(\.id) == ["windowSkin", "windowTheme", "winterSnowfall"])
        #expect(section.rows[0].note == "Сейчас: зимняя (1 декабря – 28/29 февраля)" && section.rows[0].label == "Тема:")
        #expect(section.rows[1].enabled == false && section.rows[1].reason == "Зимняя тема всегда тёмная" && section.rows[2].enabled)
        await fixture.model.perform(.settingsOpened).value
        await fixture.model.perform(.setWindowSkin("plain")).value
        await fixture.model.perform(.setSnowfall(false)).value
        view = fixture.model.settingsWindowView
        #expect(fixture.model.effectiveSkin == .plain && view.row("windowTheme")?.enabled == true && view.row("winterSnowfall")?.enabled == false
            && view.row("winterSnowfall")?.reason == "Снег идёт только в зимней теме" && view.hasChanges)
        #expect(WindowState.load(from: fixture.sandbox.paths.windowState).skin == "plain" && themeChanges == 2)
        await fixture.model.perform(.settingsCancelled).value
        #expect(fixture.model.windowState.skin == "seasonal" && fixture.model.windowState.snowfall && themeChanges == 3)
        #expect(fixture.model.message?.text == Text.settingsRestored(2))
        // «Авто по сезону» in June is plain.
        fixture.model.today = { june }
        #expect(fixture.model.effectiveSkin == .plain && !fixture.model.wantsSnowfall)
        // An unknown choice changes nothing.
        await fixture.model.perform(.setWindowSkin("sepia")).value
        #expect(fixture.model.windowState.skin == "seasonal")
    }
}

@Suite @MainActor struct FastWorkshopTests {
    private func files() -> [WorkshopBrowseItem] {
        (1...65).map { number in
            var tags = ["Scene", "Everyone", "Wallpaper", number % 2 == 0 ? "Anime" : "Nature", "1920 x 1080"]
            if number == 6 { tags = ["Scene", "Everyone", "Preset", "Nature", "1920 x 1080"] }
            return WorkshopStandIn.file(String(2_950_000_000 + number), "Invented \(number)", tags: tags)
        }
    }

    private func fixture(_ transport: any WorkshopTransport) throws -> ModelFixture {
        let fixture = try ModelFixture(catalog: transport)
        fixture.model.workshopSearchDelay = 0.01
        fixture.model.workshopSaveDelay = 0.01
        fixture.model.workshopFilterDelay = 0.1
        return fixture
    }

    @Test func aHeldPageShowsAtOnceAndAPageNotHeldShowsPlaceholders() async throws {
        let stand = WorkshopStandIn(files: files())
        let gate = GatedTransport(stand.transport)
        let fixture = try fixture(gate)
        defer { fixture.sandbox.remove() }
        await fixture.model.start(startAgent: false)
        await fixture.model.perform(.workshopOpen).value
        #expect(fixture.model.workshop.tiles.count == 30 && stand.browseQueries.count == 1)
        await fixture.model.perform(.workshopPage(2)).value
        // Steam does not answer now; page 1 was read a moment ago: it shows at once, without a request.
        gate.isShut = true
        await fixture.model.perform(.workshopPage(1)).value
        #expect(fixture.model.workshop.page == 1 && fixture.model.workshop.tiles.first?.id == "2950000001" && !fixture.model.workshop.loading)
        #expect(stand.browseQueries.count == 2 && !fixture.model.workshop.placeholders)
        // Page 3 is held nowhere: 30 placeholders stand in until Steam answers.
        let waiting = fixture.model.perform(.workshopPage(3))
        var seen = false
        for _ in 0..<200 where !seen {
            try await Task.sleep(nanoseconds: 5_000_000)
            seen = fixture.model.workshop.placeholders
        }
        let drawn = fixture.model.workshop.drawnTiles
        #expect(seen && drawn.count == 30 && drawn.allSatisfy(\.isPlaceholder) && fixture.model.workshop.emptyText == nil)
        // A placeholder is no file: selecting it selects nothing.
        await fixture.model.perform(.workshopSelect([drawn[0].id])).value
        #expect(fixture.model.workshop.selection.isEmpty)
        gate.isShut = false
        await waiting.value
        #expect(!fixture.model.workshop.placeholders && fixture.model.workshop.tiles.count == 5 && fixture.model.workshop.tiles.allSatisfy { !$0.isPlaceholder })
    }

    @Test func fiveQuickClicksAreOneRequestAndANewerQuestionCancelsTheOlder() async throws {
        let stand = WorkshopStandIn(files: files())
        let gate = GatedTransport(stand.transport)
        let fixture = try fixture(gate)
        defer { fixture.sandbox.remove() }
        await fixture.model.start(startAgent: false)
        await fixture.model.perform(.workshopOpen).value
        let before = stand.browseQueries.count
        for (tag, on) in [("Anime", false), ("Nature", false), ("Anime", true), ("Nature", true), ("Anime", false)] {
            fixture.model.perform(.workshopFilterBox(group: "tags", tag: tag, on: on))
        }
        await fixture.model.waitUntilIdle()
        #expect(stand.browseQueries.count - before == 1 && stand.browseQueries.last?.excludedTags.contains("Anime") == true)
        await fixture.model.perform(.workshopResetFilters).value
        await fixture.model.waitUntilIdle()
        let held = stand.browseQueries.count
        // A page that is on its way is not sent when a newer question comes first.
        gate.isShut = true
        fixture.model.perform(.workshopPage(2))
        try await Task.sleep(nanoseconds: 40_000_000)
        fixture.model.perform(.workshopPage(3))
        try await Task.sleep(nanoseconds: 40_000_000)
        gate.isShut = false
        await fixture.model.waitUntilIdle()
        let pages = stand.browseQueries.suffix(from: held).map(\.page)
        #expect(pages == [3] && fixture.model.workshop.page == 3, "\(pages)")
    }

    @Test func theNextPageIsAskedAheadOnlyWhileTheTabIsSeenAndAfterItsThumbnails() async throws {
        let stand = WorkshopStandIn(files: files())
        let fixture = try fixture(stand.transport)
        defer { fixture.sandbox.remove() }
        await fixture.model.start(startAgent: false)
        await fixture.model.perform(.workshopOpen).value
        let before = stand.browseQueries.count
        // Not seen: nothing is asked ahead.
        await fixture.model.perform(.workshopPrefetch).value
        try await Task.sleep(nanoseconds: 50_000_000)
        #expect(stand.browseQueries.count == before && stand.pictureRequests == 0)
        await fixture.model.perform(.workshopVisibility(true)).value
        // Seen, but its thumbnails have not arrived: still nothing (the window says when they have).
        try await Task.sleep(nanoseconds: 50_000_000)
        #expect(stand.browseQueries.count == before)
        await fixture.model.perform(.workshopPrefetch).value
        for _ in 0..<200 where stand.browseQueries.count == before { try await Task.sleep(nanoseconds: 5_000_000) }
        #expect(stand.browseQueries.last?.page == 2)
        for _ in 0..<200 where stand.pictureRequests < 30 { try await Task.sleep(nanoseconds: 5_000_000) }
        #expect(stand.pictureRequests == 30)
        // Once a page: asked again, nothing new. The next page is then held: it shows without a request.
        await fixture.model.perform(.workshopPrefetch).value
        try await Task.sleep(nanoseconds: 50_000_000)
        let asked = stand.browseQueries.count
        await fixture.model.perform(.workshopPage(2)).value
        #expect(stand.browseQueries.count == asked && fixture.model.workshop.page == 2)
        // On the last page there is nothing ahead; hidden again, nothing either.
        await fixture.model.perform(.workshopVisibility(false)).value
        await fixture.model.perform(.workshopPrefetch).value
        try await Task.sleep(nanoseconds: 50_000_000)
        #expect(stand.browseQueries.count == asked)
    }

    @Test func aRestingPointerAsksAheadOneAtATimeAndTwentyAPageView() async throws {
        let stand = WorkshopStandIn(files: files())
        let fixture = try fixture(stand.transport)
        defer { fixture.sandbox.remove() }
        await fixture.model.start(startAgent: false)
        await fixture.model.perform(.workshopOpen).value
        let ids = fixture.model.workshop.tiles.map(\.id)
        await fixture.model.perform(.workshopHover(ids[0])).value
        #expect(stand.itemRequests.isEmpty)
        await fixture.model.perform(.workshopVisibility(true)).value
        for id in ids.prefix(25) {
            await fixture.model.perform(.workshopHover(id)).value
            await fixture.model.workshopHoverInFlight?.value
        }
        #expect(stand.itemRequests.count == 20 && stand.itemRequests == Array(ids.prefix(20)))
        // The details of a file asked ahead show without a request.
        await fixture.model.perform(.workshopSelect([ids[3]])).value
        #expect(stand.itemRequests.count == 20 && fixture.model.workshopDetailsView?.note == nil)
        // A new page view counts again.
        await fixture.model.perform(.workshopPage(2)).value
        let second = fixture.model.workshop.tiles.map(\.id)
        await fixture.model.perform(.workshopHover(second[0])).value
        await fixture.model.workshopHoverInFlight?.value
        #expect(stand.itemRequests.last == second[0])
    }

    @Test func theDiskCacheLivesInTheSupportFolder() throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        #expect(sandbox.paths.workshopCacheDirectory.path.hasSuffix("/cache/workshop"))
        let environment = LibraryEnvironment.standard(paths: sandbox.paths, environment: [:])
        let cache = try #require(environment.catalogConfiguration.diskCache)
        #expect(cache.root.path.hasPrefix(sandbox.paths.workshopCacheDirectory.path) && cache.root.lastPathComponent == "v1")
    }
}

@Suite @MainActor struct OneClickTests {
    private func fixture() throws -> (ModelFixture, WorkshopStandIn, ScriptedUGCRunner) {
        let files = (1...10).map { number -> WorkshopBrowseItem in
            let tags = number == 6 ? ["Scene", "Everyone", "Preset", "Nature", "1920 x 1080"] : ["Scene", "Everyone", "Wallpaper", "Nature", "1920 x 1080"]
            return WorkshopStandIn.file(String(2_960_000_000 + number), "One click \(number)", tags: tags)
        }
        let stand = WorkshopStandIn(files: files)
        let fixture = try ModelFixture(catalog: stand.transport)
        let runner = ScriptedUGCRunner()
        fixture.model.steamUGC = SteamUGCClient(runner: runner)
        return (fixture, stand, runner)
    }

    @Test func subscribeIsOneClickAndTheTileFollowsTheClient() async throws {
        let (fixture, stand, runner) = try fixture()
        // The stand-in's transport holds it weakly: it lives as long as the test.
        defer { withExtendedLifetime(stand) { fixture.sandbox.remove() } }
        try fixture.world.writeRow()
        try fixture.world.writeClientManifest(listed: [], installed: [])
        await fixture.model.start(startAgent: false)
        await fixture.model.perform(.workshopOpen).value
        #expect(fixture.model.workshop.tiles.count == 10, "\(fixture.model.workshop.failure.map(\.text) ?? "") \(fixture.model.workshop.tiles.count)")
        await fixture.model.perform(.workshopSubscribe(["2960000001"])).value
        #expect(runner.recorded.first == ["subscribe", "2960000001", "--json"] && fixture.recorder.opened.isEmpty)
        #expect(fixture.model.message?.isError == false && fixture.model.message?.text.hasPrefix("Подписка оформлена в Steam: «One click 1»") == true,
                "\(fixture.model.message?.text ?? "") \(runner.recorded)")
        // The library waits as after a click in Steam (the client's list confirms it later).
        #expect(try fixture.world.service.store().subscription(workshopID: "2960000001")?.state == .pendingSubscribe)
        for _ in 0..<200 where fixture.model.workshopProgress["2960000001"]?.settled != true { try await Task.sleep(nanoseconds: 5_000_000) }
        #expect(runner.recorded.contains(["state", "2960000001", "--follow", "2960000001", "--json"]))
        #expect(fixture.model.workshop.tile("2960000001")?.jobText == "Steam скачал файлы: импорт…")
        fixture.model.endDownloadFollows()
    }

    @Test func aRefusalIsSaidAndUndoneAndAMissingSteamFallsBackToItsPage() async throws {
        let (fixture, stand, runner) = try fixture()
        // The stand-in's transport holds it weakly: it lives as long as the test.
        defer { withExtendedLifetime(stand) { fixture.sandbox.remove() } }
        await fixture.model.start(startAgent: false)
        await fixture.model.perform(.workshopOpen).value
        runner.answer = { _, id in SteamUGCResult(result: .failed, eresult: 15, id: id) }
        await fixture.model.perform(.workshopSubscribe(["2960000002"])).value
        #expect(fixture.model.message?.isError == true && fixture.model.message?.text.contains("Steam отказал в доступе к этому файлу") == true)
        #expect(try fixture.world.service.store().subscription(workshopID: "2960000002") == nil && fixture.model.waitingForSubscription.isEmpty)
        #expect(fixture.recorder.opened.isEmpty)
        // Steam is not running: the page of 1.0.0, and why.
        runner.answer = { _, _ in SteamUGCResult(result: .steamNotRunning) }
        await fixture.model.perform(.workshopSubscribe(["2960000003"])).value
        #expect(fixture.recorder.opened.map(\.absoluteString) == ["steam://url/CommunityFilePage/2960000003"])
        #expect(fixture.model.message?.text.contains("(Подписка в один клик сейчас недоступна: Steam не запущен.)") == true)
        #expect(fixture.model.waitingForSubscription.map(\.workshopID) == ["2960000003"])
        // A preset and its base («Подписаться на оба») whose one click falls back: the preset's page only.
        await fixture.model.perform(.workshopSubscribePreset(preset: "2960000006", base: "2960000007")).value
        #expect(fixture.recorder.opened.last?.absoluteString == "steam://url/CommunityFilePage/2960000006" && fixture.recorder.opened.count == 2)
    }

    @Test func unsubscribeIsOneClickAndARefusalChangesNothing() async throws {
        let (fixture, stand, runner) = try fixture()
        // The stand-in's transport holds it weakly: it lives as long as the test.
        defer { withExtendedLifetime(stand) { fixture.sandbox.remove() } }
        try fixture.world.writeRow()
        try fixture.world.writeClientManifest(listed: ["100"], installed: [])
        await fixture.model.start(startAgent: false)
        await look(fixture.model)
        runner.answer = { _, id in SteamUGCResult(result: .failed, eresult: 2, id: id) }
        await fixture.model.perform(.workshopUnsubscribe("100")).value
        #expect(fixture.model.message?.isError == true && fixture.model.message?.text.hasPrefix("Отписка не выполнена") == true)
        #expect(try fixture.world.service.store().subscription(workshopID: "100")?.state == .subscribed && fixture.recorder.opened.isEmpty)
        runner.answer = { _, id in SteamUGCResult(result: .ok, eresult: 1, id: id) }
        await fixture.model.perform(.workshopUnsubscribe("100")).value
        #expect(runner.recorded.last == ["unsubscribe", "100", "--json"] && fixture.recorder.opened.isEmpty)
        #expect(try fixture.world.service.store().subscription(workshopID: "100")?.state == .pendingUnsubscribe)
        #expect(fixture.model.message?.text.hasPrefix("Подписка на «Океан» отменена в Steam.") == true)
    }

    @Test func aPresetWhoseBaseIsMissingAsksAboutBoth() async throws {
        let (fixture, stand, runner) = try fixture()
        defer { fixture.sandbox.remove() }
        stand.setRequired(WorkshopRequiredItem(workshopID: "2960000009", title: "One click 9"), for: "2960000006")
        await fixture.model.start(startAgent: false)
        await fixture.model.perform(.workshopOpen).value
        await fixture.model.perform(.workshopSelect(["2960000006"])).value
        let question = try #require(await fixture.model.presetBaseQuestion(for: "2960000006"))
        #expect(question.base == "2960000009" && question.title == "Подписаться на оба?" && question.text.contains("«One click 9»"))
        #expect(await fixture.model.presetBaseQuestion(for: "2960000001") == nil)
        await fixture.model.perform(.workshopSubscribe(["2960000006", "2960000009"])).value
        #expect(runner.recorded.first == ["subscribe", "2960000006", "2960000009", "--json"])
        // With the base subscribed now, nothing is asked any more; without the helper, never.
        #expect(await fixture.model.presetBaseQuestion(for: "2960000006") == nil)
        fixture.model.endDownloadFollows()
        fixture.model.steamUGC = nil
        stand.setRequired(WorkshopRequiredItem(workshopID: "2960000010", title: "One click 10"), for: "2960000006")
        #expect(await fixture.model.presetBaseQuestion(for: "2960000006") == nil)
    }
}

// The review of 1.1.0 (content/reports/v110-review-DriftglassApp): each finding reproduced here.
@Suite @MainActor struct OneClickReviewTests {
    private func fixture() throws -> (ModelFixture, WorkshopStandIn, ScriptedUGCRunner) {
        let files = (1...10).map { number -> WorkshopBrowseItem in
            WorkshopStandIn.file(String(2_960_000_000 + number), "One click \(number)", tags: ["Scene", "Everyone", "Wallpaper", "Nature", "1920 x 1080"])
        }
        let stand = WorkshopStandIn(files: files)
        let fixture = try ModelFixture(catalog: stand.transport)
        let runner = ScriptedUGCRunner()
        fixture.model.steamUGC = SteamUGCClient(runner: runner)
        return (fixture, stand, runner)
    }

    private func waitForFollow(_ model: AppModel, _ id: String) async throws {
        for _ in 0..<400 where model.workshopFollowTasks[id] != nil { try await Task.sleep(nanoseconds: 5_000_000) }
    }

    /// Finding 1: «Подписаться» after a one-click «Отписаться» the client has not carried out yet
    /// asks Steam again (it no longer holds the subscription); a refusal leaves the unsubscription.
    @Test func subscribeAfterAOneClickUnsubscribeCallsSteamAgain() async throws {
        let (fixture, stand, runner) = try fixture()
        defer { withExtendedLifetime(stand) { fixture.sandbox.remove() } }
        try fixture.world.writeRow()
        try fixture.world.writeClientManifest(listed: ["100"], installed: [])
        await fixture.model.start(startAgent: false)
        await look(fixture.model)
        await fixture.model.perform(.workshopUnsubscribe("100")).value
        #expect(try fixture.world.service.store().subscription(workshopID: "100")?.state == .pendingUnsubscribe)
        // A refusal: the unsubscription stands, as before the click.
        runner.answer = { _, id in SteamUGCResult(result: .failed, eresult: 2, id: id) }
        await fixture.model.perform(.workshopSubscribe(["100"])).value
        #expect(runner.recorded.last == ["subscribe", "100", "--json"], "\(runner.recorded)")
        #expect(try fixture.world.service.store().subscription(workshopID: "100")?.state == .pendingUnsubscribe)
        #expect(fixture.model.message?.isError == true)
        // Accepted: one helper run, the library is subscribed again, no page, no «Подписка остаётся».
        runner.answer = { _, id in SteamUGCResult(result: .ok, eresult: 1, id: id, state: SteamUGCItemState(raw: 1 | 4)) }
        let runs = runner.recorded.count
        await fixture.model.perform(.workshopSubscribe(["100"])).value
        #expect(runner.recorded.count == runs + 1 && runner.recorded.last == ["subscribe", "100", "--json"], "\(runner.recorded)")
        #expect(try fixture.world.service.store().subscription(workshopID: "100")?.state == .subscribed)
        #expect(fixture.recorder.opened.isEmpty)
        #expect(fixture.model.message?.isError == false && fixture.model.message?.text.hasPrefix("Подписка оформлена в Steam") == true,
                "\(fixture.model.message?.text ?? "")")
        // The helper cannot be used: Steam's page opens (Steam is unsubscribed), nothing «stays».
        await fixture.model.perform(.workshopUnsubscribe("100")).value
        runner.answer = { _, _ in SteamUGCResult(result: .steamNotRunning) }
        await fixture.model.perform(.workshopSubscribe(["100"])).value
        #expect(fixture.recorder.opened.map(\.absoluteString) == ["steam://url/CommunityFilePage/100"])
        #expect(fixture.model.message?.text.hasPrefix("Подписка остаётся") == false && fixture.model.message?.text.contains("Steam не запущен") == true,
                "\(fixture.model.message?.text ?? "")")
    }

    /// Finding 2: a one-click subscription is not «ждёт подписки в Steam» (list, bar, tile), the
    /// list survives a restart, and «Отменить загрузку» ends the subscription in Steam too.
    @Test func aOneClickSubscriptionWaitsForNothingAndItsCancelUnsubscribesInSteam() async throws {
        let (fixture, stand, runner) = try fixture()
        defer { withExtendedLifetime(stand) { fixture.sandbox.remove() } }
        try fixture.world.writeRow()
        try fixture.world.writeClientManifest(listed: [], installed: [])
        fixture.world.steamRunning.value = true
        // The client stays at 40 % and the follow ends there.
        runner.followLines = { id in [SteamUGCResult(result: .ok, id: id, state: SteamUGCItemState(raw: 1 | 16), bytesDownloaded: 400, bytesTotal: 1000)] }
        await fixture.model.start(startAgent: false)
        await fixture.model.perform(.workshopOpen).value
        let id = "2960000001"
        await fixture.model.perform(.workshopSubscribe([id])).value
        try await waitForFollow(fixture.model, id)
        await look(fixture.model)
        #expect(try fixture.world.service.store().subscription(workshopID: id)?.state == .pendingSubscribe)
        #expect(fixture.model.isOneClickSubscription(id))
        #expect(fixture.model.waitingForSubscription.isEmpty, "\(fixture.model.waitingForSubscription.map(\.workshopID))")
        #expect(!fixture.model.steamBar.text.hasPrefix("Ждут подписки"), "\(fixture.model.steamBar.text)")
        #expect(fixture.model.presentedJobs.first { $0.workshopID == id }?.state == .waiting)
        let tile = try #require(fixture.model.workshop.tile(id))
        #expect(tile.oneClick && tile.step == .cancelDownload && tile.jobText != "ждёт подписки в Steam", "\(tile.jobText ?? "")")
        // Kept for the next start of the window.
        #expect(WindowState.load(from: fixture.sandbox.paths.windowState).oneClickSubscribed == [id])
        // The library's own record is unchanged: only the window's telling differs.
        #expect(fixture.model.downloadJobs.first { $0.workshopID == id }?.state == .pendingSubscribe)
        // «Отменить загрузку»: unsubscribed in Steam, the library stops waiting, the list forgets it.
        runner.answer = { _, id in SteamUGCResult(result: .ok, eresult: 1, id: id) }
        await fixture.model.perform(.workshopCancelDownload(id)).value
        #expect(runner.recorded.last == ["unsubscribe", id, "--json"], "\(runner.recorded)")
        #expect(try fixture.world.service.store().subscription(workshopID: id) == nil)
        #expect(!fixture.model.isOneClickSubscription(id) && fixture.model.workshopProgress[id] == nil)
        #expect(fixture.model.message?.text == Text.oneClickCancelled && fixture.recorder.opened.isEmpty)
        #expect(WindowState.load(from: fixture.sandbox.paths.windowState).oneClickSubscribed.isEmpty)
    }

    @Test func aCancelThatSteamRefusesChangesNothingAndOneWithoutTheHelperOpensThePage() async throws {
        let (fixture, stand, runner) = try fixture()
        defer { withExtendedLifetime(stand) { fixture.sandbox.remove() } }
        runner.followLines = { _ in [] }
        await fixture.model.start(startAgent: false)
        await fixture.model.perform(.workshopOpen).value
        let id = "2960000002"
        await fixture.model.perform(.workshopSubscribe([id])).value
        try await waitForFollow(fixture.model, id)
        runner.answer = { _, id in SteamUGCResult(result: .failed, eresult: 2, id: id) }
        await fixture.model.perform(.workshopCancelDownload(id)).value
        #expect(fixture.model.message?.isError == true && fixture.model.isOneClickSubscription(id))
        #expect(try fixture.world.service.store().subscription(workshopID: id)?.state == .pendingSubscribe)
        runner.answer = { _, _ in SteamUGCResult(result: .steamNotRunning) }
        await fixture.model.perform(.workshopCancelDownload(id)).value
        #expect(fixture.recorder.opened.map(\.absoluteString) == ["steam://url/CommunityFilePage/\(id)"])
        #expect(!fixture.model.isOneClickSubscription(id) && fixture.model.message?.text.contains("подписка в Steam осталась") == true,
                "\(fixture.model.message?.text ?? "")")
    }

    /// Finding 3: two files selected together are no preset pair: when the one click falls back,
    /// both wait in the list and no single page stands for them.
    @Test func twoSelectedFilesThatFallBackAreNotTakenForAPresetPair() async throws {
        let (fixture, stand, runner) = try fixture()
        defer { withExtendedLifetime(stand) { fixture.sandbox.remove() } }
        runner.answer = { _, _ in SteamUGCResult(result: .steamNotRunning) }
        await fixture.model.start(startAgent: false)
        await fixture.model.perform(.workshopOpen).value
        await fixture.model.perform(.workshopSubscribe(["2960000003", "2960000004"])).value
        #expect(fixture.recorder.opened.isEmpty)
        #expect(fixture.model.message?.text.hasPrefix("Ждут подписки в Steam: 2") == true, "\(fixture.model.message?.text ?? "")")
        #expect(Set(fixture.model.waitingForSubscription.map(\.workshopID)) == ["2960000003", "2960000004"])
    }

    /// Finding 4: a follow that ends before the client has the file leaves no share standing still.
    @Test func aFollowThatEndsUnsettledDropsItsShare() async throws {
        let (fixture, stand, runner) = try fixture()
        defer { withExtendedLifetime(stand) { fixture.sandbox.remove() } }
        runner.followLines = { id in
            [SteamUGCResult(result: .ok, id: id, state: SteamUGCItemState(raw: 1 | 16), bytesDownloaded: 400, bytesTotal: 1000),
             SteamUGCResult(result: .timeout, id: id, state: SteamUGCItemState(raw: 1 | 16), bytesDownloaded: 400, bytesTotal: 1000)]
        }
        runner.followExit = SteamUGCHelperExit(status: 6)
        await fixture.model.start(startAgent: false)
        await fixture.model.perform(.workshopOpen).value
        let id = "2960000005"
        await fixture.model.perform(.workshopSubscribe([id])).value
        try await waitForFollow(fixture.model, id)
        let progress = try #require(fixture.model.workshopProgress[id])
        #expect(progress.fraction == nil && progress.state?.downloading == true, "\(progress)")
        #expect(fixture.model.workshop.tile(id)?.jobText == "Steam скачивает", "\(fixture.model.workshop.tile(id)?.jobText ?? "")")
    }

    @Test func theOneClickListIsKeptCleanInTheWindowState() throws {
        let state = WindowState(oneClickSubscribed: ["2960000001", "not an id", "2960000001", "2960000002"])
        #expect(state.oneClickSubscribed == ["2960000001", "2960000002"])
        let data = try JSONEncoder().encode(state)
        #expect(try JSONDecoder().decode(WindowState.self, from: data).oneClickSubscribed == ["2960000001", "2960000002"])
        // Empty: the key is not written at all.
        #expect(String(decoding: try JSONEncoder().encode(WindowState()), as: UTF8.self).contains("oneclick") == false)
    }
}
