import Darwin
import Foundation
import Testing
@testable import AgentCore

extension TestBinaries {
    /// The second scene host is built by its own package: `tools/swift-test.sh Packages/SceneHostWM`
    /// builds it. `DRIFTGLASS_TEST_WM_HOST` names another one.
    static var wmHost: URL {
        if let override = ProcessInfo.processInfo.environment["DRIFTGLASS_TEST_WM_HOST"], !override.isEmpty {
            return URL(fileURLWithPath: override)
        }
        return repository.appendingPathComponent("Packages/SceneHostWM/.build/debug/driftglass-scenehost-wm")
    }

    static var wmAvailable: Bool { FileManager.default.isExecutableFile(atPath: wmHost.path) }
    static var bothEnginesAvailable: Bool { wmAvailable && mirageAvailable }
    static let enginesMissing: Comment =
        "needs both scene hosts: build them with `tools/swift-test.sh Packages/SceneHostMirage` and `tools/swift-test.sh Packages/SceneHostWM` first"
}

private let ffmpegForEndToEnd = RemuxCache.locateFFmpeg(environment: [:])

/// The agent as a process, driven through `driftglassctl`: the choice of scene engine with
/// fallback, and the playback options on every kind of wallpaper (docs/02-architecture.md,
/// "Increment 4 contract"). The picture checks look at the agent's window with a single-window
/// capture, which works while the window is not composited; they are left out, visibly, without
/// Screen Recording permission.
///
/// Every test starts its own agent in a throw-away run-time directory and ends it. One agent at
/// a time (`.serialized`).
@Suite("Agent end to end: engines and options", .serialized, .showsWindows)
struct IncrementFourEndToEndTests {
    /// An agent whose two engines are both the engine-less test host, each with its own arguments.
    private func twoTestEngines(wm: String = "", mirage: String = "", extra: [String: String] = [:]) throws -> TestAgent {
        var environment = ["DRIFTGLASS_SCENEHOST_WM": TestBinaries.testHost.path,
                           "DRIFTGLASS_SCENEHOST_MIRAGE": TestBinaries.testHost.path]
        if !wm.isEmpty { environment["DRIFTGLASS_TEST_SCENEHOST_ARGS_WM"] = wm }
        if !mirage.isEmpty { environment["DRIFTGLASS_TEST_SCENEHOST_ARGS_MIRAGE"] = mirage }
        let agent = try TestAgent(environment: environment.merging(extra) { $1 })
        agent.setEnvironment("DRIFTGLASS_ASSETS", try agent.makeAssets().path)
        return agent
    }

    /// An agent with the test host as its only engine (`mirage`; `wm` has no host executable).
    private func oneTestEngine(_ arguments: String = "", extra: [String: String] = [:]) throws -> TestAgent {
        var environment = ["DRIFTGLASS_SCENEHOST_MIRAGE": TestBinaries.testHost.path]
        if !arguments.isEmpty { environment["DRIFTGLASS_TEST_SCENEHOST_ARGS"] = arguments }
        let agent = try TestAgent(environment: environment.merging(extra) { $1 })
        agent.setEnvironment("DRIFTGLASS_ASSETS", try agent.makeAssets().path)
        return agent
    }

    private func realEngines(_ extra: [String: String] = [:]) throws -> TestAgent {
        let agent = try TestAgent(environment: ["DRIFTGLASS_SCENEHOST_WM": TestBinaries.wmHost.path,
                                                "DRIFTGLASS_SCENEHOST_MIRAGE": TestBinaries.mirageHost.path].merging(extra) { $1 })
        agent.setEnvironment("DRIFTGLASS_ASSETS", try agent.makeAssets().path)
        return agent
    }

    private func hosts(of agent: TestAgent) async -> [Int32] {
        await TestAgent.children(of: agent.pid, matching: "scenehost")
    }

    /// Waits a moment for the hosts of the agent to be gone (a host that was asked to end takes
    /// a few milliseconds to do so).
    private func sceneHostsGone(_ agent: TestAgent) async -> Bool {
        for _ in 0..<60 {
            if await hosts(of: agent).isEmpty { return true }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        return await hosts(of: agent).isEmpty
    }

    private func finish(_ agent: TestAgent) async {
        let children = await hosts(of: agent)
        await agent.quit()
        for host in children {
            #expect(await TestAgent.waitUntilGone(host), "scene host \(host) outlived its agent")
        }
        #expect(!agent.isRunning, "the agent is still running")
    }

    /// A picture of the wallpaper window at a quarter of the display's pixels. A capture can hold
    /// a surface of a scene host for a moment, so for a scene this waits until frames flow again.
    private func picture(_ agent: TestAgent, scene: Bool = false, width: Int = 640, height: Int = 416) async throws -> ImagePixels {
        let window = UInt32(try #require(try await agent.status().display?.windowNumber))
        let pixels = try await WindowCapture.pixels(windowID: window, width: width, height: height)
        if scene {
            let frames = try await agent.status().scene?.frames ?? 0
            _ = try await agent.waitForStatus(timeout: 12) { ($0.scene?.frames ?? 0) > frames + 3 || $0.scene?.still == true }
        }
        return pixels
    }

    /// How fast the scene clock runs against the wall clock over 2 s. Each reading is placed
    /// in the middle of its request's round trip, so a status that is answered late (the
    /// agent's main thread busy on a loaded machine) does not count its wait as scene time.
    private func sceneClockRatio(_ agent: TestAgent) async throws -> Double {
        let asked = Date()
        let before = try #require(try await agent.status().wallpaper?.position)
        let answered = Date()
        try await Task.sleep(nanoseconds: 2_000_000_000)
        let askedAgain = Date()
        let after = try #require(try await agent.status().wallpaper?.position)
        let answeredAgain = Date()
        let wall = (askedAgain.timeIntervalSince(asked) + answeredAgain.timeIntervalSince(answered)) / 2
        return (after - before) / wall
    }

    // A capture goes through the display's colour matching, so pure colours come back nearly pure.
    private func reddish(_ colour: RGB) -> Bool { colour.red > 160 && colour.green < 110 && colour.blue < 110 }
    private func greenish(_ colour: RGB) -> Bool { colour.green > 160 && colour.red < 130 && colour.blue < 130 }
    private func bluish(_ colour: RGB) -> Bool { colour.blue > 160 && colour.red < 110 && colour.green < 110 }
    private func whitish(_ colour: RGB) -> Bool { colour.red > 200 && colour.green > 200 && colour.blue > 200 }

    // MARK: Engines, with the test host standing in for both

    @Test func theAgentListsItsEnginesAndTheSecondShowsWhatTheFirstCannotLoad() async throws {
        let agent = try twoTestEngines(wm: "--fault load-error")
        try await agent.start(["--no-restore"])
        let status = try await agent.status()
        #expect(status.reply.state.sceneEngines == [
            SceneEngineState(name: "wm", available: true, path: TestBinaries.testHost.path),
            SceneEngineState(name: "mirage", available: true, path: TestBinaries.testHost.path),
        ], "\(String(describing: status.reply.state.sceneEngines))")
        let capabilities = try #require(status.reply.state.capabilities)
        #expect(capabilities.contains("scene-engines") && capabilities.contains("options") && capabilities.contains("scene"))
        let engines = await agent.control(["engines"])
        #expect(engines.status == 0 && engines.output == "wm\t\(TestBinaries.testHost.path)\nmirage\t\(TestBinaries.testHost.path)\n", "\(engines.output)")

        let item = try TestWallpapers.patternScene(in: agent.runtime)
        // auto: wm cannot load it, mirage shows it, and the status says so.
        let set = try await agent.request(["set", item.path])
        #expect(set.status == 0 && set.reply.ok, "\(set.reply.error ?? "") \(set.error)")
        #expect(set.wallpaper?.engine == "auto")
        let scene = try #require(set.scene)
        #expect(scene.engine == "mirage" && scene.requested == "auto")
        #expect(scene.tried == [SceneEngineAttempt(engine: "wm", code: "scene-load-failed",
                                                   error: "the scene did not load: the test host was told to fail the load")],
                "\(String(describing: scene.tried))")
        let choice = "the scene is shown by the engine mirage: wm could not show it (the scene did not load: the test host was told to fail the load)"
        #expect(scene.choice == choice)
        #expect(set.wallpaper?.renderer?.notes == [choice], "\(String(describing: set.wallpaper?.renderer?.notes))")
        #expect(await hosts(of: agent).count == 1, "the host that failed is gone")
        #expect(agent.log.contains("the scene engine wm cannot show this scene: the scene did not load: the test host was told to fail the load; trying mirage"))
        // What a person reads.
        let text = await agent.control(["status"])
        #expect(text.output.contains("scene engines, in order: wm, mirage"), "\(text.output)")
        #expect(text.output.contains("scene: engine mirage 1 (asked for: auto)"), "\(text.output)")
        #expect(text.output.contains("tried wm [scene-load-failed]: the scene did not load: the test host was told to fail the load"))

        // A name: only that engine. Its failure is the failure of the request.
        let named = try await agent.request(["set", item.path, "--engine", "wm"])
        #expect(named.status == 1 && named.reply.code == "scene-load-failed", "\(String(describing: named.reply.code))")
        #expect(named.reply.error == "the scene did not load: the test host was told to fail the load")
        #expect(named.wallpaper == nil)
        let other = try await agent.request(["set", item.path, "--engine", "mirage"])
        #expect(other.reply.ok && other.scene?.engine == "mirage" && other.scene?.tried == [] && other.wallpaper?.engine == "mirage")
        #expect(other.scene?.choice == nil && other.wallpaper?.renderer?.notes == [])
        // An engine nobody knows.
        let unknown = try await agent.request(["set", item.path, "--engine", "unreal"])
        #expect(unknown.reply.code == "scene-host-missing")
        #expect(unknown.reply.error == "the scene engine \"unreal\" is not registered (registered: wm, mirage; \"auto\" leaves the choice to the agent)")
        // The engine says nothing for a wallpaper that is not a scene.
        let web = try await agent.request(["set", TestWallpapers.webItem.path, "--engine", "wm"])
        #expect(web.reply.ok && web.wallpaper?.kind == "web" && web.wallpaper?.engine == nil, "\(web.reply.error ?? "")")
        await finish(agent)
    }

    @Test func whenEveryEngineFailsTheReplyHasTheCodeOfTheFirstAndTheTextsOfAll() async throws {
        let agent = try twoTestEngines(wm: "--fault load-error", mirage: "--fault crash-on-load")
        try await agent.start(["--no-restore"])
        let item = try TestWallpapers.patternScene(in: agent.runtime)
        let set = try await agent.request(["set", item.path])
        #expect(set.status == 1 && set.reply.code == "scene-load-failed", "the code of the first failure: \(String(describing: set.reply.code))")
        let error = try #require(set.reply.error)
        #expect(error.hasPrefix("no scene engine could show the scene (wm: the scene did not load: the test host was told to fail the load; mirage: "),
                "\(error)")
        #expect(error.contains("crashed with signal 9"))
        #expect(set.wallpaper == nil && set.display?.error == error)
        #expect(await hosts(of: agent).isEmpty, "no host is left")
        await finish(agent)
    }

    @Test func anEngineWithoutAHostIsListedSkippedAndRefusedByName() async throws {
        let agent = try oneTestEngine()
        try await agent.start(["--no-restore"])
        let status = try await agent.status()
        #expect(status.reply.state.sceneEngines == [SceneEngineState(name: "wm", available: false),
                                                    SceneEngineState(name: "mirage", available: true, path: TestBinaries.testHost.path)])
        #expect(status.reply.state.capabilities?.contains("scene") == true, "one engine with a host is enough")
        let item = try TestWallpapers.patternScene(in: agent.runtime)

        let named = try await agent.request(["set", item.path, "--engine", "wm"])
        #expect(named.status == 1 && named.reply.code == "scene-host-missing")
        #expect(named.reply.error?.hasPrefix("the host of the scene engine \"wm\" was not found (looked for ") == true, "\(named.reply.error ?? "")")

        let set = try await agent.request(["set", item.path])
        #expect(set.reply.ok && set.scene?.engine == "mirage", "\(set.reply.error ?? "")")
        #expect(set.scene?.tried?.map(\.engine) == ["wm"] && set.scene?.tried?.first?.code == "scene-host-missing")
        #expect(set.scene?.choice == "the scene is shown by the engine mirage: wm is not installed")
        #expect(set.wallpaper?.renderer?.notes == [], "an engine that is not installed is not a note")
        await finish(agent)

        // The order can be given; an engine that is not named is not used.
        let ordered = try twoTestEngines(extra: ["DRIFTGLASS_SCENE_ENGINE_ORDER": "mirage,wm"])
        try await ordered.start(["--no-restore"])
        #expect(try await ordered.status().reply.state.sceneEngines?.map(\.name) == ["mirage", "wm"])
        let first = try await ordered.request(["set", try TestWallpapers.patternScene(in: ordered.runtime).path])
        #expect(first.scene?.engine == "mirage" && first.scene?.tried == [])
        await finish(ordered)

        // A misspelled order is a usage error at start.
        let wrong = try twoTestEngines(extra: ["DRIFTGLASS_SCENE_ENGINE_ORDER": "mirage,unreal"])
        try await wrong.start(["--no-restore"], waitForAnswer: false)
        #expect(await wrong.waitForExit() == 64)
        #expect(wrong.standardError.contains("DRIFTGLASS_SCENE_ENGINE_ORDER names the scene engine \"unreal\", which is not registered"),
                "\(wrong.standardError)")
    }

    /// A host that cannot even run (the second host loads libraries by absolute path and is built
    /// for one macOS version: on a Mac without them it ends before it says hello).
    @Test func aHostThatCannotRunIsAFallbackLikeAnyOther() async throws {
        let agent = try twoTestEngines(extra: ["DRIFTGLASS_SCENEHOST_WM": "/usr/bin/false"])
        try await agent.start(["--no-restore"])
        #expect(try await agent.status().reply.state.sceneEngines?.first == SceneEngineState(name: "wm", available: true, path: "/usr/bin/false"),
                "the executable is there; that it cannot run shows when it is started")
        let item = try TestWallpapers.patternScene(in: agent.runtime)
        let set = try await agent.request(["set", item.path])
        #expect(set.reply.ok && set.scene?.engine == "mirage", "\(set.reply.error ?? "")")
        let tried = try #require(set.scene?.tried?.first)
        #expect(tried.engine == "wm" && tried.code == "renderer-failed" && tried.error.contains("exited by itself with status 1"), "\(tried)")
        let named = try await agent.request(["set", item.path, "--engine", "wm"])
        #expect(named.status == 1 && named.reply.code == "renderer-failed", "\(named.reply.error ?? "")")
        await finish(agent)
    }

    /// A load with defects is compared with the next engine once; the result is remembered for
    /// the item, also over a restart of the agent.
    @Test func aLoadWithDefectsIsComparedOnceAndTheOutcomeIsRemembered() async throws {
        let agent = try twoTestEngines(wm: "--issues 2 --unresolved 1")
        try await agent.start()
        let item = try TestWallpapers.patternScene(in: agent.runtime)
        let set = try await agent.request(["set", item.path])
        #expect(set.reply.ok, "\(set.reply.error ?? "")")
        var scene = try #require(set.scene)
        #expect(scene.engine == "mirage" && scene.hostStarts == 2, "both were loaded, the one without defects is kept")
        #expect(scene.tried?.count == 1 && scene.tried?.first?.engine == "wm" && scene.tried?.first?.code == "scene-incomplete")
        #expect(scene.tried?.first?.error.hasPrefix("loaded the scene with 2 issues and 1 unresolved file (") == true, "\(String(describing: scene.tried))")
        #expect(scene.tried?.first?.error.hasSuffix("mirage loaded it with 0 issues and 0 unresolved files and shows it") == true)
        #expect(scene.issues.isEmpty && scene.unresolved.isEmpty)
        try await Task.sleep(nanoseconds: 500_000_000)
        let alive = await hosts(of: agent)
        #expect(alive == [scene.hostPid], "two hosts never stay alive: \(alive)")
        let saved = try PersistedState.load(from: agent.runtime.appendingPathComponent("agent-state.json"))
        let outcome = try #require(saved.sceneOutcomes?[scene.itemKey])
        #expect(outcome.engine == "mirage" && outcome.others.map(\.engine) == ["wm"] && outcome.sceneModified > 0)
        #expect(agent.log.contains("engines were compared; mirage is kept for this scene from now on"))

        // The host dies: the rebuild starts the engine that was kept and compares nothing again
        // (the wallpaper the session kept was planned before the comparison was made).
        kill(scene.hostPid, SIGKILL)
        let (rebuilt, after) = try await agent.waitForStatus(timeout: 15) {
            $0.scene?.host == "running" && $0.scene?.hostPid != scene.hostPid && ($0.scene?.frames ?? 0) > 5
        }
        #expect(rebuilt && after.scene?.engine == "mirage" && after.scene?.hostStarts == 1,
                "a rebuild is one host of the kept engine: \(String(describing: after.scene?.hostStarts)) \(after.display?.error ?? "")")
        #expect(after.scene?.tried?.first?.engine == "wm" && after.scene?.tried?.first?.error.contains("(compared on 20") == true,
                "\(String(describing: after.scene?.tried))")

        // The same scene again: nothing is compared, the remembered engine is started at once.
        let again = try await agent.request(["set", item.path])
        scene = try #require(again.scene)
        #expect(scene.engine == "mirage" && scene.hostStarts == 1, "\(scene.hostStarts) hosts were started")
        #expect(scene.tried?.first?.engine == "wm" && scene.tried?.first?.error.contains("(compared on 20") == true, "\(String(describing: scene.tried))")

        // After a restart: restored with the remembered engine.
        await agent.quit()
        try await agent.start()
        let (restored, status) = try await agent.waitForStatus { $0.scene?.host == "running" }
        #expect(restored && status.scene?.engine == "mirage" && status.scene?.hostStarts == 1, "\(String(describing: status.scene))")

        // The scene file changes: the next set compares again.
        try await Task.sleep(nanoseconds: 1_100_000_000)
        try Data("{ }".utf8).write(to: item.appendingPathComponent("scene.json"))
        let changed = try await agent.request(["set", item.path])
        #expect(changed.scene?.hostStarts == 2 && changed.scene?.engine == "mirage", "\(String(describing: changed.scene?.hostStarts))")
        await finish(agent)
    }

    /// An engine that fails after it showed the scene is rebuilt with the same engine; when the
    /// rebuild limit is reached under `auto`, the next engine gets one try.
    @Test func anEngineThatKeepsFailingIsRebuiltAndThenTheNextOneGetsItsTry() async throws {
        let agent = try twoTestEngines(wm: "--fault crash-after-frames=20")
        try await agent.start(["--no-restore"])
        let item = try TestWallpapers.patternScene(in: agent.runtime)
        let set = try await agent.request(["set", item.path])
        #expect(set.reply.ok && set.scene?.engine == "wm", "the first engine loads it and shows it: \(set.reply.error ?? "")")
        // It crashes, is rebuilt twice with the same engine, and then mirage is tried.
        let (switched, status) = try await agent.waitForStatus(timeout: 30) { $0.scene?.engine == "mirage" }
        #expect(switched, "\(String(describing: status.scene?.engine)); \(status.display?.error ?? "")")
        #expect(status.display?.error == nil && status.wallpaper?.engine == "auto")
        let notes = status.wallpaper?.renderer?.notes ?? []
        #expect(notes.contains { $0.hasPrefix("the scene engine wm failed again after 2 rebuilds (the scene host crashed with signal 9); the scene is shown by the engine mirage instead") },
                "\(notes)")
        let log = agent.log
        #expect(log.components(separatedBy: "renderer failed (the scene host crashed with signal 9); rebuilding").count == 3, "two rebuilds")
        #expect(log.contains("the scene engine wm failed again after 2 rebuilds (the scene host crashed with signal 9); trying the engine mirage once"))
        // The rebuilds started with the engine that was showing the scene.
        #expect(log.components(separatedBy: "with the scene engine wm, then mirage (asked for: auto)").count >= 4, "\(log)")
        let (playing, later) = try await agent.waitForStatus { ($0.scene?.frames ?? 0) > 60 }
        #expect(playing && later.wallpaper?.renderer?.health == "ok", "mirage keeps playing")
        await finish(agent)

        // With an engine that was named there is no next one: the display gives up.
        let named = try twoTestEngines(wm: "--fault crash-after-frames=20")
        try await named.start(["--no-restore"])
        let scene = try TestWallpapers.patternScene(in: named.runtime)
        #expect((try await named.request(["set", scene.path, "--engine", "wm"])).reply.ok)
        let (gaveUp, last) = try await named.waitForStatus(timeout: 30) { $0.display?.error != nil }
        #expect(gaveUp && last.wallpaper == nil)
        #expect(last.display?.error?.hasPrefix("the wallpaper failed again after 2 rebuilds within 10 minutes (the scene host crashed with signal 9)") == true,
                "\(last.display?.error ?? "")")
        #expect(!named.log.contains("trying the engine mirage"))
        await finish(named)
    }

    @Test func theEngineAndTheOptionsComeBackAfterARestart() async throws {
        let agent = try twoTestEngines(mirage: "--scene-size 1280x400")
        try await agent.start()
        let item = try TestWallpapers.patternScene(in: agent.runtime)
        let set = try await agent.request(["set", item.path, "--engine", "mirage", "--sound", "--option", "flip=true", "--option", "volume=0.4",
                                           "--option", "fps=24", "--option", "background=0.2 0.4 1"])
        #expect(set.reply.ok, "\(set.reply.error ?? "")")
        let changed = try await agent.request(["set-options", "scaling=fit", "rate=2"])
        #expect(changed.reply.ok, "\(changed.reply.error ?? "")")
        let expected = PlaybackOptions(volume: 0.4, rate: 2, scaling: "fit", background: "0.2 0.4 1", flip: true, fps: 24)
        #expect(changed.wallpaper?.options == expected)
        let saved = try PersistedState.load(from: agent.runtime.appendingPathComponent("agent-state.json"))
        #expect(saved.all?.engine == "mirage")
        #expect(saved.all?.options == OptionChanges(volume: 0.4, rate: 2, scaling: .fit, background: "0.2 0.4 1", flip: true, fps: 24))

        await agent.quit()
        try await agent.start()
        let (restored, status) = try await agent.waitForStatus { $0.scene?.host == "running" }
        #expect(restored, "\(status.display?.error ?? "")")
        #expect(status.wallpaper?.engine == "mirage" && status.scene?.engine == "mirage" && status.wallpaper?.muted == false)
        #expect(status.wallpaper?.options == expected, "\(String(describing: status.wallpaper?.options))")
        #expect(status.scene?.frameRate == 24 && status.scene?.rate == 2)
        // A set without options goes back to the defaults; nothing is carried over.
        let plain = try await agent.request(["set", item.path])
        #expect(plain.wallpaper?.options == PlaybackOptions(fps: 30) && plain.wallpaper?.engine == "auto")
        #expect(try PersistedState.load(from: agent.runtime.appendingPathComponent("agent-state.json")).all?.options == nil)
        await finish(agent)
    }

    // MARK: Options

    @Test func valuesOutOfRangeUnknownNamesAndADisplayWithoutAWallpaper() async throws {
        let agent = try oneTestEngine()
        try await agent.start(["--no-restore"])
        // Nothing is shown yet.
        var reply = try agent.raw(#"{"request":"set-options","options":{"flip":true}}"#)
        #expect(reply["ok"] as? Bool == false && reply["code"] as? String == "no-wallpaper" && reply["error"] as? String == "no wallpaper is shown")
        let display = try #require(try await agent.status().display?.id)
        reply = try agent.raw(#"{"request":"set-options","options":{"flip":true},"display":\#(display)}"#)
        #expect(reply["code"] as? String == "no-wallpaper" && reply["error"] as? String == "no wallpaper is shown on display \(display)")
        reply = try agent.raw(#"{"request":"set-options","options":{"flip":true},"display":4000000}"#)
        #expect(reply["code"] as? String == "no-display")
        let client = await agent.control(["set-options", "flip=true"])
        #expect(client.status == 1 && client.error.contains("error [no-wallpaper]: no wallpaper is shown"), "\(client.error)")

        let item = try TestWallpapers.patternScene(in: agent.runtime)
        #expect((try await agent.request(["set", item.path, "--option", "volume=0.5"])).reply.ok)
        // Out of range: invalid-property, and nothing changes. (The client refuses these itself,
        // so the lines are sent raw.)
        for (options, text) in [(#"{"volume":2}"#, "option \"volume\" takes a number from 0 to 1, not 2"),
                                (#"{"rate":9}"#, "option \"rate\" takes a number from 0.1 to 4, not 9"),
                                (#"{"fps":5,"flip":true}"#, "option \"fps\" takes a whole number from 10 to 120, not 5"),
                                (#"{"scaling":"cover"}"#, "option \"scaling\" takes fill, fit, stretch, center or free, not \"cover\""),
                                (#"{"background":"blue"}"#, "option \"background\" takes a colour \"r g b\" with three numbers from 0 to 1, not \"blue\"")] {
            reply = try agent.raw(#"{"request":"set-options","options":\#(options)}"#)
            #expect(reply["ok"] as? Bool == false && reply["code"] as? String == "invalid-property", "\(options): \(reply["code"] ?? "")")
            #expect(reply["error"] as? String == text)
        }
        reply = try agent.raw(#"{"request":"set-options","options":{"loudness":1}}"#)
        #expect(reply["code"] as? String == "bad-request")
        #expect((reply["error"] as? String)?.hasPrefix("unknown option \"loudness\"") == true)
        reply = try agent.raw(#"{"request":"set","path":"\#(item.path)","options":{"volume":7}}"#)
        #expect(reply["code"] as? String == "invalid-property")
        let status = try await agent.status()
        #expect(status.wallpaper?.options == PlaybackOptions(volume: 0.5, fps: 30), "nothing changed: \(String(describing: status.wallpaper?.options))")
        #expect(status.wallpaper?.renderer?.health == "ok")
        // And the client says the same before it sends anything.
        let refused = await agent.control(["set-options", "volume=2"])
        #expect(refused.status == 64 && refused.error.contains("option \"volume\" takes a number from 0 to 1, not 2"), "\(refused.error)")
        await finish(agent)
    }

    /// A host that takes none of the optional parts: scaling, the bars and the mirror are the
    /// agent's layers. The scene is 1280x400, much wider than the display.
    @Test func aSceneIsPlacedAndMirroredByTheAgentsLayers() async throws {
        let agent = try oneTestEngine("--takes none --scene-size 1280x400")
        try await agent.start(["--no-restore"])
        let item = try TestWallpapers.patternScene(in: agent.runtime)
        let set = try await agent.request(["set", item.path, "--option", "scaling=fit", "--option", "background=0 0 1"])
        #expect(set.reply.ok, "\(set.reply.error ?? "")")
        #expect(set.wallpaper?.options == PlaybackOptions(scaling: "fit", background: "0 0 1", fps: 30), "every name is present")
        #expect(set.wallpaper?.optionSupport == OptionSupport(volume: .none, rate: .none, scaling: .reload, background: .live, flip: .live, fps: .reload)
            .with(colour: .live, filter: .none, parallax: .none, position: .live), "the agent's layers place a scene that is shown whole")
        let display = try #require(set.display)
        var scene = try #require(set.scene)
        #expect(scene.scalingBy == "layer" && scene.sceneWidth == 1280 && scene.sceneHeight == 400 && scene.hostTakes == [])
        // Frames of the scene's shape, as wide as the display.
        #expect(scene.width == display.layerPixelWidth && abs(scene.height - display.layerPixelWidth * 400 / 1280) <= 1, "\(scene.width)x\(scene.height)")
        let text = await agent.control(["status"])
        #expect(text.output.contains("options: volume=1 [none]  rate=1 [none]  scaling=fit [reload]  background=\"0 0 1\" [live]  flip=false [live]  fps=30 [reload]"),
                "\(text.output)")

        // The picture is 1 : 3.2, the display about 1 : 1.54: the scene takes the middle 48 % of
        // the height, with bars of the background colour above and below.
        if WindowCapture.permitted {
            let fit = try await picture(agent, scene: true)
            #expect(bluish(fit.mean(0.5, 0.08)) && bluish(fit.mean(0.5, 0.92)), "bars: \(fit.mean(0.5, 0.08)) and \(fit.mean(0.5, 0.92))")
            #expect(reddish(fit.mean(0.25, 0.4)) && greenish(fit.mean(0.75, 0.4)), "the upper half of the pattern: \(fit.mean(0.25, 0.4)), \(fit.mean(0.75, 0.4))")
            #expect(bluish(fit.mean(0.25, 0.6)) && whitish(fit.mean(0.75, 0.6)), "the lower half: \(fit.mean(0.25, 0.6)), \(fit.mean(0.75, 0.6))")
        }

        // flip: the layers are mirrored. Nothing is loaded again.
        var changed = try await agent.request(["set-options", "flip=true"])
        #expect(changed.reply.ok && changed.wallpaper?.options?.flip == true && changed.wallpaper?.renderer?.notes == [], "\(changed.reply.error ?? "")")
        if WindowCapture.permitted {
            let flipped = try await picture(agent, scene: true)
            #expect(greenish(flipped.mean(0.25, 0.4)) && reddish(flipped.mean(0.75, 0.4)), "mirrored: \(flipped.mean(0.25, 0.4)), \(flipped.mean(0.75, 0.4))")
            #expect(bluish(flipped.mean(0.5, 0.08)), "the bars stay")
        }

        // stretch: the same frames over the whole display.
        changed = try await agent.request(["set-options", "scaling=stretch"])
        #expect(changed.reply.ok && changed.wallpaper?.renderer?.notes == [], "the same frames, placed differently: \(String(describing: changed.wallpaper?.renderer?.notes))")
        if WindowCapture.permitted {
            let stretched = try await picture(agent, scene: true)
            #expect(greenish(stretched.mean(0.25, 0.08)) && reddish(stretched.mean(0.75, 0.08)), "no bars: \(stretched.mean(0.25, 0.08))")
            #expect(whitish(stretched.mean(0.25, 0.92)) && bluish(stretched.mean(0.75, 0.92)))
        }

        // center: the scene's own 1280x400 pixels in the middle, half the width of the display.
        changed = try await agent.request(["set-options", "scaling=center", "background=1 0 1"])
        #expect(changed.reply.ok, "\(changed.reply.error ?? "")")
        let notes = changed.wallpaper?.renderer?.notes ?? []
        #expect(notes.count == 1 && notes[0].contains("loaded again inside its host") && notes[0].contains("1280x400"), "\(notes)")
        let (resized, later) = try await agent.waitForStatus { $0.scene?.width == 1280 && $0.scene?.height == 400 }
        #expect(resized, "\(String(describing: later.scene?.width))x\(String(describing: later.scene?.height))")
        if WindowCapture.permitted {
            func isMagenta(_ colour: RGB) -> Bool { colour.red > 170 && colour.blue > 170 && colour.green < 90 }
            let centred = try await pictureUntil({ try await picture(agent, scene: true) },
                                                 { isMagenta($0.mean(0.1, 0.5)) && greenish($0.mean(0.4, 0.45)) && isMagenta($0.mean(0.5, 0.2)) })
            let magenta = centred.mean(0.1, 0.5)
            #expect(magenta.red > 170 && magenta.blue > 170 && magenta.green < 90, "the background left of the scene: \(magenta)")
            #expect(greenish(centred.mean(0.4, 0.45)) && reddish(centred.mean(0.6, 0.45)), "the scene, still mirrored: \(centred.mean(0.4, 0.45))")
            let above = centred.mean(0.5, 0.2)
            #expect(above.red > 170 && above.blue > 170 && above.green < 90, "\(above)")
        } else {
            print("NOTE no Screen Recording permission: the picture checks of the scene options did not run")
        }

        // fill again; one host process all along.
        changed = try await agent.request(["set-options", "scaling=fill", "flip=false"])
        let (filled, last) = try await agent.waitForStatus { $0.scene?.width == display.layerPixelWidth && $0.scene?.height == display.layerPixelHeight }
        #expect(filled)
        scene = try #require(last.scene)
        #expect(scene.hostStarts == 1 && last.wallpaper?.renderer?.health == "ok")
        // Volume and rate: this host has neither; the values are kept and change nothing.
        let quiet = try await agent.request(["set-options", "volume=0.3", "rate=2"])
        #expect(quiet.reply.ok && quiet.wallpaper?.options?.volume == 0.3 && quiet.wallpaper?.options?.rate == 2 && quiet.scene?.rate == 1)
        await finish(agent)
    }

    /// A host that takes every optional part does all of it itself.
    @Test func aHostThatTakesEverythingIsToldEverything() async throws {
        let agent = try oneTestEngine("--scene-size 1280x400")
        try await agent.start(["--no-restore"])
        let item = try TestWallpapers.patternScene(in: agent.runtime)
        let set = try await agent.request(["set", item.path, "--sound", "--option", "volume=0.5", "--option", "scaling=fit",
                                           "--option", "background=0 0 1", "--option", "flip=true"])
        #expect(set.reply.ok, "\(set.reply.error ?? "")")
        #expect(set.wallpaper?.optionSupport == OptionSupport(volume: .live, rate: .live, scaling: .live, background: .live, flip: .live, fps: .live)
            .with(colour: .live, filter: .live, parallax: .live, audio: .live), "a host that places the scene itself has no position")
        let display = try #require(set.display)
        let scene = try #require(set.scene)
        #expect(scene.scalingBy == "host" && scene.width == display.layerPixelWidth && scene.height == display.layerPixelHeight)
        if WindowCapture.permitted {
            // The host's own bars and mirror, and its sound square at half brightness.
            let first = try await picture(agent, scene: true, width: 1280, height: 832)
            #expect(bluish(first.mean(0.5, 0.08)), "\(first.mean(0.5, 0.08))")
            #expect(greenish(first.mean(0.25, 0.4)) && reddish(first.mean(0.75, 0.4)), "\(first.mean(0.25, 0.4))")
            let square = first.mean(0.5, 0.5, radius: 1)
            #expect(square.red > 90 && square.red < 170 && square.green > 90 && square.green < 170 && square.blue < 70, "the sound square at volume 0.5: \(square)")
        }
        // Volume, live.
        var changed = try await agent.request(["set-options", "volume=1"])
        #expect(changed.reply.ok && changed.wallpaper?.renderer?.notes == [] && changed.scene?.hostStarts == 1)
        if WindowCapture.permitted {
            func isLoud(_ colour: RGB) -> Bool { colour.red > 200 && colour.green > 200 && colour.blue < 90 }
            let loud = try await pictureUntil({ try await picture(agent, scene: true, width: 1280, height: 832).mean(0.5, 0.5, radius: 1) }, isLoud)
            #expect(isLoud(loud), "the sound square at volume 1: \(loud); \(MachineLoad.summary())")
        }
        // Rate: the scene clock runs four times as fast. Measured over the socket in this process
        // (a `driftglassctl` process per reading added up to a second of its own start and end
        // to the wall clock under load), each reading timed at the middle of its round trip, over
        // three seconds, after the host has drawn a few frames at the new rate.
        changed = try await agent.request(["set-options", "rate=4"])
        #expect(changed.reply.ok && changed.scene?.rate == 4)
        let framesAtFour = changed.scene?.frames ?? 0
        _ = try await agent.waitForStatus(timeout: 10) { ($0.scene?.frames ?? 0) > framesAtFour + 3 }
        func timedPosition() throws -> (position: Double, at: Date) {
            let sent = Date()
            let position = try #require(try agent.send(["request": "status"]).state.displays.first?.wallpaper?.position)
            return (position, sent.addingTimeInterval(Date().timeIntervalSince(sent) / 2))
        }
        let before = try timedPosition()
        try await Task.sleep(nanoseconds: 3_000_000_000)
        let after = try timedPosition()
        let ratio = (after.position - before.position) / after.at.timeIntervalSince(before.at)
        #expect(ratio > 3 && ratio < 5, "the scene clock against the wall clock: \(ratio); \(MachineLoad.summary())")
        // Frame rate, live: no load, the same host.
        changed = try await agent.request(["set-options", "fps=10"])
        #expect(changed.reply.ok && changed.wallpaper?.renderer?.notes == [])
        let (slow, status) = try await agent.waitForStatus(timeout: 10) { ($0.scene?.fps ?? 99) < 14 && ($0.scene?.fps ?? 0) > 6 }
        #expect(slow && status.scene?.frameRate == 10 && status.scene?.hostStarts == 1, "\(String(describing: status.scene?.fps))")
        await finish(agent)
    }

    @Test(.enabled(if: ffmpegForEndToEnd != nil, "needs ffmpeg to generate the test clip"))
    func theOptionsOfAVideo() async throws {
        let agent = try oneTestEngine()
        try await agent.start(["--no-restore"])
        // 320x80, the left half red and the right half blue, 8 s, with a silent sound track.
        let clip = agent.runtime.appendingPathComponent("halves.mp4")
        let made = await TestAgent.run(try #require(ffmpegForEndToEnd), [
            "-nostdin", "-hide_banner", "-loglevel", "error", "-y",
            "-f", "lavfi", "-i", "color=c=red:s=160x80:r=30:d=8", "-f", "lavfi", "-i", "color=c=blue:s=160x80:r=30:d=8",
            "-f", "lavfi", "-i", "anullsrc=r=48000:cl=stereo", "-filter_complex", "[0:v][1:v]hstack[v]", "-map", "[v]", "-map", "2:a",
            "-shortest", "-c:v", "libx264", "-pix_fmt", "yuv420p", "-g", "15", "-c:a", "aac", clip.path,
        ], timeout: 120)
        try #require(made.status == 0, "ffmpeg could not generate the clip: \(made.error)")

        let set = try await agent.request(["set", clip.path, "--sound", "--option", "scaling=fit", "--option", "background=0 1 0",
                                           "--option", "volume=0.3"])
        #expect(set.reply.ok, "\(set.reply.error ?? "")")
        #expect(set.wallpaper?.optionSupport == OptionSupport(volume: .live, rate: .live, scaling: .live, background: .live, flip: .live, fps: .none)
            .with(colour: .live, filter: .none, parallax: .none, position: .live))
        let display = try #require(set.display)
        let width = Double(display.pointWidth), height = Double(display.pointHeight)
        var video = try #require(set.wallpaper?.renderer?.video)
        // fit: as wide as the display, a quarter of that high, in the middle.
        #expect(abs(video.pictureWidth - width) < 1 && abs(video.pictureHeight - width / 4) < 1 && abs(video.pictureY - (height - width / 4) / 2) < 1,
                "\(video)")
        #expect(abs(video.volume - 0.3) < 0.01 && video.playbackRate == 1)
        // A capture shows the bars in any case (they are the layer's own colour); whether it also
        // shows the frames of a player whose window is not composited is found out here.
        var pictures = WindowCapture.permitted
        if pictures {
            _ = try await agent.waitForStatus { ($0.wallpaper?.position ?? 0) > 0.5 }
            let fit = try await picture(agent)
            #expect(greenish(fit.mean(0.5, 0.1)) && greenish(fit.mean(0.5, 0.9)), "bars of the background colour: \(fit.mean(0.5, 0.1))")
            if reddish(fit.mean(0.25, 0.5)) && bluish(fit.mean(0.75, 0.5)) {
                print("NOTE the capture shows the video's frames: the picture checks of the video options run")
            } else {
                pictures = false
                print("NOTE a capture of the window shows the bars and not the video's frames here (\(fit.mean(0.25, 0.5)), \(fit.mean(0.75, 0.5))): "
                    + "the picture checks of mirror, stretch and centre did not run for the video; the rectangle of the picture is checked instead")
            }
        } else {
            print("NOTE no Screen Recording permission: the picture checks of the video options did not run")
        }

        var changed = try await agent.request(["set-options", "flip=true"])
        #expect(changed.reply.ok && changed.wallpaper?.renderer?.video?.flipped == true && changed.wallpaper?.renderer?.notes == [])
        if pictures {
            let flipped = try await picture(agent)
            #expect(bluish(flipped.mean(0.25, 0.5)) && reddish(flipped.mean(0.75, 0.5)), "mirrored: \(flipped.mean(0.25, 0.5))")
        }
        changed = try await agent.request(["set-options", "scaling=stretch"])
        video = try #require(changed.wallpaper?.renderer?.video)
        #expect(abs(video.pictureWidth - width) < 1 && abs(video.pictureHeight - height) < 1 && abs(video.pictureY) < 1)
        if pictures {
            let stretched = try await picture(agent)
            #expect(bluish(stretched.mean(0.25, 0.1)) && reddish(stretched.mean(0.75, 0.9)), "the video fills the display: \(stretched.mean(0.25, 0.1))")
        }
        changed = try await agent.request(["set-options", "scaling=fill"])
        video = try #require(changed.wallpaper?.renderer?.video)
        #expect(abs(video.pictureHeight - height) < 1 && abs(video.pictureWidth - height * 4) < 1 && video.pictureX < 0, "covering, cropped left and right: \(video)")
        // center: 320x80 pixels of the video on 320x80 pixels of the display.
        changed = try await agent.request(["set-options", "scaling=center", "flip=false"])
        video = try #require(changed.wallpaper?.renderer?.video)
        #expect(abs(video.pictureWidth - 320 / display.layerScale) < 1 && abs(video.pictureHeight - 80 / display.layerScale) < 1, "\(video)")
        if WindowCapture.permitted {
            let centred = try await picture(agent, width: 1280, height: 832)
            #expect(greenish(centred.mean(0.3, 0.5)) && greenish(centred.mean(0.5, 0.4)), "the background around the small picture")
            if pictures {
                #expect(reddish(centred.mean(0.47, 0.5, radius: 1)) && bluish(centred.mean(0.53, 0.5, radius: 1)), "\(centred.mean(0.47, 0.5, radius: 1))")
            }
        }

        // Rate and volume are the player's, while it plays.
        _ = try await agent.request(["set-options", "scaling=fill"])
        changed = try await agent.request(["set-options", "rate=2", "volume=0.8"])
        #expect(changed.reply.ok && changed.wallpaper?.renderer?.notes == [])
        let (fast, status) = try await agent.waitForStatus { $0.wallpaper?.renderer?.video?.rate == 2 }
        #expect(fast && abs((status.wallpaper?.renderer?.video?.volume ?? 0) - 0.8) < 0.01, "\(String(describing: status.wallpaper?.renderer?.video))")
        // The position advances twice as fast (a wrap of the 8 s loop is tried again).
        var ratio = 0.0
        for _ in 0..<3 {
            let before = try #require(try await agent.status().wallpaper?.position), began = Date()
            try await Task.sleep(nanoseconds: 1_000_000_000)
            let after = try #require(try await agent.status().wallpaper?.position)
            ratio = (after - before) / Date().timeIntervalSince(began)
            if ratio > 0 { break }
        }
        #expect(ratio > 1.6 && ratio < 2.4, "the video against the wall clock: \(ratio)")
        // Paused, the rate is kept for when it plays again.
        _ = try await agent.request(["pause"])
        let paused = try await agent.status()
        #expect(paused.wallpaper?.renderer?.video?.rate == 0 && paused.wallpaper?.renderer?.video?.playbackRate == 2)
        _ = try await agent.request(["resume"])
        let (again, _) = try await agent.waitForStatus { $0.wallpaper?.renderer?.video?.rate == 2 }
        #expect(again)
        // A video has no frame-rate limit: the value is kept and changes nothing.
        changed = try await agent.request(["set-options", "fps=60"])
        #expect(changed.reply.ok && changed.wallpaper?.options?.fps == 60 && changed.wallpaper?.optionSupport?.fps == OptionReach.none)
        await finish(agent)
    }

    @Test func theOptionsOfAWebPage() async throws {
        let agent = try oneTestEngine()
        try await agent.start(["--no-restore"])
        let item = agent.runtime.appendingPathComponent("halves-page", isDirectory: true)
        try FileManager.default.createDirectory(at: item, withIntermediateDirectories: true)
        try Data(#"{"type":"web","file":"index.html","title":"Halves"}"#.utf8).write(to: item.appendingPathComponent("project.json"))
        try Data("""
        <!doctype html><html><head><meta charset="utf-8"><style>
          html, body { margin: 0; height: 100%; }
          #left { position: absolute; left: 0; top: 0; width: 50%; height: 100%; background: rgb(255, 0, 0); }
          #right { position: absolute; left: 50%; top: 0; width: 50%; height: 100%; background: rgb(0, 0, 255); }
        </style></head><body><div id="left"></div><div id="right"></div><audio id="a"></audio>
        <script>
          var fps = [];
          window.wallpaperPropertyListener = { applyGeneralProperties: function (p) { fps.push(p.fps); } };
          document.getElementById('a').volume = 0.5;
          (function frame() { window.requestAnimationFrame(frame); })();
        </script></body></html>
        """.utf8).write(to: item.appendingPathComponent("index.html"))

        let set = try await agent.request(["set", item.path, "--option", "volume=0.5", "--option", "fps=24"])
        #expect(set.reply.ok, "\(set.reply.error ?? "")")
        #expect(set.wallpaper?.optionSupport == OptionSupport(volume: .live, rate: .none, scaling: .none, background: .none, flip: .live, fps: .live)
            .with(colour: .live, filter: .none, parallax: .none, audio: .live))
        #expect(set.wallpaper?.options == PlaybackOptions(volume: 0.5, fps: 24))
        let (told, status) = try await agent.waitForStatus { $0.wallpaper?.renderer?.web?.mediaElements == 1 }
        let web = try #require(status.wallpaper?.renderer?.web)
        #expect(told && web.volume == 0.5 && web.frameLimit == 24 && web.announcedFrameRate == 24 && web.flipped == false, "\(web)")

        var changed = try await agent.request(["set-options", "flip=true"])
        #expect(changed.reply.ok && changed.wallpaper?.renderer?.web?.flipped == true && changed.wallpaper?.renderer?.notes == [], "\(changed.reply.error ?? "")")
        changed = try await agent.request(["set-options", "volume=0.2", "fps=60"])
        #expect(changed.reply.ok, "\(changed.reply.error ?? "")")
        let (taken, later) = try await agent.waitForStatus { $0.wallpaper?.renderer?.web?.frameLimit == 60 }
        #expect(taken && later.wallpaper?.renderer?.web?.volume == 0.2 && later.wallpaper?.renderer?.web?.announcedFrameRate == 60)
        // What changes nothing for a page is kept and says so.
        changed = try await agent.request(["set-options", "rate=2", "scaling=fit", "background=1 0 0"])
        #expect(changed.reply.ok && changed.wallpaper?.options?.rate == 2 && changed.wallpaper?.optionSupport?.rate == OptionReach.none)
        #expect(changed.wallpaper?.renderer?.health == "ok")

        // The picture. WebKit paints a page in a window that is not composited once, when it
        // has loaded, and lets go of that picture about two seconds later (the window then shows
        // the web view's own background, measured here as (30, 30, 30)): so the page is loaded
        // anew and looked at right away, plain and mirrored, and when a capture does not show
        // the page at all the check has not run and says so.
        if WindowCapture.permitted {
            var verified = false
            var seen: [String] = []
            for _ in 0..<3 where !verified {
                let fresh = try await agent.request(["set", item.path])
                #expect(fresh.reply.ok && fresh.wallpaper?.options?.flip == false, "\(fresh.reply.error ?? "")")
                try await Task.sleep(nanoseconds: 500_000_000)
                let plain = try await picture(agent)
                guard reddish(plain.mean(0.25, 0.5)) && bluish(plain.mean(0.75, 0.5)) else {
                    seen.append("plain \(plain.mean(0.25, 0.5)) \(plain.mean(0.75, 0.5))")
                    continue
                }
                #expect((try await agent.request(["set-options", "flip=true"])).reply.ok)
                try await Task.sleep(nanoseconds: 400_000_000)
                let flipped = try await picture(agent)
                let left = flipped.mean(0.25, 0.5), right = flipped.mean(0.75, 0.5)
                if bluish(left) && reddish(right) {
                    verified = true
                } else if reddish(left) && bluish(right) {
                    Issue.record("the page is not mirrored: left \(left), right \(right)")
                    break
                } else {
                    seen.append("mirrored \(left) \(right)")
                }
            }
            if verified {
                print("NOTE the capture shows the page: it is red on the left and blue on the right, and the other way round with flip")
            } else {
                print("NOTE a capture of the window did not show the page here (\(seen.joined(separator: "; "))): WebKit does not keep "
                    + "the picture of a page in a window that is not composited; the picture check of the mirrored page did not run")
            }
        }
        await finish(agent)
    }

    // MARK: The two real engines

    /// Where the tile of `dg-synthetic` is: see `AgentEndToEndTests`.
    @Test(.enabled(if: TestBinaries.bothEnginesAvailable, TestBinaries.enginesMissing))
    func bothEnginesShowTheSyntheticSceneByNameAndTheFirstOfTheOrderUnderAuto() async throws {
        let agent = try realEngines()
        try await agent.start(["--no-restore"])
        #expect(try await agent.status().reply.state.sceneEngines == [
            SceneEngineState(name: "wm", available: true, path: TestBinaries.wmHost.path),
            SceneEngineState(name: "mirage", available: true, path: TestBinaries.mirageHost.path)])
        let item = TestBinaries.mirageFixture("dg-synthetic")
        let versions = ["wm": "a27c032+driftglass", "mirage": "a0c3335+driftglass"]
        for request in ["wm", "mirage", "auto"] {
            let set = try await agent.request(["set", item.path, "--engine", request])
            #expect(set.status == 0 && set.reply.ok, "\(request): \(set.reply.error ?? "") \(set.error)")
            let scene = try #require(set.scene)
            #expect(scene.requested == request && set.wallpaper?.engine == request)
            #expect(scene.sceneWidth == 1280 && scene.sceneHeight == 720)
            if request == "auto" {
                // The assets folder of this test is empty. Both engines then miss stock files
                // (wm the stock bloom materials, as issues; mirage the stock script modules, as
                // unresolved files), so the first engine's load has defects and the two are
                // compared: the one with fewer is kept. With a clean load of the first engine
                // nothing else would be tried.
                if scene.tried == [] {
                    #expect(scene.engine == "wm" && scene.hostStarts == 1 && scene.issues.isEmpty && scene.unresolved.isEmpty)
                } else {
                    let other = try #require(scene.tried?.first)
                    #expect(scene.tried?.count == 1 && other.code == "scene-incomplete" && scene.hostStarts == 2, "\(String(describing: scene.tried))")
                    #expect(Set([scene.engine, other.engine]) == ["wm", "mirage"])
                    print("NOTE dg-synthetic under auto with an empty assets folder: \(scene.engine) is kept; \(other.engine): \(other.error)")
                }
            } else {
                #expect(scene.engine == request && scene.tried == [], "with a name, only that engine is used: \(String(describing: scene.tried))")
            }
            let engine = scene.engine
            #expect(scene.engineVersion.hasPrefix(versions[engine] ?? "?"), "\(scene.engineVersion)")
            // The wm engine hands a mouse button to the scene's scripts; mirage has no button input.
            // (The hosts of increment 6 list more names after these: `audio` and the new options.)
            let takes = scene.hostTakes ?? []
            #expect(Array(takes.prefix(4)) == ["setMuted", "setVolume", "setRate", "fps"] && takes.contains("buttons") == (engine == "wm"),
                    "\(String(describing: scene.hostTakes))")
            #expect(scene.takesClicks == (engine == "wm"))
            if engine == "wm" { #expect(scene.minimumRate == 0.1 && scene.maximumRate == 2) }
            let (running, later) = try await agent.waitForStatus { ($0.scene?.fps ?? 0) > 25 && ($0.scene?.frames ?? 0) > 45 }
            #expect(running, "\(engine): \(String(describing: later.scene?.fps)) fps")
            #expect((later.scene?.gpuMs ?? 0) > 0 && (later.scene?.footprintBytes ?? 0) > 20_000_000)
            #expect(await hosts(of: agent).count == 1)
            if WindowCapture.permitted {
                let picture = try await picture(agent, scene: true)
                // The backdrop: red grows to the right, green grows downwards.
                let left = picture.mean(0.1, 0.25), right = picture.mean(0.9, 0.25), bottom = picture.mean(0.9, 0.9)
                #expect(right.red - left.red > 100 && bottom.green - right.green > 100, "\(engine): left \(left), right \(right), bottom \(bottom)")
            }
        }
        await finish(agent)
    }

    /// What the two engines disagree on at load: one layer whose texture is missing. Until engine
    /// patch 0022 (increment 10) that failed the whole load on wm; now wm loads the scene and names
    /// the missing picture, and the agent compares: mirage plays the scene with fewer issues, so
    /// mirage is kept, and wm's attempt is listed as incomplete.
    @Test(.enabled(if: TestBinaries.bothEnginesAvailable, TestBinaries.enginesMissing))
    func aSceneTheFirstEngineDrawsWorseIsShownByTheSecond() async throws {
        let agent = try realEngines()
        try await agent.start(["--no-restore"])
        // dg-synthetic plus a layer that samples a texture which is not there.
        let item = agent.runtime.appendingPathComponent("missing-texture", isDirectory: true)
        try FileManager.default.copyItem(at: TestBinaries.mirageFixture("dg-synthetic"), to: item)
        let file = item.appendingPathComponent("scene.json")
        var sceneFile = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        var objects = try #require(sceneFile["objects"] as? [[String: Any]])
        objects.append(["id": 30, "name": "clip", "image": "models/dg_video.json", "origin": "960 540 0",
                        "scale": "1 1 1", "angles": "0 0 0", "size": "320 180"])
        sceneFile["objects"] = objects
        try JSONSerialization.data(withJSONObject: sceneFile).write(to: file)
        let video = TestBinaries.mirageFixture("dg-video")
        for name in ["models/dg_video.json", "materials/dg_video.json", "shaders/dg_video.frag", "shaders/dg_video.vert"] {
            try FileManager.default.copyItem(at: video.appendingPathComponent(name), to: item.appendingPathComponent(name))
        }

        let set = try await agent.request(["set", item.path])
        #expect(set.reply.ok, "\(set.reply.error ?? "")")
        let scene = try #require(set.scene)
        #expect(scene.engine == "mirage" && scene.requested == "auto")
        #expect(scene.tried?.count == 1 && scene.tried?.first?.engine == "wm" && scene.tried?.first?.code == "scene-incomplete", "\(String(describing: scene.tried))")
        #expect(scene.tried?.first?.error.contains("texture not found: materials/dg_video.tex") == true, "\(String(describing: scene.tried?.first?.error))")
        #expect(set.wallpaper?.renderer?.notes.contains { $0.hasPrefix("the scene is shown by the engine mirage: wm loaded the scene with ") } == true,
                "\(String(describing: set.wallpaper?.renderer?.notes))")
        // mirage shows the two good layers and says what is missing.
        #expect(scene.issues.contains { $0.contains("texture") } || scene.unresolved.contains { $0.contains("dg_video") },
                "\(scene.issues) \(scene.unresolved)")
        let (running, _) = try await agent.waitForStatus { ($0.scene?.fps ?? 0) > 25 }
        #expect(running)
        #expect(await hosts(of: agent).count == 1)
        if WindowCapture.permitted {
            let picture = try await picture(agent, scene: true)
            // Below the layer without its texture and above the tile: the backdrop, whose red
            // grows to the right.
            let left = picture.mean(0.1, 0.45), right = picture.mean(0.9, 0.45)
            #expect(right.red - left.red > 100, "the backdrop of the scene: left \(left), right \(right)")
        }
        // By name, wm shows the scene and names the missing picture.
        let named = try await agent.request(["set", item.path, "--engine", "wm"])
        #expect(named.status == 0 && named.reply.ok, "\(named.reply.error ?? "")")
        #expect(named.scene?.engine == "wm" && named.scene?.issues.contains { $0.contains("texture not found: materials/dg_video.tex") } == true,
                "\(String(describing: named.scene?.engine)) \(String(describing: named.scene?.issues))")

        // A `project.json` without `type` is a scene for the agent's resolver. Whether an engine
        // takes it depends on the hosts that were built: those of increment 5 follow the rule of
        // the formats library (the kind follows from the extension of `file`) and show it; those
        // before it refuse it, and then the reply has the code of the first failure and both texts.
        let untyped = agent.runtime.appendingPathComponent("no-type", isDirectory: true)
        try FileManager.default.copyItem(at: TestBinaries.mirageFixture("dg-synthetic"), to: untyped)
        try Data(#"{"title":"No type","file":"scene.json"}"#.utf8).write(to: untyped.appendingPathComponent("project.json"))
        let text = try await agent.request(["set", untyped.path])
        if text.reply.ok {
            #expect(text.wallpaper?.kind == "scene" && text.scene != nil, "\(String(describing: text.wallpaper?.kind))")
            #expect(try await agent.request(["stop"]).reply.ok)
        } else {
            #expect(text.status == 1 && text.reply.code == "scene-load-failed", "\(String(describing: text.reply.code))")
            #expect(text.reply.error?.hasPrefix("no scene engine could show the scene (wm: ") == true && text.reply.error?.contains("; mirage: ") == true,
                    "\(text.reply.error ?? "")")
            #expect(text.reply.error?.contains("names no type") == true, "\(text.reply.error ?? "")")
            #expect(text.wallpaper == nil)
        }
        // A scene neither can show (nothing to draw): the code of the first failure and both texts.
        let failed = try await agent.request(["set", TestBinaries.mirageFixture("dg-empty").path])
        #expect(failed.status == 1 && failed.reply.code == "scene-load-failed", "\(String(describing: failed.reply.code))")
        #expect(failed.reply.error?.hasPrefix("no scene engine could show the scene (wm: ") == true && failed.reply.error?.contains("; mirage: ") == true,
                "\(failed.reply.error ?? "")")
        #expect(failed.wallpaper == nil)
        #expect(await sceneHostsGone(agent), "no host is left after a scene no engine could show")
        await finish(agent)
    }

    /// The second host has a memory budget of its own and ends itself with a fatal error and the
    /// reason when it stays above it. The agent gives it that budget (two thirds of its own
    /// limit), and treats the end like any failure of a host that was showing a scene: rebuilt
    /// with the same engine, and under `auto` the next engine gets its try. Here the budget is
    /// made absurdly small through the test hook, so that the synthetic scene is over it.
    @Test(.enabled(if: TestBinaries.bothEnginesAvailable, TestBinaries.enginesMissing))
    func aHostThatGivesTheSceneUpOverItsOwnBudgetIsRebuiltAndThenReplaced() async throws {
        let agent = try realEngines(["DRIFTGLASS_TEST_SCENEHOST_ARGS_WM": "--footprint-budget 48"])
        try await agent.start(["--no-restore"])
        let item = TestBinaries.mirageFixture("dg-corners")
        let set = try await agent.request(["set", item.path, "--engine", "wm"])
        #expect(set.reply.ok && set.scene?.engine == "wm", "\(set.reply.error ?? "")")
        let host = try #require(set.scene?.hostPid)
        // What the agent itself gave the host, before the test hook's own value.
        let command = await TestAgent.run(URL(fileURLWithPath: "/bin/ps"), ["-o", "args=", "-p", String(host)])
        #expect(command.output.contains("--footprint-budget 1024 --footprint-budget 48"), "\(command.output)")
        // Three seconds above its budget, three times (the first host and two rebuilds).
        let (gaveUp, last) = try await agent.waitForStatus(timeout: 40) { $0.display?.error != nil }
        #expect(gaveUp && last.wallpaper == nil, "\(String(describing: last.scene))")
        let error = try #require(last.display?.error)
        #expect(error.contains("the scene host fatal error: the scene host used") && error.contains("more than its budget of 48 MB; the scene is given up"),
                "the host's own words reach the status: \(error)")
        #expect(await hosts(of: agent).isEmpty)

        // Under auto the next engine shows the scene after that.
        let auto = try await agent.request(["set", item.path, "--engine", "auto"])
        #expect(auto.reply.ok, "\(auto.reply.error ?? "")")
        let (replaced, status) = try await agent.waitForStatus(timeout: 45) { $0.scene?.engine == "mirage" && ($0.scene?.frames ?? 0) > 30 }
        #expect(replaced, "\(String(describing: status.scene?.engine)) \(status.display?.error ?? "")")
        if auto.scene?.engine == "wm" {
            #expect(status.wallpaper?.renderer?.notes.contains { $0.contains("the scene engine wm failed again after 2 rebuilds") && $0.contains("budget of 48 MB") } == true,
                    "\(String(describing: status.wallpaper?.renderer?.notes))")
        } else {
            print("NOTE dg-corners under auto with an empty assets folder was compared at load and mirage was kept at once: \(String(describing: auto.scene?.tried))")
        }
        await finish(agent)
    }

    /// A broken shader: wm draws a plain rectangle in the object's place, mirage leaves the
    /// object out. Both report it, so under `auto` the two loads are compared once.
    @Test(.enabled(if: TestBinaries.bothEnginesAvailable, TestBinaries.enginesMissing))
    func aBrokenShaderIsComparedBetweenTheEnginesOnce() async throws {
        let agent = try realEngines()
        try await agent.start(["--no-restore"])
        let item = TestBinaries.mirageFixture("dg-badshader")
        let set = try await agent.request(["set", item.path])
        #expect(set.reply.ok, "\(set.reply.error ?? "")")
        let scene = try #require(set.scene)
        #expect(scene.hostStarts == 2, "both engines loaded it: \(scene.hostStarts)")
        let other = try #require(scene.tried?.first)
        #expect(scene.tried?.count == 1 && other.code == "scene-incomplete" && Set([scene.engine, other.engine]) == ["wm", "mirage"], "\(String(describing: scene.tried))")
        #expect(!scene.issues.isEmpty || !scene.unresolved.isEmpty, "the kept load has defects too, or it would not have been compared")
        print("NOTE dg-badshader under auto: \(scene.engine) is kept (\(scene.issues.count) issue(s), \(scene.unresolved.count) unresolved); \(other.engine): \(other.error)")
        try await Task.sleep(nanoseconds: 500_000_000)
        let alive = await hosts(of: agent)
        #expect(alive == [scene.hostPid], "two hosts never stay alive: \(alive)")
        let again = try await agent.request(["set", item.path])
        #expect(again.scene?.engine == scene.engine && again.scene?.hostStarts == 1, "remembered: \(String(describing: again.scene?.hostStarts))")
        await finish(agent)
    }

    /// The second engine draws on demand: a scene in which nothing changes publishes one frame.
    /// Ten seconds without a frame used to be a failure of the renderer.
    @Test(.enabled(if: TestBinaries.wmAvailable, TestBinaries.enginesMissing))
    func aSceneInWhichNothingChangesStaysHealthyOnTheEngineThatDrawsOnDemand() async throws {
        let agent = try TestAgent(environment: ["DRIFTGLASS_SCENEHOST_WM": TestBinaries.wmHost.path])
        agent.setEnvironment("DRIFTGLASS_ASSETS", try agent.makeAssets().path)
        try await agent.start(["--no-restore"])
        // dg-corners without its backdrop, the only thing in it that follows the clock.
        let item = agent.runtime.appendingPathComponent("still", isDirectory: true)
        try FileManager.default.copyItem(at: TestBinaries.mirageFixture("dg-corners"), to: item)
        let file = item.appendingPathComponent("scene.json")
        var scene = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        scene["objects"] = (scene["objects"] as? [[String: Any]] ?? []).filter { ($0["id"] as? Int) != 10 }
        try JSONSerialization.data(withJSONObject: scene).write(to: file)

        let set = try await agent.request(["set", item.path, "--engine", "wm"])
        #expect(set.reply.ok && set.scene?.engine == "wm", "\(set.reply.error ?? "")")
        let host = try #require(set.scene?.hostPid)
        // Longer than the ten seconds after which a host that shows nothing is failed.
        try await Task.sleep(nanoseconds: 13_000_000_000)
        let status = try await agent.status()
        let after = try #require(status.scene)
        #expect(status.wallpaper?.renderer?.health == "ok" && status.display?.error == nil && status.display?.playing == true)
        #expect(after.hostPid == host && after.hostStarts == 1, "the same host, never rebuilt")
        #expect(after.still == true && (after.unchangedTicks ?? 0) > 200 && after.frames <= 3 && after.fps == 0,
                "\(after.frames) frames, \(String(describing: after.unchangedTicks)) unchanged ticks")
        #expect(!agent.log.contains("renderer failed"))
        let text = await agent.control(["status"])
        #expect(text.output.contains("the picture does not change: the engine draws on demand and publishes no frame"), "\(text.output)")
        if WindowCapture.permitted {
            let picture = try await picture(agent, scene: true)
            #expect(reddish(picture.mean(0.15, 0.13)) || picture.mean(0.15, 0.13).red > 150, "the red tile near the top left: \(picture.mean(0.15, 0.13))")
        }
        await finish(agent)
    }

    /// The options on both real engines: scaling by the agent's layers, rate and frame rate by the host.
    @Test(.enabled(if: TestBinaries.bothEnginesAvailable, TestBinaries.enginesMissing))
    func theOptionsOnBothEngines() async throws {
        let agent = try realEngines()
        try await agent.start(["--no-restore"])
        let item = TestBinaries.mirageFixture("dg-synthetic")
        for engine in ["wm", "mirage"] {
            let set = try await agent.request(["set", item.path, "--engine", engine, "--option", "scaling=fit", "--option", "background=0 0 1"])
            #expect(set.reply.ok, "\(engine): \(set.reply.error ?? "")")
            #expect(set.wallpaper?.optionSupport == OptionSupport(volume: .live, rate: .live, scaling: .reload, background: .live, flip: .live, fps: .live)
                .with(colour: .live, filter: engine == "wm" ? .live : .none, parallax: engine == "wm" ? .live : .none,
                      audio: engine == "wm" ? .live : .none, position: .live),
                    "\(engine): \(String(describing: set.wallpaper?.optionSupport))")
            let display = try #require(set.display)
            let scene = try #require(set.scene)
            // 1280x720 in the display's width: frames of the scene's shape.
            #expect(scene.scalingBy == "layer" && scene.width == display.layerPixelWidth && abs(scene.height - display.layerPixelWidth * 720 / 1280) <= 1,
                    "\(engine): \(scene.width)x\(scene.height)")
            if WindowCapture.permitted {
                let fit = try await picture(agent, scene: true)
                #expect(bluish(fit.mean(0.5, 0.03)) && bluish(fit.mean(0.5, 0.97)), "\(engine): bars above and below: \(fit.mean(0.5, 0.03))")
                // The whole backdrop between them: red from 0 on the left to 1 on the right.
                let left = fit.mean(0.02, 0.5), right = fit.mean(0.98, 0.5)
                #expect(left.red < 30 && right.red > 225, "\(engine): the whole width of the scene: \(left), \(right)")
                _ = try await agent.request(["set-options", "flip=true"])
                let flipped = try await picture(agent, scene: true)
                #expect(flipped.mean(0.02, 0.5).red > 225 && flipped.mean(0.98, 0.5).red < 30, "\(engine): mirrored: \(flipped.mean(0.02, 0.5))")
                _ = try await agent.request(["set-options", "flip=false"])
            }
            // Rate: the engine's clock.
            var changed = try await agent.request(["set-options", "rate=2"])
            #expect(changed.reply.ok && changed.scene?.rate == 2 && changed.scene?.hostStarts == 1, "\(engine): \(changed.reply.error ?? "")")
            try await Task.sleep(nanoseconds: 300_000_000)
            // Up to three measurements: one that a loaded machine spoils does not decide, a rate
            // that is not in force spoils all three (review of round 2 of 1.0.0: 2.49, 2.56 and
            // 1.37 were seen in full runs at load averages above 7, each with the other engine
            // and every other run of the test near 2).
            var ratios: [Double] = []
            for _ in 0..<3 {
                let ratio = try await sceneClockRatio(agent)
                ratios.append(ratio)
                if ratio > 1.6 && ratio < 2.4 { break }
            }
            #expect(ratios.contains { $0 > 1.6 && $0 < 2.4 }, "\(engine): the scene clock against the wall clock: \(ratios)")
            // A rate above what the second engine plays at.
            changed = try await agent.request(["set-options", "rate=3"])
            if engine == "wm" {
                #expect(changed.status == 1 && changed.reply.code == "invalid-property")
                #expect(changed.reply.error == "the scene engine wm plays at 0.1 to 2 times the normal rate, not at 3; the options are as they were")
                #expect(changed.wallpaper?.options?.rate == 2)
            } else {
                #expect(changed.reply.ok && changed.scene?.rate == 3)
            }
            // Frame rate and volume, while the scene runs.
            changed = try await agent.request(["set-options", "fps=60", "volume=0.5", "rate=1"])
            #expect(changed.reply.ok && changed.wallpaper?.renderer?.notes.allSatisfy { !$0.contains("loaded again") } == true, "\(engine): \(String(describing: changed.wallpaper?.renderer?.notes))")
            let (fast, status) = try await agent.waitForStatus(timeout: 10) { ($0.scene?.fps ?? 0) > 50 }
            #expect(fast && status.scene?.frameRate == 60 && status.scene?.hostStarts == 1, "\(engine): \(String(describing: status.scene?.fps)) fps")
        }
        await finish(agent)
    }
}
