import Foundation
import SceneHostKit
import SceneHostWMSupport
import Testing

/// The parts of the host that need no engine: project.json and the load report.
@Suite struct SupportUnitTests {

    // MARK: project.json

    private func item(_ projectJSON: String?) throws -> URL {
        let folder = try WMSupport.makeScratch()
        if let projectJSON { try Data(projectJSON.utf8).write(to: folder.appendingPathComponent("project.json")) }
        return folder
    }

    @Test func propertiesComeInDisplayOrderWithTheirRanges() throws {
        let folder = try item("""
            {"type":"Scene","file":"scene.json","title":"t","general":{"properties":{
              "zeta":{"order":2,"text":"<b>Speed</b> ","type":"slider","value":1.5,"min":0,"max":3,"step":0.5},
              "schemecolor":{"order":0,"text":"ui_browse_properties_scheme_color","type":"color","value":"0.1 0.2 0.3"},
              "mode":{"order":1,"type":"combo","value":"2","options":[{"label":"One","value":"1"},{"label":"Two","value":2}]},
              "heading":{"order":3,"text":"A heading","type":"text"},
              "group":{"order":4,"type":"group"},
              "flag":{"text":"","type":"bool","value":true},
              "broken":"not an object"}}}
            """)
        defer { try? FileManager.default.removeItem(at: folder) }
        let project = try ProjectFile.read(item: folder.path)
        #expect(project.type == "Scene" && project.title == "t")
        #expect(project.properties.map(\.name) == ["schemecolor", "mode", "zeta", "flag"], "by order, then the ones without; no headings, no groups")
        let declared = project.declared(overrides: ["zeta": 2, "nosuch": 1])
        #expect(declared[0] == DeclaredProperty(name: "schemecolor", type: "color", label: "Scheme Color", value: "0.1 0.2 0.3"))
        #expect(declared[1] == DeclaredProperty(name: "mode", type: "combo", label: "mode", value: "2",
                                                options: [.init(label: "One", value: "1"), .init(label: "Two", value: "2")]))
        #expect(declared[2] == DeclaredProperty(name: "zeta", type: "slider", label: "Speed", value: 2, minimum: 0, maximum: 3, step: 0.5),
                "the override is the value in effect")
        #expect(declared[3] == DeclaredProperty(name: "flag", type: "bool", label: "flag", value: true))
        #expect(project.propertyNames == ["schemecolor", "mode", "zeta", "flag"])
    }

    @Test func aProjectWithoutPropertiesHasNone() throws {
        for text in [#"{"type":"scene"}"#, #"{"type":"scene","general":{}}"#, #"{"type":"scene","general":{"properties":[]}}"#] {
            let folder = try item(text)
            defer { try? FileManager.default.removeItem(at: folder) }
            #expect(try ProjectFile.read(item: folder.path).properties.isEmpty, "\(text)")
        }
    }

    @Test func whatIsNotASceneIsRefusedWithTheMirageHostsWords() throws {
        func failure(_ text: String?) throws -> String {
            let folder = try item(text)
            defer { try? FileManager.default.removeItem(at: folder) }
            do {
                _ = try ProjectFile.read(item: folder.path)
                return "(read)"
            } catch {
                return "\(error)"
            }
        }
        #expect(try failure(#"{"type":"video","file":"a.mp4"}"#) == "not a scene item (project.json says type \"video\")")
        // A project that names another kind is refused whatever its file is called.
        #expect(try failure(#"{"type":" Web ","file":"scene.json"}"#) == "not a scene item (project.json says type \"web\")")
        #expect(try failure(#"{"type":"application","file":"scene.json"}"#) == "not a scene item (project.json says type \"application\")")
        #expect(try failure(#"{"type":"preset","file":"scene.json"}"#) == "not a scene item (project.json says type \"preset\")")
        // No usable type (increment 5): the item is what its file is. A scene file or a package
        // makes it a scene; anything else is refused with what was found.
        #expect(try failure(#"{"file":"scene.json"}"#) == "(read)")
        #expect(try failure(#"{"type":7,"file":"Nested\\Main.JSON"}"#) == "(read)")
        #expect(try failure(#"{"type":"","file":"scene.pkg"}"#) == "(read)")
        #expect(try failure(#"{"type":"wallpaper","file":"other.json"}"#) == "(read)", "a word that names no kind is no usable type")
        #expect(try failure(#"{"file":"sheep.exe"}"#) == "not a scene item (project.json names no type and its file \"sheep.exe\" is not a scene file)")
        #expect(try failure(#"{"file":"index.html"}"#) == "not a scene item (project.json names no type and its file \"index.html\" is not a scene file)")
        #expect(try failure(#"{"file":"clip.mp4"}"#) == "not a scene item (project.json names no type and its file \"clip.mp4\" is not a scene file)")
        #expect(try failure(#"{"file":"noextension"}"#) == "not a scene item (project.json names no type and its file \"noextension\" is not a scene file)")
        #expect(try failure(#"{"title":"x"}"#) == "not a scene item (project.json names no type and no file)")
        #expect(try failure(#"{"file":"  "}"#) == "not a scene item (project.json names no type and no file)")
        #expect(try failure(#"{"file":"scene.json","dependency":"123456"}"#) == "not a scene item (project.json names no type and refers to another item: a preset)")
        #expect(try failure(#"{"file":"scene.json","dependency":123456}"#) == "not a scene item (project.json names no type and refers to another item: a preset)")
        #expect(try failure(#"{"type":"scene","file":"scene.json","dependency":"123456"}"#) == "(read)", "a declared type decides")
        #expect(try failure(nil).hasPrefix("project.json cannot be read: there is no readable file"))
        #expect(try failure("{\"type\":\"scene\"").hasPrefix("project.json cannot be read: the file is not a JSON object"))
        #expect(try failure("[1, 2]").hasPrefix("project.json cannot be read"))
        #expect("\(ProjectFile.ReadError.itemFolderNotFound("/x"))" == "item folder not found: /x")
        do {
            _ = try ProjectFile.read(item: "/no/such/folder/anywhere")
            Issue.record("should have failed")
        } catch {
            #expect("\(error)" == "item folder not found: /no/such/folder/anywhere")
        }
    }

    @Test func theKindRuleIsTheOneOfTheFormatsLibrary() {
        // The table of Packages/WEKit (`Project.Kind`): declared type, then a dependency, then
        // the extension of the payload.
        #expect(SceneKindRule.decide(type: "scene", file: nil, dependency: false) == .scene)
        #expect(SceneKindRule.decide(type: "SCENE", file: "a.mp4", dependency: true) == .scene)
        #expect(SceneKindRule.decide(type: "Video", file: "scene.json", dependency: false) == .declaredOther("video"))
        #expect(SceneKindRule.decide(type: nil, file: "scene.json", dependency: false) == .scene)
        #expect(SceneKindRule.decide(type: nil, file: "folder/audiophile.json", dependency: false) == .scene)
        #expect(SceneKindRule.decide(type: nil, file: "scene.pkg", dependency: false) == .scene)
        #expect(SceneKindRule.decide(type: nil, file: "scene.json", dependency: true) == .notAScene)
        #expect(SceneKindRule.decide(type: nil, file: "a.exe", dependency: false) == .notAScene)
        #expect(SceneKindRule.decide(type: nil, file: nil, dependency: false) == .notAScene)
        #expect(SceneKindRule.payloadExtension("a/b.c/Scene.JSON") == "json")
        #expect(SceneKindRule.payloadExtension("a.b/scene") == nil)
    }

    /// Review of increment 5: a `dependency` that is a negative or fractional number names no
    /// item. WEKit ignores it and lists the project as a scene; a host that took any number
    /// for a reference refused what the library offers.
    @Test func aDependencyIsTextOrAWholeNumberThatIsNotNegative() throws {
        for (written, names) in [("-1", false), ("1.5", false), ("-0.5", false), ("true", false), ("null", false), ("{}", false), ("[7]", false),
                                 ("\"\"", false), ("\"  \"", false),
                                 ("0", true), ("42", true), ("3.0", true), ("2e3", true), ("\"9000000119\"", true), ("\"some text\"", true)] {
            let project = try #require(LenientJSON.parse(Data("{\"file\":\"scene.json\",\"dependency\":\(written)}".utf8)), "\(written)")
            #expect(SceneKindRule.namesDependency(project["dependency"]) == names, "dependency \(written)")
        }
        #expect(!SceneKindRule.namesDependency(.number(.infinity)) && !SceneKindRule.namesDependency(.number(.nan)))
        #expect(!SceneKindRule.namesDependency(.null))
        // Through the reader of project.json: the scene the library lists is a scene here too.
        let scene = try item(#"{ "file": "scene.json", "dependency": -1 }"#)
        defer { try? FileManager.default.removeItem(at: scene) }
        #expect(try ProjectFile.read(item: scene.path).type == "scene")
        let preset = try item(#"{ "file": "scene.json", "dependency": 9000000119 }"#)
        defer { try? FileManager.default.removeItem(at: preset) }
        #expect(throws: ProjectFile.ReadError.self) { try ProjectFile.read(item: preset.path) }
    }

    /// Review of increment 5: what the engine says about a member of the scene file it cannot
    /// take as written is an issue, not a note among the diagnostics.
    @Test func aSceneFileMemberTheEngineReplacesByAnAssumptionIsAnIssue() {
        let line = "scene file: general.orthogonalprojection is neither null nor an object (boolean); a canvas of 1920 by 1080 is assumed"
        let counts = EngineLoadCounts(canvasWidth: 1920, canvasHeight: 1080, drawableObjects: 1, drawableBuilt: 1, objectsFailed: 0, entriesIgnored: 0)
        // The probe and the load both read the scene file: the line comes twice, the issue once.
        let report = LoadReportBuilder.build(answer: nil, log: [EngineLogLine(level: 1, text: line), EngineLogLine(level: 1, text: line)],
                                             counts: counts, assetsGiven: true)
        #expect(report.issues.count == 1 && report.issues.first?.message == line && report.issues.first?.kind == "other", "\(report.issues)")
        #expect(report.diagnostics.isEmpty, "\(report.diagnostics)")
    }

    @Test func aProjectFileWithCommentsAndATrailingCommaIsRead() throws {
        // As Wallpaper Engine writes and reads its documents (increment 5).
        let folder = try item("""
            {
              // a line comment
              "file": "main.json", /* a block comment */
              "title": "with // slashes and a , ] inside the text",
              "general": { "properties": {
                "tint": { "type": "color", "value": "1 0 0", }, // the comma before the brace
              }, },
            }
            """)
        defer { try? FileManager.default.removeItem(at: folder) }
        let project = try ProjectFile.read(item: folder.path)
        #expect(project.title == "with // slashes and a , ] inside the text", "what stands inside a string is left alone")
        #expect(project.properties.map(\.name) == ["tint"])
        #expect(project.type == "scene")
        #expect(LenientJSON.cleaned(#"{"a":"x, }" , /* c */ "b":[1,2 , ] ,}"#) == #"{"a":"x, }" ,   "b":[1,2  ] }"#)
        #expect(LenientJSON.parse(Data("{\"a\": 1 // unterminated \"string".utf8))?["a"].doubleValue == nil, "still not a document: the brace never closes")
        #expect(LenientJSON.parse(Data("{\"a\": 1 } // done".utf8))?["a"].doubleValue == 1)
        #expect(LenientJSON.parse(Data("{\"a\": /* never closed".utf8)) == nil)
        #expect(LenientJSON.parse(Data("{\"a\" 1}".utf8)) == nil, "a missing colon is damage, not looseness")
        #expect(LenientJSON.parse(Data("{,}".utf8)) == .object([:]), "a comma before the closing bracket goes even when nothing stands before it, as in the engine's reader")
    }

    @Test func theOverrideDocumentIsOneFlatObject() {
        #expect(ProjectFile.overrideDocument([:]) == nil)
        #expect(ProjectFile.overrideDocument(["b": true, "a": "1 0 0", "c": 2.5]) == #"{"a":"1 0 0","b":true,"c":2.5}"#)
    }

    // MARK: The capability probe's answer

    @Test func theProbeAnswerIsRead() throws {
        let answer = try #require(CapabilityAnswer.parse("""
            {"failure_reason":"","failure_stage":"","missing_files":[{"layer":"missing model","object_id":30,"path":"models/does_not_exist.json"},
            {"layer":"","object_id":-1,"path":"materials/util/combine_ldr.json"},{"layer":"x","object_id":3,"path":""}],"read_error":""}
            """))
        #expect(answer.refusal == nil)
        #expect(answer.missing == [MissingFile(layer: "missing model", object: 30, path: "models/does_not_exist.json"),
                                   MissingFile(object: nil, path: "materials/util/combine_ldr.json")])
        #expect(CapabilityAnswer.parse(#"{"read_error":"the project is not a scene"}"#)?.refusal == "the engine cannot read the item: the project is not a scene")
        #expect(CapabilityAnswer.parse(#"{"failure_stage":"unsupported","failure_reason":"why"}"#)?.refusal == "the engine cannot draw this scene (unsupported): why")
        #expect(CapabilityAnswer.parse("not json") == nil)
    }

    // MARK: The load report

    @Test func resourcePathsHaveKinds() {
        let expected = [
            "models/util/solidlayer.json": "model", "models/girl.mdl": "puppet", "particles/presets/rain.json": "particle",
            "materials/fonts/basefont.json": "text", "fonts/arial.ttf": "text", "materials/util/combine_ldr.json": "material",
            "materials/water.tex": "texture", "effects/blur/effect.json": "effect", "shaders/effects/blur.frag": "shader",
            "sounds/rain.mp3": "sound", "scripts/clock.js": "script", "something.bin": "other",
            // A texture the engine found neither as a container nor as a picture: named by the
            // folder it looked in, without an extension.
            "materials/dg_video": "texture", "materials/masks/rain_mask": "texture", "materials/util": "texture",
            "materials/water.json": "material", "models/noextension": "model",
        ]
        for (path, kind) in expected { #expect(LoadReportBuilder.kind(forPath: path) == kind, "\(path)") }
    }

    @Test func aMissingTextureIsNamedWithItsFile() {
        var answer = CapabilityAnswer()
        answer.missing = [MissingFile(layer: "clip", object: 30, path: "materials/dg_video")]
        let report = LoadReportBuilder.build(answer: answer, log: [], counts: nil, assetsGiven: false)
        #expect(report.issues == [LoadIssue(kind: "texture", object: 30, message: "texture not found: materials/dg_video.tex (and no picture file of that name)")])
        #expect(report.unresolved == ["materials/dg_video"], "the path as the engine asked for it")
    }

    private func errors(_ lines: String...) -> [EngineLogLine] { lines.map { EngineLogLine(level: 1, text: $0) } }

    /// Increment 10 (engine patches 0022 and 0027): a picture that cannot be loaded and a model a
    /// script asks for that is nowhere are issues of their own, each once; a texture the probe
    /// already named as a missing file is not named a second time in the renderer's words.
    @Test func aTextureNotLoadedAndAModelNotFoundAreIssuesOnce() {
        let settings = "texture: the file holds a texture's import settings (JSON text), not a TEX container: it has no pixels"
        let notLoaded = "texture not loaded: flag (slot 0 of flag); the layer is drawn without it, the slot reads transparent black"
        let noModel = "createLayer: model not found: models/nowhere.json (in neither the item nor the assets folder, nor as models/workshop/123/nowhere.json of the item the script names); the script gets no layer"
        let report = LoadReportBuilder.build(answer: CapabilityAnswer(), log: errors(settings, settings, notLoaded, notLoaded, noModel, noModel),
                                             counts: nil, assetsGiven: true)
        #expect(report.issues == [LoadIssue(kind: "texture", message: notLoaded), LoadIssue(kind: "model", message: noModel)], "\(report.issues)")
        #expect(report.diagnostics == ["engine: \(settings)"], "\(report.diagnostics)")
        #expect(LoadReportBuilder.unloadedTexture(in: notLoaded) == "flag")

        var answer = CapabilityAnswer()
        answer.missing = [MissingFile(layer: "clip", object: 30, path: "materials/dg_video")]
        let missing = LoadReportBuilder.build(answer: answer, log: errors("texture not loaded: dg_video (slot 0 of dg_video); the layer is drawn without it, the slot reads transparent black"),
                                              counts: nil, assetsGiven: true)
        #expect(missing.issues == [LoadIssue(kind: "texture", object: 30, message: "texture not found: materials/dg_video.tex (and no picture file of that name)")], "\(missing.issues)")
    }

    @Test func aMissingFileOfAnObjectIsOneIssue() {
        var answer = CapabilityAnswer()
        answer.missing = [MissingFile(layer: "missing model", object: 30, path: "models/does_not_exist.json"),
                          MissingFile(object: nil, path: "materials/util/combine_ldr.json")]
        let log = errors("not found \"/assets/models/does_not_exist.json\" in any mounted file system",
                         "ParseBoundedJson: json parse failed: [json.exception.parse_error.101] parse error",
                         "cannot load model file models/does_not_exist.json",
                         "object 30 (missing model) could not be built",
                         "not found \"/assets/materials/util/combine_ldr.json\" in any mounted file system",
                         "BuildBloomPass: json parse failed: x", "cannot load bloom material combine_ldr")
            + [EngineLogLine(level: 0, text: "object 99 (information) could not be built")]
        let counts = EngineLoadCounts(canvasWidth: 1280, canvasHeight: 720, drawableObjects: 3, drawableBuilt: 2, objectsFailed: 1, entriesIgnored: 0)
        var report = LoadReportBuilder.build(answer: answer, log: log, counts: counts, assetsGiven: false)
        #expect(report.issues == [LoadIssue(kind: "model", object: 30, message: "model not found: models/does_not_exist.json")])
        #expect(report.unresolved == ["models/does_not_exist.json", "materials/util/combine_ldr.json"])
        #expect(report.diagnostics == ["no assets folder was given: 1 stock file(s) the engine asks for with every scene are absent (see unresolved)"])
        #expect(LoadReportBuilder.refusal(counts: counts, issues: report.issues) == nil)

        // With an assets folder, a stock file that is missing is an issue too.
        report = LoadReportBuilder.build(answer: answer, log: log, counts: counts, assetsGiven: true)
        #expect(report.issues.count == 2 && report.issues[1] == LoadIssue(kind: "material", message: "material not found: materials/util/combine_ldr.json"))
        #expect(report.diagnostics.isEmpty)
    }

    @Test func anObjectTheEngineGaveUpCarriesTheEnginesReason() {
        let log = errors("scene has no camera block, using defaults",
                         "object 5 (first) could not be built",
                         "material has no passes", "material models/dg_tile.json is not valid", "layer 20: the material cannot be loaded",
                         "object 20 (tile) could not be built",
                         "object 21 (odd (name)) is not built: its kind is not loaded by this parser yet",
                         "something the engine said afterwards", "something the engine said afterwards")
        let counts = EngineLoadCounts(canvasWidth: 1, canvasHeight: 1, drawableObjects: 4, drawableBuilt: 1, objectsFailed: 4, entriesIgnored: 2)
        let report = LoadReportBuilder.build(answer: nil, log: log, counts: counts, assetsGiven: true)
        #expect(report.issues.count == 5, "\(report.issues)")
        #expect(report.issues[0] == LoadIssue(kind: "other", object: 5, message: "object 5 (first) was not built: scene has no camera block, using defaults"))
        #expect(report.issues[1] == LoadIssue(kind: "material", object: 20, message: "object 20 (tile) was not built: material has no passes; material models/dg_tile.json is not valid; layer 20: the material cannot be loaded"))
        #expect(report.issues[2] == LoadIssue(kind: "other", object: 21, message: "object 21 (odd (name)) was not built: the engine gave no reason"))
        #expect(report.issues[3].message.hasPrefix("1 more object(s) could not be built"), "the count is the engine's, the log named three")
        #expect(report.issues[4].message.hasPrefix("2 entries of the scene's object list ignored"))
        #expect(report.diagnostics == ["engine: something the engine said afterwards"])
    }

    /// Increment 5, engine patch 0018: an object the engine counts as built and draws with a
    /// part left out. The numbers say that there is one; the log only supplies the words.
    @Test func anObjectDrawnWithAGapIsAnIssueWithTheEnginesWords() {
        let log = errors("model 'models/car.mdl': the material 'materials/car/glass.json' cannot be loaded",
                         "object 15 (Car) is drawn without 1 part(s) of it",
                         "object 16 (Grid (old)) is drawn without 2 part(s) of it",
                         "something the engine said afterwards")
        var counts = EngineLoadCounts(canvasWidth: 1920, canvasHeight: 1080, drawableObjects: 4, drawableBuilt: 4, objectsFailed: 0, entriesIgnored: 0,
                                      objectsIncomplete: 2)
        var report = LoadReportBuilder.build(answer: nil, log: log, counts: counts, assetsGiven: true)
        #expect(report.issues == [
            LoadIssue(kind: "material", object: 15, message: "object 15 (Car) is drawn without a part of it: model 'models/car.mdl': the material 'materials/car/glass.json' cannot be loaded"),
            LoadIssue(kind: "other", object: 16, message: "object 16 (Grid (old)) is drawn without a part of it: the engine gave no reason"),
        ], "\(report.issues)")
        #expect(report.diagnostics == ["engine: something the engine said afterwards"])
        // A load with such an object is a load: the picture is there, with a gap.
        #expect(LoadReportBuilder.refusal(counts: counts, issues: report.issues) == nil)

        // The count is the engine's: one more than the log named is still said.
        counts.objectsIncomplete = 3
        report = LoadReportBuilder.build(answer: nil, log: log, counts: counts, assetsGiven: true)
        #expect(report.issues.count == 3 && report.issues[2].message.hasPrefix("1 more object(s) are drawn without a part of them"), "\(report.issues)")
        // An information line with the same words is no issue.
        report = LoadReportBuilder.build(answer: nil, log: [EngineLogLine(level: 0, text: "object 9 (x) is drawn without 1 part(s) of it")],
                                         counts: nil, assetsGiven: true)
        #expect(report.issues.isEmpty)
    }

    @Test func aBrokenShaderIsOneIssueAndScriptErrorsAreNotRepeated() {
        let log = errors("shader 'dg_tile' failed to compile: error: unbalanced delimiters\n  --> preprocessed fragment source:7:40",
                         "the shader 'dg_tile' could not be translated to Metal (error: unbalanced delimiters); it is drawn with the fallback shader",
                         "script error in update: not a function\n    at update (<script>:5:1)", "    at callInProgram (<library>:27:19)",
                         "script error in update: not a function\n    at update (<script>:5:1)",
                         "can't play sound \"/assets/sounds/silence.wav\"", "can't play sound \"/assets/sounds/silence.wav\"")
        let report = LoadReportBuilder.build(answer: nil, log: log, counts: nil, assetsGiven: true)
        #expect(report.issues == [
            LoadIssue(kind: "shader", message: "the shader 'dg_tile' could not be translated to Metal (error: unbalanced delimiters); it is drawn with the fallback shader"),
            LoadIssue(kind: "script", message: "script error in update: not a function"),
            LoadIssue(kind: "sound", message: "can't play sound \"/assets/sounds/silence.wav\""),
        ])
        #expect(report.diagnostics.isEmpty, "a stack trace line is not a note of its own: \(report.diagnostics)")
    }

    @Test func aLoadThatWouldDrawNothingIsRefused() {
        func counts(_ drawable: Int, _ built: Int) -> EngineLoadCounts {
            EngineLoadCounts(canvasWidth: 1280, canvasHeight: 720, drawableObjects: drawable, drawableBuilt: built, objectsFailed: drawable - built, entriesIgnored: 0)
        }
        #expect(LoadReportBuilder.refusal(counts: counts(0, 0), issues: [])?.contains("nothing to draw") == true)
        let issues = (1...4).map { (index: Int) in LoadIssue(kind: "model", object: index, message: "m\(index)") }
        #expect(LoadReportBuilder.refusal(counts: counts(4, 0), issues: issues)
                == "the scene produced nothing: none of its 4 drawable object(s) could be built (m1; m2; m3)")
        #expect(LoadReportBuilder.refusal(counts: counts(4, 1), issues: issues) == nil)
    }

    /// The engine draws a scene with a damaged authored size as its clear colour and counts
    /// every object as built.
    @Test func aDamagedAuthoredSizeIsRefused() {
        func refusal(_ width: Int, _ height: Int) -> String? {
            LoadReportBuilder.refusal(counts: EngineLoadCounts(canvasWidth: width, canvasHeight: height, drawableObjects: 2, drawableBuilt: 2,
                                                               objectsFailed: 0, entriesIgnored: 0), issues: [])
        }
        #expect(refusal(-1280, -720) == "the scene's authored size -1280 x -720 is not usable (general.orthogonalprojection in the scene file)")
        #expect(refusal(0, 0)?.contains("0 x 0 is not usable") == true)
        #expect(refusal(1280, 0) != nil && refusal(0, 720) != nil)
        #expect(refusal(2_000_000_000, 2_000_000_000) != nil && refusal(32769, 720) != nil)
        #expect(refusal(32768, 32768) == nil && refusal(1, 1) == nil && refusal(3840, 2160) == nil)
    }

    @Test func logLinesAreCutToOneLine() {
        #expect(EngineLogLine(level: 1, text: "first\nsecond").summary == "first")
        #expect(EngineLogLine(level: 1, text: String(repeating: "x", count: 400)).summary.count == 303)
        #expect(EngineLogLine(level: 0, text: "x").isError == false)
    }
}
