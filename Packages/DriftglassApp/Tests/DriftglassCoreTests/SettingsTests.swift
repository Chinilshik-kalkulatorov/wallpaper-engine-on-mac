import Foundation
import Testing
@testable import DriftglassCore

// Per-wallpaper settings, the app side of the increment 3 contract (capabilities, failure codes,
// the restart rule, the scene block), all against the fake agent and the fake launchd.

@Suite struct PropertyDescriptionTests {
    func slider(min: Double? = 0, max: Double? = 10, step: Double? = nil, fraction: Bool? = true) -> PropertyDescription {
        PropertyDescription(name: "s", type: "slider", label: "S", settable: true, value: .number(2), min: min, max: max, step: step, fraction: fraction)
    }

    @Test func everyKindGetsTheControlThatFitsIt() {
        #expect(slider().control == .slider(min: 0, max: 10, whole: false))
        #expect(slider(fraction: false).control == .slider(min: 0, max: 10, whole: true))
        // A slider without a usable range is typed as a number.
        #expect(slider(min: nil, max: nil).control == .number(whole: false))
        #expect(slider(min: 5, max: 5, fraction: false).control == .number(whole: true))
        func control(_ type: String, settable: Bool = true, options: [PropertyDescription.Option] = []) -> PropertyDescription.Control {
            PropertyDescription(name: "p", type: type, label: "P", settable: settable, options: options).control
        }
        #expect(control("bool") == .toggle)
        #expect(control("color") == .colour)
        #expect(control("textinput") == .text)
        #expect(control("combo", options: [.init(label: "A", value: .string("a"))]) == .choice)
        // Kinds that cannot be edited yet are shown as such, never as a control that does nothing.
        #expect(control("combo") == .notEditable)
        for type in ["file", "directory", "scenetexture", "usershortcut", "hologram"] {
            #expect(control(type, settable: false) == .notEditable)
        }
        #expect(control("bool", settable: false) == .notEditable)
        #expect(control("text", settable: false) == .heading && control("group", settable: false) == .heading)
    }

    @Test func aValueIsBroughtToWhatTheItemTakes() {
        // Range, whole numbers, step.
        #expect(slider().accepted(.number(12)) == .number(10))
        #expect(slider().accepted(.number(-1)) == .number(0))
        #expect(slider().accepted(.number(2.5)) == .number(2.5))
        #expect(slider(fraction: false).accepted(.number(2.6)) == .number(3))
        #expect(slider(min: 0.5, max: 3.5, fraction: false).accepted(.number(3.4)) == .number(3))
        #expect(slider(min: 0.5, max: 3.5, fraction: false).accepted(.number(0.1)) == .number(1))
        #expect(slider(step: 0.25).accepted(.number(2.6)) == .number(2.5))
        #expect(slider(min: 0.1, max: 1, step: 0.1).accepted(.number(0.31)) == .number(0.3))
        #expect(slider().accepted(.number(.nan)) == nil)
        #expect(slider().accepted(.string("3")) == nil)
        // Values from a file are not moved: outside the range or off the whole numbers is refused.
        #expect(slider().acceptedExactly(.number(12)) == nil)
        #expect(slider(fraction: false).acceptedExactly(.number(2.5)) == nil)
        #expect(slider(fraction: false).acceptedExactly(.number(3)) == .number(3))

        let colour = PropertyDescription(name: "c", type: "color", label: "C", settable: true)
        #expect(colour.accepted(.string("1  0.50 0")) == .string("1 0.5 0"))
        #expect(colour.accepted(.string("1 2 0")) == nil && colour.accepted(.string("red")) == nil && colour.accepted(.number(1)) == nil)

        let choice = PropertyDescription(name: "q", type: "combo", label: "Q", settable: true,
                                         options: [.init(label: "Low", value: .number(1)), .init(label: "Text", value: .string("t"))])
        #expect(choice.accepted(.number(1)) == .number(1))
        // The agent compares the text of the value too: "1" picks the numeric option 1.
        #expect(choice.accepted(.string("1")) == .number(1))
        #expect(choice.accepted(.string("t")) == .string("t"))
        #expect(choice.accepted(.string("other")) == nil)

        let toggle = PropertyDescription(name: "b", type: "bool", label: "B", settable: true)
        #expect(toggle.accepted(.bool(false)) == .bool(false) && toggle.accepted(.number(1)) == nil)
        let text = PropertyDescription(name: "t", type: "textinput", label: "T", settable: true)
        #expect(text.accepted(.string("")) == .string("") && text.accepted(.bool(true)) == nil)
        let file = PropertyDescription(name: "f", type: "file", label: "F", settable: false)
        #expect(file.accepted(.string("a.png")) == nil)
    }

    @Test func numbersAndLabelsAreWrittenPlainly() {
        #expect(PropertyDescription.numberText(4) == "4" && PropertyDescription.numberText(2.5) == "2.5")
        #expect(PropertyDescription.numberText(0.1 + 0.2) == "0.3")
        #expect(PropertyValue.bool(true).plainText == "true" && PropertyValue.string("x y").plainText == "x y")
        #expect(DisplayText.plainLabel("<b>Display</b>") == "Display")
        #expect(DisplayText.plainLabel("Line<br/>two &amp; three") == "Line two & three")
        #expect(DisplayText.plainLabel("a < b") == "a < b")
        // The shape decides when the panel is built again: values do not change it, ranges and options do.
        var one = slider()
        let shape = one.shape
        one.value = .number(9)
        one.source = "override"
        #expect(one.shape == shape)
        one.max = 20
        #expect(one.shape != shape)
    }
}

@Suite struct WallpaperDeclarationTests {
    @Test func theDeclarationHasTheShapeOfTheAgentsList() throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        let world = LibraryWorld(sandbox: sandbox)
        let folder = try world.webItem("sources/400")
        let declaration = try WallpaperDeclaration.read(folder: folder, libraryItems: nil)
        #expect(declaration.kind == .web && !declaration.isPreset)
        #expect(declaration.properties.map(\.name) == ["schemecolor", "speed", "count", "trails", "shape", "quality", "caption", "details", "backdrop", "strange"])
        func property(_ name: String) throws -> PropertyDescription { try #require(declaration.properties.first { $0.name == name }) }
        // A `ui_` token is resolved through the item's own localization.
        #expect(try property("schemecolor") == PropertyDescription(name: "schemecolor", type: "color", label: "Scheme colour", settable: true,
                                                                   value: .string("0.05 0.08 0.16"), defaultValue: .string("0.05 0.08 0.16")))
        let speed = try property("speed")
        #expect(speed.control == .slider(min: 0, max: 10, whole: false) && speed.value == .number(2) && speed.fraction == true)
        // A slider without the flag and without a fraction anywhere is one of whole numbers.
        #expect(try property("count").control == .slider(min: 1, max: 400, whole: true))
        #expect(try property("trails").control == .toggle)
        #expect(try property("shape").options == [.init(label: "Circle", value: .string("circle")), .init(label: "Square", value: .string("square"))])
        #expect(try property("quality").value == .number(2) && property("quality").options.map(\.value) == [.number(1), .number(2), .number(3)])
        #expect(try property("caption").control == .text)
        // A property without a type is a group heading; its HTML is taken out.
        #expect(try property("details").type == "group" && property("details").label == "Display" && property("details").control == .heading)
        #expect(try property("backdrop").control == .notEditable && property("backdrop").settable == false)
        #expect(try property("strange").type == "hologram" && property("strange").control == .notEditable)

        // Saved values in force; one that no longer fits is left out and named.
        let fitted = declaration.applying(["speed": .number(4.5), "count": .number(2.5), "gone": .bool(true), "shape": .string("square")])
        #expect(fitted.accepted == ["speed": .number(4.5), "shape": .string("square")])
        #expect(fitted.dropped == ["count", "gone"])
        #expect(fitted.properties.first { $0.name == "speed" }?.value == .number(4.5))
        #expect(fitted.properties.first { $0.name == "speed" }?.source == "override")
        #expect(fitted.properties.first { $0.name == "count" }?.value == .number(60))
    }

    @Test func aPresetShowsTheItemItIsBuiltOnWithItsValues() throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        let world = LibraryWorld(sandbox: sandbox)
        try world.webItem("items/400")
        let preset = try sandbox.item("items/500", json: #"{"dependency":"400","title":"Пресет","preset":{"speed":7,"count":2.5,"shape":{"value":"square"},"nothere":1}}"#)
        let declaration = try WallpaperDeclaration.read(folder: preset, libraryItems: nil)
        #expect(declaration.isPreset && declaration.kind == .web)
        let speed = try #require(declaration.properties.first { $0.name == "speed" })
        #expect(speed.value == .number(7) && speed.defaultValue == .number(2) && speed.source == "preset")
        #expect(declaration.properties.first { $0.name == "shape" }?.value == .string("square"))
        // A preset value the item does not take is skipped and said.
        #expect(declaration.properties.first { $0.name == "count" }?.value == .number(60))
        #expect(declaration.skippedPresetValues == ["count", "nothere"])
        // Said in the string table's words, not as an English sentence among WEKit's notes.
        #expect(!declaration.issues.contains { $0.contains("preset value") })

        // The base item is also looked for in the library's items folder; without it the reason is said.
        let lonely = try sandbox.item("elsewhere/501", json: #"{"dependency":"400","preset":{"speed":1}}"#)
        #expect(throws: WallpaperDeclaration.ReadError.self) { try WallpaperDeclaration.read(folder: lonely, libraryItems: nil) }
        let found = try WallpaperDeclaration.read(folder: lonely, libraryItems: sandbox.root.appendingPathComponent("items"))
        #expect(found.properties.first { $0.name == "speed" }?.value == .number(1))
        #expect(throws: WallpaperDeclaration.ReadError.self) { try WallpaperDeclaration.read(folder: sandbox.root.appendingPathComponent("nothing"), libraryItems: nil) }
    }
}

@Suite struct AgentContractParsingTests {
    static let status = #"""
    {"ok":true,"state":{"version":2,"pid":7,"capabilities":["video","web","scene","set-properties","mute","error-codes","restart-safe"],
     "restoreSkipped":"the agent ended abnormally 2 times in a row",
     "displays":[{"id":1,"name":"D","playing":true,"pauseReasons":[],
       "wallpaper":{"source":"/lib/items/400","kind":"web","title":"T","muted":true,"allowNetwork":false,"issues":["preset: skipped"],
         "properties":[
           {"name":"speed","type":"slider","label":"Speed","settable":true,"value":4,"defaultValue":2,"source":"override","min":0,"max":10,"fraction":true},
           {"name":"shape","type":"combo","label":"<b>Shape</b>","settable":true,"value":"square","defaultValue":"circle","source":"default",
            "options":[{"label":"Circle","value":"circle"},{"label":"Square","value":"square"}]},
           {"name":"backdrop","type":"file","label":"Backdrop","settable":false,"source":"default"},
           {"type":"bool","label":"nameless"}],
         "renderer":{"kind":"web","health":"ok","notes":["the page was loaded again"],
           "web":{"network":{"allowed":false,"blockedRequests":18,"blockedHosts":[{"host":"example.org","count":12},{"host":"127.0.0.1","count":6}],
                  "refusedNavigations":4,"refusedHosts":[{"host":"example.org","count":4}],"strayConnections":1,"strayHosts":[{"host":"turn.example","count":1}]}}}}},
      {"id":2,"name":"E","playing":true,"pauseReasons":[],
       "wallpaper":{"source":"/lib/items/9","kind":"scene","title":"S","muted":true,
         "renderer":{"kind":"scene","health":"ok","notes":[],
           "scene":{"engine":"mirage","engineVersion":"a0c3335+driftglass.2","hostPid":4711,"frames":371,"fps":30.01,"gpuMs":0.57,
                    "footprintBytes":165281464,"issues":["model [12]: not found"],"unresolved":["materials/x.json"],"host":"running"}}}}]}}
    """#

    @Test func theStatusOfAnIncrement3AgentIsRead() throws {
        let reply = try AgentReply.parse(line: Self.status.replacingOccurrences(of: "\n", with: " "))
        let state = try #require(reply.state)
        #expect(state.can("restart-safe") && state.can("mute") && state.canSetProperties)
        #expect(state.restoreSkipped == "the agent ended abnormally 2 times in a row")
        let web = try #require(state.displays.first?.wallpaper)
        // An entry without a name is left out; labels lose their HTML.
        #expect(web.properties.map(\.name) == ["speed", "shape", "backdrop"])
        #expect(web.properties[0] == PropertyDescription(name: "speed", type: "slider", label: "Speed", settable: true, value: .number(4),
                                                         defaultValue: .number(2), source: "override", min: 0, max: 10, fraction: true))
        #expect(web.properties[1].label == "Shape" && web.properties[1].options.count == 2 && web.properties[1].control == .choice)
        #expect(web.properties[2].control == .notEditable)
        #expect(web.propertyOverrides == ["speed": .number(4)])
        #expect(web.issues == ["preset: skipped"] && web.notes == ["the page was loaded again"])
        let network = try #require(web.network)
        #expect(!network.allowed && network.attempts == 23)
        // The hosts of all three counters, added up, the most asked-for first.
        #expect(network.triedHosts == [.init(host: "example.org", count: 16), .init(host: "127.0.0.1", count: 6), .init(host: "turn.example", count: 1)])
        #expect(web.scene == nil)

        let scene = try #require(state.displays.last?.wallpaper?.scene)
        #expect(scene == SceneInfo(engine: "mirage", engineVersion: "a0c3335+driftglass.2", hostPid: 4711, frames: 371, fps: 30.01, gpuMs: 0.57,
                                   footprintBytes: 165_281_464, issues: ["model [12]: not found"], unresolved: ["materials/x.json"], host: "running"))
        #expect(state.displays.last?.wallpaper?.network == nil && state.displays.last?.wallpaper?.properties.isEmpty == true)
    }

    @Test func anAgentThatSaysLessIsReadAsWell() throws {
        // 0.2: no capabilities, version 2: `set-properties` exists, `mute` does not.
        let old = try AgentReply.parse(line: #"{"ok":true,"state":{"version":2,"displays":[{"id":1,"wallpaper":{"kind":"video","title":"V"}}]}}"#)
        #expect(old.state?.capabilities == nil && old.state?.canSetProperties == true && old.state?.can("mute") == false)
        #expect(old.state?.displays.first?.wallpaper?.properties.isEmpty == true && old.state?.restoreSkipped == nil)
        // Version 1 has neither.
        let older = try AgentReply.parse(line: #"{"ok":true,"state":{"version":1,"displays":[]}}"#)
        #expect(older.state?.canSetProperties == false)
        // An agent that lists what it does and leaves `set-properties` out must not be sent it.
        let partial = try AgentReply.parse(line: #"{"ok":true,"state":{"version":2,"capabilities":["video"],"displays":[]}}"#)
        #expect(partial.state?.canSetProperties == false)
        // Broken blocks are ignored, not fatal.
        let broken = try AgentReply.parse(line: #"{"ok":true,"state":{"displays":[{"id":1,"wallpaper":{"kind":"scene","title":"S","properties":"x","renderer":{"scene":{"frames":1},"web":{"network":[]}}}}]}}"#)
        #expect(broken.state?.displays.first?.wallpaper?.scene == nil && broken.state?.displays.first?.wallpaper?.network == nil)
    }

    @Test func theRequestsOfTheSettingsPanel() throws {
        #expect(try AgentRequest.setProperties(["speed": .number(4), "trails": .bool(false), "dotcolor": .string("1 0.4 0.1")], display: 1).line
            == #"{"display":1,"properties":{"dotcolor":"1 0.4 0.1","speed":4,"trails":false},"request":"set-properties"}"#)
        #expect(try AgentRequest.setProperties(["a": .string("x")], display: nil).line == #"{"properties":{"a":"x"},"request":"set-properties"}"#)
        // Without saved values the `set` is the plain one of before, byte for byte.
        #expect(try AgentRequest.set(path: "/a", display: 2, muted: true, properties: [:], allowNetwork: false) == AgentRequest.set(path: "/a", display: 2, muted: true))
        #expect(try AgentRequest.set(path: "/a", display: nil, muted: false, properties: ["speed": .number(2.5)], allowNetwork: true).line
            == #"{"allowNetwork":true,"muted":false,"path":"/a","properties":{"speed":2.5},"request":"set"}"#)
        #expect(throws: AgentRequest.EncodingError.self) { try AgentRequest.setProperties(["bad": .number(.infinity)], display: nil) }
    }
}

@Suite struct AgentRefusalWordingTests {
    /// The codes of the contract (docs/02-architecture.md) and the one the agent added to them.
    static let codes = ["bad-request", "not-found", "unsupported-kind", "unsupported-media", "assets-missing", "scene-host-missing",
                        "scene-load-failed", "renderer-failed", "invalid-property", "no-wallpaper", "no-display", "cancelled", "busy",
                        "internal", "invalid-item"]

    @Test func everyListedCodeIsAnsweredInRussianWithTheAgentsTextAsDetail() {
        var meanings = Set<String>()
        for code in Self.codes {
            let meaning = Text.agentCodeMeaning(code)
            #expect(meaning != nil, "no meaning for \(code)")
            guard let meaning else { continue }
            meanings.insert(meaning)
            #expect(meaning.unicodeScalars.contains { (0x0400...0x04FF).contains($0.value) }, "the meaning of \(code) is not Russian")
            #expect(Text.agentRefusal(code: code, words: "the agent's own words") == meaning + " Подробности: the agent's own words")
            // A refusal without text is the meaning alone.
            #expect(Text.agentRefusal(code: code, words: nil) == meaning)
        }
        #expect(meanings.count == Self.codes.count)
    }

    @Test func anUnknownCodeShowsTheAgentsTextAlone() {
        #expect(Text.agentRefusal(code: "brand-new-code", words: "something\nnew happened") == Text.agentSaid("something new happened"))
        #expect(Text.agentRefusal(code: nil, words: "plain words") == "Отказ: plain words")
        #expect(Text.agentRefusal(code: nil, words: nil) == Text.agentSaid(Text.agentGaveNoReason))
        #expect(Text.agentCodeMeaning("brand-new-code") == nil)
        // What the application adds follows as a sentence of its own, whatever the agent's words end with.
        #expect(Text.agentRefusal(code: nil, words: "no full stop", appending: "Кроме того.") == "Отказ: no full stop. Кроме того.")
        #expect(Text.agentRefusal(code: nil, words: "a full stop.", appending: "Кроме того.") == "Отказ: a full stop. Кроме того.")
        #expect(Text.agentRefusal(code: "not-found", words: "gone (really)", appending: "Кроме того.")
            == "Файлы этих обоев не найдены. Подробности: gone (really). Кроме того.")
        #expect(Text.agentRefusal(code: "busy", words: nil, appending: nil) == "Обои завершают работу, запросы не принимаются.")
    }
}

@Suite struct SceneLineTests {
    @Test func theSceneBlockIsPutIntoWords() {
        let clean = SceneInfo(engine: "mirage", engineVersion: "a0c3335", hostPid: 4711, frames: 371, fps: 30.01, gpuMs: 0.5,
                              footprintBytes: 165 << 20, host: "running")
        #expect(Text.sceneLine(clean) == "сцена: движок mirage a0c3335 · 30 кадр/с · память 165 МБ · замечаний нет")
        var troubled = clean
        troubled.issues = ["model [12]: not found", "shader [3]: does not compile"]
        troubled.unresolved = ["materials/x.json"]
        #expect(Text.sceneLine(troubled) == "сцена: движок mirage a0c3335 · 30 кадр/с · память 165 МБ · замечаний: 2 · не найдено файлов: 1")
        let tip = Text.sceneTip(troubled)
        #expect(tip.contains("• model [12]: not found") && tip.contains("• materials/x.json") && tip.contains("процесс движка: 4711, кадров показано: 371"))
        // A host that was ended while nobody sees the wallpaper is not a failure and is said as it is.
        let ended = SceneInfo(engine: "mirage", engineVersion: "", host: "ended")
        #expect(Text.sceneLine(ended) == "сцена: движок mirage · процесс движка остановлен, пока обои не видны · замечаний нет")

        var wallpaper = WallpaperInfo(source: "/x", kind: "scene", title: "S", muted: true)
        var display = DisplayInfo(id: 1, name: "D", pointWidth: nil, pointHeight: nil, playing: true, pauseReasons: [], wallpaper: wallpaper, error: nil)
        // An agent that reports no scene block: no line, nothing made up.
        #expect(DisplayPresentation.sceneLine(display) == nil && DisplayPresentation.sceneTip(display) == nil)
        wallpaper.scene = troubled
        display.wallpaper = wallpaper
        #expect(DisplayPresentation.sceneLine(display) == Text.sceneLine(troubled))
        #expect(DisplayPresentation.sceneTip(display) == tip)
    }

    @Test func theNetworkLineSaysWhatTheWallpaperTriedToReach() {
        #expect(Text.networkLine(nil, showing: false) == Text.networkHostsUnknown)
        #expect(Text.networkLine(WebNetworkInfo(allowed: false), showing: false) == Text.networkHostsUnknown)
        #expect(Text.networkLine(WebNetworkInfo(allowed: false), showing: true) == Text.networkNoAttempts)
        #expect(Text.networkLine(WebNetworkInfo(allowed: true, blockedRequests: 3), showing: true) == Text.networkAllowedNote)
        let info = WebNetworkInfo(allowed: false, blockedRequests: 18, blockedHosts: [.init(host: "127.0.0.1", count: 18)],
                                  refusedNavigations: 4, refusedHosts: [.init(host: "127.0.0.1", count: 4)])
        #expect(Text.networkLine(info, showing: true) == "Обои пытались обратиться (остановлено попыток: 22): 127.0.0.1 (22).")
        // Requests the agent counted without a host.
        #expect(Text.networkLine(WebNetworkInfo(allowed: false, blockedRequests: 2), showing: true) == "Остановлено попыток выйти в сеть: 2.")
    }
}

@Suite struct RestartRuleTests {
    @Test func theRuleIsInTheDescriptionOnlyWhenAsked() throws {
        let plain = AgentJobDescription(label: "l", program: "/a", arguments: [], logPath: "/log")
        #expect(plain.propertyList["KeepAlive"] == nil)
        var ruled = plain
        ruled.restartOnFailure = true
        let keep = try #require(ruled.propertyList["KeepAlive"] as? [String: Bool])
        // Start again unless the agent exited with status 0.
        #expect(keep == ["SuccessfulExit": false])
        let read = try #require(try PropertyListSerialization.propertyList(from: ruled.data(), format: nil) as? [String: Any])
        #expect((read["KeepAlive"] as? [String: Any])?["SuccessfulExit"] as? Bool == false && read["RunAtLoad"] as? Bool == true)
    }

    @Test func launchdSaysWhetherALoadedJobHasTheRule() {
        // The layout of macOS 26.5.2 for a job with KeepAlive { SuccessfulExit = false }.
        let output = "gui/502/x = {\n\tpath = /p.plist\n\tstate = running\n\targuments = {\n\t\t/a\n\t}\n\tpid = 5\n\tlast exit code = (never exited)\n\n\tsemaphores = {\n\t\tsuccessful exit => 0\n\t}\n\n\tresource coalition = {\n\t\tID = 1\n\t}\n}"
        let job = LoadedJob.parse(printOutput: output)
        #expect(job.restartsOnFailure && job.pid == 5 && job.arguments == ["/a"])
        #expect(!LoadedJob.parse(printOutput: output.replacingOccurrences(of: "\tsemaphores = {\n\t\tsuccessful exit => 0\n\t}\n", with: "")).restartsOnFailure)
        // Another semaphore is not the rule.
        #expect(!LoadedJob.parse(printOutput: output.replacingOccurrences(of: "successful exit => 0", with: "network => 1")).restartsOnFailure)
    }

    @Test func theJobGetsTheRuleOnlyAfterTheAgentSaidItIsRestartSafe() throws {
        let fixture = try JobFixture()
        defer { fixture.sandbox.remove() }
        func written() throws -> [String: Any] {
            try #require(try PropertyListSerialization.propertyList(from: Data(contentsOf: fixture.manager.descriptionFile), format: nil) as? [String: Any])
        }
        // Nothing is known about this agent yet: no rule.
        #expect(try fixture.manager.ensureRunning() == .loaded)
        #expect(try written()["KeepAlive"] == nil && fixture.manager.loaded()?.restartsOnFailure == false)
        #expect(!fixture.manager.recordedRestartSafe())

        // The agent answers and lists `restart-safe`: the job is loaded again with the rule.
        #expect(try fixture.manager.reconcileRestartRule(agentRestartSafe: true))
        #expect(fixture.verbs == ["bootstrap", "bootout", "bootstrap"])
        #expect(try written()["KeepAlive"] != nil && fixture.manager.loaded()?.restartsOnFailure == true)
        #expect(fixture.manager.recordedRestartSafe())
        // Said again: nothing to do.
        #expect(try !fixture.manager.reconcileRestartRule(agentRestartSafe: true))
        #expect(fixture.verbs.count == 3)
        // The next load has the rule from the start.
        #expect(try fixture.manager.stop())
        #expect(try fixture.manager.ensureRunning() == .loaded)
        #expect(fixture.manager.loaded()?.restartsOnFailure == true)

        // The agent executable is replaced (another size): what the old one said no longer counts.
        #expect(try fixture.manager.stop())
        try Data("#!/bin/sh\n# another build\n".utf8).write(to: fixture.agent)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fixture.agent.path)
        #expect(!fixture.manager.recordedRestartSafe())
        #expect(try fixture.manager.ensureRunning() == .loaded)
        #expect(try written()["KeepAlive"] == nil && fixture.manager.loaded()?.restartsOnFailure == false)

        // An agent that does not list the capability takes the rule away from a job that has it.
        #expect(try fixture.manager.reconcileRestartRule(agentRestartSafe: true))
        #expect(try fixture.manager.reconcileRestartRule(agentRestartSafe: false))
        #expect(try written()["KeepAlive"] == nil && fixture.manager.loaded()?.restartsOnFailure == false && !fixture.manager.recordedRestartSafe())
    }

    @Test func aRuledJobWhoseAgentIsGoneAndUnknownIsLoadedAgainWithoutTheRule() throws {
        let fixture = try JobFixture()
        defer { fixture.sandbox.remove() }
        #expect(try fixture.manager.ensureRunning() == .loaded)
        #expect(try fixture.manager.reconcileRestartRule(agentRestartSafe: true))
        // Another agent takes the place of the one that said so, and its process is gone.
        try Data("#!/bin/sh\n# replaced\n".utf8).write(to: fixture.agent)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fixture.agent.path)
        let job = try #require(fixture.launchd.job(fixture.manager.target))
        fixture.launchd.load(target: fixture.manager.target, path: job.path, arguments: job.arguments, running: false, restarts: true)
        #expect(fixture.manager.loaded()?.restartsOnFailure == true && fixture.manager.loaded()?.isRunning == false)
        #expect(try fixture.manager.ensureRunning() == .restarted)
        #expect(fixture.manager.loaded()?.restartsOnFailure == false && fixture.manager.loaded()?.isRunning == true)
        #expect(!fixture.verbs.contains("kickstart"))
    }

    @Test func theStartAtLoginCopyCarriesTheSameRule() throws {
        let fixture = try JobFixture()
        defer { fixture.sandbox.remove() }
        try fixture.manager.setLoginItem(true)
        #expect(try fixture.manager.ensureRunning() == .loaded)
        #expect(try fixture.manager.reconcileRestartRule(agentRestartSafe: true))
        let copy = try #require(try PropertyListSerialization.propertyList(from: Data(contentsOf: fixture.manager.loginFile), format: nil) as? [String: Any])
        #expect(copy["KeepAlive"] != nil)
        #expect(try Data(contentsOf: fixture.manager.loginFile) == Data(contentsOf: fixture.manager.descriptionFile))
    }
}

@Suite @MainActor struct SettingsModelTests {
    /// The library with a web wallpaper (key 400) that declares a property of every kind; the fake
    /// agent knows the same declaration, lists it in its status and refuses what it does not take.
    func fixture(capabilities: [String]? = ["video", "web", "scene", "set-properties", "mute", "error-codes", "restart-safe"]) async throws -> ModelFixture {
        let fixture = try ModelFixture()
        let page = try fixture.world.webItem("sources/400")
        _ = fixture.world.service.importPaths([page.path])
        fixture.agent.capabilities = capabilities
        fixture.agent.version = 2
        fixture.agent.kinds["400"] = "web"
        fixture.agent.declared["400"] = try WallpaperDeclaration.read(folder: page, libraryItems: nil).properties
        fixture.agent.networks["400"] = WebNetworkInfo(allowed: false, blockedRequests: 3, blockedHosts: [.init(host: "127.0.0.1", count: 3)])
        await fixture.model.start(startAgent: false)
        return fixture
    }

    func sent(_ line: String?) throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: Data((line ?? "").utf8)) as? [String: Any])
    }

    @Test func thePanelShowsWhatTheItemDeclaresWhileItIsNotOnADisplay() async throws {
        let fixture = try await fixture()
        defer { fixture.sandbox.remove() }
        #expect(fixture.model.settingsView == nil)
        await fixture.model.execute(.showSettings(itemID: "400"))
        let view = try #require(fixture.model.settingsView)
        #expect(view.itemID == "400" && view.title == "Страница" && view.kind == .web && view.isPresent)
        #expect(!view.fromAgent && view.showingOn.isEmpty && !view.isShowing)
        // Increment 6: «Цветовая схема» (`schemecolor`) heads «Свойства» and is not among the others.
        #expect(view.properties.count == 9 && view.properties.first { $0.name == "speed" }?.value == .number(2))
        #expect(view.schemeColour?.name == "schemecolor" && view.schemeColour?.label == Text.schemeColourLabel)
        // Off by default, silent by default, nothing saved.
        #expect(view.offersNetwork && !view.networkAllowed && view.network == nil && !view.soundOn && !view.hasSavedProperties)

        // A video has no properties and no network switch; that is said, not hidden.
        await fixture.model.execute(.showSettings(itemID: "100"))
        let video = try #require(fixture.model.settingsView)
        #expect(video.properties.isEmpty && !video.offersNetwork && video.note == Text.propertiesNone)
        // A wallpaper that is not downloaded has nothing to read yet.
        try fixture.world.want("777", title: "Желаемое")
        await fixture.model.reloadLibrary(report: false)
        await fixture.model.execute(.showSettings(itemID: "777"))
        #expect(fixture.model.settingsView?.isPresent == false && fixture.model.settingsView?.note == Text.settingsNotDownloaded)
        await fixture.model.execute(.showSettings(itemID: nil))
        #expect(fixture.model.settingsView == nil)
    }

    @Test func aChangeIsSavedAndComesBackWhenTheWallpaperIsApplied() async throws {
        let fixture = try await fixture()
        defer { fixture.sandbox.remove() }
        await fixture.model.execute(.showSettings(itemID: "400"))
        // Not on a display: saved, nothing sent.
        await fixture.model.execute(.setProperty(itemID: "400", name: "speed", value: .number(4.5)))
        #expect(fixture.agent.actions.isEmpty)
        #expect(fixture.model.message == AppModel.Message(text: "«Speed»: 4.5. Сохранено; применится, когда обои будут показаны.", isError: false, serial: 1))
        await fixture.model.execute(.setProperty(itemID: "400", name: "shape", value: .string("square")))
        #expect(fixture.model.message?.text == "«Shape»: Square. Сохранено; применится, когда обои будут показаны.")
        await fixture.model.execute(.setProperty(itemID: "400", name: "trails", value: .bool(false)))
        #expect(fixture.model.message?.text.hasPrefix("«Trails»: нет.") == true)
        #expect(try fixture.world.service.savedSettings(key: "400").properties == ["speed": .number(4.5), "shape": .string("square"), "trails": .bool(false)])
        let view = try #require(fixture.model.settingsView)
        #expect(view.hasSavedProperties && view.properties.first { $0.name == "speed" }?.value == .number(4.5))
        #expect(view.properties.first { $0.name == "speed" }?.source == "override")

        // Applied: the saved values travel with `set`.
        await fixture.model.execute(.apply(itemID: "400", display: nil))
        let set = try sent(fixture.agent.actions.last)
        #expect(set["request"] as? String == "set" && set["path"] as? String == fixture.folder("400") && set["muted"] as? Bool == true)
        #expect(set["allowNetwork"] == nil)
        let values = try #require(set["properties"] as? [String: Any])
        #expect(values["speed"] as? Double == 4.5 && values["shape"] as? String == "square" && values["trails"] as? Bool == false && values.count == 3)
        // Now the list is the agent's own, with the values in force.
        let shown = try #require(fixture.model.settingsView)
        #expect(shown.fromAgent && shown.showingOn == [1] && shown.properties.first { $0.name == "speed" }?.value == .number(4.5))
        #expect(shown.network?.triedHosts == [.init(host: "127.0.0.1", count: 3)])
    }

    @Test func aChangeAppliesAtOnceToTheDisplayThatShowsTheWallpaper() async throws {
        let fixture = try await fixture()
        defer { fixture.sandbox.remove() }
        await fixture.model.execute(.apply(itemID: "400", display: nil))
        await fixture.model.execute(.showSettings(itemID: "400"))
        let before = fixture.agent.actions.count
        await fixture.model.execute(.setProperty(itemID: "400", name: "count", value: .number(120.4)))
        // One `set-properties` for the display that shows it, with the value brought to a whole number.
        #expect(fixture.agent.actions.count == before + 1)
        #expect(fixture.agent.actions.last == #"{"display":1,"properties":{"count":120},"request":"set-properties"}"#)
        #expect(fixture.model.message == AppModel.Message(text: "«Dots»: 120. Применено (дисплеев: 1) и сохранено.", isError: false, serial: fixture.model.message?.serial ?? 0))
        #expect(fixture.model.displays.first?.wallpaper?.propertyOverrides == ["count": .number(120)])
        #expect(fixture.model.settingsView?.properties.first { $0.name == "count" }?.value == .number(120))
        #expect(try fixture.world.service.savedSettings(key: "400").properties == ["count": .number(120)])
        // A colour is written as plain decimals.
        await fixture.model.execute(.setProperty(itemID: "400", name: "schemecolor", value: .string("1 0.50 0")))
        #expect(try sent(fixture.agent.actions.last)["properties"] as? [String: String] == ["schemecolor": "1 0.5 0"])

        // Another wallpaper on the display: the change of this one is saved and not sent anywhere.
        await fixture.model.execute(.apply(itemID: "100", display: nil))
        let count = fixture.agent.actions.count
        await fixture.model.execute(.setProperty(itemID: "400", name: "caption", value: .string("привет")))
        #expect(fixture.agent.actions.count == count)
        #expect(try fixture.world.service.savedSettings(key: "400").properties["caption"] == .string("привет"))
    }

    @Test func aValueTheWallpaperDoesNotTakeChangesNothing() async throws {
        let fixture = try await fixture()
        defer { fixture.sandbox.remove() }
        await fixture.model.execute(.apply(itemID: "400", display: nil))
        let before = fixture.agent.actions.count
        // Refused before anything is sent: no such option, a kind that cannot be set, an unknown name.
        await fixture.model.execute(.setProperty(itemID: "400", name: "shape", value: .string("hexagon")))
        #expect(fixture.model.message == AppModel.Message(text: Text.propertyValueRefused("Shape"), isError: true, serial: fixture.model.message?.serial ?? 0))
        await fixture.model.execute(.setProperty(itemID: "400", name: "backdrop", value: .string("a.png")))
        #expect(fixture.model.message?.text == Text.propertyUnknown("backdrop"))
        await fixture.model.execute(.setProperty(itemID: "400", name: "nothing", value: .bool(true)))
        #expect(fixture.model.message?.text == Text.propertyUnknown("nothing") && fixture.model.message?.isError == true)
        #expect(fixture.agent.actions.count == before)
        #expect(try fixture.world.service.savedSettings(key: "400").properties.isEmpty)

        // Refused by the agent although the application let it through: the code is answered in
        // Russian, the agent's words are the detail, and nothing is saved.
        fixture.agent.refusedValues = ["caption"]
        await fixture.model.execute(.setProperty(itemID: "400", name: "caption", value: .string("x")))
        #expect(fixture.model.message?.text == "Обои не принимают такое значение свойства. Подробности: property \"caption\" does not take x")
        #expect(fixture.model.message?.isError == true)
        #expect(try fixture.world.service.savedSettings(key: "400").properties.isEmpty)
        #expect(fixture.model.displays.first?.wallpaper?.propertyOverrides.isEmpty == true)
    }

    @Test func anAgentWithoutSetPropertiesIsGivenTheItemAgain() async throws {
        // It lists what it can do, and `set-properties` is not there: the request must not be used.
        let fixture = try await fixture(capabilities: ["video", "web"])
        defer { fixture.sandbox.remove() }
        await fixture.model.execute(.apply(itemID: "400", display: nil))
        await fixture.model.execute(.setProperty(itemID: "400", name: "speed", value: .number(7)))
        let again = try sent(fixture.agent.actions.last)
        #expect(again["request"] as? String == "set" && again["display"] as? Int == 1 && (again["properties"] as? [String: Any])?["speed"] as? Double == 7)
        #expect(!fixture.agent.actions.contains { $0.contains("set-properties") })
        #expect(fixture.model.message?.text == "«Speed»: 7. Применено (дисплеев: 1) и сохранено. " + Text.propertiesNeededReload)
        #expect(try fixture.world.service.savedSettings(key: "400").properties == ["speed": .number(7)])
    }

    @Test func resetReturnsToTheDeclaredValues() async throws {
        let fixture = try await fixture()
        defer { fixture.sandbox.remove() }
        await fixture.model.execute(.showSettings(itemID: "400"))
        await fixture.model.execute(.resetProperties(itemID: "400"))
        #expect(fixture.model.message?.text == Text.propertiesResetNothing && fixture.agent.actions.isEmpty)

        await fixture.model.execute(.setProperty(itemID: "400", name: "speed", value: .number(9)))
        await fixture.model.execute(.setItemSound(itemID: "400", on: true))
        await fixture.model.execute(.apply(itemID: "400", display: nil))
        #expect(fixture.model.displays.first?.wallpaper?.propertyOverrides == ["speed": .number(9)])
        await fixture.model.execute(.resetProperties(itemID: "400"))
        // Shown again without values; the sound of the wallpaper stays as it is.
        #expect(fixture.agent.actions.last == AgentRequest.set(path: fixture.folder("400"), display: 1, muted: false).line)
        #expect(fixture.model.message?.text == Text.propertiesReset(displays: 1))
        #expect(fixture.model.displays.first?.wallpaper?.propertyOverrides.isEmpty == true)
        #expect(try fixture.world.service.savedSettings(key: "400") == SavedSettings(properties: [:], soundOn: true, networkAllowed: false))
        let view = try #require(fixture.model.settingsView)
        #expect(!view.hasSavedProperties && view.properties.first { $0.name == "speed" }?.value == .number(2))

        // Not on a display: only the saved values go.
        await fixture.model.execute(.stop(display: nil))
        await fixture.model.execute(.setProperty(itemID: "400", name: "speed", value: .number(1)))
        let count = fixture.agent.actions.count
        await fixture.model.execute(.resetProperties(itemID: "400"))
        #expect(fixture.agent.actions.count == count && fixture.model.message?.text == Text.propertiesReset(displays: 0))
        #expect(try fixture.world.service.savedSettings(key: "400").properties.isEmpty)
    }

    @Test func theNetworkSwitchIsOffByDefaultSavedAndCarriedBySet() async throws {
        let fixture = try await fixture()
        defer { fixture.sandbox.remove() }
        await fixture.model.execute(.showSettings(itemID: "400"))
        await fixture.model.execute(.apply(itemID: "400", display: nil))
        #expect(try sent(fixture.agent.actions.last)["allowNetwork"] == nil)
        #expect(fixture.model.settingsView?.networkAllowed == false)
        // What it tried to reach is the agent's count.
        #expect(Text.networkLine(fixture.model.settingsView?.network, showing: true) == "Обои пытались обратиться (остановлено попыток: 3): 127.0.0.1 (3).")
        await fixture.model.execute(.setProperty(itemID: "400", name: "speed", value: .number(3)))

        await fixture.model.execute(.setNetwork(itemID: "400", allowed: true))
        // The page is loaded again with the permission; the property value in force is kept.
        let on = try sent(fixture.agent.actions.last)
        #expect(on["request"] as? String == "set" && on["allowNetwork"] as? Bool == true && on["display"] as? Int == 1)
        #expect((on["properties"] as? [String: Any])?["speed"] as? Double == 3)
        #expect(fixture.model.message?.text == Text.networkChanged(true, displays: 1))
        #expect(fixture.model.settingsView?.networkAllowed == true && fixture.model.settingsView?.network?.allowed == true)
        #expect(try fixture.world.service.savedSettings(key: "400").networkAllowed)
        // It comes back when the wallpaper is applied again.
        await fixture.model.execute(.apply(itemID: "100", display: nil))
        await fixture.model.execute(.apply(itemID: "400", display: nil))
        #expect(try sent(fixture.agent.actions.last)["allowNetwork"] as? Bool == true)
        await fixture.model.execute(.setNetwork(itemID: "400", allowed: false))
        #expect(try sent(fixture.agent.actions.last)["allowNetwork"] == nil)
        #expect(try !fixture.world.service.savedSettings(key: "400").networkAllowed)

        // Only a web wallpaper has the switch: nothing is sent and nothing is saved for a video.
        let count = fixture.agent.actions.count
        await fixture.model.execute(.setNetwork(itemID: "100", allowed: true))
        #expect(fixture.model.message?.text == Text.networkOnlyForWeb && fixture.model.message?.isError == true)
        #expect(fixture.agent.actions.count == count)
        #expect(try !fixture.world.service.savedSettings(key: "100").networkAllowed)
    }

    @Test func soundBelongsToTheWallpaper() async throws {
        let fixture = try await fixture()
        defer { fixture.sandbox.remove() }
        // Not showing: saved only.
        await fixture.model.execute(.setItemSound(itemID: "400", on: true))
        #expect(fixture.agent.actions.isEmpty && fixture.model.message?.text == Text.itemSoundChanged(true, displays: 0))
        await fixture.model.execute(.apply(itemID: "400", display: nil))
        #expect(try sent(fixture.agent.actions.last)["muted"] as? Bool == false)
        // Showing: the `mute` request of an agent that lists it, and saved.
        await fixture.model.execute(.setItemSound(itemID: "400", on: false))
        #expect(fixture.agent.actions.last == AgentRequest.mute(display: 1, muted: true).line)
        #expect(fixture.model.message?.text == Text.itemSoundChanged(false, displays: 1))
        #expect(try fixture.world.service.savedSettings(key: "400").soundOn == false)
        // Already in force: nothing is sent.
        let count = fixture.agent.actions.count
        await fixture.model.execute(.setItemSound(itemID: "400", on: false))
        #expect(fixture.agent.actions.count == count)
        // The switch of the display row saves for the wallpaper that display shows.
        await fixture.model.execute(.showSettings(itemID: "400"))
        await fixture.model.execute(.sound(display: 1, on: true))
        #expect(try fixture.world.service.savedSettings(key: "400").soundOn == true)
        #expect(fixture.model.settingsView?.soundOn == true)
    }

    @Test func aSavedValueThatNoLongerFitsDoesNotKeepTheWallpaperOffTheDisplay() async throws {
        let fixture = try await fixture()
        defer { fixture.sandbox.remove() }
        // Saved by an older version or by hand: one value fits, one is outside the range, one has no property.
        try fixture.world.service.changeSettings(key: "400") { $0.properties = ["speed": .number(4), "count": .number(9000), "gone": .bool(true)] }
        await fixture.model.execute(.apply(itemID: "400", display: nil))
        #expect(try sent(fixture.agent.actions.last)["properties"] as? [String: Double] == ["speed": 4])
        #expect(fixture.model.displays.first?.wallpaper?.source == fixture.folder("400"))
        #expect(fixture.model.message?.text == Text.doneApplied("Страница", Text.allDisplays) + " " + Text.settingsDropped(["count", "gone"]))
        #expect(fixture.model.message?.isError == true)

        // The agent refuses a value the application let through: asked again without the values.
        try fixture.world.service.changeSettings(key: "400") { $0.properties = ["caption": .string("x")] }
        fixture.agent.refusedValues = ["caption"]
        await fixture.model.execute(.apply(itemID: "400", display: nil))
        let lines = fixture.agent.actions.suffix(2).map { $0 }
        #expect(try sent(lines.first)["properties"] != nil && sent(lines.last)["properties"] == nil)
        #expect(fixture.model.displays.first?.wallpaper?.propertyOverrides.isEmpty == true)
        #expect(fixture.model.message?.text.contains("Сохранённые значения свойств не приняты (property \"caption\" does not take x)") == true)
    }

    @Test func theRestartRuleFollowsTheCapability() async throws {
        let safe = try ModelFixture(agentRunning: false)
        defer { safe.sandbox.remove() }
        safe.agent.capabilities = ["video", "restart-safe"]
        await safe.model.start(startAgent: false)
        await safe.model.execute(.startAgent)
        #expect(safe.jobs.calls == ["ensureRunning", "reconcileRestartRule true"])
        #expect(safe.model.message?.text == Text.agentReloadedForRestartRule(true))
        #expect(safe.model.jobStatus?.restartsOnFailure == true && safe.jobs.loaded()?.restartsOnFailure == true)
        #expect(safe.model.agentLine == Text.agentRunning(pid: 4242, megabytes: 20) + " · " + Text.agentRestartRule)
        // Started again: the rule is there already, nothing is loaded again.
        await safe.model.execute(.startAgent)
        #expect(safe.model.message?.text == Text.agentAlreadyRunning)

        // An agent that lists capabilities without `restart-safe`, and one that lists none: no rule.
        for capabilities in [["video", "mute"], nil] as [[String]?] {
            let plain = try ModelFixture(agentRunning: false)
            defer { plain.sandbox.remove() }
            plain.agent.capabilities = capabilities
            await plain.model.start(startAgent: false)
            await plain.model.execute(.startAgent)
            #expect(plain.jobs.calls == ["ensureRunning", "reconcileRestartRule false"])
            #expect(plain.model.jobStatus?.restartsOnFailure == false && plain.model.message?.text == Text.agentStarted)
            #expect(plain.model.agentLine == Text.agentRunning(pid: 4242, megabytes: 20))
        }
    }

    @Test func anAgentThatDidNotRestoreTheWallpaperSaysSoOnce() async throws {
        let fixture = try ModelFixture(agentRunning: false)
        defer { fixture.sandbox.remove() }
        fixture.agent.restoreSkipped = "the agent ended abnormally 2 times in a row within 60 s of starting"
        await fixture.model.start(startAgent: true)
        #expect(fixture.model.message?.isError == true)
        #expect(fixture.model.message?.text == Text.agentRestoreSkipped("the agent ended abnormally 2 times in a row within 60 s of starting"))
        let serial = fixture.model.message?.serial
        await fixture.model.execute(.startAgent)
        #expect(fixture.model.message?.text == Text.agentAlreadyRunning && fixture.model.message?.serial != serial)
    }

    @Test func settingsAreKeptByTheLibraryPerWallpaper() async throws {
        let fixture = try await fixture()
        defer { fixture.sandbox.remove() }
        let service = fixture.world.service
        #expect(try service.savedSettings(key: "400") == SavedSettings())
        try service.changeSettings(key: "400") {
            $0.properties = ["speed": .number(4), "trails": .bool(false), "caption": .string("x")]
            $0.soundOn = true
            $0.networkAllowed = true
        }
        #expect(try service.savedSettings(key: "400") == SavedSettings(properties: ["speed": .number(4), "trails": .bool(false), "caption": .string("x")],
                                                                        soundOn: true, networkAllowed: true))
        // The switch has a column of its own (`muted`); `volume` is the loudness and stays alone.
        #expect(try service.store().settings(key: "400").muted == false && service.store().settings(key: "400").volume == nil)
        try service.changeSettings(key: "400") { $0.soundOn = false }
        #expect(try service.store().settings(key: "400").muted == true && service.store().settings(key: "400").volume == nil)
        #expect(try service.savedSettings(key: "100") == SavedSettings())
        #expect(throws: (any Error).self) { try service.changeSettings(key: "no-such-item") { $0.soundOn = true } }

        // A folder of the library is found again by its key; anything else is no item of the library.
        #expect(try service.key(forFolder: fixture.folder("400")) == "400")
        #expect(try service.key(forFolder: fixture.folder("400") + "/") == "400")
        #expect(try service.key(forFolder: fixture.sandbox.root.appendingPathComponent("sources/400").path) == nil)
        #expect(try service.key(forFolder: fixture.folder("999")) == nil)
        let subject = try #require(try service.settingsSubject(key: "400"))
        #expect(subject.shownKind == .web && subject.declaration?.properties.count == 10 && subject.folderPath == fixture.folder("400"))
        #expect(try service.settingsSubject(key: "no-such-item") == nil)
    }
}
