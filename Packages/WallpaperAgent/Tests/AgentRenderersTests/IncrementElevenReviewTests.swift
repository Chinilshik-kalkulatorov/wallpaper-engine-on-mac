import Foundation
import Testing
@testable import AgentCore

/// The review of increment 11, round 1 (2026-12-02), through the agent: what a snapshot holds and
/// puts back in the cases the first tests did not reach.
///
/// - A playlist in the layout `clone` comes back at the item each display showed, not at the
///   item the list began with.
/// - The playlist's clock stands still in the snapshot: the time between `take` and `restore`,
///   in which the playlist did not play, is not counted as time it was seen.
/// - `take`, `restore` and `drop` are carried out in the order they were asked, also while a
///   `set` is still loading.
/// - A display that showed nothing when the snapshot was taken, although a wallpaper is saved
///   for it (no restore at the start), shows nothing after the restore.
/// - The delayed run of the Steam row helper is given up when a client runs again.
///
/// Part of the suite of increment 11 (one test at a time, hidden windows only).
extension IncrementElevenEndToEndTests {
    /// A playlist of pattern scenes with the keys k0, k1, …; `more` adds fields of the playlist.
    func setPlaylist(_ agent: TestAgent, _ name: String, items count: Int = 3, _ more: [String: Any] = [:]) throws -> ControlReply {
        let items: [[String: Any]] = try (0..<count).map { index in
            ["key": "k\(index)", "path": try TestWallpapers.patternScene(in: agent.runtime, name: "scene-\(index)").path]
        }
        let playlist: [String: Any] = ["name": name, "items": items]
        return try agent.send(["request": "set-playlist", "playlist": playlist.merging(more) { $1 }])
    }

    func occurrences(of text: String, in agent: TestAgent) -> Int {
        agent.log.components(separatedBy: text).count - 1
    }

    /// One request sent over the socket in a task of its own, so that the test can send the next
    /// one while the agent still works on it. Returns when the agent's log shows that the request
    /// has arrived (`logged`: a piece of its line there), so the requests of a test reach the
    /// agent in the order the test sends them, whatever the machine is doing.
    func inFlight(_ agent: TestAgent, _ object: [String: Any], logged marker: String) async throws -> Task<ControlReply, any Error> {
        let line = String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self)
        let socket = agent.runtime.appendingPathComponent("agent.sock").path
        let arrivals = "request: {"
        func arrived() -> Int {
            agent.log.split(whereSeparator: \.isNewline).filter { $0.contains(arrivals) && $0.contains(marker) }.count
        }
        let before = arrived()
        let task = Task.detached {
            try ControlReply.decode(line: try ControlSocketClient.roundTrip(line: line, socketPath: socket, timeout: 120))
        }
        let deadline = Date().addingTimeInterval(20)
        while arrived() == before, Date() < deadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        #expect(arrived() == before + 1, "the request \(marker) reached the agent")
        return task
    }

    static let setArrived = #""request":"set""#
    static let takeArrived = #""action":"take""#
    static let restoreArrived = #""action":"restore""#
    static let dropArrived = #""action":"drop""#

    // MARK: Versions

    @Test func bothProgramsSayTheVersionAndTheRound() async throws {
        // Never started: only its throw-away environment is used.
        let agent = try TestAgent()
        let said = await TestAgent.run(TestBinaries.agent, ["--version"], environment: agent.environment, timeout: 20)
        #expect(said.status == 0 && said.output == "driftglass-agent \(AgentBuild.text)\n", "\(said.output) \(said.error)")
        let client = await agent.control(["--version"], timeout: 20)
        #expect(client.status == 0 && client.output == "driftglassctl \(AgentBuild.text)\n", "\(client.output) \(client.error)")
        #expect(AgentBuild.text.hasPrefix("1.0.0"))
    }

    // MARK: A playlist in the layout clone

    @Test(arguments: [1, 2])
    func aSnapshotOfAPlaylistInCloneComesBackAtTheItemEachDisplayShowed(displays count: Int) async throws {
        let agent = try sceneAgent(split: count > 1 ? count : nil)
        try await agent.start(["--no-restore"])
        var answer = try await agent.request(["set-layout", "clone"])
        #expect(answer.reply.ok && answer.reply.state.layout == "clone" && answer.reply.state.displays.count == count)
        guard answer.reply.state.displays.count == count else { await agent.quit(); return }
        #expect(try setPlaylist(agent, "P").ok)
        func items(_ answer: TestAgent.Answer) -> [String?] { answer.reply.state.displays.map { $0.playlist?.key } }
        func shown(_ answer: TestAgent.Answer) -> [String?] { answer.reply.state.displays.map { $0.wallpaper?.playlistKey } }
        func all(_ key: String) -> [String?] { Array(repeating: key, count: count) }

        answer = try await agent.request(["next"])
        #expect(items(answer) == all("k1"))
        answer = try await agent.request(["snapshot", "take"])
        #expect(answer.reply.ok && answer.reply.state.snapshot?.layout == "clone")
        // The playlist for every display, and each display's own position.
        #expect(answer.reply.state.snapshot?.entries == count + 1, "\(String(describing: answer.reply.state.snapshot))")
        #expect(!agent.log.contains("stays away at a restore"), "everything that is saved shows")

        // Nothing changed since: every display keeps what it shows, nothing is loaded.
        let kept = "keeps what it shows (the snapshot was restored)"
        let before = occurrences(of: kept, in: agent)
        answer = try await agent.request(["snapshot", "restore"])
        #expect(answer.reply.ok, "\(answer.reply.error ?? "")")
        #expect(items(answer) == all("k1") && shown(answer) == all("k1"), "\(items(answer)) \(shown(answer))")
        #expect(occurrences(of: kept, in: agent) == before + count)
        #expect(!agent.log.contains("ended (the snapshot was restored)"), "no playlist was ended and begun again")

        // Stepped on: the restore brings the snapshot's item back, not the first of the list.
        answer = try await agent.request(["next"])
        #expect(items(answer) == all("k2"))
        answer = try await agent.request(["snapshot", "restore"])
        #expect(answer.reply.ok, "\(answer.reply.error ?? "")")
        #expect(items(answer) == all("k1") && shown(answer) == all("k1"), "\(items(answer)) \(shown(answer))")
        #expect(answer.reply.state.layout == "clone")
        await agent.quit()
    }

    // MARK: The clock of a playlist that does not play

    @Test func aSnapshotsPlaylistClockStandsStillUntilTheRestore() async throws {
        let agent = try sceneAgent()
        try await agent.start(["--no-restore"])
        #expect(try setPlaylist(agent, "Вечер", ["mode": "timer", "interval": 600]).ok)
        #expect(try await agent.request(["next"]).display?.playlist?.key == "k1")
        try agent.hook("clock", ["advance": 100])
        var answer = try await agent.request(["snapshot", "take"])
        let left = try #require(answer.display?.playlist?.nextChangeSeconds)
        #expect(abs(left - 500) < 1, "\(left) s to the next change when the snapshot is taken")

        // The owner looks at a single wallpaper for longer than the playlist's interval and
        // cancels: the playlist did not play meanwhile, so it is where it was.
        let single = try TestWallpapers.patternScene(in: agent.runtime, name: "single")
        answer = try await agent.request(["set", single.path])
        #expect(answer.reply.ok && answer.display?.playlist == nil)
        try agent.hook("clock", ["advance": 700])
        answer = try await agent.request(["snapshot", "restore"])
        #expect(answer.reply.ok, "\(answer.reply.error ?? "")")
        #expect(answer.display?.playlist?.key == "k1" && answer.wallpaper?.playlistKey == "k1",
                "the snapshot's item, not the next one: \(answer.display?.playlist?.key ?? "?")")
        let again = try #require(answer.display?.playlist?.nextChangeSeconds)
        #expect(abs(again - left) < 1, "the time to the next change is the snapshot's: \(again) against \(left)")

        // It goes on from there.
        try agent.hook("clock", ["advance": 498])
        #expect(try await agent.status().display?.playlist?.key == "k1")
        try agent.hook("clock", ["advance": 3])
        let (met, last) = try await agent.waitForStatus { $0.display?.playlist?.key == "k2" }
        #expect(met, "the change falls due 500 s of playing after the restore: \(last.display?.playlist?.key ?? "?")")
        await agent.quit()
    }

    /// The same cause in another place: what `separate` keeps while another layout is in force.
    @Test func aPlaylistKeptForSeparateDoesNotCountTheTimeInAnotherLayout() async throws {
        let agent = try sceneAgent()
        try await agent.start(["--no-restore"])
        #expect(try setPlaylist(agent, "Вечер", ["mode": "timer", "interval": 600]).ok)
        #expect(try await agent.request(["next"]).display?.playlist?.key == "k1")
        try agent.hook("clock", ["advance": 100])
        var answer = try await agent.request(["set-layout", "clone"])
        #expect(answer.reply.ok && answer.display?.playlist?.key == "k1")
        let single = try TestWallpapers.patternScene(in: agent.runtime, name: "single")
        answer = try await agent.request(["set", single.path])
        #expect(answer.reply.ok && answer.display?.playlist == nil)
        try agent.hook("clock", ["advance": 700])
        answer = try await agent.request(["set-layout", "separate"])
        #expect(answer.reply.ok, "\(answer.reply.error ?? "")")
        #expect(answer.display?.playlist?.key == "k1", "the item it was at: \(answer.display?.playlist?.key ?? "?")")
        let left = try #require(answer.display?.playlist?.nextChangeSeconds)
        #expect(abs(left - 500) < 1, "\(left) s to the next change")
        await agent.quit()
    }

    // MARK: The order of take, restore and drop

    @Test func takeRestoreAndDropAreCarriedOutInTheOrderTheyWereAsked() async throws {
        let agent = try sceneAgent(["DRIFTGLASS_TEST_SCENEHOST_ARGS": "--fault slow-load=2000"])
        try await agent.start(["--no-restore"])
        let first = try TestWallpapers.patternScene(in: agent.runtime, name: "first")
        let second = try TestWallpapers.patternScene(in: agent.runtime, name: "second")

        // The window opens while a wallpaper is still loading and is closed at once: the take
        // waits for the load, and the drop asked after it must not be overtaken by it.
        let setting = try await inFlight(agent, ["request": "set", "path": first.path], logged: Self.setArrived)
        let taking = try await inFlight(agent, ["request": "snapshot", "action": "take"], logged: Self.takeArrived)
        let dropping = try await inFlight(agent, ["request": "snapshot", "action": "drop"], logged: Self.dropArrived)
        if try await agent.status().wallpaper != nil {
            print("NOTE snapshot order: the 2 s load had ended before all three requests arrived (a very busy machine); "
                + "this pass checked their order without a load under way")
        }
        #expect(try await setting.value.ok)
        #expect(try await taking.value.ok)
        #expect(try await dropping.value.ok)
        var answer = try await agent.status()
        #expect(answer.wallpaper?.source == first.path)
        #expect(answer.reply.state.snapshot == nil, "a snapshot asked for before its drop does not survive the drop")
        #expect(try await agent.request(["snapshot", "restore"]).reply.code == "no-snapshot")

        // «Отмена» while the wallpaper he tried is still loading, and the window closes: the
        // restore asked before the drop is carried out, after the load.
        answer = try await agent.request(["snapshot", "take"])
        #expect(answer.reply.ok && answer.reply.state.snapshot?.entries == 1)
        let trying = try await inFlight(agent, ["request": "set", "path": second.path], logged: Self.setArrived)
        let restoring = try await inFlight(agent, ["request": "snapshot", "action": "restore"], logged: Self.restoreArrived)
        let closing = try await inFlight(agent, ["request": "snapshot", "action": "drop"], logged: Self.dropArrived)
        #expect(try await trying.value.ok)
        let restored = try await restoring.value
        #expect(restored.ok, "\(restored.error ?? "")")
        #expect(try await closing.value.ok)
        answer = try await agent.status()
        #expect(answer.wallpaper?.source == first.path, "the wallpaper of the snapshot shows again: \(answer.wallpaper?.source ?? "nothing")")
        #expect(answer.reply.state.snapshot == nil)

        // A restore asked right behind its take, both while a load is under way, finds the snapshot.
        let third = try await inFlight(agent, ["request": "set", "path": second.path], logged: Self.setArrived)
        let late = try await inFlight(agent, ["request": "snapshot", "action": "take"], logged: Self.takeArrived)
        let atOnce = try await inFlight(agent, ["request": "snapshot", "action": "restore"], logged: Self.restoreArrived)
        #expect(try await third.value.ok)
        #expect(try await late.value.ok)
        let found = try await atOnce.value
        #expect(found.ok, "\(found.error ?? "")")
        #expect(found.state.displays.first?.wallpaper?.source == second.path && found.state.snapshot?.entries == 1)
        await agent.quit()
    }

    // MARK: A saved wallpaper that is not shown

    @Test func aSnapshotOfADesktopThatShowsNothingPutsNothingBack() async throws {
        let agent = try sceneAgent()
        try await agent.start(["--no-restore"])
        let saved = try TestWallpapers.patternScene(in: agent.runtime, name: "saved")
        let other = try TestWallpapers.patternScene(in: agent.runtime, name: "other")
        #expect(try await agent.request(["set", saved.path]).reply.ok)
        await agent.quit()

        // Started without a restore (the same holds when the restore guard kept the wallpaper
        // away, or when it could not be shown): a wallpaper is saved and the desktop is empty.
        try await agent.start(["--no-restore"])
        var answer = try await agent.request(["snapshot", "take"])
        #expect(answer.reply.ok && answer.wallpaper == nil)
        #expect(answer.reply.state.snapshot?.entries == 0, "nothing shows, so the snapshot shows nothing: \(String(describing: answer.reply.state.snapshot))")
        #expect(agent.log.contains("stays away at a restore"))

        // Nothing changed: «Отмена» loads nothing.
        answer = try await agent.request(["snapshot", "restore"])
        #expect(answer.reply.ok && answer.wallpaper == nil && answer.display?.error == nil, "\(answer.wallpaper?.source ?? "nothing")")

        // He tried another wallpaper: «Отмена» gives the empty desktop back, not the wallpaper
        // the start had left away.
        #expect(try await agent.request(["set", other.path]).reply.ok)
        answer = try await agent.request(["snapshot", "restore"])
        #expect(answer.reply.ok, "\(answer.reply.error ?? "")")
        #expect(answer.wallpaper == nil && answer.display?.error == nil, "\(answer.wallpaper?.source ?? "nothing")")
        await agent.quit()

        // What is saved is what was saved when the snapshot was taken: the next start shows it.
        // And a snapshot asked for while that start is still loading holds the wallpaper.
        agent.setEnvironment("DRIFTGLASS_TEST_SCENEHOST_ARGS", "--fault slow-load=1500")
        try await agent.start()
        answer = try await agent.request(["snapshot", "take"])
        #expect(answer.reply.ok && answer.reply.state.snapshot?.entries == 1, "\(String(describing: answer.reply.state.snapshot))")
        let (met, last) = try await agent.waitForStatus(timeout: 30) { $0.wallpaper?.source == saved.path }
        #expect(met, "the saved wallpaper is restored at the start: \(last.wallpaper?.source ?? "nothing")")
        #expect(try await agent.request(["set", other.path]).reply.ok)
        answer = try await agent.request(["snapshot", "restore"])
        #expect(answer.reply.ok && answer.wallpaper?.source == saved.path, "\(answer.wallpaper?.source ?? "nothing")")
        await agent.quit()
    }

    // MARK: The Steam row: a client that is back before the delayed run

    @Test func aClientThatRunsAgainBeforeTheDelayedRunGivesTheRunUp() async throws {
        let agent = try TestAgent(environment: ["DRIFTGLASS_TEST_HOOKS": "1", "DRIFTGLASS_TEST_POWER": "ac",
                                                SteamRowHelper.intervalVariable: "3", SteamRowHelper.processesVariable: "1"])
        let helper = try fakeHelper(in: agent.runtime)
        agent.setEnvironment(SteamRowHelper.helperVariable, helper.path)
        try mode(helper, "running")
        try await agent.start(["--no-restore"])
        var (met, answer) = try await agent.waitForStatus { self.row($0)?.runs == 1 && self.row($0)?.running == false }
        #expect(met && row(answer)?.lastResult == "steam-running", "\(String(describing: row(answer)))")

        // The client ends and is back at once (an update of the client, a restart): the run that
        // its end made due would only hear «steam-running» and is not made.
        try agent.hook("steam-processes", ["count": 0])
        try agent.hook("steam-processes", ["count": 1])
        #expect(row(try await agent.status())?.steamRunning == true)
        try await Task.sleep(nanoseconds: 4_500_000_000)
        answer = try await agent.status()
        #expect(row(answer)?.runs == 1 && calls(helper).count == 1, "no run while the client runs: \(String(describing: row(answer)))")

        // Its next end makes a run due again (at once: the interval is long over).
        try mode(helper, "patched")
        try agent.hook("steam-processes", ["count": 0])
        (met, answer) = try await agent.waitForStatus { self.row($0)?.runs == 2 && self.row($0)?.running == false }
        #expect(met && row(answer)?.lastResult == "patched" && calls(helper).count == 2, "\(String(describing: row(answer)))")
        await agent.quit()
    }
}
