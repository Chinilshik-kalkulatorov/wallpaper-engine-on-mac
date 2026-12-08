import Foundation
import LibraryKit
import Testing
@testable import DriftglassCore

// The review of increment 11, round 1 (the window): one test per finding that was reproduced and
// fixed. The agent is the one in memory, the Steam client is a tree the tests write (invented
// ids), the Workshop is `WorkshopStandIn`, and what the window would open is recorded.

private func sets(_ agent: FakeAgent) -> [String] { agent.actions.filter { $0.contains("\"request\":\"set\"") } }

@MainActor
private func waitForHeldSet(_ agent: FakeAgent) async throws {
    for _ in 0..<400 where !agent.setIsHeld { try await Task.sleep(nanoseconds: 5_000_000) }
    #expect(agent.setIsHeld)
}

@Suite @MainActor struct ReviewElevenClickTests {
    /// «Отмена» while a `set` is under way and another click waits behind it: the waiting click
    /// is dropped, the `set` is awaited, and `restore` is the last request. (Before the fix the
    /// waiting click was sent after the restore and the display ended on it.)
    @Test func cancelWithAClickUnderWayRestoresLastAndSendsNothingAfterIt() async throws {
        let fixture = try ModelFixture()
        defer { fixture.sandbox.remove() }
        fixture.agent.refused = [:]
        fixture.agent.capabilities = ["snapshot", "mute"]
        _ = try fixture.agent.send(.set(path: fixture.folder("100"), display: nil, muted: true), timeout: 1)
        await fixture.model.start(startAgent: false)
        await fixture.model.takeSnapshot()
        #expect(fixture.model.snapshotTaken)
        fixture.agent.holdNextSet()
        fixture.model.tileClicked("300")
        try await waitForHeldSet(fixture.agent)
        fixture.model.tileClicked("200")
        #expect(fixture.model.clicksUnsettled)
        let cancel = fixture.model.perform(.cancelChanges)
        // The restore waits for the `set` that is under way: nothing new has been sent yet.
        try await Task.sleep(nanoseconds: 50_000_000)
        #expect(fixture.agent.actions.last == AgentRequest.set(path: fixture.folder("300"), display: nil, muted: true).line)
        // A click that arrives while «Отмена» works is not sent either.
        fixture.model.tileClicked("200")
        fixture.agent.releaseHeldSet()
        await cancel.value
        await fixture.model.waitUntilIdle()
        #expect(fixture.agent.actions == [AgentRequest.set(path: fixture.folder("100"), display: nil, muted: true).line,
                                          AgentRequest.snapshot(.take).line,
                                          AgentRequest.set(path: fixture.folder("300"), display: nil, muted: true).line,
                                          AgentRequest.snapshot(.restore).line])
        #expect(fixture.model.displays.first?.wallpaper?.source == fixture.folder("100"))
        #expect(fixture.model.message?.text == Text.changesCancelled && !fixture.model.clicksUnsettled)
        // After the window's «Отмена» a click works again (the close may have been held back).
        fixture.model.tileClicked("300")
        await fixture.model.waitUntilIdle()
        #expect(fixture.model.displays.first?.wallpaper?.source == fixture.folder("300"))
    }

    /// «ОК» (and the red button, and Steam's «ЗАКРЫТЬ») while a click waits: the tile clicked
    /// last is sent and answered first, then the snapshot is dropped.
    @Test func okSendsTheWaitingClickBeforeItLetsTheSnapshotGo() async throws {
        let fixture = try ModelFixture()
        defer { fixture.sandbox.remove() }
        fixture.agent.refused = [:]
        fixture.agent.capabilities = ["snapshot", "mute"]
        await fixture.model.start(startAgent: false)
        await fixture.model.takeSnapshot()
        fixture.agent.holdNextSet()
        fixture.model.tileClicked("100")
        try await waitForHeldSet(fixture.agent)
        fixture.model.tileClicked("300")
        let accept = fixture.model.perform(.acceptChanges)
        try await Task.sleep(nanoseconds: 50_000_000)
        #expect(!fixture.agent.actions.contains(AgentRequest.snapshot(.drop).line))
        fixture.agent.releaseHeldSet()
        await accept.value
        #expect(fixture.agent.actions == [AgentRequest.snapshot(.take).line,
                                          AgentRequest.set(path: fixture.folder("100"), display: nil, muted: true).line,
                                          AgentRequest.set(path: fixture.folder("300"), display: nil, muted: true).line,
                                          AgentRequest.snapshot(.drop).line])
        #expect(fixture.model.displays.first?.wallpaper?.source == fixture.folder("300") && !fixture.model.snapshotTaken)
        // Both wallpapers are in the history: nothing was cut short.
        #expect(Set(try fixture.world.history().map(\.key)) == ["100", "300"])
        // `settleClicks` is what a quit waits for; with nothing under way it returns at once.
        await fixture.model.settleClicks()
        #expect(!fixture.model.clicksUnsettled)
    }

    /// A double click is a click and then the second one: one `set`, however the two arrive.
    @Test func aDoubleClickSendsTheWallpaperOnce() async throws {
        let fixture = try ModelFixture()
        defer { fixture.sandbox.remove() }
        await fixture.model.start(startAgent: false)
        var answers: [Bool] = []
        // The second click while the `set` of the first is under way.
        fixture.agent.holdNextSet()
        fixture.model.tileClicked("100")
        try await waitForHeldSet(fixture.agent)
        fixture.model.activateTile("100") { answers.append($0) }
        fixture.agent.releaseHeldSet()
        await fixture.model.waitUntilIdle()
        #expect(sets(fixture.agent) == [AgentRequest.set(path: fixture.folder("100"), display: nil, muted: true).line] && answers == [true])
        // A slow pair: the first click has finished.
        fixture.model.tileClicked("100")
        await fixture.model.waitUntilIdle()
        fixture.model.activateTile("100") { answers.append($0) }
        await fixture.model.waitUntilIdle()
        #expect(sets(fixture.agent).count == 1 && answers == [true, true])
        // No click before it at all (the self-test, a tile of «Мастерская»): the `set` is sent here.
        fixture.model.activateTile("300") { answers.append($0) }
        await fixture.model.waitUntilIdle()
        #expect(sets(fixture.agent).count == 2 && answers == [true, true, true] && fixture.model.displays.first?.wallpaper?.source == fixture.folder("300"))
        // A wallpaper the agent refuses: the click's `set` failed, the second click does not load
        // it a second time, and the window is told not to close.
        fixture.model.tileClicked("200")
        fixture.model.activateTile("200") { answers.append($0) }
        await fixture.model.waitUntilIdle()
        #expect(sets(fixture.agent).count == 3 && answers.last == false && fixture.model.message?.isError == true)
        // A wallpaper the grid's filter hides (a tile of «Мастерская» whose files are here).
        var filter = LibraryFilter()
        filter.text = "Город"
        fixture.model.setFilter(filter)
        await fixture.model.waitUntilIdle()
        #expect(fixture.model.items.map(\.id) == ["200"])
        fixture.model.activateTile("100") { answers.append($0) }
        await fixture.model.waitUntilIdle()
        #expect(sets(fixture.agent).count == 4 && answers.last == true && fixture.model.displays.first?.wallpaper?.source == fixture.folder("100"))
        // Something that is not in the library at all.
        fixture.model.activateTile("nothing") { answers.append($0) }
        await fixture.model.waitUntilIdle()
        #expect(sets(fixture.agent).count == 4 && answers.last == false && fixture.model.message?.text == Text.itemGone)
    }

    /// The wallpapers answer only after the window opened (they were still starting): the first
    /// status that answers takes the snapshot, and «Отмена» works.
    @Test func theSnapshotIsTakenByTheFirstStatusThatAnswers() async throws {
        let fixture = try ModelFixture(agentRunning: false)
        defer { fixture.sandbox.remove() }
        fixture.agent.refused = [:]
        fixture.agent.capabilities = ["snapshot", "mute"]
        await fixture.model.start(startAgent: false)
        await fixture.model.takeSnapshot()
        #expect(!fixture.model.snapshotTaken && fixture.model.cancelBlocked == Text.cancelNeedsEngine && fixture.agent.actions.isEmpty)
        // The agent comes up (launchd, its menu) and shows what it had saved.
        fixture.agent.running = true
        _ = try fixture.agent.send(.set(path: fixture.folder("100"), display: nil, muted: true), timeout: 1)
        await fixture.model.refresh(includeJob: false)
        #expect(fixture.model.snapshotTaken && fixture.model.cancelBlocked == nil)
        #expect(fixture.agent.actions.filter { $0.contains("snapshot") } == [AgentRequest.snapshot(.take).line])
        // Further statuses take nothing again.
        await fixture.model.refresh(includeJob: false)
        #expect(fixture.agent.actions.filter { $0.contains("snapshot") }.count == 1)
        fixture.model.tileClicked("300")
        await fixture.model.waitUntilIdle()
        await fixture.model.perform(.cancelChanges).value
        #expect(fixture.model.displays.first?.wallpaper?.source == fixture.folder("100") && fixture.model.message?.text == Text.changesCancelled)
    }

    /// A snapshot is not taken once this window changed what a display shows: it would hold the
    /// changed state. «Отмена» then says what really happened, not that the wallpapers restarted.
    @Test func noSnapshotIsTakenAfterTheWindowChangedADisplay() async throws {
        let fixture = try ModelFixture()
        defer { fixture.sandbox.remove() }
        fixture.agent.refused = [:]
        fixture.agent.capabilities = ["snapshot", "mute"]
        await fixture.model.start(startAgent: false)
        // No window asked for a snapshot yet: a status takes none by itself.
        await fixture.model.refresh(includeJob: false)
        #expect(fixture.agent.actions.isEmpty)
        // Before the window asked, and before anything changed, «Отмена» has a third sentence.
        #expect(fixture.model.cancelBlocked == Text.cancelNotYetTaken)
        // The window opens while the wallpapers do not answer; they come up, and he clicks a
        // tile before the next regular status.
        fixture.agent.running = false
        await fixture.model.takeSnapshot()
        fixture.agent.running = true
        fixture.model.tileClicked("100")
        await fixture.model.waitUntilIdle()
        #expect(fixture.model.displays.first?.wallpaper?.source == fixture.folder("100"))
        await fixture.model.refresh(includeJob: false)
        #expect(!fixture.model.snapshotTaken && fixture.model.cancelBlocked == Text.cancelNotTaken)
        #expect(Set([Text.cancelNotTaken, Text.cancelNothingTaken, Text.cancelNotYetTaken]).count == 3 && !Text.cancelNotTaken.contains("запустились заново"))
        await fixture.model.perform(.cancelChanges).value
        // Nothing but the `take` that found no wallpapers was ever sent about the snapshot.
        #expect(fixture.agent.actions.filter { $0.contains("snapshot") } == [AgentRequest.snapshot(.take).line])
        #expect(fixture.model.displays.first?.wallpaper?.source == fixture.folder("100"))
        // A `set` that never reached the wallpapers changed nothing: the snapshot can still be taken.
        let late = try ModelFixture(agentRunning: false)
        defer { late.sandbox.remove() }
        late.agent.capabilities = ["snapshot"]
        await late.model.start(startAgent: false)
        await late.model.takeSnapshot()
        late.model.tileClicked("100")
        await late.model.waitUntilIdle()
        late.agent.running = true
        await late.model.refresh(includeJob: false)
        #expect(late.model.snapshotTaken)
        // An agent that restarted keeps its own sentence.
        _ = try late.agent.send(.snapshot(.drop), timeout: 1)
        await late.model.perform(.cancelChanges).value
        #expect(late.model.message?.text == Text.cancelNothingTaken && late.model.cancelBlocked == Text.cancelNothingTaken)
    }
}

@Suite @MainActor struct ReviewElevenUnsubscribeTests {
    /// No installed row, the wallpaper on the display, and the agent does not take it off: the
    /// copy stays (as «Удалить копию…» keeps it), and the message does not say «Копия удалена».
    @Test func unsubscribeKeepsTheCopyUnderAWallpaperTheAgentDoesNotTakeOff() async throws {
        let fixture = try ModelFixture()
        defer { fixture.sandbox.remove() }
        fixture.agent.refused = [:]
        await fixture.model.start(startAgent: false)
        await fixture.model.perform(.apply(itemID: "100", display: nil)).value
        fixture.agent.refusesStop = true
        await fixture.model.perform(.workshopUnsubscribe("100")).value
        #expect(fixture.model.displays.first?.wallpaper?.source == fixture.folder("100"))
        #expect(FileManager.default.fileExists(atPath: fixture.folder("100")) && fixture.entry("100")?.isPresent == true)
        let text = fixture.model.message?.text ?? ""
        #expect(fixture.model.message?.isError == true && text.contains("копия не удалена") && text.contains("«Удалить копию…»") && !text.contains("Копия удалена"))
        #expect(try fixture.world.service.store().subscription(workshopID: "100")?.state == .pendingUnsubscribe)
        // Once the agent lets go, «Удалить копию…» removes it as for any wallpaper.
        fixture.agent.refusesStop = false
        await fixture.model.perform(.removeItems(["100"])).value
        #expect(!FileManager.default.fileExists(atPath: fixture.folder("100")) && fixture.model.displays.first?.wallpaper == nil)
        // A wallpaper that is on no display still goes at once.
        await fixture.model.perform(.workshopUnsubscribe("300")).value
        #expect(!FileManager.default.fileExists(atPath: fixture.folder("300")) && fixture.model.message?.text.contains("Копия удалена.") == true)
        // Without a copy nothing is said about one.
        #expect(!Text.unsubscribed("X", copy: .none, playlists: 0, displays: 0, opened: true).contains("Копия"))
        #expect(Text.unsubscribed("X", copy: .goesWithSteam, playlists: 0, displays: 0, opened: true).contains("Копия уйдёт, когда Steam уберёт обои из подписок"))
        #expect(Text.unsubscribed("X", copy: .keptOnDisplay(goesWithSteam: true), playlists: 0, displays: 0, opened: true).contains("копия уйдёт, когда Steam уберёт"))
    }

    private func shownAgainAfterUnsubscribe() async throws -> ModelFixture {
        let fixture = try ModelFixture()
        fixture.agent.refused = [:]
        try fixture.world.writeRow()
        try fixture.world.writeClientManifest(listed: ["100", "300"], installed: [])
        await fixture.model.start(startAgent: false)
        await look(fixture.model)
        await fixture.model.perform(.apply(itemID: "100", display: nil)).value
        await fixture.model.perform(.workshopUnsubscribe("100")).value
        #expect(fixture.model.displays.first?.wallpaper == nil && fixture.entry("100")?.isPresent == true)
        // The tile is still there and he clicks it again.
        fixture.model.tileClicked("100")
        await fixture.model.waitUntilIdle()
        #expect(fixture.model.displays.first?.wallpaper?.source == fixture.folder("100"))
        // While Steam still lists the file nothing happens to the display or to the copy, and
        // his «Отписаться» stands.
        await look(fixture.model)
        fixture.world.clock.advance(30)
        await look(fixture.model)
        #expect(fixture.model.displays.first?.wallpaper?.source == fixture.folder("100") && fixture.entry("100")?.isPresent == true)
        #expect(try fixture.world.service.store().subscription(workshopID: "100")?.state == .pendingUnsubscribe)
        return fixture
    }

    /// He showed the wallpaper again after «Отписаться», then Steam dropped the file. The regular
    /// look does not delete the folder under the display: the display is cleared first, then the
    /// copy goes. (Before the fix the look's `syncClient` deleted the folder while it played.)
    @Test func theLookClearsTheDisplayBeforeTheCopyOfAnUnsubscribedWallpaperGoes() async throws {
        let fixture = try await shownAgainAfterUnsubscribe()
        defer { fixture.sandbox.remove() }
        try fixture.world.writeClientManifest(listed: ["300"], installed: [])
        await look(fixture.model)
        #expect(FileManager.default.fileExists(atPath: fixture.folder("100")))
        fixture.world.clock.advance(11)
        let stopsBefore = fixture.agent.actions.filter { $0 == AgentRequest.stop(display: 1).line }.count
        await look(fixture.model)
        #expect(fixture.agent.actions.filter { $0 == AgentRequest.stop(display: 1).line }.count == stopsBefore + 1)
        #expect(fixture.model.displays.first?.wallpaper == nil)
        #expect(!FileManager.default.fileExists(atPath: fixture.folder("100")) && fixture.entry("100")?.isPresent == false)
        #expect(fixture.model.message?.text == Text.unsubscribedCopiesRemoved(1) && fixture.model.message?.isError == false)
        // His own unsubscribing is not reported as Steam's doing.
        #expect(fixture.model.client?.unsubscribedInSteam.isEmpty == true)
    }

    /// The same, with an agent that does not clear the display: the copy stays, marked, and that
    /// is said; it can be removed with «Удалить копию…» later.
    @Test func aCopyTheAgentKeepsShowingStaysAndIsMarked() async throws {
        let fixture = try await shownAgainAfterUnsubscribe()
        defer { fixture.sandbox.remove() }
        try fixture.world.writeClientManifest(listed: ["300"], installed: [])
        await look(fixture.model)
        fixture.world.clock.advance(11)
        fixture.agent.refusesStop = true
        await look(fixture.model)
        #expect(fixture.model.displays.first?.wallpaper?.source == fixture.folder("100"))
        #expect(FileManager.default.fileExists(atPath: fixture.folder("100") + "/project.json") || FileManager.default.fileExists(atPath: fixture.folder("100")))
        let kept = try #require(fixture.entry("100"))
        #expect(kept.isPresent && kept.clientNote == "отписано в Steam" && !kept.isSubscribed)
        #expect(fixture.model.message?.isError == true && fixture.model.message?.text == Text.unsubscribedCopyKeptOnDisplay(["Океан"]))
        // Later looks leave it alone.
        fixture.world.clock.advance(60)
        await look(fixture.model)
        #expect(FileManager.default.fileExists(atPath: fixture.folder("100")))
        fixture.agent.refusesStop = false
        await fixture.model.perform(.removeItems(["100"])).value
        #expect(!FileManager.default.fileExists(atPath: fixture.folder("100")))
    }

    /// The service side alone: a `pending-unsubscribe` row of a wallpaper on a display is never
    /// deleted by the look, whatever the client's list says, and is `pending-unsubscribe` again
    /// afterwards while Steam still lists it.
    @Test func theLookShieldsWhatADisplayShows() throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        let world = LibraryWorld(sandbox: sandbox)
        let ocean = try world.videoItem("sources/100", title: "Океан")
        _ = world.service.importPaths([ocean.path])
        try world.writeRow()
        try world.writeClientManifest(listed: ["100"], installed: [])
        _ = world.service.steamLook(.statusOnly)
        let store = try world.service.store()
        _ = try world.service.unsubscribe(id: "100", removeCopyNow: false)
        var look = world.service.steamLook(.statusOnly, onDisplays: ["100"])
        #expect(try store.subscription(workshopID: "100")?.state == .pendingUnsubscribe && look.client?.heldOnDisplay == [])
        try world.writeClientManifest(listed: [], installed: [])
        look = world.service.steamLook(.statusOnly, onDisplays: ["100"])
        #expect(try store.subscription(workshopID: "100")?.state == .pendingUnsubscribe && look.client?.heldOnDisplay == [])
        world.clock.advance(11)
        look = world.service.steamLook(.statusOnly, onDisplays: ["100"])
        #expect(look.client?.heldOnDisplay == ["100"] && look.client?.removedCopies == [] && look.client?.unsubscribedInSteam == [])
        #expect(try store.item(key: "100")?.filesPresent == true && store.subscription(workshopID: "100")?.state == .unsubscribed)
        // Not on a display: the look removes the copy as before.
        let city = try world.videoItem("sources/300", title: "Stock")
        _ = world.service.importPaths([city.path])
        try world.writeClientManifest(listed: ["300"], installed: [])
        _ = world.service.steamLook(.statusOnly)
        _ = try world.service.unsubscribe(id: "300", removeCopyNow: false)
        try world.writeClientManifest(listed: [], installed: [])
        _ = world.service.steamLook(.statusOnly)
        world.clock.advance(11)
        look = world.service.steamLook(.statusOnly)
        #expect(look.client?.removedCopies == ["300"] && look.client?.heldOnDisplay == [])
        #expect(try store.item(key: "300")?.filesPresent == false)
    }
}

@Suite @MainActor struct SoundDefaultTests {
    private func playing() throws -> ModelFixture {
        let fixture = try ModelFixture()
        fixture.agent.refused = [:]
        // The product's default (rule 8 of increment 11), not the silent one of the other tests.
        fixture.model.soundDefault = .wallpaperEngine
        return fixture
    }

    @Test func theDefaultsAreTheContractsAndTheOldOne() {
        #expect(SoundDefault.wallpaperEngine == SoundDefault(on: true, volume: 0.5) && SoundDefault.wallpaperEngine.requestVolume == 0.5)
        #expect(SoundDefault.silent == SoundDefault(on: false, volume: 1) && SoundDefault.silent.requestVolume == nil)
        #expect(SoundDefault(on: true, volume: 7).volume == 1 && SoundDefault(on: true, volume: -1).volume == 0)
        let plain = AppModel.ApplyPlan(subject: nil, kind: .video, sound: .wallpaperEngine)
        #expect(!plain.muted && plain.defaultVolume == 0.5)
        let quiet = AppModel.ApplyPlan(subject: nil, kind: .video, sound: .silent)
        #expect(quiet.muted && quiet.defaultVolume == nil)
        #expect(OptionValues.defaults().volume == 1 && OptionValues.defaults(volume: 0.5).volume == 0.5 && OptionValues.agentDefaultVolume == 1)
    }

    /// Rule 8: a wallpaper without a saved choice plays, at volume 50; a saved choice is kept.
    @Test func aWallpaperWithoutASavedChoicePlaysAtVolumeFifty() async throws {
        let fixture = try playing()
        defer { fixture.sandbox.remove() }
        fixture.agent.capabilities = ["options", "mute"]
        await fixture.model.start(startAgent: false)
        #expect(fixture.model.soundDefault == .wallpaperEngine)
        fixture.model.tileClicked("100")
        await fixture.model.waitUntilIdle()
        let expected = try AgentRequest.set(path: fixture.folder("100"), display: nil, muted: false, properties: [:], allowNetwork: false,
                                            options: ["volume": .number(0.5)], engine: nil)
        #expect(fixture.agent.actions == [expected.line])
        #expect(fixture.agent.shownMuted == false && fixture.agent.optionsInForce.volume == 0.5)
        // The panel shows what plays: sound on, 50 %.
        await fixture.model.perform(.showSettings(itemID: "100")).value
        #expect(fixture.model.settingsView?.soundOn == true && fixture.model.settingsView?.playback.row(.volume)?.value == .number(0.5))
        // And the same for a wallpaper that is on no display.
        await fixture.model.perform(.showSettings(itemID: "300")).value
        #expect(fixture.model.settingsView?.soundOn == true && fixture.model.settingsView?.playback.row(.volume)?.value == .number(0.5))
        // Saved choices are kept: silent stays silent, a saved loudness is the one that is sent.
        _ = try fixture.world.service.changeSettings(key: "300") {
            $0.soundOn = false
            $0.options.volume = 0.8
        }
        fixture.model.tileClicked("300")
        await fixture.model.waitUntilIdle()
        let saved = try AgentRequest.set(path: fixture.folder("300"), display: nil, muted: true, properties: [:], allowNetwork: false,
                                         options: ["volume": .number(0.8)], engine: nil)
        #expect(fixture.agent.actions.last == saved.line)
        // An agent without `options` is told the sound only (its own loudness stands).
        let older = try playing()
        defer { older.sandbox.remove() }
        older.agent.capabilities = ["mute"]
        await older.model.start(startAgent: false)
        older.model.tileClicked("100")
        await older.model.waitUntilIdle()
        #expect(older.agent.actions == [AgentRequest.set(path: older.folder("100"), display: nil, muted: false).line])
        // The silent default of before names nothing: the request is the one of increments 3 to 10.
        older.model.soundDefault = .silent
        older.agent.capabilities = ["options", "mute"]
        await older.model.refresh(includeJob: false)
        older.model.tileClicked("300")
        await older.model.waitUntilIdle()
        #expect(older.agent.actions.last == AgentRequest.set(path: older.folder("300"), display: nil, muted: true).line)
    }

    /// The default loudness is not a choice to take back, and «Сбросить» goes back to it, not to
    /// the agent's own full volume.
    @Test func resettingTheLoudnessGoesBackToFifty() async throws {
        let fixture = try playing()
        defer { fixture.sandbox.remove() }
        fixture.agent.capabilities = ["options", "mute"]
        fixture.agent.clarified = true
        await fixture.model.start(startAgent: false)
        fixture.model.tileClicked("100")
        await fixture.model.waitUntilIdle()
        await fixture.model.perform(.showSettings(itemID: "100")).value
        // Named by the window itself, so there is nothing to reset yet.
        #expect(fixture.model.settingsView?.playback.canResetPropertyOptions == false)
        await fixture.model.perform(.resetOptions(itemID: "100", names: [.volume, .fps])).value
        #expect(fixture.model.message?.text == Text.optionsResetNothing)
        await fixture.model.perform(.setOption(itemID: "100", name: .volume, value: .number(0.9))).value
        #expect(fixture.agent.optionsInForce.volume == 0.9 && fixture.model.settingsView?.playback.canResetPropertyOptions == true)
        let before = fixture.agent.actions.count
        await fixture.model.perform(.resetOptions(itemID: "100", names: [.volume, .fps])).value
        let sent = Array(fixture.agent.actions.dropFirst(before))
        #expect(sent == [try AgentRequest.resetOptions([.fps], display: 1).line,
                         try AgentRequest.setOptions(["volume": .number(0.5)], display: 1).line], "\(sent)")
        #expect(fixture.agent.optionsInForce.volume == 0.5 && fixture.model.settingsView?.playback.row(.volume)?.value == .number(0.5))
        #expect(fixture.model.settingsView?.playback.canReset == false && fixture.model.message?.isError == false)
        #expect(try fixture.world.service.savedSettings(key: "100").options.volume == nil)
    }

    /// A playlist item and the screensaver's wallpaper get the same default.
    @Test func aPlaylistItemWithoutASavedChoicePlaysToo() async throws {
        let fixture = try playing()
        defer { fixture.sandbox.remove() }
        fixture.agent.capabilities = ["options", "mute", "playlist"]
        await fixture.model.start(startAgent: false)
        _ = try fixture.world.service.changeSettings(key: "300") { $0.soundOn = false }
        await fixture.model.perform(.createPlaylist("Вечер", adding: ["100", "300"])).value
        await fixture.model.perform(.assignPlaylist("Вечер", display: nil)).value
        let items = try #require(fixture.agent.playlistObject?["items"] as? [[String: Any]])
        let ocean = try #require(items.first { $0["key"] as? String == "100" })
        let stock = try #require(items.first { $0["key"] as? String == "300" })
        #expect(ocean["muted"] as? Bool == false && (ocean["options"] as? [String: Any])?["volume"] as? Double == 0.5)
        #expect(stock["muted"] as? Bool == true && (stock["options"] as? [String: Any])?["volume"] as? Double == 0.5)
    }
}

@Suite @MainActor struct PictureRequestTests {
    /// A loader a test opens by hand, as a paced request would be answered later.
    final class Gate: @unchecked Sendable {
        private let lock = NSLock()
        private var waiting: [String: CheckedContinuation<Bool, Never>] = [:]
        private var log: [String] = []
        private var cancelledLog: [String] = []
        var started: [String] { lock.withLock { log } }
        var cancelled: [String] { lock.withLock { cancelledLog } }

        func loader(_ key: String, value: Int?) -> PictureRequests<Int>.Loader {
            { [self] in
                let finished = await withTaskCancellationHandler {
                    await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
                        lock.withLock {
                            log.append(key)
                            waiting[key] = continuation
                        }
                        // Cancelled before it could wait: nobody else would let it go.
                        if Task.isCancelled { lock.withLock { waiting.removeValue(forKey: key) }?.resume(returning: false) }
                    }
                } onCancel: {
                    let held = lock.withLock { () -> CheckedContinuation<Bool, Never>? in
                        cancelledLog.append(key)
                        return waiting.removeValue(forKey: key)
                    }
                    held?.resume(returning: false)
                }
                if !finished { throw CancellationError() }
                return PictureRequests<Int>.Loaded(value)
            }
        }

        func open(_ key: String) {
            lock.withLock { waiting.removeValue(forKey: key) }?.resume(returning: true)
        }

        func waitUntilStarted(_ count: Int) async {
            for _ in 0..<400 where started.count < count { try? await Task.sleep(nanoseconds: 5_000_000) }
        }
    }

    private func settle(_ check: () -> Bool) async {
        for _ in 0..<400 where !check() { try? await Task.sleep(nanoseconds: 5_000_000) }
    }

    /// A cell that shows another tile, and a page he left: their pictures are no longer fetched,
    /// and a cancelled request is not a failed one.
    @Test func whatNobodyLooksAtIsNoLongerFetched() async {
        let requests = PictureRequests<Int>()
        let gate = Gate()
        var got: [String: Int?] = [:]
        var kept: [String: Int] = [:]
        requests.onLoaded = { key, value in kept[key] = value }
        let first = requests.ask("a", owner: "cell-1", load: gate.loader("a", value: 1)) { got["a"] = $0 }
        let second = requests.ask("b", owner: "cell-2", load: gate.loader("b", value: 2)) { got["b"] = $0 }
        // A second owner of the same picture starts nothing new.
        let shared = requests.ask("b", owner: "details", load: gate.loader("b", value: 2)) { got["b-details"] = $0 }
        #expect(first == .waiting && second == .waiting && shared == .waiting)
        await gate.waitUntilStarted(2)
        #expect(requests.pendingKeys == ["a", "b"] && requests.startedCount == 2 && requests.isPending("a"))
        // The cell is reused for another tile: its request is cancelled and never answered.
        requests.release(owner: "cell-1")
        await settle { gate.cancelled == ["a"] }
        #expect(gate.cancelled == ["a"] && requests.pendingKeys == ["b"] && requests.cancelledCount == 1)
        // One of two owners lets go: the request goes on for the other.
        requests.release(owner: "cell-2")
        #expect(requests.pendingKeys == ["b"])
        gate.open("b")
        await settle { got["b-details"] != nil }
        #expect(got["b-details"] == .some(2) && got["b"] == nil && got["a"] == nil && kept == ["b": 2] && requests.pendingCount == 0)
        // Cancelled is not failed: the picture is asked again when it is wanted again.
        #expect(requests.failedKeys.isEmpty)
        let again = requests.ask("a", owner: "cell-3", load: gate.loader("a", value: 1)) { got["a"] = $0 }
        #expect(again == .waiting)
        await gate.waitUntilStarted(3)
        gate.open("a")
        await settle { got["a"] != nil }
        #expect(got["a"] == .some(1) && kept["a"] == 1)
    }

    @Test func anotherPageCancelsThePageBeforeAndForgetsItsFailures() async {
        let requests = PictureRequests<Int>()
        let gate = Gate()
        var got: [String: Int?] = [:]
        for key in ["p1-a", "p1-b", "p1-c"] { requests.ask(key, owner: key, load: gate.loader(key, value: 1)) { got[key] = $0 } }
        requests.ask("full", owner: "details", load: gate.loader("full", value: 9)) { got["full"] = $0 }
        await gate.waitUntilStarted(4)
        // A picture that cannot be had is not asked again while the page shows.
        requests.ask("broken", owner: "x", load: { PictureRequests<Int>.Loaded(nil) }) { got["broken"] = $0 }
        await settle { requests.failedKeys == ["broken"] }
        #expect(got.keys.contains("broken") && got["broken"] == .some(nil))
        let refused = requests.ask("broken", owner: "x", load: { PictureRequests<Int>.Loaded(5) }) { _ in }
        #expect(refused == .failedEarlier)
        // He leafs on: only what the new page shows (and the selected file's picture) stays.
        requests.keepOnly(["p1-c", "p2-a"], andOf: "details")
        requests.forgetFailures()
        await settle { gate.cancelled.count == 2 }
        #expect(Set(gate.cancelled) == ["p1-a", "p1-b"] && requests.pendingKeys == ["p1-c", "full"] && requests.failedKeys.isEmpty)
        let retried = requests.ask("broken", owner: "x", load: { PictureRequests<Int>.Loaded(5) }) { got["broken"] = $0 }
        #expect(retried == .waiting)
        await settle { got["broken"] == .some(5) }
        #expect(got["broken"] == .some(5))
        gate.open("p1-c")
        gate.open("full")
        await settle { got["full"] != nil && got["p1-c"] != nil }
        #expect(got["p1-a"] == nil && got["p1-b"] == nil && got["p1-c"] == .some(1) && got["full"] == .some(9))
        // A request that was cancelled and asked again is answered by its second run only.
        requests.ask("again", owner: "o", load: gate.loader("again", value: 3)) { got["again-1"] = $0 }
        await settle { gate.started.filter { $0 == "again" }.count == 1 }
        requests.release(owner: "o")
        requests.ask("again", owner: "o", load: gate.loader("again", value: 4)) { got["again-2"] = $0 }
        await settle { gate.started.filter { $0 == "again" }.count == 2 }
        gate.open("again")
        await settle { got["again-2"] != nil }
        #expect(got["again-1"] == nil && got["again-2"] == .some(4))
    }
}

@Suite @MainActor struct ReviewElevenWordingTests {
    /// Everyday texts name the tabs, the sheet and the buttons that exist, and agree with «обои».
    @Test func noTextSendsHimToATabOrAButtonThatIsGone() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/DriftglassCore/Strings.swift")
        let source = try String(contentsOf: file, encoding: .utf8)
        // «Получение обоев» is a sheet under «Файл», the grid's tab is «Установлено».
        for stale in ["вкладка «Получение обоев»", "вкладке «Получение обоев»", "вкладке «Обои»", "вкладка «Обои»", "вкладку «Обои»",
                      "оставило бы агента", "\"запущен вручную, не через launchd\"", "launchd перезапустит его при сбое"] {
            #expect(!source.contains(stale), "Strings.swift still says: \(stale)")
        }
        // What the fallback pages of Steam offer is «Подписаться», not the list of before.
        for text in [Text.workshopNoSignIn, Text.workshopNoSteamLinks] {
            #expect(text.contains("«Подписаться»") && !text.contains("В список загрузки") && !text.contains("Скопировать команду"), "\(text)")
        }
        #expect(Text.sceneBaseReason(.missing)?.contains("«Файл → Получение обоев…», шаг 2") == true)
        #expect(Text.agentRefusal(code: "assets-missing", words: nil).contains("«Файл → Получение обоев…», шаг 2"))
        #expect(Text.playlistsEmpty.contains("вкладке «Установлено»") && Text.playlistItemsEmpty.contains("на вкладке «Установлено»"))
        #expect(Text.stepItemsText.contains("на вкладке «Установлено»"))
        // The line about the wallpapers' program agrees with «обои».
        #expect(Text.agentOutsideLaunchd == "запущены вручную, не через launchd" && Text.agentRestartRule == "launchd перезапустит их при сбое")
        #expect(Text.quitWaitsForUninstall.contains("оставило бы обои без задания") && !Text.quitWaitsForUninstall.lowercased().contains("агент"))
        // The header of the grid in the contract's words.
        #expect(Text.targetHeaderWords(number: 2) == "Монитор 2 · Выбрать монитор" && Text.targetHeaderWords(number: nil) == "Все мониторы · Выбрать монитор")
    }

    @Test func theHeaderSaysChooseMonitorOnlyWithSeveralDisplays() async throws {
        let fixture = try ModelFixture()
        defer { fixture.sandbox.remove() }
        fixture.agent.capabilities = ["layout"]
        await fixture.model.start(startAgent: false)
        #expect(fixture.model.targetHeaderWords == nil)
        var second = DisplayInfo(id: 2, name: "Second Display", pointWidth: 1920, pointHeight: 1080, playing: false, pauseReasons: [], wallpaper: nil, error: nil)
        second.uuid = "37D8832A-0000-0000-0000-000000000002"
        second.isMain = false
        fixture.agent.otherDisplays = [second]
        await fixture.model.refresh(includeJob: false)
        #expect(fixture.model.targetHeaderWords == "Монитор 1 · Выбрать монитор")
        await fixture.model.perform(.setTargetDisplay(nil)).value
        #expect(fixture.model.targetHeaderWords == "Все мониторы · Выбрать монитор")
        // A choice a build of round 1 left in the file is moved into the library once.
        let other = try ModelFixture()
        defer { other.sandbox.remove() }
        try Data(#"{"browser.lastselectedmonitor":"37D8832A-0000-0000-0000-000000000002","workshop.opensteampageonsubscribe":false}"#.utf8)
            .write(to: other.sandbox.paths.windowState)
        let model = AppModel(paths: other.sandbox.paths, transport: other.agent, jobs: other.jobs, library: other.world.service, pollInterval: 0.01, startTimeout: 0.3)
        other.agent.otherDisplays = [second]
        await model.start(startAgent: false)
        #expect(model.targetDisplay == 2 && model.windowState.openSteamPageOnSubscribe == false)
        #expect(try other.world.service.browserValue(WindowState.monitorKey) == "37D8832A-0000-0000-0000-000000000002")
        let file = try String(contentsOf: other.sandbox.paths.windowState, encoding: .utf8)
        #expect(!file.contains("browser.lastselectedmonitor") && file.contains("workshop.opensteampageonsubscribe"))
        // The library's value wins over a file from then on.
        try other.world.service.setBrowserValue(WindowState.monitorKey, "all")
        let again = AppModel(paths: other.sandbox.paths, transport: other.agent, jobs: other.jobs, library: other.world.service, pollInterval: 0.01, startTimeout: 0.3)
        await again.start(startAgent: false)
        #expect(again.targetDisplay == nil && again.targetHeaderWords == "Все мониторы · Выбрать монитор")
    }
}

@Suite @MainActor struct ReviewElevenSmallTests {
    private func files() -> [WorkshopBrowseItem] {
        (1...65).map { number in
            WorkshopStandIn.file(String(2_940_000_000 + number), "Invented \(number)", tags: ["Scene", "Everyone", "Wallpaper", "Nature", "1920 x 1080"])
        }
    }

    private func fixture(_ stand: WorkshopStandIn) throws -> ModelFixture {
        let fixture = try ModelFixture(items: false, catalog: stand.transport)
        fixture.model.workshopSearchDelay = 0.01
        fixture.model.workshopSaveDelay = 0.01
        return fixture
    }

    /// The heart of a tile he tries and takes back leaves no record and no wanted list behind.
    @Test func aHeartTakenBackLeavesNothingInTheLibrary() async throws {
        let stand = WorkshopStandIn(files: files())
        let fixture = try fixture(stand)
        defer { fixture.sandbox.remove() }
        await fixture.model.start(startAgent: false)
        await fixture.model.perform(.workshopOpen).value
        let store = try fixture.world.service.store()
        let id = "2940000001"
        await fixture.model.perform(.workshopFavourite([id], true)).value
        #expect(fixture.entry(id)?.isFavourite == true && fixture.model.workshop.tile(id)?.mark.favourite == true)
        #expect(try store.wantedLists().map(\.name) == ["browser"])
        await fixture.model.perform(.workshopFavourite([id], false)).value
        #expect(fixture.entry(id) == nil && fixture.model.workshop.tile(id)?.mark.favourite == false && fixture.model.workshop.tile(id)?.mark.known == false)
        #expect(try store.item(key: id) == nil && store.wantedLists().isEmpty && store.browserValue("browser.heartrecords") == nil)
        // A record something else holds stays: a subscription asked for meanwhile…
        let subscribed = "2940000002"
        await fixture.model.perform(.setOpenSteamPageOnSubscribe(false)).value
        await fixture.model.perform(.workshopFavourite([subscribed], true)).value
        await fixture.model.perform(.workshopSubscribe([subscribed])).value
        await fixture.model.perform(.workshopFavourite([subscribed], false)).value
        #expect(fixture.entry(subscribed) != nil && fixture.entry(subscribed)?.isFavourite == false)
        // …and a record he had before the heart (the download list of before, another list).
        try fixture.world.want("2940000003", title: "Из списка")
        await fixture.model.perform(.reloadLibraryQuietly).value
        await fixture.model.perform(.workshopFavourite(["2940000003"], true)).value
        await fixture.model.perform(.workshopFavourite(["2940000003"], false)).value
        #expect(fixture.entry("2940000003") != nil)
        _ = try fixture.world.service.addBrowserItem(id: "2940000004", title: "В списке вкладки")
        await fixture.model.perform(.workshopFavourite(["2940000004", "2940000005"], true)).value
        await fixture.model.perform(.workshopFavourite(["2940000004", "2940000005"], false)).value
        #expect(try store.item(key: "2940000004") != nil && store.item(key: "2940000005") == nil)
        // (The file he subscribed to above is still on that list; the one only the heart made is not.)
        #expect(try store.wantedItems(list: "browser").map(\.workshopID) == ["2940000002", "2940000004"])
    }

    /// «Удалить…»: a helper that took the launch entry back but left `oslist` as it was is not
    /// reported as «как у Valve».
    @Test func aRowThatWasOnlyPartlyUndoneIsSaidSo() async throws {
        let world = try UninstallWorld()
        defer { world.sandbox.remove() }
        let helper = FakeRowHelper()
        helper.answer(.status, patched: true, steamRunning: false, result: "ok")
        helper.answer(.unpatch, patched: false, result: "unpatched", detail: "no record and no backup of the patch: common/oslist was left as it is")
        var target = world.target()
        target.rowHelper = helper
        let report = await Uninstaller.perform(target, includeLibrary: false)
        #expect(report.completed, "\(report.failure ?? "")")
        #expect(!report.lines.contains(Text.uninstallRowUnpatched))
        let line = try #require(report.lines.first { $0.contains("возвращена не целиком") })
        #expect(line.contains("осталась с macOS") && line.contains("common/oslist was left as it is") && !line.contains("как у Valve"))
        // The helper's word alone keeps the old sentence; with a detail the words carry it.
        #expect(Text.steamRowResult("unpatched", detail: nil) == "кнопка выключена, запись как у Valve")
        #expect(Text.steamRowResult("unpatched", detail: "oslist kept").contains("oslist kept"))
        #expect(Text.steamRowResult("patched", detail: "anything") == "кнопка включена")
    }

    /// «Подписаться» after «Отписаться», before Steam dropped the file: the subscription simply
    /// stays, and no page is opened (there is nothing to click in Steam).
    @Test func aChangeOfMindAfterUnsubscribeOpensNothing() async throws {
        let fixture = try ModelFixture()
        defer { fixture.sandbox.remove() }
        fixture.agent.refused = [:]
        try fixture.world.writeRow()
        try fixture.world.writeClientManifest(listed: ["100"], installed: [])
        await fixture.model.start(startAgent: false)
        await look(fixture.model)
        await fixture.model.perform(.workshopUnsubscribe("100")).value
        #expect(fixture.recorder.opened.count == 1)
        #expect(fixture.model.message?.text.contains("Копия уйдёт, когда Steam уберёт обои из подписок") == true)
        await fixture.model.perform(.workshopSubscribe(["100"])).value
        #expect(fixture.recorder.opened.count == 1 && fixture.model.message?.text == Text.subscriptionKept(count: 1) && fixture.model.message?.isError == false)
        #expect(try fixture.world.service.store().subscription(workshopID: "100")?.state == .subscribed)
        // A wallpaper that is here but that Steam does not list: its page is opened, for his click.
        await fixture.model.perform(.workshopSubscribe(["300"])).value
        #expect(fixture.recorder.opened.count == 2 && fixture.model.message?.text == Text.subscribeAlreadyHere(count: 1))
        // «Отписаться» from a file without a copy says nothing about a copy.
        await fixture.model.perform(.setOpenSteamPageOnSubscribe(false)).value
        await fixture.model.perform(.workshopSubscribe(["2940000077"])).value
        await fixture.model.perform(.workshopUnsubscribe("2940000077")).value
        #expect(fixture.model.message?.text.contains("Копия") == false && fixture.model.message?.text.contains("копия") == false)
    }

    /// A stored filter with 18+ on and the age question unanswered (the Windows transfer can
    /// bring it): the box shows off, as the query excludes the rating.
    @Test func aGatedRatingShowsOffUntilTheAgeQuestionIsAnswered() async throws {
        let stand = WorkshopStandIn(files: files())
        let fixture = try fixture(stand)
        defer { fixture.sandbox.remove() }
        var stored = WorkshopFilter.defaults
        stored.set("Mature", in: .rating, on: true)
        try fixture.world.service.saveWorkshopFilter(stored)
        await fixture.model.start(startAgent: false)
        await fixture.model.perform(.workshopOpen).value
        func box(_ tag: String) -> Bool? {
            fixture.model.workshopFilterPanel.sections.first { $0.group == .rating }?.boxes.first { $0.tag == tag }?.on
        }
        #expect(fixture.model.workshop.filter.isOn("Mature", in: .rating) && !fixture.model.workshop.ageGateConfirmed)
        #expect(box("Mature") == false && box("Everyone") == true && stand.browseQueries.last?.excludedTags.contains("Mature") == true)
        // A click on the box asks the question; the answer shows it on.
        await fixture.model.perform(.workshopFilterBox(group: "ratingtags", tag: "Mature", on: true)).value
        #expect(fixture.model.workshop.ageQuestion == AgeQuestion(tag: "Mature"))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let day = calendar.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: 12)) ?? Date()
        fixture.model.today = { day }
        await fixture.model.perform(.workshopAgeAnswer(year: 1990, month: 1, day: 1)).value
        await fixture.model.waitUntilIdle()
        #expect(box("Mature") == true && stand.browseQueries.last?.excludedTags.contains("Mature") == false)
        #expect(WorkshopFilterPanel(stored).sections.first { $0.group == .rating }?.boxes.first { $0.tag == "Mature" }?.on == true)
    }

    /// A key in the search box and then a page button inside the 650 ms: the button belongs to
    /// the text of before, so the new text starts at page 1.
    @Test func aPageButtonPressedWhileASearchWaitsAsksNothing() async throws {
        let stand = WorkshopStandIn(files: files())
        let fixture = try fixture(stand)
        defer { fixture.sandbox.remove() }
        await fixture.model.start(startAgent: false)
        await fixture.model.perform(.workshopOpen).value
        fixture.model.workshopSearchDelay = 0.2
        let asked = stand.browseQueries.count
        let search = fixture.model.perform(.workshopSearch("Invented"))
        try await Task.sleep(nanoseconds: 30_000_000)
        await fixture.model.perform(.workshopPage(2)).value
        #expect(stand.browseQueries.count == asked && fixture.model.workshop.page == 1)
        await search.value
        #expect(stand.browseQueries.count == asked + 1 && stand.browseQueries.last?.page == 1 && stand.browseQueries.last?.searchText == "Invented")
        // Once the search has gone, the pager works as before.
        await fixture.model.perform(.workshopPage(2)).value
        #expect(stand.browseQueries.last?.page == 2 && fixture.model.workshop.page == 2)
    }
}
