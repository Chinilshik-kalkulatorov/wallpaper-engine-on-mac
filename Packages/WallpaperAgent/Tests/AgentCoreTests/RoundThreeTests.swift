import CoreGraphics
import Foundation
import Testing
@testable import AgentCore

/// Round 3 of 1.0.0 without a screen (docs/02-architecture.md, "Increment 11 contract", round 3):
/// application rules, hot keys, profiles, the screensaver's source per display, the picture kind,
/// files and folders the owner chooses for a web wallpaper, and the new fields of `set`. Bundle
/// identifiers, paths and display UUIDs are invented.
@Suite("Round 3: application rules")
struct RoundThreeAppRuleTests {
    static func rule(_ object: [String: Any]) -> Result<AppRule, Failure> { AppRule.parse(object) }

    @Test func aRuleIsReadWrittenAndSavedInItsRequestShape() throws {
        let raw: [String: Any] = ["app": "com.example.game", "name": "Game", "condition": "fullscreen", "action": "loadwallpaper",
                                  "target": ["path": "/tmp/x/item", "muted": false]]
        let rule = try Self.rule(raw).get()
        #expect(rule.app == "com.example.game" && rule.name == "Game" && rule.condition == .fullscreen && rule.action == .loadwallpaper)
        guard case .wallpaper(let item)? = rule.target else { Issue.record("no wallpaper target"); return }
        #expect(item.path == "/tmp/x/item" && !item.muted)
        // The same through the saved state and a reply (`Codable` goes through the request shape).
        let data = try JSONEncoder().encode([rule])
        #expect(try JSONDecoder().decode([AppRule].self, from: data) == [rule])
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        #expect(object[0]["condition"] as? String == "fullscreen" && (object[0]["target"] as? [String: Any])?["path"] as? String == "/tmp/x/item")
        // A name is the bundle identifier when none is given; a target may be a bare path.
        let plain = try Self.rule(["app": "com.example.a", "condition": "running", "action": "loadwallpaper", "target": "/tmp/a.png"]).get()
        #expect(plain.name == "com.example.a")
        #expect(plain.target == .wallpaper(PlaylistItem(key: LoadTarget.itemKey, path: "/tmp/a.png")))
        let named = try Self.rule(["app": "com.example.a", "condition": "playingaudio", "action": "loadplaylist", "target": "Вечер"]).get()
        #expect(named.target == .playlistNamed("Вечер"))
    }

    @Test func aRuleThatCannotBeUsedIsRefusedWithItsReason() {
        func code(_ object: [String: Any]) -> String {
            switch Self.rule(object) {
            case .success: return "ok"
            case .failure(let failure): return failure.code.rawValue
            }
        }
        #expect(code(["condition": "running", "action": "pause"]) == "bad-request", "no app")
        #expect(code(["app": "not a bundle id", "condition": "running", "action": "pause"]) == "invalid-property")
        #expect(code(["app": "com.example.a", "condition": "maximized", "action": "pause"]) == "invalid-property", "macOS has no maximized")
        #expect(code(["app": "com.example.a", "condition": "running", "action": "hide"]) == "invalid-property")
        #expect(code(["app": "com.example.a", "condition": "running", "action": "loadprofile"]) == "bad-request", "a load needs its target")
        #expect(code(["app": "com.example.a", "condition": "running", "action": "pause", "target": "x"]) == "bad-request")
        #expect(code(["app": "com.example.a", "condition": "running", "action": "pause", "colour": "red"]) == "bad-request")
        #expect(code(["app": "com.example.a", "condition": "running", "action": "loadwallpaper", "target": "relative/path"]) == "bad-request")
        for condition in AppRuleCondition.allCases {
            for action in AppRuleAction.allCases where !action.loads {
                #expect(code(["app": "com.example.a", "condition": condition.rawValue, "action": action.rawValue]) == "ok")
            }
        }
        let many = Array(repeating: ["app": "com.example.a", "condition": "running", "action": "pause"] as [String: Any], count: 101)
        if case .success = AppRule.parseList(many) { Issue.record("101 rules were taken") }
        #expect((try? AppRule.parseList([]).get()) == [], "an empty list removes every rule")
    }

    @Test func theFirstRuleThatHoldsWinsOnTheDisplaysItHoldsOn() {
        let rules = [AppRule(app: "com.example.player", condition: .playingaudio, action: .mute),
                     AppRule(app: "com.example.editor", condition: .focused, action: .pause),
                     AppRule(app: "com.example.game", condition: .fullscreen, action: .pauseall),
                     AppRule(app: "com.example.game", condition: .running, action: .stop)]
        let displays: [UInt32] = [1, 2]
        #expect(AppRules.match(rules, observation: AppObservation(), displays: displays) == nil)
        // The editor in front on display 2 only.
        var seen = AppObservation(running: ["com.example.editor"], focused: [2: ["com.example.editor"]])
        var match = AppRules.match(rules, observation: seen, displays: displays)
        #expect(match?.index == 1 && match?.holdsOn == [2] && match?.appliesTo == [2])
        #expect(match?.playback(on: 2) == .pause && match?.playback(on: 1) == nil)
        // The game runs: rule 3 holds everywhere; its fullscreen rule (2) comes first once it fills display 1.
        seen = AppObservation(running: ["com.example.game"])
        match = AppRules.match(rules, observation: seen, displays: displays)
        #expect(match?.index == 3 && match?.appliesTo == [1, 2] && match?.playback(on: 1) == .stop)
        seen.fullscreen = [1: ["com.example.game"]]
        match = AppRules.match(rules, observation: seen, displays: displays)
        #expect(match?.index == 2 && match?.holdsOn == [1] && match?.appliesTo == [1, 2], "pauseall acts on every display")
        #expect(match?.playback(on: 2) == .pause)
        // Sound of the player wins over everything after it.
        seen.playingAudio = ["com.example.player"]
        match = AppRules.match(rules, observation: seen, displays: displays)
        #expect(match?.index == 0 && match?.playback(on: 1) == .mute)
        // A loading rule acts on no playback.
        let load = AppRule(app: "com.example.game", condition: .running, action: .loadprofile, target: .profileNamed("Игра"))
        let loading = AppRules.match([load], observation: AppObservation(running: ["com.example.game"]), displays: displays)
        #expect(loading?.playback(on: 1) == nil && loading?.appliesTo == [1, 2])
        // A rule of every display holds without a display.
        #expect(AppRules.match([load], observation: AppObservation(running: ["com.example.game"]), displays: [])?.index == 0)
    }

    @Test func theRuleThatHoldsOverridesTheListsAboutOtherApplicationsOnly() {
        let rules = AgentRules(onBattery: .pause, whenFocused: .pause, whenCovered: .pause, whenFullscreen: .stop, whenOtherAudio: .mute)
        let busy = DisplayConditions(focused: true, covered: true, fullscreen: true, otherAudio: true)
        let power = PowerState(onBattery: true)
        let lists = PlaybackRules.outcome(rules: rules, display: busy, power: power, windowAppOpen: false)
        #expect(lists.holds.isSuperset(of: [.appFocused, .occluded, .fullscreen, .battery]) && lists.stoppedBy == ["whenFullscreen"])
        // «Продолжать работу»: the four lists say nothing; the battery still holds.
        let run = PlaybackRules.outcome(rules: rules, display: busy, power: power, windowAppOpen: false, appRule: .run)
        #expect(run.holds == [.battery] && run.mutedBy.isEmpty && run.stoppedBy.isEmpty)
        let mute = PlaybackRules.outcome(rules: rules, display: busy, power: PowerState(), windowAppOpen: false, appRule: .mute)
        #expect(mute.holds.isEmpty && mute.mutedBy == [AppRules.ruleName])
        let pause = PlaybackRules.outcome(rules: AgentRules(), display: DisplayConditions(), power: PowerState(), windowAppOpen: false, appRule: .pause)
        #expect(pause.holds == [.appRule] && PlaybackRules.ownReasons.contains(.appRule))
        let stop = PlaybackRules.outcome(rules: AgentRules(), display: DisplayConditions(), power: PowerState(), windowAppOpen: false, appRule: .stop)
        #expect(stop.stoppedBy == [AppRules.ruleName] && stop.holds == [.appRule])
        let held = PlaybackRules.outcome(rules: AgentRules(), display: DisplayConditions(), power: PowerState(), windowAppOpen: true, appRule: .stop)
        #expect(held.stoppedBy.isEmpty && held.stopHeldBack == [AppRules.ruleName], "no rule unloads while the window is open")
        // The pause of a rule keeps the picture the owner can still see; the reason has words.
        #expect(PausePolicy(reasons: [.appRule]).keepsPicture)
        #expect(MenuText.reason("app-rule") == "правило для приложения")
        var policy = PausePolicy()
        #expect(policy.handle(.rule(.appRule, holds: true)) == .pause && policy.handle(.rule(.appRule, holds: false)) == .play)
    }

    @Test func whatTheRulesLookAtComesFromTheWindowListWithoutTitles() {
        let display = CGRect(x: 0, y: 0, width: 1470, height: 956)
        let windows = [ScreenWindow(number: 1, owner: "com.example.editor", layer: 0, bounds: CGRect(x: 100, y: 100, width: 600, height: 400)),
                       ScreenWindow(number: 2, owner: "com.example.game", layer: 0, bounds: display),
                       ScreenWindow(number: 3, owner: "com.example.menu", layer: 25, bounds: CGRect(x: 0, y: 0, width: 1470, height: 24)),
                       ScreenWindow(number: 4, owner: "com.example.ghost", layer: 0, bounds: display, alpha: 0),
                       ScreenWindow(number: 5, owner: "com.example.far", layer: 0, bounds: CGRect(x: 3000, y: 0, width: 800, height: 600))]
        #expect(AppRules.applicationsWithWindows(on: display, windows: windows) == ["com.example.editor", "com.example.game"])
        #expect(AppRules.applicationsFillingDisplay(display, windows: windows) == ["com.example.game"])
        #expect(AppRules.applicationsFillingDisplay(display, windows: windows, own: [2]).isEmpty)
        let reads = AppRules.reads([AppRule(app: "com.example.a", condition: .playingaudio, action: .mute)])
        #expect(reads.audio && !reads.windows && !reads.frontmost && !reads.running)
        let windowsNeeded = AppRules.reads([AppRule(app: "com.example.a", condition: .focused, action: .pause)])
        #expect(windowsNeeded.windows && windowsNeeded.frontmost)
    }
}

@Suite("Round 3: hot keys")
struct RoundThreeHotkeyTests {
    static func hotkey(_ object: [String: Any]) -> Result<HotkeySpec, Failure> { HotkeySpec.parse(object) }

    @Test func aHotKeyIsReadWithItsCombinationAndAction() throws {
        let pause = try Self.hotkey(["action": "pause", "keyCode": 35, "modifiers": ["command", "control", "option"]]).get()
        #expect(pause.keyText == "⌃⌥⌘P" && pause.combination == "35|control+option+command")
        #expect(pause.carbonModifiers == (1 << 8 | 1 << 11 | 1 << 12), "cmdKey, optionKey, controlKey")
        #expect(pause.systemRefusal == nil)
        let wallpaper = try Self.hotkey(["action": "wallpaper", "keyCode": 18, "modifiers": ["control", "shift"], "value": "/tmp/x/item",
                                         "display": 7, "title": "Море"]).get()
        #expect(wallpaper.value == .wallpaper(PlaylistItem(key: LoadTarget.itemKey, path: "/tmp/x/item")) && wallpaper.display == 7)
        let data = try JSONEncoder().encode([pause, wallpaper])
        #expect(try JSONDecoder().decode([HotkeySpec].self, from: data) == [pause, wallpaper])
        let shiftF1 = try Self.hotkey(["action": "screensaver", "keyCode": 122, "modifiers": ["shift"]]).get()
        #expect(shiftF1.keyText == "⇧F1", "Wallpaper Engine's own example: Shift + F1")
        let state = HotkeyState(spec: wallpaper, registered: true, error: nil, presses: 2)
        #expect(state.keys == "⌃⇧1" && state.modifiers == ["control", "shift"] && state.value == .object(["path": .string("/tmp/x/item"), "muted": .bool(true)]))
        #expect(HotkeyRegistrarKind.choose(defaultRuntime: true) == .system && HotkeyRegistrarKind.choose(defaultRuntime: false) == .test)
        #expect(HotkeyProbe.passed)
    }

    /// Review of round 3: a display id changes between starts; a hot key keeps the display's UUID.
    @Test func aHotKeysDisplayIsKeptByItsUUID() throws {
        let byUUID = try Self.hotkey(["action": "playlist", "keyCode": 19, "modifiers": ["control"], "value": "Вечер",
                                      "display": "37D8832A-2D66-02CA-B9F7-8F30A301B230"]).get()
        #expect(byUUID.displayUUID == "37D8832A-2D66-02CA-B9F7-8F30A301B230" && byUUID.display == nil && byUUID.namesDisplay)
        #expect(byUUID.jsonObject["display"] as? String == "37D8832A-2D66-02CA-B9F7-8F30A301B230")
        let data = try JSONEncoder().encode(byUUID)
        #expect(try JSONDecoder().decode(HotkeySpec.self, from: data) == byUUID, "saved and read back by its UUID")
        let state = HotkeyState(spec: byUUID, registered: true, error: nil, presses: 0)
        #expect(state.displayUUID == byUUID.displayUUID && state.display == nil)
        for bad: Any in ["", true, -1, String(repeating: "x", count: 101), "a\nb"] {
            if case .success = Self.hotkey(["action": "wallpaper", "keyCode": 18, "modifiers": ["control"], "value": "/tmp/x", "display": bad]) {
                Issue.record("taken as a display: \(bad)")
            }
        }
        if case .success = Self.hotkey(["action": "pause", "keyCode": 18, "modifiers": ["control"], "display": "37D8832A"]) {
            Issue.record("pause takes no display")
        }
        #expect(!(try Self.hotkey(["action": "pause", "keyCode": 18, "modifiers": ["control"]]).get().namesDisplay))
    }

    @Test func aCombinationThatCannotWorkIsRefusedOrMarked() {
        func code(_ object: [String: Any]) -> String {
            switch Self.hotkey(object) {
            case .success: return "ok"
            case .failure(let failure): return failure.code.rawValue
            }
        }
        #expect(code(["action": "pause", "keyCode": 35, "modifiers": []]) == "invalid-property", "a modifier is needed")
        #expect(code(["action": "pause", "keyCode": 35, "modifiers": ["shift"]]) == "invalid-property", "Shift alone only with a function key")
        #expect(code(["action": "pause", "keyCode": 128, "modifiers": ["command"]]) == "invalid-property")
        #expect(code(["action": "pause", "keyCode": 35, "modifiers": ["hyper"]]) == "invalid-property")
        #expect(code(["action": "toggleicons", "keyCode": 35, "modifiers": ["command"]]) == "invalid-property", "no hide icons on macOS")
        #expect(code(["action": "screenshot", "keyCode": 35, "modifiers": ["command"]]) == "invalid-property")
        #expect(code(["action": "windoweditor", "keyCode": 35, "modifiers": ["command"]]) == "invalid-property")
        #expect(code(["action": "profile", "keyCode": 35, "modifiers": ["command"]]) == "bad-request", "a profile needs its name")
        #expect(code(["action": "pause", "keyCode": 35, "modifiers": ["command"], "value": "x"]) == "bad-request")
        #expect(code(["action": "pause", "keyCode": 35, "modifiers": ["command"], "display": 1]) == "bad-request")
        let optionOnly = try? Self.hotkey(["action": "mute", "keyCode": 46, "modifiers": ["option"]]).get()
        #expect(optionOnly?.systemRefusal != nil, "macOS refuses Option alone since macOS 15")
        let twice: [[String: Any]] = [["action": "pause", "keyCode": 35, "modifiers": ["command", "option"]],
                                      ["action": "mute", "keyCode": 35, "modifiers": ["option", "command"]]]
        guard case .failure(let failure) = HotkeySpec.parseList(twice) else { Issue.record("the same combination twice was taken"); return }
        #expect(failure.code == .invalidProperty && failure.message.contains("⌥⌘P"))
    }
}

@Suite("Round 3: profiles")
struct RoundThreeProfileTests {
    static let spec = try! PlaylistSpec.parse(["name": "Вечер", "items": [["key": "a", "path": "/tmp/a"], ["key": "b", "path": "/tmp/b"]],
                                               "mode": "timer", "interval": 600]).get()

    @Test func aProfileIsReadAndWrittenInItsShape() throws {
        let raw: [String: Any] = ["layout": "separate",
                                  "all": ["wallpaper": ["path": "/tmp/main", "muted": false]],
                                  "displays": ["UUID-ONE": ["playlist": Self.spec.jsonObject], "UUID-TWO": ["none": true]]]
        let profile = try ProfileSpec.parse(raw).get()
        #expect(profile.layout == .separate && profile.shownEntries == 2)
        #expect(profile.displays["UUID-TWO"] == ProfileEntry.none)
        let data = try JSONEncoder().encode(NamedProfile(name: "Работа", profile: profile))
        #expect(try JSONDecoder().decode(NamedProfile.self, from: data).profile == profile)
        #expect(try ProfileSpec.parse(profile.jsonObject).get() == profile)
        for bad: [String: Any] in [["layout": "grid"], ["all": ["wallpaper": "/tmp/a", "none": true]], ["displays": ["X": ["none": false]]],
                                   ["extra": 1], ["displays": ["X": ["playlist": ["name": "empty", "items": []]]]]] {
            if case .success = ProfileSpec.parse(bad) { Issue.record("taken: \(bad)") }
        }
        #expect(ProfileSpec.nameProblem("") != nil && ProfileSpec.nameProblem("a\nb") != nil && ProfileSpec.nameProblem("Работа") == nil)
    }

    @Test func whatIsSavedBecomesAProfileAndComesBackAsSavedEntries() throws {
        let reading = PlaylistClockReading(wall: 1_800_000_000, monotonic: 50)
        var runner = PlaylistRunner(spec: Self.spec, at: reading, seed: 3)
        _ = runner.step(.next)
        let fromPlaylist = ProfileEntry(entry: PersistedState.Entry(path: nil, playlist: runner))
        guard case .playlist(let saved) = fromPlaylist else { Issue.record("not a playlist"); return }
        #expect(saved.start == runner.current, "the playlist comes back at the item that showed")
        let fromWallpaper = ProfileEntry(entry: PersistedState.Entry(path: "/tmp/w", muted: false, properties: ["speed": .number(3)], engine: "wm"))
        #expect(fromWallpaper == .wallpaper(PlaylistItem(key: ProfileEntry.itemKey, path: "/tmp/w", muted: false, properties: ["speed": .number(3)],
                                                         engine: "wm")))
        #expect(ProfileEntry(entry: PersistedState.Entry(path: nil)) == ProfileEntry.none)
        // Back into the saved state: in `separate` the displays' own entries, in `clone` only the one of every display.
        let separate = ProfileSpec(layout: .separate, all: fromWallpaper, displays: ["UUID-ONE": fromPlaylist])
        let snapshot = separate.snapshot(at: reading, seed: 1, separate: nil)
        #expect(snapshot.layout == nil && snapshot.all?.path == "/tmp/w" && snapshot.all?.engine == "wm" && snapshot.all?.muted == false)
        #expect(snapshot.displays["UUID-ONE"]?.playlist?.current == runner.current)
        let kept = SavedWallpapers(all: PersistedState.Entry(path: "/tmp/kept"), displays: [:])
        let clone = ProfileSpec(layout: .clone, all: fromWallpaper, displays: ["UUID-ONE": fromPlaylist]).snapshot(at: reading, seed: 1, separate: kept)
        #expect(clone.layout == .clone && clone.displays.isEmpty && clone.separate == kept)
    }

    @Test func theCataloguesProfilesComeFirstAndTheAgentKeepsItsOwn() throws {
        let mine = NamedProfile(name: "Мой", profile: ProfileSpec(all: ProfileEntry.none))
        let theirs = NamedProfile(name: "Мой", profile: ProfileSpec(layout: .clone, all: .wallpaper(PlaylistItem(key: "profile", path: "/tmp/c"))))
        let other = NamedProfile(name: "Другой", profile: ProfileSpec())
        let merged = ProfileBook.merged(catalogue: [theirs], own: [mine, other])
        #expect(merged.map(\.profile.name) == ["Мой", "Другой"] && merged.map(\.origin) == ["catalogue", "agent"])
        #expect(ProfileBook.find("Мой", catalogue: [theirs], own: [mine])?.profile.layout == .clone)
        #expect(ProfileBook.summaries(catalogue: [theirs], own: [other]).map(\.entries) == [1, 0])
        var list = try ProfileBook.saving(mine, into: [other]).get()
        list = try ProfileBook.saving(NamedProfile(name: "Другой", profile: ProfileSpec(layout: .span)), into: list).get()
        #expect(list.map(\.name) == ["Другой", "Мой"] && list[0].profile.layout == .span, "a name is replaced in its place")
        let full = (0..<ProfileBook.maximumOwn).map { NamedProfile(name: "p\($0)", profile: ProfileSpec()) }
        if case .success = ProfileBook.saving(mine, into: full) { Issue.record("more than the limit") }
        // A profile in the catalogue file.
        let file = #"{"profiles":[{"name":"Работа","profile":{"layout":"separate","all":{"wallpaper":"/tmp/w"}}},{"name":"","profile":{}},{"name":"Bad","profile":{"layout":"x"}}]}"#
        let catalogue = try AgentCatalogue.parse(Data(file.utf8))
        #expect(catalogue.profiles.map(\.name) == ["Работа"] && catalogue.skipped.count == 2)
    }

    @Test func theTrayListsTheProfiles() throws {
        var state = AgentState(pid: 1, level: "desktop", levelValue: -1, displays: [], process: ProcessStats(footprintBytes: 1, cpuSeconds: 0, uptimeSeconds: 0))
        #expect(!StatusMenu.entries(state: state, appBundle: nil).contains { $0.title == MenuText.savedProfiles })
        state.profiles = [ProfileSummary(name: "Работа", layout: "separate", entries: 1, origin: "agent")]
        let entries = StatusMenu.entries(state: state, appBundle: nil, catalogue: .empty)
        let submenu = try #require(entries.first { $0.title == MenuText.savedProfiles })
        #expect(submenu.children?.map(\.action) == ["saved-profile:0"] && submenu.children?.first?.title == "Работа")
        let titles = entries.map(\.title)
        #expect(titles.firstIndex(of: MenuText.savedProfiles) == (titles.firstIndex(of: MenuText.savedPlaylists) ?? -9) + 1)
        #expect(StatusMenu.profileIndex(action: "saved-profile:0") == 0 && StatusMenu.profileIndex(action: "recent:0") == nil)
        state.profiles = []
        #expect(StatusMenu.entries(state: state, appBundle: nil).first { $0.title == MenuText.savedProfiles }?.children?.first?.enabled == false)
    }
}

@Suite("Round 3: requests and state")
struct RoundThreeRequestTests {
    static func parse(_ line: String) -> Result<ControlRequest, RequestError> { ControlRequest.parse(line: line) }

    @Test func setTakesAFadeAndAnEmptiedStorage() throws {
        let fade = try Self.parse(#"{"request":"set","path":"/tmp/a","transition":"fade","transitionSeconds":2.5,"resetStorage":true}"#).get()
        #expect(fade == .set(path: "/tmp/a", display: nil, muted: true, fade: 2.5, resetStorage: true))
        #expect(try Self.parse(fade.encodedLine()).get() == fade)
        let plain = try Self.parse(#"{"request":"set","path":"/tmp/a"}"#).get()
        #expect(plain == .set(path: "/tmp/a", display: nil, muted: true), "the line of before means what it meant")
        #expect(!plain.encodedLine().contains("transition") && !plain.encodedLine().contains("resetStorage"))
        let defaultFade = try Self.parse(#"{"request":"set","path":"/tmp/a","transition":"fade"}"#).get()
        #expect(defaultFade == .set(path: "/tmp/a", display: nil, muted: true, fade: PlaylistSpec.defaultTransitionSeconds))
        #expect(try Self.parse(#"{"request":"set","path":"/tmp/a","transition":"none"}"#).get() == plain)
        for bad in [#"{"request":"set","path":"/tmp/a","transition":"dissolve"}"#, #"{"request":"set","path":"/tmp/a","transitionSeconds":1}"#,
                    #"{"request":"set","path":"/tmp/a","transition":"fade","transitionSeconds":9}"#, #"{"request":"set","path":"/tmp/a","resetStorage":1}"#] {
            if case .success = Self.parse(bad) { Issue.record("taken: \(bad)") }
        }
    }

    @Test func theNewRequestsAreReadAndWrittenAgain() throws {
        let lines = [#"{"request":"set-app-rules","rules":[{"app":"com.example.a","condition":"focused","action":"mute"}]}"#,
                     #"{"request":"set-app-rules","rules":[]}"#,
                     #"{"request":"set-hotkeys","hotkeys":[{"action":"nextwallpaper","keyCode":124,"modifiers":["control","option"]}]}"#,
                     #"{"request":"profile","action":"save","name":"Работа"}"#,
                     #"{"request":"profile","action":"load","profile":{"layout":"clone","all":{"none":true}}}"#,
                     #"{"request":"profile","action":"delete","name":"Работа"}"#,
                     #"{"request":"reset-web-storage","path":"/tmp/item"}"#]
        for line in lines {
            let request = try Self.parse(line).get()
            #expect(try Self.parse(request.encodedLine()).get() == request, "\(line)")
        }
        #expect(try Self.parse(lines[0]).get().name == "set-app-rules")
        #expect(try Self.parse(lines[6]).get().name == "reset-web-storage")
        for bad in [#"{"request":"set-app-rules"}"#, #"{"request":"set-hotkeys","hotkeys":{}}"#, #"{"request":"profile","action":"rename","name":"x"}"#,
                    #"{"request":"profile","action":"save"}"#, #"{"request":"profile","action":"save","name":"x","profile":{}}"#,
                    #"{"request":"reset-web-storage","path":"relative"}"#] {
            if case .success = Self.parse(bad) { Issue.record("taken: \(bad)") }
        }
        guard case .failure(let unknown) = Self.parse(#"{"request":"frobnicate"}"#) else { return }
        #expect(unknown.message.contains("set-app-rules") && unknown.message.contains("reset-web-storage"))
    }

    @Test func theStateAndTheReplyCarryTheNewBlocks() throws {
        var state = AgentState(pid: 1, level: "desktop", levelValue: -1, displays: [], process: ProcessStats(footprintBytes: 1, cpuSeconds: 0, uptimeSeconds: 0))
        let rule = AppRule(app: "com.example.a", condition: .running, action: .pause)
        let match = AppRuleMatch(index: 0, rule: rule, holdsOn: [1], appliesTo: [1])
        let hotkey = HotkeySpec(action: .mute, keyCode: 46, modifiers: [.control, .command])
        state = state.withRoundThree(appRules: [rule], activeAppRule: ActiveAppRuleState(match: match, since: 1),
                                     hotkeys: [HotkeyState(spec: hotkey, registered: false, error: "taken", presses: 0)], hotkeyRegistrar: "test",
                                     profiles: [ProfileSummary(name: "P", layout: "separate", entries: 0, origin: "agent")])
        let profile = ProfileSpec(layout: .span, all: ProfileEntry.none)
        let line = ControlReply(failure: nil, state: state, profile: profile).encodedLine()
        let decoded = try ControlReply.decode(line: line)
        #expect(decoded.profile == profile && decoded.state.appRules == [rule] && decoded.state.activeAppRule?.action == "pause")
        #expect(decoded.state.hotkeys?.first?.registered == false && decoded.state.hotkeyRegistrar == "test" && decoded.state.profiles?.count == 1)
        let object = try #require(try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
        #expect((object["profile"] as? [String: Any])?["layout"] as? String == "span")
        #expect(AgentState.currentVersion == 2, "message shapes stay version 2")
        #expect(ErrorCode(rawValue: "no-profile") == .noProfile)
        let names = AgentCapability.names(sceneHostAvailable: true)
        #expect(Set(["app-rules", "profiles", "screensaver-displays", "image", "web-user-files", "reset-web-storage", "set-transition"]).isSubset(of: Set(names)))
        #expect(names.contains("hotkeys") == HotkeyProbe.passed)
    }

    @Test func theControlToolSpeaksTheNewRequests() throws {
        let scratch = try Scratch()
        func action(_ arguments: [String]) throws -> ClientInvocation.Action {
            try ClientInvocation.parse(arguments, currentDirectory: scratch.url.path, home: "/Users/nobody").action
        }
        #expect(try action(["set", "/tmp/a", "--transition", "fade", "--transition-seconds", "0.5", "--reset-storage"])
            == .request(.set(path: "/tmp/a", display: nil, muted: true, fade: 0.5, resetStorage: true)))
        #expect(throws: (any Error).self) { try action(["set", "/tmp/a", "--transition-seconds", "0.5"]) }
        #expect(throws: (any Error).self) { try action(["stop", "--reset-storage"]) }
        #expect(try action(["reset-web-storage", "/tmp/item"]) == .request(.resetWebStorage(path: "/tmp/item")))
        #expect(try action(["profile", "save", "Работа"]) == .request(.profile(action: .save, name: "Работа", profile: nil)))
        #expect(try action(["profile", "delete", "Работа"]) == .request(.profile(action: .delete, name: "Работа", profile: nil)))
        try scratch.write("p.json", #"{"layout":"clone","all":{"none":true}}"#)
        #expect(try action(["profile", "load", "--file", "p.json"]) == .request(.profile(action: .load, name: nil, profile: ProfileSpec(layout: .clone, all: ProfileEntry.none))))
        try scratch.write("rules.json", #"[{"app":"com.example.a","condition":"running","action":"pause"}]"#)
        #expect(try action(["set-app-rules", "--file", "rules.json"]) == .request(.setAppRules(rules: [AppRule(app: "com.example.a", condition: .running, action: .pause)])))
        try scratch.write("keys.json", #"{"hotkeys":[{"action":"pause","keyCode":35,"modifiers":["command","option"]}]}"#)
        #expect(try action(["set-hotkeys", "--file", "keys.json"]) == .request(.setHotkeys(hotkeys: [HotkeySpec(action: .pause, keyCode: 35, modifiers: [.command, .option])])))
        #expect(try action(["app-rules"]) == .appRules && action(["hotkeys"]) == .hotkeys && action(["profiles"]) == .profiles)
        let one = try action(["set-screensaver", "source=current", "--for-display", "UUID-ONE"])
        #expect(one == .request(.setScreensaver(screensaver: ScreensaverChanges(displays: ["UUID-ONE": .some(.current)]))))
        #expect(throws: (any Error).self) { try action(["set-screensaver", "enabled=true", "--for-display", "UUID-ONE"]) }
    }
}

@Suite("Round 3: screensaver per display, pictures, chosen files")
struct RoundThreeKindsTests {
    @Test func theScreensaverTakesASourcePerDisplay() throws {
        let item = PlaylistItem(key: ScreensaverSource.itemKey, path: "/tmp/saver")
        let changes = try ScreensaverChanges.parse(["displays": ["UUID-ONE": ["path": "/tmp/saver"], "UUID-TWO": "current"]]).get()
        var settings = changes.applied(to: ScreensaverSettings())
        #expect(settings.displays == ["UUID-ONE": .item(item), "UUID-TWO": .current])
        #expect(settings.source(forDisplayUUID: "UUID-ONE") == .item(item) && settings.source(forDisplayUUID: "UUID-THREE") == .current)
        #expect(settings.differences(from: ScreensaverSettings()) == ["displays"])
        // A null gives a display the common source again; other displays keep theirs.
        settings = try ScreensaverChanges.parse(["displays": ["UUID-ONE": NSNull()]]).get().applied(to: settings)
        #expect(settings.displays == ["UUID-TWO": .current])
        let data = try JSONEncoder().encode(settings)
        #expect(try JSONDecoder().decode(ScreensaverSettings.self, from: data) == settings)
        // A file of before has none, and one without any writes none.
        let old = try JSONDecoder().decode(ScreensaverSettings.self, from: Data(#"{"enabled":true,"idleMinutes":5,"source":"current","respectMedia":true}"#.utf8))
        #expect(old.displays.isEmpty && old.enabled)
        #expect(!String(decoding: try JSONEncoder().encode(ScreensaverSettings()), as: UTF8.self).contains("displays"))
        #expect(ScreensaverStatus(settings: settings, active: false, idleSeconds: 0, startsIn: nil, blockedBy: nil, intendedLevel: 1000,
                                  hiddenTestWindows: true, idleSource: "test-hook", mediaSource: "test-hook").displays == ["UUID-TWO": .current])
        for bad: [String: Any] in [["displays": ["": "current"]], ["displays": ["X": "own"]], ["displays": "current"]] {
            if case .success = ScreensaverChanges.parse(bad) { Issue.record("taken: \(bad)") }
        }
    }

    @Test func aPictureFileIsThePictureKind() throws {
        let scratch = try Scratch()
        for name in ["a.png", "b.JPG", "c.jpeg", "d.heic", "e.gif", "f.HEIF"] {
            let file = try scratch.write(name, "x")
            #expect(try ItemResolver.resolve(path: file.path).get().kind == .image, "\(name)")
        }
        let clip = try scratch.write("clip.mp4", "x")
        #expect(try ItemResolver.resolve(path: clip.path).get().kind == .video, "every other file stays a video")
        #expect(ItemKind.image.rawValue == "image")
    }

    @Test func onlyTheChosenFilesAndFoldersAreServed() throws {
        let scratch = try Scratch()
        let chosen = try scratch.write("pictures/sea.png", "sea")
        try scratch.write("pictures/sky.png", "sky")
        try scratch.write("folder/one.png", "one")
        try scratch.write("folder/deep/two.png", "two")
        try scratch.write("folder/.hidden", "no")
        try scratch.write("secret.txt", "no")
        try FileManager.default.createSymbolicLink(atPath: scratch.url.appendingPathComponent("folder/out.txt").path,
                                                   withDestinationPath: scratch.url.appendingPathComponent("secret.txt").path)
        let folder = scratch.url.appendingPathComponent("folder").path
        let files = WebUserFiles(files: [chosen.path], folders: [folder])
        let fileAddress = try #require(files.address(forFile: chosen.path))
        #expect(fileAddress == "~user/f0/sea.png" && files.address(forFolder: folder) == "~user/d0")
        #expect(try files.resolve(relative: fileAddress).get().lastPathComponent == "sea.png")
        #expect(try files.resolve(relative: "~user/d0/deep/two.png").get().lastPathComponent == "two.png")
        let refused = ["~user/f0/sky.png", "~user/f1/sea.png", "~user/f00/sea.png", "~user/f-0/sea.png", "~user/f/sea.png",
                       "~user/f0", "~user/f0/sea.png/x", "~user/d0/.hidden", "~user/d0/out.txt", "~user/d0/../secret.txt",
                       "~user/d0", "~user/d1/one.png", "~user/x0/one.png", "~user" + chosen.path, "~user" + folder + "/one.png"]
        for relative in refused {
            if case .success = files.resolve(relative: relative) { Issue.record("served: \(relative)") }
        }
        #expect(files.address(forFile: scratch.url.appendingPathComponent("pictures/sky.png").path) == nil)
        // The resolver of the item scheme passes the address on.
        let root = try scratch.write("item/index.html", "<html></html>").deletingLastPathComponent()
        let resolved = try WebPathResolver.resolve(encodedPath: "/" + fileAddress, root: root, preset: nil, userFiles: files).get()
        #expect(resolved.fromUser && resolved.file.lastPathComponent == "sea.png")
        if case .success = WebPathResolver.resolve(encodedPath: "/" + fileAddress, root: root, preset: nil, userFiles: nil) {
            Issue.record("served without a choice")
        }
        #expect(files.directoryListing(folder: folder) == ["~user/d0/deep/two.png", "~user/d0/one.png"], "no hidden file, no link")
        #expect(files.directoryListing(folder: scratch.url.path).isEmpty, "only a chosen folder is listed")
    }

    /// Review of round 3: the page never learns where a chosen file lies (the account's name, the
    /// owner's folders): neither the value it is handed nor an entry of a folder's listing.
    @Test func noAddressHandedToThePageNamesAPathOfThisMac() throws {
        let scratch = try Scratch()
        let picture = try scratch.write("Owner Name/Pictures/my picture.png", "x")
        try scratch.write("Owner Name/Pictures/album/a b.png", "a")
        let album = scratch.url.appendingPathComponent("Owner Name/Pictures/album").path
        let files = WebUserFiles(files: [picture.path], folders: [album])
        var handed = [files.address(forFile: picture.path), files.address(forFolder: album)].compactMap { $0 }
        handed += files.directoryListing(folder: album)
        #expect(handed.count == 3)
        let home = NSHomeDirectory(), user = NSUserName()
        for address in handed {
            let plain = address.removingPercentEncoding ?? address
            for secret in [home, user, scratch.url.path, "Owner Name", "Pictures", "/Users/", "/private/"] where plain.contains(secret) {
                Issue.record("\(address) names \(secret)")
            }
        }
        #expect(handed.contains("~user/f0/my%20picture.png") && handed.contains("~user/d0/a%20b.png"))
    }

    /// Review of round 3: a chosen folder that is a symbolic link is followed as the owner chose
    /// it, for the listing and for the files alike.
    @Test func aChosenFolderThatIsALinkIsListedAndServed() throws {
        let scratch = try Scratch()
        try scratch.write("real/one.png", "one")
        let link = scratch.url.appendingPathComponent("link").path
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: scratch.url.appendingPathComponent("real").path)
        let files = WebUserFiles(folders: [link])
        #expect(files.directoryListing(folder: link) == ["~user/d0/one.png"])
        #expect(try files.resolve(relative: "~user/d0/one.png").get().lastPathComponent == "one.png")
    }

    @Test func aWebWallpapersFileAndFolderTakeAChoiceOfTheOwnerButNeverOfAPreset() throws {
        let scratch = try Scratch()
        try scratch.write("items/100/project.json", RoundTwoPresetTests.base)
        try scratch.write("items/100/index.html", "<html></html>")
        let picture = try scratch.write("mine/my picture.png", "x")
        try scratch.write("mine/album/a.png", "a")
        let album = scratch.url.appendingPathComponent("mine/album").path
        var set = PropertySet(item: try ItemResolver.resolve(path: scratch.url.appendingPathComponent("items/100").path).get())
        #expect(set.takesUserFiles)
        let changed = try set.apply(["picture": .string(picture.path), "folder": .string(album + "/")], replacing: false).get()
        #expect(changed == ["picture", "folder"] && set.changesUserFiles(changed))
        #expect(set.userFiles == WebUserFiles(files: [picture.path], folders: [album]))
        let payload = try #require(try JSONSerialization.jsonObject(with: Data(set.payload().json.utf8)) as? [String: [String: Any]])
        #expect(payload["picture"]?["value"] as? String == "~user/f0/my%20picture.png", "an opaque address, not the path")
        #expect(payload["folder"]?["value"] as? String == "~user/d0")
        #expect(set.directoryAddresses["folder"]?.address == "~user/d0")
        #expect(set.directoryAddresses["folder"]?.userFolder == album)
        #expect(set.states().first { $0.name == "picture" }?.value == .string(picture.path), "the status shows the path")
        for bad in [scratch.url.appendingPathComponent("mine/none.png").path, album] {
            if case .success = set.apply(["picture": .string(bad)], replacing: false) { Issue.record("taken: \(bad)") }
        }
        // A preset may not name a file of this Mac.
        try scratch.write("items/200/project.json", "{\"title\":\"P\",\"dependency\":\"100\",\"preset\":{\"picture\":\"\(picture.path)\"}}")
        let preset = PropertySet(item: try ItemResolver.resolve(path: scratch.url.appendingPathComponent("items/200").path,
                                                                libraryItems: scratch.url.appendingPathComponent("items")).get())
        #expect(preset.userFiles.isEmpty && preset.issues.count == 1, "\(preset.issues)")
        // Nor does a wallpaper that is no web page take one.
        let scene = PropertySet(declared: set.declared, takesUserFiles: false)
        #expect(!scene.takesUserFiles)
        var other = scene
        if case .success = other.apply(["picture": .string(picture.path)], replacing: false) { Issue.record("a scene took a file of the Mac") }
    }

    @Test func theSavedStateKeepsTheNewPartsAndReadsAnOldFile() throws {
        var state = PersistedState()
        state.appRules = [AppRule(app: "com.example.a", condition: .running, action: .loadprofile, target: .profileNamed("Игра"))]
        state.hotkeys = [HotkeySpec(action: .profile, keyCode: 18, modifiers: [.control, .option], value: .profileNamed("Игра"))]
        state.profiles = [NamedProfile(name: "Игра", profile: ProfileSpec(layout: .clone, all: ProfileEntry.none))]
        state.appRuleHold = AppRuleHold(identity: "0|x", saved: WallpaperSnapshot(takenAt: 1, all: nil, displays: [:], layout: nil, separate: nil))
        let scratch = try Scratch()
        let url = scratch.url.appendingPathComponent("agent-state.json")
        try state.save(to: url)
        #expect(try PersistedState.load(from: url) == state)
        try Data(#"{"version":1,"displays":{},"all":{"path":"/tmp/a","muted":true}}"#.utf8).write(to: url)
        let old = try PersistedState.load(from: url)
        #expect(old.appRules == nil && old.hotkeys == nil && old.profiles == nil && old.appRuleHold == nil && old.all?.path == "/tmp/a")
    }
}
