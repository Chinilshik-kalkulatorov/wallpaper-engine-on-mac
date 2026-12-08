import AVFoundation
import Foundation
import Testing
@testable import AgentCore
@testable import AgentRenderers

private let ffmpegForVideoTests = RemuxCache.locateFFmpeg(environment: [:])

/// The video renderer by itself, without a window: a player plays without one. The clip is made
/// by ffmpeg for each test (160x120, 6 s, H.264 with a silent stereo track, so that switching the
/// sound on plays nothing anyone could hear). Regression tests for the review of increment 3:
/// the sound switch against a pause, and a sound switch that fails.
@Suite("Video renderer: the sound switch", .enabled(if: ffmpegForVideoTests != nil, "needs ffmpeg to generate the test clip"), .serialized)
@MainActor
struct VideoRendererTests {
    private func clip(in scratch: Scratch) async throws -> PreparedMedia {
        let ffmpeg = try #require(ffmpegForVideoTests)
        let file = scratch.url.appendingPathComponent("clip.mp4")
        let outcome = try await HelperProcess.run(executable: ffmpeg, arguments: [
            "-nostdin", "-hide_banner", "-loglevel", "error", "-y",
            "-f", "lavfi", "-i", "testsrc2=size=160x120:rate=30:duration=6",
            "-f", "lavfi", "-i", "anullsrc=r=48000:cl=stereo", "-shortest",
            "-c:v", "libx264", "-pix_fmt", "yuv420p", "-g", "15", "-c:a", "aac", file.path,
        ], timeout: 120)
        try #require(outcome.status == 0, "ffmpeg could not generate the clip: \(outcome.standardError)")
        let info = try await MediaProbe.probe(url: file).get()
        #expect(info.hasAudio && info.duration > 5)
        return PreparedMedia(original: file, playback: file, remuxed: false, info: info)
    }

    private func playing(_ media: PreparedMedia) async throws -> VideoRenderer {
        let renderer = VideoRenderer(media: media, muted: true)
        _ = try await renderer.prepare()
        #expect(!renderer.isAdvancing, "nothing plays before the session says so")
        renderer.resume()
        #expect(await sceneWait(timeout: 10) { renderer.isAdvancing && renderer.position > 0.3 }, "the clip does not play: \(renderer.position)")
        return renderer
    }

    /// The position stands (within one frame) over `seconds`.
    private func stands(_ renderer: VideoRenderer, for seconds: Double = 0.8) async throws -> Bool {
        let before = renderer.position
        try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
        return abs(renderer.position - before) < 0.05
    }

    @Test func theSoundIsSwitchedWithoutStartingOver() async throws {
        let scratch = try Scratch()
        let renderer = try await playing(try await clip(in: scratch))
        defer { renderer.teardown() }
        #expect(await sceneWait(timeout: 10) { renderer.position > 1 })
        let before = renderer.position
        #expect(try await renderer.setMuted(false) == .live)
        #expect(renderer.position >= before - 0.2, "the position went from \(before) to \(renderer.position)")
        #expect(await sceneWait(timeout: 5) { renderer.isAdvancing && renderer.position > before + 0.2 })
        #expect(try await renderer.setMuted(false) == .live, "asking twice is harmless")
        #expect(renderer.failure == nil && renderer.status.health == "ok")
    }

    /// The review: a pause that arrives while the looper is being built again was overridden,
    /// and the video played against the pause until the next watchdog round.
    @Test func aPauseDuringTheSoundSwitchStaysAPause() async throws {
        let scratch = try Scratch()
        let renderer = try await playing(try await clip(in: scratch))
        defer { renderer.teardown() }
        // The pause arrives in the middle of the switch: when the new item is being built, which
        // is after the old one was stopped and before the new one is ready.
        var pausedDuringSwitch = 0
        renderer.buildHook = { [weak renderer] _ in
            guard let renderer, renderer.switchingSound else { return }
            pausedDuringSwitch += 1
            renderer.pause(keepPicture: true)
        }
        for muted in [false, true] {
            renderer.resume()
            #expect(await sceneWait(timeout: 5) { renderer.isAdvancing })
            #expect(try await renderer.setMuted(muted) == .live)
            try await Task.sleep(nanoseconds: 300_000_000)
            #expect(!renderer.isAdvancing, "muted \(muted): the video plays against the pause")
            #expect(try await stands(renderer), "muted \(muted): the position advances against the pause")
        }
        #expect(pausedDuringSwitch == 2)
    }

    /// And the other way round: paused, the sound is switched, and a resume arrives meanwhile.
    @Test func aResumeDuringTheSoundSwitchPlays() async throws {
        let scratch = try Scratch()
        let renderer = try await playing(try await clip(in: scratch))
        defer { renderer.teardown() }
        renderer.pause(keepPicture: true)
        #expect(await sceneWait(timeout: 5) { !renderer.isAdvancing })
        let place = renderer.position
        var resumedDuringSwitch = 0
        renderer.buildHook = { [weak renderer] _ in
            guard let renderer, renderer.switchingSound else { return }
            resumedDuringSwitch += 1
            renderer.resume()
        }
        #expect(try await renderer.setMuted(false) == .live)
        renderer.buildHook = nil
        #expect(resumedDuringSwitch == 1)
        #expect(await sceneWait(timeout: 5) { renderer.isAdvancing && renderer.position > place + 0.2 },
                "the video does not play after the resume: \(renderer.position) from \(place)")

        // Paused and left alone, a switch leaves it paused at its place.
        renderer.pause(keepPicture: true)
        try await Task.sleep(nanoseconds: 200_000_000)
        let pausedAt = renderer.position
        #expect(try await renderer.setMuted(true) == .live)
        #expect(!renderer.isAdvancing && abs(renderer.position - pausedAt) < 0.3, "\(renderer.position) / \(pausedAt)")
        #expect(try await stands(renderer))
    }

    /// The review: a switch that fails left an empty player (a black window) with health ok.
    /// The looper is built again with the sound as it was, and the video goes on.
    @Test func aSoundSwitchThatFailsPutsTheVideoBackAsItWas() async throws {
        let scratch = try Scratch()
        let renderer = try await playing(try await clip(in: scratch))
        defer { renderer.teardown() }
        var reported = 0
        renderer.setFailureHandler { reported += 1 }
        #expect(await sceneWait(timeout: 10) { renderer.position > 1 })
        // The item with sound cannot be made; the muted one can.
        renderer.buildHook = { muted in
            if !muted { throw RendererError("the test said no to the item with sound") }
        }
        let before = renderer.position
        do {
            _ = try await renderer.setMuted(false)
            Issue.record("the switch succeeded")
        } catch let error as RendererError {
            #expect(error.description == "the test said no to the item with sound", "\(error.description)")
        }
        #expect(renderer.failure == nil && renderer.status.health == "ok" && reported == 0, "\(String(describing: renderer.failure))")
        #expect(renderer.position >= before - 0.2, "the place in the loop is kept: \(renderer.position) after \(before)")
        #expect(await sceneWait(timeout: 5) { renderer.isAdvancing && renderer.position > before + 0.2 }, "the video goes on")

        // The same while paused: it stays paused, with its picture.
        renderer.pause(keepPicture: true)
        try await Task.sleep(nanoseconds: 200_000_000)
        await #expect(throws: RendererError.self) { _ = try await renderer.setMuted(false) }
        #expect(renderer.failure == nil)
        #expect(try await stands(renderer))
        // Without the obstacle the switch works afterwards.
        renderer.buildHook = nil
        #expect(try await renderer.setMuted(false) == .live)
    }

    /// When the video cannot be opened again either (here: the file is gone), nothing is left to
    /// show. That is a failure of the renderer, reported at once, not a healthy black window.
    @Test func aSoundSwitchThatCannotGoBackIsAFailureOfTheRenderer() async throws {
        let scratch = try Scratch()
        let media = try await clip(in: scratch)
        let renderer = try await playing(media)
        defer { renderer.teardown() }
        var reported = 0
        renderer.setFailureHandler { reported += 1 }
        try FileManager.default.removeItem(at: media.playback)
        do {
            _ = try await renderer.setMuted(false)
            Issue.record("the switch succeeded without its file")
        } catch let error as RendererError {
            #expect(error.description.contains("the video could not be opened again either"), "\(error.description)")
        }
        let failure = try #require(renderer.failure)
        #expect(failure.hasPrefix("the sound could not be switched (") && failure.contains("the video could not be opened again as it was"), "\(failure)")
        #expect(renderer.status.health == "failed" && renderer.status.failure == failure)
        #expect(reported == 1, "the session hears of it at once")
        #expect(!renderer.isAdvancing)
        // A failed renderer refuses further switches with the reason and does not pretend to play.
        await #expect(throws: RendererError.self) { _ = try await renderer.setMuted(true) }
        renderer.resume()
        try await Task.sleep(nanoseconds: 200_000_000)
        #expect(!renderer.isAdvancing && reported == 1)
    }
}
