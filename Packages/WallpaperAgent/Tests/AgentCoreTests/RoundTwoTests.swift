import Foundation
import Testing
@testable import AgentCore

/// Round 2 of 1.0.0 without a screen (docs/02-architecture.md, "Increment 11 contract", round 2):
/// the playback rules and the quality rules, the latch of a mute by rule, the playlist modes,
/// the new options and where they put the picture, the catalogue file, and what a preset's
/// values become. Clocks are readings the tests make up.
@Suite("Round 2: rules")
struct RoundTwoRuleTests {
    static func changes(_ object: [String: Any]) -> Result<RuleChanges, Failure> { RuleChanges.parse(object) }

    @Test func everyNewRuleHasItsDefaultAndIsInTheState() throws {
        let rules = AgentRules()
        // 1.1.0 (contract rule 3): another application focused or covering: run; full screen:
        // the picture pauses, the sound plays on.
        #expect(rules.whenFocused == .run && rules.whenCovered == .run && rules.whenFullscreen == .pausePicture)
        #expect(rules.whenOtherAudio == .run && rules.whenDisplayAsleep == .pause)
        #expect(rules.onBattery == .keep && rules.lowPowerMode == .keep)
        #expect(rules.audioOutput && rules.audioGain == 50 && rules.audioThreshold == 0 && rules.safeMode)
        #expect(rules.quality == SceneQualitySettings(msaa: .none, postprocessing: .enabled, shadows: .medium, volumetrics: .medium, reflection: true))
        #expect(rules.textureResolution == .full && rules.effectiveSceneScale == 1)
        let object = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(rules)) as? [String: Any])
        var expected = Set(AgentRules.names)
        if !AgentRules.otherAudioSupported { expected.remove("whenOtherAudio") }
        #expect(Set(object.keys) == expected, "every name is present: \(object.keys.sorted())")
        #expect(object["pauseWhenCovered"] as? Bool == false, "the old name stays for one more version")
        #expect(object["whenCovered"] as? String == "run" && object["whenFullscreen"] as? String == "pause-picture"
                && object["msaa"] as? String == "none")
        #expect(AgentRules.otherAudioSupported == OtherAudioProbe.passed)
        #expect((object["whenOtherAudio"] != nil) == AgentRules.otherAudioSupported)
    }

    @Test func theRulesTakeTheirValuesAndRefuseOthers() throws {
        func code(_ object: [String: Any]) -> String {
            switch Self.changes(object) {
            case .success: return "ok"
            case .failure(let failure): return failure.code.rawValue
            }
        }
        for action in ["run", "mute", "pause"] { #expect(code(["whenFocused": action]) == "ok") }
        #expect(code(["whenFocused": "stop"]) == "invalid-property", "«Другое приложение выбрано» has no stop")
        #expect(code(["whenFocused": "pause-picture"]) == "invalid-property", "pause-picture is for the cover and the full screen")
        for action in ["run", "mute", "pause-picture", "pause", "stop"] {
            #expect(code(["whenCovered": action]) == "ok" && code(["whenFullscreen": action]) == "ok")
        }
        #expect(code(["whenDisplayAsleep": "pause"]) == "ok" && code(["whenDisplayAsleep": "stop"]) == "ok")
        #expect(code(["whenDisplayAsleep": "run"]) == "invalid-property" && code(["whenDisplayAsleep": "mute"]) == "invalid-property")
        #expect(code(["onBattery": "stop", "lowPowerMode": "stop"]) == "ok" && code(["onBattery": "mute"]) == "invalid-property")
        #expect(code(["audioOutput": false, "safeMode": false, "reflection": false]) == "ok")
        #expect(code(["audioOutput": "no"]) == "invalid-property" && code(["safeMode": 1]) == "invalid-property")
        #expect(code(["audioGain": 0]) == "ok" && code(["audioGain": 200]) == "ok")
        #expect(code(["audioGain": 201]) == "invalid-property" && code(["audioGain": 1.5]) == "invalid-property")
        #expect(code(["audioThreshold": 0]) == "ok" && code(["audioThreshold": 10]) == "ok" && code(["audioThreshold": 2.5]) == "ok")
        #expect(code(["audioThreshold": 11]) == "invalid-property" && code(["audioThreshold": -1]) == "invalid-property")
        for value in ["none", "x2", "x4", "x8"] { #expect(code(["msaa": value]) == "ok") }
        #expect(code(["msaa": "x16"]) == "invalid-property" && code(["msaa": 4]) == "invalid-property")
        for value in ["disabled", "enabled", "ultra"] { #expect(code(["postprocessing": value]) == "ok") }
        #expect(code(["postprocessing": "displayhdr"]) == "invalid-property")
        for value in ["disabled", "low", "medium", "high", "ultra"] {
            #expect(code(["shadows": value]) == "ok" && code(["volumetrics": value]) == "ok")
        }
        #expect(code(["shadows": "off"]) == "invalid-property")
        #expect(code(["textureResolution": "half"]) == "ok" && code(["textureResolution": "quarter"]) == "invalid-property")
        #expect(code(["whenOtherAudio": "mute"]) == (AgentRules.otherAudioSupported ? "ok" : "bad-request"),
                "a build without the rule does not know its name")
        if AgentRules.otherAudioSupported { #expect(code(["whenOtherAudio": "stop"]) == "invalid-property") }
        #expect(code(["whenEverything": "run"]) == "bad-request")

        let applied = try Self.changes(["whenFocused": "mute", "whenCovered": "stop", "onBattery": "stop", "audioGain": 120,
                                        "audioThreshold": 3, "safeMode": false, "msaa": "x4", "shadows": "high",
                                        "textureResolution": "half", "sceneScale": 0.5]).get().applied(to: AgentRules())
        #expect(applied.whenFocused == .mute && applied.whenCovered == .stop && applied.onBattery == .stop)
        #expect(applied.audioGain == 120 && applied.audioThreshold == 3 && !applied.safeMode)
        #expect(applied.msaa == .x4 && applied.shadows == .high && applied.quality.msaa.samples == 4)
        #expect(applied.effectiveSceneScale == 0.25, "the rule sceneScale times what textureResolution stands for")
        #expect(applied.differences(from: AgentRules()) == ["onBattery", "sceneScale", "whenFocused", "whenCovered", "audioGain",
                                                            "audioThreshold", "safeMode", "msaa", "shadows", "textureResolution"])
        // null puts a rule back.
        let back = try Self.changes(["whenCovered": NSNull(), "msaa": NSNull(), "safeMode": NSNull()]).get().applied(to: applied)
        #expect(back.whenCovered == .run && back.msaa == .none && back.safeMode)
    }

    @Test func pauseWhenCoveredIsReadAsWhenCoveredForOneMoreVersion() throws {
        var rules = try Self.changes(["pauseWhenCovered": false]).get().applied(to: AgentRules())
        #expect(rules.whenCovered == .run && !rules.pauseWhenCovered)
        rules = try Self.changes(["pauseWhenCovered": true]).get().applied(to: rules)
        #expect(rules.whenCovered == .pause && rules.pauseWhenCovered)
        // Both given: the new name wins.
        rules = try Self.changes(["pauseWhenCovered": false, "whenCovered": "stop"]).get().applied(to: rules)
        #expect(rules.whenCovered == .stop && rules.pauseWhenCovered, "stop holds a covered wallpaper too")
        #expect(AgentRules(whenCovered: .mute).pauseWhenCovered == false, "muted, and it plays on")
        // A file of an agent before round 2.
        let old = try JSONDecoder().decode(AgentRules.self, from: Data(#"{"onBattery":"pause","fps":24,"pauseWhenCovered":false,"clicks":true}"#.utf8))
        #expect(old.whenCovered == .run && old.onBattery == .pause && old.fps == 24 && old.whenFullscreen == .pausePicture && old.msaa == .none)
        // A value a rule does not take in a damaged file keeps the default.
        let damaged = try JSONDecoder().decode(AgentRules.self, from: Data(#"{"whenFocused":"stop","whenDisplayAsleep":"run","audioGain":999}"#.utf8))
        #expect(damaged.whenFocused == .run && damaged.whenDisplayAsleep == .pause && damaged.audioGain == 50)
        // What is saved comes back the same.
        let custom = AgentRules(onBattery: .stop, whenFocused: .pause, whenCovered: .mute, whenFullscreen: .stop, whenDisplayAsleep: .stop,
                                audioOutput: false, audioGain: 150, audioThreshold: 2, safeMode: false,
                                quality: SceneQualitySettings(msaa: .x8, postprocessing: .ultra, shadows: .ultra, volumetrics: .low, reflection: false),
                                textureResolution: .half)
        #expect(try JSONDecoder().decode(AgentRules.self, from: JSONEncoder().encode(custom)) == custom)
    }

    @Test func theRulesDecideWhatHoldsMutesAndStops() {
        let power = PowerState()
        func outcome(_ rules: AgentRules, _ display: DisplayConditions, power: PowerState = power, open: Bool = false) -> RuleOutcome {
            PlaybackRules.outcome(rules: rules, display: display, power: power, windowAppOpen: open)
        }
        // The defaults (1.1.0): a covered window plays on, focus does nothing, and a full-screen
        // application holds a wallpaper that plays no sound (`pause-picture`; `audible` false).
        var result = outcome(AgentRules(), DisplayConditions(focused: true, covered: true, fullscreen: true, otherAudio: true))
        #expect(result.holds == [.fullscreen] && !result.mutes && !result.stops && result.pictureHeldBy.isEmpty)
        #expect(outcome(AgentRules(), DisplayConditions()) == RuleOutcome())
        // Each rule with each action.
        result = outcome(AgentRules(whenFocused: .pause), DisplayConditions(focused: true))
        #expect(result.holds == [.appFocused] && result.mutedBy.isEmpty)
        result = outcome(AgentRules(whenFocused: .mute, whenCovered: .mute, whenFullscreen: .mute),
                         DisplayConditions(focused: true, covered: true, fullscreen: true))
        #expect(result.holds.isEmpty && result.mutedBy == ["whenFocused", "whenCovered", "whenFullscreen"])
        result = outcome(AgentRules(whenCovered: .stop, whenFullscreen: .stop), DisplayConditions(covered: true, fullscreen: true))
        #expect(result.holds == [.occluded, .fullscreen] && result.stoppedBy == ["whenCovered", "whenFullscreen"] && result.stopHeldBack.isEmpty)
        result = outcome(AgentRules(whenCovered: .run, whenFullscreen: .run), DisplayConditions(covered: true, fullscreen: true))
        #expect(result == RuleOutcome())
        result = outcome(AgentRules(whenDisplayAsleep: .stop), DisplayConditions(displayAsleep: true))
        #expect(result.holds == [.displayAsleep] && result.stoppedBy == ["whenDisplayAsleep"])
        #expect(outcome(AgentRules(), DisplayConditions(displayAsleep: true)).stoppedBy.isEmpty, "pause, the default, unloads nothing")
        result = outcome(AgentRules(onBattery: .stop, lowPowerMode: .pause), DisplayConditions(), power: PowerState(onBattery: true, lowPowerMode: true))
        #expect(result.holds == [.battery, .lowPower] && result.stoppedBy == ["onBattery"])
        #expect(AgentRules(onBattery: .stop).powerReasons(PowerState(onBattery: true)) == [.battery], "stop holds as pause does")
        if AgentRules.otherAudioSupported {
            #expect(outcome(AgentRules(whenOtherAudio: .mute), DisplayConditions(otherAudio: true)).mutedBy == ["whenOtherAudio"])
            #expect(outcome(AgentRules(whenOtherAudio: .pause), DisplayConditions(otherAudio: true)).holds == [.otherAudio])
        }
        // «Stop is off while the window app is open»: the wallpaper is held, nothing is unloaded.
        result = outcome(AgentRules(onBattery: .stop, whenCovered: .stop), DisplayConditions(covered: true),
                         power: PowerState(onBattery: true), open: true)
        #expect(result.holds == [.battery, .occluded] && result.stoppedBy.isEmpty && result.stopHeldBack == ["onBattery", "whenCovered"])
        #expect(PlaybackRules.readsWindows(AgentRules()) && !PlaybackRules.readsWindows(AgentRules(whenFullscreen: .run)))
        #expect(!PlaybackRules.readsOtherAudio(AgentRules()))
        #expect(PlaybackRules.readsOtherAudio(AgentRules(whenOtherAudio: .mute)) == AgentRules.otherAudioSupported)
    }

    @Test func aMuteByRuleIsTakenBackFiveSecondsAfterItsConditionEnded() {
        var latch = RuleMuteLatch()
        #expect(latch.update(wanted: false, now: 100) == nil && !latch.muted)
        #expect(latch.update(wanted: true, now: 100) == nil && latch.muted, "on at once")
        #expect(latch.update(wanted: true, now: 130) == nil && latch.muted)
        // The condition ends at 140: the sound comes back at 145.
        #expect(near(latch.update(wanted: false, now: 140), 5) && latch.muted && latch.releaseAt == 145)
        #expect(near(latch.update(wanted: false, now: 143), 2) && latch.muted, "the 5 s do not start again at each look")
        #expect(near(latch.update(wanted: false, now: 144.9), 0.1) && latch.muted)
        #expect(latch.update(wanted: false, now: 145) == nil && !latch.muted)
        // A condition that comes back within the 5 s keeps the mute and the count starts anew.
        _ = latch.update(wanted: true, now: 200)
        _ = latch.update(wanted: false, now: 201)
        #expect(latch.update(wanted: true, now: 203) == nil && latch.muted && latch.releaseAt == nil)
        #expect(near(latch.update(wanted: false, now: 210), 5))
        #expect(latch.update(wanted: false, now: 214.5) != nil && latch.muted)
        #expect(latch.update(wanted: false, now: 215.2) == nil && !latch.muted)
        #expect(RuleMuteLatch.restoreDelay == 5)
        latch = RuleMuteLatch()
        _ = latch.update(wanted: true, now: 1)
        latch.reset()
        #expect(!latch.muted)
    }

    @Test func focusAndFullScreenAreReadFromTheWindowList() {
        let display = CGRect(x: 0, y: 0, width: 1470, height: 956)
        func window(_ number: Int, _ owner: String, _ bounds: CGRect, layer: Int = 0, alpha: Double = 1) -> ScreenWindow {
            ScreenWindow(number: number, owner: owner, layer: layer, bounds: bounds, alpha: alpha)
        }
        let browser = window(10, "org.example.browser", CGRect(x: 100, y: 80, width: 900, height: 700))
        let zoomed = window(11, "org.example.editor", CGRect(x: 0, y: 33, width: 1470, height: 923))
        let full = window(12, "org.example.player", display)
        let menuBar = window(13, "com.apple.controlcenter", CGRect(x: 0, y: 0, width: 1470, height: 33), layer: 25)
        let wallpaper = window(14, "driftglass-agent", display, layer: -2_147_483_623)
        let own = window(15, PlaybackRules.windowApplication, display)
        // Focus: another application in front with a window on the display.
        #expect(PlaybackRules.focused(frontmost: "org.example.browser", windows: [browser, wallpaper], displayBounds: display))
        #expect(!PlaybackRules.focused(frontmost: "com.apple.finder", windows: [browser, wallpaper], displayBounds: display), "the desktop itself")
        #expect(!PlaybackRules.focused(frontmost: PlaybackRules.windowApplication, windows: [own], displayBounds: display), "the program's own window")
        #expect(!PlaybackRules.focused(frontmost: nil, windows: [browser], displayBounds: display))
        #expect(!PlaybackRules.focused(frontmost: "org.example.browser", windows: [wallpaper, menuBar], displayBounds: display),
                "in front without a window: the desktop is what is seen")
        #expect(!PlaybackRules.focused(frontmost: "org.example.browser", windows: [browser], displayBounds: display.offsetBy(dx: 1470, dy: 0)),
                "its window is on another display")
        // Full screen: from edge to edge, the place of the menu bar included.
        #expect(PlaybackRules.fullscreen(windows: [full, wallpaper], displayBounds: display))
        #expect(!PlaybackRules.fullscreen(windows: [zoomed, browser, menuBar, wallpaper], displayBounds: display), "a zoomed window leaves the menu bar")
        #expect(!PlaybackRules.fullscreen(windows: [wallpaper], displayBounds: display), "the wallpaper window is no normal window")
        #expect(!PlaybackRules.fullscreen(windows: [full], displayBounds: display, own: [12]))
        #expect(!PlaybackRules.fullscreen(windows: [own], displayBounds: display), "the program's own window does not count")
        #expect(!PlaybackRules.fullscreen(windows: [window(16, "org.example.ghost", display, alpha: 0)], displayBounds: display))
        #expect(!PlaybackRules.fullscreen(windows: [full], displayBounds: display.offsetBy(dx: 1470, dy: 0)))
    }

    @Test func othersPlayWhenAProcessThatIsNotTheAgentsOwnRunsOutput() {
        #expect(!OtherAudioProbe.othersPlay(playing: [], own: [10]))
        #expect(!OtherAudioProbe.othersPlay(playing: [10, 11], own: [10, 11, 12]), "the agent, its hosts and its pages' helpers")
        #expect(OtherAudioProbe.othersPlay(playing: [10, 99], own: [10, 11]))
        #expect(!OtherAudioProbe.othersPlay(playing: [0, -1], own: []))
    }

    @Test func thePolicyKnowsTheNewReasonsAndStopPlayback() {
        var policy = PausePolicy()
        #expect(policy.handle(.rule(.appFocused, holds: true)) == .pause && policy.keepsPicture, "the desktop is still seen")
        #expect(policy.handle(.rule(.fullscreen, holds: true)) == nil && !policy.keepsPicture)
        #expect(policy.handle(.rule(.appFocused, holds: false)) == nil)
        #expect(policy.handle(.rule(.fullscreen, holds: false)) == .play)
        #expect(policy.handle(.rule(.occluded, holds: true)) == nil && policy.shouldPlay, "only the rules' own reasons are taken")
        #expect(policy.handle(.userStop) == .pause && policy.reasons == [.stopped] && !policy.keepsPicture)
        #expect(policy.handle(.userPause) == nil)
        #expect(policy.handle(.userResume) == nil && policy.reasons == [.stopped], "resume ends a pause, not a stop")
        _ = policy.handle(.userPause)
        #expect(policy.handle(.userPlay) == .play && policy.reasons.isEmpty, "play ends both")
        #expect(policy.orderedReasons.isEmpty)
        #expect(PauseReason.appFocused.rawValue == "app-focused" && PauseReason.otherAudio.rawValue == "other-audio"
            && PauseReason.fullscreen.rawValue == "fullscreen" && PauseReason.stopped.rawValue == "stopped")

        // A `set` of the owner ends a stop as it ends a pause; a restore does not.
        var director = PlaybackDirector()
        _ = director.handle(.userStop)
        var ticket = director.ticket(userRequest: false)
        director.beginStart()
        #expect(director.finishStart(occluded: false, ticket: ticket) == .pause && director.policy.reasons == [.stopped])
        ticket = director.ticket(userRequest: true)
        director.beginStart()
        #expect(director.finishStart(occluded: false, ticket: ticket) == .play)
        // A stop that arrives after the `set` wins over it.
        ticket = director.ticket(userRequest: true)
        director.beginStart()
        _ = director.handle(.userStop)
        #expect(director.finishStart(occluded: false, ticket: ticket) == .pause)
    }

    @Test func theRequestsOfStopPlayAndRestoreAreRead() throws {
        #expect(try ControlRequest.parse(line: #"{"request":"stop-playback","display":3}"#).get() == .stopPlayback(display: 3))
        #expect(try ControlRequest.parse(line: #"{"request":"play"}"#).get() == .play(display: nil))
        #expect(try ControlRequest.parse(line: #"{"request":"restore"}"#).get() == .restore)
        for request in [ControlRequest.stopPlayback(display: 7), .play(display: nil), .restore] {
            #expect(try ControlRequest.parse(line: request.encodedLine()).get() == request)
        }
        func action(_ arguments: [String]) throws -> ClientInvocation.Action {
            try ClientInvocation.parse(arguments, currentDirectory: "/", home: "/Users/x").action
        }
        #expect(try action(["stop-playback", "--display", "2"]) == .request(.stopPlayback(display: 2)))
        #expect(try action(["play"]) == .request(.play(display: nil)))
        #expect(try action(["restore"]) == .request(.restore))
        #expect(throws: (any Error).self) { try action(["restore", "--display", "1"]) }
        #expect(try action(["set-rules", "whenCovered=stop", "audioGain=80", "msaa=x2", "reflection=false"])
            == .request(.setRules(rules: try Self.changes(["whenCovered": "stop", "audioGain": 80, "msaa": "x2", "reflection": false]).get())))
        let names = Set(AgentCapability.names(sceneHostAvailable: true))
        #expect(names.isSuperset(of: ["playlist-modes", "playback-rules", "quality", "stop-play", "catalogue"]))
        #expect(names.contains("other-audio") == AgentRules.otherAudioSupported)
        #expect(ErrorCode.noPlaylistStep.rawValue == "no-playlist-step")
    }

    @Test func gainAndThresholdShapeWhatAPageHears() {
        let values: [Float] = [0, 0.01, 0.04, 0.2, 0.5, 0.9]
        #expect(AudioShaping.shaped(values, gain: 50, threshold: 0) == values, "the defaults change nothing")
        #expect(AudioShaping.shaped(values, gain: 100, threshold: 0) == [0, 0.02, 0.08, 0.4, 1, 1], "doubled, and never above 1")
        #expect(AudioShaping.shaped(values, gain: 0, threshold: 0) == [0, 0, 0, 0, 0, 0])
        #expect(AudioShaping.shaped(values, gain: 50, threshold: 3) == [0, 0, 0.04, 0.2, 0.5, 0.9], "below 0.03 is silence")
        #expect(AudioShaping.shaped(values, gain: 25, threshold: 5) == [0, 0, 0, 0.1, 0.25, 0.45], "the gain first, then the threshold")
    }

    @Test func whatTheEngineSaysIsInForceIsReadFromTheLoad() {
        let asked = SceneQualitySettings(msaa: .x4, postprocessing: .ultra, shadows: .high, volumetrics: .medium, reflection: true)
        let line = SceneQualityStatus.diagnosticMark + #"{"msaa":0,"postprocessing":"ultra","shadows":"high","volumetrics":"disabled","reflection":true}"#
        let status = SceneQualityStatus.make(takes: true, asked: asked, diagnostics: ["loaded in 300 ms", line], sceneScale: 0.5)
        #expect(status.support == "host" && status.asked == asked && status.sceneScale == 0.5)
        #expect(status.inForce == SceneQualityInForce(msaa: 0, postprocessing: "ultra", shadows: "high", volumetrics: "disabled", reflection: true))
        #expect(status.withoutEffect == ["msaa", "volumetrics"], "this scene has nothing those two could change")
        // A host that takes the settings and does not say what is in force: nothing is claimed.
        let silent = SceneQualityStatus.make(takes: true, asked: asked, diagnostics: ["quality in force: not json"], sceneScale: 1)
        #expect(silent.support == "host" && silent.inForce == nil && silent.withoutEffect == SceneQualitySettings.names)
        // A host without quality settings (the mirage host).
        let none = SceneQualityStatus.make(takes: false, asked: asked, diagnostics: [line], sceneScale: 1)
        #expect(none.support == "none" && none.asked == nil && none.inForce == nil && none.withoutEffect == SceneQualitySettings.names)
        #expect(QualityLevel.ultra.number == 4 && QualityLevel.disabled.number == 0 && QualityMSAA.x8.samples == 8)
    }
}

@Suite("Round 2: playlist modes")
struct RoundTwoPlaylistTests {
    /// 2027-01-15 08:00:00 UTC, a Friday.
    static let start = PlaylistTests.start
    static let utc = PlaylistTests.utc

    static func items(_ count: Int) -> [PlaylistItem] { (0..<count).map { PlaylistItem(key: "k\($0)", path: "/w/\($0)") } }

    static func at(_ hours: Double, day: Int = 0) -> PlaylistClockReading {
        // Midnight of that Friday is 8 hours before `start`.
        start.advanced(by: (hours - 8) * 3600 + Double(day) * 86_400)
    }

    @Test func aPlaylistHasUpToAThousandItemsAndTheNewFields() throws {
        #expect(PlaylistSpec.maximumItems == 1000)
        let many = (0..<1000).map { ["key": "k\($0)", "path": "/w/same"] as [String: Any] }
        let spec = try PlaylistSpec.parse(["name": "Big", "items": many]).get()
        #expect(spec.items.count == 1000 && Set(spec.items.map(\.key)).count == 1000 && Set(spec.items.map(\.path)).count == 1,
                "the same wallpaper a thousand times, each place with its own key")
        func code(_ object: [String: Any]) -> String {
            switch PlaylistSpec.parse(object) {
            case .success: return "ok"
            case .failure(let failure): return failure.code.rawValue
            }
        }
        #expect(code(["name": "P", "items": many + [["key": "x", "path": "/w/x"]]]) == "invalid-property")
        #expect(code(["name": "P", "items": [Any]()]) == "invalid-property")
        for mode in ["logon", "daytime", "weekday"] { #expect(code(["name": "P", "items": PlaylistTests.items(3), "mode": mode]) == "ok") }
        #expect(code(["name": "P", "items": PlaylistTests.items(7), "mode": "weekday"]) == "ok")
        #expect(code(["name": "P", "items": PlaylistTests.items(8), "mode": "weekday"]) == "invalid-property", "at most 7")
        #expect(code(["name": "P", "items": PlaylistTests.items(2), "mode": "weekday", "weekStart": 6]) == "ok")
        #expect(code(["name": "P", "items": PlaylistTests.items(2), "mode": "weekday", "weekStart": 7]) == "invalid-property")
        #expect(code(["name": "P", "items": PlaylistTests.items(2), "beginFirst": "yes"]) == "bad-request")

        let full = try PlaylistSpec.parse(["name": "P", "items": PlaylistTests.items(3), "mode": "timer", "interval": 600,
                                           "changeOnVideoEnd": true, "changeWhilePaused": true, "beginFirst": true, "intro": true]).get()
        #expect(full.changeOnVideoEnd && full.changeWhilePaused && full.beginFirst && full.intro && full.hasIntro)
        #expect(try PlaylistSpec.parse(full.jsonObject).get() == full, "what the client writes is read back the same")
        // What an agent before round 2 saved decodes with the defaults.
        let old = #"{"name":"Old","items":[{"key":"a","path":"/a","muted":true,"properties":{},"allowNetwork":false,"options":{},"engine":"auto"}],"order":"sequence","mode":"manual","times":[],"transition":"none","transitionSeconds":1}"#
        let decoded = try JSONDecoder().decode(PlaylistSpec.self, from: Data(old.utf8))
        #expect(!decoded.changeOnVideoEnd && !decoded.beginFirst && !decoded.intro && decoded.weekStart == 0 && decoded.items[0].dayEnd == nil)
        #expect(try JSONDecoder().decode(PlaylistSpec.self, from: JSONEncoder().encode(full)) == full)
    }

    @Test func thePartsOfTheDayFollowTheListAndTheMarkers() throws {
        // Without markers the items share the day equally.
        #expect(PlaylistSpec.dayEnds(of: Self.items(4)) == [0.25, 0.5, 0.75, 1])
        #expect(PlaylistSpec.dayEnds(of: Self.items(1)) == [1])
        // Markers hold; the items between them share what lies between.
        var items = Self.items(5)
        items[2].dayEnd = 0.5
        #expect(PlaylistSpec.dayEnds(of: items).enumerated().allSatisfy { near($0.element, [1.0 / 6, 2.0 / 6, 0.5, 0.75, 1][$0.offset]) })
        items[0].dayEnd = 0.25
        items[4].dayEnd = 0.6
        #expect(PlaylistSpec.dayEnds(of: items).enumerated().allSatisfy { near($0.element, [0.25, 0.375, 0.5, 0.75, 1][$0.offset]) },
                "the last item ends at midnight whatever it says")
        // A marker that does not rise is no marker (a saved list that was reordered).
        items[1].dayEnd = 0.1
        #expect(near(PlaylistSpec.dayEnds(of: items)[1], 0.375))
        // The request refuses it, with the item named; "HH:MM" is taken too.
        let good: [[String: Any]] = [["key": "a", "path": "/a", "dayEnd": "06:00"], ["key": "b", "path": "/b", "dayEnd": 0.75], ["key": "c", "path": "/c"]]
        let spec = try PlaylistSpec.parse(["name": "Day", "items": good, "mode": "daytime"]).get()
        #expect(spec.items[0].dayEnd == 0.25 && spec.items[1].dayEnd == 0.75 && spec.items[2].dayEnd == nil)
        let bad: [[String: Any]] = [["key": "a", "path": "/a", "dayEnd": 0.5], ["key": "b", "path": "/b", "dayEnd": 0.5], ["key": "c", "path": "/c"]]
        guard case .failure(let failure) = PlaylistSpec.parse(["name": "Day", "items": bad, "mode": "daytime"]) else {
            Issue.record("two parts that end at the same time were accepted")
            return
        }
        #expect(failure.code == .invalidProperty && failure.message.contains("item 1"))
        for value: Any in [0, 1, 1.5, "24:00", "00:00", true] {
            guard case .failure(let refused) = PlaylistItem.parse(["key": "a", "path": "/a", "dayEnd": value]) else {
                Issue.record("dayEnd \(value) was accepted")
                continue
            }
            #expect(refused.code == .invalidProperty)
        }
    }

    @Test func aTimeOfDayPlaylistShowsTheItemOfTheHourAndRefusesToStep() throws {
        var items = Self.items(3)
        items[0].dayEnd = 0.25   // until 06:00
        items[1].dayEnd = 0.75   // until 18:00, then the last until midnight
        let spec = PlaylistSpec(name: "Day", items: items, mode: .daytime)
        #expect(spec.scheduledIndex(wall: Self.at(3).wall, in: Self.utc) == 0)
        #expect(spec.scheduledIndex(wall: Self.at(6).wall, in: Self.utc) == 1, "a part begins at the end of the one before")
        #expect(spec.scheduledIndex(wall: Self.at(17.99).wall, in: Self.utc) == 1)
        #expect(spec.scheduledIndex(wall: Self.at(23.5).wall, in: Self.utc) == 2)
        #expect(spec.scheduledIndex(wall: Self.at(24.5).wall, in: Self.utc) == 0, "the next day begins with the first")
        // In another time zone the same moment is another hour.
        let tashkent = try #require(TimeZone(identifier: "Asia/Tashkent"))
        #expect(spec.scheduledIndex(wall: Self.at(3).wall, in: tashkent) == 1, "03:00 UTC is 08:00 there")

        // Set at 08:00: the item of the hour shows, whatever the list begins with.
        var runner = PlaylistRunner(spec: spec, at: Self.start, seed: 1, timeZone: Self.utc)
        #expect(runner.current == 1 && !runner.canStep && !runner.isDue(at: Self.start, timeZone: Self.utc))
        runner.shown()
        #expect(near(runner.secondsUntilChange(at: Self.start, timeZone: Self.utc), 10 * 3600), "until 18:00")
        #expect(near(runner.wakeUp(at: Self.start, counting: true, timeZone: Self.utc), 10 * 3600))
        #expect(runner.wakeUp(at: Self.start, counting: false, timeZone: Self.utc) == nil, "nothing to wait for while it is not seen")
        // 18:00: the change is due, once.
        let evening = Self.at(18.01)
        #expect(runner.isDue(at: evening, timeZone: Self.utc) && runner.secondsUntilChange(at: evening, timeZone: Self.utc) == 0)
        #expect(runner.followClock(at: evening, timeZone: Self.utc) && runner.current == 2 && !runner.showing)
        runner.shown()
        #expect(!runner.isDue(at: evening, timeZone: Self.utc) && near(runner.secondsUntilChange(at: evening, timeZone: Self.utc), 5.99 * 3600))
        // An item that cannot be shown is not tried again and again: not until the clock moves on.
        let night = Self.at(24.2)
        #expect(runner.isDue(at: night, timeZone: Self.utc))
        runner.followClock(at: night, timeZone: Self.utc)
        runner.failed(code: "not-found", error: "gone")
        #expect(!runner.isDue(at: night, timeZone: Self.utc) && !runner.isDue(at: Self.at(29.9), timeZone: Self.utc))
        #expect(runner.isDue(at: Self.at(30.1), timeZone: Self.utc), "at 06:00 the next part begins")
        // The status carries the parts.
        let state = PlaylistState(runner: runner, at: night, timeZone: Self.utc)
        #expect(state.mode == "daytime" && state.canStep == false && state.dayEnds == [0.25, 0.75, 1])
        #expect(!StatusMenu.canStep(Self.state(with: state)), "no «Следующие обои» for a playlist the clock drives")
        // A new list in which the item that shows stays: due when the clock names another one.
        var shown = PlaylistRunner(spec: spec, at: Self.start, seed: 1, timeZone: Self.utc)
        shown.shown()
        var moved = items
        moved[1].dayEnd = 0.3   // 07:12: at 08:00 the third item is the one of the hour now
        let stays = shown.replace(with: PlaylistSpec(name: "Day", items: moved, mode: .daytime), at: Self.start, timeZone: Self.utc)
        #expect(stays)
        #expect(shown.current == 1 && shown.isDue(at: Self.start, timeZone: Self.utc))
    }

    static func state(with playlist: PlaylistState) -> AgentState {
        var display = DisplayState(id: 1, uuid: "u", name: "D", pointWidth: 10, pointHeight: 10, layerScale: 1, layerPixelWidth: 10,
                                   layerPixelHeight: 10, windowNumber: nil, windowVisible: true, wallpaper: nil, playing: false,
                                   pauseReasons: [], error: nil)
        display.playlist = playlist
        return AgentState(pid: 1, level: "desktop", levelValue: 0, displays: [display], process: ProcessStats(footprintBytes: 0, cpuSeconds: 0, uptimeSeconds: 0))
    }

    @Test func aDayOfWeekPlaylistShowsTheItemOfTheDay() {
        #expect(PlaylistSpec.weekday(wall: Self.start.wall, in: Self.utc) == 4, "a Friday, counted from Monday 0")
        let week = PlaylistSpec(name: "Week", items: Self.items(7), mode: .weekday)
        #expect(week.scheduledIndex(wall: Self.start.wall, in: Self.utc) == 4)
        #expect(week.scheduledIndex(wall: Self.at(8, day: 2).wall, in: Self.utc) == 6, "Sunday")
        #expect(week.scheduledIndex(wall: Self.at(8, day: 3).wall, in: Self.utc) == 0, "Monday")
        var sunday = week
        sunday.weekStart = 6
        #expect(sunday.scheduledIndex(wall: Self.at(8, day: 2).wall, in: Self.utc) == 0 && sunday.scheduledIndex(wall: Self.start.wall, in: Self.utc) == 5)
        // Fewer items than days: they go round.
        #expect(PlaylistSpec(name: "W", items: Self.items(3), mode: .weekday).scheduledIndex(wall: Self.start.wall, in: Self.utc) == 1)

        var runner = PlaylistRunner(spec: week, at: Self.start, seed: 1, timeZone: Self.utc)
        #expect(runner.current == 4 && runner.canStep, "a day-of-week playlist can be stepped by hand")
        runner.shown()
        #expect(near(runner.secondsUntilChange(at: Self.start, timeZone: Self.utc), 16 * 3600), "until midnight")
        // Stepped by hand: it stays there until the day changes.
        runner.step(.next)
        runner.shown()
        #expect(runner.current == 5 && !runner.isDue(at: Self.at(23.9), timeZone: Self.utc))
        #expect(runner.isDue(at: Self.at(24.1), timeZone: Self.utc))
        runner.followClock(at: Self.at(24.1), timeZone: Self.utc)
        #expect(runner.current == 5 && runner.showing, "Saturday's item shows already")
        let state = PlaylistState(runner: runner, at: Self.at(24.1), timeZone: Self.utc)
        #expect(state.canStep == true && state.weekStart == 0 && state.dayEnds == nil)
    }

    @Test func aLogonPlaylistStepsOnceInEachLoginSession() {
        var runner = PlaylistRunner(spec: PlaylistSpec(name: "L", items: Self.items(3), mode: .logon), at: Self.start, seed: 1, timeZone: Self.utc)
        var stepDue = runner.noteLogin("session-a")
        #expect(!stepDue, "the session it is set in is no reason to step")
        runner.shown()
        #expect(!runner.isDue(at: Self.start.advanced(by: 86_400 * 3), timeZone: Self.utc), "time alone never changes it")
        #expect(runner.secondsUntilChange(at: Self.start, timeZone: Self.utc) == nil)
        stepDue = runner.noteLogin("session-a")
        #expect(!stepDue, "the agent started again in the same login")
        stepDue = runner.noteLogin("session-b")
        #expect(stepDue, "another login: one step")
        stepDue = runner.noteLogin("session-b")
        #expect(!stepDue, "once")
        #expect(runner.logonSession == "session-b" && runner.canStep)
        // What is saved keeps the session.
        let saved = try? JSONDecoder().decode(PlaylistRunner.self, from: JSONEncoder().encode(runner))
        #expect(saved?.logonSession == "session-b")
        // Another mode only keeps the session.
        var timer = PlaylistRunner(spec: PlaylistSpec(name: "T", items: Self.items(2), mode: .timer, interval: 60), at: Self.start, seed: 1, timeZone: Self.utc)
        #expect(!timer.noteLogin("a") && !timer.noteLogin("b"))
    }

    @Test func beginFirstStartsWithTheFirstItemAndAnIntroShowsOnlyThen() {
        // Sequence with an intro: 0 at the start, then 1, 2, 3, 1, ... and back the same way.
        var spec = PlaylistSpec(name: "I", items: Self.items(4), mode: .timer, interval: 60, beginFirst: true, intro: true)
        #expect(spec.hasIntro && spec.rotation == [1, 2, 3])
        var runner = PlaylistRunner(spec: spec, at: Self.start, seed: 1, timeZone: Self.utc)
        #expect(runner.current == 0)
        runner.shown()
        var seen: [Int] = []
        for _ in 0..<7 {
            runner.step(.next)
            runner.shown()
            seen.append(runner.current)
        }
        #expect(seen == [1, 2, 3, 1, 2, 3, 1], "the intro is no part of the changes")
        // A start of the agent: the first item again, whatever was saved.
        #expect(runner.beginAtStart() && runner.current == 0 && !runner.showing)
        runner.shown()
        runner.step(.next)
        #expect(runner.current == 1)
        // Without `intro` the first item is one of the round.
        spec.intro = false
        var plain = PlaylistRunner(spec: spec, at: Self.start, seed: 1, timeZone: Self.utc)
        plain.shown()
        seen = []
        for _ in 0..<5 {
            plain.step(.next)
            plain.shown()
            seen.append(plain.current)
        }
        #expect(seen == [1, 2, 3, 0, 1])
        #expect(plain.beginAtStart() && plain.current == 0)
        // Without `beginFirst` a start keeps the position; `intro` alone does nothing.
        var kept = PlaylistRunner(spec: PlaylistSpec(name: "K", items: Self.items(3), intro: true), at: Self.start, seed: 1, timeZone: Self.utc)
        kept.shown()
        kept.step(.next)
        kept.shown()
        #expect(!kept.beginAtStart() && kept.current == 1 && !kept.spec.hasIntro)

        // Shuffle with an intro: the intro first, then rounds of the others, each once.
        spec.intro = true
        spec.order = .shuffle
        var shuffled = PlaylistRunner(spec: spec, at: Self.start, seed: 7, timeZone: Self.utc)
        #expect(shuffled.current == 0)
        shuffled.shown()
        seen = []
        for _ in 0..<9 {
            shuffled.step(.next)
            shuffled.shown()
            seen.append(shuffled.current)
        }
        #expect(!seen.contains(0), "\(seen)")
        for round in stride(from: 0, to: 9, by: 3) { #expect(Set(seen[round..<(round + 3)]) == [1, 2, 3], "\(seen)") }
        #expect(shuffled.beginAtStart() && shuffled.current == 0)
        shuffled.shown()
        shuffled.step(.next)
        #expect(shuffled.current != 0)
    }
}

@Suite("Round 2: options, catalogue, preset values")
struct RoundTwoOptionTests {
    @Test func theNewOptionsHaveTheirDefaultsRangesAndNames() throws {
        let defaults = OptionChanges().resolved(defaultFPS: 30)
        #expect(defaults.audio && defaults.position == 50 && defaults.panX == 50 && defaults.panY == 50 && defaults.zoom == 100)
        #expect(Array(PlaybackOptions.names.suffix(5)) == ["audio", "position", "panX", "panY", "zoom"])
        func code(_ object: [String: Any]) -> String {
            switch OptionChanges.parse(object) {
            case .success: return "ok"
            case .failure(let failure): return failure.code.rawValue
            }
        }
        #expect(code(["scaling": "free", "panX": 0, "panY": 100, "zoom": 250, "position": 12.5, "audio": false]) == "ok")
        #expect(code(["position": 101]) == "invalid-property" && code(["panX": -1]) == "invalid-property" && code(["panY": "top"]) == "invalid-property")
        #expect(code(["zoom": 9]) == "invalid-property" && code(["zoom": 1001]) == "invalid-property" && code(["zoom": 10]) == "ok")
        #expect(code(["audio": 1]) == "invalid-property" && code(["scaling": "cover"]) == "invalid-property")
        let changes = try OptionChanges.parse(["scaling": "free", "zoom": 200, "audio": false]).get()
        #expect(changes.names == ["scaling", "audio", "zoom"] && changes.scaling == .free)
        let merged = try OptionChanges.parse(["zoom": NSNull(), "panX": 10]).get().merged(over: changes)
        #expect(merged.zoom == nil && merged.panX == 10 && merged.audio == false)
        #expect(try OptionChanges.parse(merged.jsonObject).get() == merged)
        #expect(PlaybackOptions.differences(defaults, merged.resolved(defaultFPS: 30)) == ["scaling", "audio", "panX"])
        // What an older agent saved has none of the names.
        let old = #"{"volume":1,"rate":1,"scaling":"fit","background":"0 0 0","flip":false,"fps":30}"#
        let decoded = try JSONDecoder().decode(PlaybackOptions.self, from: Data(old.utf8))
        #expect(decoded.audio && decoded.zoom == 100 && decoded.position == 50)
        var support = OptionSupport()
        support.setPlacement(mode: .fill)
        #expect(support.position == .live && support.zoom == .none && support.reach(of: "position") == .live)
        support.setPlacement(mode: .free)
        #expect(support.position == .none && support.panX == .live && support.panY == .live && support.zoom == .live)
        support.setPlacement(mode: .stretch)
        #expect([support.position, support.panX, support.panY, support.zoom].allSatisfy { $0 == .none })
    }

    @Test func positionPanAndZoomPutThePictureWhereTheySay() {
        let bounds = CGSize(width: 1600, height: 900)
        func rect(_ mode: ScalingMode, _ content: CGSize, _ placement: ScalingGeometry.Placement, yDown: Bool = true) -> CGRect {
            ScalingGeometry.contentRect(mode: mode, content: content, bounds: bounds, pixelsPerPoint: 1, placement: placement, yDown: yDown)
        }
        // A tall picture that fills the display is cropped above and below: the position moves it up and down.
        let tall = CGSize(width: 1600, height: 1800)
        #expect(rect(.fill, tall, .centred) == CGRect(x: 0, y: -450, width: 1600, height: 1800))
        #expect(rect(.fill, tall, .init(position: 0)) == CGRect(x: 0, y: 0, width: 1600, height: 1800), "its top edge on the display's")
        #expect(rect(.fill, tall, .init(position: 100)) == CGRect(x: 0, y: -900, width: 1600, height: 1800), "its bottom edge on the display's")
        #expect(rect(.fill, tall, .init(position: 0), yDown: false).minY == -900, "a layer counts from the bottom")
        // A wide picture is cropped left and right.
        let wide = CGSize(width: 3200, height: 900)
        #expect(rect(.fill, wide, .init(position: 0)).minX == 0 && rect(.fill, wide, .init(position: 100)).minX == -1600)
        #expect(rect(.fill, wide, .init(position: 25)).minX == -400)
        // With `fit` the position moves the picture between the bars.
        #expect(rect(.fit, tall, .centred) == CGRect(x: 400, y: 0, width: 800, height: 900))
        #expect(rect(.fit, tall, .init(position: 0)).minX == 0 && rect(.fit, tall, .init(position: 100)).minX == 800)
        // Nothing for `stretch` and `center`; pan and zoom only for `free`.
        #expect(rect(.stretch, tall, .init(position: 0, panX: 0, panY: 0, zoom: 300)) == CGRect(origin: .zero, size: bounds))
        #expect(rect(.center, tall, .init(position: 0)) == rect(.center, tall, .centred))
        #expect(rect(.fill, tall, .init(panX: 0, panY: 0, zoom: 300)) == rect(.fill, tall, .centred))
        // `free`: all of the picture at 100 %, centred; larger and moved by the three options.
        #expect(rect(.free, tall, .centred) == rect(.fit, tall, .centred))
        #expect(rect(.free, tall, .init(zoom: 200)) == CGRect(x: 0, y: -450, width: 1600, height: 1800))
        #expect(rect(.free, tall, .init(panX: 0, panY: 0, zoom: 200)).minY == 0 && rect(.free, tall, .init(panY: 100, zoom: 200)).minY == -900)
        #expect(rect(.free, tall, .init(panX: 0, panY: 0, zoom: 50)) == CGRect(x: 0, y: 0, width: 400, height: 450))
        #expect(rect(.free, tall, .init(panX: 100, panY: 100, zoom: 50)) == CGRect(x: 1200, y: 450, width: 400, height: 450))
        #expect(rect(.free, tall, .init(panX: 0, panY: 0, zoom: 50), yDown: false).minY == 450)
        #expect(rect(.free, wide, .init(zoom: 200)) == CGRect(x: -800, y: 0, width: 3200, height: 900), "twice the size that shows it whole")
        #expect(rect(.free, wide, .init(panX: 0, zoom: 200)).minX == 0 && rect(.free, wide, .init(panX: 100, zoom: 200)).minX == -1600)
        // A scene host is asked for the whole scene in `free`, as in `fit`.
        let size = ScalingGeometry.renderSize(mode: .free, scene: (1600, 1800), target: (1600, 900), maximum: (8192, 8192), sceneScale: 1)
        #expect(size == (800, 900))
    }

    @Test func theCatalogueFileIsReadAndBadOnesGiveEmptyLists() throws {
        let good = """
        {"playlists":[{"name":"Вечер","playlist":{"name":"Evening","items":[{"key":"a","path":"/w/a"},{"key":"b","path":"/w/b"}],"mode":"timer","interval":600}},
                      {"name":"Broken","playlist":{"name":"B","items":[]}}],
         "recent":[{"title":"Море","kind":"wallpaper","payload":{"path":"/w/sea","muted":false,"options":{"volume":0.5},"properties":{"speed":2}}},
                   {"title":"Вечер","kind":"playlist","payload":{"name":"Evening","items":[{"key":"a","path":"/w/a"}]}},
                   {"title":"Profile","kind":"profile","payload":{}},
                   {"title":"Relative","kind":"wallpaper","payload":{"path":"w/sea"}},
                   {"kind":"wallpaper","payload":{"path":"/w/untitled.mp4"}}]}
        """
        let catalogue = try AgentCatalogue.parse(Data(good.utf8))
        #expect(catalogue.playlists.map(\.title) == ["Вечер"])
        guard case .playlist(let spec)? = catalogue.playlists.first?.choice else {
            Issue.record("the saved playlist was not read")
            return
        }
        #expect(spec.items.count == 2 && spec.mode == .timer && spec.interval == 600)
        #expect(catalogue.recent.map(\.title) == ["Море", "Вечер", "untitled.mp4"], "a wallpaper without a title is called by its file")
        guard case .wallpaper(let item)? = catalogue.recent.first?.choice else {
            Issue.record("the recent wallpaper was not read")
            return
        }
        #expect(item.path == "/w/sea" && !item.muted && item.options.volume == 0.5 && item.properties["speed"] == .number(2))
        #expect(catalogue.skipped.count == 3 && catalogue.skipped.contains { $0.contains("unknown kind \"profile\"") }, "\(catalogue.skipped)")
        // The menu: two submenus after «Изменить заставку»; a playlist among the recent ones is named as one.
        let state = AgentState(pid: 1, level: "desktop", levelValue: 0, displays: [], process: ProcessStats(footprintBytes: 0, cpuSeconds: 0, uptimeSeconds: 0))
        let entries = StatusMenu.entries(state: state, appBundle: nil, catalogue: catalogue)
        let titles = entries.map(\.title)
        let recentPlace = try #require(titles.firstIndex(of: "Недавние обои"))
        #expect(titles[recentPlace - 1] == "Изменить заставку" && titles[recentPlace + 1] == "Сохраненные списки воспроизведения"
            && entries[recentPlace + 2].separator)
        #expect(entries[recentPlace].action == nil && entries[recentPlace].enabled)
        #expect(entries[recentPlace].children?.map(\.title) == ["Море", "Плейлист: Вечер", "untitled.mp4"])
        #expect(entries[recentPlace].children?.map(\.action) == ["recent:0", "recent:1", "recent:2"])
        #expect(entries[recentPlace + 1].children?.map(\.action) == ["saved-playlist:0"])
        #expect(StatusMenu.choice(action: "recent:1", catalogue: catalogue)?.title == "Вечер")
        #expect(StatusMenu.choice(action: "saved-playlist:0", catalogue: catalogue)?.title == "Вечер")
        #expect(StatusMenu.choice(action: "recent:3", catalogue: catalogue) == nil && StatusMenu.choice(action: "recent:x", catalogue: catalogue) == nil)
        // Empty lists have one grey line; without a catalogue the menu is the one of round 1.
        let empty = StatusMenu.entries(state: state, appBundle: nil, catalogue: .empty)
        #expect(empty.first { $0.title == "Недавние обои" }?.children == [MenuEntry(title: "Пусто", enabled: false)])
        #expect(!StatusMenu.entries(state: state, appBundle: nil).contains { $0.title == "Недавние обои" })
        // What is not the shape.
        for text in ["", "[]", "{\"playlists\":3}", "{\"recent\":{}}", "not json"] {
            #expect(throws: CatalogueError.self) { try AgentCatalogue.parse(Data(text.utf8)) }
        }
        #expect(try AgentCatalogue.parse(Data("{}".utf8)) == .empty)
        // More entries than the menu shows are left out and said so.
        let many = (0..<30).map { "{\"title\":\"w\($0)\",\"kind\":\"wallpaper\",\"payload\":{\"path\":\"/w/\($0)\"}}" }.joined(separator: ",")
        let long = try AgentCatalogue.parse(Data("{\"recent\":[\(many)]}".utf8))
        #expect(long.recent.count == AgentCatalogue.maximumRecent && long.skipped.count == 1)
    }

    @Test func theReaderLooksAgainOnlyWhenTheFileChangedAndNeverFails() throws {
        let scratch = try Scratch()
        var lines: [String] = []
        let reader = CatalogueReader(directory: scratch.url) { lines.append($0) }
        let file = scratch.url.appendingPathComponent(AgentCatalogue.fileName)
        #expect(reader.refresh() == .empty && reader.state == CatalogueState(file: "missing") && lines.isEmpty)
        func write(_ text: String, mode: Int = 0o600) throws {
            let temporary = scratch.url.appendingPathComponent("catalog.tmp")
            try Data(text.utf8).write(to: temporary)
            try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: temporary.path)
            // As the application writes it: a file beside it, renamed into its place.
            #expect(rename(temporary.path, file.path) == 0)
        }
        try write(#"{"recent":[{"title":"One","kind":"wallpaper","payload":{"path":"/w/one"}}]}"#)
        #expect(reader.refresh().recent.count == 1 && reader.state.file == "ok" && reader.state.recent == 1 && lines.count == 1)
        // Looked at a hundred times: read once.
        for _ in 0..<100 { _ = reader.refresh() }
        #expect(lines.count == 1)
        // A broken file: empty lists, said once, however often it is looked at.
        try write("{ this is not json")
        for _ in 0..<50 { #expect(reader.refresh() == .empty) }
        #expect(reader.state.file == "unreadable" && reader.state.problem?.contains("not a JSON object") == true && lines.count == 2, "\(lines)")
        // A file others may write is not believed.
        try write(#"{"recent":[{"title":"One","kind":"wallpaper","payload":{"path":"/w/one"}}]}"#, mode: 0o666)
        #expect(reader.refresh() == .empty && reader.state.problem?.contains("0600") == true)
        // A link in its place is not followed.
        try FileManager.default.removeItem(at: file)
        let elsewhere = scratch.url.appendingPathComponent("elsewhere.json")
        try Data(#"{"recent":[{"title":"One","kind":"wallpaper","payload":{"path":"/w/one"}}]}"#.utf8).write(to: elsewhere)
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: elsewhere)
        #expect(reader.refresh() == .empty && reader.state.problem == "it is not a regular file")
        // Good again, then gone.
        try FileManager.default.removeItem(at: file)
        try write(#"{"playlists":[{"name":"P","playlist":{"name":"P","items":[{"key":"a","path":"/a"}]}}]}"#)
        #expect(reader.refresh().playlists.count == 1 && reader.state == CatalogueState(file: "ok", playlists: 1, recent: 0))
        try FileManager.default.removeItem(at: file)
        #expect(reader.refresh() == .empty && reader.state.file == "missing")
    }
}

/// A web item whose properties cover what a preset writes, and presets of it.
@Suite("Round 2: a preset's values")
struct RoundTwoPresetTests {
    static let base = #"""
    {"type":"web","file":"index.html","title":"Base","general":{"properties":{
      "count":   {"order":1,"text":"Count","type":"slider","min":0,"max":100,"value":5},
      "fine":    {"order":2,"text":"Fine","type":"slider","min":0,"max":1,"fraction":true,"value":0.5},
      "glow":    {"order":3,"text":"Glow","type":"bool","value":false},
      "picture": {"order":4,"text":"Picture","type":"file","value":""},
      "second":  {"order":5,"text":"Second","type":"file","value":""},
      "third":   {"order":6,"text":"Third","type":"file","value":""},
      "folder":  {"order":7,"text":"Folder","type":"directory","mode":"fetchall"},
      "other":   {"order":8,"text":"Other folder","type":"directory","mode":"ondemand"}}}}
    """#

    static func set(preset: String) throws -> (set: PropertySet, scratch: Scratch) {
        let scratch = try Scratch()
        try scratch.write("items/100/project.json", base)
        try scratch.write("items/100/index.html", "<html></html>")
        try scratch.write("items/200/project.json", "{\"title\":\"Preset\",\"dependency\":\"100\",\"preset\":\(preset)}")
        let item = try ItemResolver.resolve(path: scratch.url.appendingPathComponent("items/200").path,
                                            libraryItems: scratch.url.appendingPathComponent("items")).get()
        return (PropertySet(item: item), scratch)
    }

    static func payload(_ set: PropertySet) throws -> [String: Any] {
        let object = try #require(try JSONSerialization.jsonObject(with: Data(set.payload().json.utf8)) as? [String: [String: Any]])
        return object.compactMapValues { $0["value"] }
    }

    @Test func aPresetsSlidersAndSwitchesWrittenAsTextAreTaken() throws {
        let (set, _) = try Self.set(preset: #"{"count":"10","fine":"0.25","glow":"true"}"#)
        #expect(set.issues.isEmpty, "\(set.issues)")
        let values = try Self.payload(set)
        #expect(values["count"] as? Int == 10 && values["fine"] as? Double == 0.25 && values["glow"] as? Bool == true)
        #expect(set.states().first { $0.name == "count" }?.source == "preset")
        // What is no number stays refused, with the reason.
        let (bad, _) = try Self.set(preset: #"{"count":"many","fine":"7"}"#)
        #expect(bad.issues.count == 2 && bad.issues.contains { $0.contains("\"count\"") } && bad.issues.contains { $0.contains("above its maximum") },
                "\(bad.issues)")
        #expect(try Self.payload(bad)["count"] as? Int == 5)
    }

    @Test func aPresetsFilesAndFoldersBecomeAddressesTheItemSchemeServes() throws {
        let (set, _) = try Self.set(preset: #"{"picture":"files/my picture (1).png","second":"files\\sub\\Снимок.JPG","third":"C:\\Users\\me\\Pictures\\a.png","folder":"directories/shots","other":"/abs/elsewhere"}"#)
        let values = try Self.payload(set)
        #expect(values["picture"] as? String == "files/my%20picture%20%281%29.png", "nothing that ends an unquoted url(...)")
        #expect(values["second"] as? String == "files/sub/%D0%A1%D0%BD%D0%B8%D0%BC%D0%BE%D0%BA.JPG", "either separator, any script")
        #expect(values["folder"] as? String == "directories/shots")
        #expect(values["third"] as? String == "" && values["other"] == nil, "a path of the Windows PC names nothing here")
        #expect(set.issues.count == 2 && set.issues.allSatisfy { $0.contains("takes a path inside the preset's own") }, "\(set.issues)")
        #expect(set.directoryAddresses == ["folder": PresetDirectory(address: "directories/shots", fetchAll: true)])
        // The status shows the path as text; what is saved and set again stays the same.
        let state = try #require(set.states().first { $0.name == "picture" })
        // (Settable since round 3: a web wallpaper's file takes one the owner chooses.)
        #expect(state.value == .string("files/my picture (1).png") && state.source == "preset" && state.settable)
        var again = set
        #expect(try again.apply(["picture": .string("files/my picture (1).png")], replacing: false).get().isEmpty)
        #expect(try Self.payload(again)["picture"] as? String == "files/my%20picture%20%281%29.png", "not encoded twice")
        #expect(again.overrideValues["picture"] == .string("files/my picture (1).png"))
        // What a request may not name.
        for value in ["../files/a.png", "files/../../a.png", "files", "data/a.png", "/files/a.png", "files/a\u{1}.png", "files/c:/a.png", "directories/x"] {
            guard case .failure(let error) = again.validate(name: "picture", value: .string(value)) else {
                Issue.record("\(value) was accepted as a preset's file")
                continue
            }
            #expect(error.description.contains("files/"))
        }
        #expect(try again.validate(name: "picture", value: .string("")).get() == .string(""), "none")
        guard case .failure = again.validate(name: "folder", value: .string("files/a.png")) else {
            Issue.record("a file was accepted as a folder")
            return
        }
        #expect(PresetAddress.relativePath(ofAddress: "files/my%20picture%20%281%29.png") == "files/my picture (1).png")
    }

    @Test func directoriesAreServedLikeFilesAndListedWithoutLeavingTheFolder() throws {
        let scratch = try Scratch()
        try scratch.write("item/index.html", "<html></html>")
        try scratch.write("item/directories/own/kept.png", "the item's own")
        try scratch.write("preset/directories/shots/a 1.png", "a")
        try scratch.write("preset/directories/shots/deep/b.jpg", "b")
        try scratch.write("preset/directories/shots/.hidden", "h")
        try scratch.write("preset/directories/own/kept.png", "the preset's copy is never used")
        try scratch.write("preset/files/p.png", "p")
        try scratch.write("preset/project.json", "{}")
        try scratch.write("outside/secret.txt", "secret")
        let root = scratch.url.appendingPathComponent("item"), presetFolder = scratch.url.appendingPathComponent("preset")
        try FileManager.default.createSymbolicLink(at: presetFolder.appendingPathComponent("directories/shots/out"),
                                                   withDestinationURL: scratch.url.appendingPathComponent("outside"))
        try FileManager.default.createSymbolicLink(at: presetFolder.appendingPathComponent("directories/shots/link.txt"),
                                                   withDestinationURL: scratch.url.appendingPathComponent("outside/secret.txt"))
        let preset = WebPresetFiles(presetRoot: presetFolder)
        func resolve(_ path: String) -> Result<WebFile, WebResourceError> { WebPathResolver.resolve(encodedPath: path, root: root, preset: preset) }
        #expect(try resolve("/directories/shots/a%201.png").get().fromPreset)
        #expect(try resolve("/Directories/shots/deep/b.jpg").get().fromPreset, "the first component without regard to case")
        #expect(try resolve("/files/p.png").get().fromPreset)
        #expect(try !resolve("/directories/own/kept.png").get().fromPreset, "what the item answers is never passed on")
        #expect(resolve("/directories/shots/missing.png") == .failure(.notFound))
        #expect(resolve("/directories/../project.json").isFailure && resolve("/directories/shots/../../project.json").isFailure)
        #expect(resolve("/directories/shots/out/secret.txt").isFailure, "a link out of the folder is refused")
        #expect(resolve("/directories/shots/link.txt").isFailure)
        #expect(resolve("/project.json") == .failure(.notFound), "nothing beside files/ and directories/ is the preset's to give")
        #expect(WebPathResolver.isUnderFiles(encodedPath: "/directories/shots/a.png") && WebPathResolver.isUnderFiles(encodedPath: "/files/a.png"))
        #expect(!WebPathResolver.isUnderFiles(encodedPath: "/dir/a.png"))
        // The listing a page is handed for a folder property.
        #expect(preset.directoryListing(address: "directories/shots") == ["directories/shots/a%201.png", "directories/shots/deep/b.jpg"],
                "regular files only: no link, no hidden file")
        #expect(preset.directoryListing(address: "directories/shots", limit: 1).count == 1)
        #expect(preset.directoryListing(address: "directories/nothing").isEmpty && preset.directoryListing(address: "files").isEmpty)
        #expect(preset.directoryListing(address: "directories/shots/out").isEmpty && preset.directoryListing(address: "directories/..").isEmpty)
        // A `directories` that is itself a link is no root at all.
        let linked = scratch.url.appendingPathComponent("linked")
        try FileManager.default.createDirectory(at: linked.appendingPathComponent("files"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: linked.appendingPathComponent("directories"),
                                                   withDestinationURL: presetFolder.appendingPathComponent("directories"))
        let other = WebPresetFiles(presetRoot: linked)
        #expect(WebPathResolver.resolve(encodedPath: "/directories/shots/a%201.png", root: root, preset: other) == .failure(.notFound))
        #expect(other.directoryListing(address: "directories/shots").isEmpty)
    }
}

private extension Result {
    var isFailure: Bool {
        if case .failure = self { return true }
        return false
    }
}
