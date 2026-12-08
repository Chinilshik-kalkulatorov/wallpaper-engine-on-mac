import AppKit
import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import AgentCore

private let ffmpegForLayouts = RemuxCache.locateFFmpeg(environment: [:])

/// The displays of increment 7 through the agent and its socket, on this Mac with one display:
/// the test hook `DRIFTGLASS_TEST_SPLIT_DISPLAY` makes the real display two, three or four
/// displays side by side, each with its own hidden window, and `test-displays` plays a display
/// appearing and going away. Scenes are drawn by the engine-less test host (its pattern: the four
/// quarters red, green, blue and white), videos are a generated clip of the same four colours, so
/// that a picture of each display's window says which part of the wallpaper it shows. Every agent
/// is a test agent (`DRIFTGLASS_TEST_HIDDEN_WINDOW=1`): nothing of it can be seen.
@Suite("Layouts through the agent", .serialized, .showsWindows)
struct LayoutEndToEndTests {
    func layoutAgent(split: Int, _ extra: [String: String] = [:]) throws -> TestAgent {
        let agent = try TestAgent(environment: ["DRIFTGLASS_SCENEHOST_MIRAGE": TestBinaries.testHost.path, "DRIFTGLASS_SCENE_ENGINE": "mirage",
                                                "DRIFTGLASS_TEST_HOOKS": "1", "DRIFTGLASS_TEST_POWER": "ac",
                                                SplitDisplays.variable: String(split)].merging(extra) { $1 })
        agent.setEnvironment("DRIFTGLASS_ASSETS", try agent.makeAssets().path)
        return agent
    }

    @discardableResult
    func setLayout(_ agent: TestAgent, _ layout: String) throws -> ControlReply {
        let reply = try agent.send(["request": "set-layout", "layout": layout])
        #expect(reply.ok, "set-layout \(layout): \(reply.error ?? "")")
        #expect(reply.state.layout == layout)
        return reply
    }

    @discardableResult
    func testDisplays(_ agent: TestAgent, _ count: Int) throws -> ControlReply {
        let reply = try agent.send(["request": "test-displays", "count": count])
        #expect(reply.ok, "test-displays \(count): \(reply.error ?? "")")
        return reply
    }

    /// The scene hosts of the agent that run now.
    func hosts(_ agent: TestAgent, _ name: String = "scenehost-test") async -> [Int32] {
        await TestAgent.children(of: agent.pid, matching: name)
    }

    /// Waits until exactly `count` hosts run (one that was asked to end takes a moment).
    func waitForHosts(_ agent: TestAgent, _ count: Int, _ name: String = "scenehost-test", timeout: TimeInterval = 8) async -> [Int32] {
        let deadline = Date().addingTimeInterval(timeout)
        var found = await hosts(agent, name)
        while found.count != count, Date() < deadline {
            try? await Task.sleep(nanoseconds: 100_000_000)
            found = await hosts(agent, name)
        }
        return found
    }

    /// The windows of the displays that are shown (ordered in), as the agent reports them. The
    /// window server cannot say: a window below the desktop picture is "on screen" only on the
    /// desktop's Space, and the owner usually works in a full-screen one.
    func shownWindows(_ agent: TestAgent) async throws -> [Int] {
        try await agent.status().reply.state.displays.filter(\.windowVisible).compactMap(\.windowNumber).sorted()
    }

    /// Every window of the agent the window server knows at the hidden level, shown or not.
    func allWindows(_ agent: TestAgent) -> [Int] {
        let level = Int(CGWindowLevelForKey(.desktopWindow)) - 2
        let list = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []
        return list.filter {
            ($0[kCGWindowOwnerPID as String] as? Int) == Int(agent.pid) && ($0[kCGWindowLayer as String] as? Int) == level
        }.compactMap { $0[kCGWindowNumber as String] as? Int }.sorted()
    }

    enum Colour: String {
        case red, green, blue, white, black, orange, other
    }

    /// A capture goes through the display's colour matching: pure colours come back nearly pure.
    static func colour(_ value: RGB) -> Colour {
        let (r, g, b) = (value.red, value.green, value.blue)
        if r > 190, g > 190, b > 190 { return .white }
        if r > 190, g > 80, g < 180, b < 80 { return .orange }
        if r > 190, g < 80, b < 80 { return .red }
        if g > 190, r < 80, b < 110 { return .green }
        if b > 190, r < 80, g < 80 { return .blue }
        if r < 40, g < 40, b < 40 { return .black }
        return .other
    }

    /// What the pattern has at a place of the whole picture (0...1 from the top left).
    static func pattern(_ x: Double, _ y: Double, topLeft: Colour = .red) -> Colour {
        y < 0.5 ? (x < 0.5 ? topLeft : .green) : (x < 0.5 ? .blue : .white)
    }

    /// Checks that the window of the display `index` of `count` shows its part of the pattern: the
    /// part `index / count` to `(index + 1) / count` of the box when `spanned`, all of it
    /// otherwise. Points that lie near the middle of the box (the edge of two quarters) are left
    /// out. Returns false when there is no Screen Recording permission.
    @discardableResult
    func checkPart(_ window: Int, index: Int, of count: Int, spanned: Bool, topLeft: Colour = .red, label: String,
                   keep: String? = nil) async throws -> Bool {
        guard WindowCapture.permitted else { return false }
        // A window that has just been shown was once caught by ScreenCaptureKit with a stale
        // picture (2026-11-29, once in five runs; the next capture was right): a picture that is
        // wrong is taken once more half a second later, and only the second one counts. Both
        // are kept, and a note says so.
        var mismatches: [String] = []
        for attempt in 0..<2 {
            let image = try await Self.image(window)
            if let keep { WindowCapture.keep(image, as: keep + (attempt == 0 ? "" : "-again")) }
            let pixels = try #require(ImagePixels(image))
            mismatches = []
            for y in [0.25, 0.75] {
                for x in [0.1, 0.3, 0.45, 0.55, 0.7, 0.9] {
                    let boxX = spanned ? (Double(index) + x) / Double(count) : x
                    guard abs(boxX - 0.5) > 0.04 else { continue }
                    let wanted = Self.pattern(boxX, y, topLeft: topLeft)
                    // The test host's black bar (8 pixels wide, moving) may lie on one of three
                    // places next to each other, never on all of them.
                    let seen = [x, x - 0.02, x + 0.02].map { Self.colour(pixels.mean($0, y, radius: 2)) }.first { $0 == wanted }
                        ?? Self.colour(pixels.mean(x, y, radius: 2))
                    if seen != wanted {
                        mismatches.append("at \(x),\(y) = box \(String(format: "%.3f", boxX)): \(pixels.mean(x, y, radius: 2)) is \(seen.rawValue), wanted \(wanted.rawValue)")
                    }
                }
            }
            if mismatches.isEmpty { break }
            if attempt == 0 {
                print("NOTE \(label): window \(window) (display \(index + 1) of \(count)): the first capture was not right (\(mismatches.count) place(s), "
                    + "\(mismatches.first ?? "")); it is taken again")
                try await Task.sleep(nanoseconds: 500_000_000)
            }
        }
        for mismatch in mismatches {
            Issue.record("\(label): window \(window) (display \(index + 1) of \(count)) \(mismatch)")
        }
        return true
    }

    /// A capture of one window in the window's own shape (ScreenCaptureKit fits a window of
    /// another shape into the picture and leaves the rest black), 240 pixels wide.
    static func image(_ window: Int, width: Int = 240) async throws -> CGImage {
        let list = CGWindowListCopyWindowInfo([.optionIncludingWindow], CGWindowID(window)) as? [[String: Any]] ?? []
        let bounds = (list.first?[kCGWindowBounds as String] as? [String: Any]) ?? [:]
        let w = (bounds["Width"] as? NSNumber)?.doubleValue ?? 490, h = (bounds["Height"] as? NSNumber)?.doubleValue ?? 956
        return try await WindowCapture.image(windowID: UInt32(window), width: width, height: max(1, Int((Double(width) * h / max(w, 1)).rounded())))
    }

    /// The windows of the displays, in the order of the displays (left to right).
    func windows(_ answer: TestAgent.Answer) -> [Int] { windows(answer.reply) }

    func windows(_ reply: ControlReply) -> [Int] {
        reply.state.displays.sorted { ($0.frame?.x ?? 0) < ($1.frame?.x ?? 0) }.compactMap(\.windowNumber)
    }

    // MARK: The displays and all three layouts

    /// Deliverables 1, 2 and 4: the display fields, and `separate`, `clone` and `span` with a
    /// scene on three displays, with pictures of every window.
    @Test func threeDisplaysInAllThreeLayoutsWithAScene() async throws {
        let agent = try layoutAgent(split: 3)
        try await agent.start(["--no-restore"])
        var answer = try await agent.status()
        let state = answer.reply.state
        #expect(state.capabilities?.contains("layout") == true && state.layout == "separate" && state.testSplitDisplays == 3)
        #expect(state.span == nil)
        let displays = state.displays
        #expect(displays.count == 3, "\(displays.map(\.id))")
        #expect(displays.map(\.uuid) == ["test-split-1", "test-split-2", "test-split-3"])
        #expect(displays.map(\.name) == ["Тестовый дисплей 1", "Тестовый дисплей 2", "Тестовый дисплей 3"])
        #expect(displays.map(\.main) == [true, false, false] && displays.allSatisfy { $0.builtin != nil && $0.spanPart == nil })
        let frames = displays.compactMap(\.frame)
        #expect(frames.count == 3 && frames[0].x == 0 && frames[0].maxX == frames[1].x && frames[1].maxX == frames[2].x)
        let screen = try #require(NSScreen.screens.first)
        #expect(frames.last?.maxX == screen.frame.maxX && frames.allSatisfy { $0.height == screen.frame.height })
        let pixels = displays.compactMap(\.pixels)
        #expect(pixels.count == 3 && Set(pixels.map(\.height)).count == 1 && Double(pixels.map(\.width).reduce(0, +)) > screen.frame.width,
                "the parts share the panel's pixels: \(pixels)")
        #expect(Set(displays.compactMap(\.windowNumber)).count == 3, "each display its own window")
        print("MEASURE layouts: the split displays \(displays.map { "\($0.id) \($0.frame.map { "\(Int($0.width))x\(Int($0.height)) at \(Int($0.x))" } ?? "?") \($0.pixels.map { "\($0.width)x\($0.height) px" } ?? "?")" }.joined(separator: "; "))")

        // separate: a scene on the first display only.
        let first = try TestWallpapers.patternScene(in: agent.runtime, name: "first")
        let ids = displays.map(\.id)
        var set = try await agent.request(["set", first.path, "--display", String(ids[0])])
        #expect(set.reply.ok, "\(set.reply.error ?? "")")
        answer = try await agent.status()
        #expect(answer.reply.state.displays.map { $0.wallpaper != nil } == [true, false, false])
        #expect(await hosts(agent).count == 1)
        try await checkPart(try #require(answer.reply.state.displays[0].windowNumber), index: 0, of: 3, spanned: false, label: "separate")

        // clone: every display draws its own copy.
        var reply = try setLayout(agent, "clone")
        #expect(reply.state.displays.allSatisfy { $0.wallpaper?.source == first.path }, "\(reply.state.displays.map { $0.wallpaper?.source ?? "none" })")
        #expect(await waitForHosts(agent, 3).count == 3, "one host per display in clone")
        let cloneWindows = windows(try await agent.status())
        for (index, window) in cloneWindows.enumerated() {
            try await checkPart(window, index: index, of: 3, spanned: false, label: "clone")
        }
        // A `set` for one display is a set for every display.
        let second = try TestWallpapers.patternScene(in: agent.runtime, name: "second")
        set = try await agent.request(["set", second.path, "--display", String(ids[2]), "--property", "topleft=0 1 0"])
        #expect(set.reply.ok, "\(set.reply.error ?? "")")
        #expect(set.reply.state.displays.allSatisfy { $0.wallpaper?.source == second.path }, "\(set.reply.state.displays.map { $0.wallpaper?.source ?? "none" })")
        for (index, window) in windows(set).enumerated() {
            try await checkPart(window, index: index, of: 3, spanned: false, topLeft: .green, label: "clone after a set for display 3")
        }
        // An unknown display is still refused.
        let unknown = try agent.send(["request": "set", "path": second.path, "display": 99])
        #expect(!unknown.ok && unknown.code == "no-display", "\(unknown.error ?? "")")

        // span: one host at the size of the box, each window its part.
        reply = try setLayout(agent, "span")
        let span = try #require(reply.state.span)
        #expect(span.frame.width == screen.frame.width && span.frame.height == screen.frame.height && !span.scaled)
        #expect(span.displays == ids)
        #expect(reply.state.displays.allSatisfy { $0.wallpaper?.source == second.path && $0.spanPart != nil })
        #expect(reply.state.displays.map { $0.spanPart?.x ?? -1 } == frames.map(\.x))
        let scene = try #require(reply.state.displays.first?.wallpaper?.renderer?.scene)
        #expect(scene.width == span.pixels.width && scene.height == span.pixels.height, "the host draws the box: \(scene.width)x\(scene.height) for \(span.pixels)")
        print("MEASURE layouts: span of 3 split displays drawn by one host at \(scene.width)x\(scene.height) px")
        #expect(await waitForHosts(agent, 1).count == 1, "one host for the span")
        let spanWindows = windows(reply)
        #expect(Set(spanWindows).count == 3 && Set(spanWindows).isDisjoint(with: cloneWindows), "\(spanWindows) after \(cloneWindows)")
        try await Task.sleep(nanoseconds: 300_000_000)
        let shown = try await shownWindows(agent)
        #expect(shown == spanWindows.sorted(), "only the span's windows are shown: \(shown)")
        for (index, window) in spanWindows.enumerated() {
            try await checkPart(window, index: index, of: 3, spanned: true, topLeft: .green, label: "span", keep: "span-scene-\(index + 1)-of-3")
        }
        // pause and resume name a display and reach the span.
        reply = try agent.send(["request": "pause", "display": ids[1]])
        #expect(reply.ok && reply.state.displays.allSatisfy { $0.pauseReasons == ["user"] }, "\(reply.state.displays.map(\.pauseReasons))")
        reply = try agent.send(["request": "resume", "display": ids[2]])
        #expect(reply.ok && reply.state.displays.allSatisfy { $0.pauseReasons.isEmpty })

        // separate again: each display's own (the first display had its own scene, the others nothing).
        reply = try setLayout(agent, "separate")
        #expect(reply.state.span == nil)
        #expect(reply.state.displays.map { $0.wallpaper?.source } == [first.path, nil, nil], "\(reply.state.displays.map { $0.wallpaper?.source ?? "none" })")
        #expect(await waitForHosts(agent, 1).count == 1)
        try await Task.sleep(nanoseconds: 300_000_000)
        let shownAfter = try await shownWindows(agent)
        #expect(shownAfter.count == 1, "the displays without a wallpaper show nothing: \(shownAfter)")
        try await checkPart(try #require(reply.state.displays[0].windowNumber), index: 0, of: 3, spanned: false, label: "separate again")
        await agent.quit()
        #expect(await hosts(agent).isEmpty)
    }

    // MARK: Video

    /// A spanned video: one player, a layer per display, each window its part; in `separate` and
    /// `clone` each display its own player and the whole picture.
    @Test(.enabled(if: ffmpegForLayouts != nil, "needs ffmpeg to generate the test clip"))
    func aSpannedVideoShowsEachDisplayItsPart() async throws {
        let agent = try layoutAgent(split: 2)
        try await agent.start(["--no-restore"])
        let clip = try await Self.quarterClip(in: agent.runtime)
        var set = try await agent.request(["set", clip.path])
        #expect(set.reply.ok, "\(set.reply.error ?? "")")
        _ = try await agent.waitForStatus { $0.reply.state.displays.allSatisfy { ($0.wallpaper?.position ?? 0) > 0.3 } }
        for (index, window) in windows(set).enumerated() {
            try await checkPart(window, index: index, of: 2, spanned: false, label: "video, separate")
        }
        var reply = try setLayout(agent, "span")
        #expect(reply.state.displays.allSatisfy { $0.wallpaper?.kind == "video" && $0.wallpaper?.source == clip.path })
        let video = try #require(reply.state.displays.first?.wallpaper?.renderer?.video)
        // The picture covers the whole box (the clip has the box's shape).
        #expect(abs(video.pictureWidth - (reply.state.span?.frame.width ?? 0)) < 2, "\(video)")
        _ = try await agent.waitForStatus { ($0.wallpaper?.position ?? 0) > 0.3 }
        let spanWindows = windows(reply)
        #expect(spanWindows.count == 2)
        for (index, window) in spanWindows.enumerated() {
            try await checkPart(window, index: index, of: 2, spanned: true, label: "video, span", keep: "span-video-\(index + 1)-of-2")
        }
        // A mirror follows the options: flipped, the whole box is mirrored.
        reply = try agent.send(["request": "set-options", "options": ["flip": true]])
        #expect(reply.ok)
        if WindowCapture.permitted {
            let left = try #require(ImagePixels(try await Self.image(spanWindows[0])))
            let right = try #require(ImagePixels(try await Self.image(spanWindows[1])))
            #expect(Self.colour(left.mean(0.5, 0.25)) == .green && Self.colour(right.mean(0.5, 0.25)) == .red,
                    "mirrored across the box: \(left.mean(0.5, 0.25)) \(right.mean(0.5, 0.25))")
        }
        _ = try agent.send(["request": "set-options", "options": ["flip": false]])
        set = try await agent.request(["set-layout", "clone"])
        #expect(set.reply.ok)
        _ = try await agent.waitForStatus { $0.reply.state.displays.allSatisfy { ($0.wallpaper?.position ?? 0) > 0.3 } }
        for (index, window) in windows(set).enumerated() {
            try await checkPart(window, index: index, of: 2, spanned: false, label: "video, clone")
        }
        await agent.quit()
    }

    /// 640x416 (the shape of the display), 6 s, the four quarters red, green, blue and white.
    static func quarterClip(in folder: URL) async throws -> URL {
        let clip = folder.appendingPathComponent("quarters.mp4")
        let made = await TestAgent.run(try #require(ffmpegForLayouts), [
            "-nostdin", "-hide_banner", "-loglevel", "error", "-y",
            "-f", "lavfi", "-i", "color=c=red:s=320x208:r=30:d=6", "-f", "lavfi", "-i", "color=c=lime:s=320x208:r=30:d=6",
            "-f", "lavfi", "-i", "color=c=blue:s=320x208:r=30:d=6", "-f", "lavfi", "-i", "color=c=white:s=320x208:r=30:d=6",
            "-filter_complex", "[0:v][1:v]hstack[top];[2:v][3:v]hstack[bottom];[top][bottom]vstack[v]", "-map", "[v]",
            "-c:v", "libx264", "-pix_fmt", "yuv420p", "-g", "15", clip.path,
        ], timeout: 120)
        try #require(made.status == 0, "ffmpeg could not generate the clip: \(made.error)")
        return clip
    }

    // MARK: Pointer and clicks

    /// The pointer and a click on the third display of a span land where they are in the box: the
    /// test host leaves an orange square where a click went down.
    @Test func thePointerAndClicksOfASpanAreMappedIntoTheBox() async throws {
        let agent = try layoutAgent(split: 3)
        try await agent.start(["--no-restore"])
        let scene = try TestWallpapers.patternScene(in: agent.runtime)
        #expect(try await agent.request(["set", scene.path]).reply.ok)
        let reply = try setLayout(agent, "span")
        let ids = reply.state.displays.map(\.id)
        let third = try #require(reply.state.displays.last?.frame)
        // The middle of the upper half of the third display.
        try agent.hook("click", ["display": ids[2], "x": third.width / 2, "y": third.height / 4, "desktop": true])
        let (clicked, answer) = try await agent.waitForStatus { ($0.scene?.clickEvents ?? 0) >= 1 }
        #expect(clicked, "the click reached the host: \(String(describing: answer.scene?.clickEvents))")
        #expect(answer.reply.state.clicks?.forwarded == 1)
        if WindowCapture.permitted {
            let frames = answer.scene?.frames ?? 0
            _ = try await agent.waitForStatus { ($0.scene?.frames ?? 0) > frames + 3 }
            let spanWindows = windows(answer)
            let image = try await Self.image(spanWindows[2])
            WindowCapture.keep(image, as: "span-click-display-3")
            let pixels = try #require(ImagePixels(image))
            // The square is 96 pixels of 2559 wide: about a fifth of the third window; its centre
            // is under the place of the click, beside the pointer's own small square.
            #expect(Self.colour(pixels.mean(0.5, 0.265, radius: 1)) == .orange, "the mark of the click: \(pixels.mean(0.5, 0.265, radius: 1))")
            let other = try #require(ImagePixels(try await Self.image(spanWindows[1])))
            #expect(Self.colour(other.mean(0.5, 0.265, radius: 1)) != .orange, "nothing at that place of the second display")
            #expect(Self.colour(pixels.mean(0.15, 0.25, radius: 2)) == .green, "the rest of the third display shows its part")
        }
        // A click on the second display is mapped into the box too.
        try agent.hook("click", ["display": ids[1], "x": 50, "y": 700, "desktop": true])
        let (second, _) = try await agent.waitForStatus { ($0.scene?.clickEvents ?? 0) >= 2 }
        #expect(second)
        await agent.quit()
    }

    // MARK: Hot-plug

    /// Deliverable 3: a display appears and goes away in every layout; changes in quick
    /// succession are acted on once; nothing is left running.
    @Test func aDisplayAppearsAndGoesAwayInEveryLayout() async throws {
        let agent = try layoutAgent(split: 2)
        try await agent.start()
        let scene = try TestWallpapers.patternScene(in: agent.runtime)
        #expect(try await agent.request(["set", scene.path]).reply.ok)
        #expect(await waitForHosts(agent, 2).count == 2)
        var changes = try await agent.status().reply.state.displayChanges ?? -1

        for layout in ["separate", "clone", "span"] {
            if layout != "separate" { try setLayout(agent, layout) }
            let hostsWith2 = layout == "span" ? 1 : 2, hostsWith3 = layout == "span" ? 1 : 3
            #expect(await waitForHosts(agent, hostsWith2).count == hostsWith2, "\(layout), two displays")

            // A display appears: it gets what its layout gives it.
            var reply = try testDisplays(agent, 3)
            #expect(reply.state.displays.count == 3 && reply.state.testSplitDisplays == 3)
            #expect((reply.state.displayChanges ?? 0) == changes + 1, "one change acted on")
            changes = reply.state.displayChanges ?? changes
            var (met, answer) = try await agent.waitForStatus {
                $0.reply.state.displays.count == 3 && $0.reply.state.displays.allSatisfy { $0.wallpaper?.source == scene.path && $0.playing }
            }
            #expect(met, "\(layout): the new display shows the wallpaper: \(answer.reply.state.displays.map { $0.wallpaper?.source ?? "none" })")
            #expect(await waitForHosts(agent, hostsWith3).count == hostsWith3, "\(layout), three displays")
            try await Task.sleep(nanoseconds: 300_000_000)
            let three = try await shownWindows(agent)
            #expect(three.count == 3, "\(layout): three windows shown: \(three)")
            for (index, window) in windows(answer).enumerated() {
                try await checkPart(window, index: index, of: 3, spanned: layout == "span", label: "\(layout) after a display appeared")
            }
            if layout == "span" {
                #expect(answer.reply.state.span?.displays.count == 3)
                // Down to a single display and up again.
                reply = try testDisplays(agent, 1)
                (met, answer) = try await agent.waitForStatus { $0.reply.state.displays.count == 1 && $0.reply.state.displays.first?.playing == true }
                #expect(met && answer.reply.state.span?.displays.count == 1)
                #expect(await waitForHosts(agent, 1).count == 1)
                try await checkPart(try #require(answer.display?.windowNumber), index: 0, of: 1, spanned: true, label: "span of one display")
                reply = try testDisplays(agent, 3)
                (met, answer) = try await agent.waitForStatus { $0.reply.state.displays.count == 3 && $0.reply.state.displays.allSatisfy(\.playing) }
                #expect(met)
                changes = answer.reply.state.displayChanges ?? changes
            }

            // It goes away again: its window and its host go with it.
            reply = try testDisplays(agent, 2)
            #expect(reply.state.displays.count == 2)
            changes = reply.state.displayChanges ?? changes
            (met, answer) = try await agent.waitForStatus { $0.reply.state.displays.count == 2 && $0.reply.state.displays.allSatisfy(\.playing) }
            #expect(met, "\(layout): two displays play again")
            #expect(await waitForHosts(agent, hostsWith2).count == hostsWith2, "\(layout): the host of the display that went is gone")
            try await Task.sleep(nanoseconds: 300_000_000)
            let two = try await shownWindows(agent)
            #expect(two.count == 2, "\(layout): two windows shown: \(two)")
            #expect(allWindows(agent).count == 2, "\(layout): the windows of the display that went are closed: \(allWindows(agent))")
            #expect(agent.isRunning)
        }

        // Several changes in quick succession: acted on once, every request answered.
        let before = try await agent.status().reply.state.displayChanges ?? 0
        let started = Date()
        let replies = await withTaskGroup(of: Bool.self) { group -> [Bool] in
            for _ in 0..<3 {
                group.addTask {
                    (try? agent.send(["request": "test-displays", "count": 3]).ok) ?? false
                }
            }
            var all: [Bool] = []
            for await ok in group { all.append(ok) }
            return all
        }
        #expect(replies == [true, true, true])
        let after = try await agent.status().reply.state
        #expect(after.displayChanges == before + 1, "three requests within 0.5 s are one change: \(before) -> \(String(describing: after.displayChanges))")
        print("MEASURE layouts: three test-displays requests answered together after \(String(format: "%.2f", Date().timeIntervalSince(started))) s, one change acted on")
        #expect(agent.log.contains("displays: acting on 3 notification(s) after 0.5 s of quiet"), "\(agent.log.suffix(400))")
        await agent.quit()
        #expect(await hosts(agent).isEmpty)
        #expect(allWindows(agent).isEmpty)
    }

    // MARK: Saved

    /// The layout and its wallpaper are saved; after a restart the span comes back; `separate`
    /// gives every display its own again. With nothing on the main display, the first display that
    /// shows something gives the wallpaper of the span.
    @Test func theLayoutIsSavedAndComesBackAfterARestart() async throws {
        let agent = try layoutAgent(split: 3)
        try await agent.start()
        let scene = try TestWallpapers.patternScene(in: agent.runtime)
        let ids = try await agent.status().reply.state.displays.map(\.id)
        #expect(try await agent.request(["set", scene.path, "--display", String(ids[1])]).reply.ok)
        var reply = try setLayout(agent, "span")
        #expect(reply.state.displays.allSatisfy { $0.wallpaper?.source == scene.path }, "the second display's wallpaper spans")
        let saved = try String(contentsOf: agent.runtime.appendingPathComponent("agent-state.json"), encoding: .utf8)
        #expect(saved.contains("\"layout\" : \"span\"") && saved.contains("\"separate\""), "\(saved.prefix(600))")
        await agent.quit()

        try await agent.start()
        let (met, answer) = try await agent.waitForStatus { $0.reply.state.displays.count == 3 && $0.reply.state.displays.allSatisfy(\.playing) }
        #expect(met && answer.reply.state.layout == "span" && answer.reply.state.span != nil, "\(answer.reply.state.displays.map { $0.wallpaper?.source ?? "none" })")
        #expect(await waitForHosts(agent, 1).count == 1)
        for (index, window) in windows(answer).enumerated() {
            try await checkPart(window, index: index, of: 3, spanned: true, label: "span after a restart")
        }
        reply = try setLayout(agent, "separate")
        #expect(reply.state.displays.map { $0.wallpaper?.source } == [nil, scene.path, nil], "\(reply.state.displays.map { $0.wallpaper?.source ?? "none" })")
        // A layout the agent does not know is refused.
        let refused = try agent.send(["request": "set-layout", "layout": "mirror"])
        #expect(!refused.ok && refused.code == "bad-request")
        await agent.quit()
    }

    // MARK: Screensaver

    /// Deliverable 5: the screensaver of the first stage on three displays, with each source, in
    /// `separate` and in `span`.
    @Test func theScreensaverCoversEveryDisplay() async throws {
        let agent = try layoutAgent(split: 3, ["DRIFTGLASS_TEST_IDLE": "0", "DRIFTGLASS_TEST_MEDIA": "none"])
        try await agent.start(["--no-restore"])
        let own = try TestWallpapers.patternScene(in: agent.runtime, name: "own")
        let set = try await agent.request(["set", own.path])
        #expect(set.reply.ok)
        let ids = set.reply.state.displays.map(\.id)
        let ownWindows = windows(set)

        for layout in ["separate", "span"] {
            if layout == "span" { try setLayout(agent, layout) }
            let current = try await agent.status()
            let displayWindows = windows(current)
            // Each display's own window shows it.
            var reply = try agent.send(["request": "screensaver", "action": "start"])
            #expect(reply.ok && reply.state.screensaver?.shows == "current", "\(reply.error ?? "")")
            let raised = reply.state.screensaver?.windows ?? []
            #expect(raised.map(\.display) == ids && raised.compactMap(\.windowNumber) == displayWindows, "\(layout): \(raised)")
            #expect(raised.allSatisfy { $0.level == Int(CGWindowLevelForKey(.desktopWindow)) - 2 }, "a test agent stays below the desktop picture")
            reply = try agent.send(["request": "screensaver", "action": "stop"])
            #expect(reply.ok && reply.state.screensaver?.active == false)

            // An item: one session per display, each showing the whole item.
            let item = try TestWallpapers.patternScene(in: agent.runtime, name: "saver-\(layout)")
            reply = try agent.send(["request": "set-screensaver", "screensaver": ["source": ["path": item.path, "properties": ["topleft": "0 1 0"]]]])
            #expect(reply.ok)
            reply = try agent.send(["request": "screensaver", "action": "start"])
            #expect(reply.ok && reply.state.screensaver?.shows == "item", "\(reply.error ?? "")")
            let shown = reply.state.screensaver?.windows ?? []
            #expect(shown.map(\.display) == ids, "\(layout): \(shown)")
            #expect(Set(shown.compactMap(\.windowNumber)).isDisjoint(with: displayWindows + ownWindows), "windows of their own")
            #expect(reply.state.displays.allSatisfy { $0.pauseReasons.contains("screensaver") }, "\(reply.state.displays.map(\.pauseReasons))")
            #expect(await waitForHosts(agent, 3).count == 3, "\(layout): the item's three hosts, the own ones ended")
            for (index, window) in shown.compactMap(\.windowNumber).enumerated() {
                try await checkPart(window, index: index, of: 3, spanned: false, topLeft: .green, label: "\(layout): screensaver item",
                                    keep: "screensaver-\(layout)-\(index + 1)-of-3")
            }
            reply = try agent.send(["request": "screensaver", "action": "stop"])
            #expect(reply.ok)
            let (back, answer) = try await agent.waitForStatus { $0.reply.state.displays.allSatisfy { $0.playing && $0.pauseReasons.isEmpty } }
            #expect(back, "\(layout): the displays' own wallpapers play again: \(answer.reply.state.displays.map(\.pauseReasons))")
            #expect(await waitForHosts(agent, layout == "span" ? 1 : 3).count == (layout == "span" ? 1 : 3))
            _ = try agent.send(["request": "set-screensaver", "screensaver": ["source": "current"]])
        }
        await agent.quit()
    }

    // MARK: Web pages

    /// A web page is not stretched: each display shows the page at its own size, one page per
    /// display, and `renderer.notes` says so.
    @Test func aWebPageInSpanIsNotStretched() async throws {
        let agent = try layoutAgent(split: 2)
        try await agent.start(["--no-restore"])
        try setLayout(agent, "span")
        let set = try await agent.request(["set", TestWallpapers.webItem.path])
        #expect(set.reply.ok, "\(set.reply.error ?? "")")
        let notes = set.wallpaper?.renderer?.notes ?? []
        #expect(notes.contains { $0.contains("not stretched") }, "\(notes)")
        #expect(set.reply.state.displays.allSatisfy { $0.wallpaper?.kind == "web" })
        #expect(set.wallpaper?.renderer?.web?.loaded == true)
        await agent.quit()
    }

    // MARK: Larger than the maximum

    /// A box beyond the longest side is drawn smaller and scaled up (the test hook lowers the
    /// maximum from 7680 to 1024 pixels, so that it can be seen on this Mac).
    @Test func aBoxLargerThanTheMaximumIsDrawnSmallerAndScaled() async throws {
        let agent = try layoutAgent(split: 2, [SpanGeometry.maximumSideVariable: "1024"])
        try await agent.start(["--no-restore"])
        try setLayout(agent, "span")
        let scene = try TestWallpapers.patternScene(in: agent.runtime)
        let set = try await agent.request(["set", scene.path])
        #expect(set.reply.ok)
        let span = try #require(set.reply.state.span)
        #expect(span.scaled && span.pixels == PixelSize(width: 1024, height: 666), "\(span)")
        #expect(set.scene?.width == 1024 && set.scene?.height == 666, "\(set.scene?.width ?? 0)x\(set.scene?.height ?? 0)")
        for (index, window) in windows(set).enumerated() {
            try await checkPart(window, index: index, of: 2, spanned: true, label: "span drawn smaller")
        }
        await agent.quit()
    }

    // MARK: A real scene

    static let realLibrary = TestBinaries.repository.appendingPathComponent("content/real/library", isDirectory: true)
    static var realScene: URL? {
        let beach = realLibrary.appendingPathComponent("base/projects/defaultprojects/beach", isDirectory: true)
        return FileManager.default.fileExists(atPath: beach.appendingPathComponent("project.json").path) ? beach : nil
    }

    /// One real scene of `content/real/library` spanned across three displays by the `wm` host:
    /// one host at the box's size, a picture in every window, and the picture goes on across the
    /// edges of the windows. The pictures stay in `DRIFTGLASS_TEST_PICTURE_DIR` when it is set
    /// (a git-ignored folder; never a fixture).
    @Test(.enabled(if: realScene != nil && TestBinaries.wmAvailable, "needs content/real/library and Packages/SceneHostWM built"))
    func aRealSceneSpansThreeDisplays() async throws {
        let scene = try #require(Self.realScene)
        let agent = try TestAgent(environment: ["DRIFTGLASS_SCENEHOST_WM": TestBinaries.wmHost.path, "DRIFTGLASS_SCENE_ENGINE": "wm",
                                                "DRIFTGLASS_TEST_HOOKS": "1", "DRIFTGLASS_TEST_POWER": "ac", SplitDisplays.variable: "3",
                                                "DRIFTGLASS_ASSETS": Self.realLibrary.appendingPathComponent("base/assets").path])
        try await agent.start(["--no-restore"])
        try setLayout(agent, "span")
        let set = try await agent.request(["set", scene.path, "--engine", "wm"], timeout: 120)
        #expect(set.reply.ok, "\(set.reply.error ?? "")")
        let (checked, answer) = try await agent.waitForStatus(timeout: 30) { $0.scene?.picture == "ok" }
        #expect(checked, "the picture check: \(answer.scene?.picture ?? "?")")
        let span = try #require(answer.reply.state.span)
        #expect(answer.scene?.width == span.pixels.width && answer.scene?.height == span.pixels.height)
        #expect(await waitForHosts(agent, 1, "driftglass-scenehost-wm").count == 1, "one host for the three displays")
        print("MEASURE layouts: the real scene \(scene.lastPathComponent) spanned over 3 displays: one wm host at \(answer.scene?.width ?? 0)x\(answer.scene?.height ?? 0), "
            + "\(String(format: "%.1f", answer.scene?.fps ?? 0)) fps, \(String(format: "%.2f", answer.scene?.gpuMs ?? 0)) ms of GPU, "
            + "\((answer.scene?.footprintBytes ?? 0) >> 20) MB")
        guard WindowCapture.permitted else { return }
        let spanWindows = windows(answer)
        var parts: [ImagePixels] = []
        for (index, window) in spanWindows.enumerated() {
            let image = try await Self.image(window, width: 245)
            WindowCapture.keep(image, as: "span-real-\(scene.lastPathComponent)-\(index + 1)-of-3")
            parts.append(try #require(ImagePixels(image)))
        }
        // Not one flat colour, and not the same picture three times.
        for (index, part) in parts.enumerated() {
            let samples = (0..<5).flatMap { x in (0..<5).map { y in part.mean(0.1 + 0.2 * Double(x), 0.1 + 0.2 * Double(y)) } }
            #expect(Set(samples.map { "\($0.red / 16),\($0.green / 16),\($0.blue / 16)" }).count > 3, "display \(index + 1) shows a picture")
        }
        // The picture goes on across the edges of the windows as it does inside a window: the last
        // column of one window and the first of the next differ about as much as two columns side
        // by side elsewhere (the three captures are a fraction of a second apart; this scene moves
        // slowly).
        func difference(_ a: ImagePixels, _ ax: Double, _ b: ImagePixels, _ bx: Double) -> Double {
            var total = 0
            for row in 0..<40 {
                let y = 0.05 + Double(row) * 0.0225
                let p = a.pixel(ax, y), q = b.pixel(bx, y)
                total += abs(p.red - q.red) + abs(p.green - q.green) + abs(p.blue - q.blue)
            }
            return Double(total) / 40
        }
        let step = 1.0 / Double(parts[0].width)
        let edges = [difference(parts[0], 1 - step / 2, parts[1], step / 2), difference(parts[1], 1 - step / 2, parts[2], step / 2)]
        let inside = parts.flatMap { part in [0.2, 0.5, 0.8].map { difference(part, $0, part, $0 + step) } }
        let typical = inside.sorted()[inside.count / 2]
        let unrelated = difference(parts[0], step / 2, parts[2], 1 - step / 2)
        print("MEASURE layouts: the real scene across the window edges: column difference \(edges.map { String(format: "%.1f", $0) }) at the edges, "
            + "\(String(format: "%.1f", typical)) between neighbouring columns inside (median), \(String(format: "%.1f", unrelated)) between the outer edges")
        #expect(edges.allSatisfy { $0 <= max(typical * 3, 30) }, "no seam: \(edges) against \(inside)")
        await agent.quit()
    }

    // MARK: What a span costs

    /// What `span` costs against `separate` on three split displays, for a real scene on the `wm`
    /// host (when there is one) and for the generated clip: the agent's CPU, the hosts' memory,
    /// CPU and GPU time, the frames. Only with `DRIFTGLASS_MEASURE_SPAN=1` (it takes about two
    /// minutes); the figures are printed as MEASURE lines. The windows are hidden test windows
    /// below the desktop picture: what the window server spends on compositing them is not
    /// measured here.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["DRIFTGLASS_MEASURE_SPAN"] == "1", "set DRIFTGLASS_MEASURE_SPAN=1 to measure"))
    func whatASpanCostsAgainstSeparate() async throws {
        let seconds = Double(ProcessInfo.processInfo.environment["DRIFTGLASS_MEASURE_SECONDS"] ?? "") ?? 15
        func cpuSeconds(_ pid: Int32) async -> Double {
            let text = await TestAgent.run(URL(fileURLWithPath: "/bin/ps"), ["-o", "time=", "-p", String(pid)]).output
                .trimmingCharacters(in: .whitespacesAndNewlines)
            // [[hh:]mm:]ss.ss
            return text.split(separator: ":").reduce(0.0) { $0 * 60 + (Double($1) ?? 0) }
        }
        func measure(_ agent: TestAgent, _ label: String, hostName: String?) async throws {
            _ = try await agent.waitForStatus(timeout: 20) { $0.reply.state.displays.allSatisfy(\.playing) }
            try await Task.sleep(nanoseconds: 3_000_000_000)
            var pids: [Int32] = []
            if let hostName { pids = await hosts(agent, hostName) }
            let before = try await agent.status().reply.state
            var hostCPU: [Double] = []
            for pid in pids { hostCPU.append(await cpuSeconds(pid)) }
            let began = Date()
            try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            let after = try await agent.status().reply.state
            let elapsed = Date().timeIntervalSince(began)
            var hostShare = 0.0
            for (index, pid) in pids.enumerated() { hostShare += (await cpuSeconds(pid) - hostCPU[index]) / elapsed * 100 }
            let agentShare = (after.process.cpuSeconds - before.process.cpuSeconds) / elapsed * 100
            // One entry per renderer: a span reports the same one for every display.
            var seen = Set<Int>()
            var memory: UInt64 = 0, gpu = 0.0, fps: [Double] = [], sizes: [String] = []
            for display in after.displays {
                guard let scene = display.wallpaper?.renderer?.scene, seen.insert(Int(scene.hostPid)).inserted else { continue }
                memory += scene.footprintBytes
                gpu += scene.gpuMs * scene.fps
                fps.append(scene.fps)
                sizes.append("\(scene.width)x\(scene.height)")
            }
            var text = "MEASURE span cost: \(label): agent \(String(format: "%.2f", agentShare)) % of a core, footprint \(after.process.footprintBytes >> 20) MB"
            if hostName != nil {
                text += "; \(pids.count) host(s) \(sizes.joined(separator: ", ")): \(String(format: "%.1f", hostShare)) % of a core together, "
                    + "\(memory >> 20) MB together, GPU \(String(format: "%.1f", gpu)) ms per second together, "
                    + "\(fps.map { String(format: "%.1f", $0) }.joined(separator: "/")) fps"
            } else {
                let positions = after.displays.map { String(format: "%.1f", $0.wallpaper?.position ?? 0) }
                text += "; positions \(positions.joined(separator: ", ")) s"
            }
            print(text + " (over \(String(format: "%.0f", elapsed)) s)")
        }

        // A scene: three hosts at a third of the display each, against one host at the box.
        if let real = Self.realScene, TestBinaries.wmAvailable {
            let agent = try TestAgent(environment: ["DRIFTGLASS_SCENEHOST_WM": TestBinaries.wmHost.path, "DRIFTGLASS_SCENE_ENGINE": "wm",
                                                    "DRIFTGLASS_TEST_HOOKS": "1", "DRIFTGLASS_TEST_POWER": "ac", SplitDisplays.variable: "3",
                                                    "DRIFTGLASS_ASSETS": Self.realLibrary.appendingPathComponent("base/assets").path])
            try await agent.start(["--no-restore"])
            #expect(try await agent.request(["set", real.path, "--engine", "wm"], timeout: 180).reply.ok)
            try await measure(agent, "scene \(real.lastPathComponent) (wm), separate on 3 displays", hostName: "driftglass-scenehost-wm")
            try setLayout(agent, "span")
            try await measure(agent, "scene \(real.lastPathComponent) (wm), span over 3 displays", hostName: "driftglass-scenehost-wm")
            await agent.quit()
        } else {
            print("MEASURE span cost: no real scene or no wm host; the scene part was not measured")
        }

        // A video: three players against one player with three layers.
        if ffmpegForLayouts != nil {
            let agent = try layoutAgent(split: 3)
            try await agent.start(["--no-restore"])
            let clip = try await Self.quarterClip(in: agent.runtime)
            #expect(try await agent.request(["set", clip.path]).reply.ok)
            try await measure(agent, "video 640x416, separate on 3 displays (3 players)", hostName: nil)
            try setLayout(agent, "span")
            try await measure(agent, "video 640x416, span over 3 displays (1 player, 3 layers)", hostName: nil)
            await agent.quit()
        }
        if let clip = TestWallpapers.videoClip {
            let agent = try layoutAgent(split: 3)
            try await agent.start(["--no-restore"])
            #expect(try await agent.request(["set", clip.path]).reply.ok)
            try await measure(agent, "video 2560x1664 H.264, separate on 3 displays (3 players)", hostName: nil)
            try setLayout(agent, "span")
            try await measure(agent, "video 2560x1664 H.264, span over 3 displays (1 player, 3 layers)", hostName: nil)
            await agent.quit()
        }
    }
}
