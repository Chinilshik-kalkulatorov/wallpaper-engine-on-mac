import Foundation
@preconcurrency import MirageRender
import SceneHostKit
@preconcurrency import WEKit   // the vendored engine's module
import SceneHostMirageCore
import Testing

@Suite struct EmbeddedEngineAssetsTests {
    /// The files compiled into the host are byte for byte the ones in vendor/mirage.
    @Test func theEmbeddedFilesEqualTheVendoredOnes() throws {
        let resources = MirageSupport.vendoredEngine.appendingPathComponent("Resources/WEAssets")
        #expect(EmbeddedEngineAssets.files.count == 3)
        for file in EmbeddedEngineAssets.files {
            let vendored = try Data(contentsOf: resources.appendingPathComponent(file.path))
            #expect(Data(file.text.utf8) == vendored, "\(file.path) differs from vendor/mirage")
        }
        // And vendor/mirage has no file that is not embedded.
        let enumerator = try #require(FileManager.default.enumerator(at: resources, includingPropertiesForKeys: [.isRegularFileKey]))
        var count = 0
        for case let url as URL in enumerator where (try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
            count += 1
        }
        #expect(count == 3)
    }

    @Test func installWritesBelowTheCacheDirectoryOnly() throws {
        let scratch = try MirageSupport.makeScratch()
        defer { try? FileManager.default.removeItem(at: scratch) }
        let root = try EmbeddedEngineAssets.install(inCacheDirectory: scratch)
        #expect(root.path == scratch.appendingPathComponent("engine-assets").path)
        for file in EmbeddedEngineAssets.files {
            #expect(try String(contentsOf: root.appendingPathComponent(file.path), encoding: .utf8) == file.text)
        }
        // A changed file is put right again.
        let damaged = root.appendingPathComponent("shaders/commands/copy.frag")
        try Data("broken".utf8).write(to: damaged)
        _ = try EmbeddedEngineAssets.install(inCacheDirectory: scratch)
        #expect(try String(contentsOf: damaged, encoding: .utf8) == EmbeddedEngineAssets.files[1].text)
    }
}

@Suite struct ValueConversionTests {
    @Test func protocolValuesBecomeEngineValuesAndBack() {
        let value: JSONValue = ["colour": "0.1 0.2 0.3", "speed": 1.5, "on": true, "none": nil, "list": [1, "two", false]]
        #expect(MirageEngine.protocolJSON(MirageEngine.engineJSON(value)) == value)
        #expect(MirageEngine.engineJSON("1 0 0").vec3 == SIMD3<Float>(1, 0, 0))
        #expect(MirageEngine.engineJSON(true).bool == true)
        #expect(MirageEngine.engineJSON(2).double == 2)
    }
}

/// Change (b) of the vendored engine: every diagnostic the engine can write at load is sorted
/// into a kind, and one it does not know is still reported.
@Suite struct LoadReportTests {
    @Test(arguments: [
        ("[1] model not found: models/util/solidlayer.json", "model", 1),
        ("[7] material not found: materials/x.json", "material", 7),
        ("[3] font material not found", "text", 3),
        ("[3] font background material not found", "text", 3),
        ("[2] particle system not found: particles/presets/rain.json", "particle", 2),
        ("[2] particle system could not be parsed", "particle", 2),
        ("[2] particle material not found: materials/p.json", "particle", 2),
        ("[2] child system not found: particles/c.json", "particle", 2),
        ("[2] unsupported particle operator: vortex", "particle", 2),
        ("[2] unsupported particle initializer: boxrandom", "particle", 2),
        ("[20] shader not found: effects/waterripple", "shader", 20),
        ("[20] shader dg_tile failed: parse(\"...\")", "shader", 20),
        ("[20] texture unavailable: masks/m (video texture, not implemented yet)", "texture", 20),
        ("[20] texture not found: util/noise", "texture", 20),
        ("[20] effect not found: effects/blur/effect.json", "effect", 20),
        ("[20] effect material not found: materials/effects/blur.json", "effect", 20),
        ("[20] skipping effect pass without material in effects/x/effect.json", "effect", 20),
        ("[5] puppet not found: models/p.mdl", "puppet", 5),
        ("[5] puppet could not be parsed: models/p.mdl", "puppet", 5),
        ("[5] puppet buffers could not be created", "puppet", 5),
        ("[9] could not allocate layer composites (99999x99999)", "target", 9),
        ("[9] render target not found: _rt_x", "target", 9),
        ("[3] background shader not found: flat", "shader", 3),
        ("[4] pipeline could not be created: genericimage2", "pipeline", 4),
    ])
    func knownDiagnosticsAreSorted(_ entry: (String, String, Int)) {
        let sorted = SceneLoadReport.classify(entry.0)
        #expect(sorted.note == nil)
        #expect(sorted.issue?.kind.rawValue == entry.1, "\(entry.0)")
        #expect(sorted.issue?.objectID == entry.2)
        #expect(sorted.issue?.message.hasPrefix("[") == false, "the object tag is taken off the message")
    }

    @Test func diagnosticsWithoutAnObject() {
        #expect(SceneLoadReport.classify("bloom: the stock passthrough model or material is missing").issue?.kind == .effect)
        #expect(SceneLoadReport.classify("scripts: 1 of 3 scripted values compiled").issue?.kind == .script)
        #expect(SceneLoadReport.classify("[bloom] shader not found: combine").issue
            == SceneLoadReport.Issue(kind: .shader, objectID: nil, message: "bloom: shader not found: combine"))
        #expect(SceneLoadReport.classify("pipeline could not be created: present").issue?.kind == .pipeline)
    }

    @Test func informationIsNotAnIssue() {
        #expect(SceneLoadReport.classify("[2] built 2 child system(s): eventdeath, eventfollow").issue == nil)
        #expect(SceneLoadReport.classify("[2] built 2 child system(s): eventdeath, eventfollow").note != nil)
        #expect(SceneLoadReport.classify("[2] rope trimmed to 100 segments, the most a 16 bit index can address").issue == nil)
    }

    @Test func anUnknownDiagnosticIsStillReported() {
        let sorted = SceneLoadReport.classify("[12] something new the engine says")
        #expect(sorted.issue == SceneLoadReport.Issue(kind: .other, objectID: 12, message: "something new the engine says"))
    }

    @Test func producedNothingMeansNoLayerCanDraw() {
        #expect(SceneLoadReport(drawableObjects: 3, layersBuilt: 0, passesCompiled: 0, issues: [], notes: []).producedNothing)
        #expect(!SceneLoadReport(drawableObjects: 3, layersBuilt: 1, passesCompiled: 1, issues: [], notes: []).producedNothing)
    }
}

@Suite struct BuildTimeBindingTests {
    /// Which user properties are bound in `scene.json` at a place the engine reads only while it
    /// builds the scene (`MirageEngine.buildTimeBindings`).
    @Test func bindingsAreSortedByWhereTheEngineReadsThem() throws {
        let scene = try JSON.parse(Data("""
        {"general":{"clearcolor":{"user":"background","value":"0 0 0"},"zoom":{"user":"zoom","value":1},
                    "orthogonalprojection":{"width":1920,"height":1080}},
         "objects":[
           {"id":1,"image":"models/a.json","size":{"user":"size","value":"100 100"},
            "origin":{"user":"where","value":"0 0 0"},"visible":{"user":{"name":"shown","condition":"1"},"value":true},
            "color":{"user":"tint","value":"1 1 1"},"alpha":{"user":"opacity","value":1},
            "effects":[{"file":"effects/x.json","visible":{"user":"effect","value":true},
                        "passes":[{"constantshadervalues":{"speed":{"user":"speed","value":1},"amount":2},
                                   "combos":{"MODE":{"user":"mode","value":1}},
                                   "textures":[null,{"user":"mask","value":"masks/a"}]}]}]},
           {"id":2,"text":{"user":"caption","value":"hello"},"font":{"user":"font","value":"fonts/a.ttf"},
            "pointsize":{"user":"size","value":32}},
           {"id":3,"sound":["sounds/a.mp3"],"volume":{"user":"volume","value":1}},
           {"id":4,"image":"models/b.json","alpha":{"script":"export function update(v){return v}","value":1,
            "scriptproperties":{"depth":{"user":"notaplace","value":1}}}}
         ]}
        """.utf8))
        let found = MirageEngine.buildTimeBindings(in: scene)
        #expect(found.keys.sorted() == ["caption", "font", "mask", "mode", "size"], "\(found)")
        #expect(found["size"] == ["size", "pointsize"])
        #expect(found["mode"] == ["MODE"])
        #expect(found["mask"] == ["textures"])
        // Read for every frame, so not in the list: object fields, the scene's general values,
        // an effect's visibility, uniforms, sound volume.
        for live in ["background", "zoom", "where", "shown", "tint", "opacity", "effect", "speed", "volume"] {
            #expect(found[live] == nil, "\(live)")
        }
        // What a binding carries for its script is not a place of the scene.
        #expect(found["notaplace"] == nil)
        #expect(MirageEngine.buildTimeBindings(in: .object([:])).isEmpty)
        #expect(MirageEngine.buildTimeBindings(in: .null).isEmpty)
    }
}
