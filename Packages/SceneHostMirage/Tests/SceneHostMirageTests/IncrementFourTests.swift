import Foundation
import SceneHostKit
import Testing

/// The optional parts of protocol v1 that the mirage host takes (increment 4): the level of the
/// scene's sound, the rate of the scene clock, and a new frame rate without a load. Scaling, flip
/// and render scale it does not take: the engine has none of them, and the client does them.
@Suite(.serialized) struct MirageIncrementFourTests {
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

    @Test func helloSaysWhatTheEngineTakes() async throws {
        let client = SceneHostClient(configuration: .init(executable: MirageSupport.host), deliveryQueue: DispatchQueue(label: "test"))
        let hello = try await client.start()
        #expect(hello.takes == ["setMuted", "setVolume", "setRate", "fps"])
        #expect(hello.minimumRate == nil && hello.maximumRate == nil, "the clock is the runtime's: any rate")
        await client.terminate()
    }

    /// What the engine has not, it refuses by name, and the scene goes on.
    @Test func scalingFlipAndScaleAreRefused() async throws {
        try await withMirageHost(points: [MirageHostTests.backdropPoint]) { session in
            try await session.client.load(session.parameters("dg-synthetic"))
            let first = try #require(try await session.frames(3).last)
            #expect(await refusal { try await session.client.setOptions(SceneOptions(scaling: .fit)) } == "this host does not take scaling")
            #expect(await refusal { try await session.client.setOptions(SceneOptions(flip: true)) } == "this host does not take flip")
            #expect(await refusal { try await session.client.setOptions(SceneOptions(scale: 0.5)) } == "this host does not take scale")
            // In a load the same values are ignored: the picture is the one of a plain load.
            var parameters = session.parameters("dg-synthetic")
            parameters.options = SceneOptions(scaling: .fit, background: "0 0 1", flip: true, scale: 0.5)
            let loaded = try await session.client.load(parameters)
            #expect(loaded.ok)
            let sample = try #require(SyntheticScene.awayFromWrap(try await session.frames(8)).last)
            #expect(sample.pixels[0].isClose(to: SyntheticScene.backdrop(x: 640, y: 100, time: sample.time), tolerance: 1),
                    "\(sample.pixels[0]) at \(sample.time) s")
            _ = first
        }
    }

    /// The scene clock runs at the rate: the times of the frames, and the picture with them (the
    /// backdrop's blue is the fraction of time / 4).
    @Test func setRateRunsTheSceneClockFasterAndSlower() async throws {
        try await withMirageHost(points: [MirageHostTests.backdropPoint]) { session in
            try await session.client.load(session.parameters("dg-synthetic"))
            let before = try #require(try await session.frames(5).last)

            try await session.client.setRate(3)
            let start = try #require(try await session.frames(2).last)
            let began = Date()
            try await Task.sleep(nanoseconds: 1_200_000_000)
            let fast = SyntheticScene.awayFromWrap(session.recorder.samples)
            let end = try #require(session.recorder.samples.last)
            let ratio = (end.time - start.time) / Date().timeIntervalSince(began)
            #expect(ratio > 2.4 && ratio < 3.6, "the clock ran \(ratio) times as fast as the wall clock")
            #expect(start.time >= before.time && end.number > before.number, "nothing was loaded again")
            for sample in fast.suffix(10) {
                #expect(sample.pixels[0].isClose(to: SyntheticScene.backdrop(x: 640, y: 100, time: sample.time), tolerance: 1),
                        "the picture follows the faster clock: \(sample.pixels[0]) at \(sample.time) s")
            }

            try await session.client.setRate(0.25)
            let slowStart = try #require(try await session.frames(2).last)
            let slowBegan = Date()
            try await Task.sleep(nanoseconds: 1_200_000_000)
            let slowEnd = try #require(session.recorder.samples.last)
            let slow = (slowEnd.time - slowStart.time) / Date().timeIntervalSince(slowBegan)
            #expect(slow > 0.18 && slow < 0.33, "\(slow)")

            // A load can say the rate.
            var parameters = session.parameters("dg-synthetic")
            parameters.options.rate = 2
            try await session.client.load(parameters)
            let loadedStart = try #require(try await session.frames(3).last)
            let loadedBegan = Date()
            try await Task.sleep(nanoseconds: 1_000_000_000)
            let loadedEnd = try #require(session.recorder.samples.last)
            let loadedRatio = (loadedEnd.time - loadedStart.time) / Date().timeIntervalSince(loadedBegan)
            #expect(loadedRatio > 1.6 && loadedRatio < 2.4, "\(loadedRatio)")
        }
    }

    /// A new frame rate without a load: the frame numbers and the clock go on.
    @Test func theFrameRateChangesInTheRunningScene() async throws {
        try await withMirageHost { session in
            try await session.client.load(session.parameters("dg-synthetic", fps: 30))
            let before = try #require(try await session.frames(10).last)
            try await session.client.setOptions(SceneOptions(fps: 10))
            try await Task.sleep(nanoseconds: 300_000_000)
            session.recorder.clear()
            try await Task.sleep(nanoseconds: 2_000_000_000)
            let slow = session.recorder.samples
            #expect(slow.count >= 15 && slow.count <= 25, "\(slow.count) frames in 2 s at 10 per second")
            #expect((slow.first?.number ?? 0) > before.number && (slow.first?.time ?? 0) > before.time)
            try await session.client.setOptions(SceneOptions(fps: 60))
            try await Task.sleep(nanoseconds: 300_000_000)
            session.recorder.clear()
            try await Task.sleep(nanoseconds: 1_000_000_000)
            #expect(session.recorder.samples.count >= 45, "\(session.recorder.samples.count) frames in 1 s at 60 per second")
        }
    }

    /// The level reaches the engine's sound player (its application volume). Whether it is
    /// quieter cannot be heard by a test: the file is digital silence.
    @Test func setVolumeReachesTheSoundPlayer() async throws {
        try await withMirageHost(points: [(160, 90)]) { session in
            let recorder = session.recorder
            let item = try MirageHostTests().makeSoundItem(in: session.scratch)
            var parameters = session.parameters("dg-corners", muted: false)
            parameters.item = item.path
            parameters.options.volume = 0.4
            let loaded = try await session.client.load(parameters)
            #expect(loaded.diagnostics.contains("1 sound object(s) playing"), "\(loaded.diagnostics)")
            let first = try #require(try await session.frames(3).last)

            try await session.client.setVolume(0.25)
            #expect(await MirageSupport.waitUntil(timeout: 5) { recorder.logs.contains("scene sound volume 0.25") }, "\(recorder.logs)")
            let second = try #require(try await session.frames(3).last)
            #expect(second.number > first.number, "the scene was not loaded again")

            // While the sound is off the level is kept for the player a later switch builds.
            try await session.client.setMuted(true)
            try await session.client.setVolume(0.75)
            #expect(await MirageSupport.waitUntil(timeout: 5) {
                recorder.logs.contains("scene sound volume 0.75 (the sound is off; kept for when it is switched on)")
            }, "\(recorder.logs)")
            try await session.client.setMuted(false)
            _ = try await session.frames(3)
        }
        try await withMirageHost { session in
            #expect(await refusal { try await session.client.setVolume(0.5) } == "no scene is loaded")
        }
    }
}
