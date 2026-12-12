import Foundation
import Testing
@testable import DriftglassCore

// The app side of the increment 4 contract: playback options, the scene engine, playlists and
// rules, each against the fake agent, and each also against an agent that does not list the
// capability (nothing of the feature may be sent to it, and the control says why it is disabled).

let incrementThree = ["video", "web", "scene", "set-properties", "mute", "error-codes", "restart-safe"]
let incrementFour = incrementThree + ["scene-engines", "options", "playlist", "rules"]

@MainActor
func fourFixture(capabilities: [String]? = incrementFour, running: Bool = true) async throws -> ModelFixture {
    let fixture = try ModelFixture(agentRunning: running)
    fixture.agent.capabilities = capabilities
    fixture.agent.version = 2
    fixture.agent.refused = [:]
    fixture.agent.kinds["200"] = "scene"
    fixture.agent.sceneEngines = [SceneEngineInfo(name: "mirage", available: true, path: "/h/driftglass-scenehost-mirage"),
                                  SceneEngineInfo(name: "wm", available: true, path: "/h/driftglass-scenehost-wm"),
                                  SceneEngineInfo(name: "ghost", available: false)]
    await fixture.model.start(startAgent: false)
    return fixture
}

func sentObject(_ line: String?) throws -> [String: Any] {
    try #require(try JSONSerialization.jsonObject(with: Data((line ?? "").utf8)) as? [String: Any])
}

extension FakeAgent {
    /// The request lines with this name.
    func lines(named name: String) -> [String] { actions.filter { $0.contains("\"request\":\"\(name)\"") } }
}

@Suite struct OptionValueTests {
    @Test func aValueIsBroughtToWhatTheAgentTakes() {
        #expect(OptionValues.accepted(.volume, .number(0.456)) == .number(0.46))
        #expect(OptionValues.accepted(.volume, .number(7)) == .number(1) && OptionValues.accepted(.volume, .number(-1)) == .number(0))
        // Increment 6: the contract's range of the rate is 0.1 to 4 (0.25 to 4 before).
        #expect(OptionValues.accepted(.rate, .number(0.05)) == .number(0.1) && OptionValues.accepted(.rate, .number(9)) == .number(4))
        #expect(OptionValues.accepted(.rate, .number(1.5)) == .number(1.5))
        #expect(OptionValues.accepted(.fps, .number(29.6)) == .number(30) && OptionValues.accepted(.fps, .number(3)) == .number(10)
            && OptionValues.accepted(.fps, .number(500)) == .number(120))
        #expect(OptionValues.accepted(.volume, .number(.nan)) == nil && OptionValues.accepted(.volume, .string("1")) == nil)
        for scaling in ["fill", "fit", "stretch", "center"] { #expect(OptionValues.accepted(.scaling, .string(scaling)) == .string(scaling)) }
        #expect(OptionValues.accepted(.scaling, .string("tile")) == nil && OptionValues.accepted(.scaling, .number(1)) == nil)
        #expect(OptionValues.accepted(.background, .string("1  0.50 0")) == .string("1 0.5 0"))
        #expect(OptionValues.accepted(.background, .string("red")) == nil && OptionValues.accepted(.background, .string("0 0 2")) == nil)
        #expect(OptionValues.accepted(.flip, .bool(true)) == .bool(true) && OptionValues.accepted(.flip, .number(1)) == nil)
    }

    @Test func valuesAreReadAndWrittenByName() {
        var values = OptionValues()
        #expect(values.isEmpty && values.requestValues.isEmpty)
        values[.volume] = .number(0.3)
        values[.scaling] = .string("fit")
        values[.flip] = .bool(true)
        values[.fps] = .number(24)
        // A value the option does not take leaves it as it was.
        values[.scaling] = .string("tile")
        values[.rate] = .string("fast")
        #expect(values == OptionValues(volume: 0.3, scaling: "fit", flip: true, fps: 24))
        #expect(values.requestValues == ["volume": .number(0.3), "scaling": .string("fit"), "flip": .bool(true), "fps": .number(24)])
        values[.flip] = nil
        #expect(values.flip == nil && values[.flip] == nil)
        // The defaults of the contract; the frame-rate limit is the rule of the agent.
        #expect(OptionValues.defaults(frameRate: 45).keeping(OptionName.legacy) == OptionValues(volume: 1, rate: 1, scaling: "fill", background: "0 0 0", flip: false, fps: 45))
        #expect(OptionValues(volume: 0.3).filled(from: .defaults()).keeping(OptionName.legacy)
            == OptionValues(volume: 0.3, rate: 1, scaling: "fill", background: "0 0 0", flip: false, fps: 30))
        // The rate as Wallpaper Engine shows it (increment 6): a percentage.
        #expect(Text.optionValue(.volume, .number(0.7)) == "70 %" && Text.optionValue(.rate, .number(1.5)) == "150 %" && Text.optionValue(.rate, .number(2)) == "200 %")
        #expect(Text.optionValue(.fps, .number(30)) == "30 кадр/с" && Text.optionValue(.scaling, .string("fit")) == "Заполнение")
        #expect(Text.optionValue(.flip, .bool(true)) == "да" && Text.optionValue(.background, .string("0 0 0")) == "0 0 0")
    }

    @Test func rulesAndPlaylistSettingsAreChecked() {
        #expect(AgentRules.accepted(.onBattery, .string("pause")) == .string("pause") && AgentRules.accepted(.lowPowerMode, .string("sleep")) == nil)
        #expect(AgentRules.accepted(.fps, .number(200)) == .number(120) && AgentRules.accepted(.sceneScale, .number(0.2)) == .number(0.5))
        #expect(AgentRules.accepted(.sceneScale, .number(0.754)) == .number(0.75) && AgentRules.accepted(.sceneScale, .bool(true)) == nil)
        #expect(AgentRules.accepted(.pauseWhenCovered, .bool(false)) == .bool(false) && AgentRules.accepted(.pauseWhenCovered, .string("no")) == nil)
        let rules = AgentRules(onBattery: "pause", fps: 24, pauseWhenCovered: false)
        #expect(rules[.onBattery] == .string("pause") && rules[.fps] == .number(24) && rules[.pauseWhenCovered] == .bool(false) && rules[.sceneScale] == nil)
        #expect(Text.ruleValue(.onBattery, .string("pause")) == "пауза" && Text.ruleValue(.sceneScale, .number(0.75)) == "75 %")

        #expect(PlaylistOptions().problem == nil)
        #expect(PlaylistOptions(intervalSeconds: 5).problem == Text.playlistBadInterval && PlaylistOptions(intervalSeconds: 90_000).problem == Text.playlistBadInterval)
        #expect(PlaylistOptions(transitionSeconds: 0.1).problem == Text.playlistBadTransitionSeconds)
        #expect(PlaylistOptions(mode: .daily).problem == Text.playlistDailyNeedsTimes && PlaylistOptions(mode: .daily, times: ["08:00"]).problem == nil)
        #expect(PlaylistOptions(times: ["8 o'clock"]).problem == Text.playlistBadTimes)
        #expect(PlaylistOptions.parseTimes("20:30, 8:00;08:00  7:05") == ["07:05", "08:00", "20:30"])
        #expect(PlaylistOptions.parseTimes("") == [] && PlaylistOptions.parseTimes("25:00") == nil && PlaylistOptions.parseTimes("8") == nil)
    }
}

@Suite struct IncrementFourShapeTests {
    @Test func theRequestsHaveTheShapesOfTheContract() throws {
        // Without options and an engine, `set` is the request of before, byte for byte.
        let plain = try AgentRequest.set(path: "/l/items/1", display: 2, muted: true, properties: ["a": .number(1)], allowNetwork: true)
        #expect(try AgentRequest.set(path: "/l/items/1", display: 2, muted: true, properties: ["a": .number(1)], allowNetwork: true, options: [:], engine: nil) == plain)
        let full = try AgentRequest.set(path: "/l/items/1", display: nil, muted: false, properties: [:], allowNetwork: false,
                                        options: ["volume": .number(0.5), "scaling": .string("fit"), "flip": .bool(true)], engine: "wm")
        #expect(full.line == #"{"engine":"wm","muted":false,"options":{"flip":true,"scaling":"fit","volume":0.5},"path":"/l/items/1","request":"set"}"#)
        #expect(try AgentRequest.setOptions(["rate": .number(2)], display: 7).line == #"{"display":7,"options":{"rate":2},"request":"set-options"}"#)
        #expect(try AgentRequest.setOptions(["fps": .number(24)], display: nil).line == #"{"options":{"fps":24},"request":"set-options"}"#)
        #expect(AgentRequest.next(display: 3).line == #"{"display":3,"request":"next"}"# && AgentRequest.previous(display: nil).line == #"{"request":"previous"}"#)
        #expect(try AgentRequest.setRules(["onBattery": .string("pause")]).line == #"{"request":"set-rules","rules":{"onBattery":"pause"}}"#)

        let item = PlaylistRequest.Item(key: "100", path: "/l/items/100", muted: false, properties: ["speed": .number(2)], allowNetwork: true,
                                        options: ["rate": .number(0.5)], engine: "mirage")
        let timer = PlaylistRequest(name: "Вечер", items: [item, .init(key: "300", path: "/l/items/300")],
                                    options: PlaylistOptions(order: .shuffle, mode: .timer, intervalSeconds: 600, times: ["08:00"], transition: .fade, transitionSeconds: 2.5))
        let sent = try sentObject(try AgentRequest.setPlaylist(timer, display: 1).line)
        #expect(sent["request"] as? String == "set-playlist" && sent["display"] as? Int == 1)
        let playlist = try #require(sent["playlist"] as? [String: Any])
        #expect(playlist["name"] as? String == "Вечер" && playlist["order"] as? String == "shuffle" && playlist["mode"] as? String == "timer"
            && playlist["interval"] as? Int == 600 && playlist["transition"] as? String == "fade" && playlist["transitionSeconds"] as? Double == 2.5)
        // The times go with `daily`, the start index only when one is named.
        #expect(playlist["times"] == nil && playlist["start"] == nil)
        let items = try #require(playlist["items"] as? [[String: Any]])
        #expect(items.count == 2 && items[0]["key"] as? String == "100" && items[0]["path"] as? String == "/l/items/100" && items[0]["muted"] as? Bool == false
            && (items[0]["properties"] as? [String: Any])?["speed"] as? Double == 2 && items[0]["allowNetwork"] as? Bool == true
            && (items[0]["options"] as? [String: Any])?["rate"] as? Double == 0.5 && items[0]["engine"] as? String == "mirage")
        // A plain item carries nothing it does not need.
        #expect(Set(items[1].keys) == ["key", "path", "muted"] && items[1]["muted"] as? Bool == true)
        let daily = PlaylistRequest(name: "D", items: [.init(key: "1", path: "/p")],
                                    options: PlaylistOptions(mode: .daily, times: ["08:00", "20:30"], transition: .none), start: 0)
        let dailyObject = try #require(try sentObject(try AgentRequest.setPlaylist(daily, display: nil).line)["playlist"] as? [String: Any])
        #expect(dailyObject["times"] as? [String] == ["08:00", "20:30"] && dailyObject["interval"] == nil && dailyObject["transitionSeconds"] == nil
            && dailyObject["transition"] as? String == "none" && dailyObject["start"] as? Int == 0)
        #expect(try sentObject(try AgentRequest.setPlaylist(daily, display: nil).line)["display"] == nil)

        // What prepares a wallpaper gets the time of `set`.
        let slow: [AgentRequest] = try [AgentRequest.setPlaylist(daily, display: nil), AgentRequest.next(display: nil), AgentRequest.previous(display: nil),
                                        AgentRequest.setOptions([:], display: nil)]
        for request in slow { #expect(request.defaultTimeout == 720, "\(request.name)") }
        #expect(try AgentRequest.setRules([:]).defaultTimeout == 15)
    }

    @Test func theStateOfIncrementFourIsReadLeniently() throws {
        let line = """
        {"ok":true,"state":{"version":2,"pid":9,"capabilities":["scene","scene-engines","options","playlist","rules","brand-new"],
          "sceneEngines":[{"name":"wm","available":true,"path":"/h/wm"},{"name":"mirage","available":false},{"available":true},"junk"],
          "rules":{"onBattery":"pause","lowPowerMode":"keep","fps":24,"sceneScale":0.75,"pauseWhenCovered":false,"later":1},
          "displays":[{"id":1,"name":"D","playing":true,"pauseReasons":["battery"],
            "playlist":{"name":"Вечер","count":12,"index":2,"key":"300","order":"shuffle","mode":"timer","interval":600,"times":[],"transition":"fade",
                        "nextChangeSeconds":241.5,"failures":[{"key":"200","code":"scene-load-failed","error":"no scene.json"},{"key":"7"},{"code":"x"}]},
            "wallpaper":{"source":"/l/items/300","kind":"scene","title":"S","muted":false,"engine":"auto",
              "options":{"volume":0.4,"rate":1,"scaling":"fit","background":"0 0 0","flip":true,"fps":24,"later":"x"},
              "optionSupport":{"volume":"none","rate":"live","scaling":"reload","flip":"sometimes","later":"live"},
              "renderer":{"notes":["the wallpaper was loaded again"],
                "scene":{"engine":"mirage","engineVersion":"1","hostPid":5,"frames":1,"fps":30,"gpuMs":1,"footprintBytes":1,"issues":[],"unresolved":[],
                         "tried":[{"engine":"wm","code":"scene-load-failed","error":"shader\\ndoes not compile"},{"code":"x"}]}}}}]}}
        """.replacingOccurrences(of: "\n", with: " ")
        let state = try #require(try AgentReply.parse(line: line).state)
        #expect(state.can("options") && state.can("playlist") && state.can("rules") && state.can("scene-engines") && !state.can("video"))
        #expect(state.sceneEngines == [SceneEngineInfo(name: "wm", available: true, path: "/h/wm"), SceneEngineInfo(name: "mirage", available: false)])
        #expect(state.rules == AgentRules(onBattery: "pause", lowPowerMode: "keep", fps: 24, sceneScale: 0.75, pauseWhenCovered: false))
        let display = try #require(state.displays.first)
        let playlist = try #require(display.playlist)
        #expect(playlist.name == "Вечер" && playlist.count == 12 && playlist.index == 2 && playlist.key == "300" && playlist.order == "shuffle"
            && playlist.mode == "timer" && playlist.interval == 600 && playlist.transition == "fade" && playlist.nextChangeSeconds == 241.5)
        #expect(playlist.failures == [.init(key: "200", code: "scene-load-failed", error: "no scene.json"), .init(key: "7")])
        let wallpaper = try #require(display.wallpaper)
        #expect(wallpaper.options == OptionValues(volume: 0.4, rate: 1, scaling: "fit", background: "0 0 0", flip: true, fps: 24))
        // A word this version does not know leaves the name out; it is not read as "live".
        #expect(wallpaper.optionSupport == [.volume: OptionSupport.none, .rate: .live, .scaling: .reload])
        #expect(wallpaper.engineRequest == "auto" && wallpaper.notes == ["the wallpaper was loaded again"])
        #expect(wallpaper.scene?.tried == [EngineAttempt(engine: "wm", code: "scene-load-failed", error: "shader does not compile")])
        #expect(Text.pauseReason("battery").contains("аккумулятор") && Text.pauseReason("low-power").contains("энергосбережени"))

        // An agent of increment 3 says none of it, and nothing is made up.
        let old = try #require(try AgentReply.parse(line: #"{"ok":true,"state":{"version":2,"capabilities":["video"],"displays":[{"id":1,"wallpaper":{"source":"/x","kind":"video","title":"V"}}]}}"#).state)
        #expect(old.sceneEngines.isEmpty && old.rules == nil && old.displays[0].playlist == nil)
        #expect(old.displays[0].wallpaper?.options == nil && old.displays[0].wallpaper?.optionSupport.isEmpty == true && old.displays[0].wallpaper?.engineRequest == nil)
    }

    @Test func thePlaylistOfADisplayIsPutIntoWords() {
        var status = PlaylistStatus(name: "Вечер", count: 12, index: 2, key: "300", order: "shuffle", mode: "timer", interval: 600, transition: "fade",
                                    nextChangeSeconds: 250)
        #expect(Text.playlistLine(status, inLibrary: true) == "плейлист «Вечер» · 3 из 12 · до смены 4 мин")
        #expect(Text.playlistLine(status, inLibrary: false) == "плейлист «Вечер» (в библиотеке такого нет) · 3 из 12 · до смены 4 мин")
        status.nextChangeSeconds = 45
        #expect(Text.playlistLine(status, inLibrary: true).hasSuffix("до смены 45 с"))
        status.mode = "manual"
        status.nextChangeSeconds = nil
        status.failures = [.init(key: "200", code: "scene-load-failed", error: "no scene.json"), .init(key: "9", code: nil, error: "odd")]
        #expect(Text.playlistLine(status, inLibrary: true) == "плейлист «Вечер» · 3 из 12 · смена вручную · не показано: 2")
        // The failures are named per wallpaper: its title, the meaning of the code, the agent's words.
        let tip = Text.playlistTip(status) { $0 == "200" ? "Город" : nil }
        #expect(tip.contains("• «Город»: Сцена не загрузилась. Подробности: no scene.json"))
        #expect(tip.contains("• «9»: Отказ: odd") && tip.contains("вперемешку") && tip.contains("смена только вручную") && tip.contains("плавное появление"))
        // A position outside the list is never shown as such.
        #expect(Text.playlistLine(PlaylistStatus(name: "X", count: 3, index: 9), inLibrary: true) == "плейлист «X» · 3 из 3")
        #expect(Text.playlistLine(PlaylistStatus(name: "X", count: 0, index: 0), inLibrary: true) == "плейлист «X»")
        var display = DisplayInfo(id: 1, name: "D", pointWidth: nil, pointHeight: nil, playing: true, pauseReasons: [], wallpaper: nil, error: nil)
        #expect(DisplayPresentation.playlistLine(display) == nil && DisplayPresentation.playlistTip(display, title: { _ in nil }) == nil)
        display.playlist = status
        #expect(DisplayPresentation.playlistLine(display) == Text.playlistLine(status, inLibrary: true))

        let scene = SceneInfo(engine: "mirage", tried: [EngineAttempt(engine: "wm", code: "scene-load-failed", error: "shader does not compile")])
        #expect(Text.engineStatus(scene) == "Сейчас сцену рисует движок mirage. До него пробовался wm: Сцена не загрузилась. Ответ движка: shader does not compile.")
        #expect(Text.engineStatus(SceneInfo(engine: "wm")) == "Сейчас сцену рисует движок wm.")
        let two = SceneInfo(engine: "c", tried: [EngineAttempt(engine: "a", code: "brand-new", error: "odd"), EngineAttempt(engine: "b")])
        #expect(Text.engineStatus(two) == "Сейчас сцену рисует движок c. До него пробовались a: odd; b: (без объяснения).")
        #expect(Text.sceneTip(scene).contains("До этого движка пробовались:") && Text.sceneTip(scene).contains("• wm: Сцена не загрузилась."))
    }
}

@Suite @MainActor struct PlaybackOptionTests {
    @Test func aChangeAppliesAtOnceIsSavedAndTravelsWithTheNextSet() async throws {
        let fixture = try await fourFixture()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        await model.execute(.apply(itemID: "100", display: nil))
        await model.execute(.showSettings(itemID: "100"))
        var view = try #require(model.settingsView)
        // Every option has a row with the value in force; nothing is saved yet.
        #expect(view.playback.rows.map(\.name) == OptionName.allCases && view.playback.rows.filter { $0.name != .background }.allSatisfy(\.enabled))
        #expect(view.playback.row(.volume)?.value == .number(1) && view.playback.row(.fps)?.value == .number(30) && !view.playback.canReset)
        #expect(view.playback.engine == nil)

        await model.execute(.setOption(itemID: "100", name: .volume, value: .number(0.4)))
        #expect(try sentObject(fixture.agent.lines(named: "set-options").last)["options"] as? [String: Double] == ["volume": 0.4])
        #expect(try sentObject(fixture.agent.lines(named: "set-options").last)["display"] as? Int == 1)
        #expect(model.message == AppModel.Message(text: Text.optionApplied(.volume, "40 %", displays: 1, reloaded: false), isError: false, serial: model.message?.serial ?? 0))
        #expect(fixture.agent.optionsInForce.volume == 0.4 && model.displays.first?.wallpaper?.options?.volume == 0.4)
        // The library's volume is a real level now, and the sound switch is something else.
        let stored = try fixture.world.service.store().settings(key: "100")
        #expect(stored.volume == 0.4 && stored.muted == nil)
        await model.execute(.setOption(itemID: "100", name: .scaling, value: .string("fit")))
        await model.execute(.setOption(itemID: "100", name: .flip, value: .bool(true)))
        await model.execute(.setOption(itemID: "100", name: .rate, value: .number(1.5)))
        await model.execute(.setOption(itemID: "100", name: .fps, value: .number(23.7)))
        await model.execute(.setOption(itemID: "100", name: .background, value: .string("0.2 0.4 1")))
        #expect(try fixture.world.service.savedSettings(key: "100").options
            == OptionValues(volume: 0.4, rate: 1.5, scaling: "fit", background: "0.2 0.4 1", flip: true, fps: 24))
        #expect(fixture.agent.lines(named: "set").count == 1, "no option started the wallpaper over")
        view = try #require(model.settingsView)
        #expect(view.playback.canReset && view.playback.row(.scaling)?.value == .string("fit") && view.playback.row(.background)?.enabled == true)

        // Another wallpaper has the defaults; this one gets its options back with `set`.
        await model.execute(.apply(itemID: "300", display: nil))
        #expect(try sentObject(fixture.agent.lines(named: "set").last)["options"] == nil)
        #expect(fixture.agent.optionsInForce == .defaults())
        await model.execute(.apply(itemID: "100", display: 1))
        let again = try sentObject(fixture.agent.lines(named: "set").last)
        let options = try #require(again["options"] as? [String: Any])
        #expect(options["volume"] as? Double == 0.4 && options["rate"] as? Double == 1.5 && options["scaling"] as? String == "fit"
            && options["background"] as? String == "0.2 0.4 1" && options["flip"] as? Bool == true && options["fps"] as? Int == 24 && options.count == 6)
        #expect(fixture.agent.optionsInForce.keeping(OptionName.legacy) == OptionValues(volume: 0.4, rate: 1.5, scaling: "fit", background: "0.2 0.4 1", flip: true, fps: 24))
    }

    @Test func aWallpaperThatIsNotShowingOnlySavesTheChange() async throws {
        let fixture = try await fourFixture()
        defer { fixture.sandbox.remove() }
        await fixture.model.execute(.showSettings(itemID: "300"))
        await fixture.model.execute(.setOption(itemID: "300", name: .rate, value: .number(2)))
        #expect(fixture.agent.actions.isEmpty)
        #expect(fixture.model.message?.text == Text.optionApplied(.rate, "200 %", displays: 0, reloaded: false) && fixture.model.message?.isError == false)
        #expect(try fixture.world.service.savedSettings(key: "300").options == OptionValues(rate: 2))
        // The rate stands under «Свойства»: that heading's «Сбросить» takes it back (review of increment 6).
        #expect(fixture.model.settingsView?.playback.row(.rate)?.value == .number(2) && fixture.model.settingsView?.playback.canResetPropertyOptions == true)
        // A value the option does not take changes nothing.
        await fixture.model.execute(.setOption(itemID: "300", name: .scaling, value: .string("tile")))
        #expect(fixture.model.message?.text == Text.optionRefused(.scaling) && fixture.model.message?.isError == true)
        #expect(try fixture.world.service.savedSettings(key: "300").options == OptionValues(rate: 2))
        await fixture.model.execute(.setOption(itemID: "no-such-item", name: .rate, value: .number(2)))
        #expect(fixture.model.message?.text == Text.itemGone)
    }

    @Test func controlsFollowWhatTheRendererDoesWithAnOption() async throws {
        let fixture = try await fourFixture()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        fixture.agent.kinds["100"] = "web"
        fixture.agent.optionSupport["100"] = [.rate: OptionSupport.none, .volume: OptionSupport.none, .scaling: .reload, .flip: .reload]
        await model.execute(.apply(itemID: "100", display: nil))
        await model.execute(.showSettings(itemID: "100"))
        let playback = try #require(model.settingsView?.playback)
        // Not taken: disabled, and the reason names the option and the kind of wallpaper.
        #expect(playback.row(.rate)?.enabled == false && playback.row(.rate)?.reason == Text.optionNotTaken(.rate, kind: .web))
        #expect(playback.row(.rate)?.reason == "«Скорость воспроизведения»: такие обои (веб-страница) этот параметр не принимают.")
        #expect(playback.row(.volume)?.enabled == false && playback.row(.fps)?.enabled == true && playback.row(.fps)?.reloads == false)
        // Needs a reload: enabled, and it is said that the wallpaper starts over.
        #expect(playback.row(.scaling)?.enabled == true && playback.row(.scaling)?.reloads == true && playback.row(.flip)?.reloads == true)
        // Increment 6: a control that does nothing is absent; one line names them.
        #expect(playback.notes.contains(Text.optionsReload([.scaling, .flip])) && playback.notes.contains(Text.optionsNotOffered([.volume, .rate], kind: .web)))
        #expect(playback.row(.rate)?.present == false && playback.row(.volume)?.present == false && playback.row(.scaling)?.present == true)
        // The colour of the bars has nothing to show while the picture fills the display.
        #expect(playback.row(.background)?.enabled == false && playback.row(.background)?.reason == Text.backgroundNeedsBars)

        await model.execute(.setOption(itemID: "100", name: .rate, value: .number(2)))
        #expect(fixture.agent.lines(named: "set-options").isEmpty && model.message?.text == Text.optionNotTaken(.rate, kind: .web) && model.message?.isError == true)
        #expect(try fixture.world.service.savedSettings(key: "100").options.isEmpty)
        await model.execute(.setOption(itemID: "100", name: .scaling, value: .string("center")))
        #expect(model.message?.text == Text.optionApplied(.scaling, "Центр", displays: 1, reloaded: true))
        #expect(model.message?.text.contains("начались заново") == true)
        #expect(model.settingsView?.playback.row(.background)?.enabled == true)

        // The agent's own refusal: nothing is saved, and its words are shown after the meaning of its code.
        fixture.agent.refusedOptions = ["fps"]
        await model.execute(.setOption(itemID: "100", name: .fps, value: .number(60)))
        #expect(model.message?.isError == true && model.message?.text == Text.agentRefusal(code: "invalid-property", words: "option \"fps\" does not take that value"))
        #expect(try fixture.world.service.savedSettings(key: "100").options == OptionValues(scaling: "center"))
    }

    @Test func anAgentWithoutOptionsGetsNoneAndTheControlsSayWhy() async throws {
        let fixture = try await fourFixture(capabilities: incrementThree)
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        // Options saved earlier (by an agent that had them, or with the command).
        try fixture.world.service.changeSettings(key: "100") { $0.options = OptionValues(volume: 0.5, rate: 2); $0.engine = "wm" }
        await model.execute(.apply(itemID: "100", display: nil))
        let set = try sentObject(fixture.agent.lines(named: "set").last)
        #expect(set["options"] == nil && set["engine"] == nil, "nothing whose capability is absent is used")
        await model.execute(.showSettings(itemID: "100"))
        let playback = try #require(model.settingsView?.playback)
        #expect(playback.presentRows.map(\.name) == OptionName.legacy && playback.rows.allSatisfy { !$0.enabled && $0.reason == Text.optionsNotInAgent })
        #expect(playback.notes == [Text.optionsNotInAgent] && !playback.canReset)
        #expect(playback.row(.volume)?.value == .number(0.5), "what is saved is still shown")
        await model.execute(.setOption(itemID: "100", name: .volume, value: .number(0.2)))
        await model.execute(.resetOptions(itemID: "100"))
        #expect(model.message?.text == Text.optionsNotInAgent && model.message?.isError == true)
        #expect(fixture.agent.lines(named: "set-options").isEmpty && fixture.agent.lines(named: "set").count == 1)
        #expect(try fixture.world.service.savedSettings(key: "100").options == OptionValues(volume: 0.5, rate: 2))

        // No agent at all: disabled as well, with its own reason.
        fixture.agent.running = false
        await model.refresh(includeJob: false)
        #expect(model.settingsView?.playback.rows.allSatisfy { !$0.enabled && $0.reason == Text.optionsNeedAgent } == true)
        await model.execute(.setOption(itemID: "100", name: .volume, value: .number(0.2)))
        #expect(model.message?.text == Text.optionsNeedAgent)
    }

    @Test func resetPutsTheDefaultsBack() async throws {
        let fixture = try await fourFixture()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        await model.execute(.apply(itemID: "100", display: nil))
        await model.execute(.resetOptions(itemID: "100"))
        #expect(model.message?.text == Text.optionsResetNothing && fixture.agent.lines(named: "set").count == 1)
        await model.execute(.setOption(itemID: "100", name: .fps, value: .number(60)))
        await model.execute(.setOption(itemID: "100", name: .volume, value: .number(0.3)))
        await model.execute(.setItemSound(itemID: "100", on: true))
        await model.execute(.resetOptions(itemID: "100"))
        // A `set` without options is what puts the defaults, and the rule's frame rate, back in force.
        let again = try sentObject(fixture.agent.lines(named: "set").last)
        #expect(fixture.agent.lines(named: "set").count == 2 && again["options"] == nil && again["muted"] as? Bool == false)
        #expect(model.message?.text == Text.optionsReset(displays: 1) && fixture.agent.optionsInForce == .defaults())
        let saved = try fixture.world.service.savedSettings(key: "100")
        #expect(saved.options.isEmpty && saved.soundOn == true, "the sound switch is not an option and stays")
    }
}

@Suite @MainActor struct SceneEngineChoiceTests {
    @Test func theEngineOfASceneIsChosenSavedAndSentWithSet() async throws {
        let fixture = try await fourFixture()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        fixture.agent.scenes["200"] = SceneInfo(engine: "mirage", engineVersion: "1", hostPid: 7, frames: 3, fps: 30)
        fixture.agent.tried["200"] = [EngineAttempt(engine: "wm", code: "scene-load-failed", error: "shader does not compile")]
        await model.execute(.showSettings(itemID: "200"))
        var engine = try #require(model.settingsView?.playback.engine)
        // Auto, then the engines in the agent's order; one whose host is missing cannot be chosen.
        #expect(engine.choices == [.init(name: nil, title: "Автоматически", available: true), .init(name: "mirage", title: "mirage", available: true),
                                   .init(name: "wm", title: "wm", available: true), .init(name: "ghost", title: "ghost (не установлен)", available: false)])
        #expect(engine.enabled && engine.selected == nil && engine.status == nil)

        await model.execute(.apply(itemID: "200", display: nil))
        #expect(try sentObject(fixture.agent.lines(named: "set").last)["engine"] == nil, "auto is the agent's default and is not spelled out")
        engine = try #require(model.settingsView?.playback.engine)
        // What the engine that was tried first reported, in plain Russian.
        #expect(engine.status == "Сейчас сцену рисует движок mirage. До него пробовался wm: Сцена не загрузилась. Ответ движка: shader does not compile.")

        await model.execute(.setEngine(itemID: "200", engine: "wm"))
        let set = try sentObject(fixture.agent.lines(named: "set").last)
        #expect(fixture.agent.lines(named: "set").count == 2 && set["engine"] as? String == "wm" && set["display"] as? Int == 1)
        #expect(model.message?.text == Text.engineChanged("wm", displays: 1) && model.message?.isError == false)
        #expect(try fixture.world.service.savedSettings(key: "200").engine == "wm" && model.displays.first?.wallpaper?.engineRequest == "wm")
        #expect(model.settingsView?.playback.engine?.selected == "wm")
        // It travels with the next `set`, and back to auto drops it.
        await model.execute(.apply(itemID: "100", display: nil))
        #expect(try sentObject(fixture.agent.lines(named: "set").last)["engine"] == nil, "a video has no engine")
        await model.execute(.apply(itemID: "200", display: nil))
        #expect(try sentObject(fixture.agent.lines(named: "set").last)["engine"] as? String == "wm")
        await model.execute(.setEngine(itemID: "200", engine: nil))
        #expect(try sentObject(fixture.agent.lines(named: "set").last)["engine"] == nil && model.message?.text == Text.engineChanged(nil, displays: 1))
        #expect(try fixture.world.service.savedSettings(key: "200").engine == nil)

        // An engine the agent does not know, one that is not installed, and a wallpaper that is no scene.
        let before = fixture.agent.actions.count
        await model.execute(.setEngine(itemID: "200", engine: "phantom"))
        #expect(model.message?.text == Text.engineUnknown("phantom"))
        await model.execute(.setEngine(itemID: "200", engine: "ghost"))
        #expect(model.message?.text == Text.engineNotInstalled("ghost"))
        await model.execute(.setEngine(itemID: "100", engine: "wm"))
        #expect(model.message?.text == Text.engineOnlyForScenes && fixture.agent.actions.count == before)
        #expect(try fixture.world.service.savedSettings(key: "100").engine == nil)

        // A refusal of the agent leaves the choice as it was.
        fixture.agent.refused["200"] = "the scene host of wm was not found"
        fixture.agent.refusedCodes["200"] = "scene-host-missing"
        await model.execute(.setEngine(itemID: "200", engine: "wm"))
        #expect(model.message?.isError == true && model.message?.text.hasPrefix("Не найдена программа, которая рисует сцены") == true)
        #expect(try fixture.world.service.savedSettings(key: "200").engine == nil)
    }

    @Test func anAgentWithoutEnginesKeepsTheChoiceDisabled() async throws {
        let fixture = try await fourFixture(capabilities: incrementThree)
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        await model.execute(.apply(itemID: "200", display: nil))
        await model.execute(.showSettings(itemID: "200"))
        let engine = try #require(model.settingsView?.playback.engine)
        #expect(!engine.enabled && engine.reason == Text.enginesNotInAgent && engine.choices.count == 1)
        await model.execute(.setEngine(itemID: "200", engine: "wm"))
        #expect(model.message?.text == Text.enginesNotInAgent && model.message?.isError == true)
        #expect(fixture.agent.lines(named: "set").count == 1)
        #expect(try fixture.world.service.savedSettings(key: "200").engine == nil)
        // A choice saved earlier is still shown, as one the agent does not know.
        try fixture.world.service.changeSettings(key: "200") { $0.engine = "wm" }
        await model.execute(.showSettings(itemID: nil))
        await model.execute(.showSettings(itemID: "200"))
        #expect(model.settingsView?.playback.engine?.choices.last == .init(name: "wm", title: "wm (такого движка нет)", available: false))
        #expect(model.settingsView?.playback.engine?.selected == "wm")
        fixture.agent.running = false
        await model.refresh(includeJob: false)
        #expect(model.settingsView?.playback.engine?.reason == Text.enginesNeedAgent)
    }
}

@Suite @MainActor struct RulesTests {
    @Test func theRulesAreReadFromTheStateAndChangedOneByOne() async throws {
        let fixture = try await fourFixture()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        // The agent of increment 4 lists `rules` and not `clicks`: that one rule is blocked on its own.
        var expected = RulesView(rules: AgentRules(onBattery: "keep", lowPowerMode: "keep", fps: 30, sceneScale: 1, pauseWhenCovered: true),
                                 enabled: true, reason: nil)
        expected.blocked = [.clicks: Text.clicksNotInAgent, .audio: Text.audioNotInAgent]
        #expect(model.rulesView == expected)
        await model.execute(.setRule(name: .onBattery, value: .string("pause")))
        #expect(fixture.agent.lines(named: "set-rules").last == #"{"request":"set-rules","rules":{"onBattery":"pause"}}"#)
        #expect(model.message?.text == "Правило «Обои при работе от аккумулятора»: пауза." && model.rulesView.rules.onBattery == "pause")
        await model.execute(.setRule(name: .lowPowerMode, value: .string("pause")))
        await model.execute(.setRule(name: .fps, value: .number(500)))
        await model.execute(.setRule(name: .sceneScale, value: .number(0.75)))
        await model.execute(.setRule(name: .pauseWhenCovered, value: .bool(false)))
        // Only the name that changed travels; a number is brought into its range first.
        #expect(fixture.agent.lines(named: "set-rules").suffix(3) == [#"{"request":"set-rules","rules":{"fps":120}}"#,
                                                                       #"{"request":"set-rules","rules":{"sceneScale":0.75}}"#,
                                                                       #"{"request":"set-rules","rules":{"pauseWhenCovered":false}}"#])
        #expect(model.rulesView.rules == AgentRules(onBattery: "pause", lowPowerMode: "pause", fps: 120, sceneScale: 0.75, pauseWhenCovered: false))
        #expect(model.message?.text == Text.ruleChanged(.pauseWhenCovered, .bool(false)))
        // The default frame-rate limit of a wallpaper follows the rule.
        await model.execute(.showSettings(itemID: "100"))
        #expect(model.settingsView?.playback.row(.fps)?.value == .number(120))
        let count = fixture.agent.lines(named: "set-rules").count
        await model.execute(.setRule(name: .onBattery, value: .string("sleep")))
        #expect(model.message?.text == Text.ruleRefused(.onBattery) && fixture.agent.lines(named: "set-rules").count == count)
    }

    @Test func anAgentWithoutRulesIsLeftAlone() async throws {
        let fixture = try await fourFixture(capabilities: incrementThree)
        defer { fixture.sandbox.remove() }
        #expect(fixture.model.rulesView == RulesView(rules: AgentRules(), enabled: false, reason: Text.rulesNotInAgent))
        await fixture.model.execute(.setRule(name: .fps, value: .number(24)))
        #expect(fixture.model.message?.text == Text.rulesNotInAgent && fixture.model.message?.isError == true && fixture.agent.actions.isEmpty)
        fixture.agent.running = false
        await fixture.model.refresh(includeJob: false)
        #expect(fixture.model.rulesView.reason == Text.rulesNeedAgent && !fixture.model.rulesView.enabled)
        await fixture.model.execute(.setRule(name: .fps, value: .number(24)))
        #expect(fixture.model.message?.text == Text.rulesNeedAgent)
    }
}

@Suite @MainActor struct PlaylistModelTests {
    func items(_ object: [String: Any]?) -> [[String: Any]] { object?["items"] as? [[String: Any]] ?? [] }

    @Test func playlistsAreMadeChangedAndDeletedInTheLibrary() async throws {
        let fixture = try await fourFixture()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        // Written before playlists were places (1.1.1 touch-up): the grid shows «Все обои».
        await model.showEverything()
        #expect(model.playlists.isEmpty)
        await model.execute(.createPlaylist("Вечер", adding: ["300", "100"]))
        #expect(model.message?.text == "Плейлист «Вечер» создан, обоев в нём: 2." && model.playlists.map(\.name) == ["Вечер"])
        #expect(model.playlists[0].keys == ["300", "100"] && model.playlists[0].options == PlaylistOptions())
        #expect(model.playlists[0].items.map(\.title) == ["Stock", "Океан"] && model.playlists[0].presentCount == 2)
        // The same name in another case is taken, in Russian too.
        await model.execute(.createPlaylist("вечер", adding: []))
        #expect(model.message?.isError == true && model.message?.text.hasPrefix("Плейлист не изменён:") == true && model.playlists.count == 1)
        // From a collection, in the collection's order.
        await model.execute(.createCollection("Море", adding: ["100", "200"]))
        await model.execute(.createPlaylistFromCollection("Из моря", collection: "Море"))
        #expect(model.playlist(named: "Из моря")?.keys == ["100", "200"] && model.message?.text == Text.playlistCreated("Из моря", added: 2))
        await model.execute(.createPlaylistFromCollection("X", collection: "Нет такой"))
        #expect(model.message?.isError == true && model.playlist(named: "X") == nil)

        await model.execute(.addToPlaylist("Вечер", keys: ["200", "100"]))
        #expect(model.message?.text == "Добавлено в плейлист «Вечер»: 1; уже были в нём: 1." && model.playlists.first { $0.name == "Вечер" }?.keys == ["300", "100", "200"])
        #expect(model.playlistsHoldingAll(["100", "200"]) == ["Вечер", "Из моря"] && model.playlistsHoldingAll(["300", "200"]) == ["Вечер"])
        await model.execute(.movePlaylistItem("Вечер", key: "200", to: 0))
        #expect(model.message?.text == "«Город» теперь на месте 1." && model.playlist(named: "Вечер")?.keys == ["200", "300", "100"])
        await model.execute(.movePlaylistItem("Вечер", key: "200", to: 2))
        #expect(model.playlist(named: "Вечер")?.keys == ["300", "100", "200"])
        await model.execute(.removeFromPlaylist("Вечер", keys: ["100"]))
        #expect(model.message?.text == "Убрано из плейлиста «Вечер»: 1." && model.playlist(named: "Вечер")?.keys == ["300", "200"])

        let wanted = PlaylistOptions(order: .shuffle, mode: .daily, intervalSeconds: 600, times: ["20:30", "08:00"], transition: .none, transitionSeconds: 2)
        await model.execute(.setPlaylistOptions("Вечер", wanted))
        #expect(model.message?.text == Text.playlistOptionsSaved("Вечер"))
        #expect(model.playlist(named: "Вечер")?.options == PlaylistOptions(order: .shuffle, mode: .daily, intervalSeconds: 600, times: ["08:00", "20:30"],
                                                                         transition: .none, transitionSeconds: 2))
        // Settings the agent would refuse are not saved, and the reason is Russian.
        await model.execute(.setPlaylistOptions("Вечер", PlaylistOptions(intervalSeconds: 3)))
        #expect(model.message?.text == Text.playlistFailed(Text.playlistBadInterval) && model.playlist(named: "Вечер")?.options.intervalSeconds == 600)
        await model.execute(.setPlaylistOptions("Вечер", PlaylistOptions(mode: .daily)))
        #expect(model.message?.text == Text.playlistFailed(Text.playlistDailyNeedsTimes))

        await model.execute(.renamePlaylist("Вечер", to: " Ночь "))
        #expect(model.message?.text == Text.playlistRenamed("Вечер", " Ночь ") && model.playlist(named: "ночь")?.keys == ["300", "200"] && model.playlist(named: "Вечер") == nil)
        await model.execute(.deletePlaylist("Ночь"))
        #expect(model.message?.text == Text.playlistDeleted("Ночь", stillPlaying: 0) && model.playlists.map(\.name) == ["Из моря"])
        #expect(model.items.count == 3, "the wallpapers stay")
        #expect(fixture.agent.actions.isEmpty, "nothing of this concerns the agent while no display plays the playlist")
    }

    @Test func aPlaylistIsResolvedIntoWhatTheAgentTakes() async throws {
        let fixture = try await fourFixture()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        let page = try fixture.world.webItem("sources/400")
        _ = fixture.world.service.importPaths([page.path])
        fixture.agent.kinds["400"] = "web"
        fixture.agent.declared["400"] = try WallpaperDeclaration.read(folder: page, libraryItems: nil).properties
        // A wallpaper that is known and not downloaded.
        try fixture.world.want("555", title: "Не здесь")
        await model.execute(.reloadLibraryQuietly)
        try fixture.world.service.changeSettings(key: "400") {
            $0.properties = ["speed": .number(4)]
            $0.networkAllowed = true
            $0.soundOn = true
            $0.options = OptionValues(volume: 0.5, fps: 24)
        }
        try fixture.world.service.changeSettings(key: "200") { $0.engine = "wm"; $0.options = OptionValues(flip: true) }
        await model.execute(.createPlaylist("Вечер", adding: ["400", "555", "200", "100"]))
        await model.execute(.setPlaylistOptions("Вечер", PlaylistOptions(order: .shuffle, mode: .timer, intervalSeconds: 900, transition: .fade, transitionSeconds: 1.5)))
        #expect(model.playlist(named: "Вечер")?.missingCount == 1 && model.playlistBlocked == nil)

        await model.execute(.assignPlaylist("Вечер", display: 1))
        let sent = try sentObject(fixture.agent.lines(named: "set-playlist").last)
        #expect(sent["display"] as? Int == 1)
        let playlist = try #require(sent["playlist"] as? [String: Any])
        #expect(playlist["name"] as? String == "Вечер" && playlist["order"] as? String == "shuffle" && playlist["mode"] as? String == "timer"
            && playlist["interval"] as? Int == 900 && playlist["transition"] as? String == "fade" && playlist["transitionSeconds"] as? Double == 1.5 && playlist["start"] == nil)
        let list = items(playlist)
        // The downloaded wallpapers in order, each with its folder inside the library and its item key.
        #expect(list.map { $0["key"] as? String } == ["400", "200", "100"])
        #expect(list.map { $0["path"] as? String } == [fixture.folder("400"), fixture.folder("200"), fixture.folder("100")])
        // What is saved for each: properties, the network permission, the sound, the options, the engine.
        #expect((list[0]["properties"] as? [String: Any])?["speed"] as? Double == 4 && list[0]["allowNetwork"] as? Bool == true && list[0]["muted"] as? Bool == false)
        #expect(list[0]["options"] as? [String: Double] == ["volume": 0.5, "fps": 24] && list[0]["engine"] == nil)
        #expect(list[1]["engine"] as? String == "wm" && (list[1]["options"] as? [String: Any])?["flip"] as? Bool == true && list[1]["muted"] as? Bool == true)
        #expect(Set(list[2].keys) == ["key", "path", "muted"])
        // How many were left out is said, as a warning.
        #expect(model.message?.text == "Плейлист «Вечер» играет: Built-in Retina Display (1470×956). Обоев в нём: 3. Не загруженные обои пропущены: 1.")
        #expect(model.message?.isError == true)
        let status = try #require(model.displays.first?.playlist)
        #expect(status.name == "Вечер" && status.count == 3 && status.index == 0 && status.key == "400" && model.displays.first?.wallpaper?.source == fixture.folder("400"))
        #expect(model.libraryPlaylist(of: model.displays[0])?.name == "Вечер" && model.displaysPlaying(playlist: "вечер").map(\.id) == [1])
        #expect(DisplayPresentation.playlistLine(model.displays[0]) == "плейлист «Вечер» · 1 из 3 · до смены 4 мин")

        // To all displays: no display in the request.
        await model.execute(.assignPlaylist("Вечер", display: nil))
        #expect(try sentObject(fixture.agent.lines(named: "set-playlist").last)["display"] == nil)
        #expect(model.message?.text.hasPrefix("Плейлист «Вечер» играет: Все дисплеи.") == true)

        // Next and previous.
        await model.execute(.playlistNext(display: 1))
        #expect(fixture.agent.actions.last == #"{"display":1,"request":"next"}"# && model.displays.first?.playlist?.index == 1 && model.message?.text == Text.donePlaylistNext)
        await model.execute(.playlistPrevious(display: 1))
        #expect(fixture.agent.actions.last == #"{"display":1,"request":"previous"}"# && model.displays.first?.playlist?.key == "400" && model.message?.text == Text.donePlaylistPrevious)

        // The failures of the last round are shown per wallpaper.
        fixture.agent.playlistFailures = [.init(key: "200", code: "scene-load-failed", error: "no scene.json")]
        await model.refresh(includeJob: false)
        #expect(DisplayPresentation.playlistLine(model.displays[0])?.hasSuffix("не показано: 1") == true)
        let tip = DisplayPresentation.playlistTip(model.displays[0], title: { model.title(forKey: $0) })
        #expect(tip?.contains("• «Город»: Сцена не загрузилась. Подробности: no scene.json") == true)

        // A single wallpaper ends the playlist of the display.
        await model.execute(.apply(itemID: "300", display: 1))
        #expect(model.displays.first?.playlist == nil)
        await model.execute(.playlistNext(display: 1))
        #expect(model.message?.text == Text.playlistNoneOnDisplay && model.message?.isError == true)
    }

    @Test func aPlaylistWithNothingToPlayAndAnAgentWithoutPlaylistsAreSaidAsTheyAre() async throws {
        let fixture = try await fourFixture()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        try fixture.world.want("555", title: "Не здесь")
        await model.execute(.reloadLibraryQuietly)
        await model.execute(.createPlaylist("Пусто", adding: []))
        await model.execute(.assignPlaylist("Пусто", display: nil))
        #expect(model.message?.text == "В плейлисте «Пусто» нет загруженных обоев: играть нечего." && model.message?.isError == true)
        await model.execute(.addToPlaylist("Пусто", keys: ["555"]))
        await model.execute(.assignPlaylist("Пусто", display: nil))
        #expect(model.message?.text == "В плейлисте «Пусто» нет загруженных обоев: играть нечего. Не загружено: 1.")
        await model.execute(.assignPlaylist("Нет такого", display: nil))
        #expect(model.message?.isError == true && model.message?.text.hasPrefix("Плейлист не изменён:") == true)
        #expect(fixture.agent.lines(named: "set-playlist").isEmpty)

        // The agent's own refusal of an item is its words after the meaning of its code.
        await model.execute(.addToPlaylist("Пусто", keys: ["200"]))
        fixture.agent.refused["200"] = "no scene.json in the item"
        fixture.agent.refusedCodes["200"] = "scene-load-failed"
        await model.execute(.assignPlaylist("Пусто", display: nil))
        #expect(model.message?.text == "Сцена не загрузилась. Подробности: no scene.json in the item" && model.displays.first?.playlist == nil)

        let old = try await fourFixture(capabilities: incrementThree)
        defer { old.sandbox.remove() }
        await old.model.execute(.createPlaylist("Вечер", adding: ["100", "300"]))
        #expect(old.model.playlistBlocked == Text.playlistNotInAgent)
        await old.model.execute(.assignPlaylist("Вечер", display: nil))
        #expect(old.model.message?.text == Text.playlistNotInAgent && old.model.message?.isError == true)
        await old.model.execute(.playlistNext(display: nil))
        await old.model.execute(.playlistPrevious(display: 1))
        #expect(old.model.message?.text == Text.playlistNotInAgent && old.agent.actions.isEmpty)
        // Changing a playlist never reaches an agent that plays none.
        await old.model.execute(.addToPlaylist("Вечер", keys: ["200"]))
        await old.model.execute(.setItemSound(itemID: "100", on: true))
        #expect(old.agent.actions.isEmpty)
        old.agent.running = false
        await old.model.refresh(includeJob: false)
        #expect(old.model.playlistBlocked == Text.playlistNeedsAgent)
        await old.model.execute(.assignPlaylist("Вечер", display: nil))
        #expect(old.model.message?.text == Text.agentNotRunningError)
    }

    @Test func aPlaylistThatPlaysIsSentAgainWhenItOrItsWallpapersChange() async throws {
        let fixture = try await fourFixture()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        // Written before playlists were places (1.1.1 touch-up): the grid shows «Все обои».
        await model.showEverything()
        await model.execute(.createPlaylist("Вечер", adding: ["100", "300"]))
        await model.execute(.createPlaylist("Другой", adding: ["300"]))
        await model.execute(.assignPlaylist("Вечер", display: 1))
        await model.execute(.playlistNext(display: 1))
        #expect(model.displays.first?.playlist?.key == "300")
        func sends() -> Int { fixture.agent.lines(named: "set-playlist").count }
        #expect(sends() == 1)

        // Its wallpapers: one more at the end. What is showing keeps its place.
        await model.execute(.addToPlaylist("Вечер", keys: ["200"]))
        #expect(sends() == 2 && items(fixture.agent.playlistObject).map { $0["key"] as? String } == ["100", "300", "200"])
        #expect(model.message?.text == Text.playlistAdded("Вечер", added: 1, asked: 1) + " " + Text.playlistResent(displays: 1) && model.message?.isError == false)
        #expect(model.displays.first?.playlist?.key == "300" && model.displays.first?.playlist?.index == 1 && model.displays.first?.playlist?.count == 3)
        // Its order.
        await model.execute(.movePlaylistItem("Вечер", key: "200", to: 0))
        #expect(sends() == 3 && items(fixture.agent.playlistObject).map { $0["key"] as? String } == ["200", "100", "300"] && model.displays.first?.playlist?.index == 2)
        // Its settings.
        await model.execute(.setPlaylistOptions("Вечер", PlaylistOptions(mode: .manual, transition: .none)))
        #expect(sends() == 4 && fixture.agent.playlistObject?["mode"] as? String == "manual" && model.displays.first?.playlist?.nextChangeSeconds == nil)
        #expect(model.message?.text == Text.playlistOptionsSaved("Вечер") + " " + Text.playlistResent(displays: 1))
        // A playlist that does not play is not sent.
        await model.execute(.addToPlaylist("Другой", keys: ["100"]))
        #expect(sends() == 4 && model.message?.text == Text.playlistAdded("Другой", added: 1, asked: 1))

        // The saved settings of one of its wallpapers: the sound, an option, a property of another kind.
        await model.execute(.setItemSound(itemID: "100", on: true))
        #expect(sends() == 5 && items(fixture.agent.playlistObject).first { $0["key"] as? String == "100" }?["muted"] as? Bool == false)
        #expect(model.message?.text == Text.itemSoundChanged(true, displays: 0) + " " + Text.playlistResent(displays: 1))
        await model.execute(.setOption(itemID: "300", name: .volume, value: .number(0.2)))
        #expect(fixture.agent.lines(named: "set-options").count == 1, "the wallpaper that shows is changed at once")
        #expect(sends() == 6 && (items(fixture.agent.playlistObject).first { $0["key"] as? String == "300" }?["options"] as? [String: Double]) == ["volume": 0.2])
        // The sound switch of the display row is saved for the wallpaper and travels too.
        await model.execute(.sound(display: 1, on: true))
        #expect(sends() == 7 && items(fixture.agent.playlistObject).first { $0["key"] as? String == "300" }?["muted"] as? Bool == false)
        // A wallpaper of no playing playlist changes nothing at the agent.
        await model.execute(.removeFromPlaylist("Вечер", keys: ["200"]))
        #expect(sends() == 8)
        await model.execute(.setItemSound(itemID: "200", on: true))
        #expect(sends() == 8)

        // Reset of options on a display that plays a playlist: no single `set` (it would end the
        // playlist); the change travels with the playlist.
        let single = fixture.agent.lines(named: "set").count
        await model.execute(.resetOptions(itemID: "300"))
        #expect(fixture.agent.lines(named: "set").count == single && sends() == 9 && model.displays.first?.playlist != nil)
        #expect(items(fixture.agent.playlistObject).first { $0["key"] as? String == "300" }?["options"] == nil)
        #expect(model.message?.text.contains(Text.playlistTakesLater(displays: 1)) == true)

        // Renamed: the display still reports the old name and gets the playlist under the new one.
        await model.execute(.renamePlaylist("Вечер", to: "Ночь"))
        #expect(sends() == 10 && fixture.agent.playlistObject?["name"] as? String == "Ночь" && model.displays.first?.playlist?.name == "Ночь")
        #expect(model.libraryPlaylist(of: model.displays[0])?.name == "Ночь")

        // A wallpaper of the playlist loses its copy: it leaves what the agent plays, and that is said.
        await model.execute(.removeItems(["100"]))
        #expect(sends() == 11 && items(fixture.agent.playlistObject).map { $0["key"] as? String } == ["300"])
        #expect(model.message?.text.hasSuffix(Text.playlistResent(displays: 1)) == true)

        // Deleted in the library: the agent keeps playing its copy; the row says the library has none.
        await model.execute(.deletePlaylist("Ночь"))
        #expect(sends() == 11 && model.message?.text == Text.playlistDeleted("Ночь", stillPlaying: 1))
        #expect(model.libraryPlaylist(of: model.displays[0]) == nil)
        #expect(DisplayPresentation.playlistLine(model.displays[0], inLibrary: false)?.contains("(в библиотеке такого нет)") == true)
    }

    @Test func aRefusedResendIsSaidAndARecordInAPlaylistAsksBeforeItGoes() async throws {
        let fixture = try await fourFixture()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        // Written before playlists were places (1.1.1 touch-up): the grid shows «Все обои».
        await model.showEverything()
        try fixture.world.want("555", title: "Не здесь")
        await model.execute(.reloadLibraryQuietly)
        await model.execute(.createPlaylist("Вечер", adding: ["100", "555"]))
        await model.execute(.assignPlaylist("Вечер", display: 1))
        await model.execute(.movePlaylistItem("Вечер", key: "100", to: 1))
        #expect(model.message?.isError == false, "the wallpaper that shows is still the only downloaded one")
        // A resend the agent refuses is said after what the action itself said; the change is saved.
        // (The agent leaves a showing wallpaper untouched when it gets its playlist again, so the
        // refusal is one of the request itself.)
        fixture.agent.refusedRequests["set-playlist"] = ("the file is gone", "not-found")
        await model.execute(.setPlaylistOptions("Вечер", PlaylistOptions(mode: .manual)))
        #expect(model.message?.isError == true && model.playlist(named: "Вечер")?.options.mode == .manual)
        #expect(model.message?.text == Text.playlistOptionsSaved("Вечер") + " " + Text.playlistResendFailed("Вечер", "Built-in Retina Display (1470×956)",
                                                                                                       "Файлы этих обоев не найдены. Подробности: the file is gone"))
        fixture.agent.refusedRequests = [:]
        await model.execute(.removeFromPlaylist("Вечер", keys: ["100"]))
        // Nothing downloaded is left: the display keeps what it plays.
        #expect(model.message?.isError == true && model.message?.text.hasSuffix(Text.playlistResendNothing("Вечер", "Built-in Retina Display (1470×956)")) == true)
        #expect(fixture.agent.lines(named: "set-playlist").count == 3)

        // A record that is in a playlist carries something the owner made: the question names it.
        let plan = model.removalPlan(for: ["555"])
        #expect(plan.recordsInPlaylists == 1 && plan.recordsCarryMarks && plan.needsConfirmation && plan.recordMarks == "места в плейлистах (1)")
        await model.execute(.removeItems(["555"]))
        #expect(model.playlist(named: "Вечер")?.keys.isEmpty == true)
    }
}

@Suite struct PlaylistServiceTests {
    @Test func theServiceKeepsOptionsEnginesAndPlaylists() throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        let world = LibraryWorld(sandbox: sandbox)
        let first = try world.videoItem("sources/100", title: "Океан")
        let second = try world.sceneItem("sources/200", title: "Город")
        _ = world.service.importPaths([first.path, second.path])
        try world.want("555", title: "Не здесь")
        let service = world.service

        try service.changeSettings(key: "100") {
            $0.soundOn = true
            $0.options = OptionValues(volume: 0.3, rate: 0.5, scaling: "stretch", background: "1 1 1", flip: true, fps: 60)
            $0.engine = "wm"
        }
        #expect(try service.savedSettings(key: "100") == SavedSettings(soundOn: true, options: OptionValues(volume: 0.3, rate: 0.5, scaling: "stretch",
                                                                                                         background: "1 1 1", flip: true, fps: 60), engine: "wm"))
        let stored = try service.store().settings(key: "100")
        #expect(stored.muted == false && stored.volume == 0.3 && stored.options.rate == 0.5 && stored.options.fps == 60 && stored.engine == "wm")
        // "auto" is not a name: it is the absence of one.
        try service.changeSettings(key: "100") { $0.engine = "auto" }
        #expect(try service.savedSettings(key: "100").engine == nil)
        // A value the library refuses is not saved.
        #expect(throws: (any Error).self) { try service.changeSettings(key: "100") { $0.options.rate = 99 } }
        #expect(try service.savedSettings(key: "100").options.rate == 0.5)

        #expect(try service.createPlaylist("Вечер", keys: ["200", "555", "100"]) == 3)
        #expect(throws: (any Error).self) { try service.createPlaylist("Сломан", keys: ["100", "ghost"]) }
        #expect(try service.playlists().map(\.name) == ["Вечер"], "no half-made playlist stays behind")
        let info = try #require(try service.playlists().first)
        #expect(info.items == [.init(key: "200", title: "Город", kind: .scene, isPresent: true), .init(key: "555", title: "Не здесь", kind: .unknown, isPresent: false),
                               .init(key: "100", title: "Океан", kind: .video, isPresent: true)])
        #expect(info.isNamed("ВЕЧЕР") && info.contains("555") && info.presentCount == 2 && info.missingCount == 1)
        #expect(try service.updatePlaylist("Вечер", options: PlaylistOptions(mode: .daily, times: ["9:00", "07:30"])).times == ["07:30", "09:00"])
        #expect(try service.movePlaylistItem("Вечер", key: "100", to: 0) == 0)

        let resolved = try service.resolvePlaylist("вечер")
        #expect(resolved.name == "Вечер" && resolved.items.map(\.key) == ["100", "200"] && resolved.notDownloaded == 1 && resolved.overLimit == 0)
        #expect(resolved.items[0].folderPath == world.libraryRoot.appendingPathComponent("items/100").path && resolved.items[0].saved.options.volume == 0.3)
        #expect(resolved.options.mode == .daily && resolved.options.times == ["07:30", "09:00"])
        // The agent's limit of items: the rest is counted, not sent.
        let limited = try service.resolvePlaylist("Вечер", limit: 1)
        #expect(limited.items.map(\.key) == ["100"] && limited.overLimit == 1 && limited.notDownloaded == 1)
        #expect(throws: (any Error).self) { try service.resolvePlaylist("Нет такого") }

        // A snapshot of the library carries the playlists; a record in a playlist is not dropped
        // with its wanted list.
        #expect(try service.snapshot(filter: LibraryFilter()).playlists.map(\.name) == ["Вечер"])
        #expect(try service.deleteWantedList("manual") == 0)
        #expect(try service.playlists().first?.contains("555") == true)
        // Dropping the record takes it out of the playlist, and says that something of the owner's went.
        #expect(service.remove(keys: ["555"]).first?.lostMarks == true)
        #expect(try service.playlists().first?.keys == ["100", "200"])
    }
}

// The contract's "Clarifications" (2026-11-18 13:00): `null` in `set-options` with
// `wallpaper.optionsSet`, the rate limits of a scene's engine, the two codes that appear only in
// `renderer.scene.tried`, and `renderer.notes` in words.
@Suite @MainActor struct ClarificationTests {
    @Test func theRequestAndTheFieldsAreReadAndWritten() throws {
        let reset = try AgentRequest.resetOptions(OptionName.legacy, display: 3)
        #expect(reset.name == "set-options" && reset.defaultTimeout == 720)
        #expect(reset.line == #"{"display":3,"options":{"background":null,"flip":null,"fps":null,"rate":null,"scaling":null,"volume":null},"request":"set-options"}"#)
        let line = #"""
        {"ok":true,"state":{"version":2,"displays":[{"id":1,"wallpaper":{"kind":"scene","source":"/x","title":"x","optionsSet":["rate","fps","odd",7],
         "renderer":{"notes":["the scene was loaded again for scaling"],"scene":{"engine":"wm","minimumRate":0.1,"maximumRate":2,"tried":[]}}}},
         {"id":2,"wallpaper":{"kind":"video","source":"/y","title":"y","renderer":{"scene":{"engine":"m","minimumRate":"fast","maximumRate":-1}}}}]}}
        """#.replacingOccurrences(of: "\n", with: "")
        let reply = try AgentReply.parse(line: line)
        let first = try #require(reply.state?.displays.first?.wallpaper)
        #expect(first.optionsSet == [.rate, .fps] && first.notes == ["the scene was loaded again for scaling"])
        #expect(first.scene?.minimumRate == 0.1 && first.scene?.maximumRate == 2 && first.scene?.rateLimits == 0.1...2)
        let second = try #require(reply.state?.displays.last?.wallpaper)
        #expect(second.optionsSet == nil && second.scene?.minimumRate == nil && second.scene?.maximumRate == nil && second.scene?.rateLimits == nil)
        // Limits that leave nothing, or are no narrower, are no limits.
        var empty = SceneInfo(engine: "a")
        empty.minimumRate = 5
        empty.maximumRate = 6
        #expect(empty.rateLimits == nil)
        var wide = SceneInfo(engine: "a")
        wide.minimumRate = 0.1
        wide.maximumRate = 8
        #expect(wide.rateLimits == OptionValues.rateRange)
    }

    @Test func theCodesOnlyTriedHasAreWordedForPeople() {
        let scene = SceneInfo(engine: "mirage", tried: [EngineAttempt(engine: "lwe", code: "scene-host-missing", error: "no host"),
                                                        EngineAttempt(engine: "wm", code: "scene-incomplete", error: "loaded the scene with 4 issues")])
        #expect(Text.engineStatus(scene) == "Сейчас сцену рисует движок mirage. Другие движки: lwe: не установлен; wm: тоже загрузил сцену, но с бо́льшими недочётами. Ответ движка: loaded the scene with 4 issues.")
        #expect(Text.sceneTip(scene).contains("Другие движки:\n• lwe: не установлен\n• wm: тоже загрузил сцену"))
        // Real failures before it keep their wording.
        let failed = SceneInfo(engine: "mirage", tried: [EngineAttempt(engine: "wm", code: "scene-load-failed", error: "x")])
        #expect(Text.engineStatus(failed).contains("До него пробовался wm: Сцена не загрузилась."))
    }

    @Test func anAgentThatTakesNullPutsTheOptionsBackWithoutStartingOver() async throws {
        let fixture = try await fourFixture()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        fixture.agent.clarified = true
        await model.execute(.apply(itemID: "100", display: nil))
        await model.execute(.showSettings(itemID: "100"))
        #expect(model.displays.first?.wallpaper?.optionsSet == [] && model.settingsView?.playback.canReset == false)
        await model.execute(.setOption(itemID: "100", name: .rate, value: .number(2)))
        await model.execute(.setOption(itemID: "100", name: .fps, value: .number(60)))
        #expect(model.displays.first?.wallpaper?.optionsSet == [.rate, .fps])
        await model.execute(.resetOptions(itemID: "100"))
        let sent = try sentObject(fixture.agent.lines(named: "set-options").last)
        let options = try #require(sent["options"] as? [String: Any])
        #expect(options.count == 6 && options.values.allSatisfy { $0 is NSNull } && sent["display"] as? Int == 1)
        #expect(fixture.agent.lines(named: "set").count == 1, "nothing started over")
        #expect(fixture.agent.optionsInForce == .defaults() && model.displays.first?.wallpaper?.optionsSet == [])
        #expect(model.message?.text == Text.optionsReset(displays: 0, live: 1) && model.message?.isError == false)
        #expect(try fixture.world.service.savedSettings(key: "100").options.isEmpty)

        // Options chosen elsewhere (driftglassctl) and not saved here: the agent says they were
        // set, so they can be taken back from the panel.
        _ = try fixture.agent.send(try AgentRequest.setOptions(["flip": .bool(true)], display: 1), timeout: 1)
        await model.refresh(includeJob: false)
        await model.execute(.showSettings(itemID: "100"))
        #expect(model.settingsView?.playback.canResetPropertyOptions == true)
        await model.execute(.resetOptions(itemID: "100"))
        #expect(fixture.agent.optionsInForce.flip == false && model.message?.text == Text.optionsReset(displays: 0, live: 1))
    }

    @Test func onAPlaylistDisplayTheResetIsMadeAtOnceToo() async throws {
        let fixture = try await fourFixture()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        fixture.agent.clarified = true
        await model.execute(.createPlaylist("Вечер", adding: ["100", "300"]))
        await model.execute(.assignPlaylist("Вечер", display: 1))
        let playing = try #require(model.displays.first?.playlist?.key)
        await model.execute(.setOption(itemID: playing, name: .volume, value: .number(0.2)))
        let sets = fixture.agent.lines(named: "set").count
        await model.execute(.resetOptions(itemID: playing))
        #expect(fixture.agent.lines(named: "set").count == sets && model.displays.first?.playlist != nil)
        #expect(fixture.agent.optionsInForce.volume == 1 && model.message?.text.hasPrefix(Text.optionsReset(displays: 0, live: 1)) == true)
        #expect(model.message?.text.contains(Text.playlistTakesLater(displays: 1)) == false)
    }

    @Test func theRateOfASceneFollowsItsEngineAndTheAgentsNotesAreShown() async throws {
        let fixture = try await fourFixture()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        var scene = SceneInfo(engine: "wm", engineVersion: "1", hostPid: 7, frames: 3, fps: 30)
        scene.minimumRate = 0.25
        scene.maximumRate = 1.5
        fixture.agent.scenes["200"] = scene
        await model.execute(.apply(itemID: "200", display: nil))
        await model.execute(.showSettings(itemID: "200"))
        let playback = try #require(model.settingsView?.playback)
        #expect(playback.row(.rate)?.range == 0.25...1.5 && playback.row(.rate)?.enabled == true)
        #expect(playback.notes.contains(Text.rateLimited(0.25...1.5, engine: "wm")))
        #expect(Text.rateLimited(0.25...1.5, engine: "wm") == "«Скорость воспроизведения»: движок wm играет сцены от 25 % до 150 %.")
        await model.execute(.setOption(itemID: "200", name: .rate, value: .number(1.8)))
        #expect(fixture.agent.lines(named: "set-options").isEmpty && model.message?.isError == true
            && model.message?.text == Text.rateOutsideEngine(0.25...1.5, engine: "wm"))
        #expect(try fixture.world.service.savedSettings(key: "200").options.isEmpty)
        await model.execute(.setOption(itemID: "200", name: .rate, value: .number(1.5)))
        #expect(fixture.agent.lines(named: "set-options").count == 1 && fixture.agent.optionsInForce.rate == 1.5)
        // A video has no such limit; this agent of increment 4 takes 25 % and more (review of
        // increment 6: a lower rate would be refused by it).
        await model.execute(.apply(itemID: "100", display: nil))
        await model.execute(.showSettings(itemID: "100"))
        #expect(model.settingsView?.playback.row(.rate)?.range == 0.25...OptionValues.panelRateRange.upperBound)

        #expect(Text.rendererNotes(["a", "b"]) == "Замечания: a; b")
        #expect(Text.rendererNotes(["1", "2", "3", "4"]) == "Замечания: 1; 2; 3; …")
    }
}
