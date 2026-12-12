import Foundation
import Testing
@testable import AgentCore

/// Clicks on the desktop through the agent as a process (docs/02-architecture.md, "Increment 4,
/// finishing round: contract"), and the fade that begins while the old scene host loads its
/// scene again.
///
/// No event is posted to the system anywhere here: the test hook `click` hands the agent the
/// left mouse button at a place of the screen as if its monitor had reported it. The monitor
/// itself is installed for real by the agents these tests start (the status says so), and a
/// real click of the owner on his desktop while a test runs would be counted too, which is why
/// the counts are compared with what they were, not with fixed numbers.
@Suite("Clicks on the desktop through the agent", .serialized, .showsWindows)
struct ClicksEndToEndTests {
    func agent(_ extra: [String: String] = [:]) throws -> TestAgent {
        let agent = try TestAgent(environment: ["DRIFTGLASS_SCENEHOST_MIRAGE": TestBinaries.testHost.path, "DRIFTGLASS_SCENE_ENGINE": "mirage",
                                                "DRIFTGLASS_TEST_HOOKS": "1", "DRIFTGLASS_TEST_CLOCK": "manual",
                                                "DRIFTGLASS_TEST_POWER": "ac"].merging(extra) { $1 })
        agent.setEnvironment("DRIFTGLASS_ASSETS", try agent.makeAssets().path)
        return agent
    }

    static var clickProbe: URL { TestBinaries.repository.appendingPathComponent("content/test-items/click-probe", isDirectory: true) }

    /// The hook `click`: the reply's state.
    @discardableResult
    func click(_ agent: TestAgent, x: Double, y: Double, desktop: Any = true, phase: String = "click") throws -> ControlReply {
        try agent.send(["request": "test-hook", "hook": "click", "x": x, "y": y, "desktop": desktop, "phase": phase])
    }

    func clicks(_ reply: ControlReply) throws -> ClickState { try #require(reply.state.clicks) }

    /// A picture of the agent's wallpaper window (kept as `<name>.png` when
    /// `DRIFTGLASS_TEST_PICTURE_DIR` names a folder).
    func picture(_ agent: TestAgent, _ name: String, width: Int = 1280, height: Int = 832) async throws -> ImagePixels {
        let window = UInt32(try #require(try await agent.status().display?.windowNumber))
        let image = try await WindowCapture.image(windowID: window, width: width, height: height)
        WindowCapture.keep(image, as: name)
        return try #require(ImagePixels(image))
    }

    // A capture goes through the display's colour matching, so pure colours come back nearly pure.
    func greenish(_ colour: RGB) -> Bool { colour.green > 150 && colour.red < 110 && colour.blue < 110 }
    func bluish(_ colour: RGB) -> Bool { colour.blue > 160 && colour.red < 110 && colour.green < 110 }
    func yellowish(_ colour: RGB) -> Bool { colour.red > 190 && colour.green > 190 && colour.blue < 120 }
    func darkRed(_ colour: RGB) -> Bool { colour.red > 80 && colour.red < 190 && colour.green < 70 && colour.blue < 70 }
    func dark(_ colour: RGB) -> Bool { colour.red < 90 && colour.green < 90 && colour.blue < 100 }
    func orange(_ colour: RGB) -> Bool { colour.red > 190 && colour.green > 80 && colour.green < 190 && colour.blue < 100 }

    // MARK: A web page

    @Test func aClickOnTheDesktopReachesTheWebPageWhereThePointerIs() async throws {
        let agent = try agent()
        try await agent.start(["--no-restore"])
        let set = try await agent.request(["set", Self.clickProbe.path])
        #expect(set.reply.ok, "\(set.reply.error ?? "")")
        #expect(set.reply.state.capabilities?.contains("clicks") == true && set.reply.state.rules?.clicks == true)
        // The owner's own clicks while the test runs do not count (DRIFTGLASS_TEST_IGNORE_REAL_CLICKS).
        #expect(agent.log.contains("TEST HOOK: presses and releases the mouse monitor reports are dropped"), "\(agent.log)")
        let display = try #require(set.display)
        let width = Double(display.pointWidth), height = Double(display.pointHeight)
        var (met, answer) = try await agent.waitForStatus { $0.reply.state.clicks?.monitoring == true && $0.reply.state.clicks?.pointer == true }
        #expect(met, "a web page takes clicks: the mouse button is watched while it plays (\(String(describing: answer.reply.state.clicks)))")
        #expect(answer.wallpaper?.renderer?.web?.clickEvents == 0)
        let before = try clicks(answer.reply)

        // On the empty part of the page, as a click on the desktop.
        let x = (width * 0.7).rounded(), y = (height * 0.6).rounded()
        var reply = try click(agent, x: x, y: y)
        #expect(reply.ok, "\(reply.error ?? "")")
        var counts = try clicks(reply)
        #expect(counts.presses == before.presses + 1 && counts.forwarded == before.forwarded + 1 && counts.ignored == before.ignored
            && counts.hookPresses == before.hookPresses + 1, "\(counts)")
        (met, answer) = try await agent.waitForStatus { $0.wallpaper?.renderer?.web?.clickEvents == 1 }
        #expect(met, "\(String(describing: answer.wallpaper?.renderer?.web?.clickEvents))")
        #expect(agent.log.contains("click: press at") && agent.log.contains("forwarded to the web wallpaper"))
        #expect(agent.log.contains("click: release at") && agent.log.contains("on display \(display.id) forwarded to the web wallpaper"))
        if !WindowCapture.permitted { print("NOTE no Screen Recording permission: the picture checks of the clicks are left out") }
        if WindowCapture.permitted {
            // The page marks the click: a green square of 60 points on a blue one of 120, where
            // the pointer was, and nothing where it was not.
            let pixels = try await pictureUntil({ try await picture(agent, "click-web-1") },
                                                { greenish($0.mean(x / width, y / height, radius: 4)) })
            let centre = pixels.mean(x / width, y / height, radius: 4)
            let ring = pixels.mean((x + 45) / width, (y + 45) / height, radius: 3)
            let away = pixels.mean((x - 200) / width, y / height, radius: 4)
            print("MEASURE picture after a click on the web page at \(Int(x)),\(Int(y)): centre \(centre), 45 points off \(ring), 200 points off \(away)")
            #expect(greenish(centre), "the click mark: \(centre); \(MachineLoad.summary())")
            #expect(bluish(ring), "the press mark around it: \(ring)")
            #expect(dark(away), "the page's background elsewhere: \(away)")
            #expect(darkRed(pixels.mean(0.25, 0.2, radius: 4)), "the panel was not clicked: \(pixels.mean(0.25, 0.2, radius: 4))")
        }

        // On the panel (10 to 40 percent across, 10 to 30 percent down): its own listener hears it.
        reply = try click(agent, x: (width * 0.3).rounded(), y: (height * 0.2).rounded())
        (met, answer) = try await agent.waitForStatus { $0.wallpaper?.renderer?.web?.clickEvents == 2 }
        #expect(met)
        if WindowCapture.permitted {
            let pixels = try await pictureUntil({ try await picture(agent, "click-web-2-panel") }, {
                yellowish($0.mean(0.15, 0.13, radius: 4)) && greenish($0.mean(0.3, 0.2, radius: 4))
            })
            print("MEASURE picture after a click on the panel: the panel \(pixels.mean(0.15, 0.13, radius: 4)), the click mark \(pixels.mean(0.3, 0.2, radius: 4))")
            #expect(yellowish(pixels.mean(0.15, 0.13, radius: 4)), "the panel after a click on it: \(pixels.mean(0.15, 0.13, radius: 4)); \(MachineLoad.summary())")
            #expect(greenish(pixels.mean(0.3, 0.2, radius: 4)), "the mark of that click: \(pixels.mean(0.3, 0.2, radius: 4))")
        }

        // A press that was not on the desktop is not forwarded, and says why.
        reply = try click(agent, x: x - 300, y: y, desktop: false)
        counts = try clicks(reply)
        #expect(counts.presses == before.presses + 3 && counts.forwarded == before.forwarded + 2 && counts.ignored == before.ignored + 1
            && counts.lastIgnored == "window", "\(counts)")
        #expect(reply.state.displays.first?.wallpaper?.renderer?.web?.clickEvents == 2)
        // With the window list deciding (as for the monitor): whatever is on the owner's screen
        // now, the press is counted once, as forwarded or as not on the desktop, and nothing breaks.
        reply = try click(agent, x: x - 300, y: y, desktop: "real")
        counts = try clicks(reply)
        #expect(counts.presses == before.presses + 4 && counts.forwarded + counts.ignored == counts.presses, "\(counts)")
        print("NOTE a click decided by the real window list: \(counts.forwarded == before.forwarded + 3 ? "forwarded" : "not forwarded (\(counts.lastIgnored ?? "?"))")")

        // The client prints the counts.
        let text = await agent.control(["status"])
        #expect(text.output.contains("clicks: the left mouse button is watched") && text.output.contains("press(es) seen since the agent started"), "\(text.output)")
        #expect(text.output.contains("pointer events") && (text.output.contains(", clicks 2") || text.output.contains(", clicks 3")),
                "the page's own count: \(text.output)")
        // A wrong hook is refused.
        #expect(throws: (any Error).self) { try agent.hook("click", ["x": 10]) }
        await agent.quit()
    }

    @Test func aClickOnAMirroredPageLandsWhereThePointerIsOnTheDisplay() async throws {
        let agent = try agent()
        try await agent.start(["--no-restore"])
        let set = try await agent.request(["set", Self.clickProbe.path, "--option", "flip=true"])
        #expect(set.reply.ok, "\(set.reply.error ?? "")")
        let display = try #require(set.display)
        let width = Double(display.pointWidth), height = Double(display.pointHeight)
        _ = try await agent.waitForStatus { $0.reply.state.clicks?.monitoring == true }
        // A quarter in from the left of the display: three quarters in from the left of the page.
        let x = (width * 0.25).rounded(), y = (height * 0.7).rounded()
        try click(agent, x: x, y: y)
        let (met, _) = try await agent.waitForStatus { $0.wallpaper?.renderer?.web?.clickEvents == 1 }
        #expect(met)
        if WindowCapture.permitted {
            let pixels = try await pictureUntil({ try await picture(agent, "click-web-mirrored") },
                                                { greenish($0.mean(x / width, y / height, radius: 4)) })
            print("MEASURE picture of the mirrored page after a click at \(Int(x)),\(Int(y)): there \(pixels.mean(x / width, y / height, radius: 4)), on the other side \(pixels.mean(1 - x / width, y / height, radius: 4))")
            #expect(greenish(pixels.mean(x / width, y / height, radius: 4)), "the mark is under the pointer: \(pixels.mean(x / width, y / height, radius: 4))")
            #expect(dark(pixels.mean(1 - x / width, y / height, radius: 4)), "and not on the other side: \(pixels.mean(1 - x / width, y / height, radius: 4))")
            // The panel is on the right now.
            #expect(darkRed(pixels.mean(0.75, 0.2, radius: 4)), "\(pixels.mean(0.75, 0.2, radius: 4))")
        }
        try click(agent, x: (width * 0.75).rounded(), y: (height * 0.2).rounded())
        _ = try await agent.waitForStatus { $0.wallpaper?.renderer?.web?.clickEvents == 2 }
        if WindowCapture.permitted {
            let pixels = try await pictureUntil({ try await picture(agent, "click-web-mirrored-panel") },
                                                { yellowish($0.mean(0.85, 0.13, radius: 4)) })
            #expect(yellowish(pixels.mean(0.85, 0.13, radius: 4)), "the mirrored panel took the click: \(pixels.mean(0.85, 0.13, radius: 4))")
        }
        await agent.quit()
    }

    // MARK: A scene

    @Test func aClickOnTheDesktopReachesASceneHostThatListsButtons() async throws {
        let agent = try agent()
        try await agent.start(["--no-restore"])
        let item = try TestWallpapers.patternScene(in: agent.runtime)
        let set = try await agent.request(["set", item.path])
        #expect(set.reply.ok, "\(set.reply.error ?? "")")
        #expect(set.scene?.hostTakes?.contains("buttons") == true && set.scene?.takesClicks == true && set.scene?.clickEvents == 0)
        let display = try #require(set.display)
        let width = Double(display.pointWidth), height = Double(display.pointHeight)
        var (met, answer) = try await agent.waitForStatus { $0.reply.state.clicks?.monitoring == true && ($0.scene?.frames ?? 0) > 3 }
        #expect(met, "\(String(describing: answer.reply.state.clicks))")
        let before = try clicks(answer.reply)

        // In the lower left quarter of the pattern (blue).
        let x = (width * 0.25).rounded(), y = (height * 0.75).rounded()
        let reply = try click(agent, x: x, y: y)
        #expect(try clicks(reply).forwarded == before.forwarded + 1)
        (met, answer) = try await agent.waitForStatus { $0.scene?.clickEvents == 1 }
        #expect(met, "\(String(describing: answer.scene?.clickEvents))")
        #expect(agent.log.contains("forwarded to the scene wallpaper"))
        if WindowCapture.permitted {
            // The test host leaves an orange square of 96 frame pixels where the click began. A
            // capture holds a surface of the host for a moment, so after each one the frames
            // must flow again before the next.
            let pixels = try await pictureUntil({
                let pixels = try await picture(agent, "click-scene")
                let frames = try await agent.status().scene?.frames ?? 0
                _ = try await agent.waitForStatus(timeout: 12) { ($0.scene?.frames ?? 0) > frames + 5 }
                return pixels
            }, { orange($0.mean(x / width + 0.01, y / height + 0.015, radius: 3)) })
            let mark = pixels.mean(x / width + 0.01, y / height + 0.015, radius: 3)
            print("MEASURE picture after a click on the scene at \(Int(x)),\(Int(y)): the host's mark \(mark)")
            // Two places, because the moving bar of the pattern can be on one of them.
            let other = [pixels.mean(0.4, 0.9, radius: 3), pixels.mean(0.1, 0.9, radius: 3)]
            #expect(orange(mark), "the mark of the click: \(mark); \(MachineLoad.summary())")
            #expect(other.contains(where: bluish), "the quarter around it: \(other)")
        }
        // A press alone, then its release: one more click, counted when the button comes up.
        try click(agent, x: (width * 0.75).rounded(), y: (height * 0.25).rounded(), phase: "down")
        #expect(try await agent.status().scene?.clickEvents == 1)
        try click(agent, x: (width * 0.75).rounded(), y: (height * 0.25).rounded(), phase: "up")
        (met, answer) = try await agent.waitForStatus { $0.scene?.clickEvents == 2 }
        #expect(met)
        let text = await agent.control(["status"])
        #expect(text.output.contains("clicks: 2 forwarded to the host"), "\(text.output)")
        await agent.quit()
    }

    /// The whole way with a real engine: a click on the desktop, through the agent and the `wm`
    /// host, to a script of the scene. The scene is `dg-synthetic` with another script on the
    /// alpha of its tile: a quarter until the script heard a `cursorClick`, full afterwards. The
    /// tile is orange, so it shows in a picture of the window. On mirage the same scene takes no
    /// clicks at all: that engine has no button input.
    @Test(.enabled(if: TestBinaries.bothEnginesAvailable, TestBinaries.enginesMissing))
    func aClickOnTheDesktopReachesAScriptOfASceneOnTheWmEngineAndMirageTakesNone() async throws {
        let agent = try TestAgent(environment: ["DRIFTGLASS_SCENEHOST_WM": TestBinaries.wmHost.path,
                                                "DRIFTGLASS_SCENEHOST_MIRAGE": TestBinaries.mirageHost.path, "DRIFTGLASS_TEST_HOOKS": "1"])
        agent.setEnvironment("DRIFTGLASS_ASSETS", try agent.makeAssets().path)
        try await agent.start(["--no-restore"])
        let item = agent.runtime.appendingPathComponent("dg-clickable", isDirectory: true)
        try FileManager.default.copyItem(at: TestBinaries.mirageFixture("dg-synthetic"), to: item)
        let file = item.appendingPathComponent("scene.json")
        var scene = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        var objects = try #require(scene["objects"] as? [[String: Any]])
        objects[1]["alpha"] = ["script": """
            'use strict';
            let clicks = 0;
            export function cursorClick(event) { clicks += 1; }
            export function update(value) {
            \treturn clicks > 0 ? 1.0 : 0.25;
            }
            """, "value": 1]
        scene["objects"] = objects
        try JSONSerialization.data(withJSONObject: scene).write(to: file)

        let set = try await agent.request(["set", item.path, "--engine", "wm"])
        #expect(set.reply.ok && set.scene?.engine == "wm", "\(set.reply.error ?? "")")
        #expect(set.scene?.hostTakes?.contains("buttons") == true && set.scene?.takesClicks == true)
        let display = try #require(set.display)
        let width = Double(display.pointWidth), height = Double(display.pointHeight)
        var (met, answer) = try await agent.waitForStatus { $0.reply.state.clicks?.monitoring == true && ($0.scene?.frames ?? 0) > 5 }
        #expect(met, "\(String(describing: answer.reply.state.clicks))")
        // Where the tile (centre 320, 540 of 1280x720) is on the display: the engine covers the
        // display with the scene and crops its sides.
        let aspect = Double(answer.scene?.width ?? 16) / Double(answer.scene?.height ?? 9)
        let visible = min(1280, 720 * aspect)
        let tile = ((320 - (1280 - visible) / 2) / visible, 540.0 / 720)
        func tileColour(_ name: String) async throws -> RGB {
            let pixels = try await picture(agent, name)
            let frames = try await agent.status().scene?.frames ?? 0
            _ = try await agent.waitForStatus(timeout: 12) { ($0.scene?.frames ?? 0) > frames + 5 }
            return pixels.mean(tile.0, tile.1, radius: 4)
        }
        var before: RGB?
        if WindowCapture.permitted {
            before = try await tileColour("click-wm-before")
            // A quarter orange over the backdrop: red about 0.25 + 0.75 x 0.2, far from full.
            #expect((before?.red ?? 255) < 170, "the tile before the click: \(String(describing: before))")
        }
        try click(agent, x: (tile.0 * width).rounded(), y: (tile.1 * height).rounded())
        (met, answer) = try await agent.waitForStatus { $0.scene?.clickEvents == 1 }
        #expect(met, "\(String(describing: answer.scene?.clickEvents))")
        if WindowCapture.permitted {
            try await Task.sleep(nanoseconds: 500_000_000)
            let after = try await tileColour("click-wm-after")
            print("MEASURE the tile of the scripted scene on the wm engine: \(String(describing: before)) before the click, \(after) after it")
            #expect(after.red > 225 && after.green > 90 && after.green < 170 && after.blue < 60, "the script heard the click: the tile is fully orange: \(after)")
        }
        // A click beside the tile is forwarded to the host as well, and is not for that script.
        try click(agent, x: (width * 0.85).rounded(), y: (height * 0.2).rounded())
        (met, answer) = try await agent.waitForStatus { $0.scene?.clickEvents == 2 }
        #expect(met)

        // The same scene on mirage: no click is taken, and the mouse button is not watched.
        let other = try await agent.request(["set", item.path, "--engine", "mirage"])
        #expect(other.reply.ok && other.scene?.engine == "mirage", "\(other.reply.error ?? "")")
        (met, answer) = try await agent.waitForStatus { ($0.scene?.frames ?? 0) > 5 }
        #expect(answer.scene?.takesClicks == false && answer.scene?.hostTakes?.contains("buttons") == false)
        #expect(answer.reply.state.clicks?.monitoring == false && answer.reply.state.clicks?.pointer == true)
        let ignored = try click(agent, x: (tile.0 * width).rounded(), y: (tile.1 * height).rounded())
        #expect(ignored.state.clicks?.lastIgnored == "no-wallpaper" && ignored.state.displays.first?.wallpaper?.renderer?.scene?.clickEvents == 0)
        await agent.quit()
    }

    /// A scene whose host does not list `buttons`, and a video: nothing takes clicks, so the
    /// mouse button is not watched at all.
    @Test func withoutAWallpaperThatTakesClicksThereIsNoMonitor() async throws {
        let agent = try agent(["DRIFTGLASS_TEST_SCENEHOST_ARGS": "--takes setMuted,setVolume,setRate,fps"])
        try await agent.start(["--no-restore"])
        var status = try await agent.status()
        #expect(status.reply.state.clicks == ClickState(), "nothing shows: \(String(describing: status.reply.state.clicks))")
        let item = try TestWallpapers.patternScene(in: agent.runtime)
        let set = try await agent.request(["set", item.path])
        #expect(set.reply.ok && set.scene?.takesClicks == false, "\(set.reply.error ?? "")")
        _ = try await agent.waitForStatus { ($0.scene?.frames ?? 0) > 3 }
        status = try await agent.status()
        #expect(status.reply.state.clicks?.monitoring == false, "this host takes no button")
        #expect(status.reply.state.clicks?.pointer == true, "the pointer is still followed")
        #expect(!agent.log.contains("clicks: watching"))
        let display = try #require(status.display)
        let reply = try click(agent, x: Double(display.pointWidth) / 2, y: Double(display.pointHeight) / 2)
        #expect(try clicks(reply).forwarded == 0 && clicks(reply).lastIgnored == "no-wallpaper", "\(String(describing: reply.state.clicks))")
        #expect(reply.state.displays.first?.wallpaper?.renderer?.scene?.clickEvents == 0)
        let text = await agent.control(["status"])
        #expect(text.output.contains("not watched (no wallpaper that takes clicks is playing)"), "\(text.output)")
        #expect(text.output.contains("this host takes no mouse button"), "\(text.output)")

        if let clip = TestWallpapers.videoClip {
            let video = try await agent.request(["set", clip.path])
            #expect(video.reply.ok && video.reply.state.clicks?.monitoring == false && video.reply.state.clicks?.pointer == false)
        }
        // A web page after it: watched from the moment it plays.
        let web = try await agent.request(["set", Self.clickProbe.path])
        #expect(web.reply.ok)
        let (met, _) = try await agent.waitForStatus { $0.reply.state.clicks?.monitoring == true }
        #expect(met)
        #expect(agent.log.contains("clicks: watching the left mouse button"))
        await agent.quit()
    }

    // MARK: The rule, and when the monitor exists

    @Test func theRuleClicksSwitchesTheMonitorOffAndIsKept() async throws {
        let agent = try agent()
        try await agent.start([])
        let set = try await agent.request(["set", Self.clickProbe.path])
        #expect(set.reply.ok)
        var (met, answer) = try await agent.waitForStatus { $0.reply.state.clicks?.monitoring == true }
        #expect(met)
        let display = try #require(answer.display)
        let x = Double(display.pointWidth) * 0.6, y = Double(display.pointHeight) * 0.6

        var rules = try await agent.request(["set-rules", "clicks=false"])
        #expect(rules.reply.ok && rules.reply.state.rules?.clicks == false, "\(rules.reply.error ?? "")")
        #expect(rules.reply.state.clicks?.monitoring == false, "with the rule off no monitor exists")
        #expect(rules.reply.state.clicks?.pointer == true, "the pointer's position is another matter")
        #expect(agent.log.contains("clicks: no longer watching the mouse button (the rule clicks is off)"))
        let before = try clicks(rules.reply)
        // Even a click that is handed in is dropped.
        let reply = try click(agent, x: x, y: y)
        #expect(try clicks(reply).presses == before.presses && clicks(reply).forwarded == before.forwarded)
        #expect(reply.state.displays.first?.wallpaper?.renderer?.web?.clickEvents == 0)
        var text = await agent.control(["rules"])
        #expect(text.output.contains("clicks false") && text.output.contains("not watched (the rule clicks is off)"), "\(text.output)")

        // The rule is saved: it is still off after a restart, with the page restored and playing.
        let installs = agent.log.components(separatedBy: "clicks: watching the left mouse button").count - 1
        #expect(installs == 1)
        await agent.quit()
        try await agent.start([])
        (met, answer) = try await agent.waitForStatus { $0.wallpaper?.kind == "web" && $0.display?.playing == true }
        #expect(met, "the page is restored")
        #expect(answer.reply.state.rules?.clicks == false && answer.reply.state.clicks?.monitoring == false)
        #expect(agent.log.components(separatedBy: "clicks: watching the left mouse button").count - 1 == installs,
                "no monitor was installed in the second run")

        // Back on (null is the default): watched again, and a click arrives.
        rules = try await agent.request(["set-rules", "clicks=null"])
        #expect(rules.reply.state.rules?.clicks == true)
        (met, answer) = try await agent.waitForStatus { $0.reply.state.clicks?.monitoring == true }
        #expect(met)
        try click(agent, x: x, y: y)
        (met, answer) = try await agent.waitForStatus { $0.wallpaper?.renderer?.web?.clickEvents == 1 }
        #expect(met)
        text = await agent.control(["rules"])
        #expect(text.output.contains("clicks true") && text.output.contains("is watched"), "\(text.output)")
        // A wrong value is refused and changes nothing.
        let wrong = try agent.send(["request": "set-rules", "rules": ["clicks": "no"]])
        #expect(!wrong.ok && wrong.code == "invalid-property" && wrong.state.rules?.clicks == true)
        await agent.quit()
    }

    /// The monitor exists exactly while the wallpaper plays: not while the owner paused it, not
    /// while the desktop is covered, not after `stop`.
    @Test func theMonitorIsThereOnlyWhileTheWallpaperPlays() async throws {
        let agent = try agent()
        try await agent.start(["--no-restore"])
        // 1.1.0: a covered wallpaper plays on by default (whenCovered run); this test is about one
        // that the cover holds.
        #expect(try await agent.request(["set-rules", "whenCovered=pause"]).reply.ok)
        _ = try await agent.request(["set", Self.clickProbe.path])
        var (met, answer) = try await agent.waitForStatus { $0.reply.state.clicks?.monitoring == true }
        #expect(met)
        let display = try #require(answer.display)
        let x = Double(display.pointWidth) * 0.6, y = Double(display.pointHeight) * 0.6

        var reply = try await agent.request(["pause"]).reply
        #expect(reply.state.clicks?.monitoring == false && reply.state.clicks?.pointer == false, "paused by the owner")
        let held = try click(agent, x: x, y: y)
        #expect(try clicks(held).forwarded == 0 && clicks(held).lastIgnored == "no-wallpaper")
        reply = try await agent.request(["resume"]).reply
        #expect(reply.state.clicks?.monitoring == true)

        try agent.hook("occlusion", ["covered": true])
        (met, answer) = try await agent.waitForStatus { $0.reply.state.clicks?.monitoring == false }
        #expect(met, "the desktop is covered")
        try agent.hook("occlusion", ["covered": false])
        (met, answer) = try await agent.waitForStatus { $0.reply.state.clicks?.monitoring == true }
        #expect(met, "and showing again")

        // A press, and the wallpaper is held before the button comes up: the press ends, no click.
        try click(agent, x: x, y: y, phase: "down")
        reply = try await agent.request(["pause"]).reply
        #expect(reply.state.clicks?.monitoring == false)
        #expect(agent.log.contains("ended without a release for the wallpaper"))
        try click(agent, x: x, y: y, phase: "up")
        reply = try await agent.request(["resume"]).reply
        #expect(reply.state.displays.first?.wallpaper?.renderer?.web?.clickEvents == 0, "no click was counted")
        try click(agent, x: x, y: y)
        (met, answer) = try await agent.waitForStatus { $0.wallpaper?.renderer?.web?.clickEvents == 1 }
        #expect(met, "the next click is whole")

        reply = try await agent.request(["stop"]).reply
        #expect(reply.state.clicks?.monitoring == false && reply.state.clicks?.pointer == false)
        await agent.quit()
    }

    /// A scene host that was ended while nobody could see the wallpaper: the mouse button and
    /// the pointer are watched again from the moment the wallpaper has to be seen, and a click
    /// arrives once the new host draws.
    @Test func afterASceneHostWasEndedAndStartedAgainClicksArrive() async throws {
        let agent = try agent(["DRIFTGLASS_SCENE_IDLE_SECONDS": "0.5", "DRIFTGLASS_TEST_SCENEHOST_ARGS": "--fault slow-load=700"])
        try await agent.start(["--no-restore"])
        // 1.1.0: a covered wallpaper plays on by default (whenCovered run); this test is about one
        // that the cover holds.
        #expect(try await agent.request(["set-rules", "whenCovered=pause"]).reply.ok)
        let item = try TestWallpapers.patternScene(in: agent.runtime)
        let set = try await agent.request(["set", item.path])
        #expect(set.reply.ok, "\(set.reply.error ?? "")")
        let display = try #require(set.display)
        let x = Double(display.pointWidth) * 0.25, y = Double(display.pointHeight) * 0.75
        try agent.hook("occlusion", ["covered": true])
        var (met, answer) = try await agent.waitForStatus(timeout: 10) { ($0.scene?.hostPid ?? 1) == 0 }
        #expect(met, "the host ended while nobody could see it")
        #expect(answer.reply.state.clicks?.monitoring == false && answer.reply.state.clicks?.pointer == false)
        // Seen again: the host needs 0.7 s; the button and the pointer are watched at once.
        let uncovered = try agent.send(["request": "test-hook", "hook": "occlusion", "covered": false])
        #expect(uncovered.state.clicks?.monitoring == true && uncovered.state.clicks?.pointer == true,
                "\(String(describing: uncovered.state.clicks)) with the host \(uncovered.state.displays.first?.wallpaper?.renderer?.scene?.host ?? "?")")
        // A press that comes before the host draws is on the desktop, and the wallpaper cannot take it yet.
        let early = try click(agent, x: x, y: y)
        if early.state.displays.first?.wallpaper?.renderer?.scene?.host != "running" {
            #expect(try clicks(early).lastIgnored == "not-ready" && clicks(early).forwarded == 0, "\(String(describing: early.state.clicks))")
        }
        (met, answer) = try await agent.waitForStatus { $0.scene?.host == "running" && ($0.scene?.frames ?? 0) > 3 }
        #expect(met)
        let before = answer.scene?.clickEvents ?? 0
        try click(agent, x: x, y: y)
        (met, answer) = try await agent.waitForStatus { $0.scene?.clickEvents == before + 1 }
        #expect(met, "\(String(describing: answer.scene?.clickEvents))")
        #expect(answer.reply.state.clicks?.monitoring == true && answer.reply.state.clicks?.pointer == true)
        await agent.quit()
    }

    // MARK: Review of the finishing round

    /// The reviewer's scenario: a press on the page, then the page's own web content process is
    /// killed (as the system does under memory pressure), then the release and one more whole
    /// click. A page that is gone is not watched for clicks and is credited with none, from the
    /// moment its process ends and not only when the watchdog has made it again.
    @Test func aPageWhoseProcessEndedLosesTheMonitorAndIsCreditedWithNoClick() async throws {
        let agent = try agent()
        try await agent.start(["--no-restore"])
        let set = try await agent.request(["set", Self.clickProbe.path])
        #expect(set.reply.ok, "\(set.reply.error ?? "")")
        var (met, answer) = try await agent.waitForStatus {
            $0.reply.state.clicks?.monitoring == true && ($0.wallpaper?.renderer?.web?.contentProcess ?? 0) > 0
        }
        #expect(met, "the page plays and its process is known")
        let display = try #require(answer.display)
        let x = (Double(display.pointWidth) * 0.6).rounded(), y = (Double(display.pointHeight) * 0.6).rounded()
        let page = try #require(answer.wallpaper?.renderer?.web?.contentProcess)
        let before = try clicks(answer.reply)

        let pressed = try click(agent, x: x, y: y, phase: "down")
        #expect(try clicks(pressed).forwarded == before.forwarded + 1)
        #expect(kill(page, SIGKILL) == 0)
        (met, answer) = try await agent.waitForStatus { $0.wallpaper?.renderer?.health == "failed" }
        #expect(met, "the status says the page's process ended: \(answer.wallpaper?.renderer?.failure ?? "?")")
        (met, answer) = try await agent.waitForStatus(timeout: 5) {
            $0.reply.state.clicks?.monitoring == false && $0.reply.state.clicks?.pointer == false
        }
        #expect(met, "a page that is gone is not watched: \(String(describing: answer.reply.state.clicks))")
        #expect(answer.display?.playing == false)
        #expect(agent.log.contains("clicks: no longer watching the mouse button"))
        #expect(agent.log.contains("ended without a release for the wallpaper"), "the press ended with the page")

        // The release, and one more whole click handed in all the same: nothing is forwarded.
        try click(agent, x: x, y: y, phase: "up")
        let reply = try click(agent, x: x, y: y)
        let counts = try clicks(reply)
        #expect(counts.forwarded == before.forwarded + 1 && counts.lastIgnored == "no-wallpaper", "\(counts)")
        // The page is being made again by now: while that is under way the status has no figures
        // of a page at all, which is "no click" as well (seen once under load on 2026-12-02).
        #expect((reply.state.displays.first?.wallpaper?.renderer?.web?.clickEvents ?? 0) == 0, "no click for a page that does not exist")
        #expect(!agent.log.contains("click: release at"), "no release was reported as forwarded")
        await agent.quit()
    }

    /// While a fade is being prepared the outgoing wallpaper plays on and no command of the
    /// pause policy reaches it. The owner's pause in that time still takes the monitor and the
    /// pointer away at once, and a press handed in is not forwarded.
    @Test func aPauseWhileAFadeIsBeingPreparedTakesTheMonitorAway() async throws {
        let agent = try agent(["DRIFTGLASS_TEST_SCENEHOST_ARGS": "--fault slow-load=3000"])
        try await agent.start(["--no-restore"])
        let scene = try TestWallpapers.patternScene(in: agent.runtime, name: "slow")
        let playlist: [String: Any] = ["name": "F", "transition": "fade", "transitionSeconds": 0.5,
                                       "items": [["key": "page", "path": Self.clickProbe.path], ["key": "slow", "path": scene.path]]]
        let reply = try agent.send(["request": "set-playlist", "playlist": playlist])
        #expect(reply.ok, "\(reply.error ?? "")")
        var (met, answer) = try await agent.waitForStatus { $0.wallpaper?.kind == "web" && $0.reply.state.clicks?.monitoring == true }
        #expect(met)
        let display = try #require(answer.display)
        let x = (Double(display.pointWidth) * 0.6).rounded(), y = (Double(display.pointHeight) * 0.6).rounded()
        let before = try clicks(answer.reply)

        // The scene needs three seconds to load: the page shows and plays meanwhile.
        let step = Task { try await agent.request(["next"]) }
        try await Task.sleep(nanoseconds: 600_000_000)
        let paused = try await agent.request(["pause"]).reply
        #expect(paused.state.displays.first?.wallpaper?.kind == "web", "the fade is still being prepared")
        #expect(paused.state.displays.first?.pauseReasons == ["user"])
        #expect(paused.state.clicks?.monitoring == false && paused.state.clicks?.pointer == false,
                "paused by the owner: \(String(describing: paused.state.clicks))")
        let held = try click(agent, x: x, y: y)
        #expect(try clicks(held).forwarded == before.forwarded && clicks(held).lastIgnored == "no-wallpaper", "\(String(describing: held.state.clicks))")
        #expect(held.state.displays.first?.wallpaper?.renderer?.web?.clickEvents == 0)

        let stepped = try await step.value
        #expect(stepped.reply.ok, "\(stepped.reply.error ?? "")")
        // The scene is held by the same pause; with his resume it plays and is watched again.
        #expect(try await agent.status().reply.state.clicks?.monitoring == false)
        _ = try await agent.request(["resume"])
        (met, answer) = try await agent.waitForStatus { $0.wallpaper?.kind == "scene" && $0.reply.state.clicks?.monitoring == true }
        #expect(met, "\(String(describing: answer.reply.state.clicks))")
        await agent.quit()
    }

    // MARK: Two scene hosts

    /// Samples the scene hosts of the agent until `finish`, keeping the most seen at once.
    final class HostWatch: @unchecked Sendable {
        private let lock = NSLock()
        private var most = 0
        private var samples = 0
        private var done = false
        private var task: Task<Void, Never>?

        init(pid: Int32) {
            task = Task { [self] in
                while !lock.withLock({ done }) {
                    let count = await TestAgent.children(of: pid, matching: "scenehost-test").count
                    lock.withLock {
                        most = max(most, count)
                        samples += 1
                    }
                    try? await Task.sleep(nanoseconds: 10_000_000)
                }
            }
        }

        func finish() async -> (most: Int, samples: Int) {
            lock.withLock { done = true }
            await task?.value
            return lock.withLock { (most, samples) }
        }
    }

    /// The contract: "A fade that begins while the outgoing scene's host is loading its scene
    /// again inside itself (after a property change or a resize) must not start a second host
    /// next to it". Every load of the test host takes two seconds here; a property that only a
    /// load can show starts one inside the running host, and half a second later the playlist
    /// fades to its next scene.
    @Test func aFadeThatBeginsWhileTheOldHostLoadsItsSceneAgainStartsNoSecondHost() async throws {
        let agent = try agent(["DRIFTGLASS_TEST_SCENEHOST_ARGS": "--fault slow-load=2000"])
        try await agent.start(["--no-restore"])
        let first = try TestWallpapers.patternScene(in: agent.runtime, name: "l0")
        let second = try TestWallpapers.patternScene(in: agent.runtime, name: "l1")
        let playlist: [String: Any] = ["name": "L", "transition": "fade", "transitionSeconds": 0.5,
                                       "items": [["key": "l0", "path": first.path], ["key": "l1", "path": second.path, "properties": ["topleft": "0 0 1"]]]]
        let reply = try agent.send(["request": "set-playlist", "playlist": playlist])
        #expect(reply.ok, "\(reply.error ?? "")")
        var (met, answer) = try await agent.waitForStatus { ($0.scene?.frames ?? 0) > 5 }
        #expect(met)
        let oldHost = try #require(answer.scene?.hostPid)

        let watch = HostWatch(pid: agent.pid)
        // "bottomright" is read by the test host only while it loads: the scene is loaded again
        // inside the same host, which takes two seconds.
        let change = Task { try await agent.request(["set-properties", "bottomright=0 1 0"]) }
        try await Task.sleep(nanoseconds: 500_000_000)
        let during = try await agent.status()
        #expect(during.scene?.hostPid == oldHost && during.display?.playlist?.key == "l0")
        let started = Date()
        let step = try await agent.request(["next"])
        let seconds = Date().timeIntervalSince(started)
        #expect(step.reply.ok && step.display?.playlist?.key == "l1", "\(step.reply.error ?? "")")
        (met, answer) = try await agent.waitForStatus { ($0.scene?.frames ?? 0) > 3 && $0.display?.playlist?.key == "l1" }
        #expect(met)
        try await Task.sleep(nanoseconds: 1_000_000_000)
        let seen = await watch.finish()
        print("MEASURE fade during a load inside the old host: at most \(seen.most) scene host(s) in \(seen.samples) samples; next answered after \(String(format: "%.2f", seconds)) s")
        #expect(seen.most == 1, "two scene hosts at once (\(seen.samples) samples)")
        #expect(seen.samples > 50, "the hosts were sampled all through the change: \(seen.samples)")
        #expect(answer.scene?.hostPid != oldHost && TestAgent.processIsGone(oldHost), "the old host is gone")
        #expect(agent.log.contains("is being loaded again inside its host"), "the transition waited for the load")
        // The load was waited for, not cut off. The request that started it is answered for the
        // wallpaper it was meant for, which the fade has replaced meanwhile.
        let changed = try await change.value
        #expect(changed.reply.ok || changed.reply.error?.contains("the wallpaper was replaced while its properties were being changed") == true,
                "\(changed.reply.error ?? "")")
        #expect(!agent.log.contains("loading the scene again failed") && !agent.log.contains("did not finish within"))
        await agent.quit()
    }

    /// The same with a new size (a rule that changes the frames' size makes the host load the
    /// scene again inside itself too).
    @Test func aFadeThatBeginsWhileTheOldHostResizesStartsNoSecondHost() async throws {
        let agent = try agent(["DRIFTGLASS_TEST_SCENEHOST_ARGS": "--takes none --fault slow-load=2000"])
        try await agent.start(["--no-restore"])
        let first = try TestWallpapers.patternScene(in: agent.runtime, name: "z0")
        let second = try TestWallpapers.patternScene(in: agent.runtime, name: "z1")
        let playlist: [String: Any] = ["name": "Z", "transition": "fade", "transitionSeconds": 0.5,
                                       "items": [["key": "z0", "path": first.path], ["key": "z1", "path": second.path]]]
        let reply = try agent.send(["request": "set-playlist", "playlist": playlist])
        #expect(reply.ok, "\(reply.error ?? "")")
        var (met, answer) = try await agent.waitForStatus { ($0.scene?.frames ?? 0) > 5 }
        #expect(met)
        let oldHost = try #require(answer.scene?.hostPid)
        let watch = HostWatch(pid: agent.pid)
        // Half the pixels: a host that takes no `scale` is asked for smaller frames, a resize.
        let rules = try await agent.request(["set-rules", "sceneScale=0.5"])
        #expect(rules.reply.ok)
        try await Task.sleep(nanoseconds: 400_000_000)
        #expect(agent.log.contains("scene host: resizing to"))
        let step = try await agent.request(["next"])
        #expect(step.reply.ok && step.display?.playlist?.key == "z1", "\(step.reply.error ?? "")")
        (met, answer) = try await agent.waitForStatus { ($0.scene?.frames ?? 0) > 3 && $0.display?.playlist?.key == "z1" }
        #expect(met)
        try await Task.sleep(nanoseconds: 1_000_000_000)
        let seen = await watch.finish()
        #expect(seen.most == 1, "two scene hosts at once (\(seen.samples) samples)")
        #expect(answer.scene?.hostPid != oldHost && TestAgent.processIsGone(oldHost))
        await agent.quit()
    }
}
