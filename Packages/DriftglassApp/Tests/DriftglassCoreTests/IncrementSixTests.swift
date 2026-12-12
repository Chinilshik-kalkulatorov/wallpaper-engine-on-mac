import DriftglassCore
import Foundation
import LibraryKit
import Testing

// Increment 6, the window side: the panel of the Windows version (Wallpaper Engine's options,
// «Цветовая схема», the colour tables of the base files, parallax only where a scene offers it),
// sound (the rule, the permission, the live level), presets and their JSON, the Workshop details
// and actions, the grid extras. Every agent here is the fake of `AppModelTests.swift`; the agent
// of this increment is written by a colleague against the same contract.

let incrementSix = incrementFour + ["clicks", "picture-check", "audio"]

@MainActor
func sixFixture(capabilities: [String]? = incrementSix, increment6Options: Bool = true) async throws -> ModelFixture {
    let fixture = try await fourFixture(capabilities: capabilities)
    fixture.agent.increment6Options = increment6Options
    await fixture.model.refresh(includeJob: false)
    return fixture
}

/// Puts colour tables (empty `.tex` files: only the names are read) into the library's base files.
func writeColourTables(_ fixture: ModelFixture, _ stems: [String]) throws {
    let folder = fixture.world.libraryRoot.appendingPathComponent("base/assets/materials/lut", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    for stem in stems { try Data().write(to: folder.appendingPathComponent(stem + ".tex")) }
}

@Suite struct ColourTableTests {
    @Test func aTablesNameIsItsFileNameInWords() {
        #expect(ColourTables.readableName("lutx32_daisy") == "Daisy")
        #expect(ColourTables.readableName("lutx32_sandyskyd") == "Sandyskyd")
        #expect(ColourTables.readableName("80s_post-apocalyptic_action") == "80s post-apocalyptic action")
        #expect(ColourTables.readableName("aliens_2") == "Aliens 2" && ColourTables.readableName("simple_film") == "Simple film")
        #expect(ColourTables.readableName("LUTX64_Neutral") == "Neutral" && ColourTables.readableName("lutx_odd") == "Lutx odd")
        #expect(ColourTables.readableName("lutx32_") == "lutx32_", "nothing left: the stem itself")
    }

    @Test func onlyPlainTexFilesOfTheFolderAreListedSortedByName() throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        let assets = try sandbox.folder("assets")
        let lut = try sandbox.folder("assets/materials/lut")
        for name in ["lutx32_daisy.tex", "neutral.tex", "aliens_2.TEX", "notes.txt", "bad name.tex", ".tex"] {
            try Data().write(to: lut.appendingPathComponent(name))
        }
        try sandbox.folder("assets/materials/lut/folder.tex")
        let tables = ColourTables.read(assets: assets)
        #expect(tables.map(\.stem) == ["aliens_2", "lutx32_daisy", "neutral"])
        #expect(tables.map(\.name) == ["Aliens 2", "Daisy", "Neutral"])
        #expect(ColourTables.read(assets: sandbox.root.appendingPathComponent("nothing")).isEmpty)
        #expect(ColourTables.isTableName("") && ColourTables.isTableName("a.b-c_9") && !ColourTables.isTableName("../x") && !ColourTables.isTableName("a/b")
            && !ColourTables.isTableName(String(repeating: "a", count: 65)) && !ColourTables.isTableName("..") && !ColourTables.isTableName("я"))
    }
}

@Suite struct SceneTraitTests {
    @Test func parallaxIsOfferedOnlyWhenTheCameraFollowsThePointer() throws {
        func offers(_ general: String) throws -> Bool {
            try #require(SceneTraits.traits(sceneData: Data("{\"general\": \(general)}".utf8))).offersParallax
        }
        #expect(try offers(#"{"cameraparallax": true, "cameraparallaxmouseinfluence": 0.5}"#))
        #expect(try offers(#"{"cameraparallax": {"user": "p", "value": true}, "cameraparallaxmouseinfluence": "1"}"#))
        #expect(try !offers(#"{"cameraparallax": true, "cameraparallaxmouseinfluence": 0}"#))
        #expect(try !offers(#"{"cameraparallax": false, "cameraparallaxmouseinfluence": 0.5}"#))
        #expect(try !offers(#"{"cameraparallax": true}"#))
        #expect(try !offers(#"{}"#))
    }

    @Test func theSceneIsReadLooseOrFromItsPackage() throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        let scene = #"{"general": {"cameraparallax": true, "cameraparallaxmouseinfluence": 0.3}, "objects": []}"#
        let loose = try sandbox.folder("loose")
        try Data(#"{"type":"scene","file":"scene.json","title":"x"}"#.utf8).write(to: loose.appendingPathComponent("project.json"))
        try Data(scene.utf8).write(to: loose.appendingPathComponent("scene.json"))
        #expect(SceneTraits.read(folder: loose)?.offersParallax == true)
        let packed = try sandbox.folder("packed")
        try Data(#"{"type":"scene","file":"scene.json","title":"x"}"#.utf8).write(to: packed.appendingPathComponent("project.json"))
        try packageData([("scene.json", Data(scene.utf8))]).write(to: packed.appendingPathComponent("scene.pkg"))
        #expect(SceneTraits.read(folder: packed)?.offersParallax == true)
        // Not a scene, or a scene that cannot be read: no traits.
        let page = try sandbox.folder("page")
        try Data(#"{"type":"web","file":"index.html"}"#.utf8).write(to: page.appendingPathComponent("project.json"))
        try Data("<html></html>".utf8).write(to: page.appendingPathComponent("index.html"))
        #expect(SceneTraits.read(folder: page) == nil)
        try Data("not json".utf8).write(to: loose.appendingPathComponent("scene.json"))
        #expect(SceneTraits.read(folder: loose) == nil)
    }

    /// A PKG container as WEKit reads it.
    func packageData(_ entries: [(String, Data)]) -> Data {
        func int32(_ value: Int) -> Data {
            var little = Int32(value).littleEndian
            return withUnsafeBytes(of: &little) { Data($0) }
        }
        var data = int32(8) + Data("PKGV0001".utf8) + int32(entries.count)
        var offset = 0
        for (name, payload) in entries {
            data += int32(name.utf8.count) + Data(name.utf8) + int32(offset) + int32(payload.count)
            offset += payload.count
        }
        for (_, payload) in entries { data += payload }
        return data
    }
}

@Suite struct IncrementSixStatusTests {
    @Test func theNewFieldsOfTheStatusAreRead() throws {
        let line = #"""
        {"ok":true,"permission":"denied","state":{"version":2,"capabilities":["options","rules","audio"],
         "rules":{"fps":30,"audio":"off"},
         "audio":{"rule":"off","permission":"denied","source":"test-tone","capturing":true,"helper":{"state":"running","pid":88},
                  "sampleRate":48000,"channels":2,"level":0.42,"demand":[1,{"display":2},"x"],"rebuilds":3,"lastError":"tap delivered zeros"},
         "displays":[{"id":1,"wallpaper":{"kind":"scene","source":"/x","title":"x","readsAudio":true,
           "options":{"rate":0.5,"color":true,"brightness":70,"contrast":"40","saturation":true,"hue":50,"filter":"lutx32_daisy","filterStrength":30,"parallax":false},
           "optionSupport":{"filter":"live","parallax":"reload","color":"none","odd":"live"}}}]}}
        """#.replacingOccurrences(of: "\n", with: "")
        let reply = try AgentReply.parse(line: line)
        let state = try #require(reply.state)
        #expect(reply.audioPermission == "denied" && state.rules?.audio == "off")
        let audio = try #require(state.audio)
        #expect(audio.rule == "off" && audio.permission == "denied" && audio.source == "test-tone" && audio.capturing && audio.isTestSource)
        #expect(audio.helper == "running" && audio.helperPid == 88 && audio.sampleRate == 48000 && audio.channels == 2 && audio.level == 0.42)
        #expect(audio.demand == [1, 2] && audio.rebuilds == 3 && audio.lastError == "tap delivered zeros")
        let wallpaper = try #require(state.displays.first?.wallpaper)
        #expect(wallpaper.readsAudio == true)
        let options = try #require(wallpaper.options)
        #expect(options.rate == 0.5 && options.color == true && options.brightness == 70)
        // A value of another type is left out.
        #expect(options.contrast == nil && options.saturation == nil)
        #expect(options.filter == "lutx32_daisy" && options.filterStrength == 30 && options.parallax == false)
        #expect(wallpaper.optionSupport == [.filter: .live, .parallax: .reload, .color: OptionSupport.none])
        // A reply of before has none of it.
        let old = try AgentReply.parse(line: #"{"ok":true,"state":{"displays":[{"id":1,"wallpaper":{"kind":"video","source":"/v","title":"v"}}]}}"#)
        #expect(old.audioPermission == nil && old.state?.audio == nil && old.state?.displays.first?.wallpaper?.readsAudio == nil)
    }

    @Test func anAgentKnowsTheNewOptionsOnlyWhenItSaysSo() throws {
        func state(_ json: String) throws -> AgentSnapshot { try #require(try AgentReply.parse(line: json).state) }
        // An agent of increment 4 that shows something: it reports the six names only.
        let four = try state(#"{"ok":true,"state":{"capabilities":["options"],"displays":[{"id":1,"wallpaper":{"kind":"video","source":"/v","title":"v","options":{"rate":1,"volume":1},"optionSupport":{"rate":"live"}}}]}}"#)
        #expect(four.knows(.rate) && four.knows(.fps) && !four.knows(.filter) && !four.knows(.parallax))
        // One of increment 6 reports them.
        let six = try state(#"{"ok":true,"state":{"capabilities":["options","audio"],"displays":[{"id":1,"wallpaper":{"kind":"video","source":"/v","title":"v","options":{"rate":1,"filter":""},"optionSupport":{"filter":"none"}}}]}}"#)
        #expect(six.knows(.filter) && !six.knows(.parallax))
        // Nothing shows: the capability of the same contract decides.
        let idle = try state(#"{"ok":true,"state":{"capabilities":["options","audio"],"displays":[{"id":1}]}}"#)
        #expect(idle.knows(.parallax) && idle.knows(.volume))
        let idleFour = try state(#"{"ok":true,"state":{"capabilities":["options"],"displays":[{"id":1}]}}"#)
        #expect(!idleFour.knows(.parallax) && idleFour.knows(.volume))
        let none = try state(#"{"ok":true,"state":{"capabilities":["audio"],"displays":[]}}"#)
        #expect(!none.knows(.volume) && !none.knows(.filter))
    }

    @Test func theNewValuesAreCheckedAsTheAgentTakesThem() {
        #expect(OptionValues.accepted(.brightness, .number(70.4)) == .number(70) && OptionValues.accepted(.hue, .number(120)) == .number(100))
        #expect(OptionValues.accepted(.filterStrength, .number(-3)) == .number(0) && OptionValues.accepted(.contrast, .string("5")) == nil)
        #expect(OptionValues.accepted(.filter, .string("lutx32_daisy")) == .string("lutx32_daisy") && OptionValues.accepted(.filter, .string("")) == .string(""))
        #expect(OptionValues.accepted(.filter, .string("../etc")) == nil && OptionValues.accepted(.filter, .number(1)) == nil)
        #expect(OptionValues.accepted(.color, .bool(true)) == .bool(true) && OptionValues.accepted(.parallax, .string("on")) == nil)
        let defaults = OptionValues.defaults()
        #expect(defaults.color == false && defaults.brightness == 50 && defaults.contrast == 50 && defaults.saturation == 50 && defaults.hue == 50)
        #expect(defaults.filter == "" && defaults.filterStrength == 100 && defaults.parallax == true)
        #expect(Text.optionValue(.filterStrength, .number(35)) == "35 %" && Text.optionValue(.brightness, .number(70)) == "70"
            && Text.optionValue(.filter, .string("lutx32_daisy")) == "Daisy" && Text.optionValue(.filter, .string("")) == Text.filterNone)
        #expect(Text.optionLabel(.scaling) == "Выравнивание" && Text.optionLabel(.flip) == "Отразить" && Text.optionLabel(.filter) == "Фильтр изображений"
            && Text.optionLabel(.color) == "Показать настройки цвета" && Text.optionLabel(.parallax) == "Смещение мыши")
    }
}

@Suite @MainActor struct WindowsPanelTests {
    @Test func thePanelHasTheOptionsOfTheWindowsVersionWhereTheyDoSomething() async throws {
        let fixture = try await sixFixture()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        try writeColourTables(fixture, ["lutx32_daisy", "neutral", "aliens_2"])
        await model.execute(.apply(itemID: "200", display: nil))
        await model.execute(.showSettings(itemID: "200"))
        var playback = try #require(model.settingsView?.playback)
        // A scene of this fixture declares no parallax; no colour settings, no filter yet.
        #expect(playback.presentRows.map(\.name) == [.volume, .rate, .scaling, .background, .flip, .fps, .color, .filter])
        // Round 2 of increment 11: Wallpaper Engine's numbered entries first, in its order and words.
        #expect(playback.row(.filter)?.choices?.map(\.label) == [Text.filterNone, "17 Ядовитый зеленый", "18 Ромашки", "Neutral"])
        #expect(playback.row(.rate)?.range == OptionValues.panelRateRange)
        // A table chosen: «Сила фильтра» appears; it travels as the stem.
        await model.execute(.setOption(itemID: "200", name: .filter, value: .string("lutx32_daisy")))
        #expect(try sentObject(fixture.agent.lines(named: "set-options").last)["options"] as? [String: String] == ["filter": "lutx32_daisy"])
        playback = try #require(model.settingsView?.playback)
        #expect(playback.row(.filterStrength)?.present == true && playback.row(.filter)?.value == .string("lutx32_daisy"))
        // «Показать настройки цвета»: the four sliders appear.
        await model.execute(.setOption(itemID: "200", name: .color, value: .bool(true)))
        playback = try #require(model.settingsView?.playback)
        #expect(OptionName.colourSliders.allSatisfy { playback.row($0)?.present == true })
        await model.execute(.setOption(itemID: "200", name: .brightness, value: .number(70)))
        #expect(try fixture.world.service.savedSettings(key: "200").options == OptionValues(color: true, brightness: 70, filter: "lutx32_daisy"))
        #expect(fixture.agent.optionsInForce.brightness == 70 && model.message?.text == Text.optionApplied(.brightness, "70", displays: 1, reloaded: false))
        // Parallax is refused for a scene that does not offer it.
        await model.execute(.setOption(itemID: "200", name: .parallax, value: .bool(false)))
        #expect(model.message?.text == Text.parallaxNotOffered && model.message?.isError == true)
    }

    @Test func aSceneWhoseCameraFollowsThePointerOffersParallax() async throws {
        let fixture = try await sixFixture()
        defer { fixture.sandbox.remove() }
        let folder = try fixture.sandbox.folder("sources/700")
        try Data(#"{"type":"scene","file":"scene.json","title":"Камера","workshopid":"700"}"#.utf8).write(to: folder.appendingPathComponent("project.json"))
        try Data(#"{"general":{"cameraparallax":true,"cameraparallaxmouseinfluence":0.4},"objects":[]}"#.utf8).write(to: folder.appendingPathComponent("scene.json"))
        _ = fixture.world.service.importPaths([folder.path])
        fixture.agent.kinds["700"] = "scene"
        await fixture.model.execute(.reloadLibraryQuietly)
        await fixture.model.execute(.showSettings(itemID: "700"))
        #expect(fixture.model.settingsView?.playback.row(.parallax)?.present == true)
        await fixture.model.execute(.apply(itemID: "700", display: nil))
        await fixture.model.execute(.setOption(itemID: "700", name: .parallax, value: .bool(false)))
        #expect(fixture.agent.optionsInForce.parallax == false && fixture.model.message?.isError == false)
    }

    @Test func aPageOffersNoFilterNoRateAndNoParallax() async throws {
        let fixture = try await sixFixture()
        defer { fixture.sandbox.remove() }
        try writeColourTables(fixture, ["neutral"])
        let page = try fixture.world.webItem("sources/400")
        _ = fixture.world.service.importPaths([page.path])
        await fixture.model.execute(.reloadLibraryQuietly)
        await fixture.model.execute(.showSettings(itemID: "400"))
        let view = try #require(fixture.model.settingsView)
        let present = view.playback.presentRows.map(\.name)
        #expect(!present.contains(.filter) && !present.contains(.rate) && !present.contains(.parallax) && present.contains(.color) && present.contains(.flip))
        #expect(view.playback.notes.contains(Text.optionsNotOffered([.rate, .scaling, .background, .filter, .parallax], kind: .web)))
        // «Цветовая схема» heads the section.
        #expect(view.schemeColour?.name == "schemecolor" && !view.properties.contains { $0.name == "schemecolor" })
    }

    @Test func anAgentOfIncrementFourGetsNoneOfTheNewOptions() async throws {
        let fixture = try await sixFixture(capabilities: incrementFour, increment6Options: false)
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        try writeColourTables(fixture, ["neutral"])
        // Saved earlier (by an agent that took them).
        try fixture.world.service.changeSettings(key: "100") { $0.options = OptionValues(rate: 0.5, color: true, filter: "neutral") }
        await model.execute(.apply(itemID: "100", display: nil))
        let set = try sentObject(fixture.agent.lines(named: "set").last)
        #expect(set["options"] as? [String: Double] == ["rate": 0.5], "only what this agent knows: \(set)")
        await model.execute(.showSettings(itemID: "100"))
        let playback = try #require(model.settingsView?.playback)
        #expect(playback.presentRows.map(\.name) == OptionName.legacy, "\(playback.presentRows.map(\.name))")
        let before = fixture.agent.actions.count
        await model.execute(.setOption(itemID: "100", name: .filter, value: .string("neutral")))
        #expect(fixture.agent.actions.count == before && model.message?.text == Text.optionNotInAgent(.filter) && model.message?.isError == true)
        // Reset names only the six.
        fixture.agent.clarified = true
        await model.execute(.apply(itemID: "100", display: nil))
        await model.execute(.setOption(itemID: "100", name: .rate, value: .number(2)))
        await model.execute(.resetOptions(itemID: "100"))
        let reset = try sentObject(fixture.agent.lines(named: "set-options").last)
        #expect((reset["options"] as? [String: Any])?.keys.sorted() == OptionName.legacy.map(\.rawValue).sorted())
    }
}

@Suite @MainActor struct SoundTests {
    @Test func theStateIsSaidInWords() {
        #expect(Text.audioState(AudioStatus(rule: "on", permission: "granted", source: "system", capturing: true, demand: [1]), rule: "on") == "слушаю")
        #expect(Text.audioState(AudioStatus(rule: "on", permission: "granted", source: "test-tone", capturing: true, demand: [1]), rule: "on") == "слушаю (тестовый сигнал)")
        #expect(Text.audioState(AudioStatus(permission: "not-determined", demand: [1]), rule: "on") == "ждёт разрешения")
        #expect(Text.audioState(AudioStatus(permission: "denied", demand: [1]), rule: "on") == "нет разрешения")
        #expect(Text.audioState(AudioStatus(permission: "granted"), rule: "off") == "выключено")
        #expect(Text.audioState(AudioStatus(permission: "granted", source: "system"), rule: "on") == "никакие обои сейчас не слушают")
    }

    @Test func theRuleThePermissionAndTheSettingsAreAskedForOnlyByTheirActions() async throws {
        let fixture = try await sixFixture()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        fixture.agent.audio = AudioStatus(rule: "on", permission: "denied", source: "none", demand: [1])
        await model.refresh(includeJob: false)
        var view = model.audioView
        // Denied: macOS would ask nothing, so the button is not offered (System Settings is).
        #expect(view.available && view.ruleOn == true && view.state == "нет разрешения" && view.permissionDenied && !view.canAskPermission)
        #expect(fixture.agent.lines(named: "audio-permission").isEmpty && fixture.recorder.opened.isEmpty)
        // The switch of the rule.
        await model.execute(.setRule(name: .audio, value: .string("off")))
        #expect(fixture.agent.lines(named: "set-rules").last == #"{"request":"set-rules","rules":{"audio":"off"}}"#)
        // The permission: one request on the click, the outcome said.
        fixture.agent.permissionAnswer = "granted"
        await model.execute(.requestAudioPermission)
        #expect(fixture.agent.lines(named: "audio-permission") == [#"{"request":"audio-permission"}"#])
        #expect(model.message?.text == Text.audioPermissionOutcome("granted"))
        // System Settings at the pane of the permission.
        await model.execute(.openAudioSettings)
        #expect(fixture.recorder.opened.map(\.absoluteString) == ["x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture"])
        // An agent without the capability: nothing is sent.
        let old = try await sixFixture(capabilities: incrementFour)
        defer { old.sandbox.remove() }
        view = old.model.audioView
        #expect(!view.available && view.reason == Text.audioNotInAgent)
        await old.model.execute(.requestAudioPermission)
        await old.model.execute(.setRule(name: .audio, value: .string("off")))
        #expect(old.agent.lines(named: "audio-permission").isEmpty && old.agent.lines(named: "set-rules").isEmpty)
    }

    @Test func theLiveLevelExistsOnlyWhileSoundIsCapturedForADisplay() async throws {
        let fixture = try await sixFixture()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        await model.execute(.apply(itemID: "100", display: nil))
        fixture.agent.audio = AudioStatus(rule: "on", permission: "granted", source: "test-tone", capturing: false, level: 0.5, demand: [])
        await model.refresh(includeJob: false)
        #expect(model.liveLevel(display: 1) == nil && !model.needsLiveLevel)
        fixture.agent.audio = AudioStatus(rule: "on", permission: "granted", source: "test-tone", capturing: true, level: 0.5, demand: [1])
        await model.refresh(includeJob: false)
        #expect(model.liveLevel(display: 1) == 0.5 && model.needsLiveLevel)
        var drawn = 0
        model.onAudioLevel = { drawn += 1 }
        fixture.agent.audio?.level = 0.25
        await model.refreshAudioLevel()
        #expect(drawn == 1 && model.liveLevel(display: 1) == 0.25)
        // «Реагирует на звук» follows what the agent says of the wallpaper that shows.
        fixture.agent.readsAudio["100"] = true
        await model.refresh(includeJob: false)
        await model.execute(.showSettings(itemID: "100"))
        #expect(model.settingsView?.readsAudio == true)
    }
}

@Suite struct PresetDocumentTests {
    @Test func aDocumentRoundTrips() throws {
        let document = PresetDocument(name: "Вечер", wallpaperTitle: "Beach", wallpaperKind: "scene", workshopID: "123",
                                      properties: ["schemecolor": .string("0.2 0.4 1"), "speed": .number(3), "on": .bool(true)],
                                      options: OptionValues(volume: 0.4, rate: 0.5, color: true, brightness: 60, filter: "lutx32_daisy"))
        let text = document.encoded()
        #expect(text.contains("\"format\" : \"driftglass-preset\"") && text.contains("\"version\" : 1"))
        #expect(try PresetDocument.read(text) == document)
    }

    @Test func hostileOrWrongInputIsRefusedWithWords() {
        func refusal(_ text: String) -> PresetDocument.ReadError? {
            do {
                _ = try PresetDocument.read(text)
                return nil
            } catch {
                return error
            }
        }
        let head = #""format":"driftglass-preset","version":1"#
        #expect(refusal(String(repeating: " ", count: PresetDocument.maximumBytes + 1)) == .tooLarge(bytes: PresetDocument.maximumBytes + 1))
        #expect(refusal(String(repeating: "[", count: 100_000)) == .tooDeep)
        #expect(refusal("{" + head + #","properties":{"a":[[[[[[[[1]]]]]]]]}}"#) == .tooDeep)
        #expect(refusal(#"{"a":"[[[[[[[[[[[[["}"#) == .otherFormat, "brackets in a string do not count")
        #expect(refusal("not json") == .notJSON && refusal("[1]") == .notAnObject && refusal(#"{"format":"other","version":1}"#) == .otherFormat)
        #expect(refusal(#"{"format":"driftglass-preset","version":2}"#) == .unknownVersion("2"))
        #expect(refusal(#"{"format":"driftglass-preset","version":"1"}"#) == .unknownVersion("1"))
        #expect(refusal(#"{"format":"driftglass-preset","version":true}"#) == .unknownVersion("1"))
        #expect(refusal(#"{"format":"driftglass-preset"}"#) == .unknownVersion("—"))
        #expect(refusal("{" + head + #","properties":[1]}"#) == .wrongType(field: "properties"))
        #expect(refusal("{" + head + #","properties":{"a":{"b":1}}}"#) == .wrongType(field: "properties.a"))
        #expect(refusal("{" + head + #","options":"fast"}"#) == .wrongType(field: "options"))
        #expect(refusal("{" + head + #","options":{"rate":"fast"}}"#) == .optionRefused("rate"))
        #expect(refusal("{" + head + #","options":{"brightness":101}}"#) == .optionRefused("brightness"))
        #expect(refusal("{" + head + #","name":5}"#) == .wrongType(field: "name"))
        #expect(refusal("{" + head + #","wallpaper":{"workshopId":"12a"}}"#) == .wrongType(field: "wallpaper.workshopId"))
        let many = (0...PresetDocument.maximumProperties).map { "\"p\($0)\":1" }.joined(separator: ",")
        #expect(refusal("{" + head + ",\"properties\":{\(many)}}") == .tooManyProperties(PresetDocument.maximumProperties + 1))
        let long = String(repeating: "a", count: PresetDocument.maximumTextBytes + 1)
        #expect(refusal("{" + head + ",\"properties\":{\"t\":\"\(long)\"}}") == .textTooLong(field: "properties.t"))
        // Every refusal has its words.
        #expect(PresetDocument.ReadError.unknownVersion("2").text.contains("версия пресета 2"))
        // An option a newer version knows is skipped and named, not refused.
        let newer = try? PresetDocument.read("{" + head + #","options":{"sparkle":1,"rate":1.5}}"#)
        #expect(newer?.unknownOptions == ["sparkle"] && newer?.options == OptionValues(rate: 1.5))
    }
}

@Suite @MainActor struct PresetTests {
    @Test func aPresetIsSavedLoadedSharedAndReadBack() async throws {
        let fixture = try await sixFixture()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        let page = try fixture.world.webItem("sources/400")
        _ = fixture.world.service.importPaths([page.path])
        await model.execute(.reloadLibraryQuietly)
        await model.execute(.showSettings(itemID: "400"))
        await model.execute(.setProperty(itemID: "400", name: "speed", value: .number(7)))
        await model.execute(.setOption(itemID: "400", name: .color, value: .bool(true)))
        await model.execute(.savePreset(itemID: "400", name: "Вечер"))
        #expect(model.message?.text == Text.presetSaved("Вечер", replaced: false))
        let saved = try #require(model.settingsView?.presets.first)
        #expect(saved.name == "Вечер" && saved.properties["speed"] == .number(7) && saved.properties["trails"] == .bool(true) && saved.options.color == true)
        // Back to the defaults, then the preset again.
        await model.execute(.resetAll(itemID: "400"))
        #expect(try fixture.world.service.savedSettings(key: "400").properties.isEmpty && fixture.world.service.savedSettings(key: "400").options.isEmpty)
        await model.execute(.loadPreset(itemID: "400", name: "вечер"))
        #expect(try fixture.world.service.savedSettings(key: "400").properties["speed"] == .number(7))
        #expect(try fixture.world.service.savedSettings(key: "400").options.color == true)
        // Shared as JSON, read back from the clipboard text; what the wallpaper does not declare is skipped and named.
        // Round 2 of increment 11: «Поделиться JSON'ом» makes Wallpaper Engine's flat JSON
        // (RoundTwoTests). The document of before is still read, so one is written here the way it
        // used to be shared.
        let shared = PresetDocument(name: "Страница", wallpaperTitle: "Страница", wallpaperKind: "web", workshopID: "400",
                                    properties: ["speed": .number(7), "trails": .bool(true)], options: OptionValues(color: true)).encoded()
        let document = try PresetDocument.read(shared)
        #expect(document.properties["speed"] == .number(7) && document.wallpaperKind == "web")
        let edited = shared.replacingOccurrences(of: "\"speed\" : 7", with: "\"speed\" : 4, \"nothere\" : 1")
        await model.execute(.loadPresetText(itemID: "400", text: edited, source: .clipboard))
        #expect(model.message?.text.contains(Text.presetValuesNotDeclared(["nothere"])) == true, "\(model.message?.text ?? "")")
        #expect(try fixture.world.service.savedSettings(key: "400").properties["speed"] == .number(4))
        // A hostile text changes nothing and says why.
        await model.execute(.loadPresetText(itemID: "400", text: String(repeating: "[", count: 50), source: .file("x.json")))
        #expect(model.message?.isError == true && model.message?.text == Text.presetDocumentNotLoaded(.file("x.json"), PresetDocument.ReadError.tooDeep.text))
        #expect(try fixture.world.service.savedSettings(key: "400").properties["speed"] == .number(4))
        // Deleted.
        await model.execute(.deletePreset(itemID: "400", name: "Вечер"))
        #expect(model.settingsView?.presets.isEmpty == true)
    }

    @Test func applyingToAllCopiesTheSharedOptionsAfterTheQuestionSaysWhat() async throws {
        let fixture = try await sixFixture()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        try fixture.world.service.changeSettings(key: "100") {
            $0.options = OptionValues(volume: 0.3, rate: 0.5, flip: true, fps: 24, color: true, brightness: 80)
            $0.properties = ["speed": .number(3)]
        }
        await model.execute(.showSettings(itemID: "100"))
        let question = try #require(model.applyToAllQuestion(itemID: "100"))
        #expect(question.contains("Скорость воспроизведения: 50 %") && question.contains("Отразить: да") && question.contains("Яркость: 80"))
        #expect(question.contains("Свойства обоев, громкость, звук, цвет полей, ограничение кадров") && !question.contains("Громкость:"))
        await model.execute(.applyOptionsToAll(itemID: "100"))
        for key in ["200", "300"] {
            let other = try fixture.world.service.savedSettings(key: key)
            #expect(other.options == OptionValues(rate: 0.5, flip: true, color: true, brightness: 80) && other.properties.isEmpty, "\(key)")
        }
        #expect(try fixture.world.service.savedSettings(key: "100").options.volume == 0.3)
        #expect(model.message?.text.hasPrefix("Параметры записаны всем обоям библиотеки") == true)
    }
}

@Suite @MainActor struct WorkshopDetailTests {
    @Test func theDetailsAndTheActionsOfAWorkshopFile() async throws {
        let fixture = try await sixFixture()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        var opened: [URL] = []
        model.showWorkshopAddress = { opened.append($0) }
        var record = WorkshopFileDetails(workshopID: "100", result: 1, fetchedAt: 1)
        record.creator = "76561198000000001"
        record.fileSize = 999
        record.timeUpdated = 1_700_000_000
        record.tags = ["Abstract", "Everyone"]
        try fixture.world.service.store().saveMetadata([record])
        await model.execute(.showSettings(itemID: "100"))
        let details = try #require(model.settingsView?.workshop)
        #expect(details.workshopID == "100" && details.author == "76561198000000001" && details.updated == 1_700_000_000)
        #expect(Text.contentRatingName("Everyone") == "0+ (для всех возрастов)")
        // Nothing has been opened by showing it.
        #expect(fixture.recorder.opened.isEmpty && opened.isEmpty)
        await model.execute(.copyWorkshopLink(itemID: "100"))
        #expect(fixture.recorder.copied.last == "https://steamcommunity.com/sharedfiles/filedetails/?id=100")
        await model.execute(.openInWorkshop(itemID: "100"))
        // A Steam page shows in the tab, not behind the grid.
        #expect(model.workshop.showsSteamPages)
        // 1.1.1 touch-up (the owner's word): the author's works and the presets of a Workshop file
        // show in the grid of «Мастерская», which comes forward; no Steam page is opened for them.
        var paneShown = 0
        model.showWorkshopPane = { paneShown += 1 }
        await model.execute(.showAuthorWorks(itemID: "100"))
        if case .author(let steamID, _, let sort)? = model.workshop.related {
            #expect(steamID == "76561198000000001" && sort == .newest)
        } else {
            Issue.record("no author view: \(String(describing: model.workshop.related))")
        }
        #expect(paneShown == 1 && !model.workshop.showsSteamPages)
        await model.execute(.showWorkshopPresets(itemID: "100"))
        if case .presets(let id, _)? = model.workshop.related {
            #expect(id == "100")
        } else {
            Issue.record("no presets view: \(String(describing: model.workshop.related))")
        }
        #expect(paneShown == 2)
        #expect(opened.map(\.absoluteString) == ["https://steamcommunity.com/sharedfiles/filedetails/?id=100"])
        #expect(opened.allSatisfy { model.workshopSite.classify($0) != .steamLink && model.workshopSite.classify($0) != .signIn })
        // «Отписаться в Steam…»: the only thing that asks Steam to show a page, on its own action.
        #expect(fixture.recorder.opened.isEmpty)
        await model.execute(.unsubscribeInSteam(itemID: "100"))
        #expect(fixture.recorder.opened.map(\.absoluteString) == ["steam://url/CommunityFilePage/100"] && model.message?.text == Text.steamPageOpened)
        // A stock or local wallpaper has no Workshop details.
        let local = try fixture.world.videoItem("sources/mine", title: "Моё")
        _ = fixture.world.service.importPaths([local.path])
        await model.execute(.reloadLibraryQuietly)
        let key = try #require(model.items.first { $0.title == "Моё" }?.id)
        await model.execute(.showSettings(itemID: key))
        #expect(model.settingsView?.workshop == nil)
        await model.execute(.unsubscribeInSteam(itemID: key))
        #expect(model.message?.text == Text.notAWorkshopFile && fixture.recorder.opened.count == 1)
    }
}

@Suite @MainActor struct GridExtraTests {
    @Test func theGridSortsBySizeAndByDateUpdatedAndFiltersByRating() async throws {
        let fixture = try await sixFixture()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        let big = try fixture.world.videoItem("sources/900", title: "Большое", bytes: 50_000)
        // The rating as an item carries it.
        try Data(#"{"type":"video","file":"loop.mp4","title":"Большое","workshopid":"900","contentrating":"Everyone"}"#.utf8)
            .write(to: big.appendingPathComponent("project.json"))
        _ = fixture.world.service.importPaths([big.path])
        var record = WorkshopFileDetails(workshopID: "300", result: 1, fetchedAt: 1)
        record.timeUpdated = 4_000_000_000
        try fixture.world.service.store().saveMetadata([record])
        var filter = LibraryFilter()
        filter.sort = .size
        model.setFilter(filter)
        await model.waitUntilIdle()
        #expect(model.items.first?.id == "900", "\(model.items.map(\.id))")
        filter.sort = .updated
        model.setFilter(filter)
        await model.waitUntilIdle()
        #expect(model.items.first?.id == "300", "\(model.items.map(\.id))")
        filter.rating = "Mature"
        model.setFilter(filter)
        await model.waitUntilIdle()
        #expect(model.items.isEmpty)
        filter.rating = "Everyone"
        model.setFilter(filter)
        await model.waitUntilIdle()
        #expect(model.items.map(\.id) == ["900"] && filter.isNarrowing)
    }
}
