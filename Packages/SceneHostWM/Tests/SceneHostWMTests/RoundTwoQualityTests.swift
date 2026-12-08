import Foundation
import SceneHostKit
import SceneHostProtocol
import Testing
@testable import SceneHostWMSupport

/// Round 2 of 1.0.0 (docs/02-architecture.md, "Increment 11 contract", «SceneHostWM: `quality` in
/// `load` and as `setQuality`, announced in `hello.takes`»): the wire shapes without an engine,
/// and the host taking the settings, handing them to the engine and saying what is in force.
@Suite struct WMQualityShapeTests {
    @Test func theObjectIsReadOverTheEnginesDefaults() throws {
        #expect(HostQuality() == HostQuality(msaa: 0, shadows: 2, volumetrics: 2, reflection: true, postProcessing: 2),
                "Wallpaper Engine's first-run preset, which is the engine's own default")
        func parse(_ text: String, over base: HostQuality = HostQuality()) -> Result<HostQuality, HostQuality.Refusal> {
            HostQuality.parse(JSONValue.parse(text) ?? .null, over: base)
        }
        #expect(try parse("{}").get() == HostQuality())
        #expect(try parse(#"{"msaa":"x4","postprocessing":"ultra","shadows":"high","volumetrics":"disabled","reflection":false}"#).get()
            == HostQuality(msaa: 4, shadows: 3, volumetrics: 0, reflection: false, postProcessing: 4))
        #expect(try parse(#"{"msaa":"none","postprocessing":"disabled","shadows":"ultra","volumetrics":"low"}"#).get()
            == HostQuality(msaa: 0, shadows: 4, volumetrics: 1, reflection: true, postProcessing: 0))
        #expect(try parse(#"{"msaa":"x2"}"#).get().msaa == 2 && (try parse(#"{"msaa":"x8"}"#).get().msaa) == 8)
        // Only the names given change (`setQuality`).
        let held = HostQuality(msaa: 8, shadows: 4, volumetrics: 4, reflection: false, postProcessing: 4)
        #expect(try parse(#"{"shadows":"low"}"#, over: held).get() == HostQuality(msaa: 8, shadows: 1, volumetrics: 4, reflection: false, postProcessing: 4))
        // Nothing is accepted and then ignored.
        for bad in [#"{"msaa":"x16"}"#, #"{"msaa":4}"#, #"{"postprocessing":"displayhdr"}"#, #"{"shadows":"off"}"#, #"{"volumetrics":3}"#,
                    #"{"reflection":"yes"}"#, #"{"textureResolution":"half"}"#, #"["x4"]"#, #""x4""#] {
            guard case .failure(let refusal) = parse(bad) else {
                Issue.record("\(bad) was accepted")
                continue
            }
            #expect(!refusal.description.isEmpty)
        }
        guard case .failure(let unknown) = parse(#"{"textureResolution":"half"}"#) else { return }
        #expect(unknown.description == "unknown quality setting \"textureResolution\" (known: msaa, postprocessing, shadows, volumetrics, reflection)")
    }

    @Test func theThreeWaysTheObjectArrivesAreRead() throws {
        // The field of a `load` line, and the request `setQuality`: the contract's two shapes.
        let load = #"{"type":"load","seq":3,"item":"/i","width":1280,"height":720,"quality":{"msaa":"x2","reflection":false}}"#
        let field = try #require(HostQuality.object(inLine: load))
        #expect(try HostQuality.parse(field).get() == HostQuality(msaa: 2, reflection: false))
        let request = #"{"type":"setQuality","seq":9,"quality":{"postprocessing":"ultra"}}"#
        #expect(HostQuality.header(ofLine: request)?.type == "setQuality" && HostQuality.header(ofLine: request)?.seq == 9)
        #expect(try HostQuality.parse(try #require(HostQuality.object(inLine: request))).get().postProcessing == 4)
        #expect(HostQuality.object(inLine: #"{"type":"load","seq":3,"item":"/i","width":1,"height":1}"#) == nil)
        #expect(HostQuality.object(inLine: #"{"type":"setQuality","seq":1,"quality":null}"#) == nil)
        #expect(HostQuality.object(inLine: "not json") == nil && HostQuality.header(ofLine: "not json") == nil)
        #expect(HostQuality.header(ofLine: #"{"type":"setQuality"}"#) == nil, "without a seq there is nothing to answer")
        // The entry of `properties` (what the message types of SceneHostKit can carry): taken
        // out, so that it never reaches the engine as a property.
        var properties: [String: JSONValue] = ["speed": .number(2), HostQuality.propertyName: .object(["shadows": .string("high")])]
        let carried = try #require(HostQuality.takeCarrier(from: &properties))
        #expect(try HostQuality.parse(carried).get().shadows == 3 && properties == ["speed": .number(2)])
        #expect(HostQuality.takeCarrier(from: &properties) == nil)
        #expect(HostQuality.take == "quality" && HostQuality.requestType == "setQuality" && HostQuality.propertyName == "$driftglass.quality")
    }

    @Test func theLineAboutWhatIsInForceIsOneJSONObject() throws {
        let line = HostQuality(msaa: 4, shadows: 0, volumetrics: 3, reflection: false, postProcessing: 4).inForceLine
        #expect(line == #"quality in force: {"msaa":4,"postprocessing":"ultra","shadows":"disabled","volumetrics":"high","reflection":false}"#)
        let object = try #require(JSONValue.parse(String(line.dropFirst(HostQuality.diagnosticMark.count)))?.objectValue)
        #expect(object["msaa"]?.intValue == 4 && object["reflection"]?.boolValue == false)
        #expect(HostQuality().inForceLine.contains(#""postprocessing":"enabled""#))
        // The engine's "display HDR" level (5) is no value of the wire: it reads as ultra.
        #expect(HostQuality(postProcessing: 5).inForceLine.contains(#""postprocessing":"ultra""#))
    }
}

@Suite(.serialized) struct WMQualityHostTests {
    /// The in-force object of a load's diagnostics.
    static func inForce(_ loaded: LoadedEvent) -> [String: JSONValue]? {
        guard let line = loaded.diagnostics.last(where: { $0.hasPrefix(HostQuality.diagnosticMark) }) else { return nil }
        return JSONValue.parse(String(line.dropFirst(HostQuality.diagnosticMark.count)))?.objectValue
    }

    static func carrier(_ text: String) -> [String: JSONValue] {
        [HostQuality.propertyName: JSONValue.parse(text) ?? .null]
    }

    @Test func theHostAnnouncesQuality() async throws {
        let client = SceneHostClient(configuration: .init(executable: WMSupport.host), deliveryQueue: DispatchQueue(label: "test.quality"))
        let hello = try await client.start()
        #expect(hello.doesTake("quality"), "\(hello.takes ?? [])")
        await client.terminate()
    }

    @Test func aLoadTakesTheSettingsAndSaysWhatTheEngineDrawsWith() async throws {
        // (`--every-frame`: the scene is still, and the tests wait for frames.)
        try await withWMHost(arguments: ["--every-frame"]) { session in
            // Without settings: the engine's defaults are in force (for a flat scene without
            // lights that is: no multisampling, no shadows, no volumetrics).
            var loaded = try await session.client.load(session.parameters("wm-usershader"))
            var inForce = try #require(Self.inForce(loaded), "\(loaded.diagnostics)")
            #expect(inForce["postprocessing"]?.stringValue == "enabled" && inForce["reflection"]?.boolValue == true)
            #expect(inForce["msaa"]?.intValue == 0 && inForce["shadows"]?.stringValue == "disabled" && inForce["volumetrics"]?.stringValue == "disabled")

            // With settings: the engine takes all five; what this scene has nothing for reads off.
            let asked = Self.carrier(#"{"msaa":"x4","postprocessing":"ultra","shadows":"high","volumetrics":"ultra","reflection":false}"#)
            loaded = try await session.client.load(session.parameters("wm-usershader", properties: asked))
            inForce = try #require(Self.inForce(loaded), "\(loaded.diagnostics)")
            #expect(inForce["postprocessing"]?.stringValue == "ultra" && inForce["reflection"]?.boolValue == false, "\(inForce)")
            #expect(inForce["msaa"]?.intValue == 0 && inForce["shadows"]?.stringValue == "disabled" && inForce["volumetrics"]?.stringValue == "disabled",
                    "a flat scene has no models to smooth and no lights: \(inForce)")
            #expect(!loaded.diagnostics.contains { $0.contains(HostQuality.propertyName) }, "the entry is no property of the project: \(loaded.diagnostics)")
            #expect(!loaded.properties.contains { $0.name == HostQuality.propertyName })
            _ = try await session.frames(2)

            // The settings stay for the next load that names none.
            loaded = try await session.client.load(session.parameters("wm-usershader"))
            #expect(try #require(Self.inForce(loaded))["postprocessing"]?.stringValue == "ultra")

            // A value that is none refuses the load, with the reason; the scene that shows stays.
            let failure = await session.failure(session.parameters("wm-usershader", properties: Self.carrier(#"{"msaa":"x16"}"#)))
            #expect(failure == "quality \"msaa\" takes none, x2, x4 or x8")
            _ = try await session.frames(2)
        }
    }

    /// A scene with a 3D model: multisampling is in force exactly as asked (the engine smooths
    /// only scenes that use models), and the model is still drawn where it belongs.
    @Test func multisamplingIsInForceForASceneWithModels() async throws {
        try await withWMHost(points: [(640, 360), (40, 40)]) { session in
            let scene = ModelSceneBuilder(folder: session.scratch.appendingPathComponent("wm-quality-model", isDirectory: true))
            let square = ModelSceneBuilder.square()
            try scene.shader("dg_tint")
            try scene.material("green", tint: "0 1 0")
            try scene.write(ModelSceneBuilder.model(version: 14, materials: ["materials/green.json"], vertices: square.vertices, triangles: square.triangles),
                            to: "models/square.mdl")
            try scene.scene(general: #""clearcolor": "0.05 0.05 0.08", "bloom": false"#,
                            objects: #"{ "id": 5, "name": "square", "model": "models/square.mdl", "origin": "0 0 0", "scale": "1 1 1", "angles": "0 0 0" }"#)
            var samples: [Int: Int] = [:]
            for (name, expected) in [("none", 0), ("x2", 2), ("x4", 4), ("x8", 8)] {
                var parameters = session.parameters("dg-synthetic", properties: Self.carrier("{\"msaa\":\"\(name)\"}"))
                parameters.item = scene.folder.path
                session.recorder.clear()
                let loaded = try await session.client.load(parameters)
                #expect(loaded.ok && loaded.layersBuilt == 1 && loaded.issues.isEmpty, "\(name): \(loaded)")
                let inForce = try #require(Self.inForce(loaded), "\(loaded.diagnostics)")
                samples[expected] = inForce["msaa"]?.intValue
                let recorder = session.recorder
                let arrived = await WMSupport.waitUntil(timeout: 15) { !recorder.samples.isEmpty }
                try #require(arrived, "msaa \(name): no frame; errors: \(recorder.errors)")
                let picture = try #require(recorder.samples.last)
                #expect(picture.pixels[0].isClose(to: PixelRGBA(0, 255, 0), tolerance: 1) && picture.pixels[1].isClose(to: PixelRGBA(13, 13, 20), tolerance: 1),
                        "msaa \(name): the square in the middle, the clear colour beside it: \(picture.pixels)")
            }
            let measured = [0, 2, 4, 8].map { "\($0)->\(samples[$0].map { String($0) } ?? "?")" }.joined(separator: " ")
            print("MEASURE wm msaa in force for a model scene, asked none/x2/x4/x8: " + measured)
            #expect(samples[0] == 0 && samples[2] == 2 && samples[4] == 4, "\(samples)")
            // Eight samples are what the engine gives when the device has them (Apple GPUs have 1, 2 and 4).
            #expect(samples[8] == 8 || samples[8] == 4, "\(samples)")
        }
    }

    /// The contract's own two shapes, written into the host's input as lines (the client of
    /// SceneHostKit cannot write them): `quality` in `load`, and the request `setQuality`.
    @Test func theContractsOwnLinesAreTaken() throws {
        let scratch = try WMSupport.makeScratch()
        defer { try? FileManager.default.removeItem(at: scratch) }
        let process = Process()
        process.executableURL = WMSupport.host
        // The global-id transport needs no rendezvous name, so the host can be started bare.
        process.arguments = ["--surface-transport", "global-id"]
        let input = Pipe(), output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        func line(_ object: [String: Any]) throws -> Data {
            try JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes]) + Data("\n".utf8)
        }
        var lines = Data()
        lines += try line(["type": "setQuality", "seq": 1, "quality": ["postprocessing": "ultra"]])
        lines += try line(["type": "load", "seq": 2, "item": WMSupport.fixture("wm-usershader").path, "width": 640, "height": 360,
                           "cacheDir": scratch.appendingPathComponent("cache").path, "storageDir": scratch.appendingPathComponent("storage").path,
                           "quality": ["reflection": false]])
        lines += try line(["type": "setQuality", "seq": 3, "quality": ["msaa": "x16"]])
        lines += try line(["type": "setQuality", "seq": 4])
        lines += try line(["type": "setQuality", "seq": 5, "quality": ["postprocessing": "disabled"]])
        lines += try line(["type": "setQuality", "seq": 6, "quality": ["postprocessing": "disabled"]])
        lines += try line(["type": "quit", "seq": 7])
        input.fileHandleForWriting.write(lines)
        DispatchQueue.global().asyncAfter(deadline: .now() + 60) { if process.isRunning { kill(process.processIdentifier, SIGKILL) } }
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        try? input.fileHandleForWriting.close()
        let events = text.split(separator: "\n").compactMap { JSONValue.parse(String($0)) }
        func reply(_ seq: Int) -> JSONValue? { events.first { $0["type"].stringValue == "reply" && $0["seq"].intValue == seq } }
        func loaded(_ seq: Int) -> [String: JSONValue]? {
            guard let event = events.first(where: { $0["type"].stringValue == "loaded" && $0["seq"].intValue == seq }) else { return nil }
            guard let lines = event["diagnostics"].arrayValue?.compactMap(\.stringValue),
                  let found = lines.last(where: { $0.hasPrefix(HostQuality.diagnosticMark) }) else { return [:] }
            return JSONValue.parse(String(found.dropFirst(HostQuality.diagnosticMark.count)))?.objectValue
        }
        #expect(process.terminationStatus == 0, "\(text.suffix(600))")
        // 1: before any load, kept. 2: the load's own field over it.
        #expect(reply(1)?["ok"].boolValue == true)
        let first = try #require(loaded(2), "no loaded event for the load: \(text.suffix(800))")
        #expect(reply(2)?["ok"].boolValue == true)
        #expect(first["postprocessing"]?.stringValue == "ultra" && first["reflection"]?.boolValue == false, "\(first)")
        // 3 and 4: refused with the reason, and nothing is loaded.
        #expect(reply(3)?["ok"].boolValue == false && reply(3)?["error"].stringValue == "quality \"msaa\" takes none, x2, x4 or x8")
        #expect(reply(4)?["ok"].boolValue == false && reply(4)?["error"].stringValue == "setQuality needs \"quality\" (an object)")
        #expect(loaded(3) == nil && loaded(4) == nil)
        // 5: the scene is loaded again and answered like a resize. 6: the same settings load nothing.
        let second = try #require(loaded(5), "no loaded event for setQuality: \(text.suffix(800))")
        #expect(reply(5)?["ok"].boolValue == true)
        #expect(second["postprocessing"]?.stringValue == "disabled" && second["reflection"]?.boolValue == false, "\(second)")
        #expect(reply(6)?["ok"].boolValue == true && loaded(6) == nil)
    }

    @Test func setQualityLoadsTheSceneAgainWithItsClockKept() async throws {
        try await withWMHost(arguments: ["--every-frame"]) { session in
            // Before any load: kept for the next one.
            #expect(try await session.client.setProperties(Self.carrier(#"{"postprocessing":"disabled"}"#)).isEmpty)
            var loaded = try await session.client.load(session.parameters("wm-usershader"))
            #expect(try #require(Self.inForce(loaded))["postprocessing"]?.stringValue == "disabled")
            let before = try await session.frames(3)
            let clock = try #require(before.last?.time)

            // While the scene runs: it is loaded again inside the host, and its clock goes on.
            _ = try await session.client.setProperties(Self.carrier(#"{"postprocessing":"ultra","reflection":false}"#))
            let after = try await session.frames(3)
            #expect(try #require(after.first?.time) >= clock, "the clock was kept: \(clock) then \(after.map(\.time))")
            // A resize loads with the settings in force and says so.
            loaded = try await session.client.resize(width: 640, height: 360)
            let inForce = try #require(Self.inForce(loaded), "\(loaded.diagnostics)")
            #expect(inForce["postprocessing"]?.stringValue == "ultra" && inForce["reflection"]?.boolValue == false)

            // Refused: a value that is none, and the entry next to real properties.
            await #expect(throws: SceneHostClientError.self) {
                _ = try await session.client.setProperties(Self.carrier(#"{"shadows":"off"}"#))
            }
            await #expect(throws: SceneHostClientError.self) {
                _ = try await session.client.setProperties(Self.carrier(#"{"shadows":"low"}"#).merging(["speed": .number(1)]) { $1 })
            }
            _ = try await session.frames(2)
        }
    }
}
