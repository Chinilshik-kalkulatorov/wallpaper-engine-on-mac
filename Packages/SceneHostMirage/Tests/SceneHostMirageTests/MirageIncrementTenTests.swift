import Foundation
import SceneHostKit
import SceneHostMirageCore
import Testing

/// Increment 10, item 3, through the host process: the scenes of `EngineIncrementTenTests` as
/// the application starts them (SceneHostClient, the built `driftglass-scenehost-mirage`). The
/// items are written for the tests into a scratch folder; nothing comes from Wallpaper Engine.
@Suite(.serialized) struct MirageIncrementTenTests {
    /// One full-size layer whose shaders hold the HLSL constructs the owner's effects use
    /// (`EngineIncrementTenTests.swift`, `HLSLConstructTests`), together, with a colour that
    /// follows from them: mix(vec4, vec3, 0.5) of red and blue gives (0.5, 0, 0.5); green is
    /// `levels[2.0]` = 0.75; red times the shader's own `mod(3, 2)` = 1; blue times the bool
    /// product `in01(u)` = 1; the texture sampled with a four-component coordinate is white;
    /// everything times `v_Shade.x` = 0.8, a varying the fragment shader never declares.
    /// So (0.4, 0.6, 0.4): (102, 153, 102). The layer takes the size of its 4x4 texture (the
    /// engine sizes an image layer by its first texture), so the pixels looked at are central.
    static func hlslItem(in root: URL) throws -> URL {
        var files = Handmade.flatScene(shader: "dg_hlsl", textures: #"["dg_white"]"#)
        files["project.json"] = Handmade.project
        files["shaders/dg_hlsl.vert"] = """
            // Written for the Driftglass tests. Not Wallpaper Engine content.
            uniform mat4 g_ModelViewProjectionMatrix;
            attribute vec3 a_Position;
            attribute vec2 a_TexCoord;
            varying vec4 v_TexCoord;
            varying vec2 v_Shade;
            void main() {
            \tgl_Position = mul(vec4(a_Position, 1.0), g_ModelViewProjectionMatrix);
            \tv_TexCoord = vec4(a_TexCoord, a_TexCoord);
            \tv_Shade = vec2(0.8, 0.0);
            }
            """
        files["shaders/dg_hlsl.frag"] = """
            // Written for the Driftglass tests. Not Wallpaper Engine content.
            uniform sampler2D g_Texture0;
            varying vec4 v_TexCoord;

            float mod(float x, float y) {
            \treturn x - y * floor(x / y);
            }

            float in01(float f) {
            \treturn(f >= 0.0) * (f < 1.0);
            }

            void main() {
            \tvec4 base = vec4(1.0, 0.0, 0.0, 1.0);
            \tvec3 other = vec3(0.0, 0.0, 1.0);
            \tfloat levels[4] = float[4](0.0, 0.25, 0.75, 1.0);
            \tfloat pick = 2.0;
            \tvec4 colour = base;
            \tcolour.rgb = mix(base, other, 0.5);
            \tcolour.g = levels[pick];
            \tcolour.r *= mod(3.0, 2.0);
            \tv_TexCoord.zw = vec2(0.5, 0.5);
            \tcolour.b *= in01(v_TexCoord.z);
            \tcolour *= texSample2D(g_Texture0, v_TexCoord);
            \tcolour.rgb *= v_Shade.x;
            \tcolour.a = 1.0;
            \tgl_FragColor = colour;
            }
            """
        return try Handmade.item(in: root, "dg-hlsl", files: files, data: [
            "materials/dg_white.tex": Handmade.tex(width: 4, height: 4, images: [Handmade.solid(255, 255, 255, width: 4, height: 4)]),
        ])
    }

    private func parameters(_ item: URL, in session: MirageSession) -> LoadParameters {
        LoadParameters(item: item.path, assets: nil, width: 1280, height: 720, fps: 30, properties: [:],
                       cacheDirectory: session.cache.path, storageDirectory: session.storage.path, muted: true)
    }

    @Test func theHLSLConstructsCompileAndDrawTheirComputedColour() async throws {
        let root = try Handmade.scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let item = try Self.hlslItem(in: root)
        try await withMirageHost(points: [(639, 359), (640, 360)]) { session in
            let loaded = try await session.client.load(parameters(item, in: session))
            #expect(loaded.ok)
            #expect(loaded.issues.isEmpty, "\(loaded.issues)")
            let samples = try await session.frames(3)
            for sample in samples {
                for pixel in sample.pixels {
                    #expect(abs(Int(pixel.red) - 102) <= 2 && abs(Int(pixel.green) - 153) <= 2 && abs(Int(pixel.blue) - 102) <= 2,
                            "\(pixel)")
                }
            }
        }
    }

    /// An item laid out by the editor's GIF template: `file` is `gifscene.json`, held in
    /// `gifscene.pkg`. It loads and draws (it could not be set up before).
    @Test func aSceneInAPackageNamedAfterItsFileLoads() async throws {
        let root = try Handmade.scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let scene = Handmade.flatScene(shader: "dg_colour")
        let colour = """
            // Written for the Driftglass tests. Not Wallpaper Engine content.
            void main() {
            \tgl_FragColor = vec4(0.0, 0.5, 1.0, 1.0);
            }
            """
        let package = Handmade.pkg([
            ("gifscene.json", Data(scene["scene.json"]!.utf8)),
            ("models/plate.json", Data(scene["models/plate.json"]!.utf8)),
            ("materials/plate.json", Data(scene["materials/plate.json"]!.utf8)),
            ("shaders/dg_colour.vert", Data(Handmade.flatVertex.utf8)),
            ("shaders/dg_colour.frag", Data(colour.utf8)),
        ])
        let item = try Handmade.item(in: root, "dg-gifscene", files: [
            "project.json": #"{ "title": "Driftglass test item", "type": "scene", "file": "gifscene.json" }"#,
        ], data: ["gifscene.pkg": package])
        try await withMirageHost(points: [(640, 360)]) { session in
            let loaded = try await session.client.load(parameters(item, in: session))
            #expect(loaded.ok && loaded.issues.isEmpty, "\(loaded.issues)")
            let pixel = try #require(try await session.frames(2).last?.pixels.first)
            #expect(pixel.red <= 2 && abs(Int(pixel.green) - 128) <= 2 && pixel.blue >= 253, "\(pixel)")
        }
    }

    /// A 3D scene of model objects only: the load fails, and says that the engine has no model
    /// renderer instead of only that there is nothing to draw.
    @Test func aSceneOfModelsSaysWhyNothingIsDrawn() async throws {
        let root = try Handmade.scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let item = try Handmade.item(in: root, "dg-models", files: [
            "project.json": Handmade.project,
            "scene.json": #"{ "objects": [ { "id": 4, "name": "pod", "model": "models/dg_pod.mdl" }, { "id": 5, "name": "ring", "model": "models/dg_ring.mdl" } ] }"#,
        ])
        try await withMirageHost { session in
            do {
                _ = try await session.client.load(parameters(item, in: session))
                Issue.record("a scene of models loaded")
            } catch SceneHostClientError.loadFailed(let event) {
                #expect(event.error?.contains("it has 2 3D model object(s), and this engine has no model renderer") == true,
                        "\(String(describing: event.error))")
                #expect(event.issues.filter { $0.kind == "model" }.count == 2, "\(event.issues)")
            }
        }
    }

    @Test func theHostStatesItsVersion() throws {
        let process = Process()
        process.executableURL = MirageSupport.host
        process.arguments = ["--version"]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
        #expect(String(decoding: data, as: UTF8.self) == "driftglass-scenehost-mirage 1.1.1 (mirage a0c3335+driftglass.3)\n")
        #expect(MirageEngine.hostVersion == "1.1.1", "the release 1.1.1 (increment 13 contract; \"Versions\" of increment 11: both hosts say the release)")
    }
}
