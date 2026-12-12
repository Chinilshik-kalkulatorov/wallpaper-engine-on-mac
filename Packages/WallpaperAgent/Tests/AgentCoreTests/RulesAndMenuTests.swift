import Foundation
import Testing
@testable import AgentCore

@Suite("Rules")
struct RulesTests {
    static func changes(_ object: [String: Any]) -> Result<RuleChanges, Failure> { RuleChanges.parse(object) }

    @Test func theRulesHaveTheContractDefaultsAndChangeOnlyTheNamesGiven() throws {
        let defaults = AgentRules()
        // 1.1.0 (contract rule 3): a covered wallpaper plays on by default (`whenCovered` run).
        #expect(defaults == AgentRules(onBattery: .keep, lowPowerMode: .keep, fps: 30, sceneScale: 1, pauseWhenCovered: false))
        let object = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(defaults)) as? [String: Any])
        #expect(Set(object.keys) == Set(AgentRules.names), "state.rules reports every name")
        let changed = try Self.changes(["onBattery": "pause", "fps": 24]).get().applied(to: defaults)
        #expect(changed == AgentRules(onBattery: .pause, fps: 24))
        let more = try Self.changes(["sceneScale": 0.75, "pauseWhenCovered": true, "lowPowerMode": "pause"]).get().applied(to: changed)
        #expect(more == AgentRules(onBattery: .pause, lowPowerMode: .pause, fps: 24, sceneScale: 0.75, pauseWhenCovered: true))
        // Round 2 of 1.0.0: `pauseWhenCovered` is the old spelling of `whenCovered`, and differences name the new one.
        #expect(more.differences(from: changed) == ["lowPowerMode", "sceneScale", "whenCovered"] && more.whenCovered == .pause)
        // Null: back to the default.
        let reset = try Self.changes(["fps": NSNull(), "onBattery": NSNull()]).get().applied(to: more)
        #expect(reset.fps == 30 && reset.onBattery == .keep && reset.sceneScale == 0.75)
    }

    @Test func aWrongRuleIsRefusedWithItsCodeAndChangesNothing() {
        func code(_ object: [String: Any]) -> String {
            switch Self.changes(object) {
            case .success: return "ok"
            case .failure(let failure): return failure.code.rawValue
            }
        }
        #expect(code([:]) == "bad-request")
        #expect(code(["fsp": 30]) == "bad-request")
        // Round 2 of 1.0.0: `stop` is a value of the power rules now.
        #expect(code(["onBattery": "stop"]) == "ok" && code(["onBattery": "halt"]) == "invalid-property")
        #expect(code(["onBattery": true]) == "invalid-property")
        #expect(code(["fps": 9]) == "invalid-property")
        #expect(code(["fps": 121]) == "invalid-property")
        #expect(code(["fps": 24.5]) == "invalid-property")
        #expect(code(["fps": true]) == "invalid-property")
        #expect(code(["sceneScale": 0.4]) == "invalid-property")
        #expect(code(["sceneScale": 1.01]) == "invalid-property")
        #expect(code(["pauseWhenCovered": 1]) == "invalid-property")
        #expect(code(["fps": 10, "sceneScale": 0.5, "pauseWhenCovered": false, "lowPowerMode": "keep"]) == "ok")
        if case .failure(let failure) = Self.changes(["fps": 500]) {
            #expect(failure.message == "rule \"fps\" takes a whole number from 10 to 120, not 500")
        }
        // The request line.
        let request = try? ControlRequest.parse(line: #"{"request":"set-rules","rules":{"fps":24,"onBattery":null}}"#).get()
        #expect(request == .setRules(rules: RuleChanges(fps: 24, resets: ["onBattery"])))
        if let request {
            let again = try? ControlRequest.parse(line: request.encodedLine()).get()
            #expect(again == request)
        }
    }

    @Test func savedRulesThatDoNotFitKeepTheirDefaults() throws {
        let rules = try JSONDecoder().decode(AgentRules.self, from: Data(#"{"fps":500,"sceneScale":0.75,"onBattery":"pause","lowPowerMode":"later"}"#.utf8))
        #expect(rules == AgentRules(onBattery: .pause, fps: 30, sceneScale: 0.75))
        var state = PersistedState()
        state.rules = rules
        let decoded = try JSONDecoder().decode(PersistedState.self, from: JSONEncoder().encode(state))
        #expect(decoded.rules == rules)
        // A file of an earlier agent has no rules.
        #expect(try JSONDecoder().decode(PersistedState.self, from: Data(#"{"version":1,"displays":{}}"#.utf8)).rules == nil)
    }

    @Test func thePowerRulesGiveTheirPauseReasons() {
        let pause = AgentRules(onBattery: .pause, lowPowerMode: .pause)
        #expect(pause.powerReasons(PowerState(onBattery: true, lowPowerMode: false)) == [.battery])
        #expect(pause.powerReasons(PowerState(onBattery: false, lowPowerMode: true)) == [.lowPower])
        #expect(pause.powerReasons(PowerState(onBattery: true, lowPowerMode: true)) == [.battery, .lowPower])
        #expect(AgentRules().powerReasons(PowerState(onBattery: true, lowPowerMode: true)).isEmpty, "keep keeps playing")
        #expect(PauseReason.battery.rawValue == "battery" && PauseReason.lowPower.rawValue == "low-power")
    }

    @Test func aPowerHoldKeepsThePictureAndCarriesOverToANewDisplay() {
        var policy = PausePolicy()
        #expect(policy.handle(.power(battery: true, lowPower: false)) == .pause)
        #expect(policy.reasons == [.battery] && policy.keepsPicture, "the owner can still see a wallpaper held for the battery")
        #expect(policy.globalReasons == [.battery])
        #expect(policy.handle(.userPause) == nil && policy.keepsPicture)
        #expect(policy.handle(.occlusionChanged(occluded: true)) == nil && !policy.keepsPicture)
        _ = policy.handle(.occlusionChanged(occluded: false))
        _ = policy.handle(.userResume)
        #expect(policy.handle(.power(battery: false, lowPower: true)) == nil && policy.reasons == [.lowPower])
        #expect(policy.handle(.power(battery: false, lowPower: false)) == .play)
    }

    @Test func theTestHookForThePowerState() {
        #expect(PowerState.parse(testValue: "battery") == PowerState(onBattery: true))
        #expect(PowerState.parse(testValue: "ac,low-power") == PowerState(onBattery: false, lowPowerMode: true))
        #expect(PowerState.parse(testValue: " battery , low-power ") == PowerState(onBattery: true, lowPowerMode: true))
        #expect(PowerState.parse(testValue: "solar") == nil)
    }
}

@Suite("Options set back to their default")
struct OptionResetTests {
    @Test func nullInSetOptionsPutsTheOptionBackToItsDefault() throws {
        let request = try ControlRequest.parse(line: #"{"request":"set-options","options":{"fps":null,"volume":0.5}}"#).get()
        guard case .setOptions(let changes, _) = request else { Issue.record("\(request)"); return }
        #expect(changes.volume == 0.5 && changes.resets == ["fps"] && !changes.isEmpty)
        let saved = OptionChanges(volume: 0.2, flip: true, fps: 60)
        let merged = changes.merged(over: saved)
        #expect(merged == OptionChanges(volume: 0.5, flip: true), "fps follows the rule again")
        #expect(merged.resolved(defaultFPS: 24).fps == 24)
        // Only a null: still a request that names something.
        let only = try ControlRequest.parse(line: #"{"request":"set-options","options":{"scaling":null}}"#).get()
        if case .setOptions(let changes, _) = only {
            #expect(changes.resets == ["scaling"] && changes.merged(over: OptionChanges(scaling: .fit)).scaling == nil)
        }
        // The line goes both ways; what is saved never holds a reset.
        #expect(try ControlRequest.parse(line: request.encodedLine()).get() == request)
        let decoded = try JSONDecoder().decode(OptionChanges.self, from: JSONEncoder().encode(changes))
        #expect(decoded.resets.isEmpty && decoded.volume == 0.5)
    }

    @Test func nullInSetIsTheDefault() throws {
        let request = try ControlRequest.parse(line: #"{"request":"set","path":"/a","options":{"fps":null,"flip":true}}"#).get()
        guard case .set(_, _, _, _, _, _, let options, _, _, _) = request else { Issue.record("\(request)"); return }
        #expect(options == OptionChanges(flip: true))
    }
}

@Suite("Menu-bar item")
struct StatusMenuTests {
    static func display(_ id: UInt32, name: String = "Built-in Retina Display", wallpaper: WallpaperState? = nil, playing: Bool = false,
                        reasons: [String] = [], playlist: PlaylistState? = nil, error: String? = nil) -> DisplayState {
        DisplayState(id: id, uuid: "U\(id)", name: name, pointWidth: 1470, pointHeight: 956, layerScale: 1.74, layerPixelWidth: 2559,
                     layerPixelHeight: 1664, windowNumber: 7, windowVisible: wallpaper != nil, wallpaper: wallpaper, playing: playing,
                     pauseReasons: reasons, error: error, playlist: playlist)
    }

    static func wallpaper(_ title: String, muted: Bool = true) -> WallpaperState {
        WallpaperState(source: "/w", kind: "video", title: title, media: "/w", playbackFile: "/w", remuxed: false, muted: muted,
                       codec: "avc1", videoWidth: 1, videoHeight: 1, frameRate: 30, duration: 1, position: 0, loopCount: 0)
    }

    static func state(_ displays: [DisplayState]) -> AgentState {
        AgentState(pid: 1, level: "desktop", levelValue: 0, displays: displays,
                   process: ProcessStats(footprintBytes: 0, cpuSeconds: 0, uptimeSeconds: 0))
    }

    static func titles(_ entries: [MenuEntry]) -> [String] { entries.map { $0.separator ? "—" : $0.title } }

    /// The menu of Wallpaper Engine's tray icon, in its words and its order (increment 11).
    static let windowEntries = ["Сменить обои", "Изменить заставку", "—", "Открыть Мастерскую", "Настройки", "—", "Скрыть значки рабочего стола", "—"]

    @Test func withoutAWallpaperTheMenuSaysSoAndOffersNothingThatCannotAct() {
        let entries = StatusMenu.entries(state: Self.state([Self.display(1)]), appBundle: nil)
        #expect(Self.titles(entries) == ["Обои не выбраны: видны системные обои"] + Self.windowEntries + ["Выкл. звук", "Пауза", "—", "Выход"])
        // A development build belongs to no application: nothing that opens its window can act.
        #expect(entries.filter { $0.enabled && $0.action != nil }.map(\.action) == ["hide-icons", "quit"])
        #expect(entries.first { $0.action == "show-installed" }?.detail == MenuText.noApplication)
        #expect(entries[0].action == nil && !entries[0].enabled, "the first line is grey and does nothing")
    }

    @Test func aPlayingWallpaperWithAPlaylistAndTheApplication() {
        let playlist = PlaylistState(name: "Вечер", count: 12, index: 2, key: "k", order: "shuffle", mode: "timer", interval: 600,
                                     times: nil, transition: "fade", transitionSeconds: 1, nextChangeSeconds: 240, failures: [])
        let bundle = URL(fileURLWithPath: "/Applications/Driftglass.app")
        let state = Self.state([Self.display(1, wallpaper: Self.wallpaper("Море"), playing: true, playlist: playlist)])
        let entries = StatusMenu.entries(state: state, appBundle: bundle)
        #expect(Self.titles(entries) == ["«Море» — играют"] + Self.windowEntries + ["Вкл. звук", "Пауза", "Следующие обои", "—", "Выход"])
        #expect(entries.compactMap(\.action) == ["show-installed", "show-screensaver", "show-workshop", "show-settings", "hide-icons",
                                                 "sound-on", "pause", "next", "quit"])
        #expect(entries.filter { $0.action != nil }.allSatisfy { $0.enabled })
        // What the menu used to list line by line is the tooltip of the grey line.
        #expect(entries[0].detail == "«Море»\nИграют\nПлейлист «Вечер»: 3 из 12\nСледующая смена через 4 мин")
        #expect(StatusMenu.details(state) == ["«Море»", "Играют", "Плейлист «Вечер»: 3 из 12", "Следующая смена через 4 мин"])
        #expect(!entries.contains { $0.title.contains("Driftglass") || $0.title.lowercased().contains("агент") })
        #expect(entries.filter { $0.checked != nil }.map(\.title) == [MenuText.hideIcons], "the one switch is «Скрыть значки рабочего стола»")
        #expect(entries.first { $0.title == MenuText.hideIcons }?.checked == false)
    }

    /// 1.1.1: «Скрыть значки рабочего стола» in place of «Помощь и FAQ»: a switch over the rule
    /// `hideIcons`, which is off by default, kept in the saved rules and set with `set-rules`.
    @Test func theSwitchOfTheDesktopIconsFollowsTheRuleHideIcons() throws {
        #expect(AgentRules().hideIcons == false)
        #expect(AgentRules.names.last == "hideIcons")
        // A file of rules from before 1.1.1 has no `hideIcons`: off.
        let old = try JSONDecoder().decode(AgentRules.self, from: Data(#"{"fps":24,"clicks":false}"#.utf8))
        #expect(old.hideIcons == false && old.fps == 24 && old.clicks == false)
        var on = AgentRules()
        on.hideIcons = true
        let again = try JSONDecoder().decode(AgentRules.self, from: JSONEncoder().encode(on))
        #expect(again.hideIcons && again.text(of: "hideIcons") == "true" && again.differences(from: AgentRules()) == ["hideIcons"])
        // `set-rules`: true and false set it, null puts it back, anything else is refused.
        let changes = try RuleChanges.parse(["hideIcons": true]).get()
        #expect(changes.hideIcons == true && changes.applied(to: AgentRules()).hideIcons)
        #expect(try RuleChanges.parse(["hideIcons": NSNull()]).get().applied(to: on).hideIcons == false)
        if case .success = RuleChanges.parse(["hideIcons": "yes"]) { Issue.record("a string is no switch") }
        #expect(changes.jsonObject["hideIcons"] as? Bool == true)
        // The menu: unticked «hide-icons» while off, ticked «show-icons» while on.
        var state = Self.state([Self.display(1)])
        state.rules = AgentRules()
        var entry = StatusMenu.entries(state: state, appBundle: nil).first { $0.title == MenuText.hideIcons }
        #expect(entry?.action == "hide-icons" && entry?.checked == false && entry?.enabled == true)
        state.rules = on
        entry = StatusMenu.entries(state: state, appBundle: nil).first { $0.title == MenuText.hideIcons }
        #expect(entry?.action == "show-icons" && entry?.checked == true)
        #expect(!StatusMenu.entries(state: state, appBundle: nil).contains { $0.title.contains("FAQ") || $0.action == "help" })
    }

    /// 1.1.1 touch-up: a scene is never drawn faster than the screen shows pictures (his MacBook
    /// Air shows 60 a second; the limit 120 made the host and WindowServer do twice the work).
    @Test func aSceneIsDrawnNoFasterThanTheScreenShows() {
        #expect(SceneFrameRate.effective(option: 120, displayMaximum: 60) == 60)
        #expect(SceneFrameRate.effective(option: 30, displayMaximum: 60) == 30)
        #expect(SceneFrameRate.effective(option: 120, displayMaximum: 120) == 120)
        #expect(SceneFrameRate.effective(option: 144, displayMaximum: nil) == 144)
        #expect(SceneFrameRate.effective(option: 90, displayMaximum: 0) == 90)
        var target = RenderTarget(pointWidth: 1470, pointHeight: 956, scale: 2, frameRate: 120)
        #expect(target.displayMaximumFPS == nil)
        target.displayMaximumFPS = 60
        #expect(SceneFrameRate.effective(option: target.frameRate, displayMaximum: target.displayMaximumFPS) == 60)
        let screen = DisplayDescription(id: 1, uuid: nil, name: "Built-in", frame: DisplayFrame(x: 0, y: 0, width: 1470, height: 956), backingScale: 2,
                                        panelPixels: nil, main: true, builtin: true, maximumFramesPerSecond: 60)
        #expect(screen.maximumFramesPerSecond == 60)
    }

    @Test func theEntriesThatOpenTheWindowStartTheBundleAtTheirPlace() {
        let bundle = URL(fileURLWithPath: "/Applications/Driftglass.app")
        #expect(StatusMenu.opening(action: "show-installed", appBundle: bundle) == MenuOpening(application: bundle.path, arguments: ["--show", "installed"]))
        #expect(StatusMenu.opening(action: "show-screensaver", appBundle: bundle)?.arguments == ["--show", "screensaver"])
        #expect(StatusMenu.opening(action: "show-workshop", appBundle: bundle)?.arguments == ["--show", "workshop"])
        #expect(StatusMenu.opening(action: "show-settings", appBundle: bundle)?.arguments == ["--show", "settings"])
        #expect(StatusMenu.opening(action: "show-installed", appBundle: nil) == nil, "nothing to open without the bundle")
        // 1.1.1: «Помощь и FAQ» is gone; the switch of the icons opens nothing.
        #expect(StatusMenu.opening(action: "help", appBundle: bundle) == nil && StatusMenu.opening(action: "hide-icons", appBundle: bundle) == nil)
        #expect(StatusMenu.opening(action: "pause", appBundle: bundle) == nil && StatusMenu.opening(action: "quit", appBundle: bundle) == nil)
        // Every place an entry opens is one the application takes after --show.
        #expect(Set(StatusMenu.places.values).isSubset(of: Set(StatusMenu.knownPlaces)))
        #expect(StatusMenu.knownPlaces == ["installed", "workshop", "screensaver", "monitors", "settings"])
    }

    @Test func nextIsThereOnlyWhileAPlaylistThatCanStepPlays() {
        func playlist(_ count: Int) -> PlaylistState {
            PlaylistState(name: "P", count: count, index: 0, key: "k", order: "sequence", mode: "manual", interval: nil,
                          times: nil, transition: "none", transitionSeconds: nil, nextChangeSeconds: nil, failures: [])
        }
        func has(_ state: AgentState) -> Bool { StatusMenu.entries(state: state, appBundle: nil).contains { $0.action == "next" } }
        #expect(!has(Self.state([Self.display(1, wallpaper: Self.wallpaper("A"), playing: true)])), "no playlist")
        #expect(!has(Self.state([Self.display(1, wallpaper: Self.wallpaper("A"), playing: true, playlist: playlist(1))])), "one item: nowhere to step")
        #expect(has(Self.state([Self.display(1, wallpaper: Self.wallpaper("A"), playing: true, playlist: playlist(2))])))
        #expect(has(Self.state([Self.display(1, wallpaper: Self.wallpaper("A")), Self.display(2, playlist: playlist(3))])), "any display")
        #expect(!StatusMenu.entries(state: Self.state([Self.display(1, playlist: playlist(3))]), appBundle: nil).contains { $0.action == "previous" },
                "Wallpaper Engine's menu has no previous")
    }

    @Test func soundAndPauseToggleInWallpaperEnginesWords() {
        func entry(_ state: AgentState, _ actions: Set<String>) -> MenuEntry? {
            StatusMenu.entries(state: state, appBundle: nil).first { $0.action.map(actions.contains) == true }
        }
        let sound: Set<String> = ["sound-on", "sound-off"], pause: Set<String> = ["pause", "resume"]
        let loud = Self.state([Self.display(1, wallpaper: Self.wallpaper("A", muted: false), playing: true)])
        #expect(entry(loud, sound) == MenuEntry(action: "sound-off", title: "Выкл. звук"))
        #expect(entry(loud, pause) == MenuEntry(action: "pause", title: "Пауза"))
        let quiet = Self.state([Self.display(1, wallpaper: Self.wallpaper("A"), reasons: ["user"])])
        #expect(entry(quiet, sound) == MenuEntry(action: "sound-on", title: "Вкл. звук"))
        #expect(entry(quiet, pause) == MenuEntry(action: "resume", title: "Возобновить"))
        // A hold that is not the owner's is no pause of his: the entry still offers it.
        let covered = Self.state([Self.display(1, wallpaper: Self.wallpaper("A"), reasons: ["occluded"])])
        #expect(entry(covered, pause)?.action == "pause")
        #expect(StatusMenu.stateLine(covered) == "«A» — пауза: рабочий стол закрыт окнами")
    }

    @Test func aHeldWallpaperSaysWhyInRussianAndTwoDisplaysAreNamed() {
        let first = Self.display(1, name: "Встроенный", wallpaper: Self.wallpaper("Лес", muted: false), reasons: ["user", "battery"])
        let second = Self.display(2, name: "Внешний", wallpaper: Self.wallpaper("Город"), reasons: ["user", "occluded"])
        let state = Self.state([first, second])
        let entries = StatusMenu.entries(state: state, appBundle: nil)
        #expect(entries[0].title == "Обои на 2 мониторах, играют на 0")
        #expect(StatusMenu.details(state) == ["Дисплей «Встроенный»", "«Лес»", "Пауза: вы поставили на паузу, питание от аккумулятора (правило)",
                                              "Дисплей «Внешний»", "«Город»", "Пауза: вы поставили на паузу, рабочий стол закрыт окнами"])
        #expect(entries.contains { $0.action == "resume" && $0.title == "Возобновить" }, "both paused by the owner: continue")
        #expect(entries.contains { $0.action == "sound-off" && $0.title == "Выкл. звук" }, "one of them has sound")
        #expect(!entries.contains { $0.action == "next" }, "no playlist: no next")
        // The same wallpaper in the same state on both is one line again.
        let same = Self.state([Self.display(1, wallpaper: Self.wallpaper("Лес"), playing: true), Self.display(2, wallpaper: Self.wallpaper("Лес"), playing: true)])
        #expect(StatusMenu.stateLine(same) == "«Лес» — играют")
        for reason in PauseReason.allCases {
            #expect(MenuText.reason(reason.rawValue) != reason.rawValue, "\(reason) has a Russian text")
        }
    }

    @Test func theNameIsWallpaperEngine() {
        #expect(MenuText.appName == "Wallpaper Engine" && MenuText.accessibilityName == "Wallpaper Engine")
        #expect(MenuText.fallbackTitle == "WE")
        #expect(MenuText.windowTitle(screensaver: false, display: "Built-in Retina Display") == "Wallpaper Engine (Built-in Retina Display)")
        #expect(MenuText.windowTitle(screensaver: true, display: "D") == "Wallpaper Engine — заставка (D)")
        #expect(MenuText.quit == "Выход")
        // Nothing the menu can show names the codename or calls the program an agent.
        var texts = [MenuText.noWallpaper, MenuText.playlistNothingShown, MenuText.blankPicture, MenuText.blankPictureTrying,
                     MenuText.noApplication, MenuText.changeWallpaper, MenuText.changeScreensaver, MenuText.openWorkshop,
                     MenuText.settings, MenuText.hideIcons, MenuText.soundOn, MenuText.soundOff, MenuText.pause, MenuText.resume, MenuText.next]
        texts += ErrorCode.allCases.map { MenuText.error(code: $0.rawValue) }
        texts += PauseReason.allCases.map { MenuText.reason($0.rawValue) }
        texts += [AudioStatus.Summary.off, .listening, .waitingForPermission, .noPermission, .nobodyListens, .noSource, .failed].map(MenuText.audio)
        for text in texts {
            #expect(!text.contains("Driftglass") && !text.lowercased().contains("агент"), "\(text)")
        }
    }

    @Test func theTextsComeFromOneTable() {
        #expect(MenuText.playlist(name: "A", index: 0, count: 1) == "Плейлист «A»: 1 из 1")
        #expect(MenuText.nextChange(nil) == nil)
        #expect(MenuText.nextChange(0) == "Смена — когда обои снова будут видны")
        #expect(MenuText.nextChange(59) == "Следующая смена через 1 мин")
        #expect(MenuText.nextChange(3600) == "Следующая смена через 1 ч")
        #expect(MenuText.nextChange(5400) == "Следующая смена через 1 ч 30 мин")
    }

    @Test func theApplicationIsTheBundleTheAgentIsAHelperOf() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("dg-bundle-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let bundle = root.appendingPathComponent("Driftglass.app", isDirectory: true)
        let helpers = bundle.appendingPathComponent("Contents/Helpers", isDirectory: true)
        try FileManager.default.createDirectory(at: helpers, withIntermediateDirectories: true)
        let agent = helpers.appendingPathComponent("driftglass-agent")
        try Data().write(to: agent)
        #expect(AppBundleLocator.bundle(forAgentExecutable: agent) == nil, "no Info.plist: not a bundle")
        try Data("<plist/>".utf8).write(to: bundle.appendingPathComponent("Contents/Info.plist"))
        #expect(AppBundleLocator.bundle(forAgentExecutable: agent)?.standardizedFileURL.path == bundle.resolvingSymlinksInPath().standardizedFileURL.path)
        #expect(AppBundleLocator.bundle(forAgentExecutable: root.appendingPathComponent("driftglass-agent")) == nil)
        #expect(AppBundleLocator.bundle(forAgentExecutable: bundle.appendingPathComponent("Contents/MacOS/driftglass-agent")) == nil)
        #expect(AppBundleLocator.bundle(forAgentExecutable: nil) == nil)
    }
}

@Suite("driftglassctl for playlists and rules")
struct PlaylistCommandLineTests {
    static func parse(_ arguments: [String]) throws -> ClientInvocation {
        try ClientInvocation.parse(arguments, currentDirectory: "/work", home: "/home/u")
    }

    @Test func setPlaylistFromPaths() throws {
        let invocation = try Self.parse(["set-playlist", "a.mp4", "/b", "--name", "N", "--mode", "timer", "--interval", "60",
                                         "--order", "shuffle", "--transition", "fade", "--transition-seconds", "0.5", "--sound",
                                         "--engine", "wm", "--option", "fps=24", "--display", "2"])
        guard case .request(.setPlaylist(let spec, let display)) = invocation.action else { Issue.record("\(invocation.action)"); return }
        #expect(display == 2 && spec.name == "N" && spec.mode == .timer && spec.interval == 60 && spec.order == .shuffle)
        #expect(spec.transition == .fade && spec.transitionSeconds == 0.5)
        #expect(spec.items == [PlaylistItem(key: "/work/a.mp4", path: "/work/a.mp4", muted: false, options: OptionChanges(fps: 24), engine: "wm"),
                               PlaylistItem(key: "/b", path: "/b", muted: false, options: OptionChanges(fps: 24), engine: "wm")])
        #expect(invocation.effectiveTimeout > 1000)
        let daily = try Self.parse(["set-playlist", "/a", "--name", "D", "--mode", "daily", "--times", "20:00, 08:00"])
        if case .request(.setPlaylist(let spec, _)) = daily.action { #expect(spec.times == ["08:00", "20:00"]) }
    }

    @Test func setPlaylistFromAFile() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("dg-playlist-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        try Data(#"{"name":"F","items":[{"key":"x","path":"/x","options":{"volume":0.5}}],"mode":"manual"}"#.utf8).write(to: file)
        let invocation = try Self.parse(["set-playlist", "--file", file.path])
        guard case .request(.setPlaylist(let spec, nil)) = invocation.action else { Issue.record("\(invocation.action)"); return }
        #expect(spec.items == [PlaylistItem(key: "x", path: "/x", options: OptionChanges(volume: 0.5))])
    }

    @Test func wrongPlaylistCommandsAreUsageErrors() {
        #expect(throws: UsageError.self) { try Self.parse(["set-playlist", "/a"]) }
        #expect(throws: UsageError.self) { try Self.parse(["set-playlist", "--name", "x"]) }
        #expect(throws: UsageError.self) { try Self.parse(["set-playlist", "/a", "--name", "x", "--mode", "timer"]) }
        #expect(throws: UsageError.self) { try Self.parse(["set-playlist", "/a", "--name", "x", "--mode", "daily", "--times", "25:00"]) }
        #expect(throws: UsageError.self) { try Self.parse(["set", "/a", "--name", "x"]) }
        #expect(throws: UsageError.self) { try Self.parse(["next", "extra"]) }
        #expect(throws: UsageError.self) { try Self.parse(["set-rules"]) }
        #expect(throws: UsageError.self) { try Self.parse(["set-rules", "fps=500"]) }
        #expect(throws: UsageError.self) { try Self.parse(["set-rules", "speed=1"]) }
    }

    @Test func nextPreviousRulesAndSetRules() throws {
        #expect(try Self.parse(["next", "--display", "3"]).action == .request(.next(display: 3)))
        #expect(try Self.parse(["previous"]).action == .request(.previous(display: nil)))
        #expect(try Self.parse(["rules"]).action == .rules)
        #expect(try Self.parse(["set-rules", "onBattery=pause", "sceneScale=0.5", "fps=null"]).action
            == .request(.setRules(rules: RuleChanges(onBattery: .pause, sceneScale: 0.5, resets: ["fps"]))))
        #expect(try Self.parse(["set-options", "fps=null"]).action == .request(.setOptions(options: OptionChanges(resets: ["fps"]), display: nil)))
    }
}
