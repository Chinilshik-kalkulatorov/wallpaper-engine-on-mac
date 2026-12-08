import Foundation
import Testing
@testable import AgentCore

/// Round 2 of 1.0.0 through the agent and its socket (docs/02-architecture.md, "Increment 11
/// contract", round 2): `stop-play`, `playback-rules`, `playlist-modes`, `catalogue`, `quality`
/// and a preset's files and folders reaching a page.
///
/// Every agent is a test agent (`DRIFTGLASS_TEST_HIDDEN_WINDOW=1`, a throw-away run-time
/// directory): nothing of it can be seen or heard. What the rules look at comes from the test
/// hooks (`conditions`, `occlusion`, `power`), never from the owner's screen, his applications or
/// his sound; the clocks are the test's.
@Suite("Round 2 through the agent", .serialized, .showsWindows)
struct RoundTwoEndToEndTests {
    func sceneAgent(_ extra: [String: String] = [:]) throws -> TestAgent {
        let environment = ["DRIFTGLASS_SCENEHOST_MIRAGE": TestBinaries.testHost.path, "DRIFTGLASS_SCENE_ENGINE": "mirage",
                           "DRIFTGLASS_TEST_HOOKS": "1", "DRIFTGLASS_TEST_CLOCK": "manual", "DRIFTGLASS_TEST_POWER": "ac"]
        let agent = try TestAgent(environment: environment.merging(extra) { $1 })
        agent.setEnvironment("DRIFTGLASS_ASSETS", try agent.makeAssets().path)
        return agent
    }

    func near(_ value: Double?, _ expected: Double, within tolerance: Double = 0.001) -> Bool {
        guard let value else { return false }
        return abs(value - expected) <= tolerance
    }

    func hosts(of agent: TestAgent) async -> [Int32] { await TestAgent.children(of: agent.pid, matching: "scenehost") }

    func hostsGone(_ agent: TestAgent) async -> Bool {
        for _ in 0..<60 {
            if await hosts(of: agent).isEmpty { return true }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        return false
    }

    func playing(_ agent: TestAgent, timeout: TimeInterval = 20) async throws -> TestAgent.Answer {
        let (met, answer) = try await agent.waitForStatus(timeout: timeout) { $0.display?.playing == true && $0.scene?.host == "running" }
        #expect(met, "the wallpaper does not play: \(String(describing: answer.display?.pauseReasons)) \(String(describing: answer.wallpaper?.unloaded))")
        return answer
    }

    // MARK: stop-play

    @Test func stopPlaybackUnloadsTheWallpaperAndKeepsItChosenUntilPlay() async throws {
        let agent = try sceneAgent()
        try await agent.start(["--no-restore"])
        let first = try TestWallpapers.patternScene(in: agent.runtime, name: "first")
        let second = try TestWallpapers.patternScene(in: agent.runtime, name: "second")
        #expect(try await agent.status().reply.state.capabilities?.contains("stop-play") == true)
        #expect(try await agent.request(["set", first.path]).reply.ok)
        _ = try await playing(agent)

        // Windows «stop»: nothing plays, nothing is loaded, the choice stays.
        #expect(try await agent.request(["stop-playback"]).reply.ok)
        var (met, answer) = try await agent.waitForStatus { $0.wallpaper?.stopped == "user" }
        #expect(met, "\(String(describing: answer.wallpaper))")
        #expect(answer.wallpaper?.source == first.path && answer.wallpaper?.renderer == nil, "chosen, and no renderer")
        #expect(answer.display?.pauseReasons == ["stopped"] && answer.display?.playing == false)
        #expect(answer.wallpaper?.unloaded?.contains("stop-playback") == true)
        #expect(answer.display?.windowVisible == false, "the system wallpaper shows, not a black window")
        #expect(await hostsGone(agent), "the scene host is gone")
        #expect(try PersistedState.load(from: agent.runtime.appendingPathComponent("agent-state.json")).all?.path == first.path)
        // The menu offers to go on.
        let menu = try #require(try agent.hook("menu")["menu"] as? [[String: Any]])
        #expect(menu.contains { $0["action"] as? String == "resume" } && !menu.contains { $0["action"] as? String == "pause" })
        // A second stop changes nothing; properties and options are taken for when it plays.
        #expect(try await agent.request(["stop-playback"]).reply.ok)
        #expect(try await agent.request(["set-properties", "topleft=0 0 1"]).reply.ok)

        // «play»: loaded again, with what was set meanwhile.
        #expect(try await agent.request(["play"]).reply.ok)
        answer = try await playing(agent)
        #expect(answer.wallpaper?.stopped == nil && answer.wallpaper?.unloaded == nil && answer.display?.windowVisible == true)
        #expect(answer.wallpaper?.properties?.first { $0.name == "topleft" }?.value == .string("0 0 1"))
        // `play` also ends a pause; `resume` does not end a stop.
        #expect(try await agent.request(["pause"]).reply.ok)
        #expect(try await agent.request(["play"]).reply.ok)
        _ = try await playing(agent)
        #expect(try await agent.request(["stop-playback"]).reply.ok)
        (met, answer) = try await agent.waitForStatus { $0.wallpaper?.stopped == "user" }
        #expect(met)
        #expect(try await agent.request(["resume"]).reply.ok)
        try await Task.sleep(nanoseconds: 400_000_000)
        #expect(try await agent.status().wallpaper?.stopped == "user", "resume ends a pause, not a stop")
        // The menu's «Возобновить» ends it.
        try agent.hook("menu-click", ["action": "resume"])
        _ = try await playing(agent)

        // A wallpaper the owner sets while playback is stopped is a wish to see it.
        #expect(try await agent.request(["stop-playback"]).reply.ok)
        (met, _) = try await agent.waitForStatus { $0.wallpaper?.stopped == "user" }
        #expect(met)
        #expect(try await agent.request(["set", second.path]).reply.ok)
        answer = try await playing(agent)
        #expect(answer.wallpaper?.source == second.path && answer.display?.pauseReasons == [])
        // The old `stop` is still «Удалить обои».
        #expect(try await agent.request(["stop"]).reply.ok)
        #expect(try await agent.status().wallpaper == nil)
        // Nothing to stop: no error, as for pause.
        #expect(try await agent.request(["stop-playback"]).reply.ok)
        #expect(try await agent.request(["play"]).reply.ok)
        let unknown = try await agent.request(["stop-playback", "--display", "4242"])
        #expect(!unknown.reply.ok && unknown.reply.code == "no-display")
        await agent.quit()
    }

    // MARK: playback-rules

    @Test func theRulesHoldMuteAndStopAndAMuteComesBackAfterFiveSeconds() async throws {
        let agent = try sceneAgent()
        try await agent.start(["--no-restore"])
        let scene = try TestWallpapers.patternScene(in: agent.runtime)
        var answer = try await agent.status()
        #expect(answer.reply.state.capabilities?.contains("playback-rules") == true)
        #expect(answer.reply.state.capabilities?.contains("other-audio") == AgentRules.otherAudioSupported)
        #expect(answer.reply.state.rules == AgentRules() && answer.reply.state.windowAppOpen == false)
        #expect(try await agent.request(["set", scene.path, "--sound"]).reply.ok)
        answer = try await playing(agent)
        #expect(answer.display?.playback == PlaybackRuleState(conditions: DisplayConditions(), outcome: RuleOutcome(), muted: false))

        // whenFocused: run by default; pause holds with a reason of its own.
        try agent.hook("conditions", ["focused": true])
        #expect(try await agent.status().display?.playing == true, "«Продолжать работу» is the default")
        #expect(try await agent.request(["set-rules", "whenFocused=pause"]).reply.ok)
        var (met, held) = try await agent.waitForStatus { $0.display?.pauseReasons == ["app-focused"] }
        #expect(met && held.display?.playback?.conditions.focused == true && held.wallpaper?.renderer != nil, "\(String(describing: held.display))")
        try agent.hook("conditions", ["focused": false])
        _ = try await playing(agent)

        // mute: at once, and back 5 s after the condition ended (the test's clock).
        #expect(try await agent.request(["set-rules", "whenFocused=mute"]).reply.ok)
        try agent.hook("conditions", ["focused": true])
        (met, held) = try await agent.waitForStatus { $0.wallpaper?.mutedByRule == true }
        #expect(met && held.wallpaper?.muted == false && held.display?.playing == true, "silenced, its own switch untouched, and it plays on")
        #expect(held.display?.playback?.mutedBy == ["whenFocused"] && held.display?.playback?.muted == true)
        try agent.hook("conditions", ["focused": false])
        try agent.hook("clock", ["advance": 4.5])
        try await Task.sleep(nanoseconds: 300_000_000)
        answer = try await agent.status()
        #expect(answer.wallpaper?.mutedByRule == true && answer.display?.playback?.mutedBy == [] && answer.display?.playback?.muted == true,
                "4.5 s after the condition ended the sound is still off")
        try agent.hook("clock", ["advance": 0.6])
        (met, held) = try await agent.waitForStatus { $0.wallpaper?.mutedByRule == nil }
        #expect(met && held.display?.playback?.muted == false && held.wallpaper?.muted == false, "back after 5 s")
        #expect(agent.log.contains("silenced by the rules (whenFocused)") && agent.log.contains("no rule silences the wallpaper any more"))
        // The owner's own switch while a rule mutes is kept for afterwards.
        try agent.hook("conditions", ["focused": true])
        (met, _) = try await agent.waitForStatus { $0.wallpaper?.mutedByRule == true }
        #expect(try await agent.request(["mute"]).reply.ok)
        #expect(try await agent.status().wallpaper?.muted == true)
        #expect(try await agent.request(["unmute"]).reply.ok)
        try agent.hook("conditions", ["focused": false])
        try agent.hook("clock", ["advance": 6])
        (met, _) = try await agent.waitForStatus { $0.wallpaper?.mutedByRule == nil && $0.wallpaper?.muted == false }
        #expect(met)
        #expect(try await agent.request(["set-rules", "whenFocused=null"]).reply.ok)

        // audioOutput off silences at once and on gives the sound back at once.
        #expect(try await agent.request(["set-rules", "audioOutput=false"]).reply.ok)
        (met, _) = try await agent.waitForStatus { $0.wallpaper?.mutedByRule == true }
        #expect(met)
        #expect(try await agent.request(["set-rules", "audioOutput=true"]).reply.ok)
        (met, _) = try await agent.waitForStatus { $0.wallpaper?.mutedByRule == nil }
        #expect(met)

        // whenFullscreen: pause by default.
        try agent.hook("conditions", ["fullscreen": true])
        (met, held) = try await agent.waitForStatus { $0.display?.pauseReasons == ["fullscreen"] }
        #expect(met && held.wallpaper?.renderer != nil && held.wallpaper?.stopped == nil)
        #expect(try await agent.request(["set-rules", "whenFullscreen=run"]).reply.ok)
        _ = try await playing(agent)
        try agent.hook("conditions", ["fullscreen": false])
        #expect(try await agent.request(["set-rules", "whenFullscreen=null"]).reply.ok)

        // whenCovered stop: the renderer is unloaded, the choice kept, the window stays where it
        // is (it is what tells the agent that the cover is gone).
        #expect(try await agent.request(["set-rules", "whenCovered=stop"]).reply.ok)
        #expect(try await agent.status().reply.state.rules?.pauseWhenCovered == true)
        try agent.hook("occlusion", ["covered": true])
        (met, held) = try await agent.waitForStatus { $0.wallpaper?.stopped == "rule: whenCovered" }
        #expect(met, "\(String(describing: held.wallpaper?.unloaded)) \(String(describing: held.display?.playback))")
        #expect(held.wallpaper?.source == scene.path && held.wallpaper?.renderer == nil && held.display?.pauseReasons == ["occluded"])
        #expect(held.display?.playback?.stoppedBy == ["whenCovered"] && held.display?.windowVisible == true)
        #expect(await hostsGone(agent))
        try agent.hook("occlusion", ["covered": false])
        answer = try await playing(agent)
        #expect(answer.wallpaper?.stopped == nil && answer.wallpaper?.unloaded == nil)

        // «Stop is off while the window app is open»: held like a pause, nothing unloaded.
        try agent.hook("conditions", ["windowApp": true])
        try agent.hook("occlusion", ["covered": true])
        (met, held) = try await agent.waitForStatus { $0.display?.pauseReasons == ["occluded"] }
        #expect(met && held.reply.state.windowAppOpen == true)
        try await Task.sleep(nanoseconds: 500_000_000)
        held = try await agent.status()
        #expect(held.wallpaper?.renderer != nil && held.wallpaper?.stopped == nil && held.display?.playback?.stopHeldBack == ["whenCovered"],
                "\(String(describing: held.display?.playback))")
        // The window closes while the desktop is still covered: now the rule stops.
        try agent.hook("conditions", ["windowApp": false])
        (met, held) = try await agent.waitForStatus { $0.wallpaper?.stopped == "rule: whenCovered" }
        #expect(met && held.reply.state.windowAppOpen == false)
        try agent.hook("occlusion", ["covered": false])
        _ = try await playing(agent)
        #expect(try await agent.request(["set-rules", "whenCovered=null"]).reply.ok)

        // onBattery stop: unloaded, and the window ordered out so that the desktop is not black.
        #expect(try await agent.request(["set-rules", "onBattery=stop"]).reply.ok)
        try agent.hook("power", ["battery": true])
        (met, held) = try await agent.waitForStatus { $0.wallpaper?.stopped == "rule: onBattery" }
        #expect(met && held.display?.pauseReasons == ["battery"] && held.display?.windowVisible == false && held.wallpaper?.renderer == nil,
                "\(String(describing: held.display))")
        try agent.hook("power", ["battery": false])
        answer = try await playing(agent)
        #expect(answer.display?.windowVisible == true)
        // The rule's stop ends while the owner's own pause still holds: the wallpaper is loaded
        // again for its picture (no black desktop) and stays paused.
        #expect(try await agent.request(["pause"]).reply.ok)
        try agent.hook("power", ["battery": true])
        (met, held) = try await agent.waitForStatus { $0.wallpaper?.stopped == "rule: onBattery" && $0.display?.windowVisible == false }
        #expect(met && held.display?.pauseReasons == ["user", "battery"], "\(String(describing: held.display?.pauseReasons))")
        try agent.hook("power", ["battery": false])
        (met, held) = try await agent.waitForStatus(timeout: 20) { $0.wallpaper?.renderer != nil && $0.wallpaper?.stopped == nil && $0.display?.windowVisible == true }
        #expect(met && held.display?.pauseReasons == ["user"] && held.display?.playing == false && held.wallpaper?.unloaded == nil,
                "\(String(describing: held.wallpaper?.unloaded)) \(String(describing: held.display?.pauseReasons))")
        #expect(try await agent.request(["resume"]).reply.ok)
        _ = try await playing(agent)
        #expect(try await agent.request(["set-rules", "onBattery=null"]).reply.ok)

        // whenOtherAudio, in a build that has it: from the hook only (a test agent never reads
        // other programs' sound).
        if AgentRules.otherAudioSupported {
            #expect(agent.log.contains("other programs' sound is not read by this agent"))
            #expect(try await agent.request(["set-rules", "whenOtherAudio=pause"]).reply.ok)
            try agent.hook("conditions", ["otherAudio": true])
            (met, held) = try await agent.waitForStatus { $0.display?.pauseReasons == ["other-audio"] }
            #expect(met && held.display?.playback?.conditions.otherAudio == true)
            #expect(try await agent.request(["set-rules", "whenOtherAudio=mute"]).reply.ok)
            (met, held) = try await agent.waitForStatus { $0.wallpaper?.mutedByRule == true && $0.display?.playing == true }
            #expect(met && held.display?.playback?.mutedBy == ["whenOtherAudio"])
            try agent.hook("conditions", ["otherAudio": false])
            try agent.hook("clock", ["advance": 5.1])
            (met, _) = try await agent.waitForStatus { $0.wallpaper?.mutedByRule == nil }
            #expect(met)
        } else {
            let refused = try await agent.request(["status"])
            #expect(refused.reply.state.rules?.whenOtherAudio == .run)
            #expect(try agent.raw(#"{"request":"set-rules","rules":{"whenOtherAudio":"mute"}}"#)["code"] as? String == "bad-request")
        }
        // The rules are saved and come back.
        #expect(try await agent.request(["set-rules", "whenFocused=pause", "whenDisplayAsleep=stop", "audioGain=120", "audioThreshold=2",
                                         "msaa=x4", "textureResolution=half"]).reply.ok)
        await agent.quit()
        try await agent.start(["--no-restore"])
        let rules = try #require(try await agent.status().reply.state.rules)
        #expect(rules.whenFocused == .pause && rules.whenDisplayAsleep == .stop && rules.audioGain == 120 && rules.audioThreshold == 2
            && rules.msaa == .x4 && rules.textureResolution == .half)
        let audio = try await agent.status().reply.state.audio
        #expect(audio?.gain == 120 && audio?.threshold == 2 && audio?.shapes == ["web"])
        await agent.quit()
    }

    // MARK: restore, and the rule safeMode

    @Test func restoreShowsWhatASkippedRestoreLeftOutAndSafeModeOffNeverSkips() async throws {
        let agent = try sceneAgent()
        try await agent.start()
        let scene = try TestWallpapers.patternScene(in: agent.runtime)
        #expect(try await agent.request(["set", scene.path]).reply.ok)
        _ = try await playing(agent)
        // Without a skipped restore the request changes nothing.
        #expect(try await agent.request(["restore"]).reply.ok)

        // Two abnormal ends within a minute of starting: the third start shows nothing.
        await agent.killHard()
        try await agent.start()
        _ = try await playing(agent)
        await agent.killHard()
        try await agent.start()
        try await Task.sleep(nanoseconds: 1_500_000_000)
        var answer = try await agent.status()
        #expect(answer.reply.state.restoreSkipped != nil && answer.wallpaper == nil, "\(String(describing: answer.reply.state.restoreSkipped))")
        // «Безопасный запуск», «ОК»: the saved wallpaper is shown now.
        answer = try await agent.request(["restore"])
        #expect(answer.reply.ok && answer.reply.state.restoreSkipped == nil)
        answer = try await playing(agent)
        #expect(answer.wallpaper?.source == scene.path)
        #expect(agent.log.contains("restore: showing the saved wallpapers now"))

        // safeMode off («Защита от сбоев»): the same two abnormal ends, and the start restores.
        #expect(try await agent.request(["set-rules", "safeMode=false"]).reply.ok)
        await agent.killHard()
        try await agent.start()
        _ = try await playing(agent)
        await agent.killHard()
        try await agent.start()
        answer = try await playing(agent)
        #expect(answer.reply.state.restoreSkipped == nil && answer.reply.state.rules?.safeMode == false)
        await agent.quit()
    }

    // MARK: catalogue

    func writeCatalogue(_ agent: TestAgent, _ text: String, mode: Int = 0o600) throws {
        let temporary = agent.runtime.appendingPathComponent("agent-catalog.json.tmp")
        try Data(text.utf8).write(to: temporary)
        try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: temporary.path)
        guard rename(temporary.path, agent.runtime.appendingPathComponent("agent-catalog.json").path) == 0 else {
            throw TestAgent.Failed(description: "the catalogue file could not be put in place")
        }
    }

    func submenu(_ agent: TestAgent, _ title: String) throws -> [[String: Any]] {
        let menu = try #require(try agent.hook("menu")["menu"] as? [[String: Any]])
        let entry = try #require(menu.first { $0["title"] as? String == title }, "no entry \(title) in \(menu.compactMap { $0["title"] as? String })")
        return try #require(entry["children"] as? [[String: Any]])
    }

    @Test func theMenuListsRecentWallpapersAndSavedPlaylistsFromTheCatalogueFile() async throws {
        let agent = try sceneAgent()
        try await agent.start(["--no-restore"])
        let first = try TestWallpapers.patternScene(in: agent.runtime, name: "first")
        let second = try TestWallpapers.patternScene(in: agent.runtime, name: "second")
        // No file: both lists are there and empty, and nothing is wrong.
        var answer = try await agent.status()
        #expect(answer.reply.state.capabilities?.contains("catalogue") == true && answer.reply.state.catalogue == CatalogueState(file: "missing"))
        #expect(try submenu(agent, "Недавние обои").map { $0["title"] as? String } == ["Пусто"])
        #expect(try submenu(agent, "Сохраненные списки воспроизведения").first?["enabled"] as? Bool == false)

        func json(_ object: Any) throws -> String { String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self) }
        let playlist: [String: Any] = ["name": "Pair", "mode": "manual",
                                       "items": [["key": "a", "path": first.path], ["key": "b", "path": second.path]]]
        try writeCatalogue(agent, try json(["playlists": [["name": "Пара", "playlist": playlist]],
                                            "recent": [["title": "Второй", "kind": "wallpaper",
                                                        "payload": ["path": second.path, "properties": ["topleft": "0 1 0"]]],
                                                       ["title": "Пара", "kind": "playlist", "payload": playlist],
                                                       ["title": "Нет такого", "kind": "wallpaper", "payload": ["path": agent.runtime.appendingPathComponent("missing").path]]]]))
        answer = try await agent.status()
        #expect(answer.reply.state.catalogue == CatalogueState(file: "ok", playlists: 1, recent: 3))
        let recent = try submenu(agent, "Недавние обои")
        #expect(recent.map { $0["title"] as? String } == ["Второй", "Плейлист: Пара", "Нет такого"])
        #expect(recent.map { $0["action"] as? String } == ["recent:0", "recent:1", "recent:2"])
        #expect(try submenu(agent, "Сохраненные списки воспроизведения").map { $0["title"] as? String } == ["Пара"])

        // A click on a recent wallpaper sets it, with what the entry carries.
        try agent.hook("menu-click", ["action": "recent:0"])
        answer = try await playing(agent)
        #expect(answer.wallpaper?.source == second.path && answer.display?.playlist == nil)
        #expect(answer.wallpaper?.properties?.first { $0.name == "topleft" }?.value == .string("0 1 0"))
        // A click on a saved playlist plays it.
        try agent.hook("menu-click", ["action": "saved-playlist:0"])
        answer = try await playing(agent)
        #expect(answer.display?.playlist?.name == "Pair" && answer.display?.playlist?.count == 2 && answer.wallpaper?.source == first.path)
        // An entry that cannot be shown fails like the request it stands for, and nothing changes.
        let failed = try agent.raw(#"{"request":"test-hook","hook":"menu-click","action":"recent:2"}"#)
        #expect(failed["ok"] as? Bool == false && failed["code"] as? String == "not-found")
        #expect(try await agent.status().display?.playlist?.name == "Pair")
        // An entry that is not in the list is no entry.
        #expect(try agent.raw(#"{"request":"test-hook","hook":"menu-click","action":"recent:9"}"#)["ok"] as? Bool == false)

        // A file that is not the shape: empty lists, a word in the state, and no loop on it.
        try writeCatalogue(agent, "{ not json")
        for _ in 0..<5 { #expect(try submenu(agent, "Недавние обои").map { $0["title"] as? String } == ["Пусто"]) }
        answer = try await agent.status()
        #expect(answer.reply.ok && answer.reply.state.catalogue?.file == "unreadable" && answer.reply.state.catalogue?.problem != nil)
        #expect(agent.log.components(separatedBy: "agent-catalog.json is not used").count - 1 == 1, "said once, however often it is looked at")
        #expect(answer.display?.playlist?.name == "Pair", "what plays is not touched")
        // A file others may write is not believed.
        try writeCatalogue(agent, try json(["playlists": [["name": "Пара", "playlist": playlist]]]), mode: 0o644 | 0o022)
        #expect(try await agent.status().reply.state.catalogue?.file == "unreadable")
        try writeCatalogue(agent, try json(["playlists": [["name": "Пара", "playlist": playlist]]]))
        #expect(try await agent.status().reply.state.catalogue == CatalogueState(file: "ok", playlists: 1, recent: 0))
        await agent.quit()
    }

    // MARK: playlist-modes

    func scenes(_ agent: TestAgent, count: Int) throws -> [[String: Any]] {
        try (0..<count).map { index in
            ["key": "k\(index)", "path": try TestWallpapers.patternScene(in: agent.runtime, name: "scene-\(index)").path]
        }
    }

    func setPlaylist(_ agent: TestAgent, _ playlist: [String: Any]) throws -> ControlReply {
        try agent.send(["request": "set-playlist", "playlist": playlist])
    }

    func index(_ agent: TestAgent, becomes wanted: Int, timeout: TimeInterval = 20) async throws -> Bool {
        let (met, answer) = try await agent.waitForStatus(timeout: timeout) { $0.display?.playlist?.index == wanted && $0.display?.playlist?.key == "k\(wanted)" }
        if !met { Issue.record("the playlist is at \(String(describing: answer.display?.playlist?.index)) (\(String(describing: answer.display?.playlist?.key))), not at \(wanted)") }
        return met
    }

    @Test func aTimeOfDayPlaylistFollowsTheClockAndADayOfWeekPlaylistTheDay() async throws {
        let agent = try sceneAgent()
        try await agent.start(["--no-restore"])
        #expect(try await agent.status().reply.state.capabilities?.contains("playlist-modes") == true)
        try agent.hook("clock", ["timeZone": "UTC"])
        let utc = try #require(TimeZone(identifier: "UTC"))
        // Three parts of eight hours. The agent's clock began at the real time; the test moves
        // it to 01:00 of the next day, well inside the first part.
        let now = Date().timeIntervalSince1970
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utc
        let midnight = calendar.startOfDay(for: Date(timeIntervalSince1970: now)).timeIntervalSince1970 + 86_400
        try agent.hook("clock", ["advance": midnight + 3600 - now])
        var items = try scenes(agent, count: 3)
        items[0]["dayEnd"] = "08:00"
        items[1]["dayEnd"] = 2.0 / 3
        var reply = try setPlaylist(agent, ["name": "Day", "mode": "daytime", "items": items])
        #expect(reply.ok, "\(reply.error ?? "")")
        #expect(try await index(agent, becomes: 0))
        var answer = try await agent.status()
        let state = try #require(answer.display?.playlist)
        #expect(state.mode == "daytime" && state.canStep == false && state.count == 3)
        #expect(state.dayEnds?.count == 3 && near(state.dayEnds?[0], 1.0 / 3) && near(state.dayEnds?[1], 2.0 / 3) && state.dayEnds?[2] == 1)
        #expect(near(state.nextChangeSeconds, 7 * 3600, within: 30), "\(String(describing: state.nextChangeSeconds))")
        // `next` and `previous` have nowhere to go, and the menu does not offer them.
        for step in ["next", "previous"] {
            let refused = try await agent.request([step])
            #expect(!refused.reply.ok && refused.reply.code == "no-playlist-step" && refused.status == 1, "\(step): \(refused.reply.error ?? "")")
        }
        #expect(try #require(try agent.hook("menu")["menu"] as? [[String: Any]]).contains { $0["action"] as? String == "next" } == false)
        // 09:00, 17:00 and 01:00 again: the item of the hour shows.
        try agent.hook("clock", ["advance": 8 * 3600])
        #expect(try await index(agent, becomes: 1))
        try agent.hook("clock", ["advance": 6 * 3600])
        try await Task.sleep(nanoseconds: 400_000_000)
        #expect(try await agent.status().display?.playlist?.index == 1, "15:00 is still the second part")
        try agent.hook("clock", ["advance": 2 * 3600])
        #expect(try await index(agent, becomes: 2))
        try agent.hook("clock", ["advance": 8 * 3600])
        #expect(try await index(agent, becomes: 0))

        // Day of week: the item of the day; a step by hand holds until the day changes.
        let week = try scenes(agent, count: 7)
        let today = PlaylistSpec.weekday(wall: midnight + 86_400 + 3600, in: utc)
        reply = try setPlaylist(agent, ["name": "Week", "mode": "weekday", "items": week])
        #expect(reply.ok, "\(reply.error ?? "")")
        #expect(try await index(agent, becomes: today))
        answer = try await agent.request(["next"])
        #expect(answer.reply.ok && answer.display?.playlist?.index == (today + 1) % 7 && answer.display?.playlist?.canStep == true)
        try agent.hook("clock", ["advance": 12 * 3600])
        try await Task.sleep(nanoseconds: 400_000_000)
        #expect(try await agent.status().display?.playlist?.index == (today + 1) % 7, "13:00 of the same day")
        try agent.hook("clock", ["advance": 12 * 3600])
        try await Task.sleep(nanoseconds: 400_000_000)
        #expect(try await agent.status().display?.playlist?.index == (today + 1) % 7, "the next day's item shows already")
        try agent.hook("clock", ["advance": 24 * 3600])
        #expect(try await index(agent, becomes: (today + 2) % 7))
        // Eight items are one too many.
        let eight = try setPlaylist(agent, ["name": "Week", "mode": "weekday", "items": try scenes(agent, count: 8)])
        #expect(!eight.ok && eight.code == "invalid-property")
        await agent.quit()
    }

    @Test func aLogonPlaylistStepsAtTheFirstStartOfALoginAndBeginFirstStartsOver() async throws {
        let agent = try sceneAgent(["DRIFTGLASS_TEST_LOGIN_SESSION": "one"])
        try await agent.start()
        var reply = try setPlaylist(agent, ["name": "Logon", "mode": "logon", "items": try scenes(agent, count: 3)])
        #expect(reply.ok, "\(reply.error ?? "")")
        #expect(try await index(agent, becomes: 0))
        // Time alone changes nothing.
        try agent.hook("clock", ["advance": 3 * 86_400])
        try await Task.sleep(nanoseconds: 300_000_000)
        let untouched = try await agent.status().display?.playlist
        #expect(untouched?.index == 0 && untouched?.nextChangeSeconds == nil)
        // The agent starts again in the same login: where it was.
        await agent.quit()
        try await agent.start()
        #expect(try await index(agent, becomes: 0))
        // A new login: one step, once.
        await agent.quit()
        agent.setEnvironment("DRIFTGLASS_TEST_LOGIN_SESSION", "two")
        try await agent.start()
        #expect(try await index(agent, becomes: 1))
        #expect(agent.log.contains("steps once: the first start after a login"))
        await agent.quit()
        try await agent.start()
        #expect(try await index(agent, becomes: 1))

        // beginFirst with an intro: the first item at every start, and never in between.
        // (`start`: the item that shows is in the new list too and would stay.)
        reply = try setPlaylist(agent, ["name": "Intro", "mode": "timer", "interval": 600, "beginFirst": true, "intro": true,
                                        "start": 0, "items": try scenes(agent, count: 3)])
        #expect(reply.ok, "\(reply.error ?? "")")
        #expect(try await index(agent, becomes: 0))
        var answer = try await agent.status()
        #expect(answer.display?.playlist?.beginFirst == true && answer.display?.playlist?.intro == true)
        for wanted in [1, 2, 1, 2] {
            try agent.hook("clock", ["advance": 600])
            #expect(try await index(agent, becomes: wanted))
        }
        await agent.quit()
        try await agent.start()
        #expect(try await index(agent, becomes: 0), "a start begins with the first item again")
        #expect(agent.log.contains("begins with its first item (beginFirst)"))
        answer = try await agent.request(["next"])
        #expect(answer.reply.ok && answer.display?.playlist?.index == 1)
        await agent.quit()
    }

    @Test func aPlaylistChangesWhilePausedWhenItSaysSo() async throws {
        let agent = try sceneAgent()
        try await agent.start(["--no-restore"])
        // Without the switch a paused wallpaper holds the timer (the behaviour until now).
        var reply = try setPlaylist(agent, ["name": "Held", "mode": "timer", "interval": 60, "items": try scenes(agent, count: 3)])
        #expect(reply.ok, "\(reply.error ?? "")")
        #expect(try await index(agent, becomes: 0))
        #expect(try await agent.request(["pause"]).reply.ok)
        try agent.hook("clock", ["advance": 200])
        try await Task.sleep(nanoseconds: 500_000_000)
        #expect(try await agent.status().display?.playlist?.index == 0)
        // With it the timer counts and the change is made, held as the wallpaper before it.
        reply = try setPlaylist(agent, ["name": "Moving", "mode": "timer", "interval": 60, "changeWhilePaused": true,
                                        "items": try scenes(agent, count: 3)])
        #expect(reply.ok, "\(reply.error ?? "")")
        #expect(try await agent.status().display?.playlist?.changeWhilePaused == true)
        try agent.hook("clock", ["advance": 61])
        #expect(try await index(agent, becomes: 1))
        let answer = try await agent.status()
        #expect(answer.display?.pauseReasons == ["user"] && answer.display?.playing == false, "the new wallpaper is held as the old one was")
        try agent.hook("clock", ["advance": 61])
        #expect(try await index(agent, becomes: 2))
        await agent.quit()
    }

    @Test(.enabled(if: TestWallpapers.videoClip != nil, "needs content/test-clips (git-ignored; made in increment 1)"))
    func aVideoIsLeftWhenItHasPlayedToItsEnd() async throws {
        let clip = try #require(TestWallpapers.videoClip)
        let agent = try sceneAgent()
        try await agent.start(["--no-restore"])
        let scene = try TestWallpapers.patternScene(in: agent.runtime)
        // The clip of 10 s at four times the rate: its end comes after 2.5 s. The timer is an hour.
        let items: [[String: Any]] = [["key": "k0", "path": clip.path, "options": ["rate": 4]], ["key": "k1", "path": scene.path]]
        var reply = try setPlaylist(agent, ["name": "Video", "mode": "timer", "interval": 3600, "changeOnVideoEnd": true, "items": items])
        #expect(reply.ok, "\(reply.error ?? "")")
        #expect(try await index(agent, becomes: 0))
        let started = Date()
        var changed = false
        // The test's clock does not move: only the end of the video can change the playlist. The
        // agent looks when the clock hook tells it to (with the system's clock a timer does).
        while Date().timeIntervalSince(started) < 25, !changed {
            try await Task.sleep(nanoseconds: 300_000_000)
            try agent.hook("clock", ["advance": 0.001])
            changed = try await agent.status().display?.playlist?.index == 1
        }
        let took = Date().timeIntervalSince(started)
        #expect(changed, "the playlist did not leave the video at its end")
        #expect(took > 1.5, "not before the end of the video: after \(took) s")
        print("MEASURE changeOnVideoEnd: a 10 s clip at rate 4 was left after \(String(format: "%.1f", took)) s")
        // Without the switch the same list stays on the video.
        reply = try setPlaylist(agent, ["name": "Video", "mode": "timer", "interval": 3600, "items": items, "start": 0])
        #expect(reply.ok, "\(reply.error ?? "")")
        #expect(try await index(agent, becomes: 0))
        for _ in 0..<14 {
            try await Task.sleep(nanoseconds: 300_000_000)
            try agent.hook("clock", ["advance": 0.001])
        }
        let still = try await agent.status()
        #expect(still.display?.playlist?.index == 0 && (still.wallpaper?.loopCount ?? 0) >= 1, "\(String(describing: still.wallpaper?.loopCount)) loop(s)")
        await agent.quit()
    }

    // MARK: quality, and the new options

    @Test func theQualityRulesAreKeptAndAHostWithoutThemSaysNone() async throws {
        let agent = try sceneAgent()
        try await agent.start(["--no-restore"])
        let scene = try TestWallpapers.patternScene(in: agent.runtime)
        #expect(try await agent.status().reply.state.capabilities?.contains("quality") == true)
        #expect(try await agent.request(["set", scene.path]).reply.ok)
        var answer = try await playing(agent)
        // The test host has no quality settings (as the mirage host): none, and every name without effect.
        var quality = try #require(answer.scene?.quality)
        #expect(quality.support == "none" && quality.asked == nil && quality.inForce == nil)
        #expect(quality.withoutEffect == ["msaa", "postprocessing", "shadows", "volumetrics", "reflection"] && quality.sceneScale == 1)
        let host = try #require(answer.scene?.hostPid)
        // A change is accepted, saved, and loads nothing again for such a host.
        #expect(try await agent.request(["set-rules", "msaa=x4", "shadows=ultra", "postprocessing=ultra"]).reply.ok)
        answer = try await agent.status()
        #expect(answer.reply.state.rules?.msaa == .x4 && answer.scene?.hostPid == host && answer.scene?.quality?.support == "none")
        #expect(!(answer.wallpaper?.renderer?.notes ?? []).contains { $0.contains("quality") })
        // textureResolution is the share of the pixels the scene is drawn with, here and said so
        // (this host takes the share itself; one that does not gets smaller frames).
        #expect(try await agent.request(["set-rules", "textureResolution=half"]).reply.ok)
        let (met, half) = try await agent.waitForStatus { $0.scene?.sceneScale == 0.5 }
        #expect(met, "the scene is not drawn smaller: \(String(describing: half.scene?.sceneScale))")
        quality = try #require(half.scene?.quality)
        #expect(quality.sceneScale == 0.5 && half.reply.state.rules?.effectiveSceneScale == 0.5)
        #expect(try await agent.request(["set-rules", "sceneScale=0.5"]).reply.ok)
        #expect(try await agent.status().scene?.quality?.sceneScale == 0.25, "the rule sceneScale times the half")

        // The options of round 2 on a scene the agent's layers place.
        #expect(try await agent.request(["set-options", "scaling=free", "zoom=200", "panX=0", "panY=100", "audio=false"]).reply.ok)
        answer = try await agent.status()
        let options = try #require(answer.wallpaper?.options)
        #expect(options.scaling == "free" && options.zoom == 200 && options.panX == 0 && options.panY == 100 && !options.audio && options.position == 50)
        #expect(answer.wallpaper?.optionsSet?.sorted() == ["audio", "panX", "panY", "scaling", "zoom"])
        let refused = try agent.raw(#"{"request":"set-options","options":{"zoom":5}}"#)
        #expect(refused["ok"] as? Bool == false && refused["code"] as? String == "invalid-property")
        await agent.quit()
    }

    @Test(.enabled(if: TestBinaries.wmAvailable, "needs Packages/SceneHostWM built"))
    func theWMHostTakesTheQualityRulesAndAChangeLoadsTheSceneAgain() async throws {
        let agent = try TestAgent(environment: ["DRIFTGLASS_SCENEHOST_WM": TestBinaries.wmHost.path, "DRIFTGLASS_SCENE_ENGINE": "wm",
                                                "DRIFTGLASS_TEST_HOOKS": "1", "DRIFTGLASS_TEST_POWER": "ac"])
        agent.setEnvironment("DRIFTGLASS_ASSETS", try agent.makeAssets().path)
        try await agent.start(["--no-restore"])
        let scene = TestBinaries.repository.appendingPathComponent("Packages/SceneHostWM/Tests/SceneHostWMTests/Fixtures/wm-usershader")
        #expect(try await agent.request(["set-rules", "postprocessing=ultra", "reflection=false", "msaa=x4"]).reply.ok)
        let set = try await agent.request(["set", scene.path, "--engine", "wm"])
        try #require(set.reply.ok, "\(set.reply.error ?? "")")
        var (met, answer) = try await agent.waitForStatus(timeout: 30) { $0.scene?.host == "running" && $0.scene?.quality?.inForce != nil }
        #expect(met, "\(String(describing: answer.scene?.quality)) \(answer.scene?.diagnostics ?? [])")
        var quality = try #require(answer.scene?.quality)
        #expect(quality.support == "host")
        #expect(quality.asked == SceneQualitySettings(msaa: .x4, postprocessing: .ultra, shadows: .medium, volumetrics: .medium, reflection: false))
        #expect(quality.inForce?.postprocessing == "ultra" && quality.inForce?.reflection == false)
        #expect(quality.inForce?.msaa == 0 && quality.withoutEffect == ["msaa", "shadows", "volumetrics"],
                "a flat scene has nothing those three could change, and the state says so: \(quality)")
        #expect(!(answer.wallpaper?.properties ?? []).contains { $0.name.contains("quality") }, "the settings are no property of the wallpaper")
        #expect(!(answer.wallpaper?.issues ?? []).contains { $0.contains("quality") })
        // A change loads the scene again and says so.
        #expect(try await agent.request(["set-rules", "postprocessing=disabled"]).reply.ok)
        (met, answer) = try await agent.waitForStatus(timeout: 30) { $0.scene?.host == "running" && $0.scene?.quality?.inForce?.postprocessing == "disabled" }
        #expect(met, "\(String(describing: answer.scene?.quality))")
        quality = try #require(answer.scene?.quality)
        #expect(quality.asked?.postprocessing == .disabled && quality.inForce?.reflection == false)
        #expect((answer.wallpaper?.renderer?.notes ?? []).contains("the scene was loaded again for the new quality settings"),
                "\(answer.wallpaper?.renderer?.notes ?? [])")
        // A rule that is no quality rule loads nothing again.
        let frames = answer.scene?.hostStarts
        #expect(try await agent.request(["set-rules", "whenFocused=mute"]).reply.ok)
        #expect(try await agent.status().scene?.hostStarts == frames)
        await agent.quit()
    }

    // MARK: a preset's files and folders

    /// A web wallpaper (folder `100`) whose page builds its addresses the way Wallpaper Engine's
    /// guide says, `'file:///' + value`, in every way a page puts an address to use, and a
    /// preset of it (folder `200`) that brings the files, a folder of files and a slider as text.
    func presetTree(in folder: URL) throws -> (base: URL, preset: URL) {
        let base = folder.appendingPathComponent("items/100", isDirectory: true)
        let preset = folder.appendingPathComponent("items/200", isDirectory: true)
        let manager = FileManager.default
        try manager.createDirectory(at: base, withIntermediateDirectories: true)
        try manager.createDirectory(at: preset.appendingPathComponent("files/sub"), withIntermediateDirectories: true)
        try manager.createDirectory(at: preset.appendingPathComponent("directories/shots"), withIntermediateDirectories: true)
        try Data(#"""
        {"type":"web","file":"index.html","title":"Base page","general":{"properties":{
          "count":{"order":1,"text":"Count","type":"slider","min":0,"max":100,"value":5},
          "style":{"order":2,"text":"Style","type":"file","value":""},
          "image":{"order":3,"text":"Image","type":"file","value":""},
          "attribute":{"order":4,"text":"Attribute","type":"file","value":""},
          "markup":{"order":5,"text":"Markup","type":"file","value":""},
          "data":{"order":6,"text":"Data","type":"file","value":""},
          "elsewhere":{"order":7,"text":"Elsewhere","type":"file","value":""},
          "shots":{"order":8,"text":"Shots","type":"directory","mode":"fetchall"},
          "pick":{"order":9,"text":"Pick","type":"directory","mode":"ondemand"}}}}
        """#.utf8).write(to: base.appendingPathComponent("project.json"))
        try Data(#"""
        <!doctype html><html><body style="margin:0;background:#123"><div id="bg" style="width:10px;height:10px"></div><div id="box"></div><script>
        window.wallpaperPropertyListener = {
          applyUserProperties: function (p) {
            if (p.count) { document.title = 'count ' + p.count.value + ' ' + typeof p.count.value; }
            if (p.style && p.style.value) { document.getElementById('bg').style.backgroundImage = 'url(file:///' + p.style.value + ')'; }
            if (p.image && p.image.value) { var image = new Image(); image.src = 'file:///' + p.image.value; window.kept = image; }
            if (p.attribute && p.attribute.value) {
              var element = document.createElement('img');
              element.setAttribute('src', 'file:///' + p.attribute.value);
              document.body.appendChild(element);
            }
            if (p.markup && p.markup.value) { document.getElementById('box').innerHTML = '<img src="file:///' + p.markup.value + '">'; }
            if (p.data && p.data.value) { fetch('file:///' + p.data.value).catch(function () {}); }
            if (p.elsewhere) { var other = new Image(); other.src = 'file:///etc/hosts'; }
            if (p.pick) { window.wallpaperRequestRandomFileForProperty('pick', function (name, file) { var one = new Image(); one.src = 'file:///' + file; window.picked = one; }); }
          },
          userDirectoryFilesAddedOrChanged: function (name, files) {
            files.forEach(function (file) { var shot = new Image(); shot.src = 'file:///' + file; (window.shots = window.shots || []).push(shot); });
          }
        };
        </script></body></html>
        """#.utf8).write(to: base.appendingPathComponent("index.html"))
        try Data(#"""
        {"title":"The preset","dependency":"100","preset":{"count":"42","style":"files/back ground (1).png","image":"files/image.png",
         "attribute":"files\\sub\\attribute.png","markup":"files/markup.png","data":"files/data.json",
         "elsewhere":"C:\\Users\\someone\\Pictures\\far.png","shots":"directories/shots","pick":"directories/pick"}}
        """#.utf8).write(to: preset.appendingPathComponent("project.json"))
        for name in ["files/back ground (1).png", "files/image.png", "files/sub/attribute.png", "files/markup.png", "files/data.json",
                     "directories/shots/one.png", "directories/shots/two.png"] {
            try Data("from the preset".utf8).write(to: preset.appendingPathComponent(name))
        }
        try manager.createDirectory(at: preset.appendingPathComponent("directories/pick"), withIntermediateDirectories: true)
        try Data("the one to pick".utf8).write(to: preset.appendingPathComponent("directories/pick/only.png"))
        return (base, preset)
    }

    @Test func aPresetsFilesAndFoldersReachAPageThatBuildsFileAddresses() async throws {
        let agent = try TestAgent(environment: ["DRIFTGLASS_TEST_HOOKS": "1", "DRIFTGLASS_TEST_POWER": "ac"])
        try await agent.start(["--no-restore"])
        let tree = try presetTree(in: agent.runtime.appendingPathComponent("library", isDirectory: true))

        // The base item alone: the page has nothing to ask for, and asks for nothing.
        #expect(try await agent.request(["set", tree.base.path]).reply.ok)
        var (met, answer) = try await agent.waitForStatus { $0.wallpaper?.renderer?.web?.api.propertiesDelivered == true }
        #expect(met)
        try await Task.sleep(nanoseconds: 800_000_000)
        var files = try #require(try await agent.status().wallpaper?.renderer?.web?.files)
        #expect(files.underFiles == 0 && files.fromPreset == 0 && files.rewrittenAddresses == nil, "\(files)")

        // The preset, set by its own path: its values reach the page (the slider written as
        // text, the paths with either separator), and every address the page builds from them
        // is answered from the preset's folder.
        let set = try agent.send(["request": "set", "path": tree.preset.path])
        #expect(set.ok, "\(set.error ?? "")")
        (met, answer) = try await agent.waitForStatus(timeout: 20) {
            ($0.wallpaper?.renderer?.web?.files?.fromPreset ?? 0) >= 8 && ($0.wallpaper?.renderer?.web?.files?.rewrittenAddresses ?? 0) >= 8
        }
        files = try #require(answer.wallpaper?.renderer?.web?.files)
        #expect(met, "\(files)")
        #expect(files.fromPreset == 8 && files.underFiles == 8 && files.underFilesUnanswered == 0,
                "five files, two of the folder that is listed, one picked from the other: \(files)")
        #expect(files.directoryFiles == 3 && files.randomFileAnswers == 1 && files.presetRoot)
        #expect(files.unanswered == 0, "the address outside the preset is refused by WebKit before it is asked for: \(files)")
        let properties = try #require(answer.wallpaper?.properties)
        #expect(properties.first { $0.name == "style" }?.value == .string("files/back ground (1).png"))
        #expect(properties.first { $0.name == "attribute" }?.value == .string("files/sub/attribute.png"))
        #expect(properties.first { $0.name == "count" }?.value == .number(42) && properties.first { $0.name == "count" }?.source == "preset")
        #expect(answer.wallpaper?.issues?.count == 1 && answer.wallpaper?.issues?.first?.contains("\"elsewhere\"") == true,
                "only the path of the Windows PC is left out: \(answer.wallpaper?.issues ?? [])")
        #expect(answer.wallpaper?.presetRoot == tree.preset.path && answer.wallpaper?.preset?.dependency == "100")

        // The same through `presetRoot` and values a client sends itself.
        let again = try agent.send(["request": "set", "path": tree.base.path, "presetRoot": tree.preset.path,
                                    "properties": ["count": 7, "style": "files/back ground (1).png", "shots": "directories/shots"]])
        #expect(again.ok, "\(again.error ?? "")")
        (met, answer) = try await agent.waitForStatus(timeout: 20) { ($0.wallpaper?.renderer?.web?.files?.fromPreset ?? 0) >= 3 }
        let second = try #require(answer.wallpaper?.renderer?.web?.files)
        #expect(met && second.fromPreset == 3 && second.underFilesUnanswered == 0 && second.directoryFiles == 2, "\(second)")
        let refused = try agent.send(["request": "set", "path": tree.base.path, "presetRoot": tree.preset.path,
                                      "properties": ["style": "../project.json"]])
        #expect(!refused.ok && refused.code == "invalid-property")
        #expect(agent.log.contains("the folder property shots of the preset: 2 file(s) handed to the page (called)"))
        #expect(agent.log.contains("the folder property pick of the preset: 1 file(s) handed to the page (kept)"),
                "a folder that is asked on demand is only kept for the page's requests")
        print("MEASURE a preset's files through the item scheme: \(files)")
        await agent.quit()
    }
}
