import Foundation
import Testing
@testable import AgentCore

/// Regression tests for the review of increment 3, the parts that need no screen and no process:
/// the upper limit of the hold threshold, the memory limit of a scene host, and the capability
/// list of an agent that has no scene host.
@Suite("Review of increment 3: limits and capabilities")
struct ReviewThreeCoreTests {
    /// `--scene-idle 1e12` ended the agent with a fatal error the first time a scene was held
    /// (the value does not fit into the nanoseconds of a timer). It is refused now.
    @Test func aHoldThresholdOfMoreThanADayIsRefused() throws {
        #expect(SceneEngines.maximumIdleSeconds == 86_400)
        #expect(try AgentOptions.parse(["--scene-idle", "86400"]).sceneIdleSeconds == 86_400)
        for bad in ["86401", "1e12", "1.9e10", "1e300", "inf", "nan"] {
            #expect(throws: UsageError.self, "--scene-idle \(bad)") { try AgentOptions.parse(["--scene-idle", bad]) }
            guard case .failure(let error) = SceneEngines.idleSeconds(option: nil, environment: [SceneEngines.idleVariable: bad]) else {
                Issue.record("\(SceneEngines.idleVariable)=\(bad) was accepted")
                continue
            }
            #expect(error.description.contains("from 0.5 to 86400 (one day)") && error.description.contains(bad), "\(error)")
        }
        do {
            _ = try AgentOptions.parse(["--scene-idle", "1e12"])
        } catch let error as UsageError {
            #expect(error.description == "--scene-idle needs a number of seconds from 0.5 to 86400 (one day), not \"1e12\"")
        }
        // A value that did not come through the parser is refused at the same place.
        guard case .failure = SceneEngines.idleSeconds(option: 1e12, environment: [:]) else {
            Issue.record("an option value of 1e12 was accepted")
            return
        }
        #expect(try SceneEngines.idleSeconds(option: 86_400, environment: [:]).get() == 86_400)
        #expect(AgentOptions.usage.contains("86400"))
    }

    @Test func aSceneHostMayUseOneAndAHalfGigabytesUnlessSaidOtherwise() throws {
        #expect(SceneEngines.defaultMemoryLimitBytes == 1536 * 1_048_576)
        #expect(try SceneEngines.memoryLimitBytes(environment: [:]).get() == 1536 * 1_048_576)
        #expect(try SceneEngines.memoryLimitBytes(environment: [SceneEngines.memoryVariable: ""]).get() == 1536 * 1_048_576)
        #expect(try SceneEngines.memoryLimitBytes(environment: [SceneEngines.memoryVariable: "800"]).get() == 800 * 1_048_576)
        #expect(try SceneEngines.memoryLimitBytes(environment: [SceneEngines.memoryVariable: "64"]).get() == 64 * 1_048_576)
        for bad in ["0", "63", "-1", "lots", "1.5", "65537", "1e3"] {
            guard case .failure(let error) = SceneEngines.memoryLimitBytes(environment: [SceneEngines.memoryVariable: bad]) else {
                Issue.record("\(bad) was accepted")
                continue
            }
            #expect(error.description.contains("DRIFTGLASS_SCENE_MEMORY_MB") && error.description.contains("from 64 to 65536"), "\(error)")
        }
        let setup = SceneSetup(engine: "mirage", hostExecutable: URL(fileURLWithPath: "/h"), assets: URL(fileURLWithPath: "/a"),
                               cacheDirectory: URL(fileURLWithPath: "/c"), storageDirectory: URL(fileURLWithPath: "/s"), itemKey: "k")
        #expect(setup.memoryLimitBytes == SceneEngines.defaultMemoryLimitBytes)
        #expect(AgentOptions.usage.contains("DRIFTGLASS_SCENE_MEMORY_MB"))
    }

    /// `state.capabilities` is "what this agent really does": without a host executable every
    /// scene `set` answers `scene-host-missing`, so `scene` is not in the list.
    @Test func sceneIsACapabilityOnlyWithAHostToStart() throws {
        // (`other-audio` is announced only by a build whose probe passed: round 2 of 1.0.0.)
        let all = AgentCapability.allCases.map(\.rawValue).filter { ($0 != "other-audio" || AgentRules.otherAudioSupported)
            && ($0 != "hotkeys" || HotkeyProbe.passed) }
        #expect(AgentCapability.names(sceneHostAvailable: true) == all)
        var expected: [String] = ["video", "web", "set-properties", "mute", "error-codes", "restart-safe", "scene-engines", "options", "playlist",
                                  "rules", "clicks", "picture-check", "audio", "screensaver", "layout", "snapshot", "preset-files", "steam-row",
                                  "playlist-modes", "playback-rules"]
        if AgentRules.otherAudioSupported { expected.append("other-audio") }
        expected += ["quality", "stop-play", "catalogue", "app-rules"]
        if HotkeyProbe.passed { expected.append("hotkeys") }
        expected += ["profiles", "screensaver-displays", "image", "web-user-files", "reset-web-storage", "set-transition", "pause-picture"]
        #expect(AgentCapability.names(sceneHostAvailable: false) == expected)

        let scratch = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("dg-caps-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let hosts = scratch.appendingPathComponent("hosts", isDirectory: true)
        let bin = scratch.appendingPathComponent("bin", isDirectory: true)
        try FileManager.default.createDirectory(at: hosts, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let agent = bin.appendingPathComponent("driftglass-agent")
        func available(_ environment: [String: String] = [:]) -> Bool {
            SceneEngines.hostAvailable(environment: environment, agentExecutable: agent, hostsDirectory: hosts)
        }
        #expect(!available(), "no host anywhere")

        // A file that cannot be executed is not a host.
        let inHosts = hosts.appendingPathComponent("driftglass-scenehost-mirage")
        try Data("#!/bin/sh\n".utf8).write(to: inHosts)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: inHosts.path)
        #expect(!available())
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: inHosts.path)
        #expect(available(), "in <run-time directory>/hosts/")
        try FileManager.default.removeItem(at: inHosts)

        let nextToAgent = bin.appendingPathComponent("driftglass-scenehost-mirage")
        try Data("#!/bin/sh\n".utf8).write(to: nextToAgent)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: nextToAgent.path)
        #expect(available(), "next to the agent executable")
        // The same rules as a `set`: an engine that is not registered has no host, and a
        // variable that names something else than an executable wins over what is installed.
        #expect(!available([SceneEngines.engineVariable: "unreal"]))
        #expect(!available(["DRIFTGLASS_SCENEHOST_MIRAGE": scratch.appendingPathComponent("nothing").path]))
        try FileManager.default.removeItem(at: nextToAgent)
        #expect(!available())
        #expect(available(["DRIFTGLASS_SCENEHOST_MIRAGE": "/bin/sh"]), "named by the variable")
    }
}
