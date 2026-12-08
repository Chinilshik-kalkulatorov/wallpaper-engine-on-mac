import Foundation
import Testing
@testable import DriftglassCore

// Increment 5, the window side (docs/02-architecture.md, "Window app, library, bundle"): what the
// first real content showed to be wrong. Every fixture here is written by the test; nothing of
// Wallpaper Engine's files is in this folder. The keys are the ones Wallpaper Engine uses for
// its stock properties, which is all that is taken from it.

@Suite struct PropertyLabelTests {
    @Test func aKeyOfTheTableIsShownInRussian() {
        #expect(Text.propertyLabel("ui_browse_properties_scheme_color") == "Цвет схемы")
        #expect(Text.propertyLabel("ui_browse_properties_accent_color") == "Акцентный цвет")
        #expect(Text.propertyLabel("ui_browse_properties_background_color") == "Цвет фона")
        #expect(Text.propertyLabel("ui_browse_properties_mountain_scale") == "Высота гор")
        #expect(Text.propertyLabel("ui_editor_properties_brightness") == "Яркость")
        #expect(Text.propertyLabel("UI_Browse_Properties_Scheme_Color") == "Цвет схемы", "keys are compared without regard to case")
        // The choices of a combo are keys too.
        #expect(Text.propertyLabel("ui_browse_properties_large") == "Крупные" && Text.propertyLabel("ui_browse_properties_small") == "Мелкие")
        // Every entry of the table is a Russian text.
        for (key, label) in Text.propertyKeyLabels {
            #expect(label.unicodeScalars.contains { $0.value >= 0x0400 && $0.value <= 0x04FF }, "\(key): \(label)")
            #expect(Text.propertyLabel("ui_browse_properties_" + key) == label)
        }
    }

    @Test func aKeyTheTableDoesNotKnowIsShownWithoutItsPrefixNeverRaw() {
        #expect(Text.propertyLabel("ui_browse_properties_tail_lights") == "Tail lights")
        #expect(Text.propertyLabel("ui_editor_properties_bloom_strength") == "Bloom strength")
        #expect(Text.propertyLabel("ui_something_else") == "Else", "the section goes, what it is about stays")
        #expect(Text.propertyLabel("ui_x") == "X")
        for key in ["ui_browse_properties_tail_lights", "ui_editor_properties_a_b_c", "ui_whatever"] {
            let shown = Text.propertyLabel(key)
            #expect(!shown.lowercased().hasPrefix("ui_") && !shown.contains("_") && !shown.isEmpty, "\(key) is shown as \(shown)")
        }
        // The bare prefix says nothing: the name of the property stands in.
        #expect(Text.propertyLabel("", fallback: "schemecolor") == "schemecolor")
        #expect(Text.propertyLabel("  ", fallback: "ui_editor_properties_speed") == "Скорость")
    }

    @Test func theHostsEnglishWordingOfAKeyIsShownInRussianAndAnAuthorsTextStays() {
        #expect(Text.propertyLabel("Scheme Color") == "Цвет схемы")
        #expect(Text.propertyLabel("Scheme color") == "Цвет схемы")
        #expect(Text.propertyLabel("Background color") == "Цвет фона")
        // What an author wrote himself is his text.
        for own in ["Light Speed", "Dino", "God Rays", "Logo X position", "Speed", "Цвет неба", "Bar color", "Accent 1"] {
            #expect(Text.propertyLabel(own) == own)
        }
        // A text with an underscore that is no key of the interface stays too.
        #expect(Text.propertyLabel("my_label") == "my_label")
    }

    /// What the item declares (read with WEKit) and what the agent lists for a wallpaper that
    /// shows go through the same table, so the panel reads the same either way.
    @Test func theDeclarationAndTheAgentsListGiveTheSameLabels() throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        let folder = try sandbox.folder("item")
        let project = #"""
        {"type":"scene","file":"scene.json","title":"T","general":{"properties":{
          "schemecolor":{"order":0,"text":"ui_browse_properties_scheme_color","type":"color","value":"1 0 0"},
          "style":{"order":1,"text":"ui_browse_properties_style","type":"combo","value":"0",
                   "options":[{"label":"ui_browse_properties_large","value":"0"},{"label":"ui_browse_properties_small","value":"1"}]},
          "bg":{"order":2,"text":"ui_browse_properties_background_color","type":"color","value":"0 0 0","condition":"style.value=='1'"},
          "own":{"order":3,"text":"Light Speed","type":"slider","min":0,"max":2,"value":1},
          "odd":{"order":4,"text":"ui_browse_properties_tail_lights","type":"bool","value":true}}}}
        """#
        try Data(project.utf8).write(to: folder.appendingPathComponent("project.json"))
        try Data("{}".utf8).write(to: folder.appendingPathComponent("scene.json"))
        let declared = try WallpaperDeclaration.read(folder: folder, libraryItems: nil).properties
        #expect(declared.map(\.label) == ["Цвет схемы", "Стиль", "Цвет фона", "Light Speed", "Tail lights"])
        #expect(declared[1].options.map(\.label) == ["Крупные", "Мелкие"])
        #expect(declared.map(\.condition) == [nil, nil, "style.value=='1'", nil, nil])

        // The agent sends the texts of the file as they are.
        let line = #"""
        {"ok":true,"state":{"version":2,"displays":[{"id":1,"wallpaper":{"kind":"scene","title":"T","source":"/x","properties":[
          {"name":"schemecolor","type":"color","label":"ui_browse_properties_scheme_color","settable":true,"value":"1 0 0"},
          {"name":"style","type":"combo","label":"ui_browse_properties_style","settable":true,"value":"0",
           "options":[{"label":"ui_browse_properties_large","value":"0"},{"label":"ui_browse_properties_small","value":"1"}]},
          {"name":"own","type":"slider","label":"Light Speed","settable":true,"value":1,"min":0,"max":2},
          {"name":"odd","type":"bool","label":"ui_browse_properties_tail_lights","settable":true,"value":true},
          {"name":"ui_editor_properties_mode","type":"bool","settable":true,"value":true}]}}]}}
        """#
        let reply = try AgentReply.parse(line: line.replacingOccurrences(of: "\n", with: " "))
        let listed = try #require(reply.state?.displays.first?.wallpaper?.properties)
        #expect(listed.map(\.label) == ["Цвет схемы", "Стиль", "Light Speed", "Tail lights", "Режим"])
        #expect(listed[1].options.map(\.label) == ["Крупные", "Мелкие"])
        #expect(listed.map(\.name).last == "ui_editor_properties_mode", "the name stays what it is: it is what the agent is told")
    }

    /// Review of increment 5: the real web page Corsair-O-Tron writes the default of a slider as
    /// "150" and of a switch as "true". The panel showed a slider without a number at its left
    /// end and a switch that was off, while the page played with 150 and with the switch on.
    /// Both shapes, read from the item and from the agent's list.
    @Test func aDefaultWrittenAsAStringIsANumberForASliderAndAFlagForASwitch() throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        let folder = try sandbox.folder("item")
        let project = #"""
        {"type":"web","file":"index.html","title":"T","general":{"properties":{
          "bar":{"order":0,"text":"Bar height","type":"slider","min":0,"max":650,"value":"150"},
          "rings":{"order":1,"text":"Rings","type":"bool","value":"true"},
          "off":{"order":2,"text":"Off","type":"bool","value":"false"},
          "half":{"order":3,"text":"Half","type":"slider","min":0,"max":1,"value":" 0.5 "},
          "words":{"order":4,"text":"Words","type":"slider","min":0,"max":9,"value":"many"},
          "name":{"order":5,"text":"Name","type":"textinput","value":"150"}}}}
        """#
        try Data(project.utf8).write(to: folder.appendingPathComponent("project.json"))
        try Data("<html></html>".utf8).write(to: folder.appendingPathComponent("index.html"))
        let declared = try WallpaperDeclaration.read(folder: folder, libraryItems: nil).properties
        let byName = Dictionary(uniqueKeysWithValues: declared.map { ($0.name, $0) })
        #expect(byName["bar"]?.value == .number(150) && byName["bar"]?.defaultValue == .number(150))
        #expect(byName["bar"]?.control == .slider(min: 0, max: 650, whole: true))
        #expect(byName["rings"]?.value == .bool(true) && byName["off"]?.value == .bool(false))
        #expect(byName["half"]?.value == .number(0.5) && byName["half"]?.fraction == true)
        #expect(byName["words"]?.value == .string("many"), "what is no number stays what it is")
        #expect(byName["name"]?.value == .string("150"), "a text is a text")
        // The value the panel starts from is one the agent takes.
        #expect(byName["bar"]?.acceptedExactly(.number(150)) == .number(150))

        // The same from an agent that reports the raw values (0.4.1 did).
        let line = #"""
        {"ok":true,"state":{"version":2,"displays":[{"id":1,"wallpaper":{"kind":"web","title":"T","source":"/x","properties":[
          {"name":"bar","type":"slider","label":"Bar height","settable":true,"value":"150","defaultValue":"150","min":0,"max":650},
          {"name":"rings","type":"bool","label":"Rings","settable":true,"value":"true","defaultValue":"true"},
          {"name":"one","type":"bool","label":"One","settable":true,"value":1},
          {"name":"name","type":"textinput","label":"Name","settable":true,"value":"150"}]}}]}}
        """#
        let reply = try AgentReply.parse(line: line.replacingOccurrences(of: "\n", with: " "))
        let listed = try #require(reply.state?.displays.first?.wallpaper?.properties)
        #expect(listed.map(\.value) == [.number(150), .bool(true), .bool(true), .string("150")])
        #expect(listed[0].defaultValue == .number(150) && listed[1].defaultValue == .bool(true))
        // The rule itself.
        #expect(PropertyDescription.typed(.string("1e2"), type: "slider") == .number(100))
        #expect(PropertyDescription.typed(.string("nan"), type: "slider") == .string("nan"))
        #expect(PropertyDescription.typed(.string("YES"), type: "bool") == .bool(true))
        #expect(PropertyDescription.typed(.number(0), type: "bool") == .bool(false))
        #expect(PropertyDescription.typed(.string("1"), type: "combo") == .string("1"), "a choice keeps the value its options have")
        #expect(PropertyDescription.typed(nil, type: "slider") == nil)
    }

    /// Review of increment 5: a project without a `type` is a scene, a page or a video by the
    /// extension of its `file`. The contract makes that the rule of the format, so it is no
    /// remark of the item: no «есть замечание» on its tile and no note in its panel. A type
    /// that is written and unknown stays a remark.
    @Test func aProjectWithoutATypeCarriesNoRemark() throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        let plain = try sandbox.folder("plain")
        try Data(#"{"file":"scene.json","title":"No type"}"#.utf8).write(to: plain.appendingPathComponent("project.json"))
        try Data("{}".utf8).write(to: plain.appendingPathComponent("scene.json"))
        let declared = try WallpaperDeclaration.read(folder: plain, libraryItems: nil)
        #expect(declared.kind == .scene && declared.issues.isEmpty, "\(declared.issues)")
        // WEKit's own words for it, and what is not it.
        #expect(Text.isOrdinaryItemRemark(#"no usable "type"; scene assumed from the extension of "file""#))
        #expect(Text.isOrdinaryItemRemark(#"no usable "type"; web assumed from the extension of "file""#))
        #expect(!Text.isOrdinaryItemRemark(#"unknown type "hologram""#) && !Text.isOrdinaryItemRemark("no usable \"type\"; nothing to go by"))
        #expect(WallpaperDeclaration.remarks([#"unknown type "hologram""#, #"no usable "type"; scene assumed from the extension of "file""#])
                == [#"unknown type "hologram""#])
        let odd = try sandbox.folder("odd")
        try Data(#"{"type":"hologram","file":"scene.json","title":"Odd"}"#.utf8).write(to: odd.appendingPathComponent("project.json"))
        try Data("{}".utf8).write(to: odd.appendingPathComponent("scene.json"))
        let other = try WallpaperDeclaration.read(folder: odd, libraryItems: nil)
        #expect(other.issues.contains { $0.contains("unknown type") }, "\(other.issues)")
        // A playlist of nothing but programs for Windows is not "without downloaded wallpapers".
        let only = Text.playlistNothingToPlay("П", notDownloaded: 0, windowsPrograms: 2)
        #expect(only.contains("только программы для Windows (2)") && !only.contains("нет загруженных"), "\(only)")
        #expect(Text.playlistNothingToPlay("П", notDownloaded: 3).contains("нет загруженных обоев") )
        let mixed = Text.playlistNothingToPlay("П", notDownloaded: 1, windowsPrograms: 1)
        #expect(mixed.contains("Не загружено: 1.") && mixed.contains("Программ для Windows: 1"), "\(mixed)")
        // The agent's note about a blank picture is told apart from its other notes.
        #expect(Text.isBlankPictureNote("the scene loaded, but the engine mirage draws nothing: every pixel of its frames was one colour (0 0 0 of 255) during 4 s of playing"))
        #expect(Text.isBlankPictureNote("the scene loaded, but the engine wm draws nothing: every point looked at in its frames was one colour (0 0 0 of 255) during 4 s of playing; no other engine draws it either"))
        #expect(!Text.isBlankPictureNote("the scene is shown by the engine wm: mirage loaded the scene and drew nothing"))
        #expect(!Text.isBlankPictureNote("the scene was loaded again to apply \"speed\""))
    }

    @Test func aColourIsWrittenWithTwoDecimals() {
        #expect(Text.colourValue("0.984313725490196 1 0") == "0.98 1 0")
        #expect(Text.colourValue("0.2823529411764706 0.5019607843137255 0") == "0.28 0.5 0")
        #expect(Text.colourValue("1 0 0") == "1 0 0" && Text.colourValue("0.608 0.36 0.412") == "0.61 0.36 0.41")
        #expect(Text.colourValue("0.5 0.5 0.5 1") == "0.5 0.5 0.5 1")
        #expect(Text.colourValue("red") == "red" && Text.colourValue("") == "" && Text.colourValue("1 2") == "1 2")
    }
}

@Suite struct PropertyConditionTests {
    private let values: [String: PropertyValue] = [
        "scene": .string("circuit"), "effect": .string("rainbowpulse"), "pulseanimation": .string("random"),
        "style": .string("0"), "rainbowscheme": .bool(false), "showbottom": .string("150"), "count": .number(3),
    ]

    private func holds(_ expression: String) -> Bool? { PropertyCondition.evaluate(expression, values: values) }

    @Test func theConditionsRealWallpapersWriteAreUnderstood() {
        #expect(holds("style.value=='1'") == false && holds("style.value == '0'") == true)
        #expect(holds("scene.value !== 'cartoon' && scene.value !== 'ram'") == true)
        #expect(holds("effect.value.endsWith('wave') === true") == false)
        #expect(holds("effect.value.endsWith('pulse') === true") == true)
        #expect(holds("effect.value === 'visor'") == false)
        #expect(holds("effect.value.endsWith('spiral') === true && scene.value !== 'ram'") == false)
        #expect(holds("effect.value.endsWith('pulse') === true && pulseanimation.value === 'static'") == false)
        #expect(holds("effect.value.endsWith('pulse') === true && pulseanimation.value !== 'static'") == true)
        #expect(holds("effect.value.startsWith('rainbow') === false") == false)
        #expect(holds("rainbowscheme.value") == false && holds("!rainbowscheme.value") == true)
        // A number kept as a text, as a project file sometimes has it.
        #expect(holds("showbottom.value > 0") == true && holds("showbottom.value <= 100") == false)
        #expect(holds("count.value >= 3 || rainbowscheme.value") == true)
        #expect(holds("(count.value < 3 || style.value != \"0\") && true") == false)
        #expect(holds("effect.value.includes('bow')") == true && holds("style.value == 0") == true && holds("style.value === 0") == false)
    }

    /// Review of increment 5: `!` binds to the operand behind it, as JavaScript reads it.
    /// `!name.value === false` is `(!name.value) === false`: for an empty text `!""` is true, so
    /// the whole is false and the property is hidden; read as `!(name.value === false)` it
    /// would be shown.
    @Test func notBindsToItsOperandAsInJavaScript() {
        let values: [String: PropertyValue] = ["name": .string(""), "on": .bool(true), "off": .bool(false), "n": .number(2)]
        func holds(_ expression: String) -> Bool? { PropertyCondition.evaluate(expression, values: values) }
        #expect(holds("!name.value === false") == false)
        #expect(holds("!name.value === true") == true)
        #expect(holds("!on.value === off.value") == true && holds("!off.value === off.value") == false)
        #expect(holds("on.value === !off.value") == true, "also on the right of a comparison")
        #expect(holds("!on.value == 0") == true && holds("!n.value < 1") == true)
        // Brackets say the other reading, and the plain uses are what they were.
        #expect(holds("!(name.value === false)") == true)
        #expect(holds("!(on.value && off.value)") == true && holds("!on.value || !off.value") == true)
        #expect(holds("!!on.value") == true && holds("!on.value && on.value") == false)
        #expect(holds("on.value !== off.value") == true && holds("n.value != 2") == false, "!= and !== are no negation")
    }

    @Test func whatIsNotUnderstoodIsNotGuessed() {
        for odd in ["", "nosuch.value == 1", "scene.value ===", "scene == 'circuit'", "window.close()", "scene.value.length > 3",
                    "scene.value == 'a' ; 1", "'unterminated", "scene.value == 'it\\'s'", "(scene.value == 'circuit'",
                    String(repeating: "(", count: 100) + "true" + String(repeating: ")", count: 100), String(repeating: "!", count: 100) + "true"] {
            #expect(holds(odd) == nil, "\(odd.prefix(40))")
        }
    }

    @Test func aPropertyIsShownUnlessItsConditionIsKnownToFail() {
        func property(_ name: String, _ value: PropertyValue, condition: String? = nil) -> PropertyDescription {
            var description = PropertyDescription(name: name, type: "bool", label: name, settable: true, value: value)
            description.condition = condition
            return description
        }
        let list = [property("style", .string("0")), property("bg", .bool(true), condition: "style.value=='1'"),
                    property("glow", .bool(true), condition: "style.value=='0'"), property("odd", .bool(true), condition: "what is this"),
                    property("blank", .bool(true), condition: "  ")]
        #expect(PropertyCondition.visible(list).map(\.name) == ["style", "glow", "odd", "blank"])
        var other = list
        other[0].value = .string("1")
        #expect(PropertyCondition.visible(other).map(\.name) == ["style", "bg", "odd", "blank"])
    }
}

@Suite struct BlankPictureTests {
    private func reply(picture: String?, colour: String? = nil, tried: String = "[]", engine: String = "auto", notes: String = "[]") throws -> WallpaperInfo {
        var scene = #""engine":"wm","engineVersion":"x","hostPid":7,"frames":90,"fps":30,"gpuMs":1,"footprintBytes":1000,"issues":[],"unresolved":[],"host":"running","tried":"# + tried
        if let picture { scene += #","picture":"\#(picture)""# }
        if let colour { scene += #","pictureColour":"\#(colour)""# }
        let line = #"{"ok":true,"state":{"version":2,"capabilities":["scene","picture-check","scene-engines"],"sceneEngines":[{"name":"wm","available":true},{"name":"mirage","available":true}],"displays":[{"id":1,"name":"D","playing":true,"pauseReasons":[],"wallpaper":{"kind":"scene","title":"S","source":"/x","muted":true,"engine":"\#(engine)","renderer":{"kind":"scene","notes":\#(notes),"scene":{\#(scene)}}}}]}}"#
        return try #require(try AgentReply.parse(line: line).state?.displays.first?.wallpaper)
    }

    @Test func thePictureOfASceneIsReadFromTheAgent() throws {
        #expect(try reply(picture: nil).scene?.picture == nil, "an agent without the capability says nothing")
        #expect(try reply(picture: nil).scene?.isBlank == false)
        #expect(try reply(picture: "ok").scene?.isBlank == false && reply(picture: "unchecked").scene?.picture == "unchecked")
        let blank = try #require(try reply(picture: "blank", colour: "195 195 195").scene)
        #expect(blank.isBlank && blank.pictureColour == "195 195 195")
        // Anything else is not shown.
        #expect(try reply(picture: "purple").scene?.picture == nil)
        #expect(try reply(picture: "blank", colour: "<b>red</b>").scene?.pictureColour == nil)
        #expect(try reply(picture: "blank", colour: "1 2 300").scene?.pictureColour == nil)
    }

    @Test func aBlankSceneIsNamedInTheStatusLineAndTheSceneLine() throws {
        let wallpaper = try reply(picture: "blank", colour: "0 0 0")
        var display = DisplayInfo(id: 1, name: "D", pointWidth: nil, pointHeight: nil, playing: true, pauseReasons: [], wallpaper: wallpaper, error: nil)
        #expect(DisplayPresentation.stateLine(display) == "воспроизводится · без звука · сцена загрузилась, но рисует пустой кадр")
        let scene = try #require(wallpaper.scene)
        #expect(Text.sceneLine(scene).contains("рисует пустой кадр") && !Text.sceneLine(scene).contains("замечаний нет"), "\(Text.sceneLine(scene))")
        #expect(Text.sceneTip(scene).contains("Сцена загрузилась, но рисует пустой кадр (весь кадр одного цвета: 0 0 0 из 255)"))
        // A scene that draws, one not looked at yet and an older agent: nothing of it.
        for picture in ["ok", "unchecked", nil] as [String?] {
            display.wallpaper = try reply(picture: picture)
            #expect(DisplayPresentation.stateLine(display) == "воспроизводится · без звука")
            #expect(Text.sceneLine(try #require(display.wallpaper?.scene)).hasSuffix("замечаний нет"))
        }
        #expect(Text.sceneBlank == "Сцена загрузилась, но рисует пустой кадр", "the words of the contract")
    }

    @Test func theHintIsToChooseTheOtherEngineWhereThatCanHelp() throws {
        // An engine the owner named: the agent switches nothing; the other engine is offered.
        var scene = try #require(try reply(picture: "blank", colour: "0 0 0", engine: "wm").scene)
        var hint = Text.sceneBlankHint(scene, requested: "wm", others: ["mirage"])
        #expect(hint.hasPrefix("Сцена загрузилась, но рисует пустой кадр (весь кадр одного цвета: 0 0 0 из 255)."))
        #expect(hint.contains("Этот движок выбран вами") && hint.contains("Выберите в списке «Движок сцены» другой движок (mirage) или «Автоматически»."), "\(hint)")
        // Automatic, and the agent found the other engine blank too: nothing to choose.
        scene = try #require(try reply(picture: "blank", tried: #"[{"engine":"mirage","code":"scene-blank","error":"drew nothing"}]"#).scene)
        hint = Text.sceneBlankHint(scene, requested: nil, others: ["mirage"])
        #expect(hint.contains("mirage тоже рисует пустой кадр") && hint.contains("не рисует ни один движок") && !hint.contains("Выберите"), "\(hint)")
        // Automatic, and the other engine could not load the scene.
        scene = try #require(try reply(picture: "blank", tried: #"[{"engine":"mirage","code":"scene-load-failed","error":"nothing to draw"}]"#).scene)
        hint = Text.sceneBlankHint(scene, requested: nil, others: ["mirage"])
        #expect(hint.contains("mirage эту сцену не загрузил") && !hint.contains("Выберите"), "\(hint)")
        // Automatic, nothing tried yet, another engine is installed.
        scene = try #require(try reply(picture: "blank").scene)
        #expect(Text.sceneBlankHint(scene, requested: nil, others: ["mirage"]).hasSuffix("Выберите в списке «Движок сцены» другой движок (mirage)."))
        #expect(Text.sceneBlankHint(scene, requested: nil, others: []).hasSuffix("Другого установленного движка нет."))
        #expect(Text.sceneBlankHint(scene, requested: nil, others: ["mirage"], trying: true).hasSuffix("Сейчас пробуется другой движок."))
        // What the agent says of an engine that drew nothing, in the list of engines tried.
        #expect(Text.engineAttempt(EngineAttempt(engine: "wm", code: "scene-blank", error: "x")) == "wm: загрузил сцену, но рисовал пустой кадр (один цвет)")
        #expect(Text.enginesTriedHeading([EngineAttempt(engine: "wm", code: "scene-blank", error: "x")]) == "Другие движки:")
    }
}

@Suite struct WaitReasonTextTests {
    private func reason(_ code: SteamWaitReason.Code, seconds: Int? = nil, waitSeconds: Int? = nil, count: Int? = nil, detail: String? = nil,
                        accepted: Int? = nil, command: String? = nil) -> SteamWaitReason {
        SteamWaitReason(code, "english words that must not be shown", seconds: seconds, waitSeconds: waitSeconds, count: count, detail: detail,
                        acceptedAfterSeconds: accepted, command: command)
    }

    @Test func everyReasonIsSaidInRussian() {
        for code in SteamWaitReason.Code.allCases {
            let text = Text.steamWaitReason(reason(code, seconds: 12, waitSeconds: 60, count: 2, detail: "x"))
            #expect(text.unicodeScalars.contains { $0.value >= 0x0400 && $0.value <= 0x04FF }, "\(code.rawValue): \(text)")
            #expect(!text.contains("english words"), "\(code.rawValue): LibraryKit's own line is not shown")
        }
    }

    @Test func theReasonsAboutTheConsoleLogNameTheCommandWhereItHelps() {
        let stalled = Text.steamWaitReason(reason(.depotStalled, command: "download_depot 431960 431961"))
        #expect(stalled.contains("console_log.txt") && stalled.contains("её окончание так и не записано"))
        #expect(stalled.hasSuffix("Введите в консоли Steam ещё раз: download_depot 431960 431961 — Steam продолжит с того места, где остановился"))
        let failed = Text.steamWaitReason(reason(.depotFailed, detail: "Disk write failure", command: "download_depot 431960 431961"))
        #expect(failed.contains("загрузка базовых файлов не удалась (Disk write failure)") && failed.contains("download_depot 431960 431961"))
        // A download that is running needs no command, only patience.
        let running = Text.steamWaitReason(reason(.depotRunning))
        #expect(running.contains("её окончание ещё не записано") && !running.contains("download_depot"))
        let quiet = Text.steamWaitReason(reason(.noEndLogged, seconds: 600, waitSeconds: 3600))
        #expect(quiet == "Steam нигде не записал окончание загрузки; без такой отметки папка берётся после 60 мин без изменений (прошло 10 мин)")
        #expect(Text.steamWaitReason(reason(.changedRecently, seconds: 12, waitSeconds: 60)) == "файлы менялись 12 с назад; нужно 60 с без изменений")
        #expect(Text.steamWaitReason(reason(.partialFiles, count: 4, detail: "a.tmp, b.part", accepted: 900))
            == "в папке есть временные или недописанные файлы (4): a.tmp, b.part (через 15 мин без изменений папка берётся и так)")
        #expect(Text.steamWaitReasons([]) == "")
        #expect(Text.steamWaitReasons([reason(.noShaders)]).hasPrefix("Причина: ") && Text.steamWaitReasons([reason(.noShaders), reason(.depotRunning)]).hasPrefix("Причины: "))
    }

    @Test func theLinesOfTheWindowSayWhyBaseFilesAreNotTakenYet() {
        var status = SteamStatus()
        status.steamFound = true
        status.base = .missing
        let stalled = reason(.depotStalled, command: SteamCommands.base)
        status.arriving = [SteamArrival(isBase: true, workshopID: nil, bytes: 400 << 20, fileCount: 3000, quietSeconds: 7200, reasons: [stalled]),
                           SteamArrival(isBase: false, workshopID: "123", bytes: 40 << 20, fileCount: 7, quietSeconds: 3,
                                        reasons: [reason(.changedRecently, seconds: 3, waitSeconds: 60)])]
        // The status line: one stopped and waits for the owner, one is arriving.
        #expect(Text.steamStatusLine(status, checked: true)
            == "Steam найден · базовые файлы Wallpaper Engine: нет · ждут импорта: 0 · загружаются: 1 · остановились: 1 (см. «Файл → Получение обоев…»)")
        // The live line of the tab.
        let live = Text.steamLiveLine(status, checked: true, lastNote: nil, depotQuietMinutes: 60)
        #expect(live.hasPrefix("Ещё не взято из папок Steam: базовые файлы — 400 МБ, файлов: 3000, без изменений 2 ч 0 мин. Причина: консоль Steam (console_log.txt)"), "\(live)")
        #expect(live.contains("download_depot 431960 431961") && live.contains("обои 123 — 40,0 МБ, файлов: 7, без изменений 3 с. Причина: файлы менялись 3 с назад"), "\(live)")
        #expect(!live.contains("english words") && !live.contains(".."), "\(live)")
        // The step about the base files.
        let line = try? #require(Text.baseWaitLine(status))
        #expect(line?.hasPrefix("В папке Steam лежат базовые файлы (400 МБ), но в библиотеку они ещё не взяты. Причина: ") == true)
        #expect(Text.baseWaitNeedsCommand(status))
        // Review of increment 5: with base files already in the library nothing has to be done.
        // The line says so first, nothing is coloured as a call to act, and the list of what
        // lies in the Steam folders does not print the same reason a second time.
        let calm = try? #require(Text.baseWaitLine(status, base: .present))
        #expect(calm?.hasPrefix("Сценам хватает файлов, которые уже в библиотеке, так что делать ничего не обязательно.") == true, "\(calm ?? "")")
        #expect(calm?.contains("ещё одна их копия (400 МБ)") == true && calm?.contains("Причина: консоль Steam (console_log.txt)") == true)
        #expect(!Text.baseWaitNeedsCommand(status, base: .present) && Text.baseWaitNeedsCommand(status, base: .provisional("no end mark")))
        let short = Text.steamLiveLine(status, checked: true, lastNote: nil, depotQuietMinutes: 60, baseReasonsShownAbove: true)
        #expect(short.hasPrefix("Ещё не взято из папок Steam: базовые файлы — 400 МБ, файлов: 3000, без изменений 2 ч 0 мин (почему не взяты, сказано выше, в шаге 2); обои 123"), "\(short)")
        #expect(!short.contains("console_log.txt") && short.contains("Причина: файлы менялись 3 с назад"), "the other reasons stay: \(short)")
        status.arriving = [status.arriving[1]]
        #expect(Text.baseWaitLine(status) == nil && !Text.baseWaitNeedsCommand(status))
        // A folder added by hand that Steam has not finished: the reasons, not LibraryKit's line.
        let refused = Text.failure(.steamUnfinished("english words that must not be shown", [stalled]))
        #expect(refused.hasPrefix("Steam ещё не закончил загрузку этой папки") && refused.contains("Причина: консоль Steam") && !refused.contains("english"))
        #expect(Text.failure(.steamUnfinished("only this line")).hasSuffix("(only this line)"), "without parts, LibraryKit's own words stand")
    }
}

@Suite @MainActor struct WindowsProgramTests {
    /// A library with a video, a scene and a program for Windows (an .exe the test writes).
    private func fixture() throws -> ModelFixture {
        let fixture = try ModelFixture()
        let folder = try fixture.sandbox.folder("sources/400")
        let project = #"{"file":"tool.exe","title":"Овцы","preview":"preview.jpg","general":{"properties":{"schemecolor":{"text":"Scheme color","type":"color","value":"0 0 0"}}}}"#
        try Data(project.utf8).write(to: folder.appendingPathComponent("project.json"))
        try Data("MZ".utf8).write(to: folder.appendingPathComponent("tool.exe"))
        _ = fixture.world.service.importPaths([folder.path])
        return fixture
    }

    @Test func aWindowsProgramIsNamedAndNotApplied() async throws {
        let fixture = try fixture()
        defer { fixture.sandbox.remove() }
        await fixture.model.start(startAgent: false)
        let program = try #require(fixture.model.items.first { $0.kind == .application })
        #expect(program.isPresent && program.title == "Овцы")
        let reason = try #require(Text.kindNotPlayable(program.kind, title: program.title))
        #expect(reason == "«Овцы» — программа для Windows. На Mac она не запускается, поэтому применить её как обои нельзя.")
        #expect(Text.kindNotPlayable(.application, title: "T", file: "tool.exe")?.contains("программа для Windows (tool.exe)") == true)
        for kind in [ItemKind.scene, .video, .web, .preset, .unknown] { #expect(Text.kindNotPlayable(kind, title: "T") == nil) }

        // A double-click (the button is disabled): the reason, and the agent is not asked.
        let before = fixture.agent.lines.count
        fixture.model.perform(.apply(itemID: program.id, display: nil))
        await fixture.model.waitUntilIdle()
        #expect(fixture.model.message?.isError == true && fixture.model.message?.text == reason)
        #expect(fixture.agent.lines.dropFirst(before).filter { $0.contains("\"request\":\"set\"") }.isEmpty, "no set request was sent: \(fixture.agent.lines)")

        // Its settings: what it is, and no control of a wallpaper that never plays.
        fixture.model.perform(.showSettings(itemID: program.id))
        await fixture.model.waitUntilIdle()
        let view = try #require(fixture.model.settingsView)
        #expect(view.notPlayable == Text.windowsProgramNote && view.properties.isEmpty && view.playback.rows.isEmpty && view.playback.engine == nil)
        // Another wallpaper has its panel as before.
        fixture.model.perform(.showSettings(itemID: "100"))
        await fixture.model.waitUntilIdle()
        #expect(fixture.model.settingsView?.notPlayable == nil && fixture.model.settingsView?.playback.rows.isEmpty == false)
    }

    @Test func aWindowsProgramInAPlaylistIsPassedOver() async throws {
        let fixture = try fixture()
        defer { fixture.sandbox.remove() }
        await fixture.model.start(startAgent: false)
        let program = try #require(fixture.model.items.first { $0.kind == .application })
        _ = try fixture.world.service.createPlaylist("Смесь", keys: ["100", program.id, "300"])
        let resolved = try fixture.world.service.resolvePlaylist("Смесь")
        #expect(resolved.items.map(\.key) == ["100", "300"] && resolved.notPlayable == 1 && resolved.notDownloaded == 0)
        let info = try #require(try fixture.world.service.playlists().first { $0.name == "Смесь" })
        #expect(info.items.map(\.isPlayable) == [true, false, true] && info.items.allSatisfy(\.isPresent))
        #expect(info.presentCount == 2 && info.missingCount == 0 && info.notPlayableCount == 1)
        #expect(Text.playlistSkippedWindows(1) == "Программы для Windows пропущены: 1.")

        // A kind nobody knows is not judged by the window: it goes to the agent, which answers.
        let odd = try fixture.sandbox.folder("sources/500")
        try Data(#"{"type":"hologram","file":"x.bin","title":"Неизвестное"}"#.utf8).write(to: odd.appendingPathComponent("project.json"))
        try Data("x".utf8).write(to: odd.appendingPathComponent("x.bin"))
        _ = fixture.world.service.importPaths([odd.path])
        let unknown = try #require(try fixture.world.entries().first { $0.title == "Неизвестное" })
        #expect(unknown.kind != .application && Text.kindNotPlayable(unknown.kind, title: unknown.title) == nil, "\(unknown.kind)")
        _ = try fixture.world.service.createPlaylist("Странное", keys: [unknown.id, "100"])
        #expect(try fixture.world.service.resolvePlaylist("Странное").items.map(\.key) == [unknown.id, "100"])
    }
}
