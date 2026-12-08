import AppKit
import CoreGraphics
import Foundation
import Testing
@testable import AgentCore

/// Regression tests for the review of increment 7, through the agent and its socket, each with
/// the test host loading slowly (`--fault slow-load`), as a real scene does (2 to 3 s):
///
/// - a span that is laid out again while it is still loading (two changes in a row, a change
///   during a `set`, every display gone for a moment) shows its wallpaper afterwards;
/// - a display that appears in `clone` while a `set` loads gets the new wallpaper, not the old one;
/// - the screensaver's scene never runs next to a display's own scene that is still loading (a
///   fade), and a layout change while it shows ends it before the new layout loads;
/// - the windows of a screensaver started right after a stop go when it ends.
///
/// Every agent is a test agent (`DRIFTGLASS_TEST_HIDDEN_WINDOW=1`): nothing of it can be seen.
@Suite("Review of increment 7 through the agent", .serialized, .showsWindows)
struct ReviewSevenEndToEndTests {
    func agent(split: Int?, slowLoad: Int?, _ extra: [String: String] = [:]) throws -> TestAgent {
        var environment = ["DRIFTGLASS_SCENEHOST_MIRAGE": TestBinaries.testHost.path, "DRIFTGLASS_SCENE_ENGINE": "mirage",
                           "DRIFTGLASS_TEST_HOOKS": "1", "DRIFTGLASS_TEST_POWER": "ac",
                           "DRIFTGLASS_TEST_IDLE": "0", "DRIFTGLASS_TEST_MEDIA": "none"]
        if let split { environment[SplitDisplays.variable] = String(split) }
        if let slowLoad { environment["DRIFTGLASS_TEST_SCENEHOST_ARGS"] = "--fault slow-load=\(slowLoad)" }
        let agent = try TestAgent(environment: environment.merging(extra) { $1 })
        agent.setEnvironment("DRIFTGLASS_ASSETS", try agent.makeAssets().path)
        return agent
    }

    func hosts(_ agent: TestAgent) async -> Int {
        await TestAgent.children(of: agent.pid, matching: "scenehost-test").count
    }

    /// Waits until exactly `count` hosts run (one that was asked to end takes a moment).
    func waitForHosts(_ agent: TestAgent, _ count: Int, timeout: TimeInterval = 10) async -> Int {
        let deadline = Date().addingTimeInterval(timeout)
        var found = await hosts(agent)
        while found != count, Date() < deadline {
            try? await Task.sleep(nanoseconds: 100_000_000)
            found = await hosts(agent)
        }
        return found
    }

    /// The most hosts that ran at once, sampled every 100 ms for `seconds`.
    func mostHosts(_ agent: TestAgent, seconds: Double) async -> Int {
        var most = 0
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            most = max(most, await hosts(agent))
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        return most
    }

    /// Every window of the agent the window server knows at the hidden level, shown or not.
    func allWindows(_ agent: TestAgent) -> [Int] {
        let level = Int(CGWindowLevelForKey(.desktopWindow)) - 2
        let list = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []
        return list.filter {
            ($0[kCGWindowOwnerPID as String] as? Int) == Int(agent.pid) && ($0[kCGWindowLayer as String] as? Int) == level
        }.compactMap { $0[kCGWindowNumber as String] as? Int }.sorted()
    }

    func testDisplays(_ agent: TestAgent, _ count: Int) throws {
        let reply = try agent.send(["request": "test-displays", "count": count])
        #expect(reply.ok, "test-displays \(count): \(reply.error ?? "")")
    }

    func setLayout(_ agent: TestAgent, _ layout: String) throws {
        let reply = try agent.send(["request": "set-layout", "layout": layout])
        #expect(reply.ok && reply.state.layout == layout, "set-layout \(layout): \(reply.error ?? "")")
    }

    /// Waits until `count` displays all show `path` and play.
    func waitForAll(_ agent: TestAgent, _ count: Int, showing path: String, timeout: TimeInterval = 20) async throws -> (Bool, [String]) {
        let (met, answer) = try await agent.waitForStatus(timeout: timeout) {
            $0.reply.state.displays.count == count && $0.reply.state.displays.allSatisfy { $0.wallpaper?.source == path && $0.playing }
        }
        return (met, answer.reply.state.displays.map { "\($0.id): \($0.wallpaper?.title ?? "none") playing \($0.playing)" })
    }

    // MARK: Span

    /// Review, high: a second change of the displays while the span of the first is still loading
    /// read "nothing shown" from that span, and the span came back empty. The agent does not
    /// restore (`--no-restore`), so what shows afterwards was handed on, not read from the saved state.
    @Test func aSpanStillLoadingWhenTheDisplaysChangeAgainShowsItsWallpaper() async throws {
        let agent = try agent(split: 2, slowLoad: 2000)
        try await agent.start(["--no-restore"])
        let scene = try TestWallpapers.patternScene(in: agent.runtime, name: "a")
        try setLayout(agent, "span")
        #expect(try await agent.request(["set", scene.path]).reply.ok)
        try testDisplays(agent, 3)
        // The span of three displays is loading its scene now (2 s).
        try await Task.sleep(nanoseconds: 800_000_000)
        try testDisplays(agent, 2)
        let (met, seen) = try await waitForAll(agent, 2, showing: scene.path)
        #expect(met, "the span shows its wallpaper after two changes: \(seen)")
        #expect(await waitForHosts(agent, 1) == 1, "one host for the span")
        #expect(agent.log.contains("span: laid out again for 2 display(s)"))
        await agent.quit()
        #expect(await hosts(agent) == 0)
    }

    /// Review, high: a change during a `set` in span (the set still loading on the old span): the
    /// set replied ok and nothing showed.
    @Test func aChangeOfTheDisplaysDuringASetInSpanKeepsWhatTheSetShows() async throws {
        let agent = try agent(split: 3, slowLoad: 2000)
        try await agent.start(["--no-restore"])
        let scene = try TestWallpapers.patternScene(in: agent.runtime, name: "a")
        try setLayout(agent, "span")
        let set = Task { try await agent.request(["set", scene.path]) }
        try await Task.sleep(nanoseconds: 700_000_000)
        try testDisplays(agent, 2)
        let reply = try await set.value
        #expect(reply.reply.ok, "\(reply.reply.error ?? "")")
        let (met, seen) = try await waitForAll(agent, 2, showing: scene.path)
        #expect(met, "the new span shows what the set showed: \(seen)")
        #expect(await waitForHosts(agent, 1) == 1)
        await agent.quit()
        #expect(await hosts(agent) == 0)
    }

    /// Review, high: every display gone for a moment and back. In span the wallpaper is handed on
    /// even without a restore; in clone a restoring agent shows the saved one, as before.
    @Test func aSpanWhoseDisplaysAllGoAwayForAMomentComesBackWithItsWallpaper() async throws {
        let agent = try agent(split: 2, slowLoad: nil)
        try await agent.start(["--no-restore"])
        let scene = try TestWallpapers.patternScene(in: agent.runtime, name: "a")
        try setLayout(agent, "span")
        #expect(try await agent.request(["set", scene.path]).reply.ok)
        let ids = [SplitDisplays.idBase + 1, SplitDisplays.idBase + 2]
        for id in ids { try agent.hook("display-removed", ["display": id]) }
        let none = try await agent.status()
        #expect(none.reply.state.displays.isEmpty)
        for id in ids { try agent.hook("display-added", ["display": id]) }
        let (met, seen) = try await waitForAll(agent, 2, showing: scene.path, timeout: 10)
        #expect(met, "the span comes back with its wallpaper: \(seen)")
        #expect(await waitForHosts(agent, 1) == 1)
        await agent.quit()
        #expect(await hosts(agent) == 0)
        #expect(allWindows(agent).isEmpty)
    }

    /// Review, low: the span is laid out again when anything it is drawn with changed, not only
    /// the displays and their frames (a backing scale or the panel's pixels behind the same frame).
    @Test func theSpanComparesEverythingItIsDrawnWith() {
        let display = DisplayDescription(id: 7, uuid: "u", name: "n", frame: DisplayFrame(x: 0, y: 0, width: 1920, height: 1080),
                                         backingScale: 2, panelPixels: PixelSize(width: 3840, height: 2160), main: true, builtin: false)
        var plain = display
        plain.backingScale = 1
        plain.panelPixels = PixelSize(width: 1920, height: 1080)
        #expect(display.frame == plain.frame && display.id == plain.id)
        #expect([display] != [plain], "a display switched to a plain mode of the same size counts as a change")
        let box = SpanGeometry.box([display.frame])
        #expect(SpanGeometry.drawing(box: box, displays: [display]).pixels != SpanGeometry.drawing(box: box, displays: [plain]).pixels)
    }

    // MARK: Clone

    /// Review, medium: a display that appears in clone while a `set` loads for the others got the
    /// wallpaper of before.
    @Test func aDisplayThatAppearsInCloneWhileASetLoadsGetsTheNewWallpaper() async throws {
        let agent = try agent(split: 2, slowLoad: 2000)
        try await agent.start(["--no-restore"])
        let first = try TestWallpapers.patternScene(in: agent.runtime, name: "a")
        let second = try TestWallpapers.patternScene(in: agent.runtime, name: "b")
        #expect(try await agent.request(["set", first.path]).reply.ok)
        try setLayout(agent, "clone")
        let (cloned, before) = try await waitForAll(agent, 2, showing: first.path)
        #expect(cloned, "\(before)")
        let set = Task { try await agent.request(["set", second.path]) }
        try await Task.sleep(nanoseconds: 700_000_000)
        try testDisplays(agent, 3)
        let setReply = try await set.value
        #expect(setReply.reply.ok, "\(setReply.reply.error ?? "")")
        let (met, seen) = try await waitForAll(agent, 3, showing: second.path)
        #expect(met, "every display shows the new wallpaper, the one that appeared too: \(seen)")
        #expect(await waitForHosts(agent, 3) == 3)
        await agent.quit()
        #expect(await hosts(agent) == 0)
    }

    // MARK: Screensaver

    /// Review, medium: the screensaver started while the display's playlist faded to a scene that
    /// was still loading; that scene's host then ran next to the screensaver's for the scene idle
    /// time (20 s). Now the screensaver waits for the fade's load, the display's scene is held for
    /// it and ends its host as soon as it has loaded, and only then the screensaver's scene starts.
    @Test func theScreensaversSceneNeverRunsNextToAFadeThatIsLoading() async throws {
        let agent = try agent(split: nil, slowLoad: 2000)
        try await agent.start(["--no-restore"])
        let a = try TestWallpapers.patternScene(in: agent.runtime, name: "a")
        let b = try TestWallpapers.patternScene(in: agent.runtime, name: "b")
        let c = try TestWallpapers.patternScene(in: agent.runtime, name: "c")
        var reply = try agent.send(["request": "set-playlist", "playlist": [
            "name": "p", "items": [["key": "a", "path": a.path], ["key": "b", "path": b.path]],
            "mode": "manual", "transition": "fade", "transitionSeconds": 5,
        ]])
        #expect(reply.ok, "\(reply.error ?? "")")
        reply = try agent.send(["request": "set-screensaver", "screensaver": ["source": ["path": c.path, "muted": true]]])
        #expect(reply.ok)
        #expect(await waitForHosts(agent, 1) == 1)
        let next = Task { try await agent.request(["next"]) }
        try await Task.sleep(nanoseconds: 500_000_000)
        let start = Task { try await agent.request(["screensaver", "start"]) }
        let most = await mostHosts(agent, seconds: 8)
        #expect(most <= 1, "never two scene hosts at once: \(most)")
        let stepped = try await next.value
        #expect(stepped.reply.ok, "\(stepped.reply.error ?? "")")
        let started = try await start.value
        #expect(started.reply.ok && started.reply.state.screensaver?.shows == "item", "\(started.reply.error ?? "")")
        #expect(agent.log.contains("its scene finished loading while the screensaver's wallpaper shows"), "\(agent.log.suffix(1500))")
        reply = try agent.send(["request": "screensaver", "action": "stop"])
        #expect(reply.ok)
        let (back, answer) = try await agent.waitForStatus(timeout: 10) {
            $0.wallpaper?.source == b.path && $0.display?.playing == true && $0.display?.pauseReasons.isEmpty == true
        }
        #expect(back, "the display's own item b plays again: \(String(describing: answer.wallpaper?.title))")
        #expect(await waitForHosts(agent, 1) == 1)
        await agent.quit()
        #expect(await hosts(agent) == 0)
    }

    /// Review, medium: `set-layout` while the screensaver's scene showed on every display loaded the
    /// new layout first and ended the screensaver last (four hosts on three displays). It ends first.
    @Test func aLayoutChangeWhileTheScreensaverShowsEndsItBeforeTheNewLayoutLoads() async throws {
        let agent = try agent(split: 2, slowLoad: 1500)
        try await agent.start(["--no-restore"])
        let own = try TestWallpapers.patternScene(in: agent.runtime, name: "a")
        let item = try TestWallpapers.patternScene(in: agent.runtime, name: "c")
        #expect(try await agent.request(["set", own.path]).reply.ok)
        var reply = try agent.send(["request": "set-screensaver", "screensaver": ["source": ["path": item.path, "muted": true]]])
        #expect(reply.ok)
        reply = try agent.send(["request": "screensaver", "action": "start"])
        #expect(reply.ok && reply.state.screensaver?.shows == "item", "\(reply.error ?? "")")
        #expect(await waitForHosts(agent, 2) == 2, "the screensaver's two hosts, the own ones ended")
        let layout = Task { try await agent.request(["set-layout", "span"]) }
        let most = await mostHosts(agent, seconds: 4)
        #expect(most <= 2, "never more hosts than displays: \(most)")
        let changed = try await layout.value
        #expect(changed.reply.ok && changed.reply.state.screensaver?.active == false
                && changed.reply.state.screensaver?.endedBy == "displays-changed", "\(String(describing: changed.reply.state.screensaver))")
        let (met, seen) = try await waitForAll(agent, 2, showing: own.path)
        #expect(met, "\(seen)")
        #expect(await waitForHosts(agent, 1) == 1)
        await agent.quit()
        #expect(await hosts(agent) == 0)
    }

    /// Review, low: the windows of a screensaver started right after a stop stayed in the window
    /// server after it ended, until the next start: the pool of the event loop held them (the
    /// agent gets few events). `AgentController.letClosedWindowsGo` empties it.
    @Test func theWindowsOfAScreensaverStartedRightAfterAStopGoWhenItEnds() async throws {
        let agent = try agent(split: 2, slowLoad: 1500)
        try await agent.start(["--no-restore"])
        let own = try TestWallpapers.patternScene(in: agent.runtime, name: "a")
        let item = try TestWallpapers.patternScene(in: agent.runtime, name: "c")
        #expect(try await agent.request(["set", own.path]).reply.ok)
        let ownWindows = allWindows(agent)
        #expect(ownWindows.count == 2, "\(ownWindows)")
        #expect(try agent.send(["request": "set-screensaver", "screensaver": ["source": ["path": item.path, "muted": true]]]).ok)
        for round in 1...2 {
            #expect(try agent.send(["request": "screensaver", "action": "start"]).ok)
            #expect(try agent.send(["request": "screensaver", "action": "stop"]).ok)
            let again = try agent.send(["request": "screensaver", "action": "start"])
            #expect(again.ok && again.state.screensaver?.shows == "item", "round \(round): \(again.error ?? "")")
            #expect(allWindows(agent).count == 4, "round \(round): own and screensaver windows while it shows: \(allWindows(agent))")
            #expect(try agent.send(["request": "screensaver", "action": "stop"]).ok)
            let deadline = Date().addingTimeInterval(3)
            while allWindows(agent) != ownWindows, Date() < deadline { try await Task.sleep(nanoseconds: 100_000_000) }
            #expect(allWindows(agent) == ownWindows, "round \(round): only the displays' own windows are left: \(allWindows(agent))")
        }
        await agent.quit()
        #expect(allWindows(agent).isEmpty)
    }
}
