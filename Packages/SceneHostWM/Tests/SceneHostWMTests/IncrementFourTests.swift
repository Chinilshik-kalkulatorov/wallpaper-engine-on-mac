import Foundation
import SceneHostKit
import Testing

/// The optional parts of protocol v1 that this host takes (increment 4): the level of the scene's
/// sound, the engine's playback rate, a new frame rate without a load, and the count of ticks
/// that repeated the picture, which is what lets a client tell a still scene from a stopped one.
@Suite(.serialized) struct WMIncrementFourTests {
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
        let client = SceneHostClient(configuration: .init(executable: WMSupport.host), deliveryQueue: DispatchQueue(label: "test"))
        let hello = try await client.start()
        // Increment 6 added `audio` and the per-wallpaper options after these (WMIncrementSixTests).
        #expect(Array((hello.takes ?? []).prefix(5)) == ["setMuted", "setVolume", "setRate", "fps", "buttons"])
        #expect(hello.minimumRate == 0.1 && hello.maximumRate == 2, "the engine's playback rate is 10 to 200 percent")
        await client.terminate()
    }

    /// A scene in which nothing changes publishes one frame; from then on the host counts the
    /// ticks the engine completed without presenting, and says so in every `stats` line.
    @Test func aStillSceneCountsItsTicksAsUnchanged() async throws {
        try await withWMHost(points: [(160, 90)]) { session in
            let item = try WMSupport.variant(of: "dg-corners", in: session.scratch, as: "wm-still") { scene in
                let objects = try #require(scene["objects"] as? [[String: Any]])
                scene["objects"] = objects.filter { ($0["id"] as? Int) != 10 }
            }
            var parameters = session.parameters("dg-corners")
            parameters.item = item.path
            try await session.client.load(parameters)
            let recorder = session.recorder
            #expect(await WMSupport.waitUntil(timeout: 5) { recorder.frames >= 1 })
            try await Task.sleep(nanoseconds: 500_000_000)
            recorder.clear()
            let framesBefore = recorder.frames
            try await Task.sleep(nanoseconds: 4_200_000_000)
            let stats = recorder.stats
            #expect(recorder.frames - framesBefore <= 2, "next to no frame: \(recorder.frames - framesBefore)")
            #expect(stats.count >= 3, "\(stats.count) stats lines in 4 s")
            let counts = stats.map(\.unchanged)
            #expect(counts == counts.sorted(), "the count never goes back: \(counts)")
            let grown = (counts.last ?? 0) - (counts.first ?? 0)
            // 30 ticks a second for about three seconds between the first and the last line.
            #expect(grown >= 45 && grown <= 150, "the count follows the engine's ticks: \(counts)")
            #expect(stats.allSatisfy { $0.skipped == 0 }, "nothing was lost: \(stats.map(\.skipped))")

            // A resize keeps the count, as it keeps the frame numbers; a load starts it again.
            let last = try #require(counts.last)
            try await session.client.resize(width: 640, height: 360)
            recorder.clear()
            #expect(await WMSupport.waitUntil(timeout: 5) { recorder.stats.count >= 2 })
            #expect((recorder.stats.first?.unchanged ?? 0) >= last, "\(recorder.stats.map(\.unchanged)) after \(last)")
            try await session.client.load(parameters)
            recorder.clear()
            #expect(await WMSupport.waitUntil(timeout: 5) { recorder.stats.count >= 1 })
            #expect((recorder.stats.first?.unchanged ?? .max) < last, "\(recorder.stats.map(\.unchanged)) after a load, before it \(last)")
        }
    }

    /// A scene that changes on every tick has nothing to count.
    @Test func aMovingSceneCountsNextToNothing() async throws {
        try await withWMHost { session in
            try await session.client.load(session.parameters("dg-synthetic"))
            _ = try await session.frames(90)
            let stats = try #require(session.recorder.stats.last)
            #expect(stats.unchanged <= 3, "\(stats.unchanged) unchanged ticks next to \(stats.frames) frames")
        }
    }

    /// The engine's playback rate: the clock of the frames, and the picture with it (the
    /// backdrop's blue is the fraction of time / 4).
    @Test func setRateRunsTheSceneClockFasterAndSlower() async throws {
        try await withWMHost(points: [WMHostTests.backdropPoint]) { session in
            try await session.client.load(session.parameters("dg-synthetic"))
            let before = try #require(try await session.frames(5).last)

            try await session.client.setRate(2)
            try await Task.sleep(nanoseconds: 300_000_000)
            let start = try #require(try await session.frames(2).last)
            let began = Date()
            try await Task.sleep(nanoseconds: 1_500_000_000)
            let end = try #require(session.recorder.samples.last)
            let ratio = (end.time - start.time) / Date().timeIntervalSince(began)
            #expect(ratio > 1.7 && ratio < 2.3, "the clock ran \(ratio) times as fast as the wall clock")
            #expect(end.number > before.number && start.time >= before.time, "nothing was loaded again")
            for sample in SyntheticScene.awayFromWrap(session.recorder.samples).suffix(10) {
                #expect(sample.pixels[0].isClose(to: SyntheticScene.backdrop(x: 640, y: 100, time: sample.time), tolerance: 1),
                        "the picture follows the faster clock: \(sample.pixels[0]) at \(sample.time) s")
            }

            try await session.client.setRate(0.25)
            try await Task.sleep(nanoseconds: 300_000_000)
            let slowStart = try #require(try await session.frames(2).last)
            let slowBegan = Date()
            try await Task.sleep(nanoseconds: 1_500_000_000)
            let slowEnd = try #require(session.recorder.samples.last)
            let slow = (slowEnd.time - slowStart.time) / Date().timeIntervalSince(slowBegan)
            #expect(slow > 0.18 && slow < 0.33, "\(slow)")

            // Outside what the engine plays at: refused with the limits, and nothing changes.
            for rate in [3.0, 0.05] {
                let text = await refusal { try await session.client.setRate(rate) }
                #expect(text?.contains("outside 0.1...2.0") == true, "\(rate): \(text ?? "accepted")")
            }

            // A resize, which loads again inside the host, keeps the rate.
            try await session.client.resize(width: 640, height: 360)
            let resizedStart = try #require(try await session.frames(3).last)
            let resizedBegan = Date()
            try await Task.sleep(nanoseconds: 1_200_000_000)
            let resizedEnd = try #require(session.recorder.samples.last)
            let kept = (resizedEnd.time - resizedStart.time) / Date().timeIntervalSince(resizedBegan)
            #expect(kept > 0.15 && kept < 0.36, "\(kept)")
        }
        // A load can say the rate; one outside the limits is refused before anything is loaded.
        try await withWMHost { session in
            var parameters = session.parameters("dg-synthetic")
            parameters.options.rate = 4
            #expect(await session.failure(parameters).contains("outside 0.1...2.0"))
            parameters.options.rate = 2
            try await session.client.load(parameters)
            let start = try #require(try await session.frames(5).last)
            let began = Date()
            try await Task.sleep(nanoseconds: 1_200_000_000)
            let end = try #require(session.recorder.samples.last)
            let ratio = (end.time - start.time) / Date().timeIntervalSince(began)
            #expect(ratio > 1.7 && ratio < 2.3, "\(ratio)")
        }
    }

    /// A new frame rate goes to the engine's own timer: no load, the numbers and the clock go on.
    @Test func theFrameRateChangesInTheRunningScene() async throws {
        try await withWMHost { session in
            try await session.client.load(session.parameters("dg-synthetic", fps: 30))
            let before = try #require(try await session.frames(10).last)
            try await session.client.setOptions(SceneOptions(fps: 10))
            try await Task.sleep(nanoseconds: 400_000_000)
            session.recorder.clear()
            try await Task.sleep(nanoseconds: 2_000_000_000)
            let slow = session.recorder.samples
            #expect(slow.count >= 15 && slow.count <= 25, "\(slow.count) frames in 2 s at 10 per second")
            #expect((slow.first?.number ?? 0) > before.number && (slow.first?.time ?? 0) > before.time, "nothing was loaded again")
            try await session.client.setOptions(SceneOptions(fps: 60))
            try await Task.sleep(nanoseconds: 400_000_000)
            session.recorder.clear()
            try await Task.sleep(nanoseconds: 1_000_000_000)
            #expect(session.recorder.samples.count >= 45 && session.recorder.samples.count <= 70,
                    "\(session.recorder.samples.count) frames in 1 s at 60 per second")
            let text = await refusal { try await session.client.setOptions(SceneOptions(fps: 500)) }
            #expect(text?.contains("outside 1...240") == true, "\(text ?? "accepted")")
            // A resize keeps the rate that was set.
            try await session.client.setOptions(SceneOptions(fps: 10))
            try await session.client.resize(width: 640, height: 360)
            try await Task.sleep(nanoseconds: 400_000_000)
            session.recorder.clear()
            try await Task.sleep(nanoseconds: 2_000_000_000)
            #expect(session.recorder.samples.count >= 15 && session.recorder.samples.count <= 25, "\(session.recorder.samples.count)")
        }
    }

    /// The level goes to the engine while the scene runs. Whether it is quieter is not listened to.
    @Test func setVolumeIsTakenWithoutALoad() async throws {
        try await withWMHost { session in
            #expect(await refusal { try await session.client.setVolume(0.5) } == "no scene is loaded")
            #expect(await refusal { try await session.client.setRate(1.5) } == "no scene is loaded")
            #expect(await refusal { try await session.client.setOptions(SceneOptions(fps: 20)) } == "no scene is loaded")
            var parameters = session.parameters("dg-synthetic", muted: false)
            parameters.options.volume = 0.3
            try await session.client.load(parameters)
            let first = try #require(try await session.frames(5).last)
            try await session.client.setVolume(0.8)
            try await session.client.setVolume(0)
            let second = try #require(try await session.frames(5).last)
            #expect(second.number > first.number && second.time > first.time, "the scene was not loaded again")
            #expect(session.recorder.exit == nil)
        }
    }

    /// What the host leaves to the client it refuses by name; in a load the same values are ignored.
    @Test func scalingFlipAndScaleAreRefused() async throws {
        try await withWMHost(points: [WMHostTests.backdropPoint]) { session in
            var parameters = session.parameters("dg-synthetic")
            parameters.options = SceneOptions(scaling: .fit, background: "0 0 1", flip: true, scale: 0.5)
            try await session.client.load(parameters)
            let sample = try #require(SyntheticScene.awayFromWrap(try await session.frames(8)).last)
            #expect(sample.pixels[0].isClose(to: SyntheticScene.backdrop(x: 640, y: 100, time: sample.time), tolerance: 1),
                    "the picture of a plain load: \(sample.pixels[0]) at \(sample.time) s")
            #expect(await refusal { try await session.client.setOptions(SceneOptions(scaling: .fit)) } == "this host does not take scaling")
            #expect(await refusal { try await session.client.setOptions(SceneOptions(flip: true)) } == "this host does not take flip")
            #expect(await refusal { try await session.client.setOptions(SceneOptions(scale: 0.5)) } == "this host does not take scale")
            _ = try await session.frames(3)
        }
    }

    /// Found through the agent on 2026-11-18 (a `set` with a scaling mode other than `fill` sends
    /// a resize right after the load): the host crashed with a segmentation fault on the engine's
    /// render thread, which was making a Metal texture for a surface that the host had just let
    /// go of for the new pool. The surfaces of a pool now live until the engine's threads have
    /// been joined. Many frames per second and a large pool, so that the first frames of every
    /// load each make a texture, and the resize arrives at a different moment in each round.
    @Test func aResizeRightAfterALoadNeverCrashesTheHost() async throws {
        try await withWMHost(arguments: ["--pool", "8"]) { session in
            var parameters = session.parameters("dg-synthetic", fps: 240)
            for round in 0..<60 {
                parameters.width = 640 + 16 * (round % 3)
                try await session.client.load(parameters)
                try await Task.sleep(nanoseconds: UInt64(round % 12) * 1_500_000)
                try await session.client.resize(width: 480 + 16 * (round % 4), height: 272)
                #expect(session.recorder.exit == nil, "round \(round): the host \(String(describing: session.recorder.exit))")
            }
            #expect(!(try await session.frames(3)).isEmpty)
            // And an unload while frames are being drawn.
            for _ in 0..<10 {
                try await session.client.load(parameters)
                try await session.client.unload()
            }
            #expect(session.recorder.exit == nil)
        }
    }

    /// Reported during the review of this host: a start time of 1.7e308 sent through the client
    /// was accepted, because the client's encoder turned it into `null`. It arrives as sent now.
    @Test func aStartTimeBeyondTheLimitSentThroughTheClientIsRefused() async throws {
        try await withWMHost { session in
            var parameters = session.parameters("dg-synthetic")
            parameters.startTime = 1.7e308
            #expect(await session.failure(parameters).contains("above the limit of 1000000000 s"))
            parameters.startTime = 5
            try await session.client.load(parameters)
            #expect((try await session.frames(2).first?.time ?? 0) >= 5)
        }
    }
}
