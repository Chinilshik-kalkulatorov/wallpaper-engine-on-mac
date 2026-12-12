import Foundation
import Testing
@testable import AgentCore

/// 1.1.0, contract rule 3 (docs/02-architecture.md, "Increment 12 contract"): «sound wins over a
/// covered desktop», without a screen: the action `pause-picture`, the new defaults, the outcome
/// with and without sound, the one-time move of saved rules, the scene's sound layer, and the
/// slower drawing of a scene whose picture alone is held. Every scene description and state file
/// here is written by hand with invented values.
@Suite("1.1.0: sound wins over a covered desktop")
struct SoundWinsTests {
    static func outcome(_ rules: AgentRules, _ display: DisplayConditions, audible: Bool, open: Bool = false) -> RuleOutcome {
        PlaybackRules.outcome(rules: rules, display: display, power: PowerState(), windowAppOpen: open, audible: audible)
    }

    @Test func pausePictureIsAnActionOfTheCoverAndTheFullScreenOnly() throws {
        #expect(RuleAction.pausePicture.rawValue == "pause-picture")
        #expect(AgentRules.actions(of: "whenCovered") == [.run, .mute, .pausePicture, .pause, .stop])
        #expect(AgentRules.actions(of: "whenFullscreen") == [.run, .mute, .pausePicture, .pause, .stop])
        #expect(!AgentRules.actions(of: "whenFocused").contains(.pausePicture))
        #expect(!AgentRules.actions(of: "whenDisplayAsleep").contains(.pausePicture))
        #expect(RuleAction.mute.weight < RuleAction.pausePicture.weight && RuleAction.pausePicture.weight < RuleAction.pause.weight)
        let changes = try RuleChanges.parse(["whenCovered": "pause-picture", "whenFullscreen": "pause-picture"]).get()
        let rules = changes.applied(to: AgentRules())
        #expect(rules.whenCovered == .pausePicture && rules.whenFullscreen == .pausePicture && rules.pauseWhenCovered)
        #expect(rules.text(of: "whenCovered") == "pause-picture")
        // It is saved and read back under its name; a file that names it for whenFocused keeps the default.
        #expect(try JSONDecoder().decode(AgentRules.self, from: JSONEncoder().encode(rules)) == rules)
        let damaged = try JSONDecoder().decode(AgentRules.self, from: Data(#"{"whenFocused":"pause-picture"}"#.utf8))
        #expect(damaged.whenFocused == .run)
        if case .failure(let failure) = RuleChanges.parse(["whenFocused": "pause-picture"]) {
            #expect(failure.code == .invalidProperty && failure.message.contains("run, mute or pause"))
        } else {
            Issue.record("whenFocused took pause-picture")
        }
    }

    @Test func theDefaultsFollowWallpaperEngineOnWindows() {
        let rules = AgentRules()
        #expect(rules.whenFocused == .run && rules.whenCovered == .run && rules.whenFullscreen == .pausePicture)
        let defaults = AgentRules.soundDefaults
        #expect(defaults.whenFocused == .run && defaults.whenCovered == .run && defaults.whenFullscreen == .pausePicture)
        #expect(!rules.pauseWhenCovered)
    }

    @Test func aWallpaperThatPlaysSoundKeepsItAndOnlyItsPictureIsHeld() {
        let covered = DisplayConditions(focused: true, covered: true, fullscreen: true)
        // The defaults with sound: nothing holds the wallpaper; the full screen holds its picture.
        var result = Self.outcome(AgentRules(), covered, audible: true)
        #expect(result.holds.isEmpty && result.mutedBy.isEmpty && result.pictureHeldBy == ["whenFullscreen"] && result.holdsPictureOnly)
        // Without sound the same rule holds it, as `pause` does.
        result = Self.outcome(AgentRules(), covered, audible: false)
        #expect(result.holds == [.fullscreen] && result.pictureHeldBy.isEmpty)
        // Both rules on pause-picture.
        let both = AgentRules(whenCovered: .pausePicture, whenFullscreen: .pausePicture)
        result = Self.outcome(both, covered, audible: true)
        #expect(result.holds.isEmpty && result.pictureHeldBy == ["whenCovered", "whenFullscreen"])
        result = Self.outcome(both, covered, audible: false)
        #expect(result.holds == [.occluded, .fullscreen] && result.pictureHeldBy.isEmpty)
        // A rule that mutes leaves no sound to keep: the wallpaper is muted and held.
        result = Self.outcome(AgentRules(whenFocused: .mute), covered, audible: true)
        #expect(result.mutedBy == ["whenFocused"] && result.holds == [.fullscreen] && result.pictureHeldBy.isEmpty)
        // Another rule that pauses holds it anyway; the picture-only rule is still named.
        result = Self.outcome(AgentRules(whenFocused: .pause), covered, audible: true)
        #expect(result.holds == [.appFocused] && result.pictureHeldBy == ["whenFullscreen"])
        // pause-picture never stops, also with the window application closed.
        result = Self.outcome(both, covered, audible: true, open: false)
        #expect(result.stoppedBy.isEmpty && result.stopHeldBack.isEmpty)
        // Nothing holds: nothing is held.
        #expect(Self.outcome(AgentRules(), DisplayConditions(), audible: true) == RuleOutcome())
        // An application rule replaces the lists: no picture-only hold from them meanwhile.
        result = PlaybackRules.outcome(rules: both, display: covered, power: PowerState(), windowAppOpen: false, appRule: .run, audible: true)
        #expect(result == RuleOutcome())
    }

    /// Review of 1.1.0: nothing is heard at a volume of 0, whatever the kind; a scene or a page
    /// at volume 0 is then held as with `pause`.
    @Test func nothingIsHeardAtAVolumeOfZeroWhateverTheKind() {
        #expect(WallpaperSound.audible(kind: .scene, declaresSound: true, volume: 0.6))
        #expect(WallpaperSound.audible(kind: .scene, declaresSound: nil, volume: 0.5), "unreadable counts as sounding")
        #expect(!WallpaperSound.audible(kind: .scene, declaresSound: true, volume: 0))
        #expect(!WallpaperSound.audible(kind: .scene, declaresSound: nil, volume: 0))
        #expect(!WallpaperSound.audible(kind: .scene, declaresSound: false, volume: 1))
        #expect(WallpaperSound.audible(kind: .web, volume: 0.1) && !WallpaperSound.audible(kind: .web, volume: 0))
        #expect(WallpaperSound.audible(kind: .video, audioTrack: true, volume: 0.5))
        #expect(!WallpaperSound.audible(kind: .video, audioTrack: true, volume: 0))
        #expect(!WallpaperSound.audible(kind: .video, audioTrack: false, volume: 1))
        #expect(!WallpaperSound.audible(kind: .image, volume: 1))
        // What that makes of the full screen under the defaults.
        let full = DisplayConditions(covered: true, fullscreen: true)
        let silent = Self.outcome(AgentRules(), full, audible: WallpaperSound.audible(kind: .scene, declaresSound: true, volume: 0))
        #expect(silent.holds == [.fullscreen] && silent.pictureHeldBy.isEmpty)
    }

    @Test func theCoverHoldsAsAWholeOnlyWhatPlaysNoSound() {
        #expect(!PlaybackRules.coverHolds(.run, audible: false) && !PlaybackRules.coverHolds(.mute, audible: false))
        #expect(PlaybackRules.coverHolds(.pause, audible: true) && PlaybackRules.coverHolds(.stop, audible: true))
        #expect(!PlaybackRules.coverHolds(.pausePicture, audible: true) && PlaybackRules.coverHolds(.pausePicture, audible: false))
    }

    @Test func theDisplayStateNamesAPictureHeldAloneAndOnlyThen() throws {
        let none = PlaybackRuleState(conditions: DisplayConditions(), outcome: RuleOutcome(), muted: false)
        #expect(none.pictureHeldBy == nil)
        let object = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(none)) as? [String: Any])
        #expect(object["pictureHeldBy"] == nil, "a reply without a picture held reads as before")
        let held = PlaybackRuleState(conditions: DisplayConditions(covered: true, fullscreen: true),
                                     outcome: RuleOutcome(pictureHeldBy: ["whenFullscreen"]), muted: false)
        #expect(held.pictureHeldBy == ["whenFullscreen"] && held.soundKeptBy == ["whenFullscreen"])
        // Review of 1.1.0: a renderer that does not hold its picture (a video, a page) keeps the
        // sound rule named, but no held picture is reported.
        let playsOn = held.reporting(pictureHeld: false)
        #expect(playsOn.soundKeptBy == ["whenFullscreen"] && playsOn.pictureHeldBy == nil)
        let playsOnObject = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(playsOn)) as? [String: Any])
        #expect(playsOnObject["pictureHeldBy"] == nil && playsOnObject["soundKeptBy"] != nil)
        #expect(held.reporting(pictureHeld: true) == held && none.reporting(pictureHeld: true) == none)
        #expect(try JSONDecoder().decode(PlaybackRuleState.self, from: JSONEncoder().encode(held)) == held)
        // A reply of an older agent (no field) still decodes.
        let older = try JSONDecoder().decode(PlaybackRuleState.self, from: Data(#"""
            {"conditions":{"focused":false,"covered":false,"fullscreen":false,"otherAudio":false,"displayAsleep":false},
             "mutedBy":[],"stoppedBy":[],"stopHeldBack":[],"muted":false}
            """#.utf8))
        #expect(older == none)
    }

    @Test func savedRulesAreMovedToTheNewDefaultsOnce() throws {
        // A state as 1.0.0 saved it (invented values): the three rules move, the rest stays.
        var state = try JSONDecoder().decode(PersistedState.self, from: Data(#"""
            {"version":1,"displays":{},"rules":{"fps":24,"whenFocused":"pause","whenCovered":"stop","whenFullscreen":"mute",
             "audioGain":120,"msaa":"x4"}}
            """#.utf8))
        #expect(state.soundRulesMigration == nil)
        let changed = state.migrateSoundRules()
        #expect(changed == ["whenFocused", "whenCovered", "whenFullscreen"])
        let rules = try #require(state.rules)
        #expect(rules.whenFocused == .run && rules.whenCovered == .run && rules.whenFullscreen == .pausePicture)
        #expect(rules.fps == 24 && rules.audioGain == 120 && rules.msaa == .x4)
        #expect(state.soundRulesMigration == "1.1.0")
        // Once: a choice made afterwards is kept, also through a save and a load.
        state.rules?.whenCovered = .pause
        let again = try JSONDecoder().decode(PersistedState.self, from: JSONEncoder().encode(state))
        var reloaded = again
        #expect(reloaded.migrateSoundRules().isEmpty && reloaded.rules?.whenCovered == .pause && reloaded == again)
        // Rules that were the defaults already: nothing changes, the mark is set.
        var plain = PersistedState(rules: AgentRules())
        #expect(plain.migrateSoundRules().isEmpty && plain.soundRulesMigration == "1.1.0")
        // No saved rules: the mark is set, nothing else.
        var empty = PersistedState()
        #expect(empty.migrateSoundRules().isEmpty && empty.rules == nil && empty.soundRulesMigration == "1.1.0")
    }

    @Test func aSceneHasSoundWhenAnObjectCarriesASoundLayer() throws {
        func declares(_ text: String) -> Bool? { SceneSound.declares(sceneDescription: Data(text.utf8)) }
        #expect(declares(#"{"objects":[{"image":"models/a.json"},{"sound":["sounds/b.mp3"],"volume":0.5}]}"#) == true)
        #expect(declares(#"{"objects":[{"image":"models/a.json"},{"particle":"particles/c.json"}]}"#) == false)
        #expect(declares(#"{"camera":{},"general":{}}"#) == false, "no objects: no sound layer")
        #expect(declares(#"{"objects":[{"sound":null}]}"#) == false)
        // Wallpaper Engine's tolerances: a comment and a trailing comma.
        #expect(declares("{\"objects\":[{\"sound\":[\"x.ogg\"],},] // end\n}") == true)
        #expect(declares("not a scene") == nil, "unreadable: the agent counts it as one that may sound")

        // From the item folder: the loose file, and a loose file of the package's folder before the package.
        let scratch = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("dg-soundwins-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let loose = scratch.appendingPathComponent("scene.json")
        try Data(#"{"objects":[{"sound":["sounds/b.mp3"]}]}"#.utf8).write(to: loose)
        #expect(SceneSound.declares(payload: loose) == true)
        #expect(SceneSound.declares(payload: scratch.appendingPathComponent("scene.pkg")) == true, "the loose file wins over the package")
        let named = scratch.appendingPathComponent("other.json")
        try Data(#"{"objects":[{"image":"a.json"}]}"#.utf8).write(to: named)
        #expect(SceneSound.declares(payload: scratch.appendingPathComponent("scene.pkg"), sceneFile: "other.json") == false)
        #expect(SceneSound.declares(payload: scratch.appendingPathComponent("missing.json")) == nil)
        // A package that is not one (no loose file of that name): unreadable.
        let bogus = scratch.appendingPathComponent("sub", isDirectory: true)
        try FileManager.default.createDirectory(at: bogus, withIntermediateDirectories: true)
        try Data("PKGV0001 broken".utf8).write(to: bogus.appendingPathComponent("scene.pkg"))
        #expect(SceneSound.declares(payload: bogus.appendingPathComponent("scene.pkg")) == nil)
        // A name that leaves the folder is not followed.
        #expect(SceneSound.declares(payload: bogus.appendingPathComponent("scene.pkg"), sceneFile: "../scene.json") == nil)
    }

    @Test func aSceneWhosePictureAloneIsHeldIsDrawnSlowerWhereItsHostCanChangeTheRateLive() {
        #expect(PictureHold.sceneFrameRate == 10)
        #expect(PictureHold.sceneFrameRate(wanted: 30, held: true, hostTakesFrameRate: true) == 10)
        #expect(PictureHold.sceneFrameRate(wanted: 30, held: true, hostTakesFrameRate: false) == 30, "a host that would load again plays on as it is")
        #expect(PictureHold.sceneFrameRate(wanted: 30, held: false, hostTakesFrameRate: true) == 30)
        #expect(PictureHold.sceneFrameRate(wanted: 5, held: true, hostTakesFrameRate: true) == 5, "never faster than asked")
    }
}
