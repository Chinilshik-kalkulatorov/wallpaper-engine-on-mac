import Foundation
import Testing
@testable import AgentCore

/// Increment 11, round 1, through the agent and its socket: the capabilities `snapshot`,
/// `preset-files` and `steam-row` (docs/02-architecture.md, "Increment 11 contract" and its
/// amendment of 2026-12-02).
///
/// Every agent is a test agent (`DRIFTGLASS_TEST_HIDDEN_WINDOW=1`, a throw-away run-time
/// directory): nothing of it can be seen. No test looks at the real Steam: the row helper is a
/// script the test writes, named through the override that only the test mode honours, and the
/// list of Steam client processes is the one the test hands in.
@Suite("Increment 11 through the agent", .serialized, .showsWindows)
struct IncrementElevenEndToEndTests {
    func sceneAgent(split: Int? = nil, _ extra: [String: String] = [:]) throws -> TestAgent {
        var environment = ["DRIFTGLASS_SCENEHOST_MIRAGE": TestBinaries.testHost.path, "DRIFTGLASS_SCENE_ENGINE": "mirage",
                           "DRIFTGLASS_TEST_HOOKS": "1", "DRIFTGLASS_TEST_CLOCK": "manual", "DRIFTGLASS_TEST_POWER": "ac"]
        if let split { environment[SplitDisplays.variable] = String(split) }
        let agent = try TestAgent(environment: environment.merging(extra) { $1 })
        agent.setEnvironment("DRIFTGLASS_ASSETS", try agent.makeAssets().path)
        return agent
    }

    // MARK: Snapshot

    @Test func aSnapshotIsTakenRestoredAndDropped() async throws {
        let agent = try sceneAgent()
        try await agent.start(["--no-restore"])
        let first = try TestWallpapers.patternScene(in: agent.runtime, name: "first")
        let second = try TestWallpapers.patternScene(in: agent.runtime, name: "second")
        #expect(try await agent.status().reply.state.capabilities?.contains("snapshot") == true)
        #expect(try await agent.status().reply.state.snapshot == nil, "nothing is held at the start")

        // Without a snapshot: restore says so with its own code; drop is never an error.
        var answer = try await agent.request(["snapshot", "restore"])
        #expect(!answer.reply.ok && answer.reply.code == "no-snapshot" && answer.status == 1)
        #expect(try await agent.request(["snapshot", "drop"]).reply.ok)

        #expect(try await agent.request(["set", first.path, "--sound", "--property", "topleft=0 0 1"]).reply.ok)
        answer = try await agent.request(["snapshot", "take"])
        #expect(answer.reply.ok && answer.reply.state.snapshot?.entries == 1 && answer.reply.state.snapshot?.layout == "separate")
        let takenAt = try #require(answer.reply.state.snapshot?.takenAt)
        #expect(abs(takenAt - Date().timeIntervalSince1970) < 30)

        // The owner tries another wallpaper and cancels.
        #expect(try await agent.request(["set", second.path]).reply.ok)
        #expect(try await agent.status().wallpaper?.source == second.path)
        answer = try await agent.request(["snapshot", "restore"])
        #expect(answer.reply.ok, "\(answer.reply.error ?? "")")
        #expect(answer.wallpaper?.source == first.path && answer.wallpaper?.muted == false)
        #expect(answer.wallpaper?.properties?.first { $0.name == "topleft" }?.value == .string("0 0 1"), "with the values it had")
        #expect(answer.reply.state.snapshot?.takenAt == takenAt, "the snapshot stays in its slot")

        // Restored once more with nothing changed: the wallpaper that shows is left alone.
        let loads = agent.log.components(separatedBy: "keeps what it shows (the snapshot was restored)").count - 1
        #expect(try await agent.request(["snapshot", "restore"]).reply.ok)
        #expect(agent.log.components(separatedBy: "keeps what it shows (the snapshot was restored)").count - 1 == loads + 1)

        // It is what would be restored at a start: the saved state is the snapshot's again.
        #expect(try await agent.request(["stop"]).reply.ok)
        answer = try await agent.request(["snapshot", "restore"])
        #expect(answer.reply.ok && answer.wallpaper?.source == first.path)

        // A snapshot of an empty desktop puts the empty desktop back.
        #expect(try await agent.request(["stop"]).reply.ok)
        answer = try await agent.request(["snapshot", "take"])
        #expect(answer.reply.state.snapshot?.entries == 0)
        #expect(try await agent.request(["set", second.path]).reply.ok)
        answer = try await agent.request(["snapshot", "restore"])
        #expect(answer.reply.ok && answer.wallpaper == nil && answer.display?.error == nil)

        answer = try await agent.request(["snapshot", "drop"])
        #expect(answer.reply.ok && answer.reply.state.snapshot == nil)
        #expect(try await agent.request(["snapshot", "restore"]).reply.code == "no-snapshot")
        #expect(await agent.control(["status"]).output.contains("snapshot:") == false)
        await agent.quit()
    }

    @Test func aSnapshotPutsAPlaylistBackAtItsItem() async throws {
        let agent = try sceneAgent()
        try await agent.start(["--no-restore"])
        let items: [[String: Any]] = try (0..<3).map { index in
            ["key": "k\(index)", "path": try TestWallpapers.patternScene(in: agent.runtime, name: "scene-\(index)").path]
        }
        let reply = try agent.send(["request": "set-playlist", "playlist": ["name": "Вечер", "items": items, "mode": "timer", "interval": 600]])
        #expect(reply.ok, "\(reply.error ?? "")")
        #expect(try await agent.request(["next"]).display?.playlist?.key == "k1")
        try agent.hook("clock", ["advance": 100])
        var answer = try await agent.request(["snapshot", "take"])
        #expect(answer.reply.ok && answer.reply.state.snapshot?.entries ?? 0 >= 1)
        let left = try #require(answer.display?.playlist?.nextChangeSeconds)

        // Stepped on: the snapshot brings the item of the snapshot back, with its clock.
        #expect(try await agent.request(["next"]).display?.playlist?.key == "k2")
        answer = try await agent.request(["snapshot", "restore"])
        #expect(answer.reply.ok, "\(answer.reply.error ?? "")")
        #expect(answer.display?.playlist?.key == "k1" && answer.display?.playlist?.index == 1 && answer.display?.playlist?.name == "Вечер")
        #expect(answer.wallpaper?.playlistKey == "k1")
        let again = try #require(answer.display?.playlist?.nextChangeSeconds)
        #expect(abs(again - left) < 5, "the time until the next change is the snapshot's: \(again) against \(left)")

        // Replaced by a single wallpaper: the playlist comes back.
        let single = try TestWallpapers.patternScene(in: agent.runtime, name: "single")
        answer = try await agent.request(["set", single.path])
        #expect(answer.reply.ok && answer.display?.playlist == nil)
        answer = try await agent.request(["snapshot", "restore"])
        #expect(answer.reply.ok && answer.display?.playlist?.key == "k1" && answer.wallpaper?.playlistKey == "k1")
        await agent.quit()
    }

    @Test func aSnapshotPutsTheLayoutAndEachDisplaysOwnWallpaperBack() async throws {
        let agent = try sceneAgent(split: 2)
        try await agent.start(["--no-restore"])
        let displays = try await agent.status().reply.state.displays.map(\.id)
        #expect(displays.count == 2)
        guard displays.count == 2 else { await agent.quit(); return }
        let left = try TestWallpapers.patternScene(in: agent.runtime, name: "left")
        let right = try TestWallpapers.patternScene(in: agent.runtime, name: "right")
        #expect(try await agent.request(["set", left.path, "--display", String(displays[0])]).reply.ok)
        #expect(try await agent.request(["set", right.path, "--display", String(displays[1])]).reply.ok)
        var answer = try await agent.request(["snapshot", "take"])
        #expect(answer.reply.state.snapshot?.layout == "separate" && answer.reply.state.snapshot?.entries == 2)

        answer = try await agent.request(["set-layout", "clone"])
        #expect(answer.reply.ok && answer.reply.state.layout == "clone")
        #expect(Set(answer.reply.state.displays.compactMap { $0.wallpaper?.source }).count == 1, "one wallpaper on both")
        answer = try await agent.request(["snapshot", "restore"])
        #expect(answer.reply.ok, "\(answer.reply.error ?? "")")
        #expect(answer.reply.state.layout == "separate")
        func source(_ id: UInt32) -> String? { answer.reply.state.displays.first { $0.id == id }?.wallpaper?.source }
        #expect(source(displays[0]) == left.path && source(displays[1]) == right.path)

        // Into a span and back out of it: the sessions are made anew and show the snapshot's.
        answer = try await agent.request(["set-layout", "span"])
        #expect(answer.reply.ok && answer.reply.state.layout == "span")
        answer = try await agent.request(["snapshot", "restore"])
        #expect(answer.reply.ok && answer.reply.state.layout == "separate" && answer.reply.state.span == nil)
        #expect(source(displays[0]) == left.path && source(displays[1]) == right.path)
        await agent.quit()
    }

    // MARK: Preset files

    /// A web wallpaper (folder `100`) whose page asks for four files under `files/` and one
    /// beside them, and a preset of it (folder `200`) that brings two of the four.
    func presetTree(in folder: URL) throws -> (base: URL, preset: URL) {
        let base = folder.appendingPathComponent("items/100", isDirectory: true)
        let preset = folder.appendingPathComponent("items/200", isDirectory: true)
        let manager = FileManager.default
        try manager.createDirectory(at: base.appendingPathComponent("files"), withIntermediateDirectories: true)
        try manager.createDirectory(at: preset.appendingPathComponent("files/deep"), withIntermediateDirectories: true)
        try Data(#"{"type":"web","file":"index.html","title":"Base page","general":{"properties":{"speed":{"order":1,"text":"Speed","type":"slider","min":0,"max":5,"value":1}}}}"#.utf8)
            .write(to: base.appendingPathComponent("project.json"))
        try Data("""
        <!doctype html><html><head><link rel="stylesheet" href="style.css"></head><body style="margin:0;background:#123">
        <img src="files/from-preset.png"><img src="files/deep/also-from-preset.png">
        <img src="files/own.png"><img src="files/missing.png">
        </body></html>
        """.utf8).write(to: base.appendingPathComponent("index.html"))
        try Data("body { color: white }".utf8).write(to: base.appendingPathComponent("style.css"))
        try Data("the item's own".utf8).write(to: base.appendingPathComponent("files/own.png"))
        try Data(#"{"title":"The preset","dependency":"100","preset":{"speed":2}}"#.utf8).write(to: preset.appendingPathComponent("project.json"))
        try Data("from the preset".utf8).write(to: preset.appendingPathComponent("files/from-preset.png"))
        try Data("from the preset too".utf8).write(to: preset.appendingPathComponent("files/deep/also-from-preset.png"))
        try Data("the preset's copy is never used".utf8).write(to: preset.appendingPathComponent("files/own.png"))
        return (base, preset)
    }

    func files(_ answer: TestAgent.Answer) -> WebStatus.Files? { answer.wallpaper?.renderer?.web?.files }

    @Test func aPresetsFilesAreServedBehindTheItemsOwn() async throws {
        let agent = try TestAgent(environment: ["DRIFTGLASS_TEST_HOOKS": "1", "DRIFTGLASS_TEST_POWER": "ac"])
        try await agent.start(["--no-restore"])
        let tree = try presetTree(in: agent.runtime)
        #expect(try await agent.status().reply.state.capabilities?.contains("preset-files") == true)

        // Without the second root: what the agent did before. Three of the four find nothing.
        #expect(try await agent.request(["set", tree.base.path]).reply.ok)
        var (met, answer) = try await agent.waitForStatus { self.files($0)?.underFiles == 4 }
        #expect(met, "\(String(describing: files(answer)))")
        #expect(files(answer) == WebStatus.Files(answered: 3, unanswered: 3, underFiles: 4, underFilesUnanswered: 3, presetRoot: false, fromPreset: 0),
                "\(String(describing: files(answer)))")
        #expect(answer.wallpaper?.presetRoot == nil)

        // With `presetRoot`: the preset's two are answered, the item's own comes from the item.
        var reply = try agent.send(["request": "set", "path": tree.base.path, "presetRoot": tree.preset.path])
        #expect(reply.ok, "\(reply.error ?? "")")
        (met, answer) = try await agent.waitForStatus { self.files($0)?.underFiles == 4 }
        #expect(met, "\(String(describing: files(answer)))")
        #expect(files(answer) == WebStatus.Files(answered: 5, unanswered: 1, underFiles: 4, underFilesUnanswered: 1, presetRoot: true, fromPreset: 2),
                "\(String(describing: files(answer)))")
        #expect(answer.wallpaper?.presetRoot == tree.preset.path)
        #expect(await agent.control(["status"]).output.contains("preset files: \(tree.preset.path)"))

        // It is saved with the wallpaper: after a restart the preset's files are served again.
        await agent.quit()
        try await agent.start()
        (met, answer) = try await agent.waitForStatus(timeout: 30) { self.files($0)?.underFiles == 4 }
        #expect(met && files(answer)?.fromPreset == 2 && answer.wallpaper?.presetRoot == tree.preset.path, "\(String(describing: files(answer)))")

        // The preset itself as the wallpaper: its own folder is the second root without being
        // named, and the item it depends on is what shows.
        answer = try await agent.request(["set", tree.preset.path])
        #expect(answer.reply.ok, "\(answer.reply.error ?? "")")
        (met, answer) = try await agent.waitForStatus { self.files($0)?.underFiles == 4 }
        #expect(met && files(answer)?.fromPreset == 2 && files(answer)?.underFilesUnanswered == 1, "\(String(describing: files(answer)))")
        #expect(answer.wallpaper?.presetRoot == tree.preset.path && answer.wallpaper?.preset?.dependency == "100")
        #expect(answer.wallpaper?.title == "The preset")

        // The folder itself named `files` works as the root too.
        answer = try await agent.request(["set", tree.base.path, "--preset-root", tree.preset.appendingPathComponent("files").path])
        (met, answer) = try await agent.waitForStatus { self.files($0)?.underFiles == 4 }
        #expect(met && files(answer)?.fromPreset == 2, "\(String(describing: files(answer)))")

        // A preset folder that is not there refuses the set and leaves what shows.
        reply = try agent.send(["request": "set", "path": tree.base.path, "presetRoot": agent.runtime.appendingPathComponent("nowhere").path])
        #expect(!reply.ok && reply.code == "not-found" && reply.error?.contains("presetRoot") == true)
        #expect(reply.state.displays.first?.wallpaper?.presetRoot != nil, "the wallpaper of before still shows")
        reply = try agent.send(["request": "set", "path": tree.base.path, "presetRoot": "relative"])
        #expect(!reply.ok && reply.code == "bad-request")
        await agent.quit()
    }

    @Test func aWallpaperThatIsNoWebPageTakesAPresetRootAndServesNothing() async throws {
        let agent = try sceneAgent()
        try await agent.start(["--no-restore"])
        let scene = try TestWallpapers.patternScene(in: agent.runtime)
        let preset = agent.runtime.appendingPathComponent("some-preset", isDirectory: true)
        try FileManager.default.createDirectory(at: preset.appendingPathComponent("files"), withIntermediateDirectories: true)
        let reply = try agent.send(["request": "set", "path": scene.path, "presetRoot": preset.path])
        #expect(reply.ok, "a client sends what is saved for the wallpaper whatever its kind: \(reply.error ?? "")")
        #expect(reply.state.displays.first?.wallpaper?.kind == "scene" && reply.state.displays.first?.wallpaper?.presetRoot == nil)
        await agent.quit()
    }

    // MARK: The Steam row

    /// A stand-in for `driftglass-steamrow`: it notes how it was called and answers what the
    /// file `mode` says.
    func fakeHelper(in folder: URL) throws -> URL {
        let directory = folder.appendingPathComponent("row", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let helper = directory.appendingPathComponent("fake-steamrow")
        try Data("""
        #!/bin/sh
        D="\(directory.path)"
        echo "$@" >> "$D/calls"
        case "$(cat "$D/mode" 2>/dev/null)" in
          running) echo '{"installed":true,"patched":false,"steamRunning":true,"changeNumber":41,"launcher":"present","result":"steam-running","detail":"a Steam client runs","backup":null}'; exit 3 ;;
          garbage) echo 'boom'; exit 1 ;;
          *) echo '{"installed":true,"patched":true,"steamRunning":false,"changeNumber":42,"launcher":"written","result":"patched","detail":null,"backup":"/nowhere/appinfo.vdf"}'; exit 0 ;;
        esac
        """.utf8).write(to: helper)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: helper.path)
        return helper
    }

    func mode(_ helper: URL, _ text: String) throws {
        try Data(text.utf8).write(to: helper.deletingLastPathComponent().appendingPathComponent("mode"))
    }

    func calls(_ helper: URL) -> [String] {
        let text = (try? String(contentsOf: helper.deletingLastPathComponent().appendingPathComponent("calls"), encoding: .utf8)) ?? ""
        return text.split(separator: "\n").map(String.init)
    }

    func row(_ answer: TestAgent.Answer) -> SteamRowStatus? { answer.reply.state.steamRow }

    @Test func theHelperRunsAtTheStartAndAfterTheClientEndsAndNotInALoop() async throws {
        let agent = try TestAgent(environment: ["DRIFTGLASS_TEST_HOOKS": "1", "DRIFTGLASS_TEST_POWER": "ac",
                                                SteamRowHelper.intervalVariable: "4", SteamRowHelper.processesVariable: "1"])
        let helper = try fakeHelper(in: agent.runtime)
        agent.setEnvironment(SteamRowHelper.helperVariable, helper.path)
        try mode(helper, "running")
        try await agent.start(["--no-restore"])
        #expect(try await agent.status().reply.state.capabilities?.contains("steam-row") == true)

        // At the start, while a client runs: the helper says so, and that is the state.
        var (met, answer) = try await agent.waitForStatus { self.row($0)?.runs == 1 && self.row($0)?.running == false }
        #expect(met, "\(String(describing: row(answer)))")
        var status = try #require(row(answer))
        #expect(status.lastResult == "steam-running" && status.lastDetail == "a Steam client runs" && status.lastExit == 3)
        #expect(status.installed && !status.patched && status.steamRunning && status.changeNumber == 41)
        let firstRun = try #require(status.lastRunAt)
        #expect(abs(firstRun - Date().timeIntervalSince1970) < 30)
        #expect(calls(helper) == ["patch --if-needed --json"])

        // The client goes on running: nothing is run again.
        try await Task.sleep(nanoseconds: 3_000_000_000)
        #expect(row(try await agent.status())?.runs == 1 && calls(helper).count == 1)

        // Its last process ends: one run, and the record is patched.
        try mode(helper, "patched")
        try agent.hook("steam-processes", ["count": 0])
        (met, answer) = try await agent.waitForStatus { self.row($0)?.runs == 2 && self.row($0)?.running == false }
        #expect(met, "\(String(describing: row(answer)))")
        status = try #require(row(answer))
        #expect(status.lastResult == "patched" && status.lastDetail == nil && status.lastExit == 0)
        #expect(status.installed && status.patched && !status.steamRunning && status.launcher == "written" && status.changeNumber == 42)
        let secondRun = try #require(status.lastRunAt)
        #expect(calls(helper) == ["patch --if-needed --json", "patch --if-needed --json"])

        // And no loop: the client stays away, the helper is not asked again.
        try await Task.sleep(nanoseconds: 3_500_000_000)
        #expect(row(try await agent.status())?.runs == 2 && calls(helper).count == 2)

        // Started and ended twice in a row: the second end waits for the interval to be over
        // (four seconds here; a minute in a real agent).
        try agent.hook("steam-processes", ["count": 2])
        #expect(row(try await agent.status())?.steamRunning == true)
        try agent.hook("steam-processes", ["count": 0])
        (met, answer) = try await agent.waitForStatus { self.row($0)?.runs == 3 && self.row($0)?.running == false }
        #expect(met, "\(String(describing: row(answer)))")
        let thirdRun = try #require(row(answer)?.lastRunAt)
        #expect(thirdRun - secondRun >= 3.9)
        try agent.hook("steam-processes", ["count": 1])
        try agent.hook("steam-processes", ["count": 0])
        #expect(row(try await agent.status())?.runs == 3, "not at once: the last run was a moment ago")
        (met, answer) = try await agent.waitForStatus { self.row($0)?.runs == 4 && self.row($0)?.running == false }
        #expect(met, "\(String(describing: row(answer)))")
        let fourthRun = try #require(row(answer)?.lastRunAt)
        #expect(fourthRun - thirdRun >= 3.9, "\(fourthRun - thirdRun) s between two runs")
        #expect(await agent.control(["status"]).output.contains("steam row: installed true, patched true"))
        #expect(agent.log.contains("steam row: the helper said patched"))
        await agent.quit()
        #expect(calls(helper).count == 4)
    }

    @Test func aMissingOrFailingHelperIsStateNeverALoop() async throws {
        // Missing.
        var agent = try TestAgent(environment: ["DRIFTGLASS_TEST_HOOKS": "1", SteamRowHelper.intervalVariable: "0.5"])
        agent.setEnvironment(SteamRowHelper.helperVariable, agent.runtime.appendingPathComponent("row/not-there").path)
        try await agent.start(["--no-restore"])
        var (met, answer) = try await agent.waitForStatus { self.row($0)?.runs == 1 }
        #expect(met)
        #expect(row(answer)?.lastResult == "helper-missing" && row(answer)?.lastDetail?.contains("no row helper at") == true)
        #expect(row(answer)?.installed == false && row(answer)?.patched == false && row(answer)?.running == false)
        try await Task.sleep(nanoseconds: 2_500_000_000)
        #expect(row(try await agent.status())?.runs == 1, "nothing asks again by itself")
        await agent.quit()

        // Failing: it prints nothing that can be read.
        agent = try TestAgent(environment: ["DRIFTGLASS_TEST_HOOKS": "1", SteamRowHelper.intervalVariable: "0.5"])
        let helper = try fakeHelper(in: agent.runtime)
        agent.setEnvironment(SteamRowHelper.helperVariable, helper.path)
        try mode(helper, "garbage")
        try await agent.start(["--no-restore"])
        (met, answer) = try await agent.waitForStatus { self.row($0)?.runs == 1 && self.row($0)?.running == false }
        #expect(met)
        #expect(row(answer)?.lastResult == "helper-failed" && row(answer)?.lastDetail?.contains("exit status 1") == true)
        try await Task.sleep(nanoseconds: 2_500_000_000)
        #expect(row(try await agent.status())?.runs == 1 && calls(helper).count == 1, "a failure is not tried again")
        // The agent itself is untouched by it.
        #expect(try await agent.request(["pause"]).reply.ok)
        await agent.quit()
    }

    @Test func anAgentThatIsNotTheOwnersRunsNoHelper() async throws {
        // No override, no fake root: the state says that this agent does not touch Steam.
        let agent = try TestAgent(environment: ["DRIFTGLASS_TEST_HOOKS": "1"])
        let helper = try fakeHelper(in: agent.runtime)
        try await agent.start(["--no-restore"])
        var answer = try await agent.status()
        #expect(row(answer) == SteamRowStatus(lastResult: "disabled", lastDetail: "this agent does not touch Steam: its run-time directory is not the application's own"))
        // The injected list still drives `steamRunning`, and still nothing runs.
        try agent.hook("steam-processes", ["count": 1])
        #expect(row(try await agent.status())?.steamRunning == true)
        try agent.hook("steam-processes", ["count": 0])
        try await Task.sleep(nanoseconds: 1_000_000_000)
        answer = try await agent.status()
        #expect(row(answer)?.runs == 0 && row(answer)?.steamRunning == false && calls(helper).isEmpty)
        #expect(throws: (any Error).self) { try agent.hook("steam-processes", ["count": -1]) }
        await agent.quit()

        // Without the test mode the override is not honoured and the hook is no request.
        let plain = try TestAgent(environment: [SteamRowHelper.helperVariable: helper.path])
        try await plain.start(["--no-restore"])
        try await Task.sleep(nanoseconds: 1_000_000_000)
        #expect(row(try await plain.status())?.lastResult == "disabled" && calls(helper).isEmpty)
        #expect(plain.log.contains("steam row: no helper is run"))
        await plain.quit()
    }
}
