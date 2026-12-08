import Darwin
import Foundation
import Testing
@testable import AgentCore

/// Regression tests for the review of increment 3, on the agent as a process with the test host
/// of SceneHostKit. Part of the serialized end-to-end suite: one agent at a time.
extension AgentEndToEndTests {
    /// Polls until the frame count has grown by `count`.
    private func framesAdvance(_ agent: TestAgent, by count: Int64 = 20, timeout: TimeInterval = 8) async throws -> (Bool, TestAgent.Answer) {
        let start = try await agent.status().scene?.frames ?? 0
        return try await agent.waitForStatus(timeout: timeout) { ($0.scene?.frames ?? 0) > start + count }
    }

    /// The reviewer's reproduction: a property that only a load can show, a pause 0.6 s into
    /// the load, then resume. The frames used to stand for good while the status said `playing`.
    @Test func aPauseWhileAPropertyReloadsLeavesTheSceneUsable() async throws {
        let agent = try testHostAgent(["DRIFTGLASS_TEST_SCENEHOST_ARGS": "--fault slow-load=2000"])
        try await agent.start(["--no-restore"])
        let scene = try TestWallpapers.patternScene(in: agent.runtime)
        let set = try await agent.request(["set", scene.path])
        #expect(set.reply.ok, "\(set.reply.error ?? "")")
        let host = try #require(set.scene?.hostPid)

        async let changing = agent.request(["set-properties", "bottomright=0 0 1"])
        try await Task.sleep(nanoseconds: 600_000_000)
        #expect((try await agent.request(["pause"])).reply.ok)
        let changed = try await changing
        #expect(changed.reply.ok, "\(changed.reply.error ?? "")")
        #expect(changed.wallpaper?.properties?.first { $0.name == "bottomright" }?.value == .string("0 0 1"))

        let (paused, held) = try await agent.waitForStatus(timeout: 8) { $0.scene?.host == "paused" }
        #expect(paused, "\(String(describing: held.scene))")
        #expect(held.display?.playing == false && held.display?.pauseReasons == ["user"])
        try await Task.sleep(nanoseconds: 500_000_000)
        let standing = try #require(try await agent.status().scene?.frames)
        try await Task.sleep(nanoseconds: 800_000_000)
        #expect(try await agent.status().scene?.frames == standing, "paused: the frame count stands")

        #expect((try await agent.request(["resume"])).reply.ok)
        let (advancing, playing) = try await framesAdvance(agent)
        #expect(advancing, "the frames stand after resume: \(String(describing: playing.scene))")
        #expect(playing.display?.playing == true && playing.scene?.host == "running" && (playing.scene?.fps ?? 0) > 0)
        #expect(playing.scene?.hostPid == host && playing.wallpaper?.renderer?.health == "ok")

        // The other case: locked during the reload, unlocked before the hold threshold.
        async let again = agent.request(["set-properties", "bottomright=1 1 0"])
        try await Task.sleep(nanoseconds: 500_000_000)
        agent.lock()
        try await Task.sleep(nanoseconds: 500_000_000)
        agent.unlock()
        #expect((try await again).reply.ok)
        let (stillAdvancing, last) = try await framesAdvance(agent, by: 30)
        #expect(stillAdvancing, "the frames stand after lock and unlock during a reload: \(String(describing: last.scene))")
        #expect(last.scene?.hostPid == host, "one host all along")
        await agent.quit()
        await nothingLeft(agent, hosts: [host])
    }

    /// The reviewer's reproduction: locked, then a reload property, with a hold threshold
    /// shorter than the load. The request answered "nothing was changed" while the next host
    /// drew the new value.
    @Test func aPropertyReloadIsNotCutShortByTheHoldThreshold() async throws {
        // The load takes 2.5 s and the threshold is 1.5 s: it passes while the scene loads again.
        let agent = try testHostAgent(["DRIFTGLASS_TEST_SCENEHOST_ARGS": "--fault slow-load=2500"])
        try await agent.start(["--no-restore", "--scene-idle", "1.5"])
        let scene = try TestWallpapers.patternScene(in: agent.runtime)
        #expect((try await agent.request(["set", scene.path])).reply.ok)
        agent.lock()
        let (held, _) = try await agent.waitForStatus { $0.display?.pauseReasons.contains("locked") == true }
        #expect(held)
        let changed = try await agent.request(["set-properties", "bottomright=0 0 1"])
        #expect(changed.reply.ok, "\(changed.reply.error ?? "") [\(changed.reply.code ?? "")]")
        #expect(changed.wallpaper?.properties?.first { $0.name == "bottomright" }?.value == .string("0 0 1"))
        // The request reached a living host, which loaded the scene again and was not ended under it.
        #expect(changed.scene?.hostStarts == 1 && changed.scene?.hostEndsWhileHeld == 0, "\(String(describing: changed.scene))")
        #expect(changed.wallpaper?.renderer?.notes.contains { $0.hasPrefix("the scene was loaded again to apply \"bottomright\"") } == true,
                "\(changed.wallpaper?.renderer?.notes ?? [])")
        #expect(changed.wallpaper?.renderer?.health == "ok")
        let saved = try PersistedState.load(from: agent.runtime.appendingPathComponent("agent-state.json"))
        #expect(saved.all?.properties?["bottomright"] == .string("0 0 1"), "what is saved is what was answered")
        // The threshold applies afterwards, and what comes back shows the same value.
        let (ended, _) = try await agent.waitForStatus(timeout: 10) { $0.scene?.host == "ended" }
        #expect(ended)
        agent.unlock()
        let (back, status) = try await agent.waitForStatus(timeout: 15) { $0.scene?.host == "running" }
        #expect(back, "\(String(describing: status.scene))")
        #expect(status.wallpaper?.properties?.first { $0.name == "bottomright" }?.value == .string("0 0 1"))
        #expect(status.scene?.hostStarts == 2)
        await agent.quit()
        await nothingLeft(agent)
    }

    /// A scene host above its memory limit is ended and the request says why.
    @Test func aSceneHostOverItsMemoryLimitFailsTheSetWithTheReason() async throws {
        let agent = try testHostAgent(["DRIFTGLASS_TEST_SCENEHOST_ARGS": "--fault grow-on-load=600",
                                       "DRIFTGLASS_SCENE_MEMORY_MB": "100"])
        try await agent.start(["--no-restore"])
        let scene = try TestWallpapers.patternScene(in: agent.runtime)
        let start = Date()
        let refused = try await agent.request(["set", scene.path])
        #expect(refused.reply.code == "renderer-failed", "\(refused.reply.error ?? "")")
        let text = refused.reply.error ?? ""
        #expect(text.hasPrefix("the scene host is gone: used ") && text.hasSuffix(" MB of memory, more than the 100 MB a scene host may use, killed"), "\(text)")
        #expect(Date().timeIntervalSince(start) < 6, "ended at the limit, not at the load limit")
        #expect(refused.wallpaper == nil)
        #expect(await TestAgent.children(of: agent.pid, matching: "scenehost").isEmpty)
        #expect((try await agent.status()).reply.ok, "the agent itself is fine")
        await agent.quit()

        let bad = await TestAgent.run(TestBinaries.agent, ["--no-status-item", "--no-restore"],
                                      environment: agent.environment.merging(["DRIFTGLASS_SCENE_MEMORY_MB": "lots"]) { $1 }, timeout: 20)
        #expect(bad.status == 64 && bad.error.contains("DRIFTGLASS_SCENE_MEMORY_MB"), "\(bad.status) \(bad.error)")
        await nothingLeft(agent)
    }

    /// The reviewer's case on the real engine: a scene whose script allocates without end while
    /// the scene loads (`dg-runaway` of the mirage fixtures). The limit is 350 MB here, so that
    /// the test does not take a gigabyte and a half first; without any limit this script took
    /// the host to 25 GB.
    @Test(.enabled(if: TestBinaries.mirageAvailable, TestBinaries.mirageMissing))
    func aSceneWhoseScriptAllocatesWithoutEndIsStoppedAndTheSetSaysWhy() async throws {
        let agent = try mirageAgent(["DRIFTGLASS_SCENE_MEMORY_MB": "350"])
        try await agent.start(["--no-restore"])
        let start = Date()
        let refused = try await agent.request(["set", TestBinaries.mirageFixture("dg-runaway").path])
        let seconds = Date().timeIntervalSince(start)
        #expect(refused.reply.code == "renderer-failed" && refused.status == 1, "\(refused.reply.error ?? "")")
        let text = refused.reply.error ?? ""
        #expect(text.hasPrefix("the scene host is gone: used ") && text.hasSuffix(" MB of memory, more than the 350 MB a scene host may use, killed"), "\(text)")
        #expect(seconds < 20, "the set took \(seconds) s")
        #expect(refused.wallpaper == nil && refused.display?.windowVisible == false)
        #expect(await TestAgent.children(of: agent.pid, matching: "scenehost").isEmpty, "no host is left")
        print("MEASURE mirage runaway script through the agent: \"\(text)\" after \(String(format: "%.2f", seconds)) s")
        // The agent is fine, and a scene that behaves shows afterwards under the same limit.
        let shown = try await agent.request(["set", TestBinaries.mirageFixture("dg-synthetic").path])
        #expect(shown.reply.ok, "\(shown.reply.error ?? "")")
        let host = try #require(shown.scene?.hostPid)
        await agent.quit()
        await nothingLeft(agent, hosts: [host])
    }

    /// `--scene-idle 1e12` used to end the agent with a fatal error at the first hold.
    @Test func aHoldThresholdBeyondADayIsAUsageError() async throws {
        let agent = try testHostAgent()
        for (arguments, variable) in [(["--scene-idle", "1e12"], String?.none), ([], "1e12"), (["--scene-idle", "86401"], nil)] {
            var environment = agent.environment
            if let variable { environment["DRIFTGLASS_SCENE_IDLE_SECONDS"] = variable }
            let run = await TestAgent.run(TestBinaries.agent, ["--no-status-item", "--no-restore"] + arguments, environment: environment, timeout: 20)
            #expect(run.status == 64, "\(arguments) \(variable ?? ""): status \(run.status)")
            #expect(run.error.contains("from 0.5 to 86400 (one day)"), "\(run.error)")
        }
        // The largest value that is accepted: a scene is held, and the agent is still there.
        try await agent.start(["--no-restore", "--scene-idle", "86400"])
        let scene = try TestWallpapers.patternScene(in: agent.runtime)
        #expect((try await agent.request(["set", scene.path])).reply.ok)
        agent.lock()
        let (held, status) = try await agent.waitForStatus { $0.scene?.host == "paused" }
        #expect(held && status.scene?.idleSeconds == 86_400)
        try await Task.sleep(nanoseconds: 500_000_000)
        #expect(agent.isRunning, "the agent ended: \(agent.standardError.suffix(300))")
        #expect((try await agent.status()).scene?.host == "paused")
        await agent.quit()
        await nothingLeft(agent)
    }

    /// A requested stop is status 0 also while the agent is still starting. The signal is sent
    /// the moment the agent's lock file appears: its `main` has run for a few milliseconds then
    /// and (before the fix) had not reached the lines that take the signals over.
    @Test func aSIGTERMWhileTheAgentIsStillStartingIsARequestedStop() async throws {
        let agent = try testHostAgent()
        let lockFile = agent.runtime.appendingPathComponent("agent.lock").path
        for number in [SIGTERM, SIGINT, SIGTERM] {
            try? FileManager.default.removeItem(atPath: lockFile)
            try await agent.start(["--no-restore"], waitForAnswer: false)
            let deadline = Date().addingTimeInterval(10)
            while !FileManager.default.fileExists(atPath: lockFile), Date() < deadline { usleep(500) }
            #expect(FileManager.default.fileExists(atPath: lockFile), "the agent did not get as far as its lock")
            agent.signal(number)
            let status = await agent.waitForExit()
            #expect(status == 0, "signal \(number) during the start ended the agent with \(String(describing: status))")
        }
        // Nothing of these runs counts as an abnormal end.
        try await agent.start()
        #expect((try await agent.status()).reply.state.restoreSkipped == nil)
        await agent.quit()
        await nothingLeft(agent)
    }

    /// The reviewer's reproduction: a host that hangs after 30 frames and ignores the end of
    /// its input, and a quit 1.5 s later (before the 5 s hang detection). The agent exited 0
    /// and the host stayed behind with parent 1.
    @Test func aHungHostThatIgnoresTheEndOfItsInputDoesNotSurviveAQuit() async throws {
        let agent = try testHostAgent(["DRIFTGLASS_TEST_SCENEHOST_ARGS": "--fault hang-after-frames=30 --fault ignore-eof --fault ignore-term"])
        try await agent.start(["--no-restore"])
        let scene = try TestWallpapers.patternScene(in: agent.runtime)
        let set = try await agent.request(["set", scene.path])
        #expect(set.reply.ok, "\(set.reply.error ?? "")")
        let host = try #require(set.scene?.hostPid)
        // The host hangs only after its 30th frame; before, it obeys the quit message and leaves
        // by itself. So the quit waits until the frames have stopped (none for 0.6 s) after at
        // least 25 arrived, instead of a fixed 1.5 s: under a full run with the owner at the Mac
        // the host once had not drawn 30 frames by then, left when asked, and the test missed
        // the kill it checks (review fixes of increment 9). Still well before the 5 s detection.
        var frames: Int64 = -1, stillSince = Date()
        let hungBy = Date().addingTimeInterval(20)
        while Date() < hungBy {
            let now = try await agent.status().scene?.frames ?? 0
            if now != frames { frames = now; stillSince = Date() }
            if frames >= 25, Date().timeIntervalSince(stillSince) >= 0.6 { break }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        #expect(frames >= 25 && Date().timeIntervalSince(stillSince) >= 0.6,
                "the host did not hang after its frames (\(frames)); \(MachineLoad.summary())")
        #expect(kill(host, 0) == 0, "the host hangs, it has not been ended yet")

        let quit = await agent.control(["quit"], timeout: 15)
        #expect(quit.status == 0, "\(quit.error)")
        #expect(await agent.waitForExit() == 0)
        #expect(await TestAgent.waitUntilGone(host, timeout: 2), "the host \(host) outlived an agent that quit")
        #expect(agent.log.contains("1 scene host(s) did not end when asked and were killed"), "\(agent.log.suffix(600))")
        if !TestAgent.processIsGone(host) { kill(host, SIGKILL) }

        // A host that behaves is not killed: it leaves when asked.
        let fine = try testHostAgent()
        try await fine.start(["--no-restore"])
        let shown = try await fine.request(["set", try TestWallpapers.patternScene(in: fine.runtime).path])
        let second = try #require(shown.scene?.hostPid)
        _ = await fine.control(["quit"], timeout: 15)
        #expect(await fine.waitForExit() == 0)
        #expect(await TestAgent.waitUntilGone(second, timeout: 2))
        #expect(!fine.log.contains("did not end when asked"))
        await nothingLeft(agent)
        await nothingLeft(fine)
    }
}
