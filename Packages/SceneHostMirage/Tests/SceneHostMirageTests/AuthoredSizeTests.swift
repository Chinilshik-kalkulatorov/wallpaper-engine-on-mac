import Foundation
import SceneHostKit
import SceneHostMirageCore
import Testing
@preconcurrency import WEKit   // the vendored engine's module (JSON)

/// A scene whose authored size is zero, negative or absurd loaded on this host and drew part of
/// the canvas (seen by the owner on 2026-11-18 at 09:13, PROJECT_LOG.md). The host refuses such a
/// size now, as the wm host does, with a text that names it.
extension MirageHostTests {
    /// A copy of dg-synthetic with `general.orthogonalprojection` replaced.
    static func sizedVariant(in scratch: URL, name: String, projection: Any) throws -> URL {
        let item = scratch.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.copyItem(at: MirageSupport.fixture("dg-synthetic"), to: item)
        let sceneFile = item.appendingPathComponent("scene.json")
        var scene = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: sceneFile)) as? [String: Any])
        var general = try #require(scene["general"] as? [String: Any])
        general["orthogonalprojection"] = projection
        scene["general"] = general
        try JSONSerialization.data(withJSONObject: scene).write(to: sceneFile)
        return item
    }

    @Test func aDamagedAuthoredSizeIsAFailedLoadThatNamesTheSize() async throws {
        try await withMirageHost { session in
            func failure(_ item: URL) async -> String {
                var parameters = session.parameters("dg-synthetic")
                parameters.item = item.path
                do {
                    _ = try await session.client.load(parameters)
                    return "(loaded)"
                } catch SceneHostClientError.loadFailed(let event) {
                    return event.error ?? "(no text)"
                } catch {
                    return "unexpected: \(error)"
                }
            }
            let cases: [(String, Any, String)] = [
                ("zero", ["width": 0, "height": 0], "0 x 0"),
                ("negative", ["width": -1280, "height": -720], "-1280 x -720"),
                ("huge", ["width": 2_000_000_000, "height": 2_000_000_000], "2000000000 x 2000000000"),
                ("half", ["width": 1280, "height": 0], "1280 x 0"),
                ("above", ["width": 32769, "height": 720], "32769 x 720"),
                ("fraction", ["width": 1280.5, "height": 720], "1280.5 x 720"),
            ]
            for (name, projection, shown) in cases {
                let text = await failure(try Self.sizedVariant(in: session.scratch, name: "size-\(name)", projection: projection))
                #expect(text.contains("authored size \(shown) is not usable"), "\(name): \(text)")
            }
            #expect(session.recorder.exit == nil, "refusing a load does not end the host")

            // The largest size that is taken, a size the scene does not state ("auto"), and the
            // fixture itself all load and draw.
            for (name, projection) in [("largest", ["width": 32768, "height": 720] as [String: Any]), ("auto", ["auto": true])] {
                var parameters = session.parameters("dg-synthetic")
                parameters.item = try Self.sizedVariant(in: session.scratch, name: "size-\(name)", projection: projection).path
                let loaded = try await session.client.load(parameters)
                #expect(loaded.ok && (loaded.sceneWidth ?? 0) > 0 && (loaded.sceneHeight ?? 0) > 0, "\(name): \(loaded)")
            }
            let loaded = try await session.client.load(session.parameters("dg-synthetic"))
            #expect(loaded.ok && loaded.sceneWidth == 1280 && loaded.sceneHeight == 720, "\(loaded)")
            #expect(try await session.frames(3).count >= 3)
        }
    }

    @Test func theAuthoredSizeRuleOnItsOwn() {
        func refusal(_ text: String) -> String? {
            MirageEngine.authoredSizeRefusal(try? JSON.parse(Data(text.utf8)))
        }
        #expect(refusal(#"{"general":{"orthogonalprojection":{"width":1920,"height":1080}}}"#) == nil)
        #expect(refusal(#"{"general":{"orthogonalprojection":{"auto":true}}}"#) == nil)
        #expect(refusal(#"{"general":{}}"#) == nil, "no size stated: the engine takes the extent of the objects")
        #expect(refusal(#"{"objects":[]}"#) == nil)
        #expect(refusal(#"{"general":{"orthogonalprojection":{"width":1920}}}"#)?.contains("1920 x none") == true)
        #expect(refusal(#"{"general":{"orthogonalprojection":{"width":"wide","height":1080}}}"#)?.contains("not a number x 1080") == true)
        #expect(refusal(#"{"general":{"orthogonalprojection":{"width":0,"height":0}}}"#)?.contains("0 x 0 is not usable") == true)
    }
}
