import Darwin
import Foundation
import Testing
@testable import AgentCore

/// The picture check through the agent as a process and its socket (increment 5, capability
/// `picture-check`; docs/02-architecture.md, "Agent: a scene that draws nothing"), with the times
/// of the contract: looks at 1, 2, 3 and 4 s of playing time. The engine-less test host stands in
/// for both engines; its `--picture flat` is a scene that loads and draws one colour.
///
/// Nothing shows on the owner's desktop: the agent's window is the hidden test window, and the
/// check reads the frames the host delivered, not the screen.
///
/// Every test starts its own agent in a throw-away run-time directory and ends it. One agent at
/// a time (`.serialized`).
@Suite("Agent end to end: the picture check", .serialized, .showsWindows)
struct PictureCheckEndToEndTests {
    private func twoTestEngines(wm: String = "", mirage: String = "") throws -> TestAgent {
        var environment = ["DRIFTGLASS_SCENEHOST_WM": TestBinaries.testHost.path,
                           "DRIFTGLASS_SCENEHOST_MIRAGE": TestBinaries.testHost.path,
                           "DRIFTGLASS_TEST_HOOKS": "1"]
        if !wm.isEmpty { environment["DRIFTGLASS_TEST_SCENEHOST_ARGS_WM"] = wm }
        if !mirage.isEmpty { environment["DRIFTGLASS_TEST_SCENEHOST_ARGS_MIRAGE"] = mirage }
        let agent = try TestAgent(environment: environment)
        agent.setEnvironment("DRIFTGLASS_ASSETS", try agent.makeAssets().path)
        return agent
    }

    private func hosts(of agent: TestAgent) async -> [Int32] {
        await TestAgent.children(of: agent.pid, matching: "scenehost")
    }

    private func finish(_ agent: TestAgent) async {
        let children = await hosts(of: agent)
        await agent.quit()
        for host in children {
            #expect(await TestAgent.waitUntilGone(host), "scene host \(host) outlived its agent")
        }
        #expect(!agent.isRunning, "the agent is still running")
    }

    /// What the menu says: its titles, and the lines of the tooltip of its grey first line
    /// (since increment 11 the menu is Wallpaper Engine's, and what it said line by line is
    /// there), each also without the agent's own text in brackets.
    private func menuTitles(_ agent: TestAgent) throws -> [String] {
        let entries = (try agent.hook("menu")["menu"] as? [[String: Any]]) ?? []
        let lines = (entries.first?["detail"] as? String)?.components(separatedBy: "\n") ?? []
        return entries.compactMap { $0["title"] as? String } + lines + lines.compactMap { $0.components(separatedBy: " (").first }
    }

    /// `auto`: the first engine loads the scene and draws nothing, the next one takes its place.
    /// The outcome is remembered for the item and forgotten when the item changes.
    @Test func underAutoABlankPictureLeadsToTheNextEngineAndThatIsRemembered() async throws {
        let agent = try twoTestEngines(wm: "--picture flat")
        try await agent.start(["--no-restore"])
        let capabilities = try #require(try await agent.status().reply.state.capabilities)
        #expect(capabilities.contains("picture-check"), "\(capabilities)")

        let item = try TestWallpapers.patternScene(in: agent.runtime)
        let begun = Date()
        let set = try await agent.request(["set", item.path])
        #expect(set.reply.ok, "\(set.reply.error ?? "")")
        #expect(set.scene?.engine == "wm" && set.scene?.picture == "unchecked", "the load is fine, the picture not looked at yet: \(String(describing: set.scene))")
        #expect(set.scene?.tried == [])
        let first = await agent.control(["status"])
        #expect(first.output.contains("picture: not checked yet"), "\(first.output)")

        let (switched, status) = try await agent.waitForStatus(timeout: 30) { $0.scene?.engine == "mirage" && $0.scene?.picture == "ok" }
        #expect(switched, "\(String(describing: status.scene))")
        #expect(Date().timeIntervalSince(begun) > 4, "not before four looks at one-second steps: \(Date().timeIntervalSince(begun)) s")
        let scene = try #require(status.scene)
        #expect(scene.requested == "auto" && status.wallpaper?.engine == "auto", "the request stays auto")
        #expect(scene.tried?.map(\.engine) == ["wm"] && scene.tried?.first?.code == "scene-blank", "\(String(describing: scene.tried))")
        #expect(scene.tried?.first?.error.contains("drew nothing") == true && scene.tried?.first?.error.contains("during 4 s of playing") == true)
        #expect(scene.hostStarts == 2 && status.display?.playing == true)
        #expect(status.wallpaper?.renderer?.notes.contains { $0.hasPrefix("the scene is shown by the engine mirage: wm loaded the scene and drew nothing") } == true,
                "\(String(describing: status.wallpaper?.renderer?.notes))")
        #expect(await hosts(of: agent) == [scene.hostPid], "the host that drew nothing is gone")
        // In words.
        let text = await agent.control(["status"])
        #expect(text.output.contains("picture: ok"), "\(text.output)")
        #expect(text.output.contains("tried wm [scene-blank]: loaded the scene and drew nothing"), "\(text.output)")
        #expect(try !menuTitles(agent).contains { $0.contains("пустой кадр") }, "the menu has nothing to say about a scene that draws")
        // Remembered like the other outcomes.
        let saved = try PersistedState.load(from: agent.runtime.appendingPathComponent("agent-state.json"))
        let outcome = try #require(saved.sceneOutcomes?[scene.itemKey])
        #expect(outcome.engine == "mirage" && outcome.picture == "ok" && outcome.others.map(\.code) == ["scene-blank"])
        #expect(agent.log.contains("engines were compared; mirage is kept for this scene from now on"))

        // The same scene again: the engine that draws is started at once.
        let again = try await agent.request(["set", item.path])
        #expect(again.scene?.engine == "mirage" && again.scene?.hostStarts == 1, "\(String(describing: again.scene))")
        #expect(again.scene?.tried?.first?.code == "scene-blank" && again.scene?.tried?.first?.error.contains("(compared on 20") == true)
        let (checked, later) = try await agent.waitForStatus(timeout: 15) { $0.scene?.picture == "ok" }
        #expect(checked && later.scene?.engine == "mirage" && later.scene?.hostStarts == 1)

        // The item changes: forgotten, the order of preference counts again.
        try await Task.sleep(nanoseconds: 1_100_000_000)
        try Data("{ }".utf8).write(to: item.appendingPathComponent("scene.json"))
        let changed = try await agent.request(["set", item.path])
        #expect(changed.scene?.engine == "wm" && changed.scene?.tried == [], "\(String(describing: changed.scene))")
        let (anew, last) = try await agent.waitForStatus(timeout: 30) { $0.scene?.engine == "mirage" && $0.scene?.picture == "ok" }
        #expect(anew, "\(String(describing: last.scene))")
        await finish(agent)
    }

    /// A named engine is never switched; every engine blank: the better load report stays; the
    /// answer survives a restart; the menu and the status say it in words.
    @Test func aNamedEngineStaysAndWhenEveryEngineIsBlankTheBetterLoadStays() async throws {
        let agent = try twoTestEngines(wm: "--picture flat --issues 1", mirage: "--picture flat=30,30,30")
        try await agent.start()
        let item = try TestWallpapers.patternScene(in: agent.runtime)

        // By name: wm draws nothing and stays.
        let named = try await agent.request(["set", item.path, "--engine", "wm"])
        #expect(named.reply.ok && named.scene?.engine == "wm" && named.scene?.picture == "unchecked", "\(named.reply.error ?? "")")
        let (found, blank) = try await agent.waitForStatus(timeout: 20) { $0.scene?.picture == "blank" }
        #expect(found, "\(String(describing: blank.scene))")
        #expect(blank.scene?.engine == "wm" && blank.scene?.hostStarts == 1 && blank.scene?.tried == [], "nothing is switched")
        #expect(blank.scene?.pictureColour == "0 0 0" && blank.scene?.pictureLooks == 4)
        #expect(blank.display?.playing == true && blank.display?.error == nil, "a blank picture is not a failure")
        #expect(blank.wallpaper?.renderer?.notes.contains { $0.contains("the engine wm draws nothing") && $0.contains("asked for by name") } == true,
                "\(String(describing: blank.wallpaper?.renderer?.notes))")
        let text = await agent.control(["status"])
        #expect(text.output.contains("picture: BLANK: the scene loaded, but every pixel of its frames was one colour (0 0 0 of 255)"),
                "\(text.output)")
        let titles = try menuTitles(agent)
        #expect(titles.contains("Сцена загрузилась, но рисует пустой кадр"), "\(titles)")
        #expect(titles.contains("Играют"), "\(titles)")
        try await Task.sleep(nanoseconds: 1_000_000_000)
        let still = try await agent.status()
        #expect(still.scene?.engine == "wm" && still.scene?.hostStarts == 1)
        #expect(try PersistedState.load(from: agent.runtime.appendingPathComponent("agent-state.json")).sceneOutcomes?.isEmpty ?? true,
                "a named engine compares nothing")

        // auto: the loads are compared first (mirage has no issue and shows the scene), then
        // mirage's picture is blank, wm is looked at and is blank too: mirage stays.
        let set = try await agent.request(["set", item.path])
        #expect(set.reply.ok && set.scene?.engine == "mirage" && set.scene?.tried?.first?.code == "scene-incomplete", "\(String(describing: set.scene))")
        let (settled, status) = try await agent.waitForStatus(timeout: 45) {
            $0.scene?.engine == "mirage" && $0.scene?.picture == "blank" && $0.scene?.tried?.first?.code == "scene-blank"
        }
        #expect(settled, "\(String(describing: status.scene))")
        let scene = try #require(status.scene)
        #expect(scene.engine == "mirage" && scene.pictureColour == "30 30 30", "the better load report stays: \(scene.engine)")
        #expect(scene.tried?.map(\.engine) == ["wm"], "\(String(describing: scene.tried))")
        #expect(scene.hostStarts == 4, "wm and mirage for the loads, wm for its picture, mirage again: \(scene.hostStarts)")
        #expect(status.wallpaper?.renderer?.notes.contains { $0.contains("the engine mirage draws nothing") && $0.contains("no other engine draws it either") } == true,
                "\(String(describing: status.wallpaper?.renderer?.notes))")
        let alive = await hosts(of: agent)
        #expect(alive == [scene.hostPid], "one host: \(alive)")
        #expect(try menuTitles(agent).contains("Сцена загрузилась, но рисует пустой кадр"))
        let outcome = try #require(try PersistedState.load(from: agent.runtime.appendingPathComponent("agent-state.json")).sceneOutcomes?[scene.itemKey])
        #expect(outcome.engine == "mirage" && outcome.picture == "blank" && outcome.others.map(\.code) == ["scene-blank"])

        // After a restart: one host of the remembered engine, blank again, nothing switched.
        await agent.quit()
        try await agent.start()
        let (restored, after) = try await agent.waitForStatus(timeout: 25) { $0.scene?.picture == "blank" }
        #expect(restored && after.scene?.engine == "mirage" && after.scene?.hostStarts == 1, "\(String(describing: after.scene))")
        #expect(after.scene?.tried?.first?.code == "scene-blank")
        await finish(agent)
    }

    /// Review of increment 5: what is remembered about the engines of an item can be got rid
    /// of. It holds only for the host executables it was found with, and it is dropped when
    /// the owner names an engine, so that «auto» afterwards compares afresh.
    @Test func aRememberedOutcomeIsDroppedWhenAHostIsReplacedOrAnEngineIsNamed() async throws {
        let agent = try twoTestEngines(wm: "--picture flat")
        // The wm engine gets a host file of its own, so that it can be "replaced".
        let ownHost = agent.runtime.appendingPathComponent("scenehost-test-wm")
        try FileManager.default.copyItem(at: TestBinaries.testHost, to: ownHost)
        agent.setEnvironment("DRIFTGLASS_SCENEHOST_WM", ownHost.path)
        try await agent.start(["--no-restore"])
        let item = try TestWallpapers.patternScene(in: agent.runtime)
        let stateFile = agent.runtime.appendingPathComponent("agent-state.json")

        #expect(try await agent.request(["set", item.path]).scene?.engine == "wm")
        var (switched, status) = try await agent.waitForStatus(timeout: 30) { $0.scene?.engine == "mirage" && $0.scene?.picture == "ok" }
        #expect(switched, "\(String(describing: status.scene))")
        let key = try #require(status.scene?.itemKey)
        let outcome = try #require(try PersistedState.load(from: stateFile).sceneOutcomes?[key])
        #expect(outcome.engine == "mirage" && outcome.picture == "ok")
        #expect(Set(outcome.hosts?.keys.map { $0 } ?? []) == ["wm", "mirage"], "remembered with the hosts it was found with: \(String(describing: outcome.hosts))")
        #expect(outcome.hosts?["wm"] == SceneEngines.hostIdentity(ownHost) && outcome.hosts?["mirage"] == SceneEngines.hostIdentity(TestBinaries.testHost))
        // Used as long as nothing changes.
        let again = try await agent.request(["set", item.path])
        #expect(again.scene?.engine == "mirage" && again.scene?.hostStarts == 1 && again.scene?.tried?.first?.code == "scene-blank")

        // The wm host is replaced by another build (here: the same program with a new date).
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-3600)], ofItemAtPath: ownHost.path)
        #expect(SceneEngines.hostIdentity(ownHost) != outcome.hosts?["wm"])
        let fresh = try await agent.request(["set", item.path])
        #expect(fresh.scene?.engine == "wm" && fresh.scene?.tried == [], "the order of preference counts again: \(String(describing: fresh.scene))")
        #expect(agent.log.contains("what was remembered about its engines is dropped (the scene file or a scene host has changed since)"))
        #expect(try PersistedState.load(from: stateFile).sceneOutcomes?[key] == nil, "and it is out of the state file")
        (switched, status) = try await agent.waitForStatus(timeout: 30) { $0.scene?.engine == "mirage" && $0.scene?.picture == "ok" }
        #expect(switched, "compared again: \(String(describing: status.scene))")
        #expect(try PersistedState.load(from: stateFile).sceneOutcomes?[key]?.hosts?["wm"] == SceneEngines.hostIdentity(ownHost))

        // The owner names an engine: the agent's own finding is dropped ...
        let named = try await agent.request(["set", item.path, "--engine", "wm"])
        #expect(named.reply.ok && named.scene?.engine == "wm" && named.scene?.requested == "wm")
        #expect(try PersistedState.load(from: stateFile).sceneOutcomes?[key] == nil)
        #expect(agent.log.contains("what was remembered about its engines is dropped (the engine wm was asked for by name)"))
        // ... so that going back to auto compares afresh instead of starting mirage at once.
        let back = try await agent.request(["set", item.path, "--engine", "auto"])
        #expect(back.scene?.engine == "wm" && back.scene?.requested == "auto" && back.scene?.tried == [], "\(String(describing: back.scene))")
        await finish(agent)
    }

    /// The looks are timed in the scene's own clock, and a blank verdict is taken back: at
    /// half the rate a scene that is black for its first 3 s is never called blank, and one
    /// that is black for longer is blank only until it draws.
    @Test func aSlowSceneIsNotBlankAndABlankOneThatDrawsLaterIsOk() async throws {
        let agent = try twoTestEngines(wm: "--picture flat-for=3")
        try await agent.start(["--no-restore"])
        let item = try TestWallpapers.patternScene(in: agent.runtime)
        let begun = Date()
        let set = try await agent.request(["set", item.path, "--engine", "wm", "--option", "rate=0.5"])
        #expect(set.reply.ok && set.scene?.rate == 0.5, "\(set.reply.error ?? "")")
        try await Task.sleep(nanoseconds: 4_500_000_000)
        let early = try await agent.status()
        #expect(early.scene?.picture == "unchecked", "4.5 s of ours are 2.25 s of the scene: \(String(describing: early.scene?.picture))")
        let (found, status) = try await agent.waitForStatus(timeout: 20) { $0.scene?.picture != "unchecked" }
        #expect(found && status.scene?.picture == "ok", "the look at 4 s of the scene's time sees the picture: \(String(describing: status.scene))")
        #expect(Date().timeIntervalSince(begun) > 6, "not before the scene's own clock passed 3 s")
        #expect(try !menuTitles(agent).contains { $0.contains("пустой кадр") })

        // Black for 7 s at the normal rate: blank after 4 s, ok at the look 5 s later.
        await agent.quit()
        agent.setEnvironment("DRIFTGLASS_TEST_SCENEHOST_ARGS_WM", "--picture flat-for=7")
        try await agent.start(["--no-restore"])
        #expect(try await agent.request(["set", item.path, "--engine", "wm"]).reply.ok)
        let (blank, first) = try await agent.waitForStatus(timeout: 20) { $0.scene?.picture == "blank" }
        #expect(blank, "\(String(describing: first.scene))")
        let words = await agent.control(["status"])
        #expect(words.output.contains("picture: BLANK") && words.output.contains("looked at again every 5 s"), "\(words.output)")
        let (later, second) = try await agent.waitForStatus(timeout: 20) { $0.scene?.picture == "ok" }
        #expect(later && second.scene?.hostStarts == 1, "\(String(describing: second.scene))")
        #expect(second.wallpaper?.renderer?.notes.contains { $0.contains("draws nothing") } == false)
        #expect(try !menuTitles(agent).contains { $0.contains("пустой кадр") }, "the menu takes it back too")
        #expect(agent.log.contains("the picture was blank and has something in it"))
        await finish(agent)
    }

    /// Time during which the wallpaper is paused does not count for the looks.
    @Test func aPauseDoesNotCountForTheLooks() async throws {
        let agent = try twoTestEngines(wm: "--picture flat")
        try await agent.start(["--no-restore"])
        let item = try TestWallpapers.patternScene(in: agent.runtime)
        let set = try await agent.request(["set", item.path, "--engine", "wm"])
        #expect(set.reply.ok, "\(set.reply.error ?? "")")
        let paused = try await agent.request(["pause"])
        #expect(paused.reply.ok)
        try await Task.sleep(nanoseconds: 6_000_000_000)
        let held = try await agent.status()
        #expect(held.scene?.picture == "unchecked", "six seconds paused decide nothing: \(String(describing: held.scene?.picture))")
        #expect(held.scene?.pictureLooks ?? 9 <= 1, "\(String(describing: held.scene?.pictureLooks))")
        #expect(try await agent.request(["resume"]).reply.ok)
        let (found, blank) = try await agent.waitForStatus(timeout: 20) { $0.scene?.picture == "blank" }
        #expect(found && blank.scene?.pictureLooks == 4, "\(String(describing: blank.scene))")
        await finish(agent)
    }
}
