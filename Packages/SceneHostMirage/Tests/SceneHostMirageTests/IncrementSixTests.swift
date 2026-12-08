import Foundation
import SceneHostKit
import Testing

/// Increment 6 against the mirage host, which takes none of it: the `audio` request and
/// Wallpaper Engine's per-wallpaper options are refused by name, the same names in a `load` are
/// ignored, and its `stats` say nothing about sound. The agent then gives its scenes silence and
/// applies the colour options to the layer itself (contract of increment 6).
@Suite(.serialized) struct MirageIncrementSixTests {
    private func refusal(_ body: () async throws -> Void) async -> String? {
        do {
            try await body()
            return nil
        } catch SceneHostClientError.requestFailed(let text) {
            return text
        } catch {
            return "another error: \(error)"
        }
    }

    @Test func helloListsNoneOfIt() async throws {
        let client = SceneHostClient(configuration: .init(executable: MirageSupport.host), deliveryQueue: DispatchQueue(label: "test"))
        let hello = try await client.start()
        #expect(!hello.doesTake(HostTake.audio) && HostTake.engineOptions.allSatisfy { !hello.doesTake($0) })
        await client.terminate()
    }

    @Test func soundAndTheEngineOptionsAreRefusedByNameAndTheScenePlaysOn() async throws {
        try await withMirageHost(points: [MirageHostTests.backdropPoint]) { session in
            // Without a scene, and with one.
            #expect(await refusal { try await session.client.setAudio(ring: "/tmp/none.ring", enabled: true) } == "this host does not take audio")
            var parameters = session.parameters("dg-synthetic")
            parameters.options = SceneOptions(color: true, brightness: 100, saturation: 0, filter: "lutx32_daisy", parallax: false)
            let loaded = try await session.client.load(parameters)
            #expect(loaded.ok, "the names of increment 6 in a load are ignored")
            let sample = try #require(SyntheticScene.awayFromWrap(try await session.frames(8)).last)
            #expect(sample.pixels[0].isClose(to: SyntheticScene.backdrop(x: 640, y: 100, time: sample.time), tolerance: 1),
                    "the picture of a plain load: \(sample.pixels[0])")
            #expect(await refusal { try await session.client.setAudio(ring: nil, enabled: false) } == "this host does not take audio")
            #expect(await refusal { try await session.client.setOptions(SceneOptions(color: true, hue: 75)) } == "this host does not take color, hue")
            #expect(await refusal { try await session.client.setOptions(SceneOptions(filter: "", parallax: true)) } == "this host does not take filter, parallax")
            let recorder = session.recorder
            #expect(await MirageSupport.waitUntil(timeout: 5) { !recorder.stats.isEmpty })
            let stats = try #require(recorder.stats.last)
            #expect(stats.readsAudio == nil && stats.audioFrames == nil && stats.audioPeak == nil)
            _ = try await session.frames(3)
            #expect(recorder.exit == nil)
        }
    }
}
