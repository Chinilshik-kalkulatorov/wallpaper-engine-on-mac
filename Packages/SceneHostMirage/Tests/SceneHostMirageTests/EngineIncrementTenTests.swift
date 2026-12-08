import Compression
import Foundation
import simd
@preconcurrency import MirageRender
import Testing
@preconcurrency import WEKit   // the vendored engine's module

// Increment 10, item 3 (docs/02-architecture.md, "Increment 10 contract"): the constructs of the
// owner's wallpapers that the vendored engine refused, each rebuilt here as a minimal scene,
// shader, particle system, script or texture written by hand. Nothing in this file comes from
// Wallpaper Engine or a wallpaper. These tests drive the engine in-process (WEKit and
// MirageRender only), so the same file also runs against the engine as it was before the
// change, where each of them fails.

/// Small items and files written for these tests.
enum Handmade {
    static func scratch() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("dg-m10-\(getpid())-\(UInt32.random(in: 0...UInt32.max))", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    /// Writes an item folder: `files` are text, `data` binary, by path inside the item.
    static func item(in root: URL, _ name: String, files: [String: String], data: [String: Data] = [:]) throws -> URL {
        let item = root.appendingPathComponent(name, isDirectory: true)
        for (path, text) in files { try write(Data(text.utf8), to: item.appendingPathComponent(path)) }
        for (path, bytes) in data { try write(bytes, to: item.appendingPathComponent(path)) }
        return item
    }

    private static func write(_ data: Data, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
    }

    static func u32(_ value: Int) -> Data { withUnsafeBytes(of: UInt32(truncatingIfNeeded: value).littleEndian) { Data($0) } }
    static func i32(_ value: Int32) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
    static func stamp(_ text: String) -> Data { Data(text.utf8) + Data([0]) }

    /// A TEX file (TEXV0005, TEXI0001, TEXB0003) of RGBA8888 images with one level each.
    /// `lz4` stores each image LZ4-compressed, as Wallpaper Engine does for large ones.
    static func tex(width: Int, height: Int, images: [Data], lz4: Bool = false) -> Data {
        var out = stamp("TEXV0005") + stamp("TEXI0001")
        out += u32(0) + u32(0)                                   // format RGBA8888, no flags
        out += u32(width) + u32(height) + u32(width) + u32(height) + u32(0)
        out += stamp("TEXB0003") + u32(images.count) + i32(-1)   // no embedded image file
        for pixels in images {
            out += u32(1) + u32(width) + u32(height)
            if lz4, let packed = compressLZ4(pixels) {
                out += u32(1) + u32(pixels.count) + u32(packed.count) + packed
            } else {
                out += u32(0) + u32(pixels.count) + u32(pixels.count) + pixels
            }
        }
        return out
    }

    static func solid(_ r: UInt8, _ g: UInt8, _ b: UInt8, width: Int, height: Int) -> Data {
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        bytes.withUnsafeMutableBufferPointer { buffer in
            var at = 0
            while at < buffer.count { buffer[at] = r; buffer[at + 1] = g; buffer[at + 2] = b; at += 4 }
        }
        return Data(bytes)
    }

    static func compressLZ4(_ data: Data) -> Data? {
        var output = [UInt8](repeating: 0, count: max(1024, data.count / 64 + 65_536))
        let written = data.withUnsafeBytes { source -> Int in
            output.withUnsafeMutableBytes { target in
                compression_encode_buffer(target.bindMemory(to: UInt8.self).baseAddress!, target.count,
                                          source.bindMemory(to: UInt8.self).baseAddress!, data.count,
                                          nil, COMPRESSION_LZ4_RAW)
            }
        }
        return written > 0 ? Data(output.prefix(written)) : nil
    }

    /// A PKG container (PKGV0001) holding `entries`.
    static func pkg(_ entries: [(String, Data)]) -> Data {
        var header = u32(8) + Data("PKGV0001".utf8) + u32(entries.count)
        var offset = 0
        var body = Data()
        for (name, data) in entries {
            header += u32(name.utf8.count) + Data(name.utf8) + u32(offset) + u32(data.count)
            offset += data.count
            body += data
        }
        return header + body
    }

    static let project = #"{ "title": "Driftglass test item (written for the tests, not Wallpaper Engine content)", "type": "scene", "file": "scene.json" }"#

    static let flatVertex = """
        // Written for the Driftglass tests. Not Wallpaper Engine content.
        uniform mat4 g_ModelViewProjectionMatrix;
        attribute vec3 a_Position;
        attribute vec2 a_TexCoord;
        varying vec2 v_TexCoord;
        void main() {
        \tgl_Position = mul(vec4(a_Position, 1.0), g_ModelViewProjectionMatrix);
        \tv_TexCoord = a_TexCoord;
        }
        """

    /// A 1280x720 scene of one full-size image object drawn by `shader`, its first pass
    /// taking the given `textures` and `usertextures` (JSON arrays) and its material options.
    static func flatScene(shader: String, textures: String = "[]", userTextures: String? = nil) -> [String: String] {
        var pass = #""shader": "\#(shader)", "blending": "normal", "cullmode": "nocull", "depthtest": "disabled", "depthwrite": "disabled", "textures": \#(textures)"#
        if let userTextures { pass += #", "usertextures": \#(userTextures)"# }
        return [
            "scene.json": """
                { "camera": { "center": "0 0 -1", "eye": "0 0 0", "up": "0 1 0" },
                  "general": { "orthogonalprojection": { "width": 1280, "height": 720 }, "clearcolor": "0 0 0" },
                  "objects": [ { "id": 10, "name": "plate", "image": "models/plate.json", "origin": "640 360 0",
                                 "scale": "1 1 1", "angles": "0 0 0", "size": "1280 720" } ], "version": 1 }
                """,
            "models/plate.json": #"{ "material": "materials/plate.json", "solidlayer": true }"#,
            "materials/plate.json": "{ \"passes\": [ { \(pass) } ] }",
        ]
    }

    static func renderer(_ item: URL, overrides: [String: JSON] = [:]) throws -> SceneRenderer {
        let project = try WEProject.load(directory: item)
        let locator = try AssetLocator(project: project, assetsDirectories: [], fallbackDirectory: nil)
        return try SceneRenderer(project: project, locator: locator, propertyOverrides: overrides,
                                 outputSize: (1280, 720), scaleToOutput: true)
    }

    /// The RGBA pixel at (x, y) of a 1280x720 offscreen frame, top row first.
    static func pixel(_ frame: Data, x: Int, y: Int) -> [UInt8] {
        let at = (y * 1280 + x) * 4
        return Array(frame[at..<(at + 4)])
    }

    static func close(_ a: [UInt8], _ b: [UInt8], within tolerance: Int = 3) -> Bool {
        a.count == b.count && zip(a, b).allSatisfy { abs(Int($0) - Int($1)) <= tolerance }
    }
}

// MARK: - Shaders

/// HLSL constructs Wallpaper Engine compiles and glslang refuses: each fragment shader below
/// holds one construct of the shaders that were refused on the owner's scenes (the hue and
/// chromatic effects: an intrinsic with vectors of different widths, a float coordinate of four
/// components, an input that is written; the scan-line and pattern effects: their own `mod`;
/// the VHS effect: an array indexed by a float; the dot-matrix effect: arithmetic on bools;
/// the foliage effect: a varying only its vertex shader declares).
@Suite struct HLSLConstructTests {
    private static func compile(_ name: String, vertex: String = Handmade.flatVertex, fragment: String) throws -> ShaderCompiler.Program {
        let locator = AssetLocator(projectDirectory: URL(fileURLWithPath: "/nonexistent-dg-m10"), package: nil,
                                   assetsDirectories: [], fallbackDirectory: nil)
        let source = ShaderPreprocessor(locator: locator).load(name: name, vertex: vertex, fragment: fragment)
        return try ShaderCompiler.shared.compile(source: source, combos: [:])
    }

    @Test func anIntrinsicWithVectorsOfDifferentWidthsTruncatesThemLikeHLSL() throws {
        _ = try Self.compile("dg_m10_mix", fragment: """
            varying vec2 v_TexCoord;
            void main() {
            \tvec4 albedo = vec4(v_TexCoord, 0.0, 1.0);
            \tvec3 shifted = vec3(1.0, 0.0, 0.0);
            \talbedo.rgb = mix(albedo, shifted, 0.5);
            \talbedo.rg = max(albedo, vec2(0.25));
            \talbedo.b = clamp(albedo, vec3(0.0), vec4(1.0)).b;
            \tgl_FragColor = albedo;
            }
            """)
    }

    @Test func anArrayIndexedByAFloatTakesTheIntegerPart() throws {
        let program = try Self.compile("dg_m10_index", fragment: """
            varying vec2 v_TexCoord;
            uniform float g_Pick;
            void main() {
            \tfloat levels[4] = float[4](0.0, 0.25, 0.75, 1.0);
            \tgl_FragColor = vec4(levels[g_Pick], levels[g_Pick + 1.0], 0.0, 1.0);
            }
            """)
        #expect(program.repairs.contains { $0.contains("cast array index to int") }, "\(program.repairs)")
    }

    @Test func aShaderThatDefinesItsOwnModCompilesAndCallsIt() throws {
        let program = try Self.compile("dg_m10_mod", fragment: """
            varying vec2 v_TexCoord;
            float mod(float x, float y) {
            \treturn x - y * floor(x / y);
            }
            void main() {
            \tgl_FragColor = vec4(mod(v_TexCoord.x * 3.0, 1.0), mod(2.5, 2.0), 0.0, 1.0);
            }
            """)
        #expect(program.glslFragment.contains("we_user_mod("), "the shader's own function is the one called")
    }

    @Test func aFourComponentCoordinateSamplesWithItsFirstTwo() throws {
        let program = try Self.compile("dg_m10_coord", fragment: """
            uniform sampler2D g_Texture0;
            varying vec2 v_TexCoord;
            void main() {
            \tvec4 coordinates = vec4(v_TexCoord, v_TexCoord);
            \tgl_FragColor = texSample2D(g_Texture0, coordinates);
            }
            """)
        #expect(program.fragment.textures.count == 1)
    }

    @Test func anInputTheShaderWritesBecomesACopy() throws {
        _ = try Self.compile("dg_m10_written", fragment: """
            varying vec2 v_TexCoord;
            uniform float g_Time;
            void main() {
            \tv_TexCoord += g_Time * 0.1;
            \tgl_FragColor = vec4(v_TexCoord, 0.0, 1.0);
            }
            """)
    }

    @Test func boolsCountAsNumbersInArithmetic() throws {
        _ = try Self.compile("dg_m10_bool", fragment: """
            varying vec2 v_TexCoord;
            float in01(float f) {
            \treturn(f >= 0.0) * (f < 1.0);
            }
            void main() {
            \tgl_FragColor = vec4(in01(v_TexCoord.x), 0.0, 0.0, 1.0);
            }
            """)
    }

    @Test func aVaryingOnlyTheVertexShaderDeclaresReachesTheFragmentShader() throws {
        let program = try Self.compile("dg_m10_varying", vertex: """
            uniform mat4 g_ModelViewProjectionMatrix;
            attribute vec3 a_Position;
            attribute vec2 a_TexCoord;
            varying vec2 v_TexCoord;
            varying vec2 v_Bounds;
            void main() {
            \tgl_Position = mul(vec4(a_Position, 1.0), g_ModelViewProjectionMatrix);
            \tv_TexCoord = a_TexCoord;
            \tv_Bounds = vec2(0.25, 2.0);
            }
            """, fragment: """
            varying vec2 v_TexCoord;
            void main() {
            \tfloat offset = saturate((v_TexCoord.x - v_Bounds.x) * v_Bounds.y);
            \tgl_FragColor = vec4(offset, 0.0, 0.0, 1.0);
            }
            """)
        #expect(program.glslFragment.contains("in vec2 v_Bounds;"))
    }

    /// glslang warns that GL_EXT_spec_constant_composites must be enabled where a constant
    /// vector is built from constant arithmetic, and goes on; the shader is refused by an
    /// error after those warnings. The failure names the error, not the first warning.
    @Test func aRefusedShaderIsNamedByItsErrorNotByAWarning() throws {
        do {
            _ = try Self.compile("dg_m10_message", fragment: """
                varying vec2 v_TexCoord;
                void main() {
                \tvec4 k = vec4(1.0, 2.0 / 3.0, 1.0 / 3.0, 3.0);
                \tgl_FragColor = k * undeclaredThing;
                }
                """)
            Issue.record("the shader compiled")
        } catch {
            let text = String(describing: error)
            let firstLine = text.split(separator: "\n").first.map(String.init) ?? ""
            #expect(firstLine.contains("ERROR") && firstLine.contains("undeclaredThing"), "\(firstLine)")
            #expect(!text.split(separator: "\n").prefix(3).contains { $0.contains("WARNING") }, "\(text.prefix(400))")
        }
    }
}

/// A uniform both stages declare under different material keys (the foliage effect's
/// `g_Strength`: "strength", default 100, in its vertex shader; "strengthuv", default 0.3, in its
/// fragment shader) has a value per stage, as in Wallpaper Engine.
@Suite struct StageConstantTests {
    @Test func eachStageTakesTheValueOfItsOwnMaterialKey() throws {
        let root = try Handmade.scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        var files = Handmade.flatScene(shader: "dg_stage")
        files["materials/plate.json"] = """
            { "passes": [ { "shader": "dg_stage", "blending": "normal", "cullmode": "nocull", "depthtest": "disabled",
                            "depthwrite": "disabled", "constantshadervalues": { "levelf": 0.5 } } ] }
            """
        files["project.json"] = Handmade.project
        files["shaders/dg_stage.vert"] = """
            // Written for the Driftglass tests. Not Wallpaper Engine content.
            uniform mat4 g_ModelViewProjectionMatrix;
            uniform float g_Level; // {"material":"levelv","default":1}
            attribute vec3 a_Position;
            attribute vec2 a_TexCoord;
            varying vec2 v_TexCoord;
            void main() {
            	gl_Position = mul(vec4(a_Position, 1.0), g_ModelViewProjectionMatrix);
            	v_TexCoord = a_TexCoord + vec2(0.0 * g_Level, 0.0);
            }
            """
        files["shaders/dg_stage.frag"] = """
            // Written for the Driftglass tests. Not Wallpaper Engine content.
            uniform float g_Level; // {"material":"levelf","default":0.25}
            varying vec2 v_TexCoord;
            void main() {
            	gl_FragColor = vec4(g_Level, g_Level, g_Level, 1.0);
            }
            """
        let item = try Handmade.item(in: root, "dg-stage", files: files)
        let renderer = try Handmade.renderer(item)
        #expect(renderer.loadReport.issues.isEmpty, "\(renderer.loadReport.issues)")
        let frame = try renderer.renderOffscreen(width: 1280, height: 720, time: 0.5)
        #expect(Handmade.close(Handmade.pixel(frame, x: 640, y: 360), [128, 128, 128, 255]), "\(Handmade.pixel(frame, x: 640, y: 360))")
    }
}

/// Shaders that glslang and SPIRV-Cross accept but Metal's compiler refuses, and layers whose
/// shader places them by itself: each found only when the pipeline is made at the first frame.
@Suite(.serialized) struct PipelineConstructTests {
    /// A local variable named like a C++ alternative operator token (`vec2 or = ...`, as the
    /// dot-matrix effect has it) is a plain identifier in Wallpaper Engine's shader language; in
    /// the Metal source it is the operator `||` and Metal's compiler refuses the line.
    @Test func aVariableNamedLikeACPlusPlusOperatorWordCompilesForMetal() throws {
        let root = try Handmade.scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        var files = Handmade.flatScene(shader: "dg_words")
        files["project.json"] = Handmade.project
        files["shaders/dg_words.vert"] = Handmade.flatVertex
        files["shaders/dg_words.frag"] = """
            // Written for the Driftglass tests. Not Wallpaper Engine content.
            varying vec2 v_TexCoord;
            void main() {
            \tvec2 or = vec2(0.25, 0.5);
            \tfloat and = or.x + 0.25;
            \tfloat xor = and * 0.5;
            \tfloat bitor = 0.0, compl = 1.0, not_eq = 0.0;
            \tbool flags = not(bvec2(false, true)).x;
            \tgl_FragColor = vec4(and, or.y, xor + bitor + not_eq, compl * float(flags));
            }
            """
        let item = try Handmade.item(in: root, "dg-words", files: files)
        let renderer = try Handmade.renderer(item)
        let frame = try renderer.renderOffscreen(width: 1280, height: 720, time: 0.5)
        #expect(renderer.loadReport.issues.isEmpty, "\(renderer.loadReport.issues)")
        #expect(Handmade.close(Handmade.pixel(frame, x: 640, y: 360), [128, 128, 64, 255]), "\(Handmade.pixel(frame, x: 640, y: 360))")
    }

    /// A model marked `fullscreen` whose vertex shader writes `gl_Position = vec4(a_Position, 1)`
    /// without a matrix (the stock sky of a neon scene does): its quad is the whole screen in
    /// clip space, so it covers the scene with its texture coordinates running 0 to 1, as for
    /// a shader that multiplies by the MVP or by `g_ModelMatrix` and `g_ViewProjectionMatrix`
    /// (the path of the LIGHTING variants), with or without an effect after it.
    @Test func aFullscreenModelWhoseShaderIgnoresTheMatrixCoversTheScene() throws {
        let root = try Handmade.scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let positions = [
            "none": "gl_Position = vec4(a_Position, 1.0);",
            "mvp": "gl_Position = mul(vec4(a_Position, 1.0), g_ModelViewProjectionMatrix);",
            "model": "gl_Position = mul(mul(vec4(a_Position, 1.0), g_ModelMatrix), g_ViewProjectionMatrix);",
        ]
        func scene(_ position: String, effect: Bool) throws -> SceneRenderer {
            let effects = effect ? #", "effects": [ { "file": "effects/dg_copy/effect.json", "id": 5, "passes": [ { "id": 6 } ] } ]"# : ""
            let item = try Handmade.item(in: root, "dg-fullscreen-\(position)-\(effect)", files: [
                "project.json": Handmade.project,
                "scene.json": """
                    { "general": { "orthogonalprojection": { "width": 1280, "height": 720 }, "clearcolor": "0 0 0" },
                      "objects": [ { "id": 3, "name": "sky", "image": "models/sky.json", "origin": "100 100 0",
                                     "scale": "1 1 1", "angles": "0 0 0", "visible": true\(effects) } ], "version": 1 }
                    """,
                "models/sky.json": #"{ "material": "materials/sky.json", "fullscreen": true }"#,
                "materials/sky.json": #"{ "passes": [ { "shader": "dg_sky", "blending": "normal", "cullmode": "nocull", "depthtest": "disabled", "depthwrite": "disabled", "textures": [] } ] }"#,
                "shaders/dg_sky.vert": """
                    // Written for the Driftglass tests. Not Wallpaper Engine content.
                    uniform mat4 g_ModelViewProjectionMatrix;
                    uniform mat4 g_ModelMatrix;
                    uniform mat4 g_ViewProjectionMatrix;
                    attribute vec3 a_Position;
                    attribute vec2 a_TexCoord;
                    varying vec2 v_TexCoord;
                    void main() {
                    \t\(positions[position]!)
                    \tv_TexCoord = a_TexCoord;
                    }
                    """,
                "shaders/dg_sky.frag": """
                    // Written for the Driftglass tests. Not Wallpaper Engine content.
                    varying vec2 v_TexCoord;
                    void main() {
                    \tgl_FragColor = vec4(v_TexCoord.x, v_TexCoord.y, 0.5, 1.0);
                    }
                    """,
                "effects/dg_copy/effect.json": #"{ "name": "dg_copy", "passes": [ { "material": "materials/dg_copy.json" } ] }"#,
                "materials/dg_copy.json": #"{ "passes": [ { "shader": "dg_copy", "blending": "normal", "cullmode": "nocull", "depthtest": "disabled", "depthwrite": "disabled", "textures": [ null ] } ] }"#,
                "shaders/dg_copy.vert": Handmade.flatVertex,
                "shaders/dg_copy.frag": """
                    // Written for the Driftglass tests. Not Wallpaper Engine content.
                    uniform sampler2D g_Texture0;
                    varying vec2 v_TexCoord;
                    void main() {
                    \tgl_FragColor = texSample2D(g_Texture0, v_TexCoord);
                    }
                    """,
            ])
            return try Handmade.renderer(item)
        }
        for position in ["none", "mvp", "model"] {
            for effect in [false, true] {
                let renderer = try scene(position, effect: effect)
                let frame = try renderer.renderOffscreen(width: 1280, height: 720, time: 0.5)
                let label = "position \(position), effect \(effect)"
                #expect(renderer.loadReport.issues.isEmpty, "\(label): \(renderer.loadReport.issues)")
                let topLeft = Handmade.pixel(frame, x: 64, y: 36), bottomRight = Handmade.pixel(frame, x: 1215, y: 683)
                // u runs left to right across the whole frame, v from top (0) to bottom (1).
                #expect(Handmade.close(topLeft, [13, 13, 128, 255], within: 4), "\(label): \(topLeft)")
                #expect(Handmade.close(bottomRight, [242, 242, 128, 255], within: 4), "\(label): \(bottomRight)")
            }
        }
    }
}

/// A material's `usershadervalues` binds a user property (the key) to a shader constant (its
/// material key, the value), as the stock flag, DNA and neon scenes do: the constant takes the
/// property's value, and a new value the user sets.
@Suite struct UserShaderValueTests {
    @Test func aConstantNamedInUserShaderValuesTakesThePropertysValue() throws {
        let root = try Handmade.scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        var files = Handmade.flatScene(shader: "dg_tint")
        files["materials/plate.json"] = """
            { "passes": [ { "shader": "dg_tint", "blending": "normal", "cullmode": "nocull", "depthtest": "disabled",
                            "depthwrite": "disabled", "constantshadervalues": { "level": 1 },
                            "usershadervalues": { "dgcolour": "tint", "dglevel": "level" } } ] }
            """
        files["project.json"] = """
            { "title": "Driftglass test item", "type": "scene", "file": "scene.json",
              "general": { "properties": {
                "dgcolour": { "order": 1, "text": "Colour", "type": "color", "value": "0.2 0.4 0.6" },
                "dglevel": { "order": 2, "text": "Level", "type": "slider", "min": 0, "max": 1, "value": 1 } } } }
            """
        files["shaders/dg_tint.vert"] = Handmade.flatVertex
        files["shaders/dg_tint.frag"] = """
            // Written for the Driftglass tests. Not Wallpaper Engine content.
            uniform vec3 g_Tint; // {"material":"tint","default":"1 1 1","type":"color"}
            uniform float g_Level; // {"material":"level","default":0.25}
            varying vec2 v_TexCoord;
            void main() {
            \tgl_FragColor = vec4(g_Tint * g_Level, 1.0);
            }
            """
        let item = try Handmade.item(in: root, "dg-usershadervalues", files: files)
        let renderer = try Handmade.renderer(item)
        let frame = try renderer.renderOffscreen(width: 1280, height: 720, time: 0.5)
        #expect(renderer.loadReport.issues.isEmpty, "\(renderer.loadReport.issues)")
        #expect(Handmade.close(Handmade.pixel(frame, x: 640, y: 360), [51, 102, 153, 255]), "\(Handmade.pixel(frame, x: 640, y: 360))")
        let chosen = try Handmade.renderer(item, overrides: ["dgcolour": .string("1 0 0.5"), "dglevel": .number(0.5)])
        let red = try chosen.renderOffscreen(width: 1280, height: 720, time: 0.5)
        #expect(Handmade.close(Handmade.pixel(red, x: 640, y: 360), [128, 0, 64, 255]), "\(Handmade.pixel(red, x: 640, y: 360))")
    }
}

/// A shader constant whose value carries a keyframe animation (`{"value": ..., "animation":
/// {"c0": [keys], "options": {"fps", "length", "mode"}}}`, as the editor's timeline stores it)
/// takes the animation's value at the scene time, not the static value.
@Suite struct KeyframeAnimationTests {
    private static func key(_ frame: Double, _ value: Double) -> String {
        #"{ "frame": \#(frame), "value": \#(value), "front": { "enabled": true, "x": 1, "y": 0 }, "back": { "enabled": true, "x": -1, "y": 0 } }"#
    }

    @Test func anAnimatedShaderConstantFollowsItsKeys() throws {
        let root = try Handmade.scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        func render(mode: String, at time: Double) throws -> [UInt8] {
            var files = Handmade.flatScene(shader: "dg_tint")
            files["project.json"] = Handmade.project
            // Red runs 0 → 1 over frames 0 to 10 and back to 0 at frame 20; green is static.
            files["materials/plate.json"] = """
                { "passes": [ { "shader": "dg_tint", "blending": "normal", "cullmode": "nocull", "depthtest": "disabled",
                                "depthwrite": "disabled", "constantshadervalues": { "tint": {
                                  "value": "0.25 0.5 0",
                                  "animation": { "c0": [ \(Self.key(0, 0)), \(Self.key(10, 1)), \(Self.key(20, 0)) ],
                                                 "options": { "fps": 10, "length": 20, "mode": "\(mode)" } } } } } ] }
                """
            files["shaders/dg_tint.vert"] = Handmade.flatVertex
            files["shaders/dg_tint.frag"] = """
                // Written for the Driftglass tests. Not Wallpaper Engine content.
                uniform vec3 g_Tint; // {"material":"tint","default":"1 1 1","type":"color"}
                varying vec2 v_TexCoord;
                void main() {
                \tgl_FragColor = vec4(g_Tint, 1.0);
                }
                """
            let item = try Handmade.item(in: root, "dg-keyframes-\(mode)-\(time)", files: files)
            let renderer = try Handmade.renderer(item)
            let frame = try renderer.renderOffscreen(width: 1280, height: 720, time: time)
            #expect(renderer.loadReport.issues.isEmpty, "\(renderer.loadReport.issues)")
            return Handmade.pixel(frame, x: 640, y: 360)
        }
        // Frame 10 is the peak: red 1, green keeps the static 0.5.
        let peak = try render(mode: "loop", at: 1.0)
        #expect(Handmade.close(peak, [255, 128, 0, 255]), "\(peak)")
        // Frame 5, halfway up a symmetric curve: red 0.5.
        let half = try render(mode: "loop", at: 0.5)
        #expect(Handmade.close(half, [128, 128, 0, 255], within: 4), "\(half)")
        // A loop of 20 frames is at frame 10 again after 3 s.
        let looped = try render(mode: "loop", at: 3.0)
        #expect(Handmade.close(looped, [255, 128, 0, 255]), "\(looped)")
        // A single play holds its last key (0) after the end.
        let held = try render(mode: "single", at: 3.0)
        #expect(Handmade.close(held, [0, 128, 0, 255]), "\(held)")
    }

    @Test func aMirrorRunsBackOverTheSecondLength() throws {
        let json = try JSON.parse(#"{ "c0": [ \#(Self.key(0, 0)), \#(Self.key(10, 1)) ], "options": { "fps": 10, "length": 10, "mode": "mirror" } }"#)
        let animation = try #require(KeyframeAnimation(json: json))
        // 1.5 s is frame 15: five frames back from the end, the value of frame 5.
        let back = animation.value(at: 1.5, over: .number(0.25)).double ?? -1
        let forward = animation.value(at: 0.5, over: .number(0.25)).double ?? -1
        #expect(abs(back - forward) < 1e-6 && back > 0.2 && back < 0.8, "\(back) \(forward)")
        // Handles of one frame ease the ends: a quarter of the way is not yet a quarter.
        let early = animation.value(at: 0.25, over: .number(0)).double ?? -1
        #expect(early > 0.1 && early < 0.25, "\(early)")
    }
}

/// Puppet files of the older layout (`MDLV0013`): the word after the tag is the vertex
/// layout's herald and the vertex block's byte count follows the material directly.
@Suite struct PuppetLayoutTests {
    static func f32(_ value: Float) -> Data { withUnsafeBytes(of: value.bitPattern.littleEndian) { Data($0) } }
    static func u16(_ value: UInt16) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }

    /// A triangle of three vertices bound to one bone, written by hand.
    static func puppet(version: String, herald: UInt32) -> Data {
        var out = Handmade.stamp("MDLV\(version)") + Handmade.u32(Int(herald)) + Handmade.u32(1) + Handmade.u32(1)
        out += Handmade.stamp("materials/dg_puppet.json") + Handmade.u32(0)
        let corners: [(Float, Float, Float, Float)] = [(-50, -50, 0, 1), (50, -50, 1, 1), (0, 50, 0.5, 0)]
        out += Handmade.u32(corners.count * 52)
        for (x, y, u, v) in corners {
            out += f32(x) + f32(y) + f32(0)
            out += Handmade.u32(0) + Handmade.u32(0) + Handmade.u32(0) + Handmade.u32(0)
            out += f32(1) + f32(0) + f32(0) + f32(0) + f32(u) + f32(v)
        }
        out += Handmade.u32(6) + u16(0) + u16(1) + u16(2)
        out += Handmade.stamp("MDLS0001") + Handmade.u32(0) + u16(1) + u16(0)
        out += Handmade.stamp("root") + Handmade.u32(0) + Handmade.u32(0xFFFF_FFFF) + Handmade.u32(64)
        for i in 0..<16 { out += f32(i % 5 == 0 ? 1 : 0) }
        out += Handmade.stamp("")
        // Real files go on after the bones; the reader wants room for a bone's smallest size.
        return out + Data(count: 64)
    }

    /// A puppet layer with an effect: the mesh draws what the effect made of the layer (red),
    /// not the layer's plain texture (blue).
    @Test func aPuppetDrawsTheEndOfItsEffectChain() throws {
        let root = try Handmade.scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let flat = """
            // Written for the Driftglass tests. Not Wallpaper Engine content.
            uniform sampler2D g_Texture0;
            varying vec2 v_TexCoord;
            void main() {
            \tgl_FragColor = texSample2D(g_Texture0, v_TexCoord);
            }
            """
        let item = try Handmade.item(in: root, "dg-puppet-chain", files: [
            "project.json": Handmade.project,
            "scene.json": """
                { "general": { "orthogonalprojection": { "width": 1280, "height": 720 }, "clearcolor": "0 0 0" },
                  "objects": [ { "id": 7, "name": "figure", "image": "models/dg_figure.json", "origin": "640 360 0",
                                 "size": "1280 720", "scale": "1 1 1", "angles": "0 0 0",
                                 "effects": [ { "file": "effects/dg_red/effect.json", "id": 5, "passes": [ { "id": 6 } ] } ] } ], "version": 1 }
                """,
            "models/dg_figure.json": #"{ "material": "materials/dg_figure.json", "puppet": "models/dg_figure.mdl" }"#,
            "materials/dg_figure.json": #"{ "passes": [ { "shader": "dg_figure", "blending": "translucent", "cullmode": "nocull", "depthtest": "disabled", "depthwrite": "disabled", "textures": [ "dg_blue" ] } ] }"#,
            "shaders/dg_figure.vert": Handmade.flatVertex,
            "shaders/dg_figure.frag": flat,
            "effects/dg_red/effect.json": #"{ "name": "dg_red", "passes": [ { "material": "materials/dg_red.json" } ] }"#,
            "materials/dg_red.json": #"{ "passes": [ { "shader": "dg_red", "blending": "normal", "cullmode": "nocull", "depthtest": "disabled", "depthwrite": "disabled", "textures": [ null ] } ] }"#,
            "shaders/dg_red.vert": Handmade.flatVertex,
            "shaders/dg_red.frag": """
                // Written for the Driftglass tests. Not Wallpaper Engine content.
                uniform sampler2D g_Texture0;
                varying vec2 v_TexCoord;
                void main() {
                \tgl_FragColor = vec4(1.0, 0.0, 0.0, texSample2D(g_Texture0, v_TexCoord).a);
                }
                """,
        ], data: [
            "models/dg_figure.mdl": Self.puppet(version: "0013", herald: 0x0180_0009),
            "materials/dg_blue.tex": Handmade.tex(width: 128, height: 72, images: [Handmade.solid(0, 0, 255, width: 128, height: 72)]),
        ])
        let renderer = try Handmade.renderer(item)
        let frame = try renderer.renderOffscreen(width: 1280, height: 720, time: 0.5)
        #expect(renderer.loadReport.issues.isEmpty, "\(renderer.loadReport.issues)")
        let centre = Handmade.pixel(frame, x: 640, y: 365)
        #expect(Handmade.close(centre, [255, 0, 0, 255], within: 6), "\(centre)")
    }

    @Test func aPuppetWhoseHeraldIsInItsHeaderIsRead() throws {
        let model = try #require(PuppetModel.parse(Self.puppet(version: "0013", herald: 0x0180_0009)),
                                 "the older layout was not read")
        #expect(model.vertices.count == 3 && model.indices == [0, 1, 2] && model.bones.count == 1)
        #expect(model.materialPath == "materials/dg_puppet.json")
        #expect(model.vertices[2].position == SIMD3<Float>(0, 50, 0) && model.vertices[2].uv == SIMD2<Float>(0.5, 0))
    }
}

/// A combo-bound value's `condition` is the value of one of the combo's options, written bare.
@Suite struct ConditionTests {
    @Test func aComboConditionIsTheValueOfAnOption() throws {
        let store = PropertyStore(properties: [], overrides: ["mode": .string("spin"), "level": .number(2)])
        func visible(_ json: String) throws -> Bool {
            DynamicValue.parse(try JSON.parse(json)).resolveBool(store, default: false)
        }
        #expect(try visible(#"{ "user": { "name": "mode", "condition": "spin" }, "value": false }"#))
        #expect(try !visible(#"{ "user": { "name": "mode", "condition": "fix" }, "value": true }"#))
        #expect(try visible(#"{ "user": { "name": "level", "condition": "2" }, "value": false }"#))
        #expect(try visible(#"{ "user": { "name": "mode", "condition": "mode == 'spin' && level > 1" }, "value": false }"#))
    }
}

/// A compose layer takes its size from the full frame buffer it samples. When a scene larger
/// than the output is drawn into smaller targets, that buffer is smaller than the scene, but
/// the layer is still the whole scene.
@Suite struct OutputScaleTests {
    @Test func aComposeLayerOfALargerSceneCoversTheScreen() throws {
        let root = try Handmade.scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let flat = { (colour: String) in
            """
            // Written for the Driftglass tests. Not Wallpaper Engine content.
            varying vec2 v_TexCoord;
            void main() {
            \tgl_FragColor = vec4(\(colour), 1.0);
            }
            """
        }
        let item = try Handmade.item(in: root, "dg-compose-scaled", files: [
            "project.json": Handmade.project,
            "scene.json": """
                { "general": { "orthogonalprojection": { "width": 2560, "height": 1440 }, "clearcolor": "0 0 0" },
                  "objects": [
                    { "id": 1, "name": "plate", "image": "models/plate.json", "origin": "1280 720 0", "size": "2560 1440" },
                    { "id": 2, "name": "compose", "image": "models/compose.json", "origin": "1280 720 0", "size": "1000 800",
                      "effects": [ { "file": "effects/dg_red/effect.json", "id": 5, "passes": [ { "id": 6 } ] } ] } ], "version": 1 }
                """,
            "models/plate.json": #"{ "material": "materials/plate.json", "solidlayer": true }"#,
            "materials/plate.json": #"{ "passes": [ { "shader": "dg_blue", "blending": "normal", "cullmode": "nocull", "depthtest": "disabled", "depthwrite": "disabled", "textures": [] } ] }"#,
            "shaders/dg_blue.vert": Handmade.flatVertex,
            "shaders/dg_blue.frag": flat("0.0, 0.0, 1.0"),
            "models/compose.json": #"{ "material": "materials/compose.json", "passthrough": true }"#,
            "materials/compose.json": #"{ "passes": [ { "shader": "dg_copy", "blending": "translucent", "cullmode": "nocull", "depthtest": "disabled", "depthwrite": "disabled", "textures": [ "_rt_FullFrameBuffer" ] } ] }"#,
            "shaders/dg_copy.vert": Handmade.flatVertex,
            "shaders/dg_copy.frag": """
                // Written for the Driftglass tests. Not Wallpaper Engine content.
                uniform sampler2D g_Texture0;
                varying vec2 v_TexCoord;
                void main() {
                \tgl_FragColor = texSample2D(g_Texture0, v_TexCoord);
                }
                """,
            "effects/dg_red/effect.json": #"{ "name": "dg_red", "passes": [ { "material": "materials/dg_red.json" } ] }"#,
            "materials/dg_red.json": #"{ "passes": [ { "shader": "dg_red", "blending": "normal", "cullmode": "nocull", "depthtest": "disabled", "depthwrite": "disabled", "textures": [ null ] } ] }"#,
            "shaders/dg_red.vert": Handmade.flatVertex,
            "shaders/dg_red.frag": flat("1.0, 0.0, 0.0"),
        ])
        let renderer = try Handmade.renderer(item)
        #expect(renderer.renderScale < 1, "the scene is drawn into smaller targets: \(renderer.renderScale)")
        let frame = try renderer.renderOffscreen(width: 1280, height: 720, time: 0.5)
        #expect(renderer.loadReport.issues.isEmpty, "\(renderer.loadReport.issues)")
        for (x, y) in [(640, 360), (64, 36), (1215, 683)] {
            let pixel = Handmade.pixel(frame, x: x, y: y)
            #expect(Handmade.close(pixel, [255, 0, 0, 255]), "the compose layer's effect at \(x),\(y): \(pixel)")
        }
    }
}

/// Particle placement, written with a particle shader of our own that builds its billboard the
/// way Wallpaper Engine's particle shaders do (the corner from `g_OrientationRight` and
/// `g_OrientationUp`, `v` = 0 at the top), against what the WallpaperMachine engine draws for
/// the same hand-written systems.
@Suite(.serialized) struct ParticlePlacementTests {
    static let vertex = """
        // Written for the Driftglass tests. Not Wallpaper Engine content.
        uniform mat4 g_ModelViewProjectionMatrix;
        uniform vec3 g_OrientationUp;
        uniform vec3 g_OrientationRight;
        attribute vec3 a_Position;
        attribute vec4 a_TexCoordVec4;
        attribute vec4 a_Color;
        varying vec2 v_TexCoord;
        varying vec4 v_Color;
        void main() {
        \tfloat c = cos(a_TexCoordVec4.z);
        \tfloat s = sin(a_TexCoordVec4.z);
        \tvec3 right = g_OrientationRight * c - g_OrientationUp * s;
        \tvec3 up = g_OrientationRight * s + g_OrientationUp * c;
        \tvec3 corner = right * (a_TexCoordVec4.x - 0.5) - up * (a_TexCoordVec4.y - 0.5);
        \tgl_Position = mul(vec4(a_Position + corner * a_TexCoordVec4.w * 2.0, 1.0), g_ModelViewProjectionMatrix);
        \tv_TexCoord = a_TexCoordVec4.xy;
        \tv_Color = a_Color;
        }
        """
    static let fragment = """
        // Written for the Driftglass tests. Not Wallpaper Engine content.
        uniform sampler2D g_Texture0;
        varying vec2 v_TexCoord;
        varying vec4 v_Color;
        void main() {
        \tgl_FragColor = texSample2D(g_Texture0, v_TexCoord);
        }
        """

    /// A 4 x 4 texture, red in its top half and blue in its bottom half.
    static let redOverBlue: Data = {
        Handmade.tex(width: 4, height: 4, images: [Handmade.solid(255, 0, 0, width: 4, height: 2) + Handmade.solid(0, 0, 255, width: 4, height: 2)])
    }()

    /// An item with one particle object at the centre of a 1280 x 720 scene.
    static func scene(in root: URL, _ name: String, system: String, object extra: String = "",
                      children: [String: String] = [:]) throws -> SceneRenderer {
        var files: [String: String] = [
            "project.json": Handmade.project,
            "scene.json": """
                { "general": { "orthogonalprojection": { "width": 1280, "height": 720 }, "clearcolor": "0 0 0" },
                  "objects": [ { "id": 4, "name": "p", "particle": "particles/dg.json", "origin": "640 360 0",
                                 "scale": "1 1 1", "angles": "0 0 0"\(extra) } ], "version": 1 }
                """,
            "particles/dg.json": system,
            "materials/dg_particle.json": #"{ "passes": [ { "shader": "dg_particle", "blending": "normal", "cullmode": "nocull", "depthtest": "disabled", "depthwrite": "disabled", "textures": [ "dg_redblue" ] } ] }"#,
            "shaders/dg_particle.vert": vertex,
            "shaders/dg_particle.frag": fragment,
        ]
        for (path, text) in children { files[path] = text }
        let item = try Handmade.item(in: root, name, files: files, data: ["materials/dg_redblue.tex": redOverBlue])
        return try Handmade.renderer(item)
    }

    /// One emitter at the system's origin; `initializers` and `more` are JSON fragments.
    static func system(rate: Double = 100, maxCount: Int = 1, size: Double = 200, lifetime: Double = 1000,
                       initializers: String = "", more: String = "") -> String {
        """
        { "material": "materials/dg_particle.json", "maxcount": \(maxCount)\(more),
          "emitter": [ { "name": "boxrandom", "rate": \(rate), "distancemin": "0 0 0", "distancemax": "0 0 0", "directions": "1 1 0", "id": 1 } ],
          "initializer": [ { "name": "lifetimerandom", "min": \(lifetime), "max": \(lifetime) },
                           { "name": "sizerandom", "min": \(size), "max": \(size) }\(initializers) ],
          "operator": [ { "name": "movement" } ], "renderer": [ { "name": "sprite" } ] }
        """
    }

    /// The first frame after load only starts the clock (and runs a start time); particles
    /// are emitted from the second.
    static func secondFrame(_ renderer: SceneRenderer) throws -> Data {
        _ = try renderer.renderOffscreen(width: 1280, height: 720, time: 0.4, readback: false)
        return try renderer.renderOffscreen(width: 1280, height: 720, time: 0.5)
    }

    static func lit(_ pixel: [UInt8]) -> Bool { Int(pixel[0]) + Int(pixel[1]) + Int(pixel[2]) > 120 }

    /// The texture's top row is drawn at the top of the sprite, as in an image.
    @Test func aSpriteIsDrawnTheRightWayUp() throws {
        let root = try Handmade.scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let renderer = try Self.scene(in: root, "dg-upright", system: Self.system())
        let frame = try Self.secondFrame(renderer)
        let above = Handmade.pixel(frame, x: 640, y: 320), below = Handmade.pixel(frame, x: 640, y: 400)
        #expect(Handmade.close(above, [255, 0, 0, 255], within: 8), "above the centre: \(above)")
        #expect(Handmade.close(below, [0, 0, 255, 255], within: 8), "below the centre: \(below)")
    }

    /// `starttime`: one particle every 20 s that lives 30 s is on screen from the first frame
    /// when the system has already run 25 s.
    @Test func aSystemStartsAsIfItHadRunItsStartTime() throws {
        let root = try Handmade.scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let renderer = try Self.scene(in: root, "dg-starttime",
                                      system: Self.system(rate: 0.05, lifetime: 30, more: #", "starttime": 25"#))
        let frame = try Self.secondFrame(renderer)
        let centre = Handmade.pixel(frame, x: 640, y: 330)
        #expect(Handmade.close(centre, [255, 0, 0, 255], within: 8), "\(centre)")
    }

    /// Control points: a local offset is in the object's space with y up; a world-space point
    /// is a scene position, also when the instance moves it (`instanceoverride.controlpoint1`).
    @Test func controlPointsAreWhereTheirSpaceSays() throws {
        let root = try Handmade.scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        func line(_ name: String, cp1: String, flags: Int, object: String = "") throws -> Data {
            let system = Self.system(maxCount: 2, size: 40,
                                     initializers: #", { "name": "mapsequencebetweencontrolpoints", "count": 2 }"#,
                                     more: #", "controlpoint": [ { "id": 0, "flags": 0, "offset": "0 0 0" }, { "id": 1, "flags": \#(flags), "offset": "\#(cp1)" } ]"#)
            let renderer = try Self.scene(in: root, name, system: system, object: object)
            return try Self.secondFrame(renderer)
        }
        // 200 units up from the object: screen row 360 - 200.
        let local = try line("dg-cp-local", cp1: "0 200 0", flags: 0)
        #expect(Self.lit(Handmade.pixel(local, x: 640, y: 160)), "\(Handmade.pixel(local, x: 640, y: 160))")
        #expect(!Self.lit(Handmade.pixel(local, x: 640, y: 560)), "\(Handmade.pixel(local, x: 640, y: 560))")
        // A world point the instance moves to scene 1040,360, on an object scaled by 2.
        let world = try line("dg-cp-world", cp1: "0 0 0", flags: 2,
                             object: #", "instanceoverride": { "controlpoint1": "1040 360 0" }, "scale": "2 2 2""#)
        #expect(Self.lit(Handmade.pixel(world, x: 1040, y: 360)), "\(Handmade.pixel(world, x: 1040, y: 360))")
    }

    /// A child without a type is a static child: it emits by itself at its `origin` in the
    /// parent's space; an event child is drawn in the parent's space too.
    @Test func aChildSystemIsPlacedInItsParentsSpace() throws {
        let root = try Handmade.scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let child = Self.system(size: 40)
        let statics = try Self.scene(in: root, "dg-child-static",
                                     system: Self.system(size: 40, more: #", "children": [ { "id": 2, "name": "particles/child.json", "origin": "-300 -200 0" } ]"#),
                                     children: ["particles/child.json": child])
        let frame = try Self.secondFrame(statics)
        // Parent at 640,360; the child 300 left and 200 down: 340,560.
        #expect(Self.lit(Handmade.pixel(frame, x: 640, y: 360)), "parent: \(Handmade.pixel(frame, x: 640, y: 360))")
        #expect(Self.lit(Handmade.pixel(frame, x: 340, y: 560)), "child: \(Handmade.pixel(frame, x: 340, y: 560))")
        #expect(statics.loadReport.notes.contains { $0.contains("child system(s): static") }, "\(statics.loadReport.notes)")
    }

    /// The instance's overrides reach a child: a parent whose instance triples the size has a
    /// child whose sprites are three times as large.
    @Test func aChildTakesItsInstancesOverrides() throws {
        let root = try Handmade.scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let renderer = try Self.scene(in: root, "dg-child-override",
                                      system: Self.system(size: 20, more: #", "children": [ { "id": 2, "name": "particles/child.json", "origin": "-300 0 0" } ]"#),
                                      object: #", "instanceoverride": { "size": 3, "id": 9 }"#,
                                      children: ["particles/child.json": Self.system(size: 20)])
        let frame = try Self.secondFrame(renderer)
        // The child at 340,360 is 60 wide: 25 px off its centre is still on it.
        #expect(Self.lit(Handmade.pixel(frame, x: 365, y: 360)), "\(Handmade.pixel(frame, x: 365, y: 360))")
    }

    /// The start time runs at the system's own rate, not the instance's: rate 0.1 with an
    /// instance rate of 10 and a start of 5 s has no particle yet on its second frame.
    @Test func theStartTimeRunsAtTheSystemsOwnRate() throws {
        let root = try Handmade.scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let renderer = try Self.scene(in: root, "dg-start-rate",
                                      system: Self.system(rate: 0.1, more: #", "starttime": 5"#),
                                      object: #", "instanceoverride": { "rate": 10, "id": 9 }"#)
        let frame = try Self.secondFrame(renderer)
        #expect(!Self.lit(Handmade.pixel(frame, x: 640, y: 330)), "\(Handmade.pixel(frame, x: 640, y: 330))")
    }
}

// MARK: - Particles

/// The particle initializers "position around control point" (`mapsequencearoundcontrolpoint`)
/// and "position between control points" (`mapsequencebetweencontrolpoints`) as the public
/// particle documentation describes them.
@Suite struct ParticleSequenceTests {
    private static func system(_ initializer: String) -> String {
        """
        { "material": "materials/dg_particle.json", "maxcount": 16,
          "emitter": [ { "name": "sphererandom", "rate": 10, "distancemin": 100, "distancemax": 100, "directions": "1 1 0" } ],
          "initializer": [ { "name": "lifetimerandom", "min": 1, "max": 1 }, \(initializer) ],
          "renderer": [ { "name": "sprite" } ] }
        """
    }

    @Test func bothInitializersAreRead() throws {
        let around = try #require(WEParticleSystem(json: try JSON.parse(Self.system(
            #"{ "name": "mapsequencearoundcontrolpoint", "count": 3.02, "bounds": "0 0.5", "speedmin": "0 10 0", "speedmax": "0 100 0", "limitbehavior": "mirror" }"#))))
        guard case .sequenceAroundControlPoint(let a) = around.initializers[1] else {
            Issue.record("not read: \(around.initializers[1])"); return
        }
        #expect(a.count == 3.02 && a.bounds == SIMD2(0, 0.5) && a.speedMax == SIMD3(0, 100, 0) && a.limit == .mirror)
        #expect(a.axis == SIMD3(0, 0, 1) && a.controlPoint == 0)
        let between = try #require(WEParticleSystem(json: try JSON.parse(Self.system(
            #"{ "name": "mapsequencebetweencontrolpoints", "count": 10, "controlpointstart": 1, "controlpointend": 2, "flags": 15, "arcamount": 0.44 }"#))))
        guard case .sequenceBetweenControlPoints(let b) = between.initializers[1] else {
            Issue.record("not read: \(between.initializers[1])"); return
        }
        #expect(b.count == 10 && b.controlPointStart == 1 && b.controlPointEnd == 2 && b.arcAmount == 0.44 && b.limit == .repeating)
        #expect(b.reducesPosition && b.reducesVelocity && b.reducesSize && b.hasArc)
    }

    @Test func theSequenceGoesRoundOrBackAndForth() {
        func fractions(_ count: Float, closed: Bool, _ limit: WEParticleSystem.SequenceLimit, _ n: Int) -> [Float] {
            (0..<n).map { WEParticleSystem.sequenceFraction(index: UInt64($0), count: count, closed: closed, limit: limit) }
        }
        func near(_ got: [Float], _ wanted: [Float]) -> Bool {
            got.count == wanted.count && zip(got, wanted).allSatisfy { abs($0 - $1) < 1e-4 }
        }
        let circle = fractions(3, closed: true, .repeating, 4)
        let third: Float = 1.0 / 3.0
        #expect(near(circle, [0, third, 2 * third, 0]), "\(circle)")
        let drifting = fractions(3.02, closed: true, .repeating, 4)
        let drift: Float = 3.0 / 3.02
        #expect(near([drifting[3]], [drift]), "a fractional count drifts: \(drifting)")
        let line = fractions(5, closed: false, .repeating, 6)
        #expect(near(line, [0, 0.25, 0.5, 0.75, 1, 0]), "\(line)")
        let mirrored = fractions(3, closed: false, .mirror, 5)
        #expect(near(mirrored, [0, 0.5, 1, 0.5, 0]), "\(mirrored)")
    }

    @Test func aroundAControlPointKeepsTheEmittersDistance() throws {
        let sequence = WEParticleSystem.SequenceAround(json: try JSON.parse(#"{ "count": 4 }"#))
        let spot = try #require(WEParticleSystem.placeAround(sequence, position: SIMD3(130, 40, 0), centre: SIMD3(30, 40, 0),
                                                             axis: SIMD3(0, 0, 1), sequenceIndex: 1))
        #expect(simd_distance(spot.position, SIMD3(30, 140, 0)) < 0.01, "a quarter turn at the same distance: \(spot.position)")
        #expect(simd_distance(spot.radial, SIMD3(0, 1, 0)) < 1e-4 && simd_distance(spot.tangent, SIMD3(-1, 0, 0)) < 1e-4)
        // About the y axis the circle stands in the x-z plane (seen from the front: x moves).
        let upright = try #require(WEParticleSystem.placeAround(sequence, position: SIMD3(50, 0, 0), centre: .zero,
                                                               axis: SIMD3(0, 1, 0), sequenceIndex: 2))
        #expect(simd_distance(upright.position, SIMD3(-50, 0, 0)) < 0.01, "\(upright.position)")
    }

    @Test func betweenControlPointsWalksTheLine() throws {
        let plain = WEParticleSystem.SequenceBetween(json: try JSON.parse(#"{ "count": 3 }"#))
        let middle = try #require(WEParticleSystem.placeBetween(plain, position: SIMD3(0, 10, 0), start: .zero, end: SIMD3(100, 0, 0),
                                                                arcSide: nil, sequenceIndex: 1))
        #expect(simd_distance(middle.position, SIMD3(50, 10, 0)) < 0.01, "the emitter's offset is kept: \(middle.position)")
        #expect(abs(middle.envelope - 1) < 1e-5)
        let reduced = WEParticleSystem.SequenceBetween(json: try JSON.parse(#"{ "count": 3, "flags": 1 }"#))
        let end = try #require(WEParticleSystem.placeBetween(reduced, position: SIMD3(0, 10, 0), start: .zero, end: SIMD3(100, 0, 0),
                                                             arcSide: nil, sequenceIndex: 2))
        #expect(simd_distance(end.position, SIMD3(100, 0, 0)) < 0.01, "no offset at the end: \(end.position)")
        let arc = WEParticleSystem.SequenceBetween(json: try JSON.parse(#"{ "count": 3, "flags": 8, "arcamount": 0.5 }"#))
        let top = try #require(WEParticleSystem.placeBetween(arc, position: .zero, start: .zero, end: SIMD3(100, 0, 0),
                                                             arcSide: nil, sequenceIndex: 1))
        #expect(simd_distance(top.position, SIMD3(50, 50, 0)) < 0.01, "half the line's length off it in the middle: \(top.position)")
    }

    /// A scene whose particle system uses both initializers loads without "unsupported
    /// particle initializer" (the material's shader is not part of the item: that issue is
    /// expected and is not what this test is about).
    @Test func aSceneWithBothInitializersHasNoUnsupportedInitializer() throws {
        let root = try Handmade.scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let item = try Handmade.item(in: root, "dg-sequences", files: [
            "project.json": Handmade.project,
            "scene.json": """
                { "general": { "orthogonalprojection": { "width": 1280, "height": 720 } },
                  "objects": [
                    { "id": 1, "name": "around", "particle": "particles/around.json", "origin": "640 360 0" },
                    { "id": 2, "name": "between", "particle": "particles/between.json", "origin": "640 360 0" } ] }
                """,
            "particles/around.json": Self.system(#"{ "name": "mapsequencearoundcontrolpoint", "count": 3 }"#),
            "particles/between.json": Self.system(#"{ "name": "mapsequencebetweencontrolpoints", "count": 10, "limitbehavior": "mirror" }"#),
            "materials/dg_particle.json": #"{ "passes": [ { "shader": "dg_particle_not_here", "blending": "additive" } ] }"#,
        ])
        let renderer = try Handmade.renderer(item)
        let unsupported = renderer.loadReport.issues.filter { $0.message.contains("unsupported particle initializer") }
        #expect(unsupported.isEmpty, "\(unsupported)")
    }
}

// MARK: - Scripts

/// Wallpaper Engine's scene scripting interface as its public reference defines it
/// (docs.wallpaperengine.io, SceneScript reference): AudioBuffers, a layer's sound control,
/// IScene.getInitialLayerConfig, IEngine.registerAsset, a value of numbers as a vector, and
/// ILocalStorage.
@Suite struct SceneScriptReferenceTests {
    private static func value(_ engine: ScriptEngine, _ script: String, object: String = "tile",
                              property: String = "alpha", current: JSON = .number(1)) throws -> JSON? {
        let handle = try #require(engine.register(script: script, scriptProperties: .null, object: object, property: property),
                                  "the script did not compile: \(engine.diagnostics)")
        engine.beginFrame(time: 0.1, frameTime: 0.1, dayTime: 0.5, cursor: SIMD2(0.5, 0.5))
        return engine.evaluate(handle, current: current)
    }

    @Test func theAudioBuffersAreArraysOfTheirResolution() throws {
        let engine = ScriptEngine(workshopId: nil)
        let result = try Self.value(engine, """
            'use strict';
            let audio = engine.registerAudioBuffers(engine.AUDIO_RESOLUTION_16);
            export function update(value) {
            \tlet total = 0;
            \taudio.average.forEach(function (level) { total += level; });
            \treturn (audio.average.length === 16 && audio.average[3] === 0 && audio.left.length === 16
            \t\t&& audio.right[15] === 0 && total === 0) ? 0.25 : 0.75;
            }
            """)
        #expect(result == .number(0.25), "\(String(describing: result)); \(engine.diagnostics)")
    }

    @Test func aValueOfNumbersIsAVectorWhateverItIsCalled() throws {
        let engine = ScriptEngine(workshopId: nil)
        let result = try Self.value(engine, """
            'use strict';
            var initial;
            export function init(value) { initial = value; }
            export function update() { return initial.multiply(2); }
            """, object: "ring", property: "g_Scale", current: .string("1.00000 1.50000"))
        #expect(result == .string("2 3"), "\(String(describing: result)); \(engine.diagnostics)")
    }

    @Test func theInitialConfigurationOfALayerIsACopyOfItsObject() throws {
        let engine = ScriptEngine(workshopId: nil)
        engine.setInitialLayerConfigs([
            (name: "backdrop", configuration: try JSON.parse(#"{ "name": "backdrop", "origin": "640 360 0" }"#)),
            (name: "ship", configuration: try JSON.parse(#"{ "name": "ship", "origin": { "value": "1 2 3", "animation": { "c0": [] } }, "size": "64 32" }"#)),
        ])
        let result = try Self.value(engine, """
            'use strict';
            export function update(value) {
            \tvar byName = thisScene.getInitialLayerConfig('ship');
            \tvar byIndex = thisScene.getInitialLayerConfig(1);
            \tvar byLayer = thisScene.getInitialLayerConfig(thisScene.getLayer('ship'));
            \tbyName.origin.value = 'changed';
            \tvar again = thisScene.getInitialLayerConfig('ship');
            \tvar origin = new Vec3(byIndex.origin.value);
            \treturn (byLayer.size === '64 32' && again.origin.value === '1 2 3' && origin.z === 3
            \t\t&& thisScene.getInitialLayerConfig('backdrop').origin === '640 360 0'
            \t\t&& thisScene.getInitialLayerConfig('nothing') === undefined
            \t\t&& thisScene.getLayer(1) === thisScene.getLayer('ship')
            \t\t&& thisScene.getInitialLayerConfig(thisScene.getLayer(1)).size === '64 32'
            \t\t&& thisScene.getInitialLayerConfig(thisScene.getObject(0)).origin === '640 360 0') ? 0.25 : 0.75;
            }
            """)
        #expect(result == .number(0.25), "\(String(describing: result)); \(engine.diagnostics)")
    }

    @Test func aSoundLayerIsStoppedPausedAndPlayedByItsScript() throws {
        let engine = ScriptEngine(workshopId: nil)
        engine.seedLayer(named: "chime", values: ["__weKind": .string("sound")])
        let result = try Self.value(engine, """
            'use strict';
            var before;
            export function init(value) {
            \tbefore = thisScene.getLayer('chime').isPlaying();
            \tthisScene.getLayer('chime').stop();
            \treturn value;
            }
            export function update(value) {
            \treturn (before === true && thisScene.getLayer('chime').isPlaying() === false) ? 0.25 : 0.75;
            }
            """)
        #expect(result == .number(0.25), "\(String(describing: result)); \(engine.diagnostics)")
        #expect(engine.takeSoundStates() == ["chime": "stopped"])
        #expect(engine.takeSoundStates() == nil, "reported once per change")
        let handle = try #require(engine.register(script: """
            'use strict';
            export function update(value) { thisScene.getLayer('chime').play(); thisScene.getLayer('other').pause(); return 1; }
            """, scriptProperties: .null, object: "tile", property: "brightness"))
        _ = engine.evaluate(handle, current: .number(1))
        #expect(engine.takeSoundStates() == ["chime": "playing", "other": "paused"])
    }

    @Test func anAssetRegisteredForACreatedLayerIsReported() throws {
        let engine = ScriptEngine(workshopId: nil)
        let result = try Self.value(engine, """
            'use strict';
            let coin = engine.registerAsset('models/dg_coin.json');
            export function init(value) {
            \tthisScene.createLayer(coin);
            \tthisScene.createLayer('particles/dg_sparks.json');
            \tthisScene.createLayer({ text: 'score', origin: '0 0 0' });
            \treturn value;
            }
            export function update(value) { return coin.file === 'models/dg_coin.json' ? 0.25 : 0.75; }
            """)
        #expect(result == .number(0.25), "\(String(describing: result)); \(engine.diagnostics)")
        #expect(engine.takeCreatedLayerRequests() == ["models/dg_coin.json", "particles/dg_sparks.json", "text layer"])
    }

    /// The values a scene stores in `scriptproperties` win over the defaults the script
    /// declares with `createScriptProperties()`, also when the declaration chain carries
    /// comments between its calls.
    @Test func theScenesScriptPropertiesWinOverTheScriptsDefaults() throws {
        let engine = ScriptEngine(workshopId: nil)
        let script = """
            'use strict';

            export var scriptProperties = createScriptProperties()
            \t// a comment between the calls
            \t.addCheckbox({
            \t\tname: 'showExtra',
            \t\tlabel: 'extra',
            \t\tvalue: false
            \t})
            \t.addText({
            \t\tname: 'joiner',
            \t\tlabel: 'joiner',
            \t\tvalue: '-'
            \t})
            \t.finish();

            export function update(value) {
            \tvar text = 'a' + scriptProperties.joiner + 'b';
            \tif (scriptProperties.showExtra) {
            \t\ttext += scriptProperties.joiner + 'c';
            \t}
            \treturn text;
            }
            """
        let handle = try #require(engine.register(script: script,
                                                  scriptProperties: try JSON.parse(#"{ "joiner": ":", "showExtra": true }"#),
                                                  object: "", property: "text"),
                                  "the script did not compile: \(engine.diagnostics)")
        engine.beginFrame(time: 0.1, frameTime: 0.1, dayTime: 0.5, cursor: SIMD2(0.5, 0.5))
        let result = engine.evaluate(handle, current: .string("x"))
        #expect(result == .string("a:b:c"), "\(String(describing: result)); \(engine.diagnostics)")
    }

    @Test func localStorageKeepsValuesPerLocation() throws {
        let engine = ScriptEngine(workshopId: nil)
        let result = try Self.value(engine, """
            'use strict';
            export function update(value) {
            \tlocalStorage.set('best', { score: 12 }, localStorage.LOCATION_GLOBAL);
            \tlocalStorage.set('best', 3);
            \tvar global = localStorage.get('best', localStorage.LOCATION_GLOBAL);
            \tvar screen = localStorage.get('best');
            \tvar removed = localStorage.delete('best');
            \treturn (global.score === 12 && screen === 3 && removed === true
            \t\t&& localStorage.get('best') === undefined && localStorage.get('best', localStorage.LOCATION_GLOBAL).score === 12) ? 0.25 : 0.75;
            }
            """)
        #expect(result == .number(0.25), "\(String(describing: result)); \(engine.diagnostics)")
        // clear() without a location clears LOCATION_SCREEN only, the reference's default.
        let cleared = try Self.value(engine, """
            'use strict';
            export function update(value) {
            \tlocalStorage.set('best', 7, localStorage.LOCATION_GLOBAL);
            \tlocalStorage.set('round', 2);
            \tlocalStorage.clear();
            \tvar kept = localStorage.get('best', localStorage.LOCATION_GLOBAL) === 7 && localStorage.get('round') === undefined;
            \tlocalStorage.clear(localStorage.LOCATION_GLOBAL);
            \treturn (kept && localStorage.get('best', localStorage.LOCATION_GLOBAL) === undefined) ? 0.25 : 0.75;
            }
            """)
        #expect(cleared == .number(0.25), "\(String(describing: cleared)); \(engine.diagnostics)")
    }
}

// MARK: - Textures

@Suite(.serialized) struct TextureCaseTests {
    private static let plateFragment = """
        // Written for the Driftglass tests. Not Wallpaper Engine content.
        uniform sampler2D g_Texture0;
        varying vec2 v_TexCoord;
        void main() {
        \tgl_FragColor = texSample2D(g_Texture0, v_TexCoord);
        }
        """

    /// A `usertextures` entry names a user property; without a value the material's own texture
    /// of that slot is drawn and nothing is an issue; with a value, the texture it names is.
    @Test func aUserTextureWithoutAValueDrawsTheMaterialsTexture() throws {
        let root = try Handmade.scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        var files = Handmade.flatScene(shader: "dg_plate", textures: #"["dg_red"]"#, userTextures: #"["custombackground"]"#)
        files["project.json"] = """
            { "title": "Driftglass test item", "type": "scene", "file": "scene.json",
              "general": { "properties": { "custombackground": { "order": 1, "text": "Background", "type": "scenetexture", "value": "" } } } }
            """
        files["shaders/dg_plate.vert"] = Handmade.flatVertex
        files["shaders/dg_plate.frag"] = Self.plateFragment
        let item = try Handmade.item(in: root, "dg-usertexture", files: files, data: [
            "materials/dg_red.tex": Handmade.tex(width: 4, height: 4, images: [Handmade.solid(255, 0, 0, width: 4, height: 4)]),
            "materials/dg_blue.tex": Handmade.tex(width: 4, height: 4, images: [Handmade.solid(0, 0, 255, width: 4, height: 4)]),
        ])
        let renderer = try Handmade.renderer(item)
        let report = renderer.loadReport
        #expect(report.issues.isEmpty, "\(report.issues)")
        #expect(report.notes.contains { $0.contains("user texture custombackground has no value") }, "\(report.notes)")
        let frame = try renderer.renderOffscreen(width: 1280, height: 720, time: 0.5)
        #expect(Handmade.close(Handmade.pixel(frame, x: 640, y: 360), [255, 0, 0, 255]), "\(Handmade.pixel(frame, x: 640, y: 360))")

        let chosen = try Handmade.renderer(item, overrides: ["custombackground": .string("dg_blue")])
        #expect(chosen.loadReport.issues.isEmpty, "\(chosen.loadReport.issues)")
        let blue = try chosen.renderOffscreen(width: 1280, height: 720, time: 0.5)
        #expect(Handmade.close(Handmade.pixel(blue, x: 640, y: 360), [0, 0, 255, 255]), "\(Handmade.pixel(blue, x: 640, y: 360))")
    }

    /// A solid layer whose material has a small texture and an empty user texture (a "custom
    /// background" the user has not chosen) covers the size its object gives, not the size of
    /// that texture.
    @Test func aSolidLayerWithATextureIsTheSizeOfItsObject() throws {
        let root = try Handmade.scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let item = try Handmade.item(in: root, "dg-solid", files: [
            "project.json": """
                { "title": "Driftglass test item", "type": "scene", "file": "scene.json",
                  "general": { "properties": { "dgbackground": { "order": 1, "text": "Background", "type": "scenetexture", "value": "" } } } }
                """,
            "scene.json": """
                { "general": { "orthogonalprojection": { "width": 1280, "height": 720 }, "clearcolor": "0 0 1" },
                  "objects": [ { "id": 7, "name": "backdrop", "image": "models/dg_solid.json", "origin": "640 360 0",
                                 "scale": "1 1 1", "angles": "0 0 0", "size": "1280 720", "solid": true,
                                 "instance": { "textures": [ "dg_red" ], "usertextures": [ "dgbackground" ] } } ], "version": 1 }
                """,
            "models/dg_solid.json": #"{ "material": "materials/dg_solid.json", "solidlayer": true }"#,
            "materials/dg_solid.json": #"{ "passes": [ { "shader": "dg_plate", "blending": "normal", "cullmode": "nocull", "depthtest": "disabled", "depthwrite": "disabled", "textures": [ "dg_grey" ] } ] }"#,
            "shaders/dg_plate.vert": Handmade.flatVertex,
            "shaders/dg_plate.frag": Self.plateFragment,
        ], data: [
            "materials/dg_red.tex": Handmade.tex(width: 4, height: 4, images: [Handmade.solid(255, 0, 0, width: 4, height: 4)]),
            "materials/dg_grey.tex": Handmade.tex(width: 4, height: 4, images: [Handmade.solid(128, 128, 128, width: 4, height: 4)]),
        ])
        let renderer = try Handmade.renderer(item)
        let frame = try renderer.renderOffscreen(width: 1280, height: 720, time: 0.5)
        #expect(renderer.loadReport.issues.isEmpty, "\(renderer.loadReport.issues)")
        for (x, y) in [(40, 40), (640, 360), (1240, 680)] {
            #expect(Handmade.close(Handmade.pixel(frame, x: x, y: y), [255, 0, 0, 255]), "(\(x), \(y)): \(Handmade.pixel(frame, x: x, y: y))")
        }
    }

    /// A texture with many large images (an animated sheet): only its first image is drawn,
    /// so only that one is decoded, and the texture is no longer lost to the decoder's limit.
    @Test func aSheetOfManyLargeImagesIsDrawnFromItsFirstImage() throws {
        let root = try Handmade.scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let width = 4096, height = 2048          // 32 MiB per image; nine of them pass 256 MiB
        let first = Handmade.solid(0, 255, 0, width: width, height: height)
        let rest = Data(count: width * height * 4)
        var files = Handmade.flatScene(shader: "dg_plate", textures: #"["dg_sheet"]"#)
        files["project.json"] = Handmade.project
        files["shaders/dg_plate.vert"] = Handmade.flatVertex
        files["shaders/dg_plate.frag"] = Self.plateFragment
        let item = try Handmade.item(in: root, "dg-sheet", files: files, data: [
            "materials/dg_sheet.tex": Handmade.tex(width: width, height: height, images: [first] + Array(repeating: rest, count: 8), lz4: true),
        ])
        let renderer = try Handmade.renderer(item)
        #expect(renderer.loadReport.issues.isEmpty, "\(renderer.loadReport.issues)")
        let frame = try renderer.renderOffscreen(width: 1280, height: 720, time: 0.5)
        #expect(Handmade.close(Handmade.pixel(frame, x: 640, y: 360), [0, 255, 0, 255]), "\(Handmade.pixel(frame, x: 640, y: 360))")
    }

    /// A GPU texture keeps the description of its source (sizes, frames), not a second copy of
    /// its pixels in memory.
    @Test func anUploadedTextureKeepsNoCopyOfItsPixels() throws {
        let data = Handmade.tex(width: 8, height: 4, images: [Handmade.solid(1, 2, 3, width: 8, height: 4), Handmade.solid(4, 5, 6, width: 8, height: 4)])
        let texture = try WETexture.decode(data, imageLimit: 1)
        #expect(texture.images.count == 1 && texture.images[0][0].data.count == 8 * 4 * 4)
        let kept = texture.withoutPixels()
        #expect(kept.width == 8 && kept.height == 4 && kept.resolution == texture.resolution && kept.frames.count == texture.frames.count)
        #expect(kept.images.allSatisfy { $0.allSatisfy { $0.data.isEmpty } })
        #expect(try WETexture.decode(data).images.count == 2, "without a limit every image is decoded, as before")
    }

    /// A `.tex` that holds text (texture settings where the picture should be) is named once,
    /// with what the file is, and the scene is drawn without it.
    @Test func aTextureThatIsNoTextureIsNamedOnceWithTheReason() throws {
        let root = try Handmade.scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        var files = Handmade.flatScene(shader: "dg_plate", textures: #"["dg_settings"]"#)
        files["project.json"] = Handmade.project
        files["shaders/dg_plate.vert"] = Handmade.flatVertex
        files["shaders/dg_plate.frag"] = Self.plateFragment
        files["materials/dg_settings.tex"] = "{\r\n\t\"format\" : \"rgba8888\"\r\n}"
        let item = try Handmade.item(in: root, "dg-textex", files: files)
        let issues = try Handmade.renderer(item).loadReport.issues
        #expect(issues.count == 1, "\(issues)")
        #expect(issues.first?.message.contains("texture could not be decoded: dg_settings (not a Wallpaper Engine texture") == true, "\(issues)")
    }
}

// MARK: - Items

@Suite struct ItemLayoutTests {
    /// The editor's GIF template writes `gifscene.json` into `gifscene.pkg`: the package is
    /// named after the scene file.
    @Test func thePackageIsNamedAfterTheSceneFile() throws {
        let root = try Handmade.scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let item = try Handmade.item(in: root, "dg-gifscene", files: [
            "project.json": #"{ "title": "Driftglass test item", "type": "scene", "file": "gifscene.json" }"#,
        ], data: [
            "gifscene.pkg": Handmade.pkg([("gifscene.json", Data(#"{ "general": { "orthogonalprojection": { "width": 640, "height": 360 } }, "objects": [] }"#.utf8))]),
        ])
        let project = try WEProject.load(directory: item)
        #expect(project.packageURL?.lastPathComponent == "gifscene.pkg")
        let locator = try AssetLocator(project: project, assetsDirectories: [], fallbackDirectory: nil)
        #expect(locator.json("gifscene.json")?["general"]["orthogonalprojection"]["width"].int == 640)
    }

    @Test func aSceneOfModelsNamesThem() throws {
        let root = try Handmade.scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let item = try Handmade.item(in: root, "dg-models", files: [
            "project.json": Handmade.project,
            "scene.json": #"{ "objects": [ { "id": 4, "name": "pod", "model": "models/dg_pod.mdl", "origin": "0 0 0" } ] }"#,
        ])
        let report = try Handmade.renderer(item).loadReport
        #expect(report.drawableObjects == 0)
        #expect(report.issues.contains { $0.kind == .model && $0.objectID == 4 && $0.message.contains("model not drawn: models/dg_pod.mdl") },
                "\(report.issues)")
    }
}
