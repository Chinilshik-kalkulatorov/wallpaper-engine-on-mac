import Foundation
import LibraryKit
import Testing
@testable import DriftglassCore

// Increment 11, round 3: the rest of one to one. The model against the fake agent (with the
// capabilities of the round where a test lists them), a real library in a sandbox (schema 9) and a
// Workshop in memory (`WorkshopStandIn`). No network, no agent process, nothing on screen.

private let roundTwo = ["video", "web", "scene", "set-properties", "mute", "error-codes", "options", "playlist", "rules", "audio", "playlist-modes",
                        "playback-rules", "quality", "stop-play", "catalogue", "snapshot", "layout", "screensaver"]
private let roundThree = roundTwo + ["app-rules", "hotkeys", "profiles", "screensaver-displays", "image", "web-user-files", "reset-web-storage", "set-transition"]

@MainActor
private func started(_ capabilities: [String] = roundThree, catalog: TestCatalogTransport? = nil, running: Bool = true) async throws -> ModelFixture {
    let fixture = try ModelFixture(agentRunning: running, catalog: catalog)
    fixture.agent.capabilities = capabilities
    fixture.agent.refused = [:]
    fixture.agent.increment6Options = true
    fixture.agent.roundTwoOptions = true
    fixture.agent.clarified = true
    fixture.model.dailyUpdateCheck = false
    fixture.model.workshopSearchDelay = 0.01
    fixture.model.workshopSaveDelay = 0.01
    await fixture.model.start(startAgent: false)
    return fixture
}

private func requests(_ fixture: ModelFixture, named name: String) -> [[String: Any]] {
    fixture.agent.lines.compactMap { line in
        guard let object = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any], object["request"] as? String == name else { return nil }
        return object
    }
}

/// Invented Workshop files for the rows of «Рекомендации» and the related views.
private func files() -> [WorkshopBrowseItem] {
    (1...40).map { number in
        var tags = ["Scene", "Everyone", "Wallpaper", number % 2 == 0 ? "Anime" : "Nature", "1920 x 1080"]
        if number % 4 == 0 { tags.append("Approved") }
        var file = WorkshopStandIn.file(String(2_920_000_000 + number), "Invented \(number)", tags: tags)
        if number % 10 == 0 { file.creator = "76561190000000002" }
        return file
    }
}

@Suite struct RoundThreeShapeTests {
    @Test func theRequestsOfTheRoundAreTheAgentsShapes() throws {
        let rules = try AgentRequest.setAppRules([["app": "com.example.game", "name": "Game", "condition": "fullscreen", "action": "pause"]])
        #expect(rules.line == #"{"request":"set-app-rules","rules":[{"action":"pause","app":"com.example.game","condition":"fullscreen","name":"Game"}]}"#)
        let keys = try AgentRequest.setHotkeys([["action": "pause", "keyCode": 35, "modifiers": ["control", "option"]]])
        #expect(keys.line == #"{"hotkeys":[{"action":"pause","keyCode":35,"modifiers":["control","option"]}],"request":"set-hotkeys"}"#)
        #expect(try AgentRequest.profile(action: "delete", name: "Работа", profile: nil).line == #"{"action":"delete","name":"Работа","request":"profile"}"#)
        #expect(try AgentRequest.resetWebStorage(path: "/a/b").line == #"{"path":"/a/b","request":"reset-web-storage"}"#)
        let faded = try AgentRequest.set(path: "/x", display: 2, muted: true, properties: [:], allowNetwork: false, options: [:], engine: nil, fade: 1,
                                         resetStorage: true)
        #expect(faded.line == #"{"display":2,"muted":true,"path":"/x","request":"set","resetStorage":true,"transition":"fade","transitionSeconds":1}"#)
        // Without a fade the `set` of before, byte for byte.
        #expect(try AgentRequest.set(path: "/x", display: nil, muted: false, properties: [:], allowNetwork: false, options: [:], engine: nil).line
            == #"{"muted":false,"path":"/x","request":"set"}"#)
        // Loading a profile and the rules can show wallpapers again: the long wait.
        #expect(try AgentRequest.profile(action: "load", name: "x", profile: nil).defaultTimeout > 60 && rules.defaultTimeout > 60)
    }

    @Test func aStatusOfRoundThreeIsRead() throws {
        let line = #"{"ok":true,"state":{"capabilities":["app-rules","hotkeys","profiles","screensaver","screensaver-displays"],"#
            + #""appRules":[{"app":"a.b"},{"app":"c.d"}],"activeAppRule":{"index":1,"app":"c.d","name":"Игра","condition":"fullscreen","action":"pause","holdsOn":[3],"appliesTo":[3],"since":5},"#
            + #""hotkeys":[{"action":"pause","keyCode":35,"modifiers":["control","option"],"keys":"⌃⌥P","registered":false,"error":"taken","presses":2}],"hotkeyRegistrar":"test","#
            + #""profiles":[{"name":"Работа","layout":"separate","entries":2,"origin":"catalogue"}],"#
            + #""screensaver":{"enabled":true,"source":"current","displays":{"UUID-1":{"path":"/w"},"UUID-2":"current","UUID-3":7}},"displays":[]}}"#
        let state = try #require(try AgentReply.parse(line: line).state)
        #expect(state.appRuleCount == 2 && state.activeAppRule?.name == "Игра" && state.activeAppRule?.index == 1 && state.activeAppRule?.holdsOn == [3])
        #expect(state.hotkeys?.first?.registered == false && state.hotkeys?.first?.error == "taken" && state.hotkeys?.first?.presses == 2 && state.hotkeyRegistrar == "test")
        #expect(state.profiles == [ProfileStatus(name: "Работа", layout: "separate", entries: 2, origin: "catalogue")])
        #expect(state.screensaver?.displays == ["UUID-1": .item(path: "/w"), "UUID-2": .current])
        // An agent of before reports none of them.
        let older = try #require(try AgentReply.parse(line: #"{"ok":true,"state":{"displays":[]}}"#).state)
        #expect(older.appRuleCount == nil && older.activeAppRule == nil && older.hotkeys == nil && older.profiles == nil)
    }

    @Test func theMonitorsOfTheCommandLineAreTheMainOneThenLeftToRight() {
        var main = DisplayInfo(id: 5, name: "M", playing: true, pauseReasons: [], wallpaper: nil, error: nil)
        main.isMain = true
        main.frame = DisplayFrame(x: 0, y: 0, width: 100, height: 100)
        var left = DisplayInfo(id: 9, name: "L", playing: true, pauseReasons: [], wallpaper: nil, error: nil)
        left.frame = DisplayFrame(x: -1920, y: 0, width: 100, height: 100)
        var right = DisplayInfo(id: 2, name: "R", playing: true, pauseReasons: [], wallpaper: nil, error: nil)
        right.frame = DisplayFrame(x: 1920, y: 0, width: 100, height: 100)
        let state = AgentSnapshot(displays: [right, left, main])
        #expect(state.commandLineOrder.map(\.id) == [5, 9, 2])
    }

    @Test func theWindowStateKeepsTheRoundsChoicesAndReadsAFileOfBefore() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("dg3-" + UUID().uuidString.prefix(8))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("window-state.json")
        try Data(#"{"workshop.opensteampageonsubscribe":false}"#.utf8).write(to: file)
        let older = WindowState.load(from: file)
        #expect(older.fadeTransition && older.theme == "system" && !older.screensaverSeparate && !older.openSteamPageOnSubscribe)
        let state = WindowState(openSteamPageOnSubscribe: true, fadeTransition: false, theme: "dark", screensaverSeparate: true)
        #expect(state.save(to: file))
        #expect(WindowState.load(from: file) == state)
        #expect(WindowState(theme: "purple").theme == "system")
    }
}

@Suite struct ControlCommandParseTests {
    @Test func theCommandLineIsWallpaperEnginesAndRefusesWhatIsNotIn100() {
        #expect(ControlCommand.parse(["--show", "installed"]) == .none)
        #expect(ControlCommand.parse(["-control", "pause"]) == .command(ControlCommand(verb: .pause)))
        // The words are taken in any case, as Windows does.
        #expect(ControlCommand.parse(["-control", "NEXTWALLPAPER", "-monitor", "1"]) == .command(ControlCommand(verb: .nextWallpaper, monitor: 1)))
        #expect(ControlCommand.parse(["-control", "openWallpaper", "-file", "/a/project.json", "-preset", "Тихо", "-location", "Monitor0"])
            == .command(ControlCommand(verb: .openWallpaper, file: "/a/project.json", preset: "Тихо", location: "Monitor0")))
        #expect(ControlCommand.parse(["-control", "applyProperties", "-properties", #"RAW~({"rate":10})~END"#])
            == .command(ControlCommand(verb: .applyProperties, properties: #"{"rate":10}"#)))
        func usage(_ arguments: [String]) -> Bool {
            if case .usage = ControlCommand.parse(arguments) { return true }
            return false
        }
        #expect(usage(["-control"]) && usage(["-control", "dance"]) && usage(["-control", "openWallpaper"]) && usage(["-control", "openPlaylist"]))
        #expect(usage(["-control", "openProfile"]) && usage(["-control", "applyProperties"]) && usage(["-control", "pause", "-monitor", "x"]))
        #expect(usage(["-control", "pause", "-monitor", "0", "-location", "Monitor0"]) && usage(["-control", "pause", "-bogus", "1"]))
        #expect(usage(["-control", "pause", "-preset", "x"]))
        // 1.1.1: hideIcons and showIcons are commands (the agent's rule `hideIcons`); a window flag still says why it is not there.
        #expect(ControlCommand.parse(["-control", "hideIcons"]) == .command(ControlCommand(verb: .hideIcons)))
        #expect(ControlCommand.parse(["-control", "showicons"]) == .command(ControlCommand(verb: .showIcons)))
        #expect(ControlCommand.parse(["-control", "openWallpaper", "-file", "/a", "-playInWindow", "W"]) == .usage(Text.controlWindowFlag("-playInWindow")))
        #expect(ControlCommand.Exit.done == 0 && ControlCommand.Exit.refused == 1 && ControlCommand.Exit.notRunning == 2 && ControlCommand.Exit.usage == 64)
    }
}

@Suite @MainActor struct ControlRunnerTests {
    @Test func withoutTheWallpapersTheAnswerIsTwoAndNothingIsStarted() async throws {
        let fixture = try ModelFixture(agentRunning: false)
        defer { fixture.sandbox.remove() }
        let outcome = await ControlRunner(model: fixture.model).run(ControlCommand(verb: .pause))
        #expect(outcome.code == 2 && outcome.error == Text.controlNotRunning && fixture.jobs.calls.isEmpty)
    }

    @Test func theCommandsReachTheAgentAndARefusalIsOne() async throws {
        let fixture = try await started()
        defer { fixture.sandbox.remove() }
        let runner = ControlRunner(model: fixture.model)
        #expect(await runner.run(ControlCommand(verb: .pause)).code == 0 && requests(fixture, named: "pause").count == 1)
        #expect(await runner.run(ControlCommand(verb: .play)).code == 0 && requests(fixture, named: "play").count == 1)
        #expect(await runner.run(ControlCommand(verb: .stop)).code == 0 && requests(fixture, named: "stop-playback").count == 1)
        // A monitor that is not there is refused with the reason; nothing is sent.
        let before = fixture.agent.actions.count
        let missing = await runner.run(ControlCommand(verb: .pause, monitor: 3))
        #expect(missing.code == 1 && missing.error == Text.controlNoMonitor(3, count: 1) && fixture.agent.actions.count == before)
        // openWallpaper with the project.json of a wallpaper of the library: its folder, with what is saved.
        let folder = fixture.folder("100")
        let opened = await runner.run(ControlCommand(verb: .openWallpaper, file: folder + "/project.json"))
        #expect(opened.code == 0 && requests(fixture, named: "set").last?["path"] as? String == folder)
        // mute and unmute need a wallpaper that shows.
        #expect(await runner.run(ControlCommand(verb: .mute)).code == 0 && requests(fixture, named: "mute").last?["muted"] as? Bool == true)
        #expect(await runner.run(ControlCommand(verb: .unmute)).code == 0 && requests(fixture, named: "mute").last?["muted"] as? Bool == false)
        // getWallpaper prints what shows.
        let shown = await runner.run(ControlCommand(verb: .getWallpaper))
        #expect(shown.code == 0 && shown.output == folder)
        // A file that is not there, a playlist that is not there.
        #expect(await runner.run(ControlCommand(verb: .openWallpaper, file: "/nonexistent/x.mp4")).code == 1)
        let noPlaylist = await runner.run(ControlCommand(verb: .openPlaylist, playlist: "Нет такого"))
        #expect(noPlaylist.code == 1 && noPlaylist.error == Text.controlNoPlaylist("Нет такого"))
        // A refusal of the agent is 1 with its words.
        fixture.agent.refusedRequests = ["next": (error: "the display plays no playlist", code: "no-wallpaper")]
        let refused = await runner.run(ControlCommand(verb: .nextWallpaper))
        #expect(refused.code == 1 && refused.error?.contains("the display plays no playlist") == true)
    }

    @Test func stopWithoutTheCapabilityIsRefusedAndApplyPropertiesGoesOnTheFly() async throws {
        let fixture = try await started(roundTwo.filter { $0 != "stop-play" })
        defer { fixture.sandbox.remove() }
        let runner = ControlRunner(model: fixture.model)
        #expect(await runner.run(ControlCommand(verb: .stop)) == ControlOutcome(code: 1, error: Text.controlStopNotInAgent))
        // Nothing shows: nothing to apply to.
        #expect(await runner.run(ControlCommand(verb: .applyProperties, properties: #"{"rate":10}"#)).code == 1)
        _ = await fixture.model.perform(.apply(itemID: "100", display: nil)).value
        // Wallpaper Engine's flat JSON writes the rate in percent.
        let applied = await runner.run(ControlCommand(verb: .applyProperties, properties: #"{"rate":50}"#))
        #expect(applied.code == 0, "\(applied)")
        #expect(requests(fixture, named: "set-options").last.flatMap { ($0["options"] as? [String: Any])?["rate"] as? Double } == 0.5)
        #expect(await runner.run(ControlCommand(verb: .applyProperties, properties: "not json")).code == 64)
    }
}

@Suite @MainActor struct ExploreTabTests {
    @Test func theTabAsksOnlyTheRowsInViewEachOnceWithWallpaperAndEveryone() async throws {
        let stand = WorkshopStandIn(files: files())
        let fixture = try await started(catalog: stand.transport)
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        #expect(stand.transport.requests.isEmpty)
        await model.perform(.exploreOpen).value
        await model.perform(.exploreOpen).value
        let rows = model.explore.rows.map(\.id)
        #expect(rows.prefix(6) == ["recent-approved", "popular-now", "best-of:\(ExploreRows.bestOfYear(now: model.today()))", "most-subscribed",
                                   "recently-updated", "collections"] || rows.contains("recent-approved"))
        // The first rows only, one request each; every one asks Wallpaper and Everyone.
        #expect(stand.browseQueries.count == AppModel.exploreInitialRows)
        #expect(stand.browseQueries.allSatisfy { $0.requiredTags.contains("Wallpaper") && $0.requiredTags.contains("Everyone") })
        let first = try #require(model.exploreRowViews.first)
        #expect(first.tiles.count <= ExploreRow.tilesPerRow && !first.tiles.isEmpty && first.asked && !first.loading)
        // A row that comes into view is asked once.
        let later = try #require(model.explore.rows.dropFirst(AppModel.exploreInitialRows).first)
        await model.perform(.exploreLoadRow(later.id)).value
        await model.perform(.exploreLoadRow(later.id)).value
        #expect(stand.browseQueries.count == AppModel.exploreInitialRows + 1)
    }

    @Test func likeDislikeFollowAndOwnRowsAreKeptAndMoreOpensTheQuery() async throws {
        let stand = WorkshopStandIn(files: files())
        let fixture = try await started(catalog: stand.transport)
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        await model.perform(.exploreOpen).value
        let rows = model.explore.rows.map(\.id)
        let second = rows[1]
        await model.perform(.exploreRate(second, "like")).value
        #expect(model.explore.rows.first?.id == second && model.explore.rows.first?.rating == .like)
        await model.perform(.exploreRate(rows[0], "dislike")).value
        #expect(model.explore.rows.last?.id == rows[0] && model.explore.rows.last?.dimmed == true)
        await model.perform(.exploreFollow(second, true)).value
        #expect(try fixture.world.service.store().exploreState().favorites == [second])
        await model.perform(.exploreFollowedOnly(true)).value
        #expect(model.explore.rows.map(\.id) == [second])
        await model.perform(.exploreFollowedOnly(false)).value
        // «+»: a keyword row of his own; a bad author id is refused in Russian.
        await model.perform(.exploreAddRow(category: "keyword", value: "Invented", sort: "most_recent")).value
        let mine = try #require(model.explore.rows.first { $0.isCustom })
        #expect(mine.kind == .keyword && model.explore.contents[mine.id] != nil && model.message?.isError == false)
        await model.perform(.exploreAddRow(category: "author", value: "12", sort: nil)).value
        #expect(model.message?.isError == true && model.message?.text.hasPrefix("Ряд не создан") == true)
        // «Больше»: the row as a query of «Мастерская», under a banner; the cross brings the filter back.
        var shown = 0
        model.onShowWorkshop = { shown += 1 }
        await model.perform(.exploreMore(mine.id)).value
        let banner = try #require(model.workshop.related)
        #expect(shown == 1 && banner.banner == Text.exploreMoreBanner(mine.title) && stand.browseQueries.last?.searchText == "Invented"
            && stand.browseQueries.last?.sort == .mostRecent && !model.workshop.tiles.isEmpty)
        await model.perform(.workshopCloseRelated).value
        #expect(model.workshop.related == nil && stand.browseQueries.last?.searchText == "" && stand.browseQueries.last?.sort == .trendYear)
        // 🗑 his own row.
        await model.perform(.exploreRemoveRow(mine.id)).value
        #expect(!model.explore.rows.contains { $0.id == mine.id })
    }

    @Test func aTileOfARowShowsItsDetailsAndSubscribes() async throws {
        let stand = WorkshopStandIn(files: files())
        let fixture = try await started(catalog: stand.transport)
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        await model.perform(.exploreOpen).value
        let row = try #require(model.exploreRowViews.first)
        let tile = try #require(row.tiles.first)
        await model.perform(.exploreSelect(rowID: row.id, id: tile.id)).value
        let details = try #require(model.exploreDetailsView)
        #expect(details.id == tile.id && details.presetsButton?.hasPrefix("Просмотр (") == true && details.authorButton?.hasPrefix("Просмотреть всё от ") == true)
        await model.perform(.workshopSubscribe([tile.id])).value
        #expect(try fixture.world.service.store().subscriptionState(workshopID: tile.id) == .pendingSubscribe)
        #expect(fixture.recorder.opened.last?.absoluteString == "steam://url/CommunityFilePage/\(tile.id)")
    }
}

@Suite @MainActor struct RelatedViewTests {
    @Test func presetsAndAnAuthorShowUnderABannerAndTheBlockListHidesHisFiles() async throws {
        let stand = WorkshopStandIn(files: files())
        let fixture = try await started(catalog: stand.transport)
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        await model.perform(.workshopOpen).value
        // «Просмотр (N) пресетов»: the query names the wallpaper; N is Steam's total.
        await model.perform(.workshopShowPresets(id: "2920000001", title: "Invented 1")).value
        #expect(stand.browseQueries.last?.childOf == "2920000001" && model.workshop.related == .presets(workshopID: "2920000001", title: "Invented 1"))
        #expect(model.workshop.presetCounts["2920000001"] == model.workshop.result?.totalCount)
        #expect(model.workshop.related?.banner == RelatedTexts.presetsBanner(title: "Invented 1"))
        await model.perform(.workshopCloseRelated).value
        // The filter panel's page again (from the catalogue's ten-minute memory: no new request).
        #expect(model.workshop.related == nil && model.workshop.result?.query.childOf == nil && model.workshop.result != nil)
        // The block list: the files of a blocked author go behind the stub tile; a click shows them dimmed.
        let shownBefore = model.workshop.tiles.count
        await model.perform(.blockAuthor(steamID: "76561190000000002", name: "Второй автор")).value
        let hidden = model.workshop.blockedTiles.count
        #expect(hidden > 0 && model.workshop.tiles.count == shownBefore - hidden && model.workshop.blockedStub == Text.blockedStub(count: hidden))
        #expect(model.blockedAuthors.map(\.name) == ["Второй автор"] && model.message?.text == Text.authorBlocked("Второй автор"))
        await model.perform(.workshopShowBlocked(true)).value
        #expect(model.workshop.drawnTiles.count == shownBefore && model.workshop.drawnTiles.suffix(hidden).allSatisfy(\.blockedAuthor)
            && model.workshop.blockedStub == nil)
        await model.perform(.unblockAuthor("76561190000000002")).value
        #expect(model.workshop.blockedTiles.isEmpty && model.blockedAuthors.isEmpty && model.workshop.tiles.count == shownBefore)
        // The details offer the related buttons with the block.
        let tile = try #require(model.workshop.tiles.first)
        await model.perform(.workshopSelect([tile.id])).value
        let details = try #require(model.workshopDetailsView)
        #expect(details.blockButton == RelatedTexts.blockMenuTitle(author: "Invented Author") && details.presetsOf == tile.id)
    }

    @Test func aCollectionOpensAsAGridAndDownloadAllWaitsForEveryFile() async throws {
        let ids = ["2920000001", "2920000002", "2920000003"]
        let stand = WorkshopStandIn(files: files())
        stand.setCollection("2930000001", title: "Моя коллекция", children: ids)
        let fixture = try await started(catalog: stand.transport)
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        await model.perform(.workshopShowCollection(id: "2930000001", title: "Моя коллекция")).value
        #expect(model.workshop.tiles.map(\.id) == ids && model.workshop.collection?.itemIDs == ids && model.workshop.related?.isCollection == true)
        await model.perform(.workshopDownloadAll).value
        let store = try fixture.world.service.store()
        #expect(try ids.allSatisfy { try store.subscriptionState(workshopID: $0) == .pendingSubscribe })
        #expect(fixture.recorder.opened.last?.absoluteString == "steam://url/CommunityFilePage/2930000001")
        #expect(model.message?.text.contains("Подписаться на все") == true)
    }
}

@Suite @MainActor struct UpdatesTests {
    @Test func theBadgeComesFromTheMarksAndTheSwitchIsKept() async throws {
        let fixture = try await started()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        #expect(model.updates.automatic && model.updatesView.lastCheck == Text.updatesNeverChecked)
        // LibraryKit makes the marks; a test reads one from its JSON (the type has no public initialiser).
        let mark = try JSONDecoder().decode(UpdateMark.self, from: Data(#"{"key":"100","workshopID":"100","title":"Океан","state":"update","source":"client","installedManifest":"1","latestManifest":"2","clientHolds":true,"held":true}"#.utf8))
        model.noteUpdateMarks([mark])
        #expect(fixture.entry("100")?.updateBadge == UpdateMark.updateBadge && fixture.entry("100")?.updateNote == mark.text && fixture.entry("200")?.updateBadge == nil)
        // A reading of the library keeps the badge.
        await model.reloadLibrary(report: false)
        #expect(fixture.entry("100")?.updateBadge == UpdateMark.updateBadge && model.updates.updateCount == 1)
        await model.perform(.setAutomaticUpdates(false)).value
        let stored = try fixture.world.service.store().automaticUpdates()
        #expect(!model.updates.automatic && !stored && model.message?.text == Text.automaticUpdatesOff)
        // The window «Настройки» shows the section with the switch.
        #expect(model.settingsWindowView.section("updates")?.rows.first?.id == SettingsWindowView.automaticUpdatesID)
    }

    @Test func checkingAsksTheWorkshopAndTheSubscriptionsNeedASteamFolder() async throws {
        let fixture = try await started()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        await model.perform(.checkUpdates).value
        // The memory Workshop answers nothing: the check says so and stays due.
        let report = try #require(model.updates.lastCheck)
        #expect(report.present == 3 && model.updates.checkedAt == nil && model.message?.isError == true)
        await model.perform(.checkSubscriptions).value
        let check = try #require(model.updates.subscriptionCheck)
        #expect(check.problem != nil && model.message?.text == Text.subscriptionsChecked(check) && model.message?.isError == true)
    }
}

@Suite @MainActor struct AutomationTests {
    @Test func aRuleGoesToTheAgentWithWhatItLoadsAndOnlyWithTheCapability() async throws {
        let fixture = try await started()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        await model.perform(.addAppRule(AppRule(app: "com.example.game", name: "Game", condition: .fullscreen, action: .pause))).value
        await model.perform(.addAppRule(AppRule(app: "com.example.player", name: "Player", condition: .running, action: .loadwallpaper, target: "100"))).value
        // A new rule goes first.
        #expect(model.automation.appRules.map(\.app) == ["com.example.player", "com.example.game"])
        let sent = fixture.agent.appRuleObjects
        #expect(sent.count == 2 && sent[0]["action"] as? String == "loadwallpaper" && (sent[0]["target"] as? [String: Any])?["path"] as? String == fixture.folder("100"))
        #expect(sent[1]["target"] == nil && sent[1]["condition"] as? String == "fullscreen")
        // The same list is not sent twice.
        let count = requests(fixture, named: "set-app-rules").count
        await model.perform(.loadAutomation).value
        #expect(requests(fixture, named: "set-app-rules").count == count + 1)
        await model.perform(.moveAppRule(from: 0, to: 1)).value
        #expect(fixture.agent.appRuleObjects.first?["app"] as? String == "com.example.game")
        // The banner of the active rule.
        fixture.agent.activeAppRule = ActiveAppRuleStatus(index: 0, app: "com.example.game", name: "Game", condition: "fullscreen", action: "pause")
        await model.refresh(includeJob: false)
        #expect(model.appRuleBanner == AppRule.activeBanner(name: "Game") && model.appRulesView.rows.first?.active == true)
        // The editor offers the running applications, not this one.
        model.runningApplications = { [RunningApplication(bundleIdentifier: "com.example.game", name: "Game"),
                                        RunningApplication(bundleIdentifier: model.ownBundleIdentifier, name: "Self")] }
        #expect(model.appRulesView.running.map(\.bundleIdentifier) == ["com.example.game"] && model.appRulesView.offered)
        // Removing.
        await model.perform(.removeAppRule(0)).value
        #expect(model.automation.appRules.count == 1 && fixture.agent.appRuleObjects.count == 1)
    }

    @Test func withoutTheCapabilityNothingIsSentAndTheEditorSaysWhy() async throws {
        let fixture = try await started(roundTwo)
        defer { fixture.sandbox.remove() }
        await fixture.model.perform(.addAppRule(AppRule(app: "com.example.game", name: "Game", condition: .fullscreen, action: .pause))).value
        #expect(requests(fixture, named: "set-app-rules").isEmpty && !fixture.model.appRulesView.offered)
        #expect(fixture.model.appRulesView.reason == Text.appRulesNotInAgent && fixture.model.hotkeysView.reason == Text.hotkeysNotInAgent)
        #expect(fixture.model.settingsWindowView.offersAppRules == false)
    }

    @Test func aHotKeyIsHandedOverWithItsDisplayAndTheDialogHasWallpaperEnginesGroups() async throws {
        let fixture = try await started()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        await model.perform(.setHotkey(Hotkey(action: .pause, keyCode: 35, modifiers: [.control, .option]))).value
        let display = try #require(model.displays.first)
        await model.perform(.setHotkey(Hotkey(action: .wallpaper, keyCode: 18, modifiers: [.control], value: "100", location: AppModel.monitorKey(display),
                                              title: "Океан"))).value
        let sent = fixture.agent.hotkeyObjects
        #expect(sent.count == 2 && sent[0]["action"] as? String == "pause" && sent[0]["modifiers"] as? [String] == ["control", "option"])
        #expect((sent[1]["value"] as? [String: Any])?["path"] as? String == fixture.folder("100") && sent[1]["display"] as? Int == Int(display.id))
        let view = model.hotkeysView
        #expect(view.groups.map(\.title) == ["Воспроизведение", "Общее", "Окна"] && view.offered && view.registrar == "test")
        #expect(view.groups[0].rows.first?.keys == "⌃⌥P" && view.groups[0].rows.first?.state == Text.hotkeyRegistered)
        #expect(view.assigned.count == 1 && view.assigned[0].keys == "⌃1" && view.assigned[0].value == "100")
        // The same combination for another action takes it from the first.
        await model.perform(.setHotkey(Hotkey(action: .mute, keyCode: 35, modifiers: [.control, .option]))).value
        #expect(model.automation.hotkeys.contains { $0.action == .mute } && !model.automation.hotkeys.contains { $0.action == .pause })
        await model.perform(.removeHotkey(action: "mute", value: nil, location: nil)).value
        #expect(!model.automation.hotkeys.contains { $0.action == .mute } && fixture.agent.hotkeyObjects.count == 1)
    }

    @Test func aProfileIsSavedFromWhatShowsAndLoadedInOneRequestOrDisplayByDisplay() async throws {
        let fixture = try await started()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        _ = await model.perform(.apply(itemID: "100", display: nil)).value
        await model.perform(.saveProfile("Работа")).value
        let saved = try #require(model.automation.profiles.first)
        #expect(saved.name == "Работа" && saved.displays.first?.wallpaper == "100" && model.profilesView.names == ["Работа"])
        // The catalogue lists it for the tray, the rules and the hot keys.
        await model.writeCatalogue()
        let catalogue = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: fixture.sandbox.paths.agentCatalogue)) as? [String: Any])
        let listed = try #require((catalogue["profiles"] as? [[String: Any]])?.first)
        #expect(listed["name"] as? String == "Работа")
        let profile = try #require(listed["profile"] as? [String: Any])
        let display = try #require(model.displays.first?.uuid)
        #expect(((profile["displays"] as? [String: Any])?[display] as? [String: Any])?["wallpaper"] != nil)
        // Loading with the capability: one `profile load` carrying the profile.
        _ = await model.perform(.stop(display: nil)).value
        await model.perform(.loadProfile("работа")).value
        #expect(fixture.agent.loadedProfile?["layout"] as? String == "separate" && model.message?.text == Text.profileLoaded("Работа", missing: []))
        // A name that is not there.
        await model.perform(.loadProfile("Нет")).value
        #expect(model.message?.isError == true)
        await model.perform(.deleteProfile("Работа")).value
        #expect(model.automation.profiles.isEmpty)
    }

    @Test func withoutTheAgentsProfilesTheWindowShowsEveryDisplayItself() async throws {
        let fixture = try await started(roundTwo)
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        _ = await model.perform(.apply(itemID: "100", display: nil)).value
        await model.perform(.saveProfile("Вечер")).value
        _ = await model.perform(.stop(display: nil)).value
        let sets = requests(fixture, named: "set").count
        await model.perform(.loadProfile("Вечер")).value
        #expect(requests(fixture, named: "profile").isEmpty && requests(fixture, named: "set").count == sets + 1)
        #expect(requests(fixture, named: "set").last?["path"] as? String == fixture.folder("100"))
    }
}

@Suite @MainActor struct RoundThreeSmallItemsTests {
    @Test func theWizardIsWantedOnANewLibraryOnlyAndFinishingCarriesItsChoicesOut() async throws {
        let fixture = try await started()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        #expect(model.wizardWanted)
        await model.perform(.wizardFinish(WizardChoices(quality: .low, startAtLogin: true, audioResponse: false, theme: "dark"))).value
        let shown = try fixture.world.service.store().wizardShown()
        #expect(!model.wizardWanted && shown && model.windowState.theme == "dark")
        #expect(fixture.jobs.calls.contains("setLoginItem true"))
        let rules = requests(fixture, named: "set-rules")
        #expect(rules.contains { ($0["rules"] as? [String: Any])?["msaa"] as? String == "none" } && rules.contains { ($0["rules"] as? [String: Any])?["audio"] as? String == "off" })
        // A library that was there before gets no wizard (LibraryKit writes wizard.shown for it).
        let again = AppModel(paths: fixture.sandbox.paths, transport: fixture.agent, jobs: fixture.jobs, library: fixture.world.service, pollInterval: 0.01, startTimeout: 0.3)
        again.dailyUpdateCheck = false
        await again.start(startAgent: false)
        #expect(!again.wizardWanted)
    }

    @Test func aChangeMadeInTheWindowFadesWithTheCapabilityAndTheSwitch() async throws {
        let fixture = try await started()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        _ = await model.perform(.apply(itemID: "100", display: nil)).value
        #expect(requests(fixture, named: "set").last?["transition"] as? String == "fade" && requests(fixture, named: "set").last?["transitionSeconds"] as? Double == 1)
        await model.perform(.setFadeTransition(false)).value
        _ = await model.perform(.apply(itemID: "300", display: nil)).value
        #expect(requests(fixture, named: "set").last?["transition"] == nil)
        // An agent without `set-transition` never gets the field.
        let older = try await started(roundTwo)
        defer { older.sandbox.remove() }
        _ = await older.model.perform(.apply(itemID: "100", display: nil)).value
        #expect(requests(older, named: "set").last?["transition"] == nil && !older.model.offersFade)
    }

    @Test func aPictureIsCopiedAndShownAsTheStillPictureKind() async throws {
        let fixture = try await started()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        let picture = try fixture.sandbox.folder("pictures-in").appendingPathComponent("Закат.png")
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: picture)
        await model.perform(.openPicture(picture.path)).value
        let path = try #require(requests(fixture, named: "set").last?["path"] as? String)
        #expect(path.hasPrefix(model.picturesDirectory.path) && path.hasSuffix("Закат.png") && FileManager.default.fileExists(atPath: path))
        #expect(model.message?.isError == false)
        // Not a picture; an agent without `image`.
        await model.perform(.openPicture("/tmp/notes.txt")).value
        #expect(model.message?.text == Text.pictureNotAPicture("notes.txt"))
        let older = try await started(roundTwo)
        defer { older.sandbox.remove() }
        await older.model.perform(.openPicture(picture.path)).value
        #expect(older.model.message?.text == Text.pictureNotInAgent && requests(older, named: "set").isEmpty)
    }

    @Test func aWebWallpapersFilePropertyTakesAFileOfThisMacAndResetClearsItsStorage() async throws {
        let fixture = try await started()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        let web = try fixture.world.webItem("sources/400")
        _ = fixture.world.service.importPaths([web.path])
        await model.reloadLibrary(report: false)
        fixture.agent.kinds["400"] = "web"
        await model.perform(.showSettings(itemID: "400")).value
        #expect(model.settingsView?.offersFileProperties == true)
        let chosen = try fixture.sandbox.folder("chosen").appendingPathComponent("bild.png")
        try Data([1, 2, 3]).write(to: chosen)
        await model.perform(.setFileProperty(itemID: "400", name: "backdrop", path: chosen.path)).value
        #expect(model.message?.isError == false && model.settingsSubject?.saved.properties["backdrop"] == .string(chosen.path))
        // A folder where a file is wanted is refused.
        await model.perform(.setFileProperty(itemID: "400", name: "backdrop", path: fixture.sandbox.root.path)).value
        #expect(model.message?.isError == true)
        // «Сбросить» empties the page's storage too.
        await model.perform(.resetAll(itemID: "400")).value
        #expect(requests(fixture, named: "reset-web-storage").last?["path"] as? String == fixture.folder("400"))
        #expect(model.message?.text.contains(Text.webStorageCleared) == true)
    }

    @Test func theGridChoosesTheScreensaverPerDisplayOrForAll() async throws {
        let fixture = try await started()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        await model.perform(.installedScreensaverMode(true)).value
        #expect(model.screensaverMode && model.screensaverGridView.matchesWallpaper)
        // «Совпадает с обоями»: a click chooses nothing and says why.
        await model.perform(.screensaverChoose("100")).value
        #expect(requests(fixture, named: "set-screensaver").isEmpty && model.message?.text == Text.screensaverMatchesHint)
        await model.perform(.screensaverMatchesWallpaper(false)).value
        await model.perform(.screensaverChoose("100")).value
        let sent = try #require(requests(fixture, named: "set-screensaver").last?["screensaver"] as? [String: Any])
        // One display: the common source.
        #expect((sent["source"] as? [String: Any])?["path"] as? String == fixture.folder("100"))
        #expect(model.screensaverGridView.chosenKeys == ["100"])
        // Back to «Совпадает с обоями».
        await model.perform(.screensaverMatchesWallpaper(true)).value
        #expect((requests(fixture, named: "set-screensaver").last?["screensaver"] as? [String: Any])?["source"] as? String == "current")
    }

    @Test func resetSettingsPutsWallpaperEnginesDefaultsBack() async throws {
        let fixture = try await started()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        await model.perform(.setEngineSetting(.whenCovered, value: .string("run"))).value
        await model.perform(.setFadeTransition(false)).value
        await model.perform(.resetSettings).value
        let rules = try #require(requests(fixture, named: "set-rules").last?["rules"] as? [String: Any])
        #expect(rules["whenCovered"] as? String == "pause" && model.windowState.fadeTransition && model.message?.text.hasPrefix("Настройки возвращены") == true)
    }

    @Test func theTrayOpensRecommendations() {
        #expect(LaunchRequest.parse(["--show", "workshop"]).show == .workshop)
        #expect(LaunchRequest.parse(["--show", "explore"]).show == .explore && LaunchRequest.parse(["--show", "browse"]).show == .browse)
    }
}
