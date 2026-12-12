import Foundation
import SceneHostKit
import Testing

/// Increment 10, the owner's library on the engines (docs/02-architecture.md, "Increment 10
/// contract"): the constructs his scenes use that the engine got wrong, each in a scene written
/// here by hand (nothing comes from Wallpaper Engine or from his wallpapers).
///
/// - a sprite sheet of several large pictures is held two pictures at a time (engine patch 0021);
///   two layers that show it at different pictures keep what each asks for (patch 0029);
/// - a `.tex` that holds JSON text, and any picture that cannot be loaded, leave the scene drawn
///   without it and are named once (patch 0022);
/// - a fragment shader reads a varying only its vertex shader declares (patch 0023);
/// - a local array declared without a size takes the size of what it copies (patch 0024);
/// - a material constant that names no uniform is no error, also for a layer a script makes
///   (patch 0025);
/// - the map-sequence initializers' `bounds` are two numbers, and they take effect (patch 0026);
/// - `createLayer` finds a model of the item its script names without an error on the way, and
///   names a model that is nowhere once (patch 0027);
/// - a rope fed faster than the frame rate shows its texture over every piece (patch 0028).
@Suite(.serialized) struct WMIncrementTenTests {
    static let middle = (640, 360)

    // MARK: Writing a scene

    /// A scene item in the scratch directory: `project.json`, `scene.json` (a canvas of
    /// 1280 x 720, no bloom) and the files given.
    private func scene(_ name: String, in session: WMSession, objects: [[String: Any]],
                       files: [String: Data]) throws -> URL {
        let item = session.scratch.appendingPathComponent(name, isDirectory: true)
        let project: [String: Any] = ["title": "Driftglass test scene (written for the tests, not Wallpaper Engine content)",
                                      "type": "scene", "file": "scene.json"]
        let scene: [String: Any] = [
            "camera": ["center": "0 0 -1", "eye": "0 0 0", "up": "0 1 0"],
            "general": ["orthogonalprojection": ["width": 1280, "height": 720], "clearcolor": "0.05 0.05 0.08", "bloom": false],
            "objects": objects, "version": 1,
        ]
        var all = files
        all["project.json"] = try JSONSerialization.data(withJSONObject: project)
        all["scene.json"] = try JSONSerialization.data(withJSONObject: scene)
        for (relative, data) in all {
            let file = item.appendingPathComponent(relative)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file)
        }
        return item
    }

    private func text(_ value: String) -> Data { Data(value.utf8) }

    /// A layer over the whole canvas, drawn by `shader`, sampling `textures`.
    private func layer(id: Int, name: String, shader: String, textures: [String] = [], constants: [String: Any] = [:],
                       origin: String = "640 360 0", size: String = "1280 720") throws -> (object: [String: Any], files: [String: Data]) {
        var pass: [String: Any] = ["shader": shader, "blending": "normal", "cullmode": "nocull", "depthtest": "disabled", "depthwrite": "disabled"]
        if !textures.isEmpty { pass["textures"] = textures }
        if !constants.isEmpty { pass["constantshadervalues"] = constants }
        let material = try JSONSerialization.data(withJSONObject: ["passes": [pass]])
        let model = try JSONSerialization.data(withJSONObject: ["material": "materials/\(name).json", "solidlayer": true])
        let object: [String: Any] = ["id": id, "name": name, "image": "models/\(name).json", "origin": origin,
                                     "scale": "1 1 1", "angles": "0 0 0", "size": size]
        return (object, ["materials/\(name).json": material, "models/\(name).json": model])
    }

    static let header = "// Written for the Driftglass tests. Not Wallpaper Engine content.\n"
    static let plainVertex = header + """
        uniform mat4 g_ModelViewProjectionMatrix;
        attribute vec3 a_Position;
        attribute vec2 a_TexCoord;
        varying vec2 v_TexCoord;
        void main() {
        	gl_Position = mul(vec4(a_Position, 1.0), g_ModelViewProjectionMatrix);
        	v_TexCoord = a_TexCoord;
        }
        """

    private func load(_ item: URL, in session: WMSession, width: Int = 1280, height: Int = 720) async throws -> LoadedEvent {
        var parameters = session.parameters("dg-synthetic", width: width, height: height)
        parameters.item = item.path
        return try await session.client.load(parameters)
    }

    /// The newest frame that satisfies `condition`, or the newest frame after `timeout`.
    private func frame(in session: WMSession, timeout: TimeInterval = 15, where condition: @escaping @Sendable (SceneSample) -> Bool) async -> SceneSample? {
        let recorder = session.recorder
        _ = await WMSupport.waitUntil(timeout: timeout) { recorder.samples.last.map(condition) ?? false }
        return recorder.samples.last
    }

    /// Lines of the engine's own log (the host's standard error) that contain `part`.
    private func engineLines(_ session: WMSession, containing part: String) -> [String] {
        session.hostLog.split(whereSeparator: \.isNewline).map(String.init).filter { $0.contains(part) }
    }

    // MARK: Versions

    /// Version 1.1.0 of the host (the release of the increment 12 contract; 1.0.0 from round 3 of increment 11, 0.10.0 until
    /// round 3), patch set 6 of the engine (patches 0021 to 0030).
    @Test func theHostSaysItsVersion() throws {
        let process = Process()
        process.executableURL = WMSupport.host
        process.arguments = ["--version"]
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
        #expect(output == "driftglass-scenehost-wm 1.1.1 (engine wm a27c032+driftglass.6)\n", "\(output)")
    }

    // MARK: Patch 0021: a sprite sheet of large pictures

    /// An LZ4 block (the format `LZ4_decompress_safe` reads) that expands to `count` bytes of the
    /// four-byte `pattern` repeated: four literal bytes, one match at distance four, and twelve
    /// literal bytes at the end (the block's last match must begin at least 12 bytes before its
    /// end, and its last 5 bytes are literals).
    static func lz4Repeating(_ pattern: [UInt8], count: Int) -> Data {
        precondition(pattern.count == 4 && count % 4 == 0 && count >= 32)
        var block = Data()
        let match = count - 4 - 12
        let extra = match - 4
        block.append(UInt8(4 << 4) | UInt8(min(extra, 15)))
        block.append(contentsOf: pattern)
        block.append(contentsOf: [4, 0])
        if extra >= 15 {
            var left = extra - 15
            while left >= 255 { block.append(255); left -= 255 }
            block.append(UInt8(left))
        }
        block.append(UInt8(12 << 4))
        for _ in 0..<3 { block.append(contentsOf: pattern) }
        return block
    }

    /// A TEX container (TEXV0005, TEXI0001, TEXB0003) of `colours.count` pictures of `side` x
    /// `side` RGBA pixels, each one colour, each level LZ4-compressed, and a TEXS0003 table of one
    /// frame per picture of `frameTime` seconds. The layout of the formats library's reader
    /// (Packages/WEKit `TEXImage`).
    static func largeSheet(colours: [[UInt8]], side: Int, frameTime: Float) -> Data {
        var data = Data()
        func stamp(_ text: String) { data.append(contentsOf: Array(text.utf8) + [0]) }
        func int32(_ value: Int32) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        func float32(_ value: Float) { withUnsafeBytes(of: value.bitPattern.littleEndian) { data.append(contentsOf: $0) } }
        let size = Int32(side)
        stamp("TEXV0005"); stamp("TEXI0001")
        int32(0)                    // RGBA8888
        int32(1 | 2 | 4)            // no interpolation, clamped, sprite
        int32(size); int32(size); int32(size); int32(size)
        int32(0)
        stamp("TEXB0003")
        int32(Int32(colours.count)) // pictures
        int32(-1)                   // raw pixels
        for colour in colours {
            let packed = lz4Repeating(colour, count: side * side * 4)
            int32(1)                // levels
            int32(size); int32(size)
            int32(1)                // LZ4
            int32(Int32(side * side * 4))
            int32(Int32(packed.count))
            data.append(packed)
        }
        stamp("TEXS0003")
        int32(Int32(colours.count)); int32(size); int32(size)
        for index in colours.indices {
            int32(Int32(index)); float32(frameTime)
            float32(0); float32(0); float32(Float(side)); float32(0); float32(0); float32(Float(side))
        }
        return data
    }

    /// A sheet of six pictures of 4096 x 4096 (384 MB of textures in all, 2.3 MB of file). Read
    /// whole, its pixels and its textures together took 768 MB while it loaded and the textures
    /// 384 MB for as long as it played (the owner's sheet of four 8192 x 8192 pictures took the
    /// host over the client's limit of 1536 MB). Now two pictures at a time are textures and the
    /// next is decoded while one is shown: every picture still comes on the screen, in order.
    @Test func aSpriteSheetOfLargePicturesIsHeldTwoPicturesAtATime() async throws {
        let colours: [[UInt8]] = [[255, 0, 0, 255], [0, 255, 0, 255], [0, 0, 255, 255], [255, 255, 0, 255], [255, 0, 255, 255], [0, 255, 255, 255]]
        let limit: UInt64 = 640 << 20
        try await withWMHost(points: [Self.middle], arguments: ["--every-frame"], configure: { $0.footprintLimit = limit }) { session in
            let (object, files) = try layer(id: 10, name: "wm_sheet", shader: "wm_sheet", textures: ["wm_sheet"])
            var all = files
            all["materials/wm_sheet.tex"] = Self.largeSheet(colours: colours, side: 4096, frameTime: 0.4)
            all["shaders/wm_sheet.vert"] = text(Self.plainVertex)
            all["shaders/wm_sheet.frag"] = text(Self.header + """
                uniform sampler2D g_Texture0;
                varying vec2 v_TexCoord;
                void main() {
                	gl_FragColor = vec4(texSample2D(g_Texture0, v_TexCoord).rgb, 1.0);
                }
                """)
            let item = try scene("wm-large-sheet", in: session, objects: [object], files: all)
            let loaded = try await load(item, in: session, width: 640, height: 360)
            #expect(loaded.ok && loaded.layersBuilt == 1 && loaded.issues.isEmpty, "\(loaded)")
            // Every picture comes on the screen, in the order of the frames.
            var seen: [PixelRGBA] = []
            let deadline = Date().addingTimeInterval(8)
            session.recorder.setPoints([(320, 180)])
            while Date() < deadline, seen.count < 2 * colours.count {
                if let pixel = session.recorder.samples.last?.pixels.first, pixel != seen.last,
                   colours.contains(where: { PixelRGBA($0[0], $0[1], $0[2]) == pixel }) {
                    seen.append(pixel)
                }
                try await Task.sleep(nanoseconds: 20_000_000)
            }
            let expected = colours.map { PixelRGBA($0[0], $0[1], $0[2]) }
            #expect(Set(seen.map { [$0.red, $0.green, $0.blue] }).count == colours.count, "every picture of the sheet is shown: \(seen)")
            for (index, pixel) in seen.enumerated().dropFirst() {
                let before = try #require(expected.firstIndex(of: seen[index - 1])), now = try #require(expected.firstIndex(of: pixel))
                #expect(now == (before + 1) % expected.count, "picture \(now) after picture \(before): \(seen)")
            }
            // Within the memory of two pictures (64 MB each) and the decode of a third.
            let stats = session.recorder.stats.filter(\.loaded)
            #expect(!stats.isEmpty, "no stats line")
            let most = stats.map(\.footprint).max() ?? 0
            #expect(most < 320 << 20, "the host's footprint reached \(most >> 20) MB; held whole the sheet alone is 384 MB")
            #expect(session.recorder.exit == nil, "\(String(describing: session.recorder.exit))")
            #expect(engineLines(session, containing: "two at a time are textures").count == 1, "\(session.hostLog.suffix(2000))")
        }
    }

    /// Two layers show one streamed sheet (eight pictures of 4096 x 4096, 512 MB held whole) at
    /// different pictures: the left one plays it, the right one's script sets its animation to
    /// picture 2 and pauses it (`getTextureAnimation().setFrame(2)`, `pause()`). Until patch 0029
    /// the sheet kept the two pictures of whichever draw asked last, so each layer let the other's
    /// go and both were decoded again on the render thread on every frame (a review measured 92 %
    /// of a core, and more memory than the whole sheet, with pictures of 6144 x 6144). Now each
    /// draw keeps what it asks for: the host's processor time while both play stays that of a
    /// picture decoded each 0.4 s, and its footprint below the whole sheet.
    @Test func twoLayersShowingOneStreamedSheetAtDifferentPicturesDoNotDecodeItAgainEveryFrame() async throws {
        let colours: [[UInt8]] = [[255, 0, 0, 255], [0, 255, 0, 255], [0, 0, 255, 255], [255, 255, 0, 255],
                                  [255, 0, 255, 255], [0, 255, 255, 255], [255, 255, 255, 255], [128, 128, 128, 255]]
        let limit: UInt64 = 768 << 20
        try await withWMHost(points: [(160, 180), (480, 180)], arguments: ["--every-frame"], configure: { $0.footprintLimit = limit }) { session in
            let left = try layer(id: 10, name: "wm_sheet_left", shader: "wm_sheet", textures: ["wm_shared_sheet"], origin: "320 360 0", size: "640 720")
            var right = try layer(id: 20, name: "wm_sheet_right", shader: "wm_sheet", textures: ["wm_shared_sheet"], origin: "960 360 0", size: "640 720")
            right.object["alpha"] = ["value": 1, "script": """
                'use strict';
                let done = false;
                export function update(value) {
                	if (!done) {
                		const animation = thisLayer.getTextureAnimation();
                		if (animation) { animation.setFrame(2); animation.pause(); done = true; }
                	}
                	return value;
                }
                """]
            var files = left.files.merging(right.files) { first, _ in first }
            files["materials/wm_shared_sheet.tex"] = Self.largeSheet(colours: colours, side: 4096, frameTime: 0.4)
            files["shaders/wm_sheet.vert"] = text(Self.plainVertex)
            files["shaders/wm_sheet.frag"] = text(Self.header + """
                uniform sampler2D g_Texture0;
                varying vec2 v_TexCoord;
                void main() {
                	gl_FragColor = vec4(texSample2D(g_Texture0, v_TexCoord).rgb, 1.0);
                }
                """)
            let item = try scene("wm-shared-sheet", in: session, objects: [left.object, right.object], files: files)
            let loaded = try await load(item, in: session, width: 640, height: 360)
            #expect(loaded.ok && loaded.layersBuilt == 2 && loaded.issues.isEmpty, "\(loaded)")
            let blue = PixelRGBA(0, 0, 255)
            _ = try #require(await frame(in: session) { $0.pixels[1] == blue }, "the right layer shows picture 2")
            try await Task.sleep(nanoseconds: 1_000_000_000)
            let pid = try #require(session.client.hostPID)
            let before = try #require(ProcessMetrics.usage(pid: pid))
            let started = ProcessInfo.processInfo.systemUptime
            session.recorder.clear()
            try await Task.sleep(nanoseconds: 4_000_000_000)
            let after = try #require(ProcessMetrics.usage(pid: pid))
            let share = (after.cpuSeconds - before.cpuSeconds) / (ProcessInfo.processInfo.systemUptime - started)
            let samples = session.recorder.samples
            let palette = colours.map { PixelRGBA($0[0], $0[1], $0[2]) }
            let shownLeft = Set(samples.compactMap { sample in palette.firstIndex(of: sample.pixels[0]) })
            let most = session.recorder.stats.filter(\.loaded).map(\.footprint).max() ?? 0
            print("MEASURED twoLayersOneStreamedSheet: \(Int(share * 100)) % of a core over 4 s, \(samples.count) frames, highest footprint \(most >> 20) MB, left showed pictures \(shownLeft.sorted())")
            #expect(samples.count >= 60, "frames in 4 s: \(samples.count)")
            #expect(samples.allSatisfy { $0.pixels[1] == blue }, "the right layer stays on picture 2: \(Set(samples.map { [$0.pixels[1].red, $0.pixels[1].green, $0.pixels[1].blue] }))")
            #expect(shownLeft.count >= 4, "the left layer plays the sheet: pictures \(shownLeft.sorted())")
            #expect(share < 0.4, "the host used \(Int(share * 100)) % of a core while two layers showed the sheet")
            #expect(most > 0 && most < 480 << 20, "the host's footprint reached \(most >> 20) MB; held whole the sheet alone is 512 MB")
            #expect(session.recorder.exit == nil, "\(String(describing: session.recorder.exit))")
        }
    }

    // MARK: Patch 0022: a picture that cannot be loaded

    /// A `.tex` file that holds JSON text (a texture's import settings saved under the
    /// container's name) has no pixels. The scene is drawn without it: the layer's slot reads
    /// transparent black, the other layer is drawn as authored, and the texture is named once.
    /// Until this patch the whole load failed ("an image a layer needs could not be loaded").
    @Test func aTexFileThatHoldsJSONTextLeavesTheSceneDrawnWithoutIt() async throws {
        try await withWMHost(points: [(320, 360), (960, 360)]) { session in
            let broken = try layer(id: 10, name: "wm_settings", shader: "wm_show", textures: ["wm_settings"], origin: "320 360 0", size: "640 720")
            let good = try layer(id: 20, name: "wm_green", shader: "wm_green", origin: "960 360 0", size: "640 720")
            var files = broken.files.merging(good.files) { first, _ in first }
            files["materials/wm_settings.tex"] = text(#"{"format": "r8", "clampuvs": true}"# + "\n")
            files["shaders/wm_show.vert"] = text(Self.plainVertex)
            files["shaders/wm_show.frag"] = text(Self.header + """
                uniform sampler2D g_Texture0;
                varying vec2 v_TexCoord;
                void main() {
                	vec4 picture = texSample2D(g_Texture0, v_TexCoord);
                	gl_FragColor = vec4(picture.r, picture.a, 1.0, 1.0);
                }
                """)
            files["shaders/wm_green.vert"] = text(Self.plainVertex)
            files["shaders/wm_green.frag"] = text(Self.header + "varying vec2 v_TexCoord;\nvoid main() {\n\tgl_FragColor = vec4(0.0, 1.0, 0.0, 1.0);\n}\n")
            let item = try scene("wm-tex-json", in: session, objects: [broken.object, good.object], files: files)
            let loaded = try await load(item, in: session)
            #expect(loaded.ok && loaded.layersBuilt == 2, "\(loaded)")
            let textures = loaded.issues.filter { $0.kind == "texture" }
            #expect(textures.count == 1 && textures.first?.message.hasPrefix("texture not loaded: wm_settings") == true, "\(loaded.issues)")
            #expect(loaded.diagnostics.contains { $0.contains("import settings (JSON text)") }, "\(loaded.diagnostics)")
            let sample = try #require(await frame(in: session) { $0.pixels[1] == PixelRGBA(0, 255, 0) })
            #expect(sample.pixels[0] == PixelRGBA(0, 0, 255), "the slot reads transparent black: \(sample.pixels[0])")
            #expect(sample.pixels[1] == PixelRGBA(0, 255, 0), "the other layer: \(sample.pixels[1])")
            #expect(engineLines(session, containing: "texture not loaded: wm_settings").count == 1, "named once")
        }
    }

    // MARK: Patch 0023: a varying only the vertex shader declares

    /// The fragment shader reads `v_Bounds`, which only its vertex shader declares (Wallpaper
    /// Engine gives both stages one set of varyings). It was "Unknown variable: v_Bounds" and the
    /// layer was drawn with the engine's fallback shader.
    @Test func aFragmentShaderReadsAVaryingOnlyItsVertexShaderDeclares() async throws {
        try await withWMHost(points: [Self.middle]) { session in
            let (object, files) = try layer(id: 10, name: "wm_bounds", shader: "wm_bounds")
            var all = files
            all["shaders/wm_bounds.vert"] = text(Self.header + """
                uniform mat4 g_ModelViewProjectionMatrix;
                attribute vec3 a_Position;
                attribute vec2 a_TexCoord;
                varying vec2 v_TexCoord;
                varying vec2 v_Bounds;
                void main() {
                	gl_Position = mul(vec4(a_Position, 1.0), g_ModelViewProjectionMatrix);
                	v_TexCoord = a_TexCoord;
                	v_Bounds.x = 0.25;
                	v_Bounds.y = 0.75;
                }
                """)
            all["shaders/wm_bounds.frag"] = text(Self.header + """
                varying vec2 v_TexCoord;
                void main() {
                	float offset = saturate((0.5 - v_Bounds.x) * v_Bounds.y);
                	gl_FragColor = vec4(v_Bounds.x, v_Bounds.y, offset, 1.0);
                }
                """)
            let item = try scene("wm-vertex-varying", in: session, objects: [object], files: all)
            let loaded = try await load(item, in: session)
            #expect(loaded.ok && loaded.issues.isEmpty, "\(loaded.issues)")
            let want = PixelRGBA(64, 191, 48)
            let sample = try #require(await frame(in: session) { $0.pixels[0].isClose(to: want, tolerance: 1) })
            #expect(sample.pixels[0].isClose(to: want, tolerance: 1), "\(sample.pixels[0])")
        }
    }

    // MARK: Patch 0024: a local array without a size

    /// `float bands[] = g_AudioSpectrum16Left;` copies a uniform array into a local one declared
    /// without a size, and `float w[] = {...}` sizes one by its list. naga made an array of no
    /// fixed size of each ("has a type that can't be stored in a local variable"), and the layer
    /// was drawn with the fallback shader.
    @Test func aLocalArrayWithoutASizeTakesTheSizeOfWhatItCopies() async throws {
        try await withWMHost(points: [Self.middle]) { session in
            let (object, files) = try layer(id: 10, name: "wm_bands", shader: "wm_bands")
            var all = files
            all["shaders/wm_bands.vert"] = text(Self.plainVertex)
            all["shaders/wm_bands.frag"] = text(Self.header + """
                uniform float g_AudioSpectrum16Left[16];
                varying vec2 v_TexCoord;
                void main() {
                	float bands[] = g_AudioSpectrum16Left;
                	float w[] = {0.25, 0.5, 0.75};
                	uint at = uint(v_TexCoord.x * 15.0);
                	gl_FragColor = vec4(w[2] + bands[at], w[1], w[0], 1.0);
                }
                """)
            let item = try scene("wm-local-array", in: session, objects: [object], files: all)
            let loaded = try await load(item, in: session)
            #expect(loaded.ok && loaded.issues.isEmpty, "\(loaded.issues)")
            // Silence: every band is 0.
            let want = PixelRGBA(191, 128, 64)
            let sample = try #require(await frame(in: session) { $0.pixels[0].isClose(to: want, tolerance: 1) })
            #expect(sample.pixels[0].isClose(to: want, tolerance: 1), "\(sample.pixels[0])")
        }
    }

    // MARK: Patches 0025 and 0027: what a script's createLayer asks for

    /// A script that declares the Workshop item it came from (`export let __workshopId`) makes
    /// a layer of `models/bar.json`, which the item holds as `models/workshop/<id>/bar.json`
    /// (where Wallpaper Engine's editor puts an imported asset); the model's material carries a
    /// constant that names no uniform of its shader (hidden from the editor under another
    /// name). The layer is made and drawn; no file-system error on the way (the plain path is
    /// asked first) and no "not found in glsl". A model that is nowhere is named once, however
    /// often the script asks for it.
    @Test func createLayerFindsTheModelOfTheItemItsScriptNamesAndNamesAMissingOneOnce() async throws {
        try await withWMHost(points: [(900, 220), (200, 600)]) { session in
            let item = try WMSupport.scripted("""
                'use strict';
                export let __workshopId = '123';
                let made = null;
                let asked = 0;
                export function update(value) {
                	if (!made) {
                		made = thisScene.createLayer('models/bar.json');
                		made.origin = new Vec3(900, 500, 0);
                	}
                	if (asked < 3) {
                		asked += 1;
                		try { thisScene.createLayer('models/nowhere.json'); } catch (e) {}
                	}
                	return 0.5;
                }
                """, in: session.scratch, as: "wm-workshop-layer")
            func write(_ value: String, _ relative: String) throws {
                let file = item.appendingPathComponent(relative)
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data(value.utf8).write(to: file)
            }
            try write(#"{ "material": "materials/workshop/123/bar.json", "width": 64, "height": 64 }"#, "models/workshop/123/bar.json")
            try write("""
                { "passes": [ { "shader": "workshop/123/wm_bar", "blending": "normal", "cullmode": "nocull", "depthtest": "disabled", "depthwrite": "disabled",
                    "constantshadervalues": { "Drift 1 X": 0, "Drift 1 Y": 0 } } ] }
                """, "materials/workshop/123/bar.json")
            try write(Self.header + """
                uniform mat4 g_ModelViewProjectionMatrix;
                uniform float g_ScrollX; // {"material":" ","default":0}
                attribute vec3 a_Position;
                attribute vec2 a_TexCoord;
                varying vec2 v_TexCoord;
                void main() {
                	gl_Position = mul(vec4(a_Position, 1.0), g_ModelViewProjectionMatrix);
                	v_TexCoord = a_TexCoord + g_ScrollX;
                }
                """, "shaders/workshop/123/wm_bar.vert")
            try write(Self.header + "varying vec2 v_TexCoord;\nvoid main() {\n\tgl_FragColor = vec4(1.0, 1.0, 0.0, 1.0);\n}\n",
                      "shaders/workshop/123/wm_bar.frag")
            var parameters = session.parameters("dg-synthetic")
            parameters.item = item.path
            let loaded = try await session.client.load(parameters)
            #expect(loaded.ok, "\(loaded.error ?? "")")
            let yellow = PixelRGBA(255, 255, 0)
            let sample = try #require(await frame(in: session) { $0.pixels[0] == yellow })
            #expect(sample.pixels[0] == yellow, "the layer the script made: \(sample.pixels[0])")
            // Let the script ask for the missing model three times.
            _ = try await session.frames(10)
            #expect(engineLines(session, containing: "createLayer: model not found: models/nowhere.json").count == 1,
                    "named once: \(engineLines(session, containing: "nowhere"))")
            let named = loaded.issues.filter { $0.kind == "model" && $0.message.contains("models/nowhere.json") }.count
                + session.recorder.logs.filter { $0.contains("createLayer: model not found: models/nowhere.json") }.count
            #expect(named == 1, "issues \(loaded.issues), log events \(session.recorder.logs)")
            #expect(engineLines(session, containing: "not found \"/assets/models/bar.json\"").isEmpty, "\(engineLines(session, containing: "not found"))")
            #expect(engineLines(session, containing: "not found in glsl").isEmpty, "\(engineLines(session, containing: "glsl"))")
            #expect(engineLines(session, containing: "ignored as an authored leftover").count >= 1)
        }
    }

    // MARK: Patch 0026: the bounds of a map sequence

    /// `mapsequencearoundcontrolpoint` and `mapsequencebetweencontrolpoints` with `"bounds": "0 1"`
    /// (two numbers, as Wallpaper Engine's editor writes them) and with three numbers: neither is
    /// refused with "ReadVec3: ... has the wrong number of elements", and the particles are drawn.
    @Test func theBoundsOfAMapSequenceAreTwoNumbers() async throws {
        try await withWMHost(points: [Self.middle], arguments: ["--every-frame"]) { session in
            func system(_ initializer: [String: Any]) throws -> Data {
                try JSONSerialization.data(withJSONObject: [
                    "emitter": [["id": 1, "name": "boxrandom", "distancemax": "0 0 0", "distancemin": "0 0 0", "origin": "0 0 0", "rate": 50]],
                    "initializer": [["id": 2, "name": "lifetimerandom", "min": 1000, "max": 1000],
                                    ["id": 3, "name": "sizerandom", "min": 300, "max": 300],
                                    ["id": 4, "name": "colorrandom", "min": "255 255 255", "max": "255 255 255"],
                                    initializer],
                    "operator": [["id": 6, "name": "movement", "gravity": "0 0 0"]],
                    "renderer": [["id": 7, "name": "sprite"]],
                    "material": "materials/wm_dot.json", "maxcount": 8, "starttime": 2,
                ] as [String: Any])
            }
            var files: [String: Data] = [:]
            files["particles/around.json"] = try system(["id": 5, "name": "mapsequencearoundcontrolpoint", "bounds": "0 1", "count": 3, "limitbehavior": "repeat"])
            files["particles/between.json"] = try system(["id": 5, "name": "mapsequencebetweencontrolpoints", "bounds": "0 1", "count": 3])
            files["particles/three.json"] = try system(["id": 5, "name": "mapsequencearoundcontrolpoint", "bounds": "0 1 0", "count": 3])
            files["materials/wm_dot.json"] = text(#"{ "passes": [ { "shader": "wm_dot", "blending": "normal", "cullmode": "nocull", "depthtest": "disabled", "depthwrite": "disabled" } ] }"#)
            files["shaders/wm_dot.vert"] = text(try String(contentsOf: WMSupport.fixture("wm-motes").appendingPathComponent("shaders/wm_mote.vert"), encoding: .utf8))
            files["shaders/wm_dot.frag"] = text(Self.header + "void main() {\n\tgl_FragColor = vec4(1.0, 1.0, 1.0, 1.0);\n}\n")
            let objects: [[String: Any]] = ["around", "between", "three"].enumerated().map { index, name in
                ["id": 30 + index, "name": name, "particle": "particles/\(name).json", "origin": "640 360 0", "scale": "1 1 1", "angles": "0 0 0"]
            }
            let item = try scene("wm-map-bounds", in: session, objects: objects, files: files)
            let loaded = try await load(item, in: session)
            #expect(loaded.ok && loaded.layersBuilt == 3, "\(loaded)")
            #expect(!loaded.diagnostics.contains { $0.contains("wrong number of elements") }, "\(loaded.diagnostics)")
            _ = try await session.frames(5)
            #expect(engineLines(session, containing: "wrong number of elements").isEmpty, "\(engineLines(session, containing: "elements"))")
        }
    }

    /// The bounds take effect: `mapsequencebetweencontrolpoints` with `"bounds": "0.5 1"` lays its
    /// five particles on the second half of the line from the object to control point 1 (at
    /// 0.5, 0.625, 0.75, 0.875 and 1 of it), none on the first half. A reader that refused the
    /// two numbers, or always gave 0 and 1, puts them at 0, 0.25, 0.5, 0.75 and 1.
    @Test func aMapSequenceBetweenControlPointsKeepsToItsBounds() async throws {
        // The line runs from x = 240 to x = 1040 at y = 360.
        let firstHalf = [240, 340, 440, 540].map { ($0, 360) }
        let secondHalf = [740, 940].map { ($0, 360) }
        try await withWMHost(points: firstHalf + secondHalf, arguments: ["--every-frame"]) { session in
            var files: [String: Data] = [:]
            files["particles/wm_half.json"] = try JSONSerialization.data(withJSONObject: [
                "controlpoint": [["id": 0, "flags": 0, "offset": "0 0 0"], ["id": 1, "flags": 0, "offset": "800 0 0"]],
                "emitter": [["id": 1, "name": "boxrandom", "distancemax": "0 0 0", "distancemin": "0 0 0", "origin": "0 0 0", "rate": 50]],
                "initializer": [["id": 2, "name": "lifetimerandom", "min": 1000, "max": 1000],
                                ["id": 3, "name": "sizerandom", "min": 24, "max": 24],
                                ["id": 4, "name": "colorrandom", "min": "255 255 255", "max": "255 255 255"],
                                ["id": 5, "name": "mapsequencebetweencontrolpoints", "bounds": "0.5 1", "count": 5]],
                "operator": [["id": 6, "name": "movement", "gravity": "0 0 0"]],
                "renderer": [["id": 7, "name": "sprite"]],
                "material": "materials/wm_dot.json", "maxcount": 5,
            ] as [String: Any])
            files["materials/wm_dot.json"] = text(#"{ "passes": [ { "shader": "wm_dot", "blending": "normal", "cullmode": "nocull", "depthtest": "disabled", "depthwrite": "disabled" } ] }"#)
            files["shaders/wm_dot.vert"] = text(try String(contentsOf: WMSupport.fixture("wm-motes").appendingPathComponent("shaders/wm_mote.vert"), encoding: .utf8))
            files["shaders/wm_dot.frag"] = text(Self.header + "void main() {\n\tgl_FragColor = vec4(1.0, 1.0, 1.0, 1.0);\n}\n")
            let object: [String: Any] = ["id": 50, "name": "half", "particle": "particles/wm_half.json", "origin": "240 360 0",
                                         "scale": "1 1 1", "angles": "0 0 0"]
            let item = try scene("wm-map-half", in: session, objects: [object], files: files)
            let loaded = try await load(item, in: session)
            #expect(loaded.ok && loaded.layersBuilt == 1 && loaded.issues.isEmpty, "\(loaded)")
            _ = try await session.frames(15)
            let samples = try await session.frames(30)
            func white(_ pixel: PixelRGBA) -> Bool { pixel.red > 200 && pixel.green > 200 && pixel.blue > 200 }
            for (index, point) in firstHalf.enumerated() {
                let hits = samples.filter { white($0.pixels[index]) }.count
                #expect(hits == 0, "a particle at x = \(point.0), on the first half of the line, in \(hits) of \(samples.count) frames")
            }
            for (offset, point) in secondHalf.enumerated() {
                let hits = samples.filter { white($0.pixels[firstHalf.count + offset]) }.count
                #expect(hits == samples.count, "the particle at x = \(point.0) is drawn in \(hits) of \(samples.count) frames")
            }
        }
    }

    // MARK: Patch 0028: the measure of a rope's texture

    /// A rope (`uvsmoothing` is on by default) fed by an emitter at 100 a second, a rate above
    /// the frame rate, whose object halves its count (`instanceoverride.count` 0.4): it holds
    /// about 8 particles laid on a line of 800 units by `mapsequencebetweencontrolpoints`. Its
    /// texture coordinate along the rope must stay in 0...1 over every piece, so the whole rope
    /// shows its texture. The engine measured such a rope against frame rate x lifetime (6) as
    /// soon as it held fewer than rate x lifetime (20), which a rope at this rate does nearly
    /// always on uneven frame steps (and always with the count halved): the coordinate then ran
    /// to about -0.5, and with a clamped texture the later pieces of a lightning bolt took its
    /// transparent end (the owner's scene drew a few pieces of a bolt that runs along a blade).
    /// The vertex shader here, written for the test, gives the rope's pieces the coordinate the
    /// way Wallpaper Engine's rope shaders read the record (`1 - along / (length - 1)`); the
    /// fragment shader paints it white inside 0...1 and red outside.
    @Test func aRopeFedFasterThanTheFrameRateShowsItsTextureOverEveryPiece() async throws {
        let line = stride(from: 300, through: 1000, by: 100).map { ($0, 360) }
        try await withWMHost(points: line, arguments: ["--every-frame"]) { session in
            var files: [String: Data] = [:]
            files["particles/wm_bolt.json"] = try JSONSerialization.data(withJSONObject: [
                "controlpoint": [["id": 0, "flags": 0, "offset": "0 0 0"], ["id": 1, "flags": 0, "offset": "800 0 0"]],
                "emitter": [["id": 1, "name": "boxrandom", "distancemax": "0 0 0", "distancemin": "0 0 0", "origin": "0 0 0", "rate": 100]],
                "initializer": [["id": 2, "name": "lifetimerandom", "min": 0.2, "max": 0.2],
                                ["id": 3, "name": "sizerandom", "min": 16, "max": 16],
                                ["id": 4, "name": "colorrandom", "min": "255 255 255", "max": "255 255 255"],
                                ["id": 5, "name": "mapsequencebetweencontrolpoints", "count": 10, "limitbehavior": "mirror"]],
                "operator": [["id": 6, "name": "movement", "gravity": "0 0 0"]],
                "renderer": [["id": 7, "name": "rope", "subdivision": 0]],
                "material": "materials/wm_bolt.json", "maxcount": 64,
            ] as [String: Any])
            files["materials/wm_bolt.json"] = text(#"{ "passes": [ { "shader": "genericparticle", "blending": "normal", "cullmode": "nocull", "depthtest": "disabled", "depthwrite": "disabled" } ] }"#)
            files["shaders/genericropeparticle.vert"] = text(Self.header + """
                uniform mat4 g_ModelViewProjectionMatrix;
                attribute vec4 a_PositionVec4;
                attribute vec4 a_TexCoordVec4;
                attribute vec4 a_TexCoordVec4C1;
                attribute vec4 a_TexCoordVec4C2;
                attribute vec4 a_TexCoordVec4C3;
                attribute vec2 a_TexCoordC4;
                attribute vec4 a_Color;
                varying float v_Along;
                void main() {
                	// A straight band 16 units wide from the piece's start to its end.
                	vec3 start = a_PositionVec4.xyz;
                	vec3 end = a_TexCoordVec4.xyz;
                	vec3 chord = end - start;
                	vec3 side = normalize(vec3(-chord.y, chord.x, 0.0)) * 8.0;
                	vec3 position = mix(start, end, a_TexCoordC4.y) + side * (a_TexCoordC4.x * 2.0 - 1.0);
                	gl_Position = mul(vec4(position, 1.0), g_ModelViewProjectionMatrix);
                	// The record: its length in a_TexCoordVec4.w, the piece's place in a_TexCoordVec4C1.w.
                	float usable = a_TexCoordVec4.w - 1.0;
                	float first = 1.0 - a_TexCoordVec4C1.w / usable;
                	v_Along = mix(first, first - 1.0 / usable, a_TexCoordC4.y);
                }
                """)
            files["shaders/genericropeparticle.frag"] = text(Self.header + """
                varying float v_Along;
                void main() {
                	float inside = step(-0.02, v_Along) * step(v_Along, 1.02);
                	gl_FragColor = vec4(1.0, inside, inside, 1.0);
                }
                """)
            let object: [String: Any] = ["id": 40, "name": "bolt", "particle": "particles/wm_bolt.json", "origin": "240 360 0",
                                         "scale": "1 1 1", "angles": "0 0 0", "instanceoverride": ["id": 41, "count": 0.4]]
            let item = try scene("wm-rope-measure", in: session, objects: [object], files: files)
            let loaded = try await load(item, in: session)
            #expect(loaded.ok && loaded.layersBuilt == 1 && loaded.issues.isEmpty, "\(loaded)")
            _ = try await session.frames(15)
            let samples = try await session.frames(90, timeout: 30)
            let pixels = samples.flatMap(\.pixels)
            let white = pixels.filter { $0.red > 200 && $0.green > 200 && $0.blue > 200 }.count
            let red = pixels.filter { $0.red > 200 && $0.green < 60 && $0.blue < 60 }.count
            #expect(white >= 60, "the rope is drawn along its line: \(white) white of \(pixels.count) samples")
            #expect(red == 0, "\(red) of \(pixels.count) samples on the rope have a texture coordinate outside 0...1 (white: \(white))")
        }
    }
}
