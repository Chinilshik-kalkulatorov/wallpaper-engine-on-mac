import Foundation
import Testing
@testable import AgentCore

/// Audio response through the agent process (docs/02-architecture.md, "Agent: audio
/// response"). Every agent here has a throw-away run-time directory, so the interlock keeps it
/// away from system sound: it never starts the audio helper and never makes macOS ask for
/// anything. It takes the synthetic tone of `DRIFTGLASS_TEST_AUDIO`, or no source at all.
///
/// Part of the one serialized suite of the clicks: the agents here show a web page in a
/// full-screen window at the hidden level, and a web page in a window that another agent's
/// window covers is no longer painted by WebKit, which made the pictures of the click tests
/// come back blank when the two ran side by side (measured: 2 runs of 3).
extension ClicksEndToEndTests {
    /// A web wallpaper whose page registers an audio listener.
    static func audioListeningPage(in folder: URL) throws -> URL {
        let item = folder.appendingPathComponent("listening-page", isDirectory: true)
        try FileManager.default.createDirectory(at: item, withIntermediateDirectories: true)
        try #"{"type":"web","file":"index.html","title":"Listening page"}"#.write(to: item.appendingPathComponent("project.json"),
                                                                                 atomically: true, encoding: .utf8)
        try """
        <!doctype html><html><body style="margin:0;background:#123"><script>
        window.calls = 0;
        window.wallpaperRegisterAudioListener(function (values) { window.calls += 1; });
        </script></body></html>
        """.write(to: item.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
        return item
    }

    func audioAgent(_ extra: [String: String] = [:]) throws -> TestAgent {
        try TestAgent(environment: ["DRIFTGLASS_TEST_HOOKS": "1", "DRIFTGLASS_TEST_POWER": "ac"].merging(extra) { $1 })
    }

    /// The safety interlock: an agent whose run-time directory is not the application's own has
    /// no source, never starts the helper (no helper process, no control file, nothing in the
    /// log) and refuses `audio-permission` without asking anything.
    @Test func anAgentWithAThrowAwayDirectoryNeverTouchesSystemSound() async throws {
        let agent = try audioAgent()
        try await agent.start(["--no-restore"])
        defer { Task { await agent.quit() } }
        let item = try Self.audioListeningPage(in: agent.runtime)
        let set = try await agent.request(["set", item.path])
        #expect(set.reply.ok, "\(set.reply.error ?? "")")
        #expect(set.reply.state.capabilities?.contains("audio") == true)
        let (met, answer) = try await agent.waitForStatus { $0.wallpaper?.readsAudio == true }
        #expect(met, "the page registered a listener")
        let audio = try #require(answer.reply.state.audio)
        #expect(audio.source == "none" && audio.helper == "not-running" && audio.helperPid == nil && !audio.capturing)
        #expect(audio.permission == "unknown" && audio.rule == "on")
        #expect(audio.demand == [try #require(answer.display?.id)], "the display asks; there is just nothing to give it")
        #expect(audio.summary == .noSource)

        let permission = try await agent.request(["audio-permission"])
        #expect(!permission.reply.ok && permission.reply.code == "audio-unavailable")
        #expect(permission.reply.error?.contains("does not touch system sound") == true)

        try await Task.sleep(nanoseconds: 1_500_000_000)
        #expect(!FileManager.default.fileExists(atPath: agent.runtime.appendingPathComponent("audio").path),
                "no control file, no ring, nothing for a helper")
        let log = agent.log
        #expect(log.contains("does not touch system sound"), "the log says so")
        #expect(!log.contains("starting the audio helper"), "the helper was never started")
        let status = await agent.control(["status"])
        #expect(status.output.contains("audio: a wallpaper listens, but this agent has no source of sound"), "\(status.output)")
        await agent.quit()
    }

    /// The synthetic tone written by the agent itself: demand from the listening page, capture
    /// with the level of the tone, the 3 s grace after a pause, the rule off from the menu.
    @Test func theSyntheticToneFollowsDemandThePauseAndTheRule() async throws {
        let agent = try audioAgent(["DRIFTGLASS_TEST_AUDIO": "tone:760@-6"])
        try await agent.start(["--no-restore"])
        defer { Task { await agent.quit() } }
        let item = try Self.audioListeningPage(in: agent.runtime)
        // Before anything asks: nothing captured.
        var audio = try #require(try await agent.status().reply.state.audio)
        #expect(audio.source == "test-tone" && !audio.capturing && audio.demand.isEmpty && !audio.wanted)
        let set = try await agent.request(["set", item.path])
        #expect(set.reply.ok, "\(set.reply.error ?? "")")
        var (met, answer) = try await agent.waitForStatus { ($0.reply.state.audio?.capturing ?? false) && ($0.reply.state.audio?.level ?? 0) > 0.7 }
        audio = try #require(answer.reply.state.audio)
        #expect(met, "\(audio)")
        #expect(answer.wallpaper?.readsAudio == true && audio.sampleRate == 48_000 && audio.channels == 2 && audio.level < 1.1)
        #expect(audio.helper == "not-running" && audio.permission == "unknown")
        (met, answer) = try await agent.waitForStatus { ($0.reply.state.audio?.deliveries ?? 0) > 20 }
        #expect(met, "the page's listener is served: \(String(describing: answer.reply.state.audio))")
        let words = await agent.control(["status"])
        #expect(words.output.contains("audio: listening; source test-tone"), "\(words.output)")

        // A pause ends the demand; capture goes on for the grace of 3 s, then stops.
        _ = try await agent.request(["pause"])
        answer = try await agent.status()
        #expect(answer.reply.state.audio?.demand.isEmpty == true && answer.reply.state.audio?.wanted == true)
        (met, answer) = try await agent.waitForStatus(timeout: 8) { $0.reply.state.audio?.wanted == false }
        #expect(met && answer.reply.state.audio?.capturing == false, "\(String(describing: answer.reply.state.audio))")
        _ = try await agent.request(["resume"])
        (met, _) = try await agent.waitForStatus { $0.reply.state.audio?.capturing == true }
        #expect(met, "playing again: capture again")

        // The menu (Wallpaper Engine's since increment 11) has no switch for it; its grey line
        // says in its tooltip what audio response does. The rule turns it off at once.
        let menu = try agent.hook("menu")
        let entries = (menu["menu"] as? [[String: Any]]) ?? []
        #expect((entries.first?["detail"] as? String)?.contains("Звук: слушаю") == true, "\(entries.first ?? [:])")
        #expect(!entries.contains { ($0["action"] as? String)?.hasPrefix("audio-") == true })
        _ = try await agent.request(["set-rules", "audio=off"])
        answer = try await agent.status()
        #expect(answer.reply.state.rules?.audio == .off && answer.reply.state.audio?.rule == "off")
        #expect(answer.reply.state.audio?.capturing == false && answer.reply.state.audio?.wanted == false)
        // Saved with the rules, and back on through set-rules.
        let state = try String(contentsOf: agent.runtime.appendingPathComponent("agent-state.json"), encoding: .utf8)
        #expect(state.contains("\"audio\" : \"off\""), "\(state)")
        let on = try await agent.request(["set-rules", "audio=on"])
        #expect(on.reply.ok && on.reply.state.rules?.audio == .on)
        (met, _) = try await agent.waitForStatus { $0.reply.state.audio?.capturing == true }
        #expect(met)
        // The helper was never started.
        #expect(!agent.log.contains("starting the audio helper"))
        await agent.quit()
    }

    /// The scene side through the agent: the agent makes the ring (0600) and writes the tone into
    /// it, the test host (which says it reads sound) is told the ring before its load and again
    /// when capture starts, the demand comes from the host's `readsAudio`, and the status proves
    /// that the scene hears the tone. The rule off tells the host: silence.
    @Test func aSceneThatReadsSoundHearsTheAgentsRing() async throws {
        let agent = try agent(["DRIFTGLASS_TEST_AUDIO": "tone:760@-6", "DRIFTGLASS_TEST_SCENEHOST_ARGS": "--reads-audio"])
        try await agent.start(["--no-restore"])
        defer { Task { await agent.quit() } }
        let ring = agent.runtime.appendingPathComponent("audio/pcm.ring")
        let item = try TestWallpapers.patternScene(in: agent.runtime)
        let set = try await agent.request(["set", item.path])
        #expect(set.reply.ok, "\(set.reply.error ?? "")")
        var (met, answer) = try await agent.waitForStatus(timeout: 20) { $0.scene?.hearsSound == true }
        var scene = try #require(answer.scene)
        #expect(met, "\(scene)")
        #expect(scene.readsAudio == true && scene.audioFeed == "sound" && (scene.audioFrames ?? 0) > 4800 && (scene.audioPeak ?? 0) > 0.4,
                "\(scene)")
        let audio = try #require(answer.reply.state.audio)
        let display = try #require(answer.display?.id)
        #expect(audio.capturing && audio.demand == [display] && (audio.ring ?? "").hasSuffix(agent.runtime.lastPathComponent + "/audio/pcm.ring"),
                "\(audio)")
        #expect(answer.wallpaper?.readsAudio == true)
        let attributes = try FileManager.default.attributesOfItem(atPath: ring.path)
        #expect((attributes[.posixPermissions] as? Int) == 0o600, "the ring is the owner's only")
        #expect(((attributes[.size] as? Int) ?? 0) == 4096 + 65_536 * 8, "SceneHostKit's layout")
        let words = await agent.control(["status"])
        #expect(words.output.contains("sound: the scene reads the spectrum and HEARS SOUND; host told: sound"), "\(words.output)")

        // The rule off: the host is told silence, the scene stops hearing.
        let off = try await agent.request(["set-rules", "audio=off"])
        #expect(off.reply.ok)
        (met, answer) = try await agent.waitForStatus(timeout: 10) { $0.scene?.audioFeed == "silence" && $0.scene?.hearsSound == false }
        scene = try #require(answer.scene)
        #expect(met, "\(scene)")
        #expect(answer.reply.state.audio?.capturing == false)
        #expect(!agent.log.contains("starting the audio helper"))
        await agent.quit()
    }
}
