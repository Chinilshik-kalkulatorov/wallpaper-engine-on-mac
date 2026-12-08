import Foundation
import Testing
@testable import AgentCore

/// The parts of audio response the control socket carries (docs/02-architecture.md, "Agent:
/// audio response"): the rule, the request, `state.audio`, the menu, the client.
@Suite("Audio response: rule, request, status, menu, client")
struct AudioResponseTests {
    @Test func theRuleAudioIsOnByDefaultSavedAndReported() throws {
        #expect(AgentRules().audio == .on && AgentRules.names.contains("audio"))
        let object = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(AgentRules())) as? [String: Any])
        #expect(object["audio"] as? String == "on")
        // What an agent of increment 5 saved has no such name: the default.
        let old = try JSONDecoder().decode(AgentRules.self, from: Data(#"{"fps":24,"clicks":false}"#.utf8))
        #expect(old.audio == .on && !old.clicks)
        let off = try JSONDecoder().decode(AgentRules.self, from: Data(#"{"audio":"off"}"#.utf8))
        #expect(off.audio == .off)
        #expect(try JSONDecoder().decode(AgentRules.self, from: Data(#"{"audio":"loud"}"#.utf8)).audio == .on)
    }

    @Test func setRulesTakesOnAndOff() throws {
        #expect(try RuleChanges.parse(["audio": "off"]).get() == RuleChanges(audio: .off))
        #expect(try RuleChanges.parse(["audio": true]).get() == RuleChanges(audio: .on), "true and false are taken too")
        #expect(try RuleChanges.parse(["audio": NSNull()]).get().resets == ["audio"])
        guard case .failure(let failure) = RuleChanges.parse(["audio": "maybe"]) else {
            Issue.record("a wrong value was taken")
            return
        }
        #expect(failure.code == .invalidProperty && failure.message.contains("on or off"))
        let rules = RuleChanges(audio: .off).applied(to: AgentRules())
        #expect(rules.audio == .off && rules.differences(from: AgentRules()) == ["audio"])
        #expect(RuleChanges(resets: ["audio"]).applied(to: rules).audio == .on)
        #expect(RuleChanges(audio: .off).jsonObject["audio"] as? String == "off")
        let request = try ControlRequest.parse(line: #"{"request":"set-rules","rules":{"audio":"off"}}"#).get()
        #expect(request == .setRules(rules: RuleChanges(audio: .off)))
    }

    @Test func theRequestAudioPermissionExists() throws {
        #expect(try ControlRequest.parse(line: #"{"request":"audio-permission"}"#).get() == .audioPermission)
        #expect(ControlRequest.audioPermission.encodedLine() == #"{"request":"audio-permission"}"#)
        #expect(AgentCapability.audio.rawValue == "audio" && AgentCapability.allCases.contains(.audio))
        #expect(ErrorCode.audioUnavailable.rawValue == "audio-unavailable")
    }

    @Test func theClientSendsItAndSetRulesAudio() throws {
        let parse = { (arguments: [String]) in try ClientInvocation.parse(arguments, currentDirectory: "/", home: "/Users/x") }
        let invocation = try parse(["audio-permission"])
        #expect(invocation.action == .request(.audioPermission) && invocation.effectiveTimeout == 320)
        #expect(throws: UsageError.self) { try parse(["audio-permission", "now"]) }
        #expect(try parse(["set-rules", "audio=off"]).action == .request(.setRules(rules: RuleChanges(audio: .off))))
        #expect(throws: UsageError.self) { try parse(["set-rules", "audio=loud"]) }
        #expect(ClientInvocation.usage.contains("audio-permission") && ClientInvocation.usage.contains("audio=on|off"))
    }

    static func status(rule: String = "on", permission: String = "unknown", source: String = "system", capturing: Bool = false,
                       helper: String = "not-running", demand: [UInt32] = [], wanted: Bool = false) -> AudioStatus {
        AudioStatus(rule: rule, permission: permission, source: source, capturing: capturing, helper: helper, demand: demand, wanted: wanted)
    }

    @Test func theStateComesToOneSummary() {
        #expect(Self.status(rule: "off", capturing: true).summary == .off)
        #expect(Self.status(permission: "denied", demand: [1]).summary == .noPermission)
        #expect(Self.status(permission: "granted", capturing: true, helper: "running", demand: [1]).summary == .listening)
        #expect(Self.status(source: "test-tone", capturing: true, demand: [1]).summary == .listening)
        #expect(Self.status().summary == .nobodyListens)
        #expect(Self.status(source: "none", demand: [1]).summary == .noSource)
        #expect(Self.status(source: "none").summary == .nobodyListens)
        #expect(Self.status(permission: "not-determined", helper: "running", demand: [1], wanted: true).summary == .waitingForPermission)
        #expect(Self.status(helper: "failed", demand: [1], wanted: true).summary == .failed)
    }

    @Test func stateAudioIsEncodedWithTheContractNames() throws {
        var audio = Self.status(permission: "granted", capturing: true, helper: "running", demand: [3], wanted: true)
        audio.helperPid = 812
        audio.sampleRate = 48_000
        audio.channels = 2
        audio.level = 0.7
        let state = AgentState(pid: 1, level: "desktop", levelValue: 0, displays: [],
                               process: ProcessStats(footprintBytes: 0, cpuSeconds: 0, uptimeSeconds: 0), audio: audio)
        let object = try #require(try JSONSerialization.jsonObject(with: Data(ControlReply(failure: nil, state: state).encodedLine().utf8)) as? [String: Any])
        let block = try #require((object["state"] as? [String: Any])?["audio"] as? [String: Any])
        for name in ["rule", "permission", "source", "capturing", "helper", "helperPid", "sampleRate", "channels", "level", "demand", "rebuilds"] {
            #expect(block[name] != nil, "\(name)")
        }
        #expect(block["helper"] as? String == "running" && block["demand"] as? [Int] == [3])
        let back = try ControlReply.decode(line: ControlReply(failure: nil, state: state).encodedLine())
        #expect(back.state.audio == audio)
        // A wallpaper says whether it reads sound.
        var wallpaper = WallpaperState(source: "/x", kind: "web", title: "t", media: "/x/i.html", playbackFile: "/x/i.html", remuxed: false,
                                       muted: true, codec: "", videoWidth: 0, videoHeight: 0, frameRate: 0, duration: 0, position: 0,
                                       loopCount: 0)
        wallpaper.readsAudio = true
        let encoded = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(wallpaper)) as? [String: Any])
        #expect(encoded["readsAudio"] as? Bool == true)
    }

    /// Increment 11: the menu is Wallpaper Engine's and has no switch for audio response (it
    /// is in the window); what audio response does is said in the tooltip of the grey line.
    @Test func theMenuSaysWhatAudioResponseDoesInTheTooltipOfItsStateLine() {
        func entries(_ audio: AudioStatus?) -> [MenuEntry] {
            let state = AgentState(pid: 1, level: "desktop", levelValue: 0, displays: [],
                                   process: ProcessStats(footprintBytes: 0, cpuSeconds: 0, uptimeSeconds: 0), audio: audio)
            return StatusMenu.entries(state: state, appBundle: nil)
        }
        #expect(entries(nil)[0].detail == nil, "an agent without audio response and without a display has nothing to add")
        let on = entries(Self.status(permission: "granted", capturing: true, helper: "running", demand: [1]))
        #expect(on[0].detail == "Звук: слушаю")
        #expect(!on.contains { $0.action == "audio-off" || $0.action == "audio-on" }, "no switch in the menu")
        #expect(entries(Self.status(rule: "off"))[0].detail == "Звук: выключено")
        var failed = Self.status(helper: "failed", demand: [1], wanted: true)
        failed.lastError = "[start-failed] the audio helper could not be started"
        let line = entries(failed)[0].detail ?? ""
        #expect(line.hasPrefix("Звук: не удалось начать захват") && line.contains("start-failed"), "\(line)")
        #expect(MenuText.audio(.waitingForPermission) == "Звук: ждёт разрешения")
        #expect(MenuText.audio(.nobodyListens) == "Звук: никакие обои сейчас не слушают")
    }
}
