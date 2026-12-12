import Foundation
import Testing
@testable import AgentCore

/// Regression tests through the agent for the review of increment 4's second agent stage. The
/// scenes are drawn by the engine-less test host; time is the agent's test clock.
@Suite("Increment 4 review fixes through the agent", .serialized, .showsWindows)
struct ReviewFourEndToEndTests {
    func agent(_ extra: [String: String] = [:]) throws -> TestAgent {
        let agent = try TestAgent(environment: ["DRIFTGLASS_SCENEHOST_MIRAGE": TestBinaries.testHost.path, "DRIFTGLASS_SCENE_ENGINE": "mirage",
                                                "DRIFTGLASS_TEST_HOOKS": "1", "DRIFTGLASS_TEST_CLOCK": "manual",
                                                "DRIFTGLASS_TEST_POWER": "ac"].merging(extra) { $1 })
        agent.setEnvironment("DRIFTGLASS_ASSETS", try agent.makeAssets().path)
        return agent
    }

    func scene(_ agent: TestAgent, _ name: String, colour: String = "1 0 0") throws -> [String: Any] {
        let item = try TestWallpapers.patternScene(in: agent.runtime, name: name)
        return ["key": name, "path": item.path, "properties": ["topleft": colour]]
    }

    func setPlaylist(_ agent: TestAgent, _ playlist: [String: Any]) throws -> ControlReply {
        try agent.send(["request": "set-playlist", "playlist": playlist])
    }

    /// Samples the scene hosts of the agent until `done`, keeping the most seen at once.
    final class HostWatch: @unchecked Sendable {
        var most = 0
        var done = false
        var task: Task<Void, Never>?

        init(pid: Int32) {
            task = Task { [self] in
                while !done {
                    most = max(most, await TestAgent.children(of: pid, matching: "scenehost-test").count)
                    try? await Task.sleep(nanoseconds: 10_000_000)
                }
            }
        }

        func finish() async -> Int {
            done = true
            await task?.value
            return most
        }
    }

    // MARK: High: a playlist of 500 items

    @Test func aPlaylistOfFiveHundredItemsInTheAppsEncodingIsTaken() async throws {
        let agent = try agent()
        try await agent.start(["--no-restore"])
        let first = try TestWallpapers.patternScene(in: agent.runtime, name: "first")
        let library = agent.runtime.appendingPathComponent("Driftglass/library/items").path
        var items: [[String: Any]] = []
        for index in 0..<PlaylistSpec.maximumItems {
            let key = "local-\(UUID().uuidString)"
            var properties: [String: Any] = ["topleft": "0 0 1"]
            for property in 0..<10 { properties["property\(property)"] = Double(property) * 0.5 }
            items.append(["key": key, "path": index == 0 ? first.path : "\(library)/\(key)", "muted": true, "engine": "auto",
                          "properties": properties,
                          "options": ["volume": 0.5, "rate": 1, "scaling": "fill", "background": "0 0 0", "flip": false, "fps": 30]])
        }
        let request: [String: Any] = ["request": "set-playlist",
                                      "playlist": ["name": "Все", "items": items, "order": "sequence", "mode": "timer", "interval": 600]]
        // JSONSerialization escapes every "/" as the app's encoder does.
        let line = String(decoding: try JSONSerialization.data(withJSONObject: request), as: UTF8.self)
        #expect(line.utf8.count > 64 * 1024 && line.contains(#"\/"#), "\(line.utf8.count) bytes")
        let reply = try ControlReply.decode(line: try ControlSocketClient.roundTrip(
            line: line, socketPath: agent.runtime.appendingPathComponent("agent.sock").path, timeout: 120))
        #expect(reply.ok, "\(reply.code ?? ""): \(reply.error ?? "")")
        let playlist = try #require(reply.state.displays.first?.playlist)
        #expect(playlist.count == PlaylistSpec.maximumItems && playlist.index == 0 && playlist.key == items[0]["key"] as? String)
        #expect(reply.state.displays.first?.wallpaper?.properties?.first { $0.name == "topleft" }?.value == .string("0 0 1"))
        print("MEASURE set-playlist of \(PlaylistSpec.maximumItems) items: \(line.utf8.count) bytes in one line")
        await agent.quit()
    }

    // MARK: Medium: rules that arrive while a wallpaper starts

    /// The host takes three seconds for every load; the rules change one second into it.
    @Test func rulesThatArriveWhileAWallpaperStartsReachIt() async throws {
        let agent = try agent(["DRIFTGLASS_TEST_SCENEHOST_ARGS": "--fault slow-load=3000"])
        try await agent.start(["--no-restore"])
        let one = try TestWallpapers.patternScene(in: agent.runtime, name: "one")
        let width = 2500

        // A plain start (`set`, and transition none).
        let set = Task { try await agent.request(["set", one.path]) }
        try await Task.sleep(nanoseconds: 1_000_000_000)
        let rules = try await agent.request(["set-rules", "fps=15", "sceneScale=0.5"])
        #expect(rules.reply.ok)
        let shown = try await set.value
        #expect(shown.reply.ok, "\(shown.reply.error ?? "")")
        var (met, answer) = try await agent.waitForStatus(timeout: 15) {
            $0.scene?.frameRate == 15 && $0.scene?.sceneScale == 0.5 && ($0.scene?.frames ?? 0) > 0
        }
        #expect(met, "frame rate \(String(describing: answer.scene?.frameRate)), scale \(String(describing: answer.scene?.sceneScale))")
        #expect(answer.wallpaper?.options?.fps == 15)

        // A fade from a scene to a scene; the rules go back to their defaults during it.
        let reply = try setPlaylist(agent, ["name": "F", "items": [try scene(agent, "fa"), try scene(agent, "fb", colour: "0 0 1")],
                                            "transition": "fade", "transitionSeconds": 0.5])
        #expect(reply.ok)
        (met, answer) = try await agent.waitForStatus(timeout: 15) { $0.scene?.frameRate == 15 && $0.scene?.sceneScale == 0.5 }
        #expect(met, "the first item starts with the rules: \(String(describing: answer.scene?.frameRate))")
        let step = Task { try await agent.request(["next"]) }
        try await Task.sleep(nanoseconds: 1_000_000_000)
        let back = try agent.send(["request": "set-rules", "rules": ["fps": NSNull(), "sceneScale": NSNull()]])
        #expect(back.ok && back.state.rules?.fps == 30 && back.state.rules?.sceneScale == 1)
        let stepped = try await step.value
        #expect(stepped.reply.ok && stepped.display?.playlist?.key == "fb", "\(stepped.reply.error ?? "")")
        (met, answer) = try await agent.waitForStatus(timeout: 15) {
            $0.display?.playlist?.key == "fb" && $0.scene?.frameRate == 30 && $0.scene?.sceneScale == 1 && ($0.scene?.width ?? 0) >= width
        }
        #expect(met, "after the fade: frame rate \(String(describing: answer.scene?.frameRate)), scale \(String(describing: answer.scene?.sceneScale)), width \(String(describing: answer.scene?.width))")
        #expect(answer.wallpaper?.options?.fps == 30)
        await agent.quit()
    }

    // MARK: Medium: the sound of a playlist item from the menu

    @Test func soundFromTheMenuStaysWithThePlaylistItem() async throws {
        let agent = try agent()
        try await agent.start(["--no-restore"])
        var a = try scene(agent, "a"), b = try scene(agent, "b")
        a["muted"] = false
        b["muted"] = false
        let reply = try setPlaylist(agent, ["name": "S", "items": [a, b]])
        #expect(reply.ok && reply.state.displays.first?.wallpaper?.muted == false)
        try agent.hook("menu-click", ["action": "sound-off"])
        #expect(try await agent.status().wallpaper?.muted == true)
        var step = try await agent.request(["next"])
        #expect(step.display?.playlist?.key == "b" && step.wallpaper?.muted == false)
        step = try await agent.request(["previous"])
        #expect(step.display?.playlist?.key == "a" && step.wallpaper?.muted == true, "the menu's choice stays with the item")
        // Saved with the playlist: it comes back after a restart.
        await agent.quit()
        try await agent.start([])
        // The restored playlist names its item before the item shows (a full run of 2026-11-29
        // read the status in between: key "a", no wallpaper yet), so wait for the wallpaper too.
        let (met, again) = try await agent.waitForStatus { $0.display?.playlist?.key == "a" && $0.wallpaper != nil }
        #expect(met && again.wallpaper?.muted == true, "\(String(describing: again.wallpaper?.muted))")
        // The request does the same.
        let unmuted = try await agent.request(["unmute"])
        #expect(unmuted.reply.ok)
        _ = try await agent.request(["next"])
        let backAgain = try await agent.request(["previous"])
        #expect(backAgain.wallpaper?.muted == false)
        await agent.quit()
    }

    // MARK: Medium: an item the display gives up on

    /// The scene crashes after 20 frames every time; the video plays. The display gives up on
    /// the scene after two rebuilds, and the playlist records that and goes on with the video.
    @Test(.enabled(if: TestWallpapers.videoClip != nil, "needs content/test-clips/drift-2560x1664-30fps-h264.mp4"))
    func anItemTheDisplayGivesUpOnIsSkipped() async throws {
        let agent = try agent(["DRIFTGLASS_TEST_SCENEHOST_ARGS": "--fault crash-after-frames=20"])
        try await agent.start(["--no-restore"])
        let clip = try #require(TestWallpapers.videoClip)
        let reply = try setPlaylist(agent, ["name": "G", "mode": "timer", "interval": 600,
                                            "items": [try scene(agent, "s"), ["key": "v", "path": clip.path]]])
        #expect(reply.ok && reply.state.displays.first?.playlist?.key == "s")
        let (met, answer) = try await agent.waitForStatus(timeout: 30) { $0.display?.playlist?.key == "v" }
        #expect(met, "error \(answer.display?.error ?? "none"), key \(answer.display?.playlist?.key ?? "none")")
        let failure = try #require(answer.display?.playlist?.failures.first)
        #expect(failure.key == "s" && failure.code == "renderer-failed" && failure.error.contains("rebuilds"), "\(failure)")
        #expect(answer.wallpaper?.kind == "video" && answer.display?.error == nil)
        #expect(answer.display?.playlist?.nextChangeSeconds == 600, "the change to the video starts the count again")
        #expect(agent.log.contains("(s) was lost [renderer-failed]"))
        await agent.quit()
    }

    /// Every item crashes: each is given up on once, then the playlist waits for its next change
    /// instead of going round for ever. The Russian menu says so without English text.
    @Test func whenEveryItemIsGivenUpOnThePlaylistWaits() async throws {
        let agent = try agent(["DRIFTGLASS_TEST_SCENEHOST_ARGS": "--fault crash-after-frames=20"])
        try await agent.start(["--no-restore"])
        let reply = try setPlaylist(agent, ["name": "Все падают", "mode": "manual",
                                            "items": [try scene(agent, "c0"), try scene(agent, "c1")]])
        #expect(reply.ok)
        var (met, answer) = try await agent.waitForStatus(timeout: 40) {
            $0.display?.playlist?.failures.count == 2 && $0.display?.wallpaper == nil && $0.display?.error != nil
        }
        #expect(met, "failures \(String(describing: answer.display?.playlist?.failures.map(\.key))), error \(answer.display?.error ?? "none")")
        #expect(answer.display?.playlist?.key == nil && answer.display?.errorCode == "renderer-failed")
        // It stays so: no further item is tried.
        try await Task.sleep(nanoseconds: 3_000_000_000)
        answer = try await agent.status()
        #expect(answer.display?.wallpaper == nil)
        #expect(agent.log.components(separatedBy: "was lost [renderer-failed]").count - 1 == 2, "two losses, no loop")
        #expect(await TestAgent.children(of: agent.pid, matching: "scenehost-test").isEmpty)

        let entries = (try agent.hook("menu")["menu"] as? [[String: Any]]) ?? []
        let titles = entries.compactMap { $0["title"] as? String }
        // Increment 11: one grey line says what went wrong; its tooltip has the lines of before.
        #expect(titles.first == "Ошибка: обои не запустились или перестали работать", "\(titles)")
        #expect((entries.first?["detail"] as? String)?.hasPrefix("Плейлист не смог показать обои: видны системные обои") == true, "\(entries.first ?? [:])")
        #expect(!titles.contains { $0.contains("rebuild") }, "no English in the menu: \(titles)")
        #expect(entries.contains { ($0["detail"] as? String)?.contains("rebuilds") == true }, "the English text is the tooltip")
        // The owner's next tries again.
        let step = try await agent.request(["next"])
        #expect(step.display?.playlist?.key != nil || step.display?.wallpaper != nil || !step.reply.ok)
        await agent.quit()
    }

    // MARK: Medium: never two scene hosts in a chain of fades that fail

    @Test func aChainOfScenesThatFailWithFadesNeverRunsTwoHosts() async throws {
        let agent = try agent(["DRIFTGLASS_TEST_SCENEHOST_ARGS": "--fail-items bad"])
        try await agent.start(["--no-restore"])
        let items = [try scene(agent, "good0"), try scene(agent, "bad1"), try scene(agent, "bad2"), try scene(agent, "bad3"),
                     try scene(agent, "good4", colour: "0 0 1")]
        let reply = try setPlaylist(agent, ["name": "C", "items": items, "transition": "fade", "transitionSeconds": 0.5])
        #expect(reply.ok)
        _ = try await agent.waitForStatus { ($0.scene?.frames ?? 0) > 5 }
        let watch = HostWatch(pid: agent.pid)
        let step = try await agent.request(["next"])
        #expect(step.reply.ok && step.display?.playlist?.key == "good4", "\(step.reply.error ?? "")")
        #expect(step.display?.playlist?.failures.map(\.key) == ["bad1", "bad2", "bad3"])
        try await Task.sleep(nanoseconds: 1_000_000_000)
        #expect(await watch.finish() == 1, "two scene hosts at once")
        #expect(!agent.log.contains("starting a scene host again"), "the old host is not started between the attempts")

        // Back over the failing ones to the first: it is kept and goes on with one host.
        let watchBack = HostWatch(pid: agent.pid)
        let back = try await agent.request(["previous"])
        #expect(back.reply.ok && back.display?.playlist?.key == "good0", "\(back.reply.error ?? "")")
        try await Task.sleep(nanoseconds: 1_000_000_000)
        #expect(await watchBack.finish() == 1)

        // All that follow fail: the wallpaper that shows stays and gets its host back once.
        let failing = try setPlaylist(agent, ["name": "C", "items": [items[0], items[1], items[2]], "transition": "fade",
                                              "transitionSeconds": 0.5])
        #expect(failing.ok)
        let watchStay = HostWatch(pid: agent.pid)
        let stay = try await agent.request(["next"])
        #expect(stay.display?.playlist?.key == "good0", "\(stay.reply.error ?? "")")
        let (met, answer) = try await agent.waitForStatus { $0.display?.playing == true && ($0.scene?.hostPid ?? 0) > 0 }
        #expect(met, "the wallpaper that stayed plays again: \(String(describing: answer.display?.playing))")
        #expect(await watchStay.finish() == 1)
        #expect(agent.log.components(separatedBy: "the wallpaper that stayed after the fade goes on").count - 1 == 1)
        await agent.quit()
    }

    /// The old scene's host is being started again (after an idle end) when the fade begins:
    /// the fade waits for it and ends it before the new host starts.
    @Test func aFadeWaitsForAHostThatIsBeingStartedAgain() async throws {
        let agent = try agent(["DRIFTGLASS_TEST_SCENEHOST_ARGS": "--fault slow-load=1500", "DRIFTGLASS_SCENE_IDLE_SECONDS": "0.5"])
        try await agent.start(["--no-restore"])
        // 1.1.0: a covered wallpaper plays on by default (whenCovered run); this test is about one
        // that the cover holds.
        #expect(try await agent.request(["set-rules", "whenCovered=pause"]).reply.ok)
        let reply = try setPlaylist(agent, ["name": "R", "items": [try scene(agent, "r0"), try scene(agent, "r1", colour: "0 0 1")],
                                            "transition": "fade", "transitionSeconds": 0.5])
        #expect(reply.ok)
        // Covered until the host is ended for being idle.
        try agent.hook("occlusion", ["covered": true])
        var (met, _) = try await agent.waitForStatus(timeout: 10) { ($0.scene?.hostPid ?? 1) == 0 }
        #expect(met, "the host ended while nobody could see it")
        let watch = HostWatch(pid: agent.pid)
        // Seen again: the host is started again (1.5 s load), and the change comes during that.
        try agent.hook("occlusion", ["covered": false])
        try await Task.sleep(nanoseconds: 300_000_000)
        let step = try await agent.request(["next"])
        #expect(step.reply.ok && step.display?.playlist?.key == "r1", "\(step.reply.error ?? "")")
        (met, _) = try await agent.waitForStatus { ($0.scene?.frames ?? 0) > 3 }
        #expect(met)
        try await Task.sleep(nanoseconds: 800_000_000)
        #expect(await watch.finish() == 1, "two scene hosts at once")
        #expect(agent.log.contains("waiting for the host that is being started before another scene is faded in"))
        await agent.quit()
    }

    // MARK: Low: a burst of changes with long fades

    @Test func aBurstOfChangesKeepsOneRendererFadingOut() async throws {
        let agent = try agent()
        try await agent.start(["--no-restore"])
        let items = try (0..<4).map { try scene(agent, "burst\($0)", colour: ["1 0 0", "0 0 1", "0 1 0", "1 1 1"][$0]) }
        let reply = try setPlaylist(agent, ["name": "B", "items": items, "transition": "fade", "transitionSeconds": 5])
        #expect(reply.ok)
        _ = try await agent.waitForStatus { ($0.scene?.frames ?? 0) > 3 }
        let watch = HostWatch(pid: agent.pid)
        for _ in 0..<8 {
            let step = try await agent.request(["next"])
            #expect(step.reply.ok)
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        #expect(await watch.finish() == 1)
        #expect(agent.log.contains("the fade that was still running was ended for the next one"))
        let footprint = try await agent.status().reply.state.process.footprintBytes
        print("MEASURE agent footprint after 8 changes with 5 s fades: \(footprint / 1_048_576) MB")
        #expect(footprint < 200 * 1_048_576, "\(footprint / 1_048_576) MB")
        await agent.quit()
    }
}
