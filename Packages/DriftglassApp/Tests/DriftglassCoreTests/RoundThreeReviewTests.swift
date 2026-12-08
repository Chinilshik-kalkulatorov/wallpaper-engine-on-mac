import Foundation
import LibraryKit
import Testing
@testable import DriftglassCore

// Increment 11, round 3: the review's findings, each with the case that showed it. The model
// against the fake agent, a library in a sandbox and the Workshop in memory (`WorkshopStandIn`).
// Invented values only; no network, no agent process, nothing on screen.

private let roundTwoCapabilities = ["video", "web", "scene", "set-properties", "mute", "error-codes", "options", "playlist", "rules", "audio",
                                    "playlist-modes", "playback-rules", "quality", "stop-play", "catalogue", "snapshot", "layout", "screensaver"]
private let roundThreeCapabilities = roundTwoCapabilities + ["app-rules", "hotkeys", "profiles", "screensaver-displays", "image", "web-user-files",
                                                             "reset-web-storage", "set-transition"]

@MainActor
private func startedModel(_ capabilities: [String] = roundThreeCapabilities, catalog: TestCatalogTransport? = nil) async throws -> ModelFixture {
    let fixture = try ModelFixture(agentRunning: true, catalog: catalog)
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

private func sent(_ fixture: ModelFixture, _ name: String) -> [[String: Any]] {
    fixture.agent.lines.compactMap { line in
        guard let object = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any], object["request"] as? String == name else { return nil }
        return object
    }
}

/// Invented Workshop files; every tenth is by a second author.
private func inventedFiles() -> [WorkshopBrowseItem] {
    (1...40).map { number in
        var tags = ["Scene", "Everyone", "Wallpaper", number % 2 == 0 ? "Anime" : "Nature", "1920 x 1080"]
        if number % 4 == 0 { tags.append("Approved") }
        var file = WorkshopStandIn.file(String(2_920_000_000 + number), "Invented \(number)", tags: tags)
        if number % 10 == 0 {
            file.creator = "76561190000000002"
            file.authorName = "Второй автор"
        }
        return file
    }
}

private let secondAuthor = "76561190000000002"

@Suite @MainActor struct RoundThreeReviewTests {
    // High: the editor offered no running applications in the real window.
    @Test func theEditorOffersOrdinaryRunningApplicationsOnceByName() async throws {
        let listed: [(bundleIdentifier: String?, name: String?, regular: Bool)] = [
            ("com.example.zeta", "Zeta", true), ("com.example.agent", "Background helper", false), (nil, "No identifier", true),
            ("com.example.alpha", "Alpha", true), ("com.example.zeta", "Zeta (second window)", true), ("com.example.noname", nil, true),
        ]
        #expect(RunningApplication.offered(listed).map(\.bundleIdentifier) == ["com.example.alpha", "com.example.noname", "com.example.zeta"])
        #expect(RunningApplication.offered(listed).first { $0.bundleIdentifier == "com.example.noname" }?.name == "com.example.noname")
        let fixture = try await startedModel()
        defer { fixture.sandbox.remove() }
        // Without a provider (a model the window did not wire) the editor offers nothing; the
        // window sets the workspace's list (MainWindowController.workspaceApplications), which the
        // self-test checks in the built window.
        #expect(fixture.model.appRulesView.running.isEmpty)
        fixture.model.runningApplications = { RunningApplication.offered(listed) }
        #expect(fixture.model.appRulesView.running.count == 3)
    }

    // Medium: loading a profile blanked a display whose wallpaper could not be shown.
    @Test func aProfileWithAWallpaperThatIsGoneLeavesThatDisplayAsItIs() async throws {
        let fixture = try await startedModel()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        _ = await model.perform(.apply(itemID: "100", display: nil)).value
        await model.perform(.saveProfile("Работа")).value
        _ = await model.perform(.apply(itemID: "300", display: nil)).value
        // «Удалить копию»: the Workshop item stays as a record without files.
        let removed = fixture.world.service.remove(keys: ["100"])
        #expect(removed.first?.deletedFiles == true)
        await model.reloadLibrary(report: false)
        let setsBefore = sent(fixture, "set").count
        let stopsBefore = sent(fixture, "stop").count
        await model.perform(.loadProfile("Работа")).value
        // No `profile load` (the agent would empty the display), no `set`, no `stop`: the display keeps 300.
        #expect(sent(fixture, "profile").isEmpty && sent(fixture, "set").count == setsBefore && sent(fixture, "stop").count == stopsBefore)
        #expect(model.displays.first?.wallpaper?.source == fixture.folder("300"))
        #expect(model.message?.isError == true && model.message?.text == Text.profileLoaded("Работа", missing: ["Океан"], kept: 1))
        // The tray does not list it; a rule that loads it is left out and named.
        await model.writeCatalogue()
        let catalogue = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: fixture.sandbox.paths.agentCatalogue)) as? [String: Any])
        #expect(catalogue["profiles"] == nil)
        await model.perform(.addAppRule(AppRule(app: "com.example.game", name: "Game", condition: .running, action: .loadprofile, target: "Работа"))).value
        #expect(fixture.agent.appRuleObjects.isEmpty && model.message?.text == Text.appRulesSkipped(["Game"]), "\(model.message?.text ?? "")")
    }

    // Low: a display of the profile that is not connected was never named.
    @Test func aProfileDisplayThatIsNotConnectedIsSentAndNamed() async throws {
        let fixture = try await startedModel()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        let attached = try #require(model.displays.first?.uuid)
        let other = "11111111-2222-3333-4444-555555555555"
        _ = try fixture.world.service.store().saveProfile(name: "Два", layout: .separate, displays: [
            WallpaperProfile.Display(display: attached, wallpaper: "100"), WallpaperProfile.Display(display: other, wallpaper: "300"),
        ])
        await model.perform(.loadAutomation).value
        await model.perform(.loadProfile("Два")).value
        let displays = try #require(fixture.agent.loadedProfile?["displays"] as? [String: Any])
        #expect(displays[attached] != nil && displays[other] != nil)
        #expect(model.message?.isError == false && model.message?.text == Text.profileLoaded("Два", missing: [], notConnected: 1))
    }

    // Medium: unblocking an author did not bring his files back into «Рекомендации».
    @Test func unblockingBringsTheFilesBackIntoTheRowsWithTheirCount() async throws {
        let stand = WorkshopStandIn(files: inventedFiles())
        let fixture = try await startedModel(catalog: stand.transport)
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        await model.perform(.exploreOpen).value
        let before = try #require(model.explore.contents["recent-approved"])
        #expect(before.items.contains { $0.creator == secondAuthor } && before.hiddenByBlock == 0)
        await model.perform(.blockAuthor(steamID: secondAuthor, name: "Второй автор")).value
        let blocked = try #require(model.explore.contents["recent-approved"])
        #expect(!blocked.items.contains { $0.creator == secondAuthor } && blocked.hiddenByBlock == before.items.filter { $0.creator == secondAuthor }.count)
        #expect(model.exploreRowViews.first { $0.id == "recent-approved" }?.hiddenByBlock == blocked.hiddenByBlock)
        let requests = stand.transport.requests.count
        await model.perform(.unblockAuthor(secondAuthor)).value
        let after = try #require(model.explore.contents["recent-approved"])
        #expect(after.items.map(\.workshopID) == before.items.map(\.workshopID) && after.hiddenByBlock == 0)
        // From the catalogue's memory: no request.
        #expect(stand.transport.requests.count == requests)
    }

    // Low: «Загрузить все» also asked for the files of blocked authors.
    @Test func downloadAllLeavesTheFilesOfBlockedAuthorsOut() async throws {
        let ids = ["2920000001", "2920000010", "2920000003"]
        let stand = WorkshopStandIn(files: inventedFiles())
        stand.setCollection("2930000001", title: "Коллекция", children: ids)
        let fixture = try await startedModel(catalog: stand.transport)
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        await model.perform(.blockAuthor(steamID: secondAuthor, name: "Второй автор")).value
        await model.perform(.workshopShowCollection(id: "2930000001", title: "Коллекция")).value
        #expect(model.workshop.tiles.map(\.id) == ["2920000001", "2920000003"] && model.workshop.blockedTiles.map(\.id) == ["2920000010"])
        await model.perform(.workshopDownloadAll).value
        let store = try fixture.world.service.store()
        #expect(try store.subscriptionState(workshopID: "2920000001") == .pendingSubscribe && store.subscriptionState(workshopID: "2920000010") == nil)
        #expect(model.message?.text.contains("не запрошены обои заблокированных авторов: 1") == true)
    }

    // Missing bullet: «Просмотреть всё от {author} (N)» showed «?» until his files were opened.
    @Test func theAuthorsCountComesFromHisPublicPageWhenADetailIsShown() async throws {
        let stand = WorkshopStandIn(files: inventedFiles())
        let fixture = try await startedModel(catalog: stand.transport)
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        await model.perform(.workshopOpen).value
        let tile = try #require(model.workshop.tiles.first { $0.item.creator == secondAuthor })
        await model.perform(.workshopSelect([tile.id])).value
        #expect(model.workshop.authorCounts[secondAuthor] == 4)
        #expect(model.workshopDetailsView?.authorButton == RelatedTexts.authorMenuTitle(author: "Второй автор", count: 4))
        // Once an author per run: another of his files asks nothing more.
        let requests = stand.transport.requests.filter { $0.url.path.contains("/myworkshopfiles") }.count
        let second = try #require(model.workshop.tiles.first { $0.item.creator == secondAuthor && $0.id != tile.id })
        await model.perform(.workshopSelect([second.id])).value
        #expect(stand.transport.requests.filter { $0.url.path.contains("/myworkshopfiles") }.count == requests && requests == 1)
    }

    // Medium: the success paths of «Проверить обновления» and «Сверить подписки со Steam».
    @Test func aCheckThatFindsAnUpdatePutsTheBadgeOnTheTile() async throws {
        let present = ["100", "200", "300"].map { WorkshopStandIn.file($0, "Invented \($0)") }
        let stand = WorkshopStandIn(files: present)
        let fixture = try await startedModel(catalog: stand.transport)
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        // The first check takes the Workshop's manifests as the baselines (updated before the import).
        await model.perform(.checkUpdates).value
        let first = try #require(model.updates.lastCheck)
        #expect(first.failure == nil && first.askedAPI == 3 && first.updateCount == 0 && model.updates.checkedAt != nil && model.message?.isError == false,
                "\(model.message?.text ?? "")")
        // The Workshop has a newer copy of one of them.
        var newer = present[0]
        newer.hcontentFile = "7000000000000999001"
        newer.timeUpdated = Int64(Date().timeIntervalSince1970) + 60
        stand.setFile(newer)
        await model.perform(.checkUpdates).value
        let second = try #require(model.updates.lastCheck)
        #expect(second.failure == nil && second.updateCount == 1 && model.updates.marks["100"]?.state == .update, "\(second)")
        #expect(fixture.entry("100")?.updateBadge == UpdateMark.updateBadge && fixture.entry("200")?.updateBadge == nil)
        #expect(model.message?.isError == false && model.message?.text == Text.updatesChecked(second) && model.updatesView.count == 1)
    }

    @Test func checkingTheSubscriptionsQueuesNewIdsAndMarksTheOnesThatLeft() async throws {
        let fixture = try await startedModel()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        try fixture.world.writeRow()
        try fixture.world.writeClientManifest(listed: ["100", "200", "2920000900"], installed: [])
        await model.perform(.checkSubscriptions).value
        let first = try #require(model.updates.subscriptionCheck)
        #expect(first.problem == nil && first.added.contains("2920000900") && first.queued.contains("2920000900"), "\(first)")
        #expect(model.message?.isError == false && model.message?.text == Text.subscriptionsChecked(first))
        // The new id waits for the client's download.
        #expect(model.downloadJobs.contains { $0.workshopID == "2920000900" }, "\(model.downloadJobs.map(\.workshopID))")
        // 200 leaves the client's list: the copy stays, marked.
        try fixture.world.writeClientManifest(listed: ["100", "2920000900"], installed: [])
        await model.perform(.checkSubscriptions).value
        let second = try #require(model.updates.subscriptionCheck)
        // The first look that misses an id is not believed yet (LibraryKit: a later look, at least
        // `clientAbsenceSeconds` on).
        #expect(second.problem == nil && second.awaitingConfirmation == ["200"] && second.left.isEmpty, "\(second)")
        fixture.world.clock.advance(11)
        await model.perform(.checkSubscriptions).value
        let third = try #require(model.updates.subscriptionCheck)
        #expect(third.problem == nil && third.left == ["200"] && third.unsubscribedWithCopy.contains("200") && model.message?.isError == false, "\(third)")
        #expect(FileManager.default.fileExists(atPath: fixture.folder("200")) && fixture.entry("200")?.clientNote == "отписано в Steam",
                "\(fixture.entry("200")?.clientNote ?? "no note")")
    }

    // Low: some refusals of «+» reached the owner in English.
    @Test func aRowThatExistsAlreadyIsRefusedInRussian() async throws {
        let stand = WorkshopStandIn(files: inventedFiles())
        let fixture = try await startedModel(catalog: stand.transport)
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        await model.perform(.exploreOpen).value
        await model.perform(.exploreAddRow(category: "keyword", value: "ocean", sort: nil)).value
        await model.perform(.exploreAddRow(category: "keyword", value: "ocean", sort: nil)).value
        #expect(model.message?.text == Text.exploreRowRefused("такой ряд уже есть"))
        #expect(Text.exploreRefusal(.other("the order of a row of this kind is one of most_recent")) == "эта сортировка не подходит для категории")
    }

    // Low: a usage error of applyProperties depended on whether the wallpapers ran.
    @Test func applyPropertiesWithoutAJSONObjectIsAUsageErrorAtOnce() {
        #expect(ControlCommand.parse(["-control", "applyProperties", "-properties", "notjson"]) == .usage(Text.controlUsage(Text.controlPropertiesNotJSON)))
        #expect(ControlCommand.parse(["-control", "applyProperties", "-properties", "RAW~({})~END"]) == .usage(Text.controlUsage(Text.controlPropertiesNotJSON)))
        #expect(ControlCommand.parse(["-control", "applyProperties", "-properties", "RAW~([1,2])~END"]) == .usage(Text.controlUsage(Text.controlPropertiesNotJSON)))
        #expect(ControlCommand.parse(["-control", "applyProperties", "-properties", #"RAW~({"rate":50})~END"#])
            == .command(ControlCommand(verb: .applyProperties, properties: #"{"rate":50}"#)))
    }

    // Low: the pictures folder grew with every «Открыть фоновое изображение».
    @Test func theSamePictureIsCopiedOnceAndCopiesNothingShowsGo() async throws {
        let fixture = try await startedModel()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        let folder = try fixture.sandbox.folder("pictures-in")
        let first = folder.appendingPathComponent("Закат.png")
        try Data([0x89, 0x50, 0x4E, 0x47, 1, 2, 3]).write(to: first)
        let second = folder.appendingPathComponent("Рассвет.png")
        try Data([0x89, 0x50, 0x4E, 0x47, 4, 5, 6]).write(to: second)
        func copies() -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: model.picturesDirectory.path)) ?? []).sorted() }
        await model.perform(.openPicture(first.path)).value
        await model.perform(.openPicture(first.path)).value
        #expect(copies().count == 1 && sent(fixture, "set").count >= 2)
        #expect(sent(fixture, "set").suffix(2).compactMap { $0["path"] as? String }.allSatisfy { $0.hasSuffix("Закат.png") })
        // Another picture replaces it on the display: the first copy is no longer shown and goes.
        await model.perform(.openPicture(second.path)).value
        #expect(copies().count == 1 && copies().first?.hasSuffix("Рассвет.png") == true, "\(copies())")
        // A picture the screensaver shows stays.
        let shownBySaver = try #require(sent(fixture, "set").last?["path"] as? String)
        fixture.agent.screensaver.source = .item(path: shownBySaver)
        await model.perform(.openPicture(first.path)).value
        #expect(copies().count == 2, "\(copies())")
    }

    // Low: the screensaver mode followed window-state.json, not the agent.
    @Test func theScreensaverSwitchFollowsTheAgentsScreensaver() async throws {
        let fixture = try await startedModel()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        #expect(model.screensaverGridView.matchesWallpaper && !model.windowState.screensaverSeparate)
        // Chosen earlier through «Заставка»: the agent's screensaver shows an item of its own.
        fixture.agent.screensaver.source = .item(path: fixture.folder("100"))
        await model.refresh(includeJob: false)
        await model.perform(.installedScreensaverMode(true)).value
        #expect(!model.screensaverGridView.matchesWallpaper && model.screensaverGridView.chosenKeys == ["100"])
        // A click on a tile is taken, not refused with the «Совпадает» hint.
        await model.perform(.screensaverChoose("300")).value
        #expect((sent(fixture, "set-screensaver").last?["screensaver"] as? [String: Any]).flatMap { ($0["source"] as? [String: Any])?["path"] as? String }
            == fixture.folder("300"))
    }

    // Medium (self-test): «Сбросить настройки» said «и так по умолчанию» after a change of the window's own.
    @Test func resetSettingsCountsTheWindowsOwnSettings() async throws {
        let fixture = try await startedModel()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        await model.perform(.setFadeTransition(false)).value
        await model.perform(.resetSettings).value
        #expect(model.windowState.fadeTransition && model.message?.text == Text.settingsReset(1))
    }

    // Missing bullet: a saved playlist and a profile get a hot key from the window.
    @Test func aPlaylistAndAProfileCanBeGivenAHotKey() async throws {
        let fixture = try await startedModel()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        _ = await model.perform(.apply(itemID: "100", display: nil)).value
        await model.perform(.saveProfile("Работа")).value
        #expect(model.hotkeysView.profiles == ["Работа"] && model.hotkeysView.note == Text.hotkeysAssignedNote)
        await model.perform(.setHotkey(Hotkey(action: .profile, keyCode: 18, modifiers: [.control, .option], value: "Работа", title: "Работа"))).value
        let sentKeys = fixture.agent.hotkeyObjects
        #expect(sentKeys.count == 1 && sentKeys[0]["action"] as? String == "profile" && sentKeys[0]["value"] != nil)
        #expect(model.hotkeysView.assigned.first?.value == "Работа" && model.hotkeysView.assigned.first?.keys == "⌃⌥1")
    }
}
