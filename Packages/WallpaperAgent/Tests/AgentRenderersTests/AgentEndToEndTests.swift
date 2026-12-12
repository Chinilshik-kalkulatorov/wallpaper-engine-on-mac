import Darwin
import Foundation
import Testing
@testable import AgentCore

/// The agent as a process, driven through `driftglassctl`: scene wallpapers on the mirage host
/// with the synthetic scenes of `Packages/SceneHostMirage`, and the additions of the "Increment 3
/// contract" (mute, codes, exit statuses, the restore guard).
///
/// Every test starts its own agent in a throw-away run-time directory and ends it. The agent's
/// window is at the desktop level and never takes focus; while a full-screen Space is in front it
/// is not composited at all. One agent at a time (`.serialized`).
@Suite("Agent end to end", .serialized, .showsWindows)
struct AgentEndToEndTests {
    func testHostAgent(_ extra: [String: String] = [:], assets: Bool = true) throws -> TestAgent {
        let agent = try TestAgent(environment: ["DRIFTGLASS_SCENEHOST_MIRAGE": TestBinaries.testHost.path].merging(extra) { $1 })
        if assets { agent.setEnvironment("DRIFTGLASS_ASSETS", try agent.makeAssets().path) }
        return agent
    }

    func mirageAgent(_ extra: [String: String] = [:]) throws -> TestAgent {
        let agent = try TestAgent(environment: ["DRIFTGLASS_SCENEHOST_MIRAGE": TestBinaries.mirageHost.path].merging(extra) { $1 })
        agent.setEnvironment("DRIFTGLASS_ASSETS", try agent.makeAssets().path)
        return agent
    }

    /// After a test: no process of this agent is left, whatever the test did.
    func nothingLeft(_ agent: TestAgent, hosts: [Int32] = []) async {
        for host in hosts {
            #expect(await TestAgent.waitUntilGone(host), "scene host \(host) outlived its agent")
        }
        #expect(!agent.isRunning, "the agent is still running")
    }

    /// A picture of the wallpaper window. A screen capture holds a surface of the host's pool for
    /// a moment, which can leave the host without one to draw into until the agent helps it
    /// (`SceneRenderer.relievePool`; about a second). So for a scene that plays, this also waits
    /// until frames arrive again.
    private func picture(_ agent: TestAgent, window: UInt32, playing: Bool = true) async throws -> ImagePixels {
        let pixels = try await WindowCapture.pixels(windowID: window)
        if playing {
            let frames = try await agent.status().scene?.frames ?? 0
            let (flowing, last) = try await agent.waitForStatus(timeout: 12) { ($0.scene?.frames ?? 0) > frames + 5 }
            #expect(flowing, "frames stopped after a capture of the window: \(String(describing: last.scene))")
        }
        return pixels
    }

    // MARK: A scene on the mirage host

    /// Where the tile of `dg-synthetic` is in a picture of the whole display. The scene is
    /// 1280x720; on this display's 2559x1664 frame the engine crops it to 1107 scene pixels
    /// around the centre (cover), so the tile (centre 320, 540 in picture coordinates) sits at
    /// (320 - 86.5) / 1107 of the width and 540 / 720 of the height.
    private static func tilePoint(aspect: Double) -> (Double, Double) {
        let visible = min(1280, 720 * aspect)
        return ((320 - (1280 - visible) / 2) / visible, 540.0 / 720)
    }

    @Test(.enabled(if: TestBinaries.mirageAvailable, TestBinaries.mirageMissing))
    func aSyntheticSceneThroughTheAgentAndItsClient() async throws {
        let agent = try mirageAgent()
        try await agent.start(["--scene-idle", "1.5", "--no-restore"])
        let item = TestBinaries.mirageFixture("dg-synthetic")

        // set: answers when the scene really shows.
        let set = try await agent.request(["set", item.path])
        #expect(set.status == 0 && set.reply.ok, "\(set.reply.error ?? "") \(set.error)")
        let wallpaper = try #require(set.wallpaper)
        #expect(wallpaper.kind == "scene")
        #expect(wallpaper.title.contains("Driftglass test fixture"))
        #expect(wallpaper.media.hasSuffix("dg-synthetic/scene.json"))
        #expect(wallpaper.muted && wallpaper.allowNetwork == nil)
        #expect(wallpaper.properties?.map(\.name) == ["tilecolor"])
        #expect(wallpaper.renderer?.kind == "scene" && wallpaper.renderer?.health == "ok")
        var scene = try #require(set.scene)
        #expect(scene.engine == "mirage")
        #expect(scene.engineVersion.hasPrefix("a0c3335+driftglass"), "\(scene.engineVersion)")
        #expect(scene.frames >= 1 && scene.hostPid > 0)
        // The scene has a script, and the engine looks for the stock script modules in the assets
        // folder, which is empty here. Nothing else is missing.
        #expect(scene.issues.isEmpty, "\(scene.issues)")
        #expect(scene.unresolved.allSatisfy { $0.hasPrefix("scripts/js") }, "\(scene.unresolved)")
        let loadNotes = wallpaper.renderer?.notes ?? []
        #expect(loadNotes == (scene.unresolved.isEmpty ? [] : ["\(scene.unresolved.count) resource(s) of the scene were not found (listed under scene)"]))
        #expect(scene.frameRate == 30 && scene.idleSeconds == 1.5)
        let display = try #require(set.display)
        #expect(scene.width == display.layerPixelWidth && scene.height == display.layerPixelHeight,
                "the frames have the size of the display's render target: \(scene.width)x\(scene.height)")
        #expect(display.playing && display.pauseReasons.isEmpty)
        let host = scene.hostPid
        #expect(await TestAgent.parent(of: host) == agent.pid, "the host is a child of the agent")
        #expect(set.reply.state.capabilities?.contains("scene") == true)
        #expect(scene.drawableObjects == 2 && scene.layersBuilt == 2)

        // Frames advance at the cap, the GPU time and the footprint of the host are reported.
        let (running, later) = try await agent.waitForStatus { ($0.scene?.fps ?? 0) > 25 && ($0.scene?.frames ?? 0) > 45 }
        #expect(running, "frames: \(String(describing: later.scene?.frames)), fps: \(String(describing: later.scene?.fps))")
        scene = try #require(later.scene)
        #expect(scene.fps > 25 && scene.fps < 33, "\(scene.fps)")
        #expect(scene.gpuMs > 0 && scene.gpuMs < 50, "\(scene.gpuMs)")
        #expect(scene.footprintBytes > 20_000_000, "\(scene.footprintBytes)")
        #expect(scene.host == "running" && scene.hostStarts == 1)
        #expect((later.wallpaper?.position ?? 0) > 1, "the scene clock runs")
        let helper = try #require(later.wallpaper?.renderer?.processes.first)
        #expect(helper.role == "scene-host" && helper.pid == host && helper.attribution == "child")

        // The engine's cache and the item's script storage are inside the run-time directory.
        var isDirectory: ObjCBool = false
        #expect(FileManager.default.fileExists(atPath: agent.runtime.appendingPathComponent("cache/scenehost/mirage/shaders").path, isDirectory: &isDirectory))
        #expect(FileManager.default.fileExists(atPath: agent.runtime.appendingPathComponent("storage/scene/\(scene.itemKey)").path, isDirectory: &isDirectory))

        // A property changes the picture while the scene runs.
        let window = UInt32(try #require(display.windowNumber))
        let aspect = Double(scene.width) / Double(scene.height)
        let tile = Self.tilePoint(aspect: aspect)
        var before: RGB?
        if WindowCapture.permitted {
            let picture = try await picture(agent, window: window)
            // The backdrop: red grows to the right, green grows downwards.
            let left = picture.mean(0.1, 0.25), right = picture.mean(0.9, 0.25), bottom = picture.mean(0.9, 0.9)
            #expect(right.red - left.red > 100, "a single-window capture shows the scene: left \(left), right \(right)")
            #expect(bottom.green - right.green > 100, "top \(right), bottom \(bottom)")
            before = picture.mean(tile.0, tile.1)
            // Orange tile, half transparent over the backdrop: about (159, 159, x).
            #expect(abs((before?.red ?? 0) - 159) < 30 && abs((before?.green ?? 0) - 159) < 30, "the tile: \(String(describing: before))")
        }
        let properties = try await agent.request(["set-properties", "tilecolor=0 1 0"])
        #expect(properties.reply.ok, "\(properties.reply.error ?? "")")
        #expect(properties.wallpaper?.properties?.first?.value == .string("0 1 0"))
        #expect(properties.wallpaper?.properties?.first?.source == "override")
        #expect(properties.scene?.hostPid == host && properties.scene?.hostStarts == 1)
        #expect(properties.wallpaper?.renderer?.notes == loadNotes, "a colour is applied live, nothing is loaded again")
        if WindowCapture.permitted, let before {
            // Green tile over the backdrop: about (32, 223, x).
            let after = try await pictureUntil({ try await picture(agent, window: window).mean(tile.0, tile.1) },
                                               { before.red - $0.red > 80 && $0.green - before.green > 35 })
            #expect(before.red - after.red > 80 && after.green - before.green > 35, "the tile before \(before), after \(after); \(MachineLoad.summary())")
        }

        // pause: the host stops drawing, stays, and keeps the last frame (the desktop counts as visible).
        let paused = try await agent.request(["pause"])
        #expect(paused.reply.ok && paused.display?.pauseReasons == ["user"] && paused.display?.playing == false)
        let (isPaused, pausedStatus) = try await agent.waitForStatus { $0.scene?.host == "paused" }
        #expect(isPaused)
        try await Task.sleep(nanoseconds: 500_000_000)
        let framesPaused = try #require(try await agent.status().scene?.frames)
        let cpuPaused = try #require(try await agent.status().wallpaper?.renderer?.processes.first?.cpuSeconds)
        // Longer than the hold threshold: a pause the owner can see keeps the host and the frame.
        try await Task.sleep(nanoseconds: 2_500_000_000)
        let stillPaused = try await agent.status()
        #expect(stillPaused.scene?.frames == framesPaused, "a paused host draws nothing")
        #expect(stillPaused.scene?.hostPid == host && stillPaused.scene?.host == "paused" && stillPaused.scene?.hostEndsWhileHeld == 0)
        #expect(stillPaused.wallpaper?.renderer?.held?.keepsPicture == true)
        let cpuLater = try #require(stillPaused.wallpaper?.renderer?.processes.first?.cpuSeconds)
        #expect(cpuLater - cpuPaused < 0.1, "the paused host used \(cpuLater - cpuPaused) s of CPU in 2.5 s")
        #expect(pausedStatus.scene?.fps != nil)
        if WindowCapture.permitted {
            let picture = try await picture(agent, window: window, playing: false)
            #expect(picture.mean(0.9, 0.25).red - picture.mean(0.1, 0.25).red > 100, "the paused frame is still in the window")
        }
        let resumed = try await agent.request(["resume"])
        #expect(resumed.reply.ok)
        let (advancing, _) = try await agent.waitForStatus { ($0.scene?.frames ?? 0) > framesPaused + 20 }
        #expect(advancing)

        // The sound switch reaches the host while the scene runs: nothing starts over.
        let framesBeforeMute = try #require(try await agent.status().scene?.frames)
        let unmuted = try await agent.request(["unmute"])
        #expect(unmuted.reply.ok && unmuted.wallpaper?.muted == false, "\(unmuted.reply.error ?? "")")
        #expect(unmuted.scene?.hostPid == host && unmuted.scene?.hostStarts == 1)
        #expect((unmuted.scene?.frames ?? 0) >= framesBeforeMute)
        #expect(unmuted.wallpaper?.renderer?.notes == loadNotes, "the mirage host switches its sound live")
        let saved = try PersistedState.load(from: agent.runtime.appendingPathComponent("agent-state.json"))
        #expect(saved.all?.muted == false && saved.all?.properties == ["tilecolor": .string("0 1 0")])
        #expect((try await agent.request(["mute"])).wallpaper?.muted == true)

        // Held where nobody can see it (the lock, through the test hook) for longer than the
        // threshold: the host is ended and everything it had is freed.
        let clock = try #require(try await agent.status().wallpaper?.position)
        agent.lock()
        let (locked, lockedStatus) = try await agent.waitForStatus { $0.display?.pauseReasons == ["locked"] }
        #expect(locked, "\(String(describing: lockedStatus.display?.pauseReasons))")
        let (ended, endedStatus) = try await agent.waitForStatus(timeout: 12) { $0.scene?.host == "ended" }
        #expect(ended, "\(String(describing: endedStatus.scene?.host))")
        let endedScene = try #require(endedStatus.scene)
        #expect(endedScene.hostPid == 0 && endedScene.footprintBytes == 0 && endedScene.hostEndsWhileHeld == 1)
        #expect(endedScene.showsKeptPicture)
        #expect(endedStatus.wallpaper?.renderer?.processes.isEmpty == true)
        #expect(endedStatus.wallpaper?.renderer?.health == "ok" && endedStatus.wallpaper?.unloaded == nil)
        #expect(endedStatus.display?.error == nil && endedStatus.wallpaper?.kind == "scene", "the wallpaper stays chosen")
        #expect(await TestAgent.waitUntilGone(host), "the host process is gone")
        #expect(await TestAgent.children(of: agent.pid, matching: "scenehost").isEmpty)
        #expect(agent.log.contains("without anyone seeing it"))
        if WindowCapture.permitted {
            // Not black: the small picture of the last frame is what the window shows meanwhile.
            let picture = try await picture(agent, window: window, playing: false)
            let left = picture.mean(0.1, 0.25), right = picture.mean(0.9, 0.25)
            #expect(right.red - left.red > 100, "the kept picture: left \(left), right \(right)")
            let keptTile = picture.mean(tile.0, tile.1)
            #expect(keptTile.green > 180 && keptTile.red < 80, "the kept picture has the tile as it was last drawn: \(keptTile)")
        }

        // It has to be seen again: a new host, and frames from where the clock was.
        agent.unlock()
        let (back, backStatus) = try await agent.waitForStatus(timeout: 20) { $0.scene?.host == "running" && ($0.scene?.fps ?? 0) > 20 }
        #expect(back, "\(String(describing: backStatus.scene))")
        let backScene = try #require(backStatus.scene)
        #expect(backScene.hostPid > 0 && backScene.hostPid != host && backScene.hostStarts == 2)
        #expect(!backScene.showsKeptPicture)
        #expect(backScene.frames > endedScene.frames)
        #expect((backStatus.wallpaper?.position ?? 0) >= clock, "the scene clock continues: \(String(describing: backStatus.wallpaper?.position)) after \(clock)")
        let seconds = try #require(backScene.lastStartSeconds)
        #expect(seconds > 0 && seconds < 15)
        print("MEASURE mirage dg-synthetic \(backScene.width)x\(backScene.height): \(String(format: "%.3f", seconds)) s from \"has to be seen\" to the first new frame (debug build)")
        #expect(backStatus.wallpaper?.properties?.first?.value == .string("0 1 0"), "the new host has the property values")
        if WindowCapture.permitted {
            let after = try await picture(agent, window: window).mean(tile.0, tile.1)
            #expect(after.green > 180 && after.red < 80, "the new host draws the tile green: \(after)")
        }

        // stop removes the wallpaper and its host.
        let newHost = backScene.hostPid
        let stopped = try await agent.request(["stop"])
        #expect(stopped.reply.ok && stopped.wallpaper == nil)
        #expect(await TestAgent.waitUntilGone(newHost))
        await agent.quit()
        await nothingLeft(agent, hosts: [host, newHost])
    }

    @Test(.enabled(if: TestBinaries.mirageAvailable, TestBinaries.mirageMissing))
    func aPropertyTheEngineReadsAtLoadIsAppliedByLoadingAgain() async throws {
        let agent = try mirageAgent()
        try await agent.start(["--no-restore"])
        let set = try await agent.request(["set", TestBinaries.mirageFixture("dg-reload").path])
        #expect(set.reply.ok, "\(set.reply.error ?? "")")
        let scene = try #require(set.scene)
        let display = try #require(set.display)
        let window = UInt32(try #require(display.windowNumber))
        let aspect = Double(scene.width) / Double(scene.height)
        // A point inside the tile at its width of 400 (x 120 to 520) and outside it at 200 (x 220 to 420).
        let visible = min(1280, 720 * aspect)
        let edge = ((150 - (1280 - visible) / 2) / visible, 540.0 / 720)
        var before: RGB?
        let loadNotes = set.wallpaper?.renderer?.notes ?? []
        if WindowCapture.permitted {
            try await Task.sleep(nanoseconds: 300_000_000)
            before = try await picture(agent, window: window).mean(edge.0, edge.1)
        }

        // The size of an object is read by the engine while it builds the scene.
        let changed = try await agent.request(["set-properties", "tilesize=200 240"])
        #expect(changed.reply.ok, "\(changed.reply.error ?? "")")
        let notes = try #require(changed.wallpaper?.renderer?.notes)
        #expect(notes.contains("the scene was loaded again to apply \"tilesize\": the engine reads this property only while it loads a scene"), "\(notes)")
        #expect(changed.scene?.hostPid == scene.hostPid && changed.scene?.hostStarts == 1, "loaded again inside the same host")
        #expect(changed.wallpaper?.properties?.first { $0.name == "tilesize" }?.value == .string("200 240"))
        if WindowCapture.permitted, let before {
            // Before: the orange tile over the backdrop (red about 135). After: the backdrop alone (red about 15).
            let after = try await pictureUntil({ try await picture(agent, window: window).mean(edge.0, edge.1) },
                                               { before.red - $0.red > 60 })
            #expect(before.red - after.red > 60, "before \(before), after \(after); \(MachineLoad.summary())")
        }
        // A property the engine resolves for every frame is still applied without a load.
        let colour = try await agent.request(["set-properties", "tilecolor=0 0 1"])
        #expect(colour.reply.ok)
        #expect(colour.wallpaper?.renderer?.notes.count == loadNotes.count + 1, "\(String(describing: colour.wallpaper?.renderer?.notes))")
        let host = scene.hostPid
        await agent.quit()
        await nothingLeft(agent, hosts: [host])
    }

    @Test(.enabled(if: TestBinaries.mirageAvailable, TestBinaries.mirageMissing))
    func aLoadThatDrawsNothingFailsAndAPartLoadSaysWhatIsMissing() async throws {
        let agent = try mirageAgent()
        try await agent.start(["--no-restore"])

        // Every object needs stock assets that are not there: nothing would be drawn.
        let nothing = try await agent.request(["set", TestBinaries.mirageFixture("dg-missing").path])
        #expect(nothing.status == 1 && !nothing.reply.ok)
        #expect(nothing.reply.code == "scene-load-failed")
        let error = try #require(nothing.reply.error)
        #expect(error.hasPrefix("the scene did not load: the scene produced nothing"), "\(error)")
        #expect(error.contains("models/util/solidlayer.json") || error.contains("not found"), "the reasons are in the text: \(error)")
        #expect(nothing.wallpaper == nil && nothing.display?.error == error)
        #expect(nothing.error.contains("error [scene-load-failed]:") == false, "--json prints the reply only")
        #expect(await TestAgent.children(of: agent.pid, matching: "scenehost").isEmpty, "a failed load leaves no host")

        let empty = try await agent.request(["set", TestBinaries.mirageFixture("dg-empty").path])
        #expect(empty.reply.code == "scene-load-failed")
        #expect(empty.reply.error?.contains("nothing to draw") == true, "\(empty.reply.error ?? "")")

        // The plain output of the client names the code.
        let plain = await agent.control(["set", TestBinaries.mirageFixture("dg-empty").path])
        #expect(plain.status == 1 && plain.error.hasPrefix("error [scene-load-failed]: the scene did not load"), "\(plain.error)")

        // One object of three is missing: the scene plays, and the status says what is missing.
        let partial = try await agent.request(["set", TestBinaries.mirageFixture("dg-partial").path])
        #expect(partial.reply.ok && partial.reply.code == nil, "\(partial.reply.error ?? "")")
        let scene = try #require(partial.scene)
        #expect(scene.issues.count == 1, "\(scene.issues)")
        #expect(scene.issues.first?.hasPrefix("model [object 30]:") == true, "\(scene.issues)")
        #expect(scene.unresolved.contains("models/does_not_exist.json"), "\(scene.unresolved)")
        #expect(scene.drawableObjects == 3 && scene.layersBuilt == 2)
        #expect(partial.wallpaper?.renderer?.notes.first?.contains("1 part(s) missing or failed") == true)
        #expect(partial.display?.playing == true && partial.display?.error == nil)
        let text = await agent.control(["status"])
        #expect(text.output.contains("  issue: model [object 30]:") && text.output.contains("  not found: models/does_not_exist.json"), "\(text.output)")
        let host = scene.hostPid
        await agent.quit()
        await nothingLeft(agent, hosts: [host])
    }

    // MARK: Codes

    @Test func everyFailureCarriesItsCode() async throws {
        let agent = try testHostAgent(assets: false)
        try await agent.start(["--no-restore"])
        let scene = try TestWallpapers.patternScene(in: agent.runtime)
        func code(_ arguments: [String]) async throws -> (code: String?, text: String, status: Int32) {
            let answer = try await agent.request(arguments)
            return (answer.reply.code, answer.reply.error ?? "", answer.status)
        }

        // The base files are not in the library: a scene is not started at all.
        var failed = try await code(["set", scene.path])
        #expect(failed.code == "assets-missing" && failed.status == 1)
        #expect(failed.text.contains("the Wallpaper Engine base files are not in the library yet"), "\(failed.text)")
        #expect(failed.text.contains(agent.runtime.appendingPathComponent("library/base/assets").path))
        #expect(await TestAgent.children(of: agent.pid, matching: "scenehost").isEmpty)

        // With the library folder LibraryKit writes, the same scene shows.
        try FileManager.default.createDirectory(at: agent.runtime.appendingPathComponent("library/base/assets"), withIntermediateDirectories: true)
        let shown = try await agent.request(["set", scene.path])
        #expect(shown.reply.ok && shown.reply.code == nil && shown.wallpaper?.kind == "scene", "\(shown.reply.error ?? "")")
        let host = try #require(shown.scene?.hostPid)

        failed = try await code(["set-properties", "topleft=purple"])
        #expect(failed.code == "invalid-property" && failed.text.contains("is a colour"), "\(failed)")
        failed = try await code(["set-properties", "nosuch=1"])
        #expect(failed.code == "invalid-property")
        failed = try await code(["set", scene.path, "--property", "nosuch=1"])
        #expect(failed.code == "invalid-property")
        failed = try await code(["set", scene.path, "--allow-network"])
        #expect(failed.code == "bad-request" && failed.text.contains("only a web wallpaper"), "\(failed)")
        failed = try await code(["pause", "--display", "4242"])
        #expect(failed.code == "no-display" && failed.text.contains("unknown display id 4242"))
        failed = try await code(["mute", "--display", "4242"])
        #expect(failed.code == "no-display")
        #expect((try await agent.status()).scene?.hostPid == host, "refused requests left the wallpaper alone")

        failed = try await code(["set", agent.runtime.appendingPathComponent("nothing-here").path])
        #expect(failed.code == "not-found" && failed.text.hasPrefix("no such file or folder"))
        let noProject = agent.runtime.appendingPathComponent("no-project", isDirectory: true)
        try FileManager.default.createDirectory(at: noProject, withIntermediateDirectories: true)
        failed = try await code(["set", noProject.path])
        #expect(failed.code == "invalid-item", "\(failed)")
        let application = agent.runtime.appendingPathComponent("application", isDirectory: true)
        try FileManager.default.createDirectory(at: application, withIntermediateDirectories: true)
        try Data(#"{"type":"application","file":"thing.exe"}"#.utf8).write(to: application.appendingPathComponent("project.json"))
        failed = try await code(["set", application.path])
        #expect(failed.code == "unsupported-kind")
        #expect(failed.text == "wallpaper type \"application\" is not supported by the agent (video, web and scene are)")
        let noScene = agent.runtime.appendingPathComponent("no-scene", isDirectory: true)
        try FileManager.default.createDirectory(at: noScene, withIntermediateDirectories: true)
        try Data(#"{"type":"scene","file":"scene.json"}"#.utf8).write(to: noScene.appendingPathComponent("project.json"))
        failed = try await code(["set", noScene.path])
        #expect(failed.code == "not-found" && failed.text.contains("nothing to show"), "\(failed)")
        let notMedia = agent.runtime.appendingPathComponent("not-a-video.mp4")
        try Data("this is not a video".utf8).write(to: notMedia)
        failed = try await code(["set", notMedia.path])
        #expect(failed.code == "unsupported-media" && failed.text.hasPrefix("cannot play not-a-video.mp4"), "\(failed)")

        // The request line itself.
        for line in ["this is not json", #"{"request":"dance"}"#, #"{"request":"mute"}"#, #"{"request":"set","path":"relative"}"#] {
            let reply = try agent.raw(line)
            #expect(reply["ok"] as? Bool == false && reply["code"] as? String == "bad-request", "\(line): \(reply["error"] ?? "")")
            #expect(reply["state"] != nil)
        }

        // No wallpaper.
        #expect((try await agent.request(["stop"])).reply.ok)
        #expect(await TestAgent.waitUntilGone(host))
        failed = try await code(["set-properties", "topleft=0 0 1"])
        #expect(failed.code == "no-wallpaper" && failed.text == "no wallpaper is shown")
        failed = try await code(["mute"])
        #expect(failed.code == "no-wallpaper")
        #expect((try await agent.request(["pause"])).reply.ok, "pause without a wallpaper is not an error, as before")

        // The host of the engine is not there.
        await agent.quit()
        agent.setEnvironment("DRIFTGLASS_SCENEHOST_MIRAGE", nil)
        try await agent.start(["--no-restore"])
        failed = try await code(["set", scene.path])
        #expect(failed.code == "scene-host-missing")
        // An agent that cannot start a scene host does not announce scenes; the rest stays.
        let without = try #require(try await agent.status().reply.state.capabilities)
        var expected: [String] = ["video", "web", "set-properties", "mute", "error-codes", "restart-safe", "scene-engines", "options",
                                  "playlist", "rules", "clicks", "picture-check", "audio", "screensaver", "layout", "snapshot", "preset-files",
                                  "steam-row", "playlist-modes", "playback-rules"]
        if AgentRules.otherAudioSupported { expected.append("other-audio") }
        expected += ["quality", "stop-play", "catalogue", "app-rules"]
        if HotkeyProbe.passed { expected.append("hotkeys") }
        expected += ["profiles", "screensaver-displays", "image", "web-user-files", "reset-web-storage", "set-transition", "pause-picture"]
        #expect(without == expected, "\(without)")
        #expect(failed.text.contains("the host of the scene engine \"mirage\" was not found"), "\(failed.text)")
        #expect(failed.text.contains(TestBinaries.buildDirectory.appendingPathComponent("driftglass-scenehost-mirage").path), "next to the agent executable: \(failed.text)")
        #expect(failed.text.contains(agent.runtime.appendingPathComponent("hosts/driftglass-scenehost-mirage").path))

        // In <run-time directory>/hosts/ it is found.
        let hosts = agent.runtime.appendingPathComponent("hosts", isDirectory: true)
        try FileManager.default.createDirectory(at: hosts, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: TestBinaries.testHost, to: hosts.appendingPathComponent("driftglass-scenehost-mirage"))
        // Installed while the agent runs: the next status has the capability again.
        #expect((try await agent.status()).reply.state.capabilities?.contains("scene") == true)
        let found = try await agent.request(["set", scene.path])
        #expect(found.reply.ok, "\(found.reply.error ?? "")")
        let second = try #require(found.scene?.hostPid)
        #expect(agent.log.contains(hosts.appendingPathComponent("driftglass-scenehost-mirage").path))

        // An engine that is not registered.
        await agent.quit()
        #expect(await TestAgent.waitUntilGone(second))
        agent.setEnvironment("DRIFTGLASS_SCENE_ENGINE", "unreal")
        try await agent.start(["--no-restore"])
        #expect((try await agent.status()).reply.state.capabilities?.contains("scene") == false)
        failed = try await code(["set", scene.path])
        #expect(failed.code == "scene-host-missing" && failed.text.contains("\"unreal\""), "\(failed)")
        await agent.quit()
        await nothingLeft(agent, hosts: [host, second])
    }

    @Test func aHostThatFailsToLoadIsARendererFailureAndAWithdrawnSetIsCancelled() async throws {
        // The test hook hands every host the switch to die while loading.
        let agent = try testHostAgent(["DRIFTGLASS_TEST_SCENEHOST_ARGS": "--fault crash-on-load"])
        try await agent.start(["--no-restore"])
        let scene = try TestWallpapers.patternScene(in: agent.runtime)
        let crashed = try await agent.request(["set", scene.path])
        #expect(crashed.reply.code == "renderer-failed")
        #expect(crashed.reply.error?.contains("the scene host is gone: crashed with signal 9") == true, "\(crashed.reply.error ?? "")")
        #expect(crashed.wallpaper == nil)
        #expect(agent.log.contains("TEST HOOK: every scene host is started with the extra arguments --fault crash-on-load"))
        await agent.quit()

        let failing = try testHostAgent(["DRIFTGLASS_TEST_SCENEHOST_ARGS": "--fault load-error"])
        try await failing.start(["--no-restore"])
        let refused = try await failing.request(["set", try TestWallpapers.patternScene(in: failing.runtime).path])
        #expect(refused.reply.code == "scene-load-failed")
        #expect(refused.reply.error == "the scene did not load: the test host was told to fail the load")
        await failing.quit()

        // A stop while the scene is still loading withdraws the set.
        let slow = try testHostAgent(["DRIFTGLASS_TEST_SCENEHOST_ARGS": "--fault slow-load=2500"])
        try await slow.start(["--no-restore"])
        let slowScene = try TestWallpapers.patternScene(in: slow.runtime)
        async let pending = slow.request(["set", slowScene.path])
        try await Task.sleep(nanoseconds: 800_000_000)
        #expect((try await slow.request(["stop"])).reply.ok)
        let withdrawn = try await pending
        #expect(withdrawn.reply.code == "cancelled" && withdrawn.status == 1, "\(withdrawn.reply.error ?? "")")
        #expect(withdrawn.wallpaper == nil)
        try await Task.sleep(nanoseconds: 500_000_000)
        #expect(await TestAgent.children(of: slow.pid, matching: "scenehost").isEmpty, "the host of the withdrawn set is gone")
        await slow.quit()
        await nothingLeft(agent)
        await nothingLeft(failing)
        await nothingLeft(slow)
    }

    // MARK: Failures while a scene runs

    @Test func aHostThatKeepsCrashingIsRebuiltTwiceAndThenGivenUp() async throws {
        let agent = try testHostAgent(["DRIFTGLASS_TEST_SCENEHOST_ARGS": "--fault crash-after-frames=20"])
        try await agent.start(["--no-restore"])
        let scene = try TestWallpapers.patternScene(in: agent.runtime)
        let set = try await agent.request(["set", scene.path])
        #expect(set.reply.ok, "\(set.reply.error ?? "")")
        // Each host dies after 20 frames. The renderer reports it at once, the session rebuilds
        // twice within its limit, and the third failure stops the wallpaper.
        let (givenUp, last) = try await agent.waitForStatus(timeout: 30) { $0.wallpaper == nil && $0.display?.error != nil }
        #expect(givenUp, "\(String(describing: last.display))")
        let error = try #require(last.display?.error)
        #expect(error.hasPrefix("the wallpaper failed again after 2 rebuilds within 10 minutes (the scene host crashed with signal 9)"), "\(error)")
        #expect(last.display?.windowVisible == false, "the window is hidden, so the system wallpaper shows")
        let log = agent.log
        #expect(log.components(separatedBy: "renderer failed (the scene host crashed with signal 9); rebuilding").count - 1 == 2, "two rebuilds")
        #expect(await TestAgent.children(of: agent.pid, matching: "scenehost").isEmpty)
        // The saved choice stays; a new set starts a fresh allowance.
        #expect((try PersistedState.load(from: agent.runtime.appendingPathComponent("agent-state.json"))).all?.path == scene.path)
        #expect((try await agent.request(["set", scene.path])).reply.ok)
        await agent.quit()
        await nothingLeft(agent)
    }

    @Test func killingTheAgentLeavesNoHostBehind() async throws {
        var hosts: [(String, URL)] = [("the test host", TestBinaries.testHost)]
        if TestBinaries.mirageAvailable { hosts.append(("the mirage host", TestBinaries.mirageHost)) }
        for (name, executable) in hosts {
            let agent = try TestAgent(environment: ["DRIFTGLASS_SCENEHOST_MIRAGE": executable.path])
            agent.setEnvironment("DRIFTGLASS_ASSETS", try agent.makeAssets().path)
            try await agent.start(["--no-restore"])
            let item = executable == TestBinaries.testHost ? try TestWallpapers.patternScene(in: agent.runtime)
                : TestBinaries.mirageFixture("dg-synthetic")
            let set = try await agent.request(["set", item.path])
            #expect(set.reply.ok, "\(name): \(set.reply.error ?? "")")
            let host = try #require(set.scene?.hostPid)
            #expect(kill(host, 0) == 0)

            // SIGKILL: the agent runs no code of its own any more. The host must still leave.
            let agentPID = agent.pid
            await agent.killHard()
            #expect(TestAgent.processIsGone(agentPID))
            #expect(await TestAgent.waitUntilGone(host, timeout: 5), "\(name) \(host) outlived an agent that was killed")

            // The same while the host is paused.
            try await agent.start(["--no-restore"])
            #expect((try await agent.request(["set", item.path])).reply.ok)
            _ = try await agent.request(["pause"])
            let (paused, status) = try await agent.waitForStatus { $0.scene?.host == "paused" }
            #expect(paused)
            let pausedHost = try #require(status.scene?.hostPid)
            await agent.killHard()
            #expect(await TestAgent.waitUntilGone(pausedHost, timeout: 5), "\(name), paused, outlived an agent that was killed")
        }
    }

    // MARK: Mute

    @Test func muteDoesNotStartAVideoOverAndSaysWhatItDidForAPage() async throws {
        let agent = try testHostAgent()
        try await agent.start(["--no-restore"])

        if let clip = TestWallpapers.videoClip {
            let set = try await agent.request(["set", clip.path])
            #expect(set.reply.ok && set.wallpaper?.muted == true, "\(set.reply.error ?? "")")
            let (playing, _) = try await agent.waitForStatus { ($0.wallpaper?.position ?? 0) > 2 }
            #expect(playing)
            let before = try #require(try await agent.status().wallpaper?.position)
            let unmuted = try await agent.request(["unmute"])
            #expect(unmuted.reply.ok && unmuted.wallpaper?.muted == false, "\(unmuted.reply.error ?? "")")
            let after = try #require(unmuted.wallpaper?.position)
            // The clip is 10 s long: a restart would put the position back near 0.
            #expect(after >= before - 0.2 && after < before + 3, "the position went from \(before) to \(after)")
            #expect(unmuted.display?.playing == true)
            #expect(unmuted.wallpaper?.renderer?.notes.isEmpty == true)
            let (stillPlaying, later) = try await agent.waitForStatus { ($0.wallpaper?.position ?? 0) > after + 0.5 }
            #expect(stillPlaying, "\(String(describing: later.wallpaper?.position))")
            #expect((try PersistedState.load(from: agent.runtime.appendingPathComponent("agent-state.json"))).all?.muted == false)

            // Paused, the switch leaves it paused at its place.
            _ = try await agent.request(["pause"])
            let pausedAt = try #require(try await agent.status().wallpaper?.position)
            let muted = try await agent.request(["mute"])
            #expect(muted.reply.ok && muted.wallpaper?.muted == true && muted.display?.playing == false)
            #expect(abs((muted.wallpaper?.position ?? -9) - pausedAt) < 0.3, "\(String(describing: muted.wallpaper?.position)) / \(pausedAt)")
            #expect(muted.display?.pauseReasons == ["user"])
            _ = try await agent.request(["resume"])
        } else {
            print("NOTE the clip content/test-clips/drift-2560x1664-30fps-h264.mp4 is not there; the video part of the mute test did not run")
        }

        // A web page cannot be switched while it runs: it is loaded again, and the status says so.
        let web = try await agent.request(["set", TestWallpapers.webItem.path, "--property", "speed=4"])
        #expect(web.reply.ok && web.wallpaper?.kind == "web" && web.wallpaper?.muted == true, "\(web.reply.error ?? "")")
        let unmutedPage = try await agent.request(["unmute"])
        #expect(unmutedPage.reply.ok && unmutedPage.wallpaper?.muted == false, "\(unmutedPage.reply.error ?? "")")
        let notes = try #require(unmutedPage.wallpaper?.renderer?.notes)
        #expect(notes.contains("the sound was switched on by loading the page again: WebKit has no public call that changes the sound of a running page"), "\(notes)")
        #expect(unmutedPage.wallpaper?.renderer?.web?.loaded == true)
        #expect(unmutedPage.wallpaper?.properties?.first { $0.name == "speed" }?.value == .number(4), "the page was loaded again with its values")
        // The same value again changes nothing and loads nothing.
        let again = try await agent.request(["unmute"])
        #expect(again.reply.ok && again.wallpaper?.renderer?.notes == notes)
        await agent.quit()
        _ = await TestAgent.run(TestBinaries.agent, ["--remove-web-data"], environment: agent.environment)
        await nothingLeft(agent)
    }

    @Test func aSceneAndItsSettingsComeBackAfterARestart() async throws {
        let agent = try testHostAgent()
        try await agent.start()
        let scene = try TestWallpapers.patternScene(in: agent.runtime)
        let set = try await agent.request(["set", scene.path, "--property", "topleft=0 0 1"])
        #expect(set.reply.ok, "\(set.reply.error ?? "")")
        #expect((try await agent.request(["set-properties", "bottomright=1 1 0"])).reply.ok)
        #expect((try await agent.request(["unmute"])).reply.ok)
        let first = try #require(try await agent.status().scene?.hostPid)
        await agent.quit()
        #expect(await TestAgent.waitUntilGone(first))

        try await agent.start()
        let (restored, status) = try await agent.waitForStatus(timeout: 20) { $0.scene?.host == "running" }
        #expect(restored, "\(String(describing: status.display))")
        #expect(status.wallpaper?.kind == "scene" && status.wallpaper?.muted == false)
        #expect(status.wallpaper?.properties?.map(\.value) == [.string("0 0 1"), .string("1 1 0")])
        #expect(status.reply.state.restoreSkipped == nil)
        let second = try #require(status.scene?.hostPid)
        await agent.quit()
        await nothingLeft(agent, hosts: [first, second])
    }

    // MARK: Exit statuses and the restore guard

    @Test func aRequestedStopAndASecondAgentExitWithStatusZero() async throws {
        let agent = try testHostAgent()

        // SIGTERM, SIGINT and the quit request are requested stops.
        for (name, stop) in [("SIGTERM", { (agent: TestAgent) in agent.signal(SIGTERM) }),
                             ("SIGINT", { (agent: TestAgent) in agent.signal(SIGINT) })] {
            try await agent.start(["--no-restore"])
            stop(agent)
            #expect(await agent.waitForExit() == 0, "\(name)")
        }
        try await agent.start(["--no-restore"])
        let reply = try agent.raw(#"{"request":"quit"}"#)
        #expect(reply["ok"] as? Bool == true, "the quit request is answered before the agent ends")
        #expect(await agent.waitForExit() == 0, "the quit request")
        #expect(agent.log.contains("quit requested") && agent.log.contains("agent stopped"))

        try await agent.start(["--no-restore"])
        let client = await agent.control(["quit"])
        #expect(client.status == 0 && client.output.contains("has exited"))
        #expect(await agent.waitForExit() == 0, "driftglassctl quit")

        // A second agent on the same run-time directory: said on standard error, and status 0, so
        // that a launchd restart rule does not start a third.
        try await agent.start(["--no-restore"])
        let second = await TestAgent.run(TestBinaries.agent, ["--no-status-item", "--no-restore"], environment: agent.environment, timeout: 20)
        #expect(second.status == 0, "\(second.status) \(second.error)")
        #expect(second.error.contains("another agent is already running (pid \(agent.pid))"), "\(second.error)")
        #expect((try await agent.status()).reply.state.pid == agent.pid, "the first agent was not disturbed")
        await agent.quit()

        // Failures stay failures.
        let usage = await TestAgent.run(TestBinaries.agent, ["--no-such-option"], environment: agent.environment, timeout: 20)
        #expect(usage.status == 64)
        let badIdle = await TestAgent.run(TestBinaries.agent, ["--no-status-item"],
                                          environment: agent.environment.merging(["DRIFTGLASS_SCENE_IDLE_SECONDS": "never"]) { $1 }, timeout: 20)
        #expect(badIdle.status == 64 && badIdle.error.contains("DRIFTGLASS_SCENE_IDLE_SECONDS"), "\(badIdle.error)")
        let open = agent.runtime.appendingPathComponent("open-to-others", isDirectory: true)
        try FileManager.default.createDirectory(at: open, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
        let refused = await TestAgent.run(TestBinaries.agent, ["--no-status-item", "--runtime-dir", open.path], environment: agent.environment, timeout: 20)
        #expect(refused.status == 1, "\(refused.status) \(refused.error)")

        // The history of the runs says each of the stops above was a clean one.
        let history = RunHistory.load(from: agent.runtime.appendingPathComponent("agent-runs.json"))
        #expect(history.runs.count == 5 && history.runs.allSatisfy(\.endedCleanly), "\(history.runs)")
        await nothingLeft(agent)
    }

    @Test func twoAbnormalEndsInARowKeepTheNextStartFromRestoring() async throws {
        let agent = try testHostAgent()
        try await agent.start()
        let scene = try TestWallpapers.patternScene(in: agent.runtime)
        #expect((try await agent.request(["set", scene.path])).reply.ok)
        #expect((try await agent.status()).reply.state.capabilities?.contains("restart-safe") == true)
        var hosts = [try #require(try await agent.status().scene?.hostPid)]

        // Killed once: the next start restores, as a restart rule of launchd would want.
        await agent.killHard()
        try await agent.start()
        let (restored, first) = try await agent.waitForStatus(timeout: 20) { $0.wallpaper?.kind == "scene" && $0.scene?.host == "running" }
        #expect(restored, "\(String(describing: first.display))")
        #expect(first.reply.state.restoreSkipped == nil)
        hosts.append(try #require(first.scene?.hostPid))

        // Killed again within a minute of starting: the start after it does not restore, and says so.
        await agent.killHard()
        try await agent.start()
        try await Task.sleep(nanoseconds: 1_500_000_000)
        let skipped = try await agent.status()
        let reason = try #require(skipped.reply.state.restoreSkipped)
        #expect(reason.contains("ended abnormally 2 times in a row within 60 s of starting"), "\(reason)")
        #expect(skipped.wallpaper == nil && skipped.display?.windowVisible == false)
        #expect(await TestAgent.children(of: agent.pid, matching: "scenehost").isEmpty)
        #expect(agent.log.contains("not restoring the last wallpaper: the agent ended abnormally"))
        let text = await agent.control(["status"])
        #expect(text.output.contains("restore skipped: the agent ended abnormally"))
        // The saved choice is still there.
        #expect((try PersistedState.load(from: agent.runtime.appendingPathComponent("agent-state.json"))).all?.path == scene.path)

        // The owner sets a wallpaper: it shows, and the note is gone.
        let set = try await agent.request(["set", scene.path])
        #expect(set.reply.ok && set.reply.state.restoreSkipped == nil)
        hosts.append(try #require(set.scene?.hostPid))

        // Asked to stop: a clean end, so the next start restores again.
        await agent.quit()
        try await agent.start()
        let (again, last) = try await agent.waitForStatus(timeout: 20) { $0.wallpaper?.kind == "scene" && $0.scene?.host == "running" }
        #expect(again && last.reply.state.restoreSkipped == nil)
        hosts.append(try #require(last.scene?.hostPid))
        await agent.quit()

        let history = RunHistory.load(from: agent.runtime.appendingPathComponent("agent-runs.json"))
        #expect(history.runs.map(\.endedCleanly) == [false, false, true, true], "\(history.runs)")
        #expect(history.runs.map(\.restoreSkipped) == [false, false, true, false])
        await nothingLeft(agent, hosts: hosts)
    }

    @Test func noRestoreIsNotTheGuard() async throws {
        let agent = try testHostAgent()
        try await agent.start(["--no-restore"])
        await agent.killHard()
        try await agent.start(["--no-restore"])
        await agent.killHard()
        try await agent.start(["--no-restore"])
        #expect((try await agent.status()).reply.state.restoreSkipped == nil, "nothing was to be restored, so nothing was skipped")
        await agent.quit()
        await nothingLeft(agent)
    }
}
