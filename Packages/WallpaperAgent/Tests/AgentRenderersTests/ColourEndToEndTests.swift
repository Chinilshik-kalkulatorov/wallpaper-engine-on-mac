import Foundation
import Testing
@testable import AgentCore

/// The colour settings of Wallpaper Engine on what the agent draws itself (increment 6), seen in
/// single-window captures of the agent's hidden window: a web page, a scene on a host that does
/// not take them, and a video. Brightness 100 is brighter, saturation 0 is grey, hue 25 and 75
/// turn the hue a quarter back and on, and 50 everywhere leaves the picture as it was.
///
/// Part of the one serialized suite of the clicks: a web page in a window that another agent's
/// window covers is no longer painted by WebKit.
extension ClicksEndToEndTests {
    /// A page of three bands: grey (128), orange (200 100 50), red.
    static func colourPage(in folder: URL) throws -> URL {
        let item = folder.appendingPathComponent("colour-page", isDirectory: true)
        try FileManager.default.createDirectory(at: item, withIntermediateDirectories: true)
        try #"{"type":"web","file":"index.html","title":"Colour bands"}"#.write(to: item.appendingPathComponent("project.json"),
                                                                                atomically: true, encoding: .utf8)
        try """
        <!doctype html><html><body style="margin:0;display:flex;height:100vh">
        <div style="flex:1;background:rgb(128,128,128)"></div><div style="flex:1;background:rgb(200,100,50)"></div>
        <div style="flex:1;background:rgb(255,0,0)"></div></body></html>
        """.write(to: item.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
        return item
    }

    /// The three bands of a picture of the window.
    struct Bands: CustomStringConvertible {
        var grey: RGB
        var orange: RGB
        var red: RGB
        var description: String { "grey \(grey), orange \(orange), red \(red)" }
    }

    func bands(_ agent: TestAgent, _ name: String) async throws -> Bands {
        let pixels = try await picture(agent, name)
        return Bands(grey: pixels.mean(1.0 / 6, 0.5), orange: pixels.mean(0.5, 0.5), red: pixels.mean(5.0 / 6, 0.5))
    }

    /// Waits until a picture of the window meets `condition` (the window server shows a new
    /// filter at its next frame).
    func bandsWhen(_ agent: TestAgent, _ name: String, timeout: TimeInterval = 6, _ condition: (Bands) -> Bool) async throws -> (Bool, Bands) {
        let deadline = Date().addingTimeInterval(timeout)
        var last = try await bands(agent, name)
        while !condition(last), Date() < deadline {
            try await Task.sleep(nanoseconds: 300_000_000)
            last = try await bands(agent, name)
        }
        return (condition(last), last)
    }

    static func same(_ a: RGB, _ b: RGB, _ tolerance: Int = 8) -> Bool {
        abs(a.red - b.red) <= tolerance && abs(a.green - b.green) <= tolerance && abs(a.blue - b.blue) <= tolerance
    }

    /// True when the three bands of a picture are one colour: the page is not painted (WebKit
    /// paints nothing into a hidden test window while the machine is short of memory; the capture
    /// then shows the empty web view, white, or the window behind it, dark).
    static func unpainted(_ bands: Bands) -> Bool {
        same(bands.grey, bands.orange, 12) && same(bands.orange, bands.red, 12)
    }

    /// The page shows as it is: a grey, an orange and a red band. A white, empty web view does
    /// not pass (it did, and every later comparison was then made against white).
    static func plainPage(_ bands: Bands) -> Bool {
        bands.red.red > 200 && bands.red.green < 80 && bands.grey.red > 100 && bands.grey.red < 170
            && bands.orange.red > bands.orange.blue + 80
    }

    /// One pass over the colour settings of a web page. `issues`: what was not as it should be.
    /// `unpainted`: at some step the capture showed no page at all, so the pass says nothing
    /// about the colour settings.
    func colourPassOverAWebPage() async throws -> (issues: [String], unpainted: Bool) {
        let agent = try agent()
        try await agent.start(["--no-restore"])
        var issues: [String] = []
        var unpainted = false
        func check(_ condition: Bool, _ text: @autoclosure () -> String, _ bands: Bands? = nil) {
            if !condition { issues.append(text()) }
            if let bands, Self.unpainted(bands) { unpainted = true }
        }
        let item = try Self.colourPage(in: agent.runtime)
        let set = try await agent.request(["set", item.path])
        check(set.reply.ok, "set: \(set.reply.error ?? "")")
        guard let support = set.wallpaper?.optionSupport else {
            await agent.quit()
            return (issues + ["the wallpaper reports no option support"], false)
        }
        check(support.color == OptionReach.live && support.brightness == OptionReach.live, "colour and brightness are live: \(support)")
        check(support.filter == OptionReach.none && support.parallax == OptionReach.none, "no filter, no parallax: \(support)")
        let (met, plain) = try await bandsWhen(agent, "colour-web-plain", timeout: 20, Self.plainPage)
        check(met, "the page shows: \(plain)", plain)

        // Brightness 100: the value times 4.
        var changed = try await agent.request(["set-options", "color=true", "brightness=100"])
        check(changed.reply.ok, "brightness 100: \(changed.reply.error ?? "")")
        var (ok, now) = try await bandsWhen(agent, "colour-web-brightness100") { $0.grey.red > plain.grey.red + 60 }
        check(ok, "brighter: \(now) against \(plain)", now)
        check(now.orange.green > plain.orange.green + 60, "orange brighter: \(now)", now)

        // Saturation 0: every band grey (at its HSV value).
        changed = try await agent.request(["set-options", "brightness=50", "saturation=0"])
        check(changed.reply.ok, "saturation 0: \(changed.reply.error ?? "")")
        (ok, now) = try await bandsWhen(agent, "colour-web-saturation0") {
            abs($0.orange.red - $0.orange.blue) < 16 && abs($0.red.green - $0.red.red) < 16 && $0.orange.red > 150
        }
        check(ok, "grey: \(now)", now)
        check(abs(now.orange.red - now.orange.green) < 16 && now.orange.red > 150, "orange at its value 200: \(now)", now)

        // Hue 75: a quarter turn on (red to yellow-green); hue 25: a quarter turn back (red to violet).
        changed = try await agent.request(["set-options", "saturation=50", "hue=75"])
        check(changed.reply.ok, "hue 75: \(changed.reply.error ?? "")")
        (ok, now) = try await bandsWhen(agent, "colour-web-hue75") { $0.red.green > 170 && $0.red.blue < 90 && $0.red.red < 190 }
        check(ok, "red turned a quarter on: \(now)", now)
        check(Self.same(now.grey, plain.grey, 10), "grey has no hue to turn: \(now)", now)
        changed = try await agent.request(["set-options", "hue=25"])
        check(changed.reply.ok, "hue 25: \(changed.reply.error ?? "")")
        (ok, now) = try await bandsWhen(agent, "colour-web-hue25") { $0.red.blue > 170 && $0.red.green < 90 && $0.red.red < 190 }
        check(ok, "red turned a quarter back: \(now)", now)

        // 50 everywhere: the picture as it was (no filter at all).
        changed = try await agent.request(["set-options", "hue=50"])
        check(changed.reply.ok && changed.wallpaper?.options?.colourAdjusted == false, "hue 50: no filter left")
        (ok, now) = try await bandsWhen(agent, "colour-web-neutral") { Self.same($0.red, plain.red) && Self.same($0.orange, plain.orange) }
        check(ok && Self.same(now.grey, plain.grey), "as it was: \(now) against \(plain)", now)
        check(changed.wallpaper?.optionsSet?.contains("color") == true, "\(String(describing: changed.wallpaper?.optionsSet))")
        await agent.quit()
        return (issues, unpainted)
    }

    /// The pass is made once more when a capture of the first showed no page at all (review of
    /// increment 11: this test failed in one of three full runs of the suite on this Mac, each
    /// time with one flat colour in every band, and passed alone). A picture that shows the page
    /// with the wrong colours fails at once: only "nothing was painted" is tried again.
    @Test(.enabled(if: WindowCapture.permitted, "single-window captures are not permitted here"))
    func theColourSettingsOfAWebPageChangeWhatTheWindowShows() async throws {
        var pass = try await colourPassOverAWebPage()
        if !pass.issues.isEmpty, pass.unpainted {
            print("MEASURE colour settings of a web page: a capture showed no page (\(pass.issues.count) issue(s): "
                + "\(pass.issues.joined(separator: " | "))); the pass is made once more")
            try await Task.sleep(nanoseconds: 2_000_000_000)
            pass = try await colourPassOverAWebPage()
        }
        #expect(pass.issues.isEmpty, "\(pass.issues.joined(separator: "\n"))")
    }

    /// A scene on a host that does not take the colour settings: the agent's filters on the
    /// layer. The test host draws red, green, blue and white quarters.
    @Test(.enabled(if: WindowCapture.permitted, "single-window captures are not permitted here"))
    func theColourSettingsOfASceneOnAHostThatDoesNotTakeThem() async throws {
        let agent = try agent(["DRIFTGLASS_TEST_SCENEHOST_ARGS": "--takes none"])
        try await agent.start(["--no-restore"])
        defer { Task { await agent.quit() } }
        let item = try TestWallpapers.patternScene(in: agent.runtime)
        let set = try await agent.request(["set", item.path, "--option", "color=true", "--option", "hue=75"])
        #expect(set.reply.ok, "\(set.reply.error ?? "")")
        let support = try #require(set.wallpaper?.optionSupport)
        #expect(support.color == OptionReach.live && support.hue == OptionReach.live, "\(support)")
        #expect(support.filter == OptionReach.none && support.parallax == OptionReach.none, "\(support)")
        // The top left quarter is red: turned a quarter on it is yellow-green.
        let deadline = Date().addingTimeInterval(8)
        var topLeft = try await picture(agent, "colour-scene-hue75").mean(0.2, 0.2)
        while !(topLeft.green > 170 && topLeft.blue < 90 && topLeft.red < 190), Date() < deadline {
            try await Task.sleep(nanoseconds: 300_000_000)
            topLeft = try await picture(agent, "colour-scene-hue75").mean(0.2, 0.2)
        }
        #expect(topLeft.green > 170 && topLeft.blue < 90 && topLeft.red < 190, "\(topLeft)")
        let changed = try await agent.request(["set-options", "hue=50"])
        #expect(changed.reply.ok)
        let back = Date().addingTimeInterval(6)
        topLeft = try await picture(agent, "colour-scene-plain").mean(0.2, 0.2)
        while !(topLeft.red > 200 && topLeft.green < 80), Date() < back {
            try await Task.sleep(nanoseconds: 300_000_000)
            topLeft = try await picture(agent, "colour-scene-plain").mean(0.2, 0.2)
        }
        #expect(topLeft.red > 200 && topLeft.green < 80 && topLeft.blue < 80, "red again: \(topLeft)")
        await agent.quit()
    }

    /// A video: the colour settings and, where the base files are on this Mac, a colour table of
    /// them (read where they are, never copied). The clip is made with ffmpeg: three bands, grey,
    /// orange and red.
    @Test(.enabled(if: WindowCapture.permitted && RemuxCache.locateFFmpeg(environment: [:]) != nil,
                   "needs single-window captures and ffmpeg"))
    func theColourSettingsAndTheFilterOfAVideo() async throws {
        let assets = ColourPassTests.realAssets
        let haveTables = FileManager.default.fileExists(atPath: assets.appendingPathComponent("materials/lut/neutral.tex").path)
        let agent = try agent()
        if haveTables { agent.setEnvironment("DRIFTGLASS_ASSETS", assets.path) }
        try await agent.start(["--no-restore"])
        defer { Task { await agent.quit() } }
        let clip = agent.runtime.appendingPathComponent("bands.mp4")
        let made = await TestAgent.run(try #require(RemuxCache.locateFFmpeg(environment: [:])), [
            "-nostdin", "-hide_banner", "-loglevel", "error", "-y",
            "-f", "lavfi", "-i", "color=c=0x808080:s=160x240:r=30:d=6", "-f", "lavfi", "-i", "color=c=0xC86432:s=160x240:r=30:d=6",
            "-f", "lavfi", "-i", "color=c=0xFF0000:s=160x240:r=30:d=6", "-filter_complex", "[0:v][1:v][2:v]hstack=inputs=3[v]",
            "-map", "[v]", "-c:v", "libx264", "-pix_fmt", "yuv420p", "-g", "15", clip.path,
        ], timeout: 120)
        try #require(made.status == 0, "ffmpeg could not make the clip: \(made.error)")
        let set = try await agent.request(["set", clip.path, "--option", "scaling=stretch"])
        #expect(set.reply.ok, "\(set.reply.error ?? "")")
        let support = try #require(set.wallpaper?.optionSupport)
        #expect(support.color == OptionReach.live && support.parallax == OptionReach.none)
        #expect(support.filter == (haveTables ? OptionReach.live : OptionReach.none), "\(support)")
        _ = try await agent.waitForStatus { ($0.wallpaper?.position ?? 0) > 0.5 }
        let (shown, plain) = try await bandsWhen(agent, "colour-video-plain", timeout: 4) { $0.red.red > 200 && $0.red.green < 80 }
        guard shown else {
            print("NOTE a capture of the window does not show the video's frames here (\(plain)): the picture checks of the video's colour settings did not run")
            await agent.quit()
            return
        }
        var changed = try await agent.request(["set-options", "color=true", "hue=75"])
        #expect(changed.reply.ok, "\(changed.reply.error ?? "")")
        var (ok, now) = try await bandsWhen(agent, "colour-video-hue75") { $0.red.green > 170 && $0.red.blue < 90 && $0.red.red < 190 }
        #expect(ok, "red turned a quarter on: \(now)")
        changed = try await agent.request(["set-options", "hue=50", "saturation=0"])
        (ok, now) = try await bandsWhen(agent, "colour-video-saturation0") { abs($0.orange.red - $0.orange.blue) < 16 && $0.orange.red > 150 }
        #expect(ok, "grey: \(now)")
        changed = try await agent.request(["set-options", "saturation=50"])
        (ok, now) = try await bandsWhen(agent, "colour-video-neutral") { Self.same($0.red, plain.red) && Self.same($0.orange, plain.orange) }
        #expect(ok, "as it was: \(now) against \(plain)")
        if haveTables {
            changed = try await agent.request(["set-options", "filter=no_such_table"])
            #expect(!changed.reply.ok && changed.reply.code == "invalid-property", "\(String(describing: changed.reply.error))")
            changed = try await agent.request(["set-options", "filter=80s_post-apocalyptic_action"])
            #expect(changed.reply.ok, "\(changed.reply.error ?? "")")
            (ok, now) = try await bandsWhen(agent, "colour-video-table") { !Self.same($0.orange, plain.orange, 12) || !Self.same($0.grey, plain.grey, 12) }
            #expect(ok, "the table changes the picture: \(now) against \(plain)")
            changed = try await agent.request(["set-options", "filterStrength=0"])
            (ok, now) = try await bandsWhen(agent, "colour-video-strength0") { Self.same($0.orange, plain.orange) && Self.same($0.grey, plain.grey) }
            #expect(ok, "strength 0: as it was: \(now)")
        }
        await agent.quit()
    }
}
