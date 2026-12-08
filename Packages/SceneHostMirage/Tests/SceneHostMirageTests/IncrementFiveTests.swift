import Foundation
import SceneHostKit
@testable import SceneHostMirageCore
import Testing
@preconcurrency import WEKit   // the vendored engine's module (its JSON type)

/// Increment 5 (docs/02-architecture.md, "A project without a `type`"): when `project.json` has
/// no usable `type`, the kind follows from the extension of `file`, as the formats library of
/// the application decides it. This host follows the rule; the engine behind it knows a scene
/// only by its `type`, so the host writes the type in before the engine sees the project.
@Suite struct SceneKindRuleTests {
    @Test func theRuleIsTheOneOfTheFormatsLibrary() {
        #expect(SceneKindRule.decide(type: "scene", file: nil, dependency: false) == .scene)
        #expect(SceneKindRule.decide(type: " Scene ", file: "a.mp4", dependency: true) == .scene)
        #expect(SceneKindRule.decide(type: "Video", file: "scene.json", dependency: false) == .declaredOther("video"))
        #expect(SceneKindRule.decide(type: "application", file: "scene.json", dependency: false) == .declaredOther("application"))
        #expect(SceneKindRule.decide(type: "preset", file: "scene.json", dependency: false) == .declaredOther("preset"))
        #expect(SceneKindRule.decide(type: nil, file: "scene.json", dependency: false) == .scene)
        #expect(SceneKindRule.decide(type: "", file: "folder\\Audio.JSON", dependency: false) == .scene)
        #expect(SceneKindRule.decide(type: "wallpaper", file: "scene.pkg", dependency: false) == .scene, "a word that names no kind is no usable type")
        #expect(SceneKindRule.decide(type: nil, file: "scene.json", dependency: true)
                    == .notAScene("project.json names no type and refers to another item: a preset"))
        #expect(SceneKindRule.decide(type: nil, file: "sheep.exe", dependency: false)
                    == .notAScene("project.json names no type and its file \"sheep.exe\" is not a scene file"))
        #expect(SceneKindRule.decide(type: nil, file: "  ", dependency: false) == .notAScene("project.json names no type and no file"))
        #expect(SceneKindRule.decide(type: nil, file: nil, dependency: false) == .notAScene("project.json names no type and no file"))
        // From a document: the type must be text, a dependency text or a number.
        #expect(SceneKindRule.decide(project: try! JSON.parse(#"{"type":7,"file":"s.json"}"#)) == .scene)
        #expect(SceneKindRule.decide(project: try! JSON.parse(#"{"file":"s.json","dependency":42}"#))
                    == .notAScene("project.json names no type and refers to another item: a preset"))
        #expect(SceneKindRule.decide(project: try! JSON.parse(#"{"file":"s.json","dependency":"  "}"#)) == .scene)
    }

    /// Review of increment 5: a `dependency` that is a negative or fractional number names no
    /// item. WEKit ignores it and lists the project as a scene; a host that took any number
    /// for a reference refused what the library offers.
    @Test func aDependencyIsTextOrAWholeNumberThatIsNotNegative() {
        let preset = SceneKindRule.Decision.notAScene("project.json names no type and refers to another item: a preset")
        for (written, expected) in [("-1", SceneKindRule.Decision.scene), ("1.5", .scene), ("-0.5", .scene), ("1e999", .scene), ("true", .scene),
                                    ("null", .scene), ("{}", .scene), ("[7]", .scene), ("\"\"", .scene),
                                    ("0", preset), ("42", preset), ("3.0", preset), ("2e3", preset), ("\"9000000119\"", preset), ("\"some text\"", preset)] {
            guard let project = try? JSON.parse("{\"file\":\"s.json\",\"dependency\":\(written)}") else {
                // A number the document reader itself refuses (1e999) never reaches the rule.
                continue
            }
            #expect(SceneKindRule.decide(project: project) == expected, "dependency \(written)")
        }
        #expect(!SceneKindRule.namesDependency(.number(-.infinity)) && !SceneKindRule.namesDependency(.number(.nan)))
    }
}

@Suite(.serialized) struct MirageIncrementFiveTests {
    private func failure(_ parameters: LoadParameters, in session: MirageSession) async -> String {
        do {
            _ = try await session.client.load(parameters)
            return "(loaded)"
        } catch SceneHostClientError.loadFailed(let event) {
            return event.error ?? "(no text)"
        } catch {
            return "unexpected: \(error)"
        }
    }

    /// A copy of the synthetic scene with another `project.json` and, when asked, another name
    /// for its scene file.
    private func item(in scratch: URL, as name: String, project: String, sceneFile: String? = nil) throws -> URL {
        let item = scratch.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.copyItem(at: MirageSupport.fixture("dg-synthetic"), to: item)
        try Data(project.utf8).write(to: item.appendingPathComponent("project.json"))
        if let sceneFile {
            try FileManager.default.moveItem(at: item.appendingPathComponent("scene.json"), to: item.appendingPathComponent(sceneFile))
        }
        return item
    }

    @Test func aProjectWithoutATypeIsASceneByItsFile() async throws {
        try await withMirageHost(points: [(640, 100), (320, 540)]) { session in
            var parameters = session.parameters("dg-synthetic")
            parameters.item = try item(in: session.scratch, as: "mirage-notype", project: """
                { "title": "no type", "file": "mirage-main.json",
                  "general": { "properties": { "tilecolor": { "order": 100, "text": "Tile colour", "type": "color", "value": "1 0.5 0" } } } }
                """, sceneFile: "mirage-main.json").path
            let loaded = try await session.client.load(parameters)
            #expect(loaded.ok)
            #expect(loaded.drawableObjects == 2 && loaded.layersBuilt == 2)
            #expect(loaded.issues.isEmpty, "\(loaded.issues)")
            #expect(loaded.diagnostics.contains("project.json names no type: a scene by its file \"mirage-main.json\""), "\(loaded.diagnostics)")
            // The same picture as the scene that names its type.
            let sample = try #require(SyntheticScene.awayFromWrap(try await session.frames(6)).last)
            let backdrop = SyntheticScene.backdrop(x: 640, y: 100, time: sample.time)
            let tile = SyntheticScene.tile(x: 320, y: 540, time: sample.time)
            #expect(sample.pixels[0].isClose(to: backdrop, tolerance: 1), "\(sample.pixels[0]) / \(backdrop)")
            #expect(sample.pixels[1].isClose(to: tile, tolerance: 1), "\(sample.pixels[1]) / \(tile)")

            // A `type` that is no text is no usable type either.
            parameters.item = try item(in: session.scratch, as: "mirage-type-7", project: #"{ "type": 7, "file": "scene.json" }"#).path
            #expect(try await session.client.load(parameters).ok)
        }
    }

    @Test func aProjectThatIsNoSceneIsRefusedWithWhatWasFound() async throws {
        try await withMirageHost { session in
            var parameters = session.parameters("dg-synthetic")
            for (name, project, expected) in [
                ("mirage-exe", #"{ "file": "sheep.exe" }"#, "not a scene item (project.json names no type and its file \"sheep.exe\" is not a scene file)"),
                ("mirage-nofile", #"{ "title": "nothing" }"#, "not a scene item (project.json names no type and no file)"),
                ("mirage-preset", #"{ "file": "scene.json", "dependency": "123" }"#, "not a scene item (project.json names no type and refers to another item: a preset)"),
                ("mirage-web", #"{ "type": "web", "file": "scene.json" }"#, "not a scene item (project.json says type \"web\")"),
                ("mirage-app", #"{ "type": "Application", "file": "scene.json" }"#, "not a scene item (project.json says type \"application\")"),
            ] {
                parameters.item = try item(in: session.scratch, as: name, project: project).path
                #expect(await failure(parameters, in: session) == expected, "\(name)")
            }
            // The wording for a declared type is the one of before.
            #expect(await failure(session.parameters("not-a-scene"), in: session) == "not a scene item (project.json says type \"video\")")
            #expect(try await session.client.load(session.parameters("dg-synthetic")).ok)
        }
    }
}
