import AppKit
import CoreGraphics
import Foundation
import Testing
@testable import AgentCore

/// The screensaver of increment 7 through the agent and its socket. The idle time and the
/// display-sleep assertions come from the test hooks (`DRIFTGLASS_TEST_IDLE`,
/// `DRIFTGLASS_TEST_MEDIA`, the `idle`, `media` and `system-screen-saver` hooks), the lock and the
/// system's screen saver from private notifications, the playlist clock is the test clock. Every
/// agent here is a test agent (`DRIFTGLASS_TEST_HIDDEN_WINDOW=1`): its screensaver "shows" below
/// the desktop picture, and the tests check that it never raised a window, never activated itself,
/// never hid the cursor and never touched the front application, and look at the pictures of its
/// hidden windows. Scenes are drawn by the engine-less test host.
@Suite("Screensaver through the agent", .serialized, .showsWindows)
struct ScreensaverEndToEndTests {
    func screensaverAgent(_ extra: [String: String] = [:]) throws -> TestAgent {
        let agent = try TestAgent(environment: ["DRIFTGLASS_SCENEHOST_MIRAGE": TestBinaries.testHost.path, "DRIFTGLASS_SCENE_ENGINE": "mirage",
                                                "DRIFTGLASS_TEST_HOOKS": "1", "DRIFTGLASS_TEST_CLOCK": "manual", "DRIFTGLASS_TEST_POWER": "ac",
                                                "DRIFTGLASS_TEST_IDLE": "0", "DRIFTGLASS_TEST_MEDIA": "none"].merging(extra) { $1 })
        agent.setEnvironment("DRIFTGLASS_ASSETS", try agent.makeAssets().path)
        return agent
    }

    static let screenSaverLevel = Int(CGWindowLevelForKey(.screenSaverWindow))
    static let desktopLevel = Int(CGWindowLevelForKey(.desktopWindow))

    func saver(_ answer: TestAgent.Answer) -> ScreensaverStatus? { answer.reply.state.screensaver }

    @discardableResult
    func setScreensaver(_ agent: TestAgent, _ settings: [String: Any]) throws -> ControlReply {
        let reply = try agent.send(["request": "set-screensaver", "screensaver": settings])
        #expect(reply.ok, "set-screensaver \(settings): \(reply.error ?? "")")
        return reply
    }

    func startNow(_ agent: TestAgent) throws -> ControlReply {
        try agent.send(["request": "screensaver", "action": "start"])
    }

    func stopNow(_ agent: TestAgent) throws -> ControlReply {
        try agent.send(["request": "screensaver", "action": "stop"])
    }

    func idle(_ agent: TestAgent, _ seconds: Double) throws {
        try agent.hook("idle", ["seconds": seconds])
    }

    /// A key, a little after the start: input within 50 ms of a start is taken for the reading's
    /// jitter (`ScreensaverMachine.tolerance`).
    func input(_ agent: TestAgent) async throws {
        try await Task.sleep(nanoseconds: 200_000_000)
        try idle(agent, 0)
    }

    func waitActive(_ agent: TestAgent, _ active: Bool, timeout: TimeInterval = 6) async throws -> TestAgent.Answer {
        let (met, answer) = try await agent.waitForStatus(timeout: timeout) { $0.reply.state.screensaver?.active == active }
        #expect(met, "the screensaver should be \(active ? "showing" : "off"): \(String(describing: saver(answer)))")
        return answer
    }

    /// What a test agent must never do while its screensaver shows: a window of its process above
    /// the desktop level, the agent active or in front, the cursor hidden, the keyboard taken.
    func checkTheGuard(_ agent: TestAgent, _ status: ScreensaverStatus?) {
        guard let status else {
            Issue.record("no screensaver status")
            return
        }
        #expect(status.hiddenTestWindows, "a test agent says so")
        #expect(status.level == Self.desktopLevel - 2, "below the desktop picture: \(String(describing: status.level))")
        #expect(status.intendedLevel == Self.screenSaverLevel, "a real agent would use \(Self.screenSaverLevel)")
        #expect(!status.tookKeyboard && !status.cursorHidden)
        for window in status.windows ?? [] { #expect(window.level == Self.desktopLevel - 2, "\(window)") }
        let list = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []
        #expect(list.contains { ($0[kCGWindowOwnerPID as String] as? Int) == Int(agent.pid) }, "the agent has windows")
        // What the owner could see: the windows on screen.
        let onScreen = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        for window in onScreen where (window[kCGWindowOwnerPID as String] as? Int) == Int(agent.pid) {
            let layer = (window[kCGWindowLayer as String] as? Int) ?? 0
            #expect(layer < Self.desktopLevel, "window \(window[kCGWindowNumber as String] ?? "?") of the test agent at layer \(layer)")
        }
        #expect(NSRunningApplication(processIdentifier: agent.pid)?.isActive == false, "the test agent never activates itself")
        #expect(NSWorkspace.shared.frontmostApplication?.processIdentifier != agent.pid, "the test agent is never in front")
    }

    // MARK: Idle start and input

    @Test func itStartsAfterTheIdleTimeShowsTheCurrentWallpaperAndEndsAtTheFirstInput() async throws {
        let agent = try screensaverAgent()
        try await agent.start(["--no-restore"])
        let scene = try TestWallpapers.patternScene(in: agent.runtime)
        let set = try await agent.request(["set", scene.path])
        #expect(set.reply.ok, "\(set.reply.error ?? "")")
        let window = try #require(set.display?.windowNumber)
        try idle(agent, 0)
        let reply = try setScreensaver(agent, ["enabled": true, "idleMinutes": 1])
        var status = try #require(reply.state.screensaver)
        #expect(status.enabled && status.idleMinutes == 1 && status.source == .current && status.respectMedia && !status.active)
        #expect(status.blockedBy == nil && (status.startsIn ?? 0) > 55 && (status.startsIn ?? 0) <= 60, "\(status)")
        #expect(status.idleSource == "test-hook" && status.mediaSource == "test-hook")
        #expect(reply.state.capabilities?.contains("screensaver") == true)

        try idle(agent, 58.5)
        status = try #require(saver(try await agent.status()))
        #expect(!status.active && (status.startsIn ?? 9) < 2, "\(status)")
        // It starts by itself within the next readings (once a second).
        let started = Date()
        let shown = try await waitActive(agent, true, timeout: 5)
        print("MEASURE screensaver: started \(String(format: "%.2f", Date().timeIntervalSince(started))) s after the idle time was 1.5 s short of 60 s")
        status = try #require(saver(shown))
        #expect(status.startedBy == "idle" && status.shows == "current" && status.startsIn == nil && status.blockedBy == nil)
        #expect(status.windows?.map(\.windowNumber) == [window], "the display's own window shows it: \(String(describing: status.windows))")
        #expect(shown.display?.playing == true && shown.display?.pauseReasons.isEmpty == true, "the current wallpaper plays")
        checkTheGuard(agent, status)
        if WindowCapture.permitted {
            let topLeft = try await WindowCapture.pixels(windowID: UInt32(window)).pixel(0.25, 0.25)
            #expect(topLeft.red > 200 && topLeft.green < 60, "the wallpaper shows: \(topLeft)")
        }

        // A key: the idle time drops, and it ends within a tenth of a second or so.
        let input = Date()
        try idle(agent, 0)
        let ended = try await waitActive(agent, false, timeout: 3)
        print("MEASURE screensaver: ended \(String(format: "%.2f", Date().timeIntervalSince(input))) s after the input (the status was asked every 0.15 s)")
        status = try #require(saver(ended))
        #expect(status.endedBy == "input" && status.starts == 1 && status.ends == 1 && status.windows == nil)
        #expect((status.startsIn ?? 0) > 58, "armed again by the input: \(status)")
        #expect(ended.display?.windowVisible == true && ended.display?.playing == true)
        #expect(agent.log.contains("screensaver: starts after 6") && agent.log.contains("screensaver: ended (input)"),
                "\(agent.log.suffix(600))")
        await agent.quit()
    }

    // MARK: The guard

    /// Deliverable 4: a test agent's screensaver stays below the desktop picture, the agent never
    /// becomes active or the front application, never hides the cursor and never reads or touches
    /// the front application, with either source, all the time it shows. The would-be level is in
    /// the status, and the pictures of the hidden windows show the screensaver's wallpaper.
    @Test func aTestAgentNeverRaisesActivatesHidesTheCursorOrTouchesTheFrontApplication() async throws {
        let agent = try screensaverAgent()
        try await agent.start(["--no-restore"])
        let own = try TestWallpapers.patternScene(in: agent.runtime, name: "own")
        #expect(try await agent.request(["set", own.path]).reply.ok)
        let frontBefore = NSWorkspace.shared.frontmostApplication?.processIdentifier
        for source in ["current", "item"] {
            if source == "item" {
                let other = try TestWallpapers.patternScene(in: agent.runtime, name: "saver")
                try setScreensaver(agent, ["source": ["path": other.path, "properties": ["topleft": "0 1 0"]]])
            }
            let reply = try startNow(agent)
            #expect(reply.ok, "\(reply.error ?? "")")
            #expect(reply.state.screensaver?.shows == source && reply.state.screensaver?.active == true)
            // Sampled while it shows, for one and a half seconds.
            for _ in 0..<6 {
                checkTheGuard(agent, saver(try await agent.status()))
                try await Task.sleep(nanoseconds: 250_000_000)
            }
            if source == "item", WindowCapture.permitted, let window = reply.state.screensaver?.windows?.first?.windowNumber {
                let topLeft = try await WindowCapture.pixels(windowID: UInt32(window)).pixel(0.25, 0.25)
                #expect(topLeft.green > 200 && topLeft.red < 60, "the hidden screensaver window shows its wallpaper: \(topLeft)")
                print("MEASURE screensaver guard: the hidden screensaver window \(window) at level desktop-2 shows \(topLeft)")
            }
            #expect(try stopNow(agent).ok)
            _ = try await waitActive(agent, false)
        }
        #expect(!agent.log.contains("the front goes back to"), "the front application was never touched")
        #expect(agent.log.contains("TEST HOOK: the screensaver stays at level \(Self.desktopLevel - 2) below the desktop picture (it would be \(Self.screenSaverLevel))"))
        // The front application is whatever the owner made it; the agent was never it.
        print("MEASURE screensaver guard: front application pid before \(frontBefore.map(String.init) ?? "none"), after \(NSWorkspace.shared.frontmostApplication.map { String($0.processIdentifier) } ?? "none"), agent \(agent.pid)")
        await agent.quit()
    }

    // MARK: A wallpaper of its own

    /// With an item, that wallpaper shows in windows of its own while the display's playlist is
    /// held: one scene host at a time, the playlist's time stands, and afterwards the display shows
    /// exactly what it showed (the same item, the same time to the next change, the same options,
    /// the scene clock where it was).
    @Test func anItemShowsOverHeldWallpapersAndEverythingComesBackAsItWas() async throws {
        let agent = try screensaverAgent()
        try await agent.start(["--no-restore"])
        let items = try (0..<2).map { index -> [String: Any] in
            let item = try TestWallpapers.patternScene(in: agent.runtime, name: "own-\(index)")
            return ["key": "k\(index)", "path": item.path, "properties": ["topleft": ["1 0 0", "0 0 1"][index]], "options": ["fps": 24]]
        }
        let set = try agent.send(["request": "set-playlist", "playlist": ["name": "Вечер", "items": items, "mode": "timer", "interval": 600]])
        #expect(set.ok, "\(set.error ?? "")")
        let ownWindow = try #require(set.state.displays.first?.windowNumber)
        _ = try await agent.waitForStatus { ($0.scene?.frames ?? 0) > 5 }
        try agent.hook("clock", ["advance": 100])
        let before = try await agent.status()
        #expect(before.display?.playlist?.nextChangeSeconds == 500 && before.display?.playlist?.key == "k0")
        #expect(before.wallpaper?.options?.fps == 24)
        let saverScene = try TestWallpapers.patternScene(in: agent.runtime, name: "saver")
        try setScreensaver(agent, ["source": ["path": saverScene.path, "properties": ["topleft": "0 1 0"]]])

        final class Most: @unchecked Sendable { var hosts = 0; var done = false }
        let most = Most()
        let pid = agent.pid
        let watcher = Task {
            while !most.done {
                most.hosts = max(most.hosts, await TestAgent.children(of: pid, matching: "scenehost-test").count)
                try? await Task.sleep(nanoseconds: 30_000_000)
            }
        }
        let positionBefore = try #require(try await agent.status().wallpaper?.position)
        let heldFrom = Date()
        let start = try startNow(agent)
        #expect(start.ok, "\(start.error ?? "")")
        let status = try #require(start.state.screensaver)
        #expect(status.active && status.shows == "item" && status.startedBy == "request" && status.starting == false)
        let saverWindow = try #require(status.windows?.first?.windowNumber)
        #expect(saverWindow != ownWindow && status.windows?.count == start.state.displays.count)
        let held = try #require(start.state.displays.first)
        #expect(held.pauseReasons == ["screensaver"] && !held.playing, "the display's own wallpaper is held: \(held.pauseReasons)")
        #expect(agent.log.contains("its scene host was ended for the screensaver"), "\(agent.log.suffix(800))")
        if WindowCapture.permitted {
            let saverPixel = try await WindowCapture.pixels(windowID: UInt32(saverWindow)).pixel(0.25, 0.25)
            #expect(saverPixel.green > 200 && saverPixel.red < 60, "the screensaver's wallpaper: \(saverPixel)")
            let ownPixel = try await WindowCapture.pixels(windowID: UInt32(ownWindow)).pixel(0.25, 0.25)
            #expect(ownPixel.red > 200 && ownPixel.blue < 60, "the held wallpaper keeps its picture: \(ownPixel)")
            print("MEASURE screensaver item: its window \(saverPixel), the held window \(ownPixel)")
        }
        // Time passes while the playlist is not seen: none of it counts.
        try agent.hook("clock", ["advance": 300])
        try await Task.sleep(nanoseconds: 3_000_000_000)
        let during = try await agent.status()
        #expect(during.display?.playlist?.nextChangeSeconds == 500 && during.display?.playlist?.key == "k0")
        #expect(saver(during)?.active == true)

        #expect(try stopNow(agent).ok)
        let (back, after) = try await agent.waitForStatus(timeout: 15) { $0.display?.playing == true && $0.display?.pauseReasons.isEmpty == true }
        let heldSeconds = Date().timeIntervalSince(heldFrom)
        #expect(back, "the display's own wallpaper plays again: \(String(describing: after.display?.pauseReasons))")
        #expect(saver(after)?.active == false && saver(after)?.endedBy == "request")
        #expect(after.display?.playlist?.key == "k0" && after.display?.playlist?.nextChangeSeconds == 500)
        #expect(after.wallpaper?.options?.fps == 24 && after.wallpaper?.optionsSet == ["fps"])
        #expect(after.wallpaper?.properties?.first { $0.name == "topleft" }?.value == .string("1 0 0"))
        let positionAfter = after.wallpaper?.position ?? 0
        #expect(positionAfter - positionBefore < heldSeconds - 1.5,
                "the scene clock stood while it was held: \(positionBefore) -> \(positionAfter) over \(heldSeconds) s")
        print("MEASURE screensaver item: scene clock \(String(format: "%.2f", positionBefore)) -> \(String(format: "%.2f", positionAfter)) s "
            + "over \(String(format: "%.1f", heldSeconds)) s held")
        let onScreen = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        #expect(!onScreen.contains { ($0[kCGWindowNumber as String] as? Int) == saverWindow }, "the screensaver's window is gone")
        if WindowCapture.permitted {
            _ = try await agent.waitForStatus { ($0.scene?.frames ?? 0) > 3 }
            let ownPixel = try await WindowCapture.pixels(windowID: UInt32(ownWindow)).pixel(0.25, 0.25)
            #expect(ownPixel.red > 200 && ownPixel.green < 60, "the display's own wallpaper again: \(ownPixel)")
        }
        try await Task.sleep(nanoseconds: 500_000_000)
        most.done = true
        _ = await watcher.value
        #expect(most.hosts == 1, "never two scene hosts at once: \(most.hosts)")
        // The playlist goes on with the time it had.
        try agent.hook("clock", ["advance": 500])
        let (changed, next) = try await agent.waitForStatus(timeout: 15) { $0.display?.playlist?.key == "k1" }
        #expect(changed, "\(String(describing: next.display?.playlist))")
        await agent.quit()
    }

    /// An item that cannot be shown: the start fails with its code, the displays' own wallpapers
    /// play on, and the screensaver does not try again before input.
    @Test func anItemThatCannotBeShownFailsTheStartAndHoldsNothing() async throws {
        let agent = try screensaverAgent()
        try await agent.start(["--no-restore"])
        let own = try TestWallpapers.patternScene(in: agent.runtime)
        #expect(try await agent.request(["set", own.path]).reply.ok)
        let broken = agent.runtime.appendingPathComponent("broken", isDirectory: true)
        try FileManager.default.createDirectory(at: broken, withIntermediateDirectories: true)
        try setScreensaver(agent, ["enabled": true, "idleMinutes": 1, "source": ["path": broken.path]])
        let reply = try startNow(agent)
        #expect(!reply.ok && reply.code == "invalid-item", "\(reply.code ?? "") \(reply.error ?? "")")
        #expect(reply.state.screensaver?.active == false && reply.state.screensaver?.endedBy == "failed")
        #expect(reply.state.screensaver?.errorCode == "invalid-item")
        let (playing, answer) = try await agent.waitForStatus { $0.display?.playing == true }
        #expect(playing, "\(String(describing: answer.display?.pauseReasons))")
        // By itself: after input and the idle time, one try, then it waits for input.
        try idle(agent, 0)
        try idle(agent, 61)
        _ = try await waitActive(agent, false, timeout: 3)
        try await Task.sleep(nanoseconds: 2_500_000_000)
        let waiting = try #require(saver(try await agent.status()))
        #expect(waiting.starts == 2 && waiting.ends == 2 && waiting.waitsForInput == true, "\(waiting)")
        await agent.quit()
    }

    // MARK: What keeps it from starting, and what ends it

    @Test func whatKeepsItFromStartingIsReportedAndLockSleepAndTheSystemsScreenSaverEndIt() async throws {
        let agent = try screensaverAgent()
        try await agent.start(["--no-restore"])
        func blocked() async throws -> String? { saver(try await agent.status())?.blockedBy }
        #expect(try await blocked() == "disabled")
        try setScreensaver(agent, ["enabled": true, "idleMinutes": 1])
        #expect(try await blocked() == "no-wallpaper")
        var reply = try startNow(agent)
        #expect(!reply.ok && reply.code == "no-wallpaper", "\(reply.error ?? "")")
        let scene = try TestWallpapers.patternScene(in: agent.runtime)
        #expect(try await agent.request(["set", scene.path]).reply.ok)
        #expect(try await blocked() == nil)

        // A video plays elsewhere.
        try agent.hook("media", ["held": "VLC"])
        var status = try #require(saver(try await agent.status()))
        #expect(status.blockedBy == "media" && status.mediaHeldBy == ["VLC"] && status.startsIn == nil, "\(status)")
        try idle(agent, 61)
        try await Task.sleep(nanoseconds: 1_500_000_000)
        #expect(saver(try await agent.status())?.active == false, "not while the video plays")
        try setScreensaver(agent, ["respectMedia": false])
        _ = try await waitActive(agent, true, timeout: 4)
        try await input(agent)
        _ = try await waitActive(agent, false)
        try setScreensaver(agent, ["respectMedia": true])
        try agent.hook("media", ["held": false])
        // From here on the idle time must not reach the threshold by itself.
        try setScreensaver(agent, ["idleMinutes": 10])

        // A power rule pauses wallpapers.
        _ = try await agent.request(["set-rules", "onBattery=pause"])
        try agent.hook("power", ["battery": true])
        #expect(try await blocked() == "battery")
        reply = try startNow(agent)
        #expect(reply.ok, "a start that was asked for is the owner's wish: \(reply.error ?? "")")
        #expect(try stopNow(agent).ok)
        try agent.hook("power", ["battery": false])
        #expect(try await blocked() == nil)

        // The lock: no start, and a lock ends it.
        agent.lock()
        _ = try await agent.waitForStatus { $0.reply.state.screensaver?.blockedBy == "locked" }
        reply = try startNow(agent)
        #expect(!reply.ok && reply.code == "screensaver-blocked" && (reply.error ?? "").contains("locked"), "\(reply.error ?? "")")
        agent.unlock()
        _ = try await agent.waitForStatus { $0.reply.state.screensaver?.blockedBy == nil }
        #expect(try startNow(agent).ok)
        agent.lock()
        var ended = try await waitActive(agent, false)
        #expect(saver(ended)?.endedBy == "locked")
        agent.unlock()
        _ = try await agent.waitForStatus { $0.reply.state.screensaver?.blockedBy == nil }

        // The system's screen saver: its notification ends ours, and while it runs ours does not start.
        #expect(try startNow(agent).ok)
        DistributedNotificationCenter.default().postNotificationName(Notification.Name("com.apple.screensaver.didstart" + agent.lockSuffix),
                                                                     object: nil, userInfo: nil, deliverImmediately: true)
        ended = try await waitActive(agent, false)
        #expect(saver(ended)?.endedBy == "system-screen-saver")
        #expect(try await blocked() == "system-screen-saver")
        DistributedNotificationCenter.default().postNotificationName(Notification.Name("com.apple.screensaver.didstop" + agent.lockSuffix),
                                                                     object: nil, userInfo: nil, deliverImmediately: true)
        _ = try await agent.waitForStatus { $0.reply.state.screensaver?.blockedBy == nil }
        // The same through the hook.
        try agent.hook("system-screen-saver", ["running": true])
        #expect(try await blocked() == "system-screen-saver")
        try agent.hook("system-screen-saver", ["running": "real"])

        // Sleep ends it.
        #expect(try startNow(agent).ok)
        try agent.hook("sleep")
        ended = try await waitActive(agent, false)
        #expect(saver(ended)?.endedBy == "system-asleep")
        try agent.hook("wake")
        #expect(try await blocked() == nil)

        // Switched off: it never starts by itself, but can be shown on request.
        try setScreensaver(agent, ["enabled": false])
        try idle(agent, 7200)
        try await Task.sleep(nanoseconds: 1_500_000_000)
        status = try #require(saver(try await agent.status()))
        #expect(!status.active && status.blockedBy == "disabled" && status.summary == "off")
        #expect(try startNow(agent).ok)
        #expect(try stopNow(agent).ok)
        await agent.quit()
    }

    // MARK: A start on request, and no loop after a stop

    @Test func aStartOnRequestIgnoresInputForHalfASecondAndAStopDoesNotStartItAgain() async throws {
        let agent = try screensaverAgent()
        try await agent.start(["--no-restore"])
        let scene = try TestWallpapers.patternScene(in: agent.runtime)
        #expect(try await agent.request(["set", scene.path]).reply.ok)
        let started = Date()
        let reply = try startNow(agent)
        #expect(reply.ok && reply.state.screensaver?.startedBy == "request")
        // The click that asked for it lets go of the button right away.
        try idle(agent, 0)
        try await Task.sleep(nanoseconds: 300_000_000)
        #expect(saver(try await agent.status())?.active == true, "input within 0.5 s of the start does not end it")
        let wait = 0.75 - Date().timeIntervalSince(started)
        if wait > 0 { try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)) }
        try idle(agent, 0)
        let ended = try await waitActive(agent, false, timeout: 2)
        #expect(saver(ended)?.endedBy == "input")

        // Started by itself and stopped by a request while the idle time is still long: it waits for input.
        try setScreensaver(agent, ["enabled": true, "idleMinutes": 1])
        try idle(agent, 61)
        _ = try await waitActive(agent, true)
        #expect(try stopNow(agent).ok)
        try await Task.sleep(nanoseconds: 2_500_000_000)
        var status = try #require(saver(try await agent.status()))
        #expect(!status.active && status.endedBy == "request" && status.waitsForInput == true && status.startsIn == nil, "\(status)")
        try idle(agent, 0)
        status = try #require(saver(try await agent.status()))
        #expect(status.waitsForInput == nil && (status.startsIn ?? 0) > 58, "\(status)")
        try idle(agent, 60.5)
        _ = try await waitActive(agent, true)
        try await input(agent)
        _ = try await waitActive(agent, false)
        await agent.quit()
    }

    // MARK: Saved, the menu, the client

    @Test func theSettingsAreSavedTheMenuSwitchesAndTheClientSpeaksInWords() async throws {
        let agent = try screensaverAgent()
        try await agent.start(["--no-restore"])
        var outcome = await agent.control(["set-screensaver", "enabled=true", "idleMinutes=7", "respectMedia=false"])
        #expect(outcome.status == 0, "\(outcome.error)")
        outcome = await agent.control(["screensaver"])
        #expect(outcome.status == 0)
        #expect(outcome.output.hasPrefix("screensaver: on, after 7 min without input, shows the current wallpapers, also while a video plays; "
            + "will not start: nothing to show"), "\(outcome.output)")
        outcome = await agent.control(["status"])
        #expect(outcome.output.contains("screensaver: on, after 7 min"), "\(outcome.output)")
        #expect(await agent.control(["screensaver", "start"]).status == 1, "nothing to show")
        #expect(await agent.control(["set-screensaver", "idleMinutes=0"]).status == 64)

        // The menu (Wallpaper Engine's since increment 11) has «Изменить заставку», which opens
        // the window; the switch and the start are requests (and controls of the window).
        let menu = (try agent.hook("menu")["menu"] as? [[String: Any]]) ?? []
        #expect(menu.contains { $0["title"] as? String == "Изменить заставку" && $0["action"] as? String == "show-screensaver" }, "\(menu)")
        #expect(!menu.contains { ($0["action"] as? String)?.hasPrefix("screensaver-") == true })
        #expect(try await agent.request(["set-screensaver", "enabled=false"]).reply.ok)
        #expect(saver(try await agent.status())?.enabled == false)
        #expect(try await agent.request(["set-screensaver", "enabled=true"]).reply.ok)
        #expect(saver(try await agent.status())?.enabled == true)
        let scene = try TestWallpapers.patternScene(in: agent.runtime)
        #expect(try await agent.request(["set", scene.path]).reply.ok)
        #expect(try await agent.request(["screensaver", "start"]).reply.ok)
        #expect(saver(try await agent.status())?.active == true)
        outcome = await agent.control(["screensaver"])
        #expect(outcome.output.contains("showing, started on request") && outcome.output.contains("test agent: below the desktop picture"),
                "\(outcome.output)")
        outcome = await agent.control(["screensaver", "stop"])
        #expect(outcome.status == 0)

        // Saved and restored after a restart; without the test hooks the hooks are refused.
        await agent.quit()
        agent.setEnvironment("DRIFTGLASS_TEST_HOOKS", nil)
        try await agent.start(["--no-restore"])
        let restored = try #require(saver(try await agent.status()))
        #expect(restored.enabled && restored.idleMinutes == 7 && !restored.respectMedia && restored.source == .current, "\(restored)")
        let refused = try agent.raw(#"{"request":"test-hook","hook":"idle","seconds":600}"#)
        #expect(refused["ok"] as? Bool == false && refused["code"] as? String == "bad-request")
        await agent.quit()
    }

    // MARK: Cost

    /// Deliverable 2: the polling costs nothing measurable. The agent's CPU time over 20 s with
    /// the screensaver off, enabled and waiting (the real HIDIdleTime once a second), and showing
    /// the held picture of a paused wallpaper (readings every 100 ms).
    @Test func thePollingCostsNothingMeasurable() async throws {
        let agent = try screensaverAgent(["DRIFTGLASS_TEST_IDLE": ""])
        try await agent.start(["--no-restore"])
        let scene = try TestWallpapers.patternScene(in: agent.runtime)
        #expect(try await agent.request(["set", scene.path]).reply.ok)
        #expect(try await agent.request(["pause"]).reply.ok)
        try await Task.sleep(nanoseconds: 3_000_000_000)
        func share(over seconds: Double) async throws -> Double {
            let first = try await agent.status().reply.state.process.cpuSeconds
            try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            let second = try await agent.status().reply.state.process.cpuSeconds
            return (second - first) / seconds * 100
        }
        let off = try await share(over: 20)
        try setScreensaver(agent, ["enabled": true, "idleMinutes": 120])
        let waiting = try await share(over: 20)
        #expect(saver(try await agent.status())?.idleSource == "system")
        // Showing: the readings every 100 ms come from the hook here, so that the owner's own
        // input cannot end it during the measurement.
        try idle(agent, 0)
        #expect(try startNow(agent).ok)
        let showing = try await share(over: 20)
        #expect(saver(try await agent.status())?.active == true)
        print("MEASURE screensaver polling, agent CPU (debug build): off \(String(format: "%.3f", off)) %, enabled and waiting "
            + "\(String(format: "%.3f", waiting)) %, showing (paused wallpaper, 10 readings a second) \(String(format: "%.3f", showing)) % of a core")
        #expect(waiting - off < 0.5, "waiting costs nothing measurable: \(off) -> \(waiting)")
        #expect(showing - off < 1.0, "showing costs little: \(off) -> \(showing)")
        #expect(try stopNow(agent).ok)
        await agent.quit()
    }
}
