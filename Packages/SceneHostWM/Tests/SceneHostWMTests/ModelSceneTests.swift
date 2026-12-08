import Foundation
import SceneHostKit
import SceneHostWMSupport
import Testing

/// A 3D scene the test writes itself: a camera, a clear colour, and models of a few triangles in
/// the MDL version a test asks for, each with a material and a shader of ours. Nothing here comes
/// from Wallpaper Engine; the layout of a model file is the one `engine/patches/0016` describes.
struct ModelSceneBuilder {
    var folder: URL

    static let header = "// Written for the Driftglass tests. Not Wallpaper Engine content.\n"

    /// The vertex shader every material here uses unless it brings its own: a position through
    /// the model, view and projection matrices.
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

    /// One colour all over, from the material's constant `tint`.
    static let tintFragment = header + """
        varying vec2 v_TexCoord;
        uniform vec3 g_Tint; // {"material":"tint","default":"1 1 1","type":"color"}
        void main() {
        	gl_FragColor = vec4(g_Tint, 1.0);
        }
        """

    /// The colour of the material's constant `tint` with half the coverage: for a material that
    /// blends.
    static let halfFragment = header + """
        varying vec2 v_TexCoord;
        uniform vec3 g_Tint; // {"material":"tint","default":"1 1 1","type":"color"}
        void main() {
        	gl_FragColor = vec4(g_Tint, 0.5);
        }
        """

    func write(_ text: String, to relative: String) throws {
        try write(Data(text.utf8), to: relative)
    }

    func write(_ data: Data, to relative: String) throws {
        let file = folder.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file)
    }

    /// One mesh of a model file: the material names it begins with (one from version 13 on, as
    /// many as the header counts in version 4), its vertices (x, y, z, u, v) and triangles.
    struct Mesh {
        var materials: [String]
        var vertices: [[Float]]
        var triangles: [[UInt16]]
    }

    /// A model file with one mesh in the layout "position, texture coordinate" (flag 9).
    static func model(version: Int, materials: [String], vertices: [[Float]], triangles: [[UInt16]],
                      trailing: [UInt8] = []) -> Data {
        model(version: version, meshes: [Mesh(materials: materials, vertices: vertices, triangles: triangles)], trailing: trailing)
    }

    /// A model file of several meshes, each in the layout "position, texture coordinate".
    ///
    /// Version 4: the header's second word counts the material names every mesh begins with, and
    /// nothing follows the indices of the last mesh. From 15 a mesh states its own layout, from
    /// 17 a bounding box, from 21 a parts header; from 22 a mask count follows the meshes; from
    /// 14 the file ends with a zero.
    static func model(version: Int, meshes: [Mesh], trailing: [UInt8] = []) -> Data {
        var data = Data()
        func bytes<T>(_ value: T) { withUnsafeBytes(of: value) { data.append(contentsOf: $0) } }
        func text(_ value: String) { data.append(contentsOf: Array(value.utf8) + [0]) }
        text(String(format: "MDLV%04d", version))
        bytes(UInt32(9).littleEndian)
        bytes(Int32(version < 13 ? (meshes.first?.materials.count ?? 0) : 1).littleEndian)
        bytes(UInt32(meshes.count).littleEndian)
        for mesh in meshes {
            for name in (version < 13 ? mesh.materials : Array(mesh.materials.prefix(1))) { text(name) }
            bytes(UInt32(0).littleEndian)
            if version >= 17 {
                var low: [Float] = [0, 0, 0], high: [Float] = [0, 0, 0]
                for axis in 0..<3 {
                    let values: [Float] = mesh.vertices.map { $0[axis] }
                    low[axis] = values.min() ?? 0
                    high[axis] = values.max() ?? 0
                }
                for corner in low + high { bytes(corner.bitPattern.littleEndian) }
            }
            if version >= 15 { bytes(UInt32(9).littleEndian) }
            bytes(UInt32(mesh.vertices.count * 20).littleEndian)
            for vertex in mesh.vertices { for value in vertex.prefix(5) { bytes(value.bitPattern.littleEndian) } }
            bytes(UInt32(mesh.triangles.count * 6).littleEndian)
            for triangle in mesh.triangles { for index in triangle { bytes(index.littleEndian) } }
            if version >= 21 { data.append(contentsOf: [0, 0]) }
        }
        if version >= 22 { bytes(UInt32(0).littleEndian) }
        if version >= 14 { data.append(0) }
        data.append(contentsOf: trailing)
        return data
    }

    /// A square of two triangles in the plane z = `depth`, counter-clockwise seen from +z (the
    /// winding of every stock model: the front is where the normal points).
    static func square(halfSide: Float = 1, depth: Float = 0) -> (vertices: [[Float]], triangles: [[UInt16]]) {
        let s = halfSide
        return ([[-s, -s, depth, 0, 1], [s, -s, depth, 1, 1], [s, s, depth, 1, 0], [-s, s, depth, 0, 0]], [[0, 1, 2], [0, 2, 3]])
    }

    /// A material of one pass with the shader `shader` (whose sources must exist) and the
    /// constant `tint`.
    func material(_ name: String, shader: String = "dg_tint", tint: String, extra: String = "") throws {
        try write("""
            { "passes": [ { "shader": "\(shader)", "constantshadervalues": { "tint": "\(tint)" }\(extra) } ] }
            """, to: "materials/\(name).json")
    }

    func shader(_ name: String, vertex: String = ModelSceneBuilder.plainVertex, fragment: String = ModelSceneBuilder.tintFragment) throws {
        try write(vertex, to: "shaders/\(name).vert")
        try write(fragment, to: "shaders/\(name).frag")
    }

    /// `project.json` and the scene file. `general` and `objects` are JSON text as a scene file
    /// has it; the camera looks from (0, 0, 3) at the origin.
    func scene(general: String, objects: String, project: String = #"{ "type": "scene", "file": "scene.json", "title": "model scene" }"#) throws {
        try write(project, to: "project.json")
        try write("""
            {
            	"camera": { "center": "0 0 0", "eye": "0 0 3", "up": "0 1 0" },
            	"general": { \(general) },
            	"objects": [ \(objects) ]
            }
            """, to: "scene.json")
    }
}

/// Increment 5, second half of "Scenes" (docs/02-architecture.md): the model scenes. What the
/// stock 3D scenes of Wallpaper Engine needed, each on a scene the test writes itself:
///
/// - a scene that names no orthogonal projection is a 3D scene (engine patch 0014);
/// - an object without an id is an object (0015);
/// - MDL version 4 and the skins of a model; versions 14 and 23; an unknown version is an
///   issue (0016);
/// - a uniform declared narrower than its value takes what fits (0017);
/// - a scene that reads the audio spectrum gets silence and is told so;
/// - an object drawn with a gap is an issue of the load report (0018);
/// - the meshes of a model that blend are drawn after its other meshes (0019, from the review);
/// - a model whose vertices are nowhere (not finite numbers) is not built (0020, from the
///   review).
@Suite(.serialized) struct WMModelSceneTests {
    static let clear = PixelRGBA(13, 13, 20)
    static let general = #""clearcolor": "0.05 0.05 0.08", "bloom": false"#
    /// The middle of the picture, two points well inside a square of half side 1 seen from
    /// three units away, and three points beside it.
    static let inside = [(640, 360), (520, 280), (760, 440)]
    static let outside = [(40, 40), (1240, 680), (100, 360)]

    private func builder(_ name: String, in session: WMSession) -> ModelSceneBuilder {
        ModelSceneBuilder(folder: session.scratch.appendingPathComponent(name, isDirectory: true))
    }

    private func parameters(_ builder: ModelSceneBuilder, in session: WMSession) -> LoadParameters {
        var parameters = session.parameters("dg-synthetic")
        parameters.item = builder.folder.path
        return parameters
    }

    /// The newest frame once one is there (a scene in which nothing moves publishes one frame).
    private func picture(in session: WMSession, timeout: TimeInterval = 15) async throws -> SceneSample {
        let recorder = session.recorder
        let arrived = await WMSupport.waitUntil(timeout: timeout) { !recorder.samples.isEmpty }
        try #require(arrived, "no frame within \(timeout) s; host: \(String(describing: recorder.exit)); errors: \(recorder.errors)")
        return try #require(recorder.samples.last)
    }

    private func expect(_ sample: SceneSample, inside colour: PixelRGBA, _ note: String) {
        for index in 0..<3 {
            #expect(sample.pixels[index].isClose(to: colour, tolerance: 1), "\(note): inside point \(index) is \(sample.pixels[index]), not \(colour)")
        }
        for index in 3..<6 {
            #expect(sample.pixels[index].isClose(to: Self.clear, tolerance: 1), "\(note): the point \(index - 3) beside the model is \(sample.pixels[index]), not the clear colour")
        }
    }

    // MARK: The camera of a scene that names no orthogonal projection

    @Test func aSceneThatNamesNoOrthogonalProjectionIsSeenThroughItsCamera() async throws {
        try await withWMHost(points: Self.inside + Self.outside) { session in
            let square = ModelSceneBuilder.square()
            for (name, general) in [("wm-model-plain", Self.general), ("wm-model-null", Self.general + #", "orthogonalprojection": null"#)] {
                let scene = builder(name, in: session)
                try scene.shader("dg_tint")
                try scene.material("green", tint: "0 1 0")
                try scene.write(ModelSceneBuilder.model(version: 14, materials: ["materials/green.json"], vertices: square.vertices, triangles: square.triangles),
                                to: "models/square.mdl")
                try scene.scene(general: general, objects: #"{ "id": 5, "name": "square", "model": "models/square.mdl", "origin": "0 0 0", "scale": "1 1 1", "angles": "0 0 0" }"#)
                session.recorder.clear()
                let loaded = try await session.client.load(parameters(scene, in: session))
                #expect(loaded.ok && loaded.drawableObjects == 1 && loaded.layersBuilt == 1, "\(name): \(loaded)")
                #expect(loaded.issues.isEmpty, "\(name): \(loaded.issues)")
                // Seen from three units away with the default lens, the square of two units fills
                // the middle of the picture. Read as a canvas of 1920 by 1080 pixels it would be
                // two pixels wide.
                expect(try await picture(in: session), inside: PixelRGBA(0, 255, 0), name)
            }
        }
    }

    @Test func theNearerOfTwoModelsHidesTheOtherWhateverTheirOrder() async throws {
        try await withWMHost(points: Self.inside + Self.outside) { session in
            // A red square in front (z = 0.5) and a larger blue one behind it (z = -1), listed
            // front first and back first: depth decides, not the order of the list.
            for (name, order) in [("wm-depth-a", ["front", "back"]), ("wm-depth-b", ["back", "front"])] {
                let scene = builder(name, in: session)
                try scene.shader("dg_tint")
                try scene.material("red", tint: "1 0 0")
                try scene.material("blue", tint: "0 0 1")
                let front = ModelSceneBuilder.square(halfSide: 1, depth: 0.5), back = ModelSceneBuilder.square(halfSide: 30, depth: -1)
                try scene.write(ModelSceneBuilder.model(version: 14, materials: ["materials/red.json"], vertices: front.vertices, triangles: front.triangles), to: "models/front.mdl")
                try scene.write(ModelSceneBuilder.model(version: 14, materials: ["materials/blue.json"], vertices: back.vertices, triangles: back.triangles), to: "models/back.mdl")
                let objects = order.enumerated().map { #"{ "id": \#($0.offset + 1), "name": "\#($0.element)", "model": "models/\#($0.element).mdl" }"# }.joined(separator: ", ")
                try scene.scene(general: Self.general, objects: objects)
                session.recorder.clear()
                let loaded = try await session.client.load(parameters(scene, in: session))
                #expect(loaded.ok && loaded.layersBuilt == 2, "\(name): \(loaded)")
                let sample = try await picture(in: session)
                #expect(sample.pixels[0].isClose(to: PixelRGBA(255, 0, 0), tolerance: 1), "\(name): the front square in the middle: \(sample.pixels[0])")
                #expect(sample.pixels[3].isClose(to: PixelRGBA(0, 0, 255), tolerance: 1), "\(name): the back square in the corner: \(sample.pixels[3])")
            }
        }
    }

    /// Review of increment 5: a scene file without a `general` block at all read as a canvas of
    /// 1920 by 1080 again (patch 0014 reached only a block that lacks the member), and drew a
    /// black picture that loaded "1 of 1, 0 issues".
    @Test func aSceneFileWithoutAGeneralBlockIsSeenThroughItsCameraToo() async throws {
        try await withWMHost(points: Self.inside + Self.outside) { session in
            let scene = builder("wm-model-nogeneral", in: session)
            try scene.shader("dg_tint")
            try scene.material("green", tint: "0 1 0")
            let square = ModelSceneBuilder.square()
            try scene.write(ModelSceneBuilder.model(version: 14, materials: ["materials/green.json"], vertices: square.vertices, triangles: square.triangles),
                            to: "models/square.mdl")
            try scene.write(#"{ "type": "scene", "file": "scene.json", "title": "no general block" }"#, to: "project.json")
            try scene.write("""
                {
                	"camera": { "center": "0 0 0", "eye": "0 0 3", "up": "0 1 0" },
                	"objects": [ { "id": 5, "name": "square", "model": "models/square.mdl" } ]
                }
                """, to: "scene.json")
            let loaded = try await session.client.load(parameters(scene, in: session))
            #expect(loaded.ok && loaded.drawableObjects == 1 && loaded.layersBuilt == 1, "\(loaded)")
            let sample = try await picture(in: session)
            for index in 0..<3 {
                #expect(sample.pixels[index].isClose(to: PixelRGBA(0, 255, 0), tolerance: 1), "inside point \(index): \(sample.pixels[index])")
            }
            for index in 3..<6 {
                #expect(!sample.pixels[index].isClose(to: PixelRGBA(0, 255, 0), tolerance: 40), "beside the model, point \(index - 3): \(sample.pixels[index])")
            }
        }
    }

    /// Review of increment 5: `"orthogonalprojection": false` (or a number, or text) is neither
    /// "no canvas" (null) nor a canvas (an object). The engine assumes the canvas of an object
    /// without a size; the load says that it did.
    @Test func anOrthogonalProjectionThatIsNeitherNullNorAnObjectIsAnIssue() async throws {
        try await withWMHost(points: Self.inside) { session in
            let square = ModelSceneBuilder.square()
            for (name, written, type) in [("wm-ortho-false", "false", "boolean"), ("wm-ortho-number", "7", "number"), ("wm-ortho-text", #""yes""#, "string")] {
                let scene = builder(name, in: session)
                try scene.shader("dg_tint")
                try scene.material("green", tint: "0 1 0")
                try scene.write(ModelSceneBuilder.model(version: 14, materials: ["materials/green.json"], vertices: square.vertices, triangles: square.triangles),
                                to: "models/square.mdl")
                try scene.scene(general: Self.general + #", "orthogonalprojection": \#(written)"#, objects: #"{ "id": 5, "name": "square", "model": "models/square.mdl" }"#)
                session.recorder.clear()
                let loaded = try await session.client.load(parameters(scene, in: session))
                #expect(loaded.ok, "\(name): \(loaded)")
                let said = loaded.issues.filter { $0.message.contains("general.orthogonalprojection is neither null nor an object (\(type))") }
                #expect(said.count == 1, "\(name): \(loaded.issues) \(loaded.diagnostics)")
            }
            // The two forms that are right have no such issue.
            for (name, written) in [("wm-ortho-null", "null"), ("wm-ortho-size", #"{ "width": 1280, "height": 720 }"#)] {
                let scene = builder(name, in: session)
                try scene.shader("dg_tint")
                try scene.material("green", tint: "0 1 0")
                try scene.write(ModelSceneBuilder.model(version: 14, materials: ["materials/green.json"], vertices: square.vertices, triangles: square.triangles),
                                to: "models/square.mdl")
                try scene.scene(general: Self.general + #", "orthogonalprojection": \#(written)"#, objects: #"{ "id": 5, "name": "square", "model": "models/square.mdl" }"#)
                session.recorder.clear()
                let loaded = try await session.client.load(parameters(scene, in: session))
                #expect(loaded.ok && loaded.issues.isEmpty, "\(name): \(loaded.issues)")
            }
        }
    }

    // MARK: The order of a model's meshes

    /// Review of increment 5 (engine patch 0019). The glass of a stock car is the second of six
    /// meshes in its model file and the only one that blends. A draw that blends tests the depth
    /// and writes none, so drawn in the order of the file every opaque mesh behind the glass
    /// painted over it: the car had no window panes. The blended meshes of a model are drawn
    /// after its other meshes.
    @Test func theMeshesOfAModelThatBlendAreDrawnAfterItsOtherMeshes() async throws {
        // The middle, where both squares are; a point on the far square beside the near one.
        try await withWMHost(points: [(640, 360), (300, 360)]) { session in
            // A near square that blends (half coverage) and a larger far square that does not,
            // in one model file, in both orders: the picture is the same.
            let near = ModelSceneBuilder.square(halfSide: 0.5, depth: 0.5), far = ModelSceneBuilder.square(halfSide: 3, depth: -0.5)
            for (blending, tint, middle) in [("translucent", "0 1 0", PixelRGBA(128, 128, 0)), ("additive", "0 0 1", PixelRGBA(255, 0, 128))] {
                for blendedFirst in [true, false] {
                    let name = "wm-order-\(blending)-\(blendedFirst ? "first" : "last")"
                    let scene = builder(name, in: session)
                    try scene.shader("dg_tint")
                    try scene.shader("dg_half", fragment: ModelSceneBuilder.halfFragment)
                    try scene.material("far", tint: "1 0 0")
                    try scene.material("near", shader: "dg_half", tint: tint, extra: #", "blending": "\#(blending)""#)
                    let nearMesh = ModelSceneBuilder.Mesh(materials: ["materials/near.json"], vertices: near.vertices, triangles: near.triangles)
                    let farMesh = ModelSceneBuilder.Mesh(materials: ["materials/far.json"], vertices: far.vertices, triangles: far.triangles)
                    try scene.write(ModelSceneBuilder.model(version: 14, meshes: blendedFirst ? [nearMesh, farMesh] : [farMesh, nearMesh]), to: "models/two.mdl")
                    try scene.scene(general: Self.general, objects: #"{ "id": 1, "name": "two", "model": "models/two.mdl" }"#)
                    session.recorder.clear()
                    let loaded = try await session.client.load(parameters(scene, in: session))
                    #expect(loaded.ok && loaded.layersBuilt == 1 && loaded.issues.isEmpty, "\(name): \(loaded)")
                    let sample = try await picture(in: session)
                    #expect(sample.pixels[0].isClose(to: middle, tolerance: 2), "\(name): the near mesh over the far one in the middle is \(sample.pixels[0]), not \(middle)")
                    #expect(sample.pixels[1].isClose(to: PixelRGBA(255, 0, 0), tolerance: 1), "\(name): the far mesh beside the near one: \(sample.pixels[1])")
                }
            }
        }
    }

    @Test func aBlendedMeshBehindAnOpaqueOneStaysHidden() async throws {
        try await withWMHost(points: [(640, 360), (300, 360)]) { session in
            // The other way round: the mesh that blends is the far one. It is drawn last and
            // still tests the depth, so the near opaque square hides it in the middle.
            let near = ModelSceneBuilder.square(halfSide: 0.5, depth: 0.5), far = ModelSceneBuilder.square(halfSide: 3, depth: -0.5)
            for blendedFirst in [true, false] {
                let name = "wm-order-behind-\(blendedFirst ? "first" : "last")"
                let scene = builder(name, in: session)
                try scene.shader("dg_tint")
                try scene.shader("dg_half", fragment: ModelSceneBuilder.halfFragment)
                try scene.material("near", tint: "1 0 0")
                try scene.material("far", shader: "dg_half", tint: "0 1 0", extra: #", "blending": "translucent""#)
                let nearMesh = ModelSceneBuilder.Mesh(materials: ["materials/near.json"], vertices: near.vertices, triangles: near.triangles)
                let farMesh = ModelSceneBuilder.Mesh(materials: ["materials/far.json"], vertices: far.vertices, triangles: far.triangles)
                try scene.write(ModelSceneBuilder.model(version: 14, meshes: blendedFirst ? [farMesh, nearMesh] : [nearMesh, farMesh]), to: "models/two.mdl")
                try scene.scene(general: Self.general, objects: #"{ "id": 1, "name": "two", "model": "models/two.mdl" }"#)
                session.recorder.clear()
                let loaded = try await session.client.load(parameters(scene, in: session))
                #expect(loaded.ok && loaded.layersBuilt == 1, "\(name): \(loaded)")
                let sample = try await picture(in: session)
                #expect(sample.pixels[0].isClose(to: PixelRGBA(255, 0, 0), tolerance: 1), "\(name): the near opaque mesh in the middle: \(sample.pixels[0])")
                // Half green over the clear colour (13, 13, 20).
                #expect(sample.pixels[1].isClose(to: PixelRGBA(6, 134, 10), tolerance: 2), "\(name): the far blended mesh beside it: \(sample.pixels[1])")
            }
        }
    }

    // MARK: Objects without an id

    @Test func objectsThatStateNoIdAreBuilt() async throws {
        try await withWMHost(points: [(400, 360), (880, 360), (640, 40)]) { session in
            // The way the scene files of Wallpaper Engine's first years are written: an object
            // is a model path and nothing else. Two of them, left and right.
            let scene = builder("wm-model-noid", in: session)
            try scene.shader("dg_tint")
            try scene.material("red", tint: "1 0 0")
            try scene.material("blue", tint: "0 0 1")
            let square = ModelSceneBuilder.square(halfSide: 0.5)
            try scene.write(ModelSceneBuilder.model(version: 14, materials: ["materials/red.json"], vertices: square.vertices, triangles: square.triangles), to: "models/red.mdl")
            try scene.write(ModelSceneBuilder.model(version: 14, materials: ["materials/blue.json"], vertices: square.vertices, triangles: square.triangles), to: "models/blue.mdl")
            try scene.scene(general: Self.general, objects: #"{ "model": "models/red.mdl", "origin": "-0.9 0 0" }, { "model": "models/blue.mdl", "origin": "0.9 0 0" }"#,
                            project: #"{ "file": "scene.json", "title": "old hand-written scene" }"#)
            let loaded = try await session.client.load(parameters(scene, in: session))
            #expect(loaded.ok && loaded.drawableObjects == 2 && loaded.layersBuilt == 2, "\(loaded)")
            #expect(loaded.issues.isEmpty, "\(loaded.issues)")
            let sample = try await picture(in: session)
            #expect(sample.pixels[0].isClose(to: PixelRGBA(255, 0, 0), tolerance: 1), "the left model: \(sample.pixels[0])")
            #expect(sample.pixels[1].isClose(to: PixelRGBA(0, 0, 255), tolerance: 1), "the right model: \(sample.pixels[1])")
            #expect(sample.pixels[2].isClose(to: Self.clear, tolerance: 1), "above them: \(sample.pixels[2])")
        }
    }

    @Test func anObjectWithoutAnIdGetsOneThatNoOtherObjectHas() async throws {
        try await withWMHost(points: [(400, 360), (880, 360)]) { session in
            // One object states the id 1, the other none: both are built and both are drawn.
            let scene = builder("wm-model-mixedid", in: session)
            try scene.shader("dg_tint")
            try scene.material("red", tint: "1 0 0")
            try scene.material("blue", tint: "0 0 1")
            let square = ModelSceneBuilder.square(halfSide: 0.5)
            try scene.write(ModelSceneBuilder.model(version: 14, materials: ["materials/red.json"], vertices: square.vertices, triangles: square.triangles), to: "models/red.mdl")
            try scene.write(ModelSceneBuilder.model(version: 14, materials: ["materials/blue.json"], vertices: square.vertices, triangles: square.triangles), to: "models/blue.mdl")
            try scene.scene(general: Self.general, objects: #"{ "model": "models/red.mdl", "origin": "-0.9 0 0" }, { "id": 1, "model": "models/blue.mdl", "origin": "0.9 0 0" }"#)
            let loaded = try await session.client.load(parameters(scene, in: session))
            #expect(loaded.ok && loaded.drawableObjects == 2 && loaded.layersBuilt == 2, "\(loaded)")
            let sample = try await picture(in: session)
            #expect(sample.pixels[0].isClose(to: PixelRGBA(255, 0, 0), tolerance: 1) && sample.pixels[1].isClose(to: PixelRGBA(0, 0, 255), tolerance: 1), "\(sample.pixels)")
        }
    }

    // MARK: Model versions

    @Test func modelsOfTheVersions4And14And23AreDrawn() async throws {
        try await withWMHost(points: Self.inside + Self.outside) { session in
            let square = ModelSceneBuilder.square()
            for (version, tint, colour) in [(4, "1 0 0", PixelRGBA(255, 0, 0)), (14, "0 1 0", PixelRGBA(0, 255, 0)), (23, "0 0 1", PixelRGBA(0, 0, 255)),
                                            (17, "1 1 0", PixelRGBA(255, 255, 0))] {
                let scene = builder("wm-mdl-\(version)", in: session)
                try scene.shader("dg_tint")
                try scene.material("paint", tint: tint)
                try scene.write(ModelSceneBuilder.model(version: version, materials: ["materials/paint.json"], vertices: square.vertices, triangles: square.triangles),
                                to: "models/square.mdl")
                try scene.scene(general: Self.general, objects: #"{ "id": 1, "name": "square", "model": "models/square.mdl" }"#)
                session.recorder.clear()
                let loaded = try await session.client.load(parameters(scene, in: session))
                #expect(loaded.ok && loaded.layersBuilt == 1, "version \(version): \(loaded)")
                #expect(loaded.issues.isEmpty, "version \(version): \(loaded.issues)")
                expect(try await picture(in: session), inside: colour, "version \(version)")
            }
        }
    }

    @Test func anObjectChoosesAmongTheMaterialsOfAVersion4ModelWithItsSkin() async throws {
        try await withWMHost(points: [(400, 360), (880, 360), (640, 600)]) { session in
            // One model file of version 4 with two material names per mesh; three objects use
            // it: without a skin, with the second, and with one the model does not have.
            let scene = builder("wm-mdl-skins", in: session)
            try scene.shader("dg_tint")
            try scene.material("first", tint: "1 0 0")
            try scene.material("second", tint: "0 0 1")
            let square = ModelSceneBuilder.square(halfSide: 0.4)
            try scene.write(ModelSceneBuilder.model(version: 4, materials: ["materials/first.json", "materials/second.json"],
                                                    vertices: square.vertices, triangles: square.triangles), to: "models/skinned.mdl")
            try scene.scene(general: Self.general, objects: """
                { "model": "models/skinned.mdl", "origin": "-0.9 0 0" },
                { "model": "models/skinned.mdl", "origin": "0.9 0 0", "skin": 1 },
                { "model": "models/skinned.mdl", "origin": "0 -0.95 0", "skin": 7 }
                """)
            let loaded = try await session.client.load(parameters(scene, in: session))
            #expect(loaded.ok && loaded.drawableObjects == 3 && loaded.layersBuilt == 3, "\(loaded)")
            let sample = try await picture(in: session)
            #expect(sample.pixels[0].isClose(to: PixelRGBA(255, 0, 0), tolerance: 1), "no skin named: the first material: \(sample.pixels[0])")
            #expect(sample.pixels[1].isClose(to: PixelRGBA(0, 0, 255), tolerance: 1), "skin 1: the second material: \(sample.pixels[1])")
            #expect(sample.pixels[2].isClose(to: PixelRGBA(255, 0, 0), tolerance: 1), "a skin the model lacks: the first material: \(sample.pixels[2])")
        }
    }

    @Test func aModelVersionTheEngineDoesNotKnowIsAnIssueOfItsObject() async throws {
        try await withWMHost(points: Self.inside) { session in
            let square = ModelSceneBuilder.square()
            // A good model and, beside it, three the engine must refuse by name: a version it
            // was never shown, a version 4 file that goes on after its last mesh, and a version
            // 4 file whose header counts no material.
            let scene = builder("wm-mdl-unknown", in: session)
            try scene.shader("dg_tint")
            try scene.material("green", tint: "0 1 0")
            let names = ["materials/green.json"]
            try scene.write(ModelSceneBuilder.model(version: 14, materials: names, vertices: square.vertices, triangles: square.triangles), to: "models/good.mdl")
            try scene.write(ModelSceneBuilder.model(version: 9, materials: names, vertices: square.vertices, triangles: square.triangles), to: "models/nine.mdl")
            try scene.write(ModelSceneBuilder.model(version: 4, materials: names, vertices: square.vertices, triangles: square.triangles, trailing: Array("MDLS0001".utf8) + [0, 1, 2, 3]),
                            to: "models/tail.mdl")
            try scene.write(ModelSceneBuilder.model(version: 4, materials: [], vertices: square.vertices, triangles: square.triangles), to: "models/nomaterial.mdl")
            try scene.scene(general: Self.general, objects: """
                { "id": 1, "name": "good", "model": "models/good.mdl" },
                { "id": 2, "name": "nine", "model": "models/nine.mdl", "origin": "5 0 0" },
                { "id": 3, "name": "tail", "model": "models/tail.mdl", "origin": "5 0 0" },
                { "id": 4, "name": "nomaterial", "model": "models/nomaterial.mdl", "origin": "5 0 0" }
                """)
            let loaded = try await session.client.load(parameters(scene, in: session))
            #expect(loaded.ok && loaded.drawableObjects == 4 && loaded.layersBuilt == 1, "\(loaded)")
            let nine = loaded.issues.first { $0.object == 2 }
            #expect(nine?.kind == "model" && nine?.message.contains("unsupported MDL version 9") == true, "\(loaded.issues)")
            let tail = loaded.issues.first { $0.object == 3 }
            #expect(tail?.message.contains("after its last mesh") == true, "\(loaded.issues)")
            let none = loaded.issues.first { $0.object == 4 }
            #expect(none?.message.contains("declares 0 materials per mesh") == true, "\(loaded.issues)")
            let sample = try await picture(in: session)
            #expect(sample.pixels[0].isClose(to: PixelRGBA(0, 255, 0), tolerance: 1), "the good model is drawn: \(sample.pixels[0])")
        }
    }

    /// Review of increment 5 (engine patch 0020): a model whose vertex positions are not finite
    /// numbers loaded "1 of 1 built, 0 issues" and drew nothing.
    @Test func aModelWhoseVerticesAreNowhereIsNotBuiltAndOneWithSomeIsAnIssue() async throws {
        try await withWMHost(points: Self.inside) { session in
            let square = ModelSceneBuilder.square()
            let scene = builder("wm-mdl-nowhere", in: session)
            try scene.shader("dg_tint")
            try scene.material("green", tint: "0 1 0")
            let names = ["materials/green.json"]
            func moved(_ change: (Int, [Float]) -> [Float]) -> [[Float]] { square.vertices.enumerated().map { change($0.offset, $0.element) } }
            try scene.write(ModelSceneBuilder.model(version: 14, materials: names, vertices: square.vertices, triangles: square.triangles), to: "models/good.mdl")
            try scene.write(ModelSceneBuilder.model(version: 14, materials: names, vertices: moved { _, v in [.nan, .nan, .nan, v[3], v[4]] }, triangles: square.triangles),
                            to: "models/nan.mdl")
            try scene.write(ModelSceneBuilder.model(version: 4, materials: names, vertices: moved { _, v in [v[0], .infinity, v[2], v[3], v[4]] }, triangles: square.triangles),
                            to: "models/infinite.mdl")
            try scene.write(ModelSceneBuilder.model(version: 23, materials: names, vertices: moved { at, v in at == 3 ? [v[0], v[1], -.infinity, v[3], v[4]] : v },
                                                    triangles: square.triangles), to: "models/one.mdl")
            try scene.scene(general: Self.general, objects: """
                { "id": 1, "name": "good", "model": "models/good.mdl" },
                { "id": 2, "name": "nan", "model": "models/nan.mdl", "origin": "5 0 0" },
                { "id": 3, "name": "infinite", "model": "models/infinite.mdl", "origin": "5 0 0" },
                { "id": 4, "name": "one", "model": "models/one.mdl", "origin": "5 0 0" }
                """)
            let loaded = try await session.client.load(parameters(scene, in: session))
            #expect(loaded.ok && loaded.drawableObjects == 4 && loaded.layersBuilt == 2, "\(loaded)")
            for object in [2, 3] {
                let issue = loaded.issues.first { $0.object == object }
                #expect(issue?.kind == "model" && issue?.message.contains("was not built") == true
                            && issue?.message.contains("none of its 4 vertex position(s) is a finite number") == true, "object \(object): \(loaded.issues)")
            }
            let one = loaded.issues.first { $0.object == 4 }
            #expect(one?.message.contains("is drawn without a part of it") == true
                        && one?.message.contains("1 of its 4 vertex positions are not finite numbers") == true, "\(loaded.issues)")
            #expect(!loaded.issues.contains { $0.object == 1 }, "\(loaded.issues)")
            let sample = try await picture(in: session)
            #expect(sample.pixels[0].isClose(to: PixelRGBA(0, 255, 0), tolerance: 1), "the good model is drawn: \(sample.pixels[0])")
        }
    }

    // MARK: Uniforms

    @Test func aUniformDeclaredNarrowerThanItsValueTakesThePartThatFits() async throws {
        try await withWMHost(points: Self.inside + Self.outside) { session in
            // The vertex shader of a stock scene's floor: a model matrix declared with three
            // columns and never used, and the view projection declared right after it. The
            // engine has four columns for the first name; the fourth must not land in the second.
            let scene = builder("wm-model-mat3", in: session)
            try scene.shader("dg_narrow", vertex: ModelSceneBuilder.header + """
                uniform mat3 g_ModelMatrix;
                uniform mat4 g_ViewProjectionMatrix;
                attribute vec3 a_Position;
                attribute vec2 a_TexCoord;
                varying vec2 v_TexCoord;
                void main() {
                	gl_Position = mul(vec4(a_Position, 1.0), g_ViewProjectionMatrix);
                	v_TexCoord = a_TexCoord;
                }
                """)
            try scene.material("green", shader: "dg_narrow", tint: "0 1 0")
            let square = ModelSceneBuilder.square()
            try scene.write(ModelSceneBuilder.model(version: 14, materials: ["materials/green.json"], vertices: square.vertices, triangles: square.triangles), to: "models/square.mdl")
            try scene.scene(general: Self.general, objects: #"{ "id": 1, "name": "floor", "model": "models/square.mdl" }"#)
            let loaded = try await session.client.load(parameters(scene, in: session))
            #expect(loaded.ok && loaded.layersBuilt == 1 && loaded.issues.isEmpty, "\(loaded)")
            expect(try await picture(in: session), inside: PixelRGBA(0, 255, 0), "a mat3 before the view projection")
        }
    }

    @Test func theModelMatrixOfThreeColumnsIsTheUpperLeftOfTheModelMatrix() async throws {
        try await withWMHost(points: Self.inside) { session in
            // The same narrow declaration, used: the colour is the first column of the 3 x 3
            // matrix of an object scaled by (0.5, 1, 1).
            let scene = builder("wm-model-mat3-used", in: session)
            try scene.shader("dg_column", vertex: ModelSceneBuilder.header + """
                uniform mat3 g_ModelMatrix;
                uniform mat4 g_ModelViewProjectionMatrix;
                attribute vec3 a_Position;
                attribute vec2 a_TexCoord;
                varying vec3 v_Column;
                void main() {
                	gl_Position = mul(vec4(a_Position, 1.0), g_ModelViewProjectionMatrix);
                	v_Column = mul(vec3(1.0, 0.0, 0.0), g_ModelMatrix) + mul(vec3(0.0, 0.0, 1.0), g_ModelMatrix) * 0.25;
                }
                """, fragment: ModelSceneBuilder.header + """
                varying vec3 v_Column;
                void main() {
                	gl_FragColor = vec4(v_Column, 1.0);
                }
                """)
            try scene.write(#"{ "passes": [ { "shader": "dg_column" } ] }"#, to: "materials/column.json")
            let square = ModelSceneBuilder.square(halfSide: 2)
            try scene.write(ModelSceneBuilder.model(version: 14, materials: ["materials/column.json"], vertices: square.vertices, triangles: square.triangles), to: "models/square.mdl")
            try scene.scene(general: Self.general, objects: #"{ "id": 1, "name": "scaled", "model": "models/square.mdl", "scale": "0.5 1 1" }"#)
            let loaded = try await session.client.load(parameters(scene, in: session))
            #expect(loaded.ok && loaded.layersBuilt == 1, "\(loaded)")
            let sample = try await picture(in: session)
            // (1,0,0) through the matrix is its first column (0.5, 0, 0); (0,0,1) is its third,
            // (0, 0, 1), a quarter of which is added.
            #expect(sample.pixels[0].isClose(to: PixelRGBA(128, 0, 64), tolerance: 1), "\(sample.pixels[0])")
        }
    }

    // MARK: Lights and the scene's colours

    @Test func aModelsShaderGetsTheScenesAmbientColourAndItsLights() async throws {
        try await withWMHost(points: [(400, 360), (880, 360)]) { session in
            // Two squares: the left shows the ambient colour of the scene, the right the colour
            // of the first point light, as the stock shader for models reads them.
            let scene = builder("wm-model-lights", in: session)
            try scene.shader("dg_ambient", fragment: ModelSceneBuilder.header + """
                uniform vec3 g_LightAmbientColor;
                void main() {
                	gl_FragColor = vec4(g_LightAmbientColor, 1.0);
                }
                """)
            try scene.shader("dg_light", fragment: ModelSceneBuilder.header + """
                uniform vec4 g_LightsColorRadius[4];
                void main() {
                	gl_FragColor = vec4(g_LightsColorRadius[0].rgb, 1.0);
                }
                """)
            try scene.write(#"{ "passes": [ { "shader": "dg_ambient" } ] }"#, to: "materials/ambient.json")
            try scene.write(#"{ "passes": [ { "shader": "dg_light" } ] }"#, to: "materials/light.json")
            let square = ModelSceneBuilder.square(halfSide: 0.5)
            try scene.write(ModelSceneBuilder.model(version: 14, materials: ["materials/ambient.json"], vertices: square.vertices, triangles: square.triangles), to: "models/ambient.mdl")
            try scene.write(ModelSceneBuilder.model(version: 14, materials: ["materials/light.json"], vertices: square.vertices, triangles: square.triangles), to: "models/light.mdl")
            try scene.scene(general: Self.general + #", "ambientcolor": "0.2 0.4 0.6""#, objects: """
                { "id": 1, "name": "ambient", "model": "models/ambient.mdl", "origin": "-0.9 0 0" },
                { "id": 2, "name": "lit", "model": "models/light.mdl", "origin": "0.9 0 0" },
                { "id": 3, "name": "lamp", "light": "point", "color": "0.8 0.4 0.2", "intensity": 0.5, "radius": 10, "origin": "0 2 2" }
                """)
            let loaded = try await session.client.load(parameters(scene, in: session))
            #expect(loaded.ok && loaded.layersBuilt == 2, "\(loaded)")
            let sample = try await picture(in: session)
            #expect(sample.pixels[0].isClose(to: PixelRGBA(51, 102, 153), tolerance: 1), "the ambient colour 0.2 0.4 0.6: \(sample.pixels[0])")
            // The light's colour times its intensity.
            #expect(sample.pixels[1].isClose(to: PixelRGBA(102, 51, 26), tolerance: 1), "the light 0.8 0.4 0.2 at intensity 0.5: \(sample.pixels[1])")
        }
    }

    // MARK: Audio response without audio

    @Test func aSceneThatReadsTheAudioSpectrumGetsSilenceAndIsToldSo() async throws {
        try await withWMHost(points: Self.inside + Self.outside) { session in
            // A bar whose height and brightness follow the spectrum, the way a stock scene's
            // bars do: with no sound it lies flat and dim. Here the colour says what arrived.
            let scene = builder("wm-model-audio", in: session)
            try scene.shader("dg_audio", vertex: ModelSceneBuilder.header + """
                uniform mat4 g_ModelViewProjectionMatrix;
                uniform float g_AudioSpectrum16Left[16];
                uniform float g_AudioSpectrum16Right[16];
                attribute vec3 a_Position;
                attribute vec2 a_TexCoord;
                varying vec3 v_Heard;
                void main() {
                	gl_Position = mul(vec4(a_Position, 1.0), g_ModelViewProjectionMatrix);
                	float left = 0.0;
                	float right = 0.0;
                	for (int band = 0; band < 16; band++) {
                		left += g_AudioSpectrum16Left[band];
                		right += g_AudioSpectrum16Right[band];
                	}
                	v_Heard = vec3(0.2 + left, 0.5 + right, 0.8);
                }
                """, fragment: ModelSceneBuilder.header + """
                varying vec3 v_Heard;
                void main() {
                	gl_FragColor = vec4(v_Heard, 1.0);
                }
                """)
            try scene.write(#"{ "passes": [ { "shader": "dg_audio" } ] }"#, to: "materials/audio.json")
            let square = ModelSceneBuilder.square()
            try scene.write(ModelSceneBuilder.model(version: 14, materials: ["materials/audio.json"], vertices: square.vertices, triangles: square.triangles), to: "models/bar.mdl")
            try scene.scene(general: Self.general + #", "supportsaudioprocessing": true"#, objects: #"{ "model": "models/bar.mdl" }"#,
                            project: #"{ "file": "scene.json", "title": "audio", "general": { "supportsaudioprocessing": true } }"#)
            let loaded = try await session.client.load(parameters(scene, in: session))
            // Asking is no reason to refuse, and no issue: the scene plays.
            #expect(loaded.ok && loaded.layersBuilt == 1, "\(loaded)")
            #expect(loaded.issues.isEmpty, "\(loaded.issues)")
            // Every band is zero: the resting colour, exactly.
            expect(try await picture(in: session), inside: PixelRGBA(51, 128, 204), "silence")
            // The client is told once, in the load report or right after it.
            let recorder = session.recorder
            let told = await WMSupport.waitUntil(timeout: 5) {
                loaded.diagnostics.contains { $0.contains("is given silence") } || recorder.logs.contains { $0.contains("is given silence") }
            }
            #expect(told, "diagnostics: \(loaded.diagnostics); log: \(recorder.logs)")
            #expect(recorder.errors.isEmpty && recorder.exit == nil, "\(recorder.errors)")
        }
    }

    // MARK: Honest loads

    @Test func anObjectDrawnWithAGapIsAnIssueOfTheLoadReport() async throws {
        try await withWMHost(points: Self.inside) { session in
            // A model whose material samples a picture of the scene that does not exist. The
            // engine leaves the slot unbound and draws the model; before, the load report said
            // "1 of 1 built" and nothing else.
            let scene = builder("wm-model-gap", in: session)
            try scene.shader("dg_sampled", fragment: ModelSceneBuilder.header + """
                varying vec2 v_TexCoord;
                uniform sampler2D g_Texture0;
                uniform vec3 g_Tint; // {"material":"tint","default":"1 1 1","type":"color"}
                void main() {
                	gl_FragColor = vec4(g_Tint + texSample2D(g_Texture0, v_TexCoord).rgb * 0.001, 1.0);
                }
                """)
            try scene.material("sampled", shader: "dg_sampled", tint: "0 1 0", extra: #", "textures": [ "_rt_NoSuchPicture" ]"#)
            let square = ModelSceneBuilder.square()
            try scene.write(ModelSceneBuilder.model(version: 14, materials: ["materials/sampled.json"], vertices: square.vertices, triangles: square.triangles), to: "models/square.mdl")
            try scene.scene(general: Self.general, objects: #"{ "id": 6, "name": "sampler", "model": "models/square.mdl" }"#)
            let loaded = try await session.client.load(parameters(scene, in: session))
            #expect(loaded.ok && loaded.drawableObjects == 1 && loaded.layersBuilt == 1, "\(loaded)")
            let issue = loaded.issues.first { $0.object == 6 }
            #expect(issue?.message.contains("is drawn without a part of it") == true && issue?.message.contains("_rt_NoSuchPicture") == true, "\(loaded.issues)")
        }
    }

    @Test func aModelNoneOfWhoseMaterialsLoadsIsNotBuilt() async throws {
        try await withWMHost { session in
            // The only model's material is no material (a JSON document without passes): there
            // is nothing to draw it with. A load of which nothing can be drawn is a failed load.
            let scene = builder("wm-model-nomaterial", in: session)
            try scene.shader("dg_tint")
            try scene.write(#"{ "title": "not a material" }"#, to: "materials/empty.json")
            let square = ModelSceneBuilder.square()
            try scene.write(ModelSceneBuilder.model(version: 14, materials: ["materials/empty.json"], vertices: square.vertices, triangles: square.triangles), to: "models/square.mdl")
            try scene.scene(general: Self.general, objects: #"{ "id": 1, "name": "bare", "model": "models/square.mdl" }"#)
            let reason = await session.failure(parameters(scene, in: session))
            #expect(reason != "(loaded)", "a model without a material must not be reported as playing")
            // The host stays up for the next scene.
            #expect(try await session.client.load(session.parameters("dg-synthetic")).ok)
        }
    }
}
