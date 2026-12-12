import CoreGraphics
import Foundation
import Testing
@testable import AgentCore

/// Playlists, rules and the menu through the agent and its socket (increment 4, second stage).
/// Time is the agent's test clock (`DRIFTGLASS_TEST_CLOCK=manual`, moved by the `clock` hook), what
/// can be seen is driven by the `occlusion`, lock, `sleep` and `wake` hooks, and the power state by
/// `DRIFTGLASS_TEST_POWER`, so no test waits minutes or depends on the owner's screen. The scenes
/// are drawn by the engine-less test host.
@Suite("Playlists, rules and the menu through the agent", .serialized, .showsWindows)
struct PlaylistEndToEndTests {
    func playlistAgent(_ extra: [String: String] = [:]) throws -> TestAgent {
        let agent = try TestAgent(environment: ["DRIFTGLASS_SCENEHOST_MIRAGE": TestBinaries.testHost.path, "DRIFTGLASS_SCENE_ENGINE": "mirage",
                                                "DRIFTGLASS_TEST_HOOKS": "1", "DRIFTGLASS_TEST_CLOCK": "manual",
                                                "DRIFTGLASS_TEST_POWER": "ac"].merging(extra) { $1 })
        agent.setEnvironment("DRIFTGLASS_ASSETS", try agent.makeAssets().path)
        return agent
    }

    /// Three pattern scenes; item `n` draws its top-left quarter in `colours[n]`.
    static let colours = ["1 0 0", "0 0 1", "0 1 0"]

    func scenes(_ agent: TestAgent, count: Int = 3) throws -> [[String: Any]] {
        try (0..<count).map { index in
            let item = try TestWallpapers.patternScene(in: agent.runtime, name: "scene-\(index)")
            return ["key": "k\(index)", "path": item.path, "properties": ["topleft": Self.colours[index % 3]]]
        }
    }

    func setPlaylist(_ agent: TestAgent, _ playlist: [String: Any], display: UInt32? = nil) throws -> ControlReply {
        var request: [String: Any] = ["request": "set-playlist", "playlist": playlist]
        if let display { request["display"] = display }
        return try agent.send(request)
    }

    func playlist(_ answer: TestAgent.Answer) -> PlaylistState? { answer.display?.playlist }

    func advance(_ agent: TestAgent, _ seconds: Double) throws {
        try agent.hook("clock", ["advance": seconds])
    }

    func covered(_ agent: TestAgent, _ covered: Bool) throws {
        try agent.hook("occlusion", ["covered": covered])
    }

    /// Waits until the display shows the item with this key.
    func waitForKey(_ agent: TestAgent, _ key: String?, timeout: TimeInterval = 20) async throws -> TestAgent.Answer {
        let (met, answer) = try await agent.waitForStatus(timeout: timeout) { $0.display?.playlist?.key == key && ($0.display?.playlist != nil) }
        #expect(met, "expected \(key ?? "nothing"), the display shows \(answer.display?.playlist?.key ?? "nothing"): \(answer.display?.error ?? "")")
        return answer
    }

    // MARK: Timer

    @Test func aTimerChangesOnlyAfterTheTimeTheWallpaperWasSeen() async throws {
        let agent = try playlistAgent()
        try await agent.start(["--no-restore"])
        let reply = try setPlaylist(agent, ["name": "Вечер", "items": try scenes(agent), "mode": "timer", "interval": 600])
        #expect(reply.ok, "\(reply.error ?? "")")
        let first = try #require(reply.state.displays.first?.playlist)
        #expect(first.name == "Вечер" && first.count == 3 && first.index == 0 && first.key == "k0" && first.mode == "timer")
        #expect(first.interval == 600 && first.nextChangeSeconds == 600 && first.order == "sequence" && first.transition == "none")
        #expect(first.failures.isEmpty && first.times == nil && first.transitionSeconds == nil)
        #expect(reply.state.displays.first?.wallpaper?.playlistKey == "k0")
        #expect(reply.state.capabilities?.contains("playlist") == true && reply.state.capabilities?.contains("rules") == true)

        try advance(agent, 599)
        var answer = try await agent.status()
        #expect(playlist(answer)?.key == "k0" && playlist(answer)?.nextChangeSeconds == 1)

        // Covered: the time stands still, whatever passes.
        try covered(agent, true)
        try advance(agent, 7200)
        answer = try await agent.status()
        #expect(playlist(answer)?.key == "k0" && playlist(answer)?.nextChangeSeconds == 1, "\(String(describing: playlist(answer)))")
        // 1.1.0: the covered wallpaper plays on (whenCovered run); nobody sees it, so its time
        // stands still all the same.
        #expect(answer.display?.pauseReasons == [] && answer.display?.covered == true)
        // Seen again, and locked: the lock holds it as well.
        try covered(agent, false)
        agent.lock()
        _ = try await agent.waitForStatus { $0.display?.pauseReasons == ["locked"] }
        try advance(agent, 3600)
        #expect(playlist(try await agent.status())?.key == "k0")
        agent.unlock()
        _ = try await agent.waitForStatus { $0.display?.pauseReasons.isEmpty == true }
        try advance(agent, 1)
        answer = try await waitForKey(agent, "k1")
        #expect(playlist(answer)?.index == 1 && playlist(answer)?.nextChangeSeconds == 600, "the count starts again")
        #expect(answer.wallpaper?.properties?.first { $0.name == "topleft" }?.value == .string("0 0 1"), "the item's own values")

        // next and previous change at once and start the count again.
        try advance(agent, 300)
        var step = try await agent.request(["next"])
        #expect(step.reply.ok && playlist(step)?.key == "k2" && playlist(step)?.nextChangeSeconds == 600)
        step = try await agent.request(["previous"])
        #expect(step.reply.ok && playlist(step)?.key == "k1")
        step = try await agent.request(["next", "--display", "\(step.display?.id ?? 0)"])
        #expect(step.reply.ok && playlist(step)?.key == "k2")
        try advance(agent, 600)
        _ = try await waitForKey(agent, "k0")  // round again

        // Only one host is left of all the changes.
        let hosts = await TestAgent.children(of: agent.pid, matching: "scenehost-test")
        #expect(hosts.count == 1, "\(hosts)")
        await agent.quit()
    }

    /// The system's clock and the agent's own timer: the shortest interval, ten seconds.
    @Test func aTimerOnTheSystemClockChangesAfterItsInterval() async throws {
        let agent = try playlistAgent(["DRIFTGLASS_TEST_CLOCK": ""])
        try await agent.start(["--no-restore"])
        let reply = try setPlaylist(agent, ["name": "Real", "items": try scenes(agent, count: 2), "mode": "timer", "interval": 10])
        #expect(reply.ok)
        let start = Date()
        let midway = try await agent.status()
        #expect(playlist(midway)?.key == "k0")
        let (met, answer) = try await agent.waitForStatus(timeout: 20) { $0.display?.playlist?.key == "k1" }
        let seconds = Date().timeIntervalSince(start)
        #expect(met && seconds > 8.5 && seconds < 14, "changed after \(seconds) s: \(String(describing: playlist(answer)))")
        print("MEASURE a 10 s timer on the system clock changed after \(String(format: "%.2f", seconds)) s")
        // A covered wallpaper does not change on the system clock either.
        try covered(agent, true)
        try await Task.sleep(nanoseconds: 11_000_000_000)
        #expect(playlist(try await agent.status())?.key == "k1")
        await agent.quit()
    }

    /// Without the test hook the agent reads the real power source and Low Power Mode.
    @Test func thePowerStateIsTheSystems() async throws {
        let agent = try playlistAgent()
        agent.setEnvironment("DRIFTGLASS_TEST_POWER", nil)
        try await agent.start(["--no-restore"])
        let power = try #require(try await agent.status().reply.state.power)
        let pmset = await TestAgent.run(URL(fileURLWithPath: "/usr/bin/pmset"), ["-g", "batt"])
        let onBattery = pmset.output.contains("'Battery Power'")
        #expect(power.onBattery == onBattery, "pmset says: \(pmset.output.prefix(80))")
        #expect(power.lowPowerMode == ProcessInfo.processInfo.isLowPowerModeEnabled)
        #expect(!agent.log.contains("the power state is faked"))
        print("MEASURE the agent reads the power state: on battery \(power.onBattery), Low Power Mode \(power.lowPowerMode) (pmset: \(onBattery ? "battery" : "mains"))")
        // A hook cannot fake what the system says.
        let refused = try agent.send(["request": "test-hook", "hook": "power", "battery": true])
        #expect(!refused.ok)
        await agent.quit()
    }

    // MARK: Daily times, sleep, clock changes

    /// The local time `minutes` from the test clock's start, in UTC (the hook sets the zone).
    static func utcTime(minutesFromNow minutes: Int) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let date = Date().addingTimeInterval(Double(minutes) * 60)
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }

    @Test func dailyTimesThatPassWhileHeldOrAsleepAreOneChangeAndASetClockIsNone() async throws {
        let agent = try playlistAgent()
        try await agent.start(["--no-restore"])
        try agent.hook("clock", ["timeZone": "UTC"])
        let times = [Self.utcTime(minutesFromNow: 5), Self.utcTime(minutesFromNow: 7)]
        let reply = try setPlaylist(agent, ["name": "Day", "items": try scenes(agent), "mode": "daily", "times": times])
        #expect(reply.ok, "\(reply.error ?? "")")
        let first = try #require(reply.state.displays.first?.playlist)
        #expect(first.times == times.sorted() && first.interval == nil)
        let untilFirst = try #require(first.nextChangeSeconds)
        #expect(untilFirst > 3 * 60 && untilFirst < 6 * 60, "\(untilFirst)")

        // Both times pass while the desktop is covered: one change, when it is seen again.
        try covered(agent, true)
        try advance(agent, 10 * 60)
        var answer = try await agent.status()
        #expect(playlist(answer)?.key == "k0" && playlist(answer)?.nextChangeSeconds == 0, "pending: \(String(describing: playlist(answer)))")
        try covered(agent, false)
        answer = try await waitForKey(agent, "k1")
        try await Task.sleep(nanoseconds: 1_000_000_000)
        answer = try await agent.status()
        #expect(playlist(answer)?.key == "k1", "one change, not two")
        let tomorrow = try #require(playlist(answer)?.nextChangeSeconds)
        #expect(tomorrow > 22 * 3600 && tomorrow < 24 * 3600, "the first time tomorrow: \(tomorrow)")

        // A day passes while the Mac sleeps: one change after the wake.
        try agent.hook("sleep")
        _ = try await agent.waitForStatus { $0.display?.pauseReasons.contains("system-asleep") == true }
        try advance(agent, 26 * 3600)
        #expect(playlist(try await agent.status())?.key == "k1", "nothing changes during sleep")
        try agent.hook("wake")
        _ = try await waitForKey(agent, "k2")
        try await Task.sleep(nanoseconds: 1_000_000_000)
        #expect(playlist(try await agent.status())?.key == "k2")

        // The clock is set forward past the next time: no change; the next time is worked out again.
        let before = try #require(playlist(try await agent.status())?.nextChangeSeconds)
        try agent.hook("clock", ["shiftWall": before + 3600])
        try await Task.sleep(nanoseconds: 500_000_000)
        answer = try await agent.status()
        #expect(playlist(answer)?.key == "k2", "a clock that is set is not time that passed")
        let after = try #require(playlist(answer)?.nextChangeSeconds)
        #expect(after > 0 && after < 24 * 3600 && abs(after - before) > 60, "worked out again: \(before) -> \(after)")
        await agent.quit()
    }

    // MARK: Failures

    @Test func anItemThatCannotBeShownIsSkippedAndARoundWithoutAnyIsAnError() async throws {
        let agent = try playlistAgent()
        try await agent.start(["--no-restore"])
        var items = try scenes(agent, count: 2)
        items.insert(["key": "gone", "path": agent.runtime.appendingPathComponent("no-such-item").path], at: 1)
        var reply = try setPlaylist(agent, ["name": "P", "items": items, "mode": "manual"])
        #expect(reply.ok && reply.state.displays.first?.playlist?.key == "k0")
        #expect(reply.state.displays.first?.playlist?.nextChangeSeconds == nil, "manual has no next change")
        let step = try await agent.request(["next"])
        #expect(step.reply.ok, "the failed item is skipped and the next one shows: \(step.reply.error ?? "")")
        #expect(playlist(step)?.key == "k1" && playlist(step)?.index == 2)
        let failure = try #require(playlist(step)?.failures.first)
        #expect(failure.key == "gone" && failure.code == "not-found" && failure.error.contains("no-such-item"), "\(failure)")
        // Going back skips it the other way.
        let back = try await agent.request(["previous"])
        #expect(playlist(back)?.key == "k0", "\(String(describing: playlist(back)))")

        // Nothing can be shown: the display shows the error, the playlist stays and waits.
        reply = try setPlaylist(agent, ["name": "Q", "mode": "timer", "interval": 60,
                                        "items": [["key": "x", "path": "/no/such/x"], ["key": "y", "path": "/no/such/y"]]])
        #expect(!reply.ok && reply.code == "not-found", "\(reply.error ?? "")")
        #expect(reply.error?.contains("no item of the playlist «Q» could be shown") == true, "\(reply.error ?? "")")
        let display = try #require(reply.state.displays.first)
        #expect(display.wallpaper == nil && display.windowVisible == false && display.error?.contains("«Q»") == true)
        #expect(display.playlist?.key == nil && display.playlist?.failures.map(\.key).sorted() == ["x", "y"])
        #expect(display.playlist?.nextChangeSeconds == 60, "it waits for its next change time")
        var hostsLeft = await TestAgent.children(of: agent.pid, matching: "scenehost-test")
        for _ in 0..<30 where !hostsLeft.isEmpty {
            try await Task.sleep(nanoseconds: 100_000_000)
            hostsLeft = await TestAgent.children(of: agent.pid, matching: "scenehost-test")
        }
        #expect(hostsLeft.isEmpty, "the host of the wallpaper that showed ended with it")
        // It tries again then (the display counts as seen while it shows nothing).
        try advance(agent, 61)
        try await Task.sleep(nanoseconds: 1_500_000_000)
        #expect(playlist(try await agent.status())?.failures.count == 2)
        await agent.quit()
    }

    // MARK: Ending, keeping, restoring

    @Test func aSetOrAStopEndsThePlaylistAndANewListKeepsWhatShows() async throws {
        let agent = try playlistAgent()
        try await agent.start(["--no-restore"])
        let items = try scenes(agent)
        var reply = try setPlaylist(agent, ["name": "P", "items": items, "mode": "timer", "interval": 600])
        #expect(reply.ok)
        _ = try await agent.request(["next"])
        try advance(agent, 200)
        let host = try #require(try await agent.status().scene?.hostPid)

        // The same list in another order, more items, the same schedule: k1 stays, untouched.
        var reordered = Array(items.reversed())
        reordered.append(["key": "extra", "path": items[0]["path"] as Any])
        reply = try setPlaylist(agent, ["name": "P2", "items": reordered, "mode": "timer", "interval": 600])
        #expect(reply.ok)
        var block = try #require(reply.state.displays.first?.playlist)
        #expect(block.name == "P2" && block.key == "k1" && block.index == 1 && block.count == 4)
        #expect(block.nextChangeSeconds == 400, "the time left is kept: \(String(describing: block.nextChangeSeconds))")
        #expect(reply.state.displays.first?.wallpaper?.renderer?.scene?.hostPid == host, "the wallpaper was not set again")
        // Another interval: the count starts again; still untouched.
        reply = try setPlaylist(agent, ["name": "P2", "items": reordered, "mode": "timer", "interval": 900])
        block = try #require(reply.state.displays.first?.playlist)
        #expect(block.key == "k1" && block.nextChangeSeconds == 900)
        #expect(reply.state.displays.first?.wallpaper?.renderer?.scene?.hostPid == host)

        // A single wallpaper ends it.
        let single = try await agent.request(["set", items[2]["path"] as! String])
        #expect(single.reply.ok && single.display?.playlist == nil && single.wallpaper?.playlistKey == nil)
        let refused = try await agent.request(["next"])
        #expect(refused.reply.code == "no-playlist", "\(refused.reply.error ?? "")")
        // So does stop.
        reply = try setPlaylist(agent, ["name": "P", "items": items])
        #expect(reply.ok && reply.state.displays.first?.playlist != nil)
        let stopped = try await agent.request(["stop"])
        #expect(stopped.reply.ok && stopped.display?.playlist == nil && stopped.wallpaper == nil)
        await agent.quit()
    }

    @Test func thePlaylistComesBackAfterARestartButNotAfterTwoCrashes() async throws {
        let agent = try playlistAgent()
        try await agent.start([])
        let reply = try setPlaylist(agent, ["name": "P", "items": try scenes(agent), "mode": "timer", "interval": 600, "order": "shuffle"])
        #expect(reply.ok)
        _ = try await agent.request(["next"])
        try advance(agent, 250)
        let before = try #require(playlist(try await agent.status()))
        await agent.quit()

        try await agent.start([])
        let (met, answer) = try await agent.waitForStatus(timeout: 20) { $0.display?.playlist?.key != nil }
        #expect(met)
        let restored = try #require(playlist(answer))
        #expect(restored.key == before.key && restored.index == before.index && restored.order == "shuffle")
        #expect(restored.nextChangeSeconds == 350, "the time seen is kept: \(String(describing: restored.nextChangeSeconds))")
        #expect(answer.wallpaper?.playlistKey == before.key)

        // Two ends within a minute that nobody asked for: the next start shows nothing.
        await agent.killHard()
        try await agent.start([])
        _ = try await agent.waitForStatus(timeout: 20) { $0.display?.playlist?.key != nil }
        await agent.killHard()
        try await agent.start([])
        try await Task.sleep(nanoseconds: 1_000_000_000)
        let guarded = try await agent.status()
        #expect(guarded.reply.state.restoreSkipped != nil && guarded.display?.playlist == nil && guarded.wallpaper == nil)
        await agent.quit()
    }

    @Test func aDisplayThatGoesAwayAndComesBackGoesOnWithItsPlaylist() async throws {
        let agent = try playlistAgent()
        try await agent.start(["--no-restore"])
        let reply = try setPlaylist(agent, ["name": "P", "items": try scenes(agent), "mode": "timer", "interval": 600])
        let display = try #require(reply.state.displays.first?.id)
        _ = try await agent.request(["next"])
        try advance(agent, 100)
        try agent.hook("display-removed", ["display": display])
        var answer = try await agent.status()
        #expect(answer.reply.state.displays.isEmpty)
        #expect(await TestAgent.children(of: agent.pid, matching: "scenehost-test").isEmpty, "its host ended with it")
        try advance(agent, 5000)  // no time counts while it is gone
        try agent.hook("display-added", ["display": display])
        answer = try await waitForKey(agent, "k1")
        #expect(playlist(answer)?.nextChangeSeconds == 500, "\(String(describing: playlist(answer)))")
        await agent.quit()
    }

    // MARK: Fades

    /// Scene after scene: the old host ends first and its last frame stays while the new one is
    /// prepared and faded in; there is never a second host.
    @Test func aFadeBetweenScenesNeverRunsTwoHostsAndShowsNoBlackGap() async throws {
        let agent = try playlistAgent()
        try await agent.start(["--no-restore"])
        let reply = try setPlaylist(agent, ["name": "P", "items": try scenes(agent, count: 2), "transition": "fade", "transitionSeconds": 2])
        #expect(reply.ok)
        #expect(reply.state.displays.first?.playlist?.transition == "fade" && reply.state.displays.first?.playlist?.transitionSeconds == 2)
        let window = UInt32(try #require(reply.state.displays.first?.windowNumber))
        _ = try await agent.waitForStatus { ($0.scene?.frames ?? 0) > 10 }

        final class Most: @unchecked Sendable { var hosts = 0; var done = false }
        let most = Most()
        let pid = agent.pid
        let watcher = Task {
            while !most.done {
                most.hosts = max(most.hosts, await TestAgent.children(of: pid, matching: "scenehost-test").count)
                try? await Task.sleep(nanoseconds: 30_000_000)
            }
        }
        let step = try await agent.request(["next"])
        #expect(step.reply.ok && playlist(step)?.key == "k1")
        var during: RGB?
        if WindowCapture.permitted { during = try await WindowCapture.pixels(windowID: window).pixel(0.25, 0.25) }
        try await Task.sleep(nanoseconds: 2_600_000_000)
        most.done = true
        _ = await watcher.value
        #expect(most.hosts == 1, "two scene hosts at once during the fade: \(most.hosts)")
        #expect(agent.log.contains("the scene host of the old wallpaper was ended for the fade"))
        #expect(agent.log.contains("fading in scene"))
        if let during {
            #expect(during.red + during.green + during.blue > 150, "the old picture or the blend shows, not black: \(during)")
            let after = try await WindowCapture.pixels(windowID: window).pixel(0.25, 0.25)
            #expect(after.blue > 200 && after.red < 60, "the new scene's top-left quarter is blue: \(after)")
            print("MEASURE fade scene to scene: top-left during \(during), after \(after)")
        }
        await agent.quit()
    }

    /// Video and scene: two renderers for the length of the fade, one afterwards.
    @Test(.enabled(if: TestWallpapers.videoClip != nil, "needs content/test-clips/drift-2560x1664-30fps-h264.mp4"))
    func aFadeBetweenAVideoAndAScene() async throws {
        let agent = try playlistAgent()
        try await agent.start(["--no-restore"])
        let clip = try #require(TestWallpapers.videoClip)
        var items = try scenes(agent, count: 1)
        items.insert(["key": "video", "path": clip.path], at: 0)
        let reply = try setPlaylist(agent, ["name": "Mixed", "items": items, "transition": "fade", "transitionSeconds": 1])
        #expect(reply.ok && reply.state.displays.first?.wallpaper?.kind == "video")
        var step = try await agent.request(["next"])
        #expect(step.reply.ok && step.wallpaper?.kind == "scene")
        #expect(await TestAgent.children(of: agent.pid, matching: "scenehost-test").count == 1)
        step = try await agent.request(["next"])
        #expect(step.reply.ok && step.wallpaper?.kind == "video")
        try await Task.sleep(nanoseconds: 1_500_000_000)
        #expect(await TestAgent.children(of: agent.pid, matching: "scenehost-test").isEmpty, "the scene's host ends with its fade")
        await agent.quit()
    }

    // MARK: Rules

    @Test func thePowerRulesPauseEveryWallpaperAndKeepItsPicture() async throws {
        let agent = try playlistAgent()
        try await agent.start(["--no-restore"])
        let scene = try TestWallpapers.patternScene(in: agent.runtime)
        var answer = try await agent.request(["set", scene.path])
        #expect(answer.reply.ok && answer.display?.playing == true)
        #expect(answer.reply.state.rules == AgentRules() && answer.reply.state.power == PowerState())

        // On battery: nothing while the rule is keep.
        try agent.hook("power", ["battery": true])
        answer = try await agent.status()
        #expect(answer.display?.playing == true && answer.reply.state.power?.onBattery == true)
        answer = try await agent.request(["set-rules", "onBattery=pause"])
        #expect(answer.reply.ok && answer.reply.state.rules?.onBattery == .pause)
        var (met, held) = try await agent.waitForStatus { $0.display?.pauseReasons == ["battery"] && $0.display?.playing == false }
        #expect(met, "\(String(describing: held.display?.pauseReasons))")
        #expect(held.wallpaper?.renderer?.held?.keepsPicture == true, "the owner still sees it: the picture stays")
        try agent.hook("power", ["battery": false, "lowPower": true])
        (met, held) = try await agent.waitForStatus { $0.display?.playing == true }
        #expect(met, "on mains again it plays")
        answer = try await agent.request(["set-rules", "lowPowerMode=pause"])
        (met, held) = try await agent.waitForStatus { $0.display?.pauseReasons == ["low-power"] }
        #expect(met)
        let menu = try agent.hook("menu")
        let titles = ((menu["menu"] as? [[String: Any]]) ?? []).compactMap { $0["title"] as? String }
        #expect(titles.first?.hasSuffix("— пауза: режим энергосбережения (правило)") == true, "\(titles)")
        answer = try await agent.request(["set-rules", "lowPowerMode=keep"])
        (met, held) = try await agent.waitForStatus { $0.display?.playing == true }
        #expect(met)

        // Wrong values change nothing.
        let wrong = try await agent.request(["--timeout", "5", "set-rules", "fps=30"])
        #expect(wrong.reply.ok)
        let refused = try agent.send(["request": "set-rules", "rules": ["fps": 500, "onBattery": "keep"]])
        #expect(!refused.ok && refused.code == "invalid-property" && refused.state.rules?.onBattery == .pause)
        // Saved: they come back after a restart.
        await agent.quit()
        try await agent.start(["--no-restore"])
        let again = try await agent.status()
        #expect(again.reply.state.rules == AgentRules(onBattery: .pause, lowPowerMode: .keep))
        await agent.quit()
    }

    /// The test host is started without its optional parts, so a smaller share of the pixels is
    /// a smaller frame (a host that takes `scale` gets the share instead) and a new frame rate
    /// loads the scene again inside the host.
    @Test func fpsAndSceneScaleApplyToWhatShowsAndToWhatIsSetLater() async throws {
        let agent = try playlistAgent(["DRIFTGLASS_TEST_SCENEHOST_ARGS": "--takes none"])
        try await agent.start(["--no-restore"])
        let scene = try TestWallpapers.patternScene(in: agent.runtime)
        let set = try await agent.request(["set", scene.path])
        let width = try #require(set.scene?.width)
        #expect(set.scene?.frameRate == 30 && set.wallpaper?.options?.fps == 30 && set.wallpaper?.optionsSet == [])
        let changed = try await agent.request(["set-rules", "fps=15", "sceneScale=0.5"])
        #expect(changed.reply.ok)
        let (met, answer) = try await agent.waitForStatus {
            $0.scene?.frameRate == 15 && ($0.scene?.width ?? 0) <= width / 2 + 1 && ($0.scene?.frames ?? 0) > 0
        }
        #expect(met, "frame rate \(String(describing: answer.scene?.frameRate)), width \(String(describing: answer.scene?.width)) of \(width)")
        #expect(answer.scene?.sceneScale == 0.5)
        #expect(answer.wallpaper?.options?.fps == 15, "a wallpaper that never set fps follows the rule")
        // Its own fps wins over the rule; null gives it back to the rule.
        var own = try await agent.request(["set-options", "fps=24"])
        #expect(own.wallpaper?.options?.fps == 24 && own.wallpaper?.optionsSet == ["fps"])
        _ = try await agent.request(["set-rules", "fps=20"])
        #expect(try await agent.status().wallpaper?.options?.fps == 24)
        own = try await agent.request(["set-options", "fps=null"])
        #expect(own.reply.ok && own.wallpaper?.options?.fps == 20 && own.wallpaper?.optionsSet == [], "\(own.reply.error ?? "")")
        // A wallpaper set later starts with the rules.
        let later = try await agent.request(["set", try TestWallpapers.patternScene(in: agent.runtime, name: "later").path])
        #expect(later.scene?.frameRate == 20 && (later.scene?.width ?? 0) <= width / 2 + 1)
        await agent.quit()
    }

    /// The hidden window of the test hook is really covered (it sits below the system's desktop
    /// picture), so this runs without the hook that ignores occlusion: with the rule
    /// `pauseWhenCovered` the wallpaper is held, without it it plays behind the cover.
    @Test(.enabled(if: TestWallpapers.videoClip != nil, "needs content/test-clips/drift-2560x1664-30fps-h264.mp4"))
    func pauseWhenCoveredFalseKeepsACoveredWallpaperPlaying() async throws {
        let agent = try playlistAgent(["DRIFTGLASS_TEST_IGNORE_OCCLUSION": "0"])
        try await agent.start(["--no-restore"])
        // 1.1.0: a covered wallpaper plays on by default (whenCovered run); this test is about one
        // that the cover holds.
        #expect(try await agent.request(["set-rules", "whenCovered=pause"]).reply.ok)
        let clip = try #require(TestWallpapers.videoClip)
        let set = try await agent.request(["set", clip.path])
        #expect(set.reply.ok)
        var (met, answer) = try await agent.waitForStatus { $0.display?.covered == true && $0.display?.pauseReasons == ["occluded"] }
        #expect(met, "the hidden window is covered: \(String(describing: answer.display?.pauseReasons)) covered \(String(describing: answer.display?.covered))")
        let rules = try await agent.request(["set-rules", "pauseWhenCovered=false"])
        #expect(rules.reply.ok)
        (met, answer) = try await agent.waitForStatus { $0.display?.playing == true && $0.display?.pauseReasons.isEmpty == true }
        #expect(met && answer.display?.covered == true, "plays while covered")
        let position = answer.wallpaper?.position ?? 0
        try await Task.sleep(nanoseconds: 1_500_000_000)
        let later = try await agent.status()
        #expect((later.wallpaper?.position ?? 0) != position || (later.wallpaper?.loopCount ?? 0) > 0, "the video advances behind the cover")
        _ = try await agent.request(["set-rules", "pauseWhenCovered=true"])
        (met, _) = try await agent.waitForStatus { $0.display?.pauseReasons == ["occluded"] }
        #expect(met)
        await agent.quit()
    }

    // MARK: Clarifications of the contract

    /// Whenever the agent loads a wallpaper again on its own account, `renderer.notes` says so:
    /// here a host that dies after 60 frames is rebuilt.
    @Test func aRebuildSaysSoInTheNotes() async throws {
        let agent = try playlistAgent(["DRIFTGLASS_TEST_SCENEHOST_ARGS": "--fault crash-after-frames=60"])
        try await agent.start(["--no-restore"])
        let set = try await agent.request(["set", try TestWallpapers.patternScene(in: agent.runtime).path])
        #expect(set.reply.ok)
        let (met, answer) = try await agent.waitForStatus(timeout: 15) {
            ($0.wallpaper?.renderer?.notes ?? []).contains { $0.hasPrefix("the wallpaper was loaded again after its renderer failed (the scene host crashed") }
        }
        #expect(met, "\(String(describing: answer.wallpaper?.renderer?.notes))")
        await agent.quit()
    }

    /// An option that does nothing for the wallpaper (the frame rate of a video) is accepted in
    /// a playlist item and saved with the wallpaper as set.
    @Test(.enabled(if: TestWallpapers.videoClip != nil, "needs content/test-clips/drift-2560x1664-30fps-h264.mp4"))
    func anOptionWithoutSupportIsAcceptedInAPlaylistItem() async throws {
        let agent = try playlistAgent()
        try await agent.start(["--no-restore"])
        let clip = try #require(TestWallpapers.videoClip)
        let reply = try setPlaylist(agent, ["name": "V", "items": [["key": "v", "path": clip.path, "options": ["fps": 24, "volume": 0.5]]]])
        #expect(reply.ok, "\(reply.error ?? "")")
        let wallpaper = try #require(reply.state.displays.first?.wallpaper)
        #expect(wallpaper.optionSupport?.fps == OptionReach.none && wallpaper.options?.fps == 24 && wallpaper.optionsSet == ["volume", "fps"])
        #expect(reply.state.displays.first?.playlist?.failures.isEmpty == true)
        await agent.quit()
    }

    // MARK: Menu

    @Test func theMenuInWallpaperEnginesWordsDoesWhatItSays() async throws {
        let agent = try playlistAgent()
        try await agent.start(["--no-restore"])
        func entries() throws -> [[String: Any]] { (try agent.hook("menu")["menu"] as? [[String: Any]]) ?? [] }
        func titles() throws -> [String] { try entries().map { ($0["separator"] as? Bool) == true ? "—" : ($0["title"] as? String ?? "") } }
        // (The two lists after «Изменить заставку» are round 2 of 1.0.0, capability `catalogue`;
        // «Сохраненные профили» round 3, capability `profiles`.)
        let window = ["Сменить обои", "Изменить заставку", "Недавние обои", "Сохраненные списки воспроизведения", "Сохраненные профили", "—",
                      "Открыть Мастерскую", "Настройки", "—", "Скрыть значки рабочего стола", "—"]
        #expect(try titles() == ["Обои не выбраны: видны системные обои"] + window + ["Выкл. звук", "Пауза", "—", "Выход"])
        // A development build belongs to no application: what would open its window is disabled.
        #expect(try entries().filter { ($0["action"] as? String)?.hasPrefix("show-") == true }.allSatisfy { $0["enabled"] as? Bool == false })
        #expect(throws: (any Error).self) { try agent.hook("menu-click", ["action": "show-installed"]) }
        let reply = try setPlaylist(agent, ["name": "Вечер", "items": try scenes(agent)])
        #expect(reply.ok)
        var current = try titles()
        #expect(current == ["«Test pattern» — играют"] + window + ["Вкл. звук", "Пауза", "Следующие обои", "—", "Выход"], "\(current)")
        #expect((try entries().first?["detail"] as? String)?.contains("Плейлист «Вечер»: 1 из 3") == true)
        #expect(try !titles().contains { $0.contains("Driftglass") || $0.lowercased().contains("агент") })

        try agent.hook("menu-click", ["action": "next"])
        #expect(playlist(try await agent.status())?.key == "k1")
        #expect(throws: (any Error).self, "Wallpaper Engine's menu has no previous") { try agent.hook("menu-click", ["action": "previous"]) }
        try agent.hook("menu-click", ["action": "pause"])
        var answer = try await agent.status()
        #expect(answer.display?.pauseReasons == ["user"])
        current = try titles()
        #expect(current.contains("Возобновить") && current[0] == "«Test pattern» — пауза: вы поставили на паузу", "\(current)")
        try agent.hook("menu-click", ["action": "resume"])
        try agent.hook("menu-click", ["action": "sound-on"])
        answer = try await agent.status()
        #expect(answer.display?.pauseReasons.isEmpty == true && answer.wallpaper?.muted == false)
        #expect(try titles().contains("Выкл. звук"))
        // 1.1.1: «Помощь и FAQ» is gone. «Скрыть значки рабочего стола» is a switch: the rule
        // `hideIcons` is saved, the tick follows it, and a second click takes it back. (This test
        // agent hides its windows below the desktop picture, so they stay where they are.)
        #expect(throws: (any Error).self, "no help entry any more") { try agent.hook("menu-click", ["action": "help"]) }
        #expect(try entries().first { $0["title"] as? String == "Скрыть значки рабочего стола" }?["checked"] as? Bool != true)
        try agent.hook("menu-click", ["action": "hide-icons"])
        #expect(try await agent.status().reply.state.rules?.hideIcons == true)
        let ticked = try entries().first { $0["title"] as? String == "Скрыть значки рабочего стола" }
        #expect(ticked?["checked"] as? Bool == true && ticked?["action"] as? String == "show-icons", "\(ticked ?? [:])")
        try agent.hook("menu-click", ["action": "show-icons"])
        #expect(try await agent.status().reply.state.rules?.hideIcons == false)
        // A playlist of one item has nowhere to step: no «Следующие обои».
        let one = try setPlaylist(agent, ["name": "Одна", "items": Array(try scenes(agent).prefix(1))])
        #expect(one.ok)
        #expect(try !titles().contains("Следующие обои"))
        await agent.quit()
    }

    /// An agent inside an application bundle (`Contents/Helpers`) opens the window of its
    /// application at the place the entry names: the bundle is started with `--show <place>`.
    /// The test hook's click says what it would open and opens nothing.
    @Test func anAgentInABundleOpensItsApplicationAtThePlaceOfTheEntry() async throws {
        let agent = try playlistAgent()
        let bundle = agent.runtime.appendingPathComponent("Fake.app", isDirectory: true)
        let helpers = bundle.appendingPathComponent("Contents/Helpers", isDirectory: true)
        try FileManager.default.createDirectory(at: helpers, withIntermediateDirectories: true)
        try Data("<?xml version=\"1.0\"?><plist version=\"1.0\"><dict/></plist>".utf8).write(to: bundle.appendingPathComponent("Contents/Info.plist"))
        let copy = helpers.appendingPathComponent("driftglass-agent")
        try FileManager.default.copyItem(at: TestBinaries.agent, to: copy)
        let process = Process()
        process.executableURL = copy
        process.arguments = ["--no-status-item", "--no-restore"]
        process.environment = agent.environment
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        defer { if process.isRunning { process.terminate() } }
        var answered = false
        for _ in 0..<200 where !answered {
            if let reply = try? await agent.status(), reply.reply.state.pid == process.processIdentifier { answered = true }
            if !answered { try await Task.sleep(nanoseconds: 100_000_000) }
        }
        #expect(answered, "the agent in the bundle answers")
        let menu = (try agent.hook("menu")["menu"] as? [[String: Any]]) ?? []
        let places = ["show-installed": ("Сменить обои", "installed"), "show-screensaver": ("Изменить заставку", "screensaver"),
                      "show-workshop": ("Открыть Мастерскую", "workshop"), "show-settings": ("Настройки", "settings")]
        for (action, expected) in places {
            #expect(menu.contains { $0["action"] as? String == action && $0["title"] as? String == expected.0 && $0["enabled"] as? Bool == true }, "\(menu)")
            let opens = try agent.hook("menu-click", ["action": action])["opens"] as? [String: Any]
            let application = opens?["application"] as? String ?? ""
            #expect(application == bundle.resolvingSymlinksInPath().path || application == bundle.path, "\(opens ?? [:])")
            #expect(opens?["arguments"] as? [String] == ["--show", expected.1], "\(opens ?? [:])")
            #expect(opens?["url"] == nil)
        }
        #expect(agent.log.contains("--show workshop"), "\(agent.log.suffix(400))")
        _ = await agent.control(["quit"])
        let deadline = Date().addingTimeInterval(10)
        while process.isRunning, Date() < deadline { try await Task.sleep(nanoseconds: 50_000_000) }
        #expect(!process.isRunning)
    }

    // MARK: The hidden window of the tests

    /// The test hook puts the window below the system's desktop picture, and a single-window
    /// capture still sees its picture.
    @Test func theTestWindowIsBelowTheDesktopPictureAndCapturesStillSeeIt() async throws {
        let agent = try playlistAgent()
        try await agent.start(["--no-restore"])
        let scene = try TestWallpapers.patternScene(in: agent.runtime)
        let set = try await agent.request(["set", scene.path])
        let desktop = Int(CGWindowLevelForKey(.desktopWindow))
        #expect(set.reply.state.levelValue == desktop - 2 && set.reply.state.level.contains("test hook"))
        let window = try #require(set.display?.windowNumber)
        let list = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []
        let ours = list.first { ($0[kCGWindowNumber as String] as? Int) == window }
        #expect((ours?[kCGWindowLayer as String] as? Int) == desktop - 2)
        let pictures = list.filter { ($0[kCGWindowOwnerName as String] as? String) == "Dock" && ($0[kCGWindowLayer as String] as? Int) == desktop - 1 }
        #expect(!pictures.isEmpty, "the Dock's desktop picture windows are at desktop-1, above ours")
        if WindowCapture.permitted {
            _ = try await agent.waitForStatus { ($0.scene?.frames ?? 0) > 5 }
            let pixels = try await WindowCapture.pixels(windowID: UInt32(window))
            let topLeft = pixels.pixel(0.25, 0.25), bottomRight = pixels.pixel(0.75, 0.75)
            #expect(topLeft.red > 200 && topLeft.green < 60 && topLeft.blue < 60, "red top-left quarter: \(topLeft)")
            #expect(bottomRight.red > 200 && bottomRight.green > 200 && bottomRight.blue > 200, "white bottom-right quarter: \(bottomRight)")
            print("MEASURE hidden test window \(window) at level desktop-2: capture top-left \(topLeft), bottom-right \(bottomRight)")
        }
        await agent.quit()
    }
}
