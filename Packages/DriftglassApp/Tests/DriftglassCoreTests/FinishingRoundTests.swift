import Foundation
import Testing
@testable import DriftglassCore

// The app side of "Increment 4, finishing round: contract" (docs/02-architecture.md): the rule
// `clicks` behind its own capability, the library following the agent for the sound of a playlist
// item (and the window still winning over a status that is older than its own change), and the
// launchd job of a self-test run carrying the agent's hidden-window hook.

let finishingRound = incrementFour + ["clicks"]

@Suite struct FinishingRoundReplyTests {
    @Test func theNewFieldsOfAStatusAreRead() throws {
        let line = #"""
        {"ok":true,"state":{"version":2,"pid":7,"level":"desktop-2 (test hook)","capabilities":["rules","clicks","playlist"],
         "rules":{"onBattery":"keep","lowPowerMode":"keep","fps":30,"sceneScale":1,"pauseWhenCovered":true,"clicks":false},
         "displays":[{"id":1,"name":"D","playing":true,"pauseReasons":[],
           "wallpaper":{"source":"/l/items/100","kind":"web","title":"T","muted":false,"playlistKey":"100",
                        "renderer":{"web":{"clickEvents":3}}},
           "playlist":{"name":"Вечер","count":2,"index":0,"key":"100"}}]}}
        """#.replacingOccurrences(of: "\n", with: " ")
        let state = try #require(try AgentReply.parse(line: line).state)
        #expect(state.can("clicks") && state.rules?.clicks == false && state.rules?[.clicks] == .bool(false))
        #expect(state.displays.first?.wallpaper?.playlistKey == "100" && state.displays.first?.wallpaper?.muted == false)
        #expect(state.level == "desktop-2 (test hook)")
    }

    @Test func anAgentOfBeforeReportsNoneOfThem() throws {
        let line = #"{"ok":true,"state":{"version":2,"pid":7,"capabilities":["rules"],"rules":{"onBattery":"keep","fps":30},"displays":[{"id":1,"wallpaper":{"source":"/a","kind":"video","title":"T","muted":true,"playlistKey":""}}]}}"#
        let state = try #require(try AgentReply.parse(line: line).state)
        #expect(!state.can("clicks") && state.rules?.clicks == nil && state.rules?[.clicks] == nil && state.level == nil)
        // An empty key is no key.
        #expect(state.displays.first?.wallpaper?.playlistKey == nil)
    }
}

@Suite @MainActor struct ClicksRuleTests {
    @Test func theRuleTakesTrueOrFalseAndHasItsOwnCapability() {
        #expect(AgentRules.accepted(.clicks, .bool(false)) == .bool(false) && AgentRules.accepted(.clicks, .bool(true)) == .bool(true))
        #expect(AgentRules.accepted(.clicks, .string("on")) == nil && AgentRules.accepted(.clicks, .number(1)) == nil)
        #expect(AgentRules.Name.clicks.capability == "clicks")
        // Every other rule comes with `rules` alone.
        // Increment 6 adds the rule `audio` with the capability of that name.
        #expect(AgentRules.Name.allCases.filter { $0.capability != nil } == [.clicks, .audio])
        // The sheet shows it after the rules of increment 4; the sound has a section of its own.
        #expect(AgentRules.Name.allCases.suffix(2) == [.clicks, .audio] && AgentRules.Name.allCases.count == 7)
    }

    @Test func theWordingIsRussianAndSaysWhatAClickOnAnIconDoes() {
        #expect(Text.ruleLabel(.clicks) == "Передавать обоям щелчки по рабочему столу")
        #expect(Text.ruleClicksNote.contains("Щелчок по значку на рабочем столе тоже доходит до обоев"))
        #expect(Text.ruleChanged(.clicks, .bool(false)) == "Правило «Передавать обоям щелчки по рабочему столу»: нет.")
        #expect(Text.ruleNotInAgent(.clicks) == Text.clicksNotInAgent && Text.ruleNotInAgent(.fps) == Text.rulesNotInAgent)
        #expect(Text.clicksNotInAgent == "Эта версия не передаёт обоям щелчки по рабочему столу.")
    }

    @Test func anAgentWithoutTheCapabilityKeepsTheSwitchDisabledWithTheReason() async throws {
        let fixture = try await fourFixture()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        let view = model.rulesView
        #expect(view.enabled && view.reason == nil && view.blocked[.clicks] == Text.clicksNotInAgent && view.rules.clicks == nil)
        #expect(view.reason(for: .clicks) == Text.clicksNotInAgent)
        // The rules of increment 4 are untouched by that.
        #expect(AgentRules.Name.allCases.filter { $0 != .clicks && $0 != .audio }.allSatisfy { view.reason(for: $0) == nil })
        // Nothing of the feature is sent to such an agent.
        await model.execute(.setRule(name: .clicks, value: .bool(false)))
        #expect(model.message?.text == Text.clicksNotInAgent && model.message?.isError == true)
        #expect(fixture.agent.lines(named: "set-rules").isEmpty)
    }

    @Test func anAgentWithTheCapabilityGetsTheRule() async throws {
        let fixture = try await fourFixture(capabilities: finishingRound)
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        // The contract's default is true.
        #expect(model.rulesView.blocked[.clicks] == nil && model.rulesView.rules.clicks == true && model.rulesView.reason(for: .clicks) == nil)
        await model.execute(.setRule(name: .clicks, value: .bool(false)))
        #expect(fixture.agent.lines(named: "set-rules") == [#"{"request":"set-rules","rules":{"clicks":false}}"#])
        #expect(model.rulesView.rules.clicks == false && model.message?.text == Text.ruleChanged(.clicks, .bool(false)) && model.message?.isError == false)
        await model.execute(.setRule(name: .clicks, value: .bool(true)))
        #expect(model.rulesView.rules.clicks == true)
        // A value that is no switch is refused before anything is sent.
        await model.execute(.setRule(name: .clicks, value: .string("yes")))
        #expect(model.message?.text == Text.ruleRefused(.clicks) && fixture.agent.lines(named: "set-rules").count == 2)
    }

    @Test func theReasonOfARuleFollowsTheWholeSheetThenItsCapabilityThenWhatIsReported() {
        let rules = AgentRules(onBattery: "keep", fps: 30)
        let off = RulesView(rules: rules, enabled: false, reason: Text.rulesNeedAgent)
        #expect(AgentRules.Name.allCases.allSatisfy { off.reason(for: $0) == Text.rulesNeedAgent })
        var on = RulesView(rules: rules, enabled: true, reason: nil)
        on.blocked = [.clicks: Text.clicksNotInAgent]
        #expect(on.reason(for: .onBattery) == nil && on.reason(for: .fps) == nil)
        #expect(on.reason(for: .sceneScale) == Text.ruleNotReported && on.reason(for: .clicks) == Text.clicksNotInAgent)
        // An agent that lists the capability and still reports no value: said as that.
        on.blocked = [:]
        #expect(on.reason(for: .clicks) == Text.ruleNotReported)
    }

    @Test func noAgentAndAnAgentWithoutRulesBlockNoRuleOnItsOwn() async throws {
        let old = try await fourFixture(capabilities: incrementThree)
        defer { old.sandbox.remove() }
        #expect(old.model.rulesView.blocked.isEmpty && old.model.rulesView.reason(for: .clicks) == Text.rulesNotInAgent)
        await old.model.execute(.setRule(name: .clicks, value: .bool(false)))
        #expect(old.model.message?.text == Text.rulesNotInAgent && old.agent.actions.isEmpty)
        old.agent.running = false
        await old.model.refresh(includeJob: false)
        #expect(old.model.rulesView.blocked.isEmpty && old.model.rulesView.reason(for: .clicks) == Text.rulesNeedAgent)
    }
}

@Suite struct SoundFollowRuleTests {
    func display(_ id: UInt32, playlist: String?, key: String?, muted: Bool?) -> DisplayInfo {
        var wallpaper = WallpaperInfo(source: "/l/items/\(key ?? "x")", kind: "video", title: "T", muted: muted)
        wallpaper.playlistKey = key
        var info = DisplayInfo(id: id, name: "D\(id)", pointWidth: 10, pointHeight: 10, playing: true, pauseReasons: [], wallpaper: wallpaper, error: nil)
        if let playlist { info.playlist = PlaylistStatus(name: playlist, count: 2, index: 0, key: key) }
        return info
    }

    let library = [PlaylistInfo(name: "Вечер", items: [.init(key: "100", title: "A", kind: .video, isPresent: true),
                                                         .init(key: "300", title: "B", kind: .video, isPresent: true)])]

    @Test func onlyWallpapersOfLibraryPlaylistsAreReported() {
        // The name is compared as the library compares it.
        #expect(SoundFollow.reports(displays: [display(1, playlist: "вечер ", key: "100", muted: false)], playlists: library) == ["100": false])
        // A wallpaper that was set on its own names no key.
        #expect(SoundFollow.reports(displays: [display(1, playlist: nil, key: nil, muted: false)], playlists: library).isEmpty)
        #expect(SoundFollow.reports(displays: [display(1, playlist: "Вечер", key: nil, muted: false)], playlists: library).isEmpty)
        // A playlist the library does not hold, and a key the library playlist does not hold.
        #expect(SoundFollow.reports(displays: [display(1, playlist: "Чужой", key: "100", muted: false)], playlists: library).isEmpty)
        #expect(SoundFollow.reports(displays: [display(1, playlist: "Вечер", key: "999", muted: false)], playlists: library).isEmpty)
        // A key without a playlist on the display.
        #expect(SoundFollow.reports(displays: [display(1, playlist: nil, key: "100", muted: false)], playlists: library).isEmpty)
        // An agent that does not say whether the wallpaper is muted.
        #expect(SoundFollow.reports(displays: [display(1, playlist: "Вечер", key: "100", muted: nil)], playlists: library).isEmpty)
        #expect(SoundFollow.reports(displays: [], playlists: library).isEmpty)
    }

    @Test func twoDisplaysThatAgreeCountAndTwoThatDisagreeSayNothing() {
        let same = [display(1, playlist: "Вечер", key: "100", muted: true), display(2, playlist: "Вечер", key: "100", muted: true)]
        #expect(SoundFollow.reports(displays: same, playlists: library) == ["100": true])
        let split = [display(1, playlist: "Вечер", key: "100", muted: true), display(2, playlist: "Вечер", key: "100", muted: false),
                     display(3, playlist: "Вечер", key: "300", muted: false)]
        #expect(SoundFollow.reports(displays: split, playlists: library) == ["300": false])
        #expect(SoundFollow.displays(showing: "100", displays: split, playlists: library).map(\.id) == [1, 2])
        #expect(SoundFollow.displays(showing: "100", displays: [display(1, playlist: "Чужой", key: "100", muted: true)], playlists: library).isEmpty)
    }

    @Test func aWindowChoiceWinsOverEveryStatusAskedForBeforeItSettled() {
        // No choice of the window: the agent decides.
        #expect(SoundFollow.mayFollow(nil, sentAt: 0))
        // Still open (the action is under way, or no agent has answered since): the window wins.
        #expect(!SoundFollow.mayFollow(WindowSoundChoice(on: true, settledAt: nil), sentAt: 99))
        // Settled at 5: a status asked for at 4 may be older than the change, one asked for at 5 or later is newer.
        let settled = WindowSoundChoice(on: true, settledAt: 5)
        #expect(!SoundFollow.mayFollow(settled, sentAt: 4) && SoundFollow.mayFollow(settled, sentAt: 5) && SoundFollow.mayFollow(settled, sentAt: 6))
    }

    @Test func theLibraryValueIsComparedAsTheSoundItMeans() {
        // No saved choice is silent: an agent that reports muted agrees, one that reports sound differs.
        #expect(!SoundFollow.differs(savedSoundOn: nil, agentMuted: true, defaultOn: false) && SoundFollow.differs(savedSoundOn: nil, agentMuted: false, defaultOn: false))
        // Rule 8 of increment 11: no saved choice means "it plays", so a muted report is news.
        #expect(SoundFollow.differs(savedSoundOn: nil, agentMuted: true, defaultOn: true) && !SoundFollow.differs(savedSoundOn: nil, agentMuted: false, defaultOn: true))
        for defaultOn in [false, true] {
            #expect(!SoundFollow.differs(savedSoundOn: true, agentMuted: false, defaultOn: defaultOn) && SoundFollow.differs(savedSoundOn: true, agentMuted: true, defaultOn: defaultOn))
            #expect(!SoundFollow.differs(savedSoundOn: false, agentMuted: true, defaultOn: defaultOn) && SoundFollow.differs(savedSoundOn: false, agentMuted: false, defaultOn: defaultOn))
        }
    }
}

@Suite @MainActor struct SoundFollowModelTests {
    /// A playlist of the library with the wallpapers 100 and 300, playing on the display, 100 showing.
    func playing() async throws -> ModelFixture {
        let fixture = try await fourFixture(capabilities: finishingRound)
        await fixture.model.execute(.createPlaylist("Вечер", adding: ["100", "300"]))
        await fixture.model.execute(.assignPlaylist("Вечер", display: 1))
        #expect(fixture.model.displays.first?.wallpaper?.playlistKey == "100" && fixture.model.displays.first?.wallpaper?.muted == true)
        return fixture
    }

    func soundOn(_ fixture: ModelFixture, _ key: String) throws -> Bool? { try fixture.world.service.savedSettings(key: key).soundOn }

    func muted(_ line: String?) throws -> Bool? { try sentObject(line)["muted"] as? Bool }

    /// Waits, without blocking the main actor, until the held status has been answered.
    func waitUntilHeld(_ agent: FakeAgent) async {
        for _ in 0..<400 where !agent.statusIsHeld { try? await Task.sleep(nanoseconds: 5_000_000) }
    }

    // The agent changed it, then a status: the library follows.
    @Test func theLibraryTakesTheSoundTheOwnerChoseInTheAgentsMenu() async throws {
        let fixture = try await playing()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        await model.execute(.showSettings(itemID: "100"))
        #expect(try soundOn(fixture, "100") == nil && model.settingsView?.soundOn == false)
        let before = fixture.agent.actions
        let said = model.message

        fixture.agent.menuSound(on: true)
        await model.poll(includeJob: false)
        // The library has the agent's value, and the panel shows it.
        #expect(try soundOn(fixture, "100") == true && model.soundFollowed == 1)
        #expect(model.settingsView?.soundOn == true && model.settingsSubject?.saved.soundOn == true)
        // Nothing was sent to the agent for it, no playlist is due for another handover, and
        // the look at the agent stayed silent.
        #expect(fixture.agent.actions == before && model.playlistsToResend.isEmpty && model.message == said)
        // The other wallpaper of the playlist is untouched.
        #expect(try soundOn(fixture, "300") == nil)

        // The next handover of the playlist keeps that choice (the gap of increment 4).
        await model.execute(.addToPlaylist("Вечер", keys: ["200"]))
        let items = try sentObject(fixture.agent.lines(named: "set-playlist").last)["playlist"] as? [String: Any]
        let sent = (items?["items"] as? [[String: Any]] ?? []).first { $0["key"] as? String == "100" }
        #expect(sent?["muted"] as? Bool == false && fixture.agent.shownMuted == false)

        // The same status again changes nothing and asks the library nothing new.
        await model.poll(includeJob: false)
        #expect(try soundOn(fixture, "100") == true && model.soundFollowed == 1)
        // Back off in the menu: followed again.
        fixture.agent.menuSound(on: false)
        await model.execute(.refresh)
        #expect(try soundOn(fixture, "100") == false && model.soundFollowed == 2 && model.settingsView?.soundOn == false)
        #expect(fixture.agent.lines(named: "mute").isEmpty)
    }

    @Test func theWallpaperThatIsNotInThePanelIsFollowedAsWell() async throws {
        let fixture = try await playing()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        await model.execute(.showSettings(itemID: "300"))
        fixture.agent.menuSound(on: true)
        await model.poll(includeJob: false)
        #expect(try soundOn(fixture, "100") == true && model.settingsSubject?.key == "300" && model.settingsView?.soundOn == false)
        // When the panel turns to it, it shows what the library took.
        await model.execute(.playlistNext(display: 1))
        await model.execute(.showSettings(itemID: "100"))
        #expect(model.displaysShowing(folder: fixture.folder("100")).isEmpty && model.settingsView?.soundOn == true)
    }

    // The window changed it, then a status that was asked for before: the window wins.
    @Test func aWindowChoiceWinsOverAStatusThatWasAskedForBeforeIt() async throws {
        let fixture = try await playing()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        // A status is asked for and answered (wallpaper 100, muted), but its reply is still on its way.
        fixture.agent.holdNextStatus()
        let late = Task { await model.poll(includeJob: false) }
        await waitUntilHeld(fixture.agent)
        #expect(fixture.agent.statusIsHeld)

        // Meanwhile the owner turns the sound on in the window.
        await model.execute(.setItemSound(itemID: "100", on: true))
        #expect(try soundOn(fixture, "100") == true && fixture.agent.shownMuted == false)
        #expect(try muted(fixture.agent.lines(named: "mute").last) == false && fixture.agent.lines(named: "mute").count == 1)

        // Now the old status arrives: it still says "muted". The library keeps the window's choice.
        fixture.agent.releaseHeldStatus()
        await late.value
        #expect(model.displays.first?.wallpaper?.muted == true, "the model holds the late status for a moment")
        #expect(try soundOn(fixture, "100") == true && model.soundFollowed == 0)

        // A status asked for afterwards agrees with the library; nothing flips, nothing is sent.
        await model.poll(includeJob: false)
        #expect(try soundOn(fixture, "100") == true && model.displays.first?.wallpaper?.muted == false && model.soundFollowed == 0)
        #expect(fixture.agent.lines(named: "mute").count == 1)

        // And the agent's menu is followed again from then on.
        fixture.agent.menuSound(on: false)
        await model.poll(includeJob: false)
        #expect(try soundOn(fixture, "100") == false && model.soundFollowed == 1 && fixture.agent.lines(named: "mute").count == 1)
    }

    @Test func theSwitchOfADisplayRowWinsOverALateStatusToo() async throws {
        let fixture = try await playing()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        fixture.agent.holdNextStatus()
        let late = Task { await model.execute(.refresh) }
        await waitUntilHeld(fixture.agent)
        await model.execute(.sound(display: 1, on: true))
        #expect(try soundOn(fixture, "100") == true)
        fixture.agent.releaseHeldStatus()
        await late.value
        #expect(try soundOn(fixture, "100") == true && model.soundFollowed == 0)
        await model.poll(includeJob: false)
        #expect(try soundOn(fixture, "100") == true && model.soundFollowed == 0 && fixture.agent.shownMuted == false)
    }

    // The agent changed it, a status showed that, and then the window changes it back: one direction after the other.
    @Test func theWindowChangesWhatTheLibraryTookFromTheAgent() async throws {
        let fixture = try await playing()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        fixture.agent.menuSound(on: true)
        await model.poll(includeJob: false)
        #expect(try soundOn(fixture, "100") == true)
        await model.execute(.setItemSound(itemID: "100", on: false))
        #expect(try soundOn(fixture, "100") == false && fixture.agent.shownMuted == true)
        await model.poll(includeJob: false)
        await model.poll(includeJob: false)
        #expect(try soundOn(fixture, "100") == false && model.soundFollowed == 1 && fixture.agent.lines(named: "mute").count == 1)
    }

    @Test func aWallpaperSetOnItsOwnAndAPlaylistTheLibraryDoesNotHoldAreNotFollowed() async throws {
        let fixture = try await fourFixture(capabilities: finishingRound)
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        // A single wallpaper: the agent names no playlist key.
        await model.execute(.apply(itemID: "100", display: nil))
        fixture.agent.menuSound(on: true)
        await model.poll(includeJob: false)
        #expect(try soundOn(fixture, "100") == nil && model.displays.first?.wallpaper?.muted == false && model.soundFollowed == 0)
        // A playlist that was deleted in the library keeps playing at the agent: no longer one of the library.
        await model.execute(.createPlaylist("Вечер", adding: ["100", "300"]))
        await model.execute(.assignPlaylist("Вечер", display: 1))
        await model.execute(.deletePlaylist("Вечер"))
        #expect(model.displays.first?.playlist?.name == "Вечер" && model.playlists.isEmpty)
        fixture.agent.menuSound(on: true)
        await model.poll(includeJob: false)
        #expect(try soundOn(fixture, "100") == nil && model.displays.first?.wallpaper?.playlistKey == "100" && model.soundFollowed == 0)
    }

    @Test func anAgentWithoutPlaylistsIsNotFollowed() async throws {
        // No playlist, no key: whatever the menu of such an agent does stays with the agent.
        let fixture = try await fourFixture(capabilities: incrementThree)
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        await model.execute(.apply(itemID: "100", display: nil))
        fixture.agent.menuSound(on: true)
        await model.poll(includeJob: false)
        #expect(try soundOn(fixture, "100") == nil && model.soundFollowed == 0)
    }

    // The playlist moved on to the very wallpaper between the application's last status and the
    // handover: the agent leaves a showing wallpaper untouched, so the window's choice is not in
    // force there. It is delivered when the action ends, instead of being taken back later.
    @Test func aChoiceThatMissedAWallpaperThatJustCameUpIsDeliveredNotTakenBack() async throws {
        let fixture = try await playing()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        fixture.agent.playlistMovesOnBefore = "set-playlist"
        await model.execute(.setItemSound(itemID: "300", on: true))
        // 300 came up with the sound of before; the handover did not touch it; `mute` did.
        #expect(model.displays.first?.wallpaper?.playlistKey == "300" && fixture.agent.shownMuted == false)
        #expect(fixture.agent.actions.suffix(2).map { $0.contains("set-playlist") ? "set-playlist" : $0 } == ["set-playlist", #"{"display":1,"muted":false,"request":"mute"}"#])
        #expect(try soundOn(fixture, "300") == true)
        await model.poll(includeJob: false)
        await model.poll(includeJob: false)
        #expect(try soundOn(fixture, "300") == true && model.soundFollowed == 0 && fixture.agent.lines(named: "mute").count == 1)
    }

    // A choice made while no agent answered: the agent that answers next plays its saved copy
    // with the old sound. The window's choice is handed over, not overwritten.
    @Test func aChoiceMadeWhileNoAgentAnsweredWinsWhenOneAnswersAgain() async throws {
        let fixture = try await playing()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        fixture.agent.running = false
        await model.poll(includeJob: false)
        #expect(model.agent == .notRunning)
        await model.execute(.setItemSound(itemID: "100", on: true))
        #expect(try soundOn(fixture, "100") == true && model.message?.text == Text.itemSoundChanged(true, displays: 0) && model.message?.isError == false)
        // Looks at an agent that is away change nothing and keep the playlist due.
        await model.poll(includeJob: false)
        #expect(model.playlistsToResend == ["Вечер"] && model.windowSound["100"] == WindowSoundChoice(on: true, settledAt: nil))
        let handovers = fixture.agent.lines(named: "set-playlist").count

        // The agent is back with what it had saved: wallpaper 100, muted.
        fixture.agent.running = true
        await model.poll(includeJob: false)
        #expect(try soundOn(fixture, "100") == true && model.soundFollowed == 0)
        // It got the playlist as the library holds it now, and `mute` for the wallpaper that shows.
        #expect(fixture.agent.lines(named: "set-playlist").count == handovers + 1 && model.playlistsToResend.isEmpty)
        #expect(try muted(fixture.agent.lines(named: "mute").last) == false && fixture.agent.shownMuted == false)
        #expect(model.message?.text == Text.playlistResent(displays: 1))
        await model.poll(includeJob: false)
        #expect(try soundOn(fixture, "100") == true && model.soundFollowed == 0 && fixture.agent.lines(named: "mute").count == 1)
        // Settled: the menu is followed again.
        fixture.agent.menuSound(on: false)
        await model.poll(includeJob: false)
        #expect(try soundOn(fixture, "100") == false && model.soundFollowed == 1)
    }

    @Test func aPlaylistThatChangedWhileNoAgentAnsweredIsHandedOverWhenOneAnswers() async throws {
        let fixture = try await playing()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        fixture.agent.running = false
        await model.poll(includeJob: false)
        await model.execute(.addToPlaylist("Вечер", keys: ["200"]))
        #expect(model.playlistsToResend == ["Вечер"])
        let handovers = fixture.agent.lines(named: "set-playlist").count
        fixture.agent.running = true
        await model.poll(includeJob: false)
        #expect(fixture.agent.lines(named: "set-playlist").count == handovers + 1 && model.playlistsToResend.isEmpty)
        #expect(model.displays.first?.playlist?.count == 3 && model.displays.first?.playlist?.key == "100")
        // An agent that plays no playlists has nothing to be handed: what is due is dropped.
        let old = try await fourFixture(capabilities: incrementThree)
        defer { old.sandbox.remove() }
        await old.model.execute(.createPlaylist("Вечер", adding: ["100"]))
        await old.model.execute(.addToPlaylist("Вечер", keys: ["300"]))
        await old.model.poll(includeJob: false)
        #expect(old.model.playlistsToResend.isEmpty && old.agent.actions.isEmpty)
    }
}

@Suite struct SelfTestJobTests {
    func paths(overridden: Bool) -> AppPaths {
        AppPaths(supportDirectory: URL(fileURLWithPath: "/tmp/dg-x", isDirectory: true), isOverridden: overridden,
                 loginAgentsDirectory: URL(fileURLWithPath: "/tmp/dg-x/LaunchAgents", isDirectory: true))
    }

    @Test func theJobOfASelfTestRunCarriesTheHiddenWindowHook() throws {
        let job = AgentJobDescription.make(paths: paths(overridden: true), agentPath: "/a/driftglass-agent", label: "local.driftglass.agent.dev-1", hiddenWindows: true)
        #expect(job.environment == ["DRIFTGLASS_TEST_HIDDEN_WINDOW": "1"])
        let read = try #require(try PropertyListSerialization.propertyList(from: job.data(), format: nil) as? [String: Any])
        #expect(read["EnvironmentVariables"] as? [String: String] == ["DRIFTGLASS_TEST_HIDDEN_WINDOW": "1"])
        // With the restart rule the hook stays (launchd starts a killed agent with it again).
        var ruled = job
        ruled.restartOnFailure = true
        #expect(ruled.propertyList["EnvironmentVariables"] as? [String: String] == ["DRIFTGLASS_TEST_HIDDEN_WINDOW": "1"] && ruled.propertyList["KeepAlive"] != nil)
        #expect(job.arguments == ["--runtime-dir", "/tmp/dg-x", "--no-status-item"])
    }

    @Test func noOtherJobCarriesIt() {
        // A run that is no self-test, in a throw-away directory or in the real one.
        let plain = AgentJobDescription.make(paths: paths(overridden: true), agentPath: "/a/driftglass-agent", label: "local.driftglass.agent.dev-1")
        #expect(plain.environment.isEmpty && plain.propertyList["EnvironmentVariables"] == nil)
        let real = AgentJobDescription.make(paths: paths(overridden: false), agentPath: "/a/driftglass-agent", label: JobLabel.real)
        #expect(real.environment.isEmpty && real.propertyList["EnvironmentVariables"] == nil && real.arguments.isEmpty)
        // Even when it is asked for: never the real directory, never the real label.
        let asked = AgentJobDescription.make(paths: paths(overridden: false), agentPath: "/a/driftglass-agent", label: JobLabel.real, hiddenWindows: true)
        #expect(asked.environment.isEmpty && asked.propertyList["EnvironmentVariables"] == nil)
        let label = AgentJobDescription.make(paths: paths(overridden: true), agentPath: "/a/driftglass-agent", label: JobLabel.real, hiddenWindows: true)
        #expect(label.environment.isEmpty)
        #expect(AgentJobDescription(label: "l", program: "/a", arguments: [], logPath: "/log").propertyList["EnvironmentVariables"] == nil)
    }
}
