import Foundation
import Testing
@testable import AgentCore

/// 1.1.0, contract rule 3 (docs/02-architecture.md, "Increment 12 contract"): «sound wins over a
/// covered desktop», through the agent and its socket. A wallpaper that plays sound keeps its
/// sound when another window covers it, when another application is focused or full screen; only
/// the picture may pause. A wallpaper without sound is held as before.
///
/// Every agent is a test agent (`DRIFTGLASS_TEST_HIDDEN_WINDOW=1`, a throw-away run-time
/// directory). The scenes play in the engine-less test host of SceneHostKit, which makes no
/// sound at all: "the sound plays on" is proven by what the agent reports (the host is not
/// paused, frames go on arriving, the wallpaper's switch, its volume and the rules' silence are
/// what they were). No video or page with sound is played, and nothing is heard. The cover and
/// the full screen come from the test hooks `occlusion` and `conditions`.
@Suite("Sound wins over a covered desktop", .serialized, .showsWindows)
struct SoundWinsEndToEndTests {
    func sceneAgent(_ extra: [String: String] = [:]) throws -> TestAgent {
        let environment = ["DRIFTGLASS_SCENEHOST_MIRAGE": TestBinaries.testHost.path, "DRIFTGLASS_SCENE_ENGINE": "mirage",
                           "DRIFTGLASS_TEST_HOOKS": "1", "DRIFTGLASS_TEST_CLOCK": "manual", "DRIFTGLASS_TEST_POWER": "ac"]
        let agent = try TestAgent(environment: environment.merging(extra) { $1 })
        agent.setEnvironment("DRIFTGLASS_ASSETS", try agent.makeAssets().path)
        return agent
    }

    /// A scene whose description has a sound layer (Wallpaper Engine's `sound` object). The file
    /// it names is not there: the test host draws its pattern and plays nothing.
    static func soundScene(in folder: URL, name: String = "with-sound") throws -> URL {
        let item = try TestWallpapers.patternScene(in: folder, name: name)
        try Data(#"""
        {"objects":[{"id":1,"name":"Picture","image":"models/picture.json"},
                    {"id":2,"name":"Music","sound":["sounds/invented.mp3"],"volume":1,"playbackmode":"loop"}]}
        """#.utf8).write(to: item.appendingPathComponent("scene.json"))
        return item
    }

    func plays(_ agent: TestAgent, _ path: URL, timeout: TimeInterval = 20) async throws -> TestAgent.Answer {
        let (met, answer) = try await agent.waitForStatus(timeout: timeout) {
            $0.wallpaper?.source == path.path && $0.display?.playing == true && $0.scene?.host == "running"
        }
        #expect(met, "it does not play: \(String(describing: answer.display?.pauseReasons)) \(String(describing: answer.scene?.host))")
        return answer
    }

    /// The scene is still drawn: its frame count grows (the clock of the test host is real time).
    func framesGrow(_ agent: TestAgent) async throws -> Bool {
        let first = try await agent.status().scene?.frames ?? 0
        for _ in 0..<40 {
            try await Task.sleep(nanoseconds: 100_000_000)
            if (try await agent.status().scene?.frames ?? 0) > first { return true }
        }
        return false
    }

    @Test func aSceneWithSoundPlaysOnWhenCoveredOrFullScreenAndOnlyItsPictureIsHeld() async throws {
        let agent = try sceneAgent()
        try await agent.start(["--no-restore"])
        let scene = try Self.soundScene(in: agent.runtime)
        var answer = try await agent.status()
        #expect(answer.reply.state.capabilities?.contains("pause-picture") == true)
        let rules = try #require(answer.reply.state.rules)
        #expect(rules.whenFocused == .run && rules.whenCovered == .run && rules.whenFullscreen == .pausePicture, "the defaults of 1.1.0")
        #expect(try await agent.request(["set", scene.path, "--sound"]).reply.ok)
        #expect(try await agent.request(["set-options", "volume=0.6"]).reply.ok)
        answer = try await plays(agent, scene)
        let frameRate = try #require(answer.scene?.frameRate)
        #expect(frameRate > PictureHold.sceneFrameRate, "it plays at its own rate (\(frameRate))")
        #expect(answer.wallpaper?.options?.volume == 0.6 && answer.wallpaper?.muted == false)

        // Another application covers the desktop: it plays on (whenCovered run), with its sound.
        try agent.hook("occlusion", ["covered": true])
        try await Task.sleep(nanoseconds: 400_000_000)
        answer = try await plays(agent, scene)
        #expect(answer.display?.covered == true && answer.display?.pauseReasons == [])
        #expect(answer.display?.playback?.pictureHeldBy == nil, "run: nothing is held, not even the picture")
        #expect(answer.wallpaper?.mutedByRule == nil && answer.wallpaper?.muted == false && answer.wallpaper?.options?.volume == 0.6)
        #expect(try await framesGrow(agent))

        // Another application is focused: it plays on (whenFocused run).
        try agent.hook("conditions", ["focused": true])
        try await Task.sleep(nanoseconds: 400_000_000)
        answer = try await plays(agent, scene)
        #expect(answer.display?.pauseReasons == [] && answer.wallpaper?.mutedByRule == nil)
        try agent.hook("conditions", ["focused": false])

        // Full screen: the picture is held, the sound plays on (whenFullscreen pause-picture).
        try agent.hook("conditions", ["fullscreen": true])
        var (met, held) = try await agent.waitForStatus { $0.display?.playback?.pictureHeldBy == ["whenFullscreen"] }
        #expect(met, "\(String(describing: held.display?.playback))")
        (met, held) = try await agent.waitForStatus { $0.scene?.pictureHeld == true && $0.scene?.frameRate == PictureHold.sceneFrameRate }
        #expect(met, "the host draws at \(PictureHold.sceneFrameRate) frames a second: \(String(describing: held.scene?.frameRate))")
        #expect(held.display?.playing == true && held.display?.pauseReasons == [] && held.scene?.host == "running",
                "not paused: the engine's pause would silence the scene")
        #expect(held.wallpaper?.mutedByRule == nil && held.wallpaper?.muted == false && held.wallpaper?.options?.volume == 0.6,
                "the sound level stays")
        #expect(held.wallpaper?.renderer?.scene?.hostStarts == answer.scene?.hostStarts, "nothing was loaded again")
        #expect(try await framesGrow(agent))
        #expect(agent.log.contains("only the picture is held, the sound plays on (whenFullscreen)"))
        #expect(held.display?.playback?.soundKeptBy == ["whenFullscreen"])

        // The owner switches the sound off: nothing to keep, so the wallpaper is held as a whole.
        #expect(try await agent.request(["mute"]).reply.ok)
        (met, held) = try await agent.waitForStatus { $0.display?.pauseReasons == ["fullscreen"] }
        #expect(met && held.display?.playback?.pictureHeldBy == nil && held.scene?.host == "paused",
                "\(String(describing: held.display?.pauseReasons)) \(String(describing: held.scene?.host))")
        // And on again: it plays on for its sound, picture held.
        #expect(try await agent.request(["unmute"]).reply.ok)
        (met, held) = try await agent.waitForStatus {
            $0.display?.pauseReasons == [] && $0.scene?.host == "running" && $0.display?.playback?.pictureHeldBy == ["whenFullscreen"]
        }
        #expect(met, "\(String(describing: held.display?.pauseReasons)) \(String(describing: held.display?.playback))")

        // Review of 1.1.0: at volume 0 nothing is heard either, so it is held as a whole; above 0
        // it plays on again with only its picture held.
        #expect(try await agent.request(["set-options", "volume=0"]).reply.ok)
        (met, held) = try await agent.waitForStatus { $0.display?.pauseReasons == ["fullscreen"] && $0.scene?.host == "paused" }
        #expect(met && held.display?.playback?.soundKeptBy == nil && held.display?.playback?.pictureHeldBy == nil
                    && held.scene?.pictureHeld == nil && held.wallpaper?.muted == false,
                "\(String(describing: held.display?.pauseReasons)) \(String(describing: held.scene?.host)) \(String(describing: held.display?.playback))")
        #expect(try await agent.request(["set-options", "volume=0.6"]).reply.ok)
        (met, held) = try await agent.waitForStatus {
            $0.display?.pauseReasons == [] && $0.scene?.host == "running" && $0.display?.playback?.pictureHeldBy == ["whenFullscreen"]
                && $0.scene?.pictureHeld == true
        }
        #expect(met && held.display?.playback?.soundKeptBy == ["whenFullscreen"],
                "\(String(describing: held.display?.pauseReasons)) \(String(describing: held.display?.playback))")
        #expect(await agent.control(["status"]).output.contains("rules: the sound plays on; only the picture is held (at most 10 frames a second) (whenFullscreen)"))

        // «Вывод звука» off silences every wallpaper: held as a whole as well.
        #expect(try await agent.request(["set-rules", "audioOutput=false"]).reply.ok)
        (met, held) = try await agent.waitForStatus { $0.display?.pauseReasons == ["fullscreen"] }
        #expect(met)
        #expect(try await agent.request(["set-rules", "audioOutput=null"]).reply.ok)
        (met, held) = try await agent.waitForStatus { $0.display?.pauseReasons == [] && $0.display?.playback?.pictureHeldBy == ["whenFullscreen"] }
        #expect(met)

        // The full screen ends: the picture is free and the scene draws at its own rate again.
        try agent.hook("conditions", ["fullscreen": false])
        (met, held) = try await agent.waitForStatus { $0.scene?.pictureHeld == nil && $0.scene?.frameRate == frameRate }
        #expect(met && held.display?.playback?.pictureHeldBy == nil, "\(String(describing: held.scene?.frameRate))")

        // `pause-picture` for the cover too: the covered scene plays on, its picture held.
        #expect(try await agent.request(["set-rules", "whenCovered=pause-picture"]).reply.ok)
        (met, held) = try await agent.waitForStatus { $0.display?.playback?.pictureHeldBy == ["whenCovered"] && $0.scene?.pictureHeld == true }
        #expect(met && held.display?.pauseReasons == [] && held.scene?.host == "running", "\(String(describing: held.display))")
        // The old spelling reads a picture held as held.
        #expect(held.reply.state.rules?.pauseWhenCovered == true)
        // `pause` still holds it as a whole, as before.
        #expect(try await agent.request(["set-rules", "whenCovered=pause"]).reply.ok)
        (met, held) = try await agent.waitForStatus { $0.display?.pauseReasons == ["occluded"] }
        #expect(met && held.scene?.host == "paused")
        try agent.hook("occlusion", ["covered": false])
        _ = try await plays(agent, scene)
        await agent.quit()
    }

    /// Review of 1.1.0: a web page under `pause-picture` plays on for its sound, but its picture is
    /// not held (WebKit slows a covered page by itself), so the state names the rule in
    /// `soundKeptBy` and reports no held picture. At volume 0 it is held as a whole. The page has
    /// no sound source: nothing is heard.
    @Test func aPageKeepsItsSoundWithoutAHeldPictureAndIsHeldAtVolumeZero() async throws {
        let agent = try sceneAgent()
        try await agent.start(["--no-restore"])
        let item = agent.runtime.appendingPathComponent("quiet-page", isDirectory: true)
        try FileManager.default.createDirectory(at: item, withIntermediateDirectories: true)
        try Data(#"{"type":"web","file":"index.html","title":"Quiet page"}"#.utf8).write(to: item.appendingPathComponent("project.json"))
        try Data("<!doctype html><html><body style=\"margin:0;background:#234\"></body></html>".utf8)
            .write(to: item.appendingPathComponent("index.html"))
        #expect(try await agent.request(["set", item.path, "--sound"]).reply.ok)
        #expect(try await agent.request(["set-options", "volume=0.5"]).reply.ok)
        var (met, answer) = try await agent.waitForStatus(timeout: 30) {
            $0.wallpaper?.source == item.path && $0.display?.playing == true && $0.wallpaper?.renderer?.web != nil
        }
        #expect(met, "it does not play: \(String(describing: answer.display))")

        try agent.hook("conditions", ["fullscreen": true])
        (met, answer) = try await agent.waitForStatus { $0.display?.playback?.soundKeptBy == ["whenFullscreen"] }
        #expect(met && answer.display?.pauseReasons == [] && answer.display?.playing == true, "\(String(describing: answer.display))")
        #expect(answer.display?.playback?.pictureHeldBy == nil, "a page's picture is not held: none is reported")
        let status = await agent.control(["status"]).output
        #expect(status.contains("rules: the sound plays on; the picture is not held, the wallpaper plays on as it is (whenFullscreen)"), "\(status)")
        #expect(agent.log.contains("the sound plays on (whenFullscreen); this renderer does not hold its picture"))

        // Volume 0: nothing to keep, held as a whole.
        #expect(try await agent.request(["set-options", "volume=0"]).reply.ok)
        (met, answer) = try await agent.waitForStatus { $0.display?.pauseReasons == ["fullscreen"] }
        #expect(met && answer.display?.playback?.soundKeptBy == nil && answer.display?.playback?.pictureHeldBy == nil,
                "\(String(describing: answer.display))")
        // A volume above 0 again: it plays on.
        #expect(try await agent.request(["set-options", "volume=0.5"]).reply.ok)
        (met, answer) = try await agent.waitForStatus { $0.display?.pauseReasons == [] && $0.display?.playback?.soundKeptBy == ["whenFullscreen"] }
        #expect(met, "\(String(describing: answer.display))")
        try agent.hook("conditions", ["fullscreen": false])
        (met, answer) = try await agent.waitForStatus { $0.display?.playback?.soundKeptBy == nil && $0.display?.playing == true }
        #expect(met)
        await agent.quit()
    }

    @Test func aSceneWithoutSoundIsHeldAsBefore() async throws {
        let agent = try sceneAgent()
        try await agent.start(["--no-restore"])
        // The pattern scene's description has no sound layer.
        let scene = try TestWallpapers.patternScene(in: agent.runtime)
        #expect(try await agent.request(["set", scene.path, "--sound"]).reply.ok)
        _ = try await plays(agent, scene)
        try agent.hook("conditions", ["fullscreen": true])
        var (met, held) = try await agent.waitForStatus { $0.display?.pauseReasons == ["fullscreen"] }
        #expect(met && held.display?.playback?.pictureHeldBy == nil && held.scene?.pictureHeld == nil && held.scene?.host == "paused",
                "\(String(describing: held.display)) ")
        try agent.hook("conditions", ["fullscreen": false])
        _ = try await plays(agent, scene)
        #expect(try await agent.request(["set-rules", "whenCovered=pause-picture"]).reply.ok)
        try agent.hook("occlusion", ["covered": true])
        (met, held) = try await agent.waitForStatus { $0.display?.pauseReasons == ["occluded"] }
        #expect(met && held.display?.playback?.pictureHeldBy == nil)
        try agent.hook("occlusion", ["covered": false])
        _ = try await plays(agent, scene)
        await agent.quit()
    }

    /// The owner's saved rules are moved to the defaults of 1.1.0 once; what he chooses
    /// afterwards is kept across restarts.
    @Test func theSavedRulesAreMovedToTheNewDefaultsOnce() async throws {
        let agent = try sceneAgent()
        let stateFile = agent.runtime.appendingPathComponent("agent-state.json")
        // A state file as 1.0.0 wrote it (rules of round 2, no mark), values invented.
        try Data(#"""
        {"version":1,"displays":{},"rules":{"onBattery":"keep","lowPowerMode":"keep","fps":24,"sceneScale":1,
         "pauseWhenCovered":true,"clicks":true,"audio":"on","whenFocused":"pause","whenCovered":"pause",
         "whenFullscreen":"stop","whenDisplayAsleep":"pause","audioOutput":true,"audioGain":80,"audioThreshold":0,
         "safeMode":true,"msaa":"x2","postprocessing":"enabled","shadows":"medium","volumetrics":"medium",
         "reflection":true,"textureResolution":"full"}}
        """#.utf8).write(to: stateFile)
        try await agent.start(["--no-restore"])
        var rules = try #require(try await agent.status().reply.state.rules)
        #expect(rules.whenFocused == .run && rules.whenCovered == .run && rules.whenFullscreen == .pausePicture)
        #expect(rules.fps == 24 && rules.audioGain == 80 && rules.msaa == .x2, "every other rule is kept")
        #expect(agent.log.contains("rules: moved once to the defaults of 1.1.0"))
        var saved = try PersistedState.load(from: stateFile)
        #expect(saved.soundRulesMigration == PersistedState.soundRulesMigrationMark && saved.rules == rules)

        // He chooses the old pause again; a restart keeps it.
        #expect(try await agent.request(["set-rules", "whenCovered=pause", "whenFullscreen=pause"]).reply.ok)
        await agent.quit()
        try await agent.start(["--no-restore"])
        rules = try #require(try await agent.status().reply.state.rules)
        #expect(rules.whenCovered == .pause && rules.whenFullscreen == .pause && rules.fps == 24, "moved once, not at every start")
        saved = try PersistedState.load(from: stateFile)
        #expect(saved.soundRulesMigration == PersistedState.soundRulesMigrationMark)
        await agent.quit()
    }
}
