import Foundation
import SceneHostKit
import SceneHostWMSupport
import Testing

/// Increment 5, the first real content (docs/02-architecture.md, "Scenes"): what the stock scenes
/// of Wallpaper Engine needed and the synthetic scenes never asked for. Every fixture here was
/// written for these tests; nothing comes from Wallpaper Engine.
///
/// - a project without a `type` is what its `file` is (engine patch 0007);
/// - `usershadervalues`: a material hands constants of its shader to properties of the project
///   (patch 0008), for a layer and for a particle system alike;
/// - JSON with comments and trailing commas (patch 0009);
/// - the quad of a fullscreen layer is given in clip space (patch 0010), by the variant of its
///   vertex shader that is compiled (review of increment 5);
/// - `ddy` runs down the picture, as in Direct3D (patch 0011).
@Suite(.serialized) struct WMIncrementFiveTests {
    static let left = (200, 360), middle = (640, 360), right = (1100, 360)

    /// The newest frame with a number above `number`. A scene in which nothing moves publishes a
    /// frame only when its picture changes, so the tests here wait for one frame, never for many.
    private func frame(after number: Int64, in session: WMSession, timeout: TimeInterval = 15) async throws -> SceneSample {
        let recorder = session.recorder
        let arrived = await WMSupport.waitUntil(timeout: timeout) { (recorder.samples.last?.number ?? 0) > number }
        try #require(arrived, "no frame after number \(number) within \(timeout) s; host: \(String(describing: recorder.exit)); errors: \(recorder.errors)")
        return try #require(recorder.samples.last)
    }

    /// Waits until the newest frame satisfies `condition` (a change that is applied on the
    /// engine's render thread shows a frame or two after the reply).
    private func frame(in session: WMSession, timeout: TimeInterval = 15, where condition: @escaping @Sendable (SceneSample) -> Bool) async -> SceneSample? {
        let recorder = session.recorder
        _ = await WMSupport.waitUntil(timeout: timeout) { recorder.samples.last.map(condition) ?? false }
        return recorder.samples.last
    }

    private func write(_ text: String, to file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
    }

    /// A copy of a fixture in `scratch` with another `project.json` and, when asked, another name
    /// for its scene file.
    private func item(from fixture: String, in scratch: URL, as name: String, project: String, sceneFile: String? = nil) throws -> URL {
        let item = scratch.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.copyItem(at: WMSupport.fixture(fixture), to: item)
        try write(project, to: item.appendingPathComponent("project.json"))
        if let sceneFile {
            try FileManager.default.moveItem(at: item.appendingPathComponent("scene.json"), to: item.appendingPathComponent(sceneFile))
        }
        return item
    }

    // MARK: A project without a type

    @Test func aProjectWithoutATypeIsASceneByItsFile() async throws {
        try await withWMHost(points: [WMHostTests.backdropPoint, WMHostTests.tilePoint]) { session in
            // The synthetic scene, its scene file under another name, and no `type` at all: the
            // way two stock scenes of Wallpaper Engine are written.
            let item = try item(from: "dg-synthetic", in: session.scratch, as: "wm-notype", project: """
                { "title": "no type", "file": "wm-main.json",
                  "general": { "properties": { "tilecolor": { "order": 100, "text": "Tile colour", "type": "color", "value": "1 0.5 0" } } } }
                """, sceneFile: "wm-main.json")
            var parameters = session.parameters("dg-synthetic")
            parameters.item = item.path
            let loaded = try await session.client.load(parameters)
            #expect(loaded.ok)
            #expect(loaded.drawableObjects == 2 && loaded.layersBuilt == 2)
            #expect(loaded.issues.isEmpty, "\(loaded.issues)")
            #expect(loaded.properties.map(\.name) == ["tilecolor"])
            // The same picture as the scene that names its type.
            let sample = try #require(SyntheticScene.awayFromWrap(try await session.frames(6)).last)
            let backdrop = SyntheticScene.backdrop(x: 640, y: 100, time: sample.time)
            let tile = SyntheticScene.tile(x: 320, y: 540, time: sample.time)
            #expect(sample.pixels[0].isClose(to: backdrop, tolerance: 1), "\(sample.pixels[0]) / \(backdrop)")
            #expect(sample.pixels[1].isClose(to: tile, tolerance: 1), "\(sample.pixels[1]) / \(tile)")

            // A `type` that is no text is no usable type either.
            let numbered = try self.item(from: "dg-synthetic", in: session.scratch, as: "wm-type-7",
                                         project: #"{ "type": 7, "file": "scene.json" }"#)
            parameters.item = numbered.path
            #expect(try await session.client.load(parameters).ok)
        }
    }

    @Test func aProjectWithoutATypeAndWithoutASceneFileIsRefusedWithWhatWasFound() async throws {
        try await withWMHost { session in
            var parameters = session.parameters("dg-synthetic")
            for (name, project, expected) in [
                ("wm-exe", #"{ "file": "sheep.exe" }"#, "not a scene item (project.json names no type and its file \"sheep.exe\" is not a scene file)"),
                ("wm-nofile", #"{ "title": "nothing" }"#, "not a scene item (project.json names no type and no file)"),
                ("wm-preset", #"{ "file": "scene.json", "dependency": "123" }"#, "not a scene item (project.json names no type and refers to another item: a preset)"),
                ("wm-web", #"{ "type": "web", "file": "scene.json" }"#, "not a scene item (project.json says type \"web\")"),
            ] {
                parameters.item = try item(from: "dg-synthetic", in: session.scratch, as: name, project: project).path
                #expect(await session.failure(parameters) == expected, "\(name)")
            }
            // The host stays up and loads the next scene.
            #expect(try await session.client.load(session.parameters("dg-synthetic")).ok)
        }
    }

    /// The engine follows the same rule by itself (patch 0007): its own reader of the project
    /// file is what the capability probe and the load go through after the host's check. A
    /// project the host lets through and the engine refused would fail with the engine's words.
    @Test func theEngineReadsAProjectWithoutATypeFromAPackage() async throws {
        try await withWMHost(points: [WMHostTests.backdropPoint]) { session in
            // `dg-packed` is the synthetic scene as project.json plus scene.pkg.
            let item = try item(from: "dg-packed", in: session.scratch, as: "wm-packed-notype",
                                project: #"{ "title": "packed, no type", "file": "scene.pkg" }"#)
            var parameters = session.parameters("dg-packed")
            parameters.item = item.path
            let loaded = try await session.client.load(parameters)
            #expect(loaded.ok && loaded.layersBuilt == 2)
            let sample = try #require(SyntheticScene.awayFromWrap(try await session.frames(6)).last)
            let backdrop = SyntheticScene.backdrop(x: 640, y: 100, time: sample.time)
            #expect(sample.pixels[0].isClose(to: backdrop, tolerance: 1), "\(sample.pixels[0]) / \(backdrop)")
        }
    }

    /// Review of increment 5: a `dependency` that is a negative or fractional number names no
    /// item, for the host's reader of project.json and for the engine's (patch 0007) alike, as
    /// the formats library reads the member. With any number counted, both refused a scene
    /// the library lists.
    @Test func aDependencyThatNamesNothingLeavesTheProjectAScene() async throws {
        try await withWMHost(points: [WMHostTests.backdropPoint]) { session in
            var parameters = session.parameters("dg-synthetic")
            for (name, written) in [("wm-dependency-negative", "-1"), ("wm-dependency-fraction", "1.5"), ("wm-dependency-object", "{}")] {
                parameters.item = try item(from: "dg-synthetic", in: session.scratch, as: name,
                                           project: "{ \"file\": \"scene.json\", \"dependency\": \(written) }").path
                let loaded = try await session.client.load(parameters)
                #expect(loaded.ok && loaded.drawableObjects == 2 && loaded.layersBuilt == 2, "\(name): \(loaded)")
            }
            let sample = try #require(SyntheticScene.awayFromWrap(try await session.frames(6)).last)
            let backdrop = SyntheticScene.backdrop(x: 640, y: 100, time: sample.time)
            #expect(sample.pixels[0].isClose(to: backdrop, tolerance: 1), "\(sample.pixels[0]) / \(backdrop)")
            // A whole number that is not negative still refers to an item.
            parameters.item = try item(from: "dg-synthetic", in: session.scratch, as: "wm-dependency-whole",
                                       project: #"{ "file": "scene.json", "dependency": 42 }"#).path
            #expect(await session.failure(parameters) == "not a scene item (project.json names no type and refers to another item: a preset)")
        }
    }

    // MARK: usershadervalues

    @Test func aMaterialHandsConstantsOfItsShaderToTheProjectsProperties() async throws {
        try await withWMHost(points: [Self.left, Self.middle, Self.right]) { session in
            // The values in effect at load are the project's defaults.
            let loaded = try await session.client.load(session.parameters("wm-usershader"))
            #expect(loaded.ok && loaded.layersBuilt == 1)
            #expect(loaded.issues.isEmpty, "\(loaded.issues)")
            #expect(loaded.properties.map(\.name) == ["backcolor", "level"])
            var sample = try await frame(after: 0, in: session)
            #expect(sample.pixels[0] == PixelRGBA(255, 0, 0), "the colour \"1 0 0\" of the project, not the shader's \"0.2 0.4 0.6\": \(sample.pixels[0])")
            #expect(sample.pixels[1].isClose(to: PixelRGBA(64, 64, 64), tolerance: 1), "the slider's 0.25, not the shader's 0.5: \(sample.pixels[1])")
            #expect(sample.pixels[2].isClose(to: PixelRGBA(26, 230, 77), tolerance: 1),
                    "a constant handed to a property the project does not declare keeps the default its shader declares: \(sample.pixels[2])")

            // An override given with the load is the value in effect.
            let overridden = try await session.client.load(session.parameters("wm-usershader", properties: ["backcolor": "0 1 0", "level": 0.75]))
            #expect(overridden.ok)
            sample = try #require(await frame(in: session) { $0.pixels[0] == PixelRGBA(0, 255, 0) })
            #expect(sample.pixels[0] == PixelRGBA(0, 255, 0), "\(sample.pixels[0])")
            #expect(sample.pixels[1].isClose(to: PixelRGBA(191, 191, 191), tolerance: 1), "\(sample.pixels[1])")
            #expect(sample.pixels[2].isClose(to: PixelRGBA(26, 230, 77), tolerance: 1), "\(sample.pixels[2])")
        }
    }

    @Test func setPropertiesChangesABoundConstantWhileTheSceneRuns() async throws {
        try await withWMHost(points: [Self.left, Self.middle, Self.right]) { session in
            try await session.client.load(session.parameters("wm-usershader"))
            let first = try await frame(after: 0, in: session)
            #expect(first.pixels[0] == PixelRGBA(255, 0, 0))

            // Nothing moves in this scene: the change itself has to bring the new frame.
            #expect(try await session.client.setProperties(["backcolor": "0 0 1"]) == [], "a bound constant needs no load")
            var sample = try #require(await frame(in: session) { $0.pixels[0] == PixelRGBA(0, 0, 255) })
            #expect(sample.pixels[0] == PixelRGBA(0, 0, 255), "\(sample.pixels[0])")
            #expect(sample.pixels[1].isClose(to: PixelRGBA(64, 64, 64), tolerance: 1), "the slider is untouched: \(sample.pixels[1])")
            #expect(sample.number > first.number, "the same load: the frame numbers go on")

            #expect(try await session.client.setProperties(["level": 1]) == [])
            sample = try #require(await frame(in: session) { $0.pixels[1].red >= 254 })
            #expect(sample.pixels[1].isClose(to: PixelRGBA(255, 255, 255), tolerance: 1), "\(sample.pixels[1])")
            #expect(sample.pixels[0] == PixelRGBA(0, 0, 255), "the colour set before stays: \(sample.pixels[0])")
            #expect(sample.pixels[2].isClose(to: PixelRGBA(26, 230, 77), tolerance: 1), "\(sample.pixels[2])")

            // A resize is a load inside the host: the values set while it ran are in effect again.
            // (The points are set first: this scene publishes one frame after the resize, no more.)
            session.recorder.setPoints([(100, 180), (320, 180)])
            let resized = try await session.client.resize(width: 640, height: 360)
            #expect(resized.ok)
            sample = try #require(await frame(in: session) { $0.width == 640 })
            #expect(sample.pixels[0] == PixelRGBA(0, 0, 255) && sample.pixels[1].red >= 254, "\(sample.pixels)")
        }
    }

    /// A pass that gives a bound constant a value of its own, and one that binds the constant
    /// itself: the first keeps following the property, the second keeps its own binding.
    @Test func aValueOfThePassAndABindingOfItsOwn() async throws {
        try await withWMHost(points: [Self.left, Self.middle, Self.right]) { session in
            let item = session.scratch.appendingPathComponent("wm-usershader-own", isDirectory: true)
            try FileManager.default.copyItem(at: WMSupport.fixture("wm-usershader"), to: item)
            try write("""
                { "passes": [ { "shader": "wm_user", "blending": "normal", "cullmode": "nocull", "depthtest": "disabled", "depthwrite": "disabled",
                    "constantshadervalues": {
                        "tint": "0 1 1",
                        "amount": { "user": "ghostlevel", "value": 0.8 },
                        "keep": "0.5 0.5 0.5"
                    },
                    "usershadervalues": { "backcolor": "tint", "level": "amount", "ghost": "keep" } } ] }
                """, to: item.appendingPathComponent("materials/wm_user.json"))
            var parameters = session.parameters("wm-usershader")
            parameters.item = item.path
            #expect(try await session.client.load(parameters).ok)
            let sample = try await frame(after: 0, in: session)
            #expect(sample.pixels[0] == PixelRGBA(255, 0, 0), "the property in effect, not the value the pass wrote: \(sample.pixels[0])")
            #expect(sample.pixels[1].isClose(to: PixelRGBA(204, 204, 204), tolerance: 1),
                    "the constant's own binding to an undeclared property keeps the constant's own value 0.8; `level` does not take it over: \(sample.pixels[1])")
            #expect(sample.pixels[2].isClose(to: PixelRGBA(128, 128, 128), tolerance: 1),
                    "an undeclared property leaves the value the pass wrote: \(sample.pixels[2])")
        }
    }

    // MARK: Scripts of handlers only

    /// A script that exports `applyUserProperties` and no `update` computes nothing each tick;
    /// it writes members of `thisObject` when a property changes. On a constant of an effect
    /// pass `thisObject` is the pass's material, on a setting of the scene it is the scene
    /// (engine patch 0013). Two stock scenes tie a property to their picture this way.
    @Test func aScriptOfHandlersOnlyTiesAPropertyToAConstantAndToASceneSetting() async throws {
        let red = PixelRGBA(255, 0, 0), green = PixelRGBA(0, 255, 0), blue = PixelRGBA(0, 0, 255)
        try await withWMHost(points: [(640, 360), (50, 50)]) { session in
            let loaded = try await session.client.load(session.parameters("wm-handlers"))
            #expect(loaded.ok && loaded.layersBuilt == 1)
            #expect(loaded.issues.isEmpty, "\(loaded.issues)")
            // The values in effect at load: mode "0" paints the card red, the sky is blue (the
            // scene file itself says a dark grey: the script's handler has run).
            var sample = try #require(await frame(in: session) { $0.pixels[0] == red && $0.pixels[1] == blue })
            #expect(sample.pixels[0] == red, "the card under the effect, mode 0: \(sample.pixels[0])")
            #expect(sample.pixels[1] == blue, "the clear colour beside the card: \(sample.pixels[1])")
            let first = sample.number

            #expect(try await session.client.setProperties(["choice": "2"]) == [], "no load is needed")
            sample = try #require(await frame(in: session) { $0.pixels[0] == blue })
            #expect(sample.pixels[0] == blue && sample.pixels[1] == blue, "\(sample.pixels)")
            #expect(sample.number > first, "the same load")

            #expect(try await session.client.setProperties(["sky": "0 1 0"]) == [])
            sample = try #require(await frame(in: session) { $0.pixels[1] == green })
            #expect(sample.pixels[1] == green && sample.pixels[0] == blue, "\(sample.pixels)")

            // An override given with the load.
            session.recorder.clear()
            #expect(try await session.client.load(session.parameters("wm-handlers", properties: ["choice": "1", "sky": "1 0 0"])).ok)
            sample = try #require(await frame(in: session) { $0.pixels[0] == green && $0.pixels[1] == red })
            #expect(sample.pixels[0] == green && sample.pixels[1] == red, "\(sample.pixels)")
            #expect(session.recorder.errors.isEmpty && !session.recorder.logs.contains { $0.contains("script error") }, "\(session.recorder.logs)")
        }
    }

    // MARK: Particles

    @Test func aParticleSystemTakesItsColoursFromTheProjectsProperties() async throws {
        try await withWMHost(points: [(640, 360), (100, 100)]) { session in
            let loaded = try await session.client.load(session.parameters("wm-motes"))
            #expect(loaded.ok && loaded.drawableObjects == 1 && loaded.layersBuilt == 1)
            #expect(loaded.issues.isEmpty, "\(loaded.issues)")
            // Squares of the first colour (the particles' own red is 0) at the emitter.
            var sample = try #require(await frame(in: session) { $0.pixels[0].red > 200 })
            #expect(sample.pixels[0].isClose(to: PixelRGBA(255, 128, 0), tolerance: 1), "the colour \"1 0.5 0\" of the project, not the shader's white: \(sample.pixels[0])")
            #expect(sample.pixels[1].isClose(to: PixelRGBA(13, 13, 20), tolerance: 1), "the clear colour beside them: \(sample.pixels[1])")

            #expect(try await session.client.setProperties(["motecolor": "0 1 0"]) == [])
            sample = try #require(await frame(in: session) { $0.pixels[0].green > 200 && $0.pixels[0].red < 50 })
            #expect(sample.pixels[0].isClose(to: PixelRGBA(0, 255, 0), tolerance: 1), "\(sample.pixels[0])")

            let overridden = try await session.client.load(session.parameters("wm-motes", properties: ["motecolor": "0 0 1"]))
            #expect(overridden.ok)
            sample = try #require(await frame(in: session) { $0.pixels[0].blue > 200 })
            #expect(sample.pixels[0].isClose(to: PixelRGBA(0, 0, 255), tolerance: 1), "\(sample.pixels[0])")
        }
    }

    // MARK: JSON as Wallpaper Engine writes it

    @Test func commentsAndTrailingCommasDoNotMakeAnItemUnreadable() async throws {
        try await withWMHost(points: [Self.left, Self.middle, Self.right]) { session in
            // The fixture with every one of its documents written loosely.
            let item = session.scratch.appendingPathComponent("wm-loose-json", isDirectory: true)
            try FileManager.default.copyItem(at: WMSupport.fixture("wm-usershader"), to: item)
            try write("""
                {
                	// which kind of item this is
                	"type": "scene",
                	"file": "scene.json", /* the scene file */
                	"general": {
                		"properties": {
                			"backcolor": { "order": 1, "text": "Back // colour", "type": "color", "value": "1 0 0", },
                			//"removed": { "type": "bool", "value": true },
                			"level": { "order": 2, "text": "Level", "type": "slider", "value": 0.25, "min": 0, "max": 1 },
                		},
                	},
                }
                """, to: item.appendingPathComponent("project.json"))
            try write("""
                {
                	"camera": { "center": "0 0 -1", "eye": "0 0 0", "up": "0 1 0" },
                	"general": { "orthogonalprojection": { "width": 1280, "height": 720 }, "clearcolor": "0.05 0.05 0.08", "bloom": false, },
                	/* one object */
                	"objects": [
                		{ "id": 10, "name": "bands", "image": "models/wm_user.json", "origin": "640 360 0", "scale": "1 1 1", "angles": "0 0 0", "size": "1280 720", },
                	],
                	"version": 1, // the last member
                }
                """, to: item.appendingPathComponent("scene.json"))
            try write("""
                { "material": "materials/wm_user.json", // the one pass
                  "solidlayer": true, }
                """, to: item.appendingPathComponent("models/wm_user.json"))
            try write("""
                {
                	"passes": [{
                		"shader": "wm_user",
                		"blending": "normal",
                		//"cullmode": "normal",
                		"cullmode": "nocull",
                		"depthtest": "disabled",
                		"depthwrite": "disabled",
                		"usershadervalues": {
                			"backcolor": "tint", /* "level": "tint", */
                			"level": "amount",
                			"ghost": "keep",
                		},
                	}]
                }
                """, to: item.appendingPathComponent("materials/wm_user.json"))
            var parameters = session.parameters("wm-usershader")
            parameters.item = item.path
            let loaded = try await session.client.load(parameters)
            #expect(loaded.ok && loaded.layersBuilt == 1)
            #expect(loaded.issues.isEmpty, "\(loaded.issues)")
            #expect(loaded.properties.map(\.name) == ["backcolor", "level"], "the member that is commented out is no property")
            #expect(loaded.properties.first?.label == "Back // colour", "slashes inside a text are text")
            let sample = try await frame(after: 0, in: session)
            #expect(sample.pixels[0] == PixelRGBA(255, 0, 0), "\(sample.pixels[0])")
            #expect(sample.pixels[1].isClose(to: PixelRGBA(64, 64, 64), tolerance: 1), "\(sample.pixels[1])")
            #expect(sample.pixels[2].isClose(to: PixelRGBA(26, 230, 77), tolerance: 1), "\(sample.pixels[2])")

            // What is damaged beyond comments and commas is still refused, with a reason.
            try write(#"{ "passes": [ { "shader": "wm_user" "blending": "normal" } ] }"#, to: item.appendingPathComponent("materials/wm_user.json"))
            let failure = await session.failure(parameters)
            #expect(failure != "(loaded)" && !failure.isEmpty, "\(failure)")
            try write(#"{ "type": "scene", "file": "scene.json" "#, to: item.appendingPathComponent("project.json"))
            #expect(await session.failure(parameters).hasPrefix("project.json cannot be read"))
        }
    }

    // MARK: A fullscreen layer, and screen-space derivatives

    @Test func theQuadOfAFullscreenLayerIsInClipSpace() async throws {
        try await withWMHost(points: [(100, 100), (1200, 650), (640, 360)]) { session in
            let loaded = try await session.client.load(session.parameters("wm-fullscreen"))
            #expect(loaded.ok && loaded.layersBuilt == 1)
            let sample = try await frame(after: 0, in: session)
            // Red follows u and green follows v across the whole picture. Handed canvas pixels as
            // clip coordinates, every pixel showed the middle of the quad: (128, 128, 128).
            #expect(sample.pixels[0].isClose(to: PixelRGBA(20, 36, 128), tolerance: 1), "\(sample.pixels[0])")
            #expect(sample.pixels[1].isClose(to: PixelRGBA(239, 230, 128), tolerance: 1), "\(sample.pixels[1])")
            #expect(sample.pixels[2].isClose(to: PixelRGBA(128, 128, 128), tolerance: 1), "\(sample.pixels[2])")
        }
    }

    /// Review of increment 5: patch 0010 decided by the word "Matrix" anywhere in the text of
    /// the vertex shader, so a transform in a switched-off branch (the layout of the stock
    /// `passthrough` shader) or a comment that names the uniform brought the flat picture back,
    /// with a load that said everything was fine. The variant that is compiled decides: every
    /// form of the shader below fills the picture with the same gradient.
    @Test func theQuadOfAFullscreenLayerFollowsTheShaderVariantThatIsCompiled() async throws {
        let header = "// Written for the Driftglass tests. Not Wallpaper Engine content.\n"
        let declarations = """
            attribute vec3 a_Position;
            attribute vec2 a_TexCoord;
            varying vec2 v_TexCoord;

            """
        // The transform inside a branch the material does not switch on.
        let branch = header + "uniform mat4 g_ModelViewProjectionMatrix;\n" + declarations + """
            void main() {
            #ifdef TRANSFORM
            	gl_Position = mul(vec4(a_Position, 1.0), g_ModelViewProjectionMatrix);
            #else
            	gl_Position = vec4(a_Position, 1.0);
            #endif
            	v_TexCoord = a_TexCoord;
            }
            """
        // A comment that names the matrix, and nothing else.
        let comment = header + "// No g_ModelViewProjectionMatrix here: the quad arrives in clip space.\n" + declarations + """
            void main() {
            	gl_Position = vec4(a_Position, 1.0);
            	v_TexCoord = a_TexCoord;
            }
            """
        // A matrix that is declared, multiplied into a value nothing uses, and a position put
        // together from its parts: nothing the translator proves, and no matrix that is read.
        let unused = header + "uniform mat4 g_ModelViewProjectionMatrix;\n" + declarations + """
            void main() {
            	vec4 elsewhere = mul(vec4(a_Position, 1.0), g_ModelViewProjectionMatrix);
            	gl_Position = vec4(a_Position.x, a_Position.y, 0.0, 1.0);
            	v_TexCoord = a_TexCoord;
            }
            """
        // The other side: a shader that does transform keeps the canvas-sized card.
        let transform = header + "uniform mat4 g_ModelViewProjectionMatrix;\n" + declarations + """
            void main() {
            	gl_Position = mul(vec4(a_Position, 1.0), g_ModelViewProjectionMatrix);
            	v_TexCoord = a_TexCoord;
            }
            """
        let plain = #"{ "passes": [ { "shader": "wm_sky", "blending": "normal", "cullmode": "nocull", "depthtest": "disabled", "depthwrite": "disabled" } ] }"#
        let switchedOn = #"{ "passes": [ { "shader": "wm_sky", "blending": "normal", "cullmode": "nocull", "depthtest": "disabled", "depthwrite": "disabled", "combos": { "TRANSFORM": 1 } } ] }"#
        try await withWMHost(points: [(100, 100), (1200, 650), (640, 360)]) { session in
            for (name, vertex, material) in [("wm-fullscreen-branch", branch, plain), ("wm-fullscreen-comment", comment, plain),
                                             ("wm-fullscreen-unused", unused, plain), ("wm-fullscreen-transform", transform, plain),
                                             ("wm-fullscreen-branch-on", branch, switchedOn)] {
                let item = session.scratch.appendingPathComponent(name, isDirectory: true)
                try FileManager.default.copyItem(at: WMSupport.fixture("wm-fullscreen"), to: item)
                try write(vertex, to: item.appendingPathComponent("shaders/wm_sky.vert"))
                try write(material, to: item.appendingPathComponent("materials/wm_sky.json"))
                var parameters = session.parameters("wm-fullscreen")
                parameters.item = item.path
                session.recorder.clear()
                let loaded = try await session.client.load(parameters)
                #expect(loaded.ok && loaded.layersBuilt == 1 && loaded.issues.isEmpty, "\(name): \(loaded)")
                let sample = try #require(await frame(in: session) { _ in true }, "\(name): no frame")
                #expect(sample.pixels[0].isClose(to: PixelRGBA(20, 36, 128), tolerance: 1), "\(name): upper left \(sample.pixels[0])")
                #expect(sample.pixels[1].isClose(to: PixelRGBA(239, 230, 128), tolerance: 1), "\(name): lower right \(sample.pixels[1])")
                #expect(sample.pixels[2].isClose(to: PixelRGBA(128, 128, 128), tolerance: 1), "\(name): middle \(sample.pixels[2])")
            }
        }
    }

    @Test func ddyRunsDownThePictureAsInDirect3D() async throws {
        try await withWMHost(points: [(100, 100), (640, 360), (1200, 650)]) { session in
            #expect(try await session.client.load(session.parameters("wm-ddy")).ok)
            let sample = try await frame(after: 0, in: session)
            for pixel in sample.pixels {
                #expect(pixel == PixelRGBA(0, 255, 255), "green: ddy of a value that grows downwards is positive; blue: so is ddx to the right. Got \(pixel)")
            }
            // A translated program stored by a build that still negated `ddy` must not be used
            // again: the cache of this load carries the translator's own mark.
            let programs = (FileManager.default.enumerator(at: session.cache, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? [])
                .filter { !$0.hasDirectoryPath && $0.path.contains("programs") }
            let marked = programs.filter { WMSupport.text(of: $0).contains("untransformed-dg1") }.count
            #expect(!programs.isEmpty, "no stored program below \(session.cache.path)")
            #expect(marked == programs.count, "\(marked) of \(programs.count) stored programs carry the translator identity of patch 0011")
        }
    }

    // MARK: A layer a script makes from a sprite sheet

    /// A TEX container of our own making: raw RGBA pixels, one image, and a TEXS0003 table of
    /// `frames` frames of `frame` x `frame` pixels side by side (the layout of the formats
    /// library's reader, Packages/WEKit `TEXImage`). Every pixel is opaque white.
    private func spriteSheet(frames: Int, frame: Int) -> Data {
        var data = Data()
        func stamp(_ text: String) { data.append(contentsOf: Array(text.utf8) + [0]) }
        func int32(_ value: Int32) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        func float32(_ value: Float) { withUnsafeBytes(of: value.bitPattern.littleEndian) { data.append(contentsOf: $0) } }
        let width = Int32(frames * frame), height = Int32(frame)
        stamp("TEXV0005"); stamp("TEXI0001")
        int32(0)                    // RGBA8888
        int32(1 | 2 | 4)            // no interpolation, clamped, sprite
        int32(width); int32(height); int32(width); int32(height)
        int32(0)
        stamp("TEXB0003")
        int32(1)                    // images
        int32(-1)                   // raw pixels
        int32(1)                    // levels of image 0
        int32(width); int32(height)
        int32(0)                    // not LZ4
        int32(width * height * 4)
        int32(width * height * 4)
        data.append(contentsOf: [UInt8](repeating: 255, count: Int(width * height * 4)))
        stamp("TEXS0003")
        int32(Int32(frames)); int32(Int32(frame)); int32(Int32(frame))
        for index in 0..<frames {
            int32(0); float32(0.5)
            float32(Float(index * frame)); float32(0); float32(Float(frame)); float32(0); float32(0); float32(Float(frame))
        }
        return data
    }

    @Test func aLayerAScriptMakesFromASpriteSheetHasTheSizeOfOneFrame() async throws {
        // The synthetic scene; the script on its tile makes one more layer from a model that
        // gives no size of its own and whose texture is a sheet of four 64 x 64 frames. The
        // layer is a square of 64, not a strip of 256 by 64.
        try await withWMHost(points: [(900, 220), (930, 220), (850, 220), (990, 220), (900, 260)]) { session in
            let item = try WMSupport.scripted("""
                'use strict';
                let asset = engine.registerAsset('models/wm_coin.json');
                let made = null;
                export function update(value) {
                	if (!made) {
                		made = thisScene.createLayer(asset);
                		made.origin = new Vec3(900, 500, 0);
                	}
                	return 0.5;
                }
                """, in: session.scratch, as: "wm-sprite-layer")
            try write(#"{ "autosize": true, "material": "materials/wm_coin.json" }"#, to: item.appendingPathComponent("models/wm_coin.json"))
            try write("""
                { "passes": [ { "shader": "wm_coin", "blending": "normal", "cullmode": "nocull", "depthtest": "disabled", "depthwrite": "disabled",
                    "textures": [ "wm_coin" ] } ] }
                """, to: item.appendingPathComponent("materials/wm_coin.json"))
            try spriteSheet(frames: 4, frame: 64).write(to: item.appendingPathComponent("materials/wm_coin.tex"))
            try write("""
                // Written for the Driftglass tests. Not Wallpaper Engine content.
                uniform mat4 g_ModelViewProjectionMatrix;
                attribute vec3 a_Position;
                attribute vec2 a_TexCoord;
                varying vec2 v_TexCoord;
                void main() {
                	gl_Position = mul(vec4(a_Position, 1.0), g_ModelViewProjectionMatrix);
                	v_TexCoord = a_TexCoord;
                }
                """, to: item.appendingPathComponent("shaders/wm_coin.vert"))
            try write("""
                // Written for the Driftglass tests. Not Wallpaper Engine content.
                // The whole layer in one colour: what is measured is how large the layer is.
                uniform sampler2D g_Texture0;
                varying vec2 v_TexCoord;
                void main() {
                	float sheet = texSample2D(g_Texture0, v_TexCoord).a;
                	gl_FragColor = vec4(1.0, 1.0 * sheet, 0.0, 1.0);
                }
                """, to: item.appendingPathComponent("shaders/wm_coin.frag"))
            var parameters = session.parameters("dg-synthetic")
            parameters.item = item.path
            let loaded = try await session.client.load(parameters)
            #expect(loaded.ok, "\(loaded.error ?? "")")
            // The layer's middle is at (900, 500) from the bottom left: (900, 220) from the top.
            let yellow = PixelRGBA(255, 255, 0)
            let sample = try #require(await frame(in: session) { $0.pixels[0] == yellow })
            #expect(sample.pixels[0] == yellow, "the middle of the made layer: \(sample.pixels[0]); log: \(session.recorder.logs.suffix(5))")
            #expect(sample.pixels[1] == yellow, "30 pixels to the right, inside a square of 64: \(sample.pixels[1])")
            #expect(sample.pixels[2] != yellow && sample.pixels[3] != yellow,
                    "50 and 90 pixels from the middle are outside one frame (and would be inside the sheet of 256): \(sample.pixels[2]) \(sample.pixels[3])")
            #expect(sample.pixels[4] != yellow, "40 pixels below the middle: outside: \(sample.pixels[4])")
        }
    }

    // MARK: The post-processing switch

    @Test func postProcessingUltraIsAnOptionOfTheHost() async throws {
        // A scene that asks for no HDR is the same picture either way; the switch is accepted
        // and the load goes through the engine's quality call.
        try await withWMHost(points: [Self.left, Self.middle], arguments: ["--post-processing", "ultra"]) { session in
            #expect(try await session.client.load(session.parameters("wm-usershader")).ok)
            let sample = try await frame(after: 0, in: session)
            #expect(sample.pixels[0] == PixelRGBA(255, 0, 0) && sample.pixels[1].isClose(to: PixelRGBA(64, 64, 64), tolerance: 1), "\(sample.pixels)")
        }
        // A word that names no level is a usage error.
        let process = Process()
        process.executableURL = WMSupport.host
        process.arguments = ["--post-processing", "maximum"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 64)
    }
}
