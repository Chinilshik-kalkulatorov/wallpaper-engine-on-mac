import Foundation
import SceneHostKit
import Testing

/// Regression tests for the review of 2026-11-18 (findings 4 and 5).
extension MirageHostTests {

    // MARK: Load report (finding 5)

    /// The tile's model names a file that is not a material: the engine builds no pass for it
    /// and writes no diagnostic. The report must still say so.
    @Test func anObjectThatWasNotBuiltIsAnIssueEvenWithoutADiagnostic() async throws {
        try await withMirageHost { session in
            let loaded = try await session.client.load(session.parameters("dg-notmaterial"))
            #expect(loaded.ok, "the backdrop still draws")
            #expect(loaded.drawableObjects == 2 && loaded.layersBuilt == 1)
            #expect(loaded.issues.contains { $0.object == 20 && $0.kind == "other" && $0.message.contains("not built") },
                    "\(loaded.issues)")
            #expect(!loaded.issues.contains { $0.object == 10 }, "the backdrop was built: \(loaded.issues)")
        }
    }

    /// The tile's `"image"` is the number 123: upstream did not even count it as drawable.
    @Test func anImageFieldThatIsNotAPathIsCountedAndReported() async throws {
        try await withMirageHost { session in
            let loaded = try await session.client.load(session.parameters("dg-badimage"))
            #expect(loaded.ok, "the backdrop still draws")
            #expect(loaded.drawableObjects == 2 && loaded.layersBuilt == 1)
            #expect(loaded.issues == [LoadIssue(kind: "model", object: 20, message: "\"image\" is not a model path: 123")],
                    "\(loaded.issues)")
        }
    }

    // MARK: Pause with a video texture (finding 4)

    /// Points inside the 64x64 video, which the scene draws at its own pixel size in the middle:
    /// 32x32 pixels around (320, 208) at 640x416.
    static let videoPoints = [(310, 198), (320, 208), (330, 218), (312, 216), (328, 200)]

    @Test func aPausedVideoTextureCostsNoWakeUps() async throws {
        try await withMirageHost(points: Self.videoPoints) { session in
            let loaded = try await session.client.load(session.parameters("dg-video", width: 640, height: 416))
            #expect(loaded.ok && loaded.layersBuilt == 1 && loaded.issues.isEmpty, "\(loaded.issues)")

            // The video decodes and moves.
            _ = try await session.frames(10)
            let running = try await session.frames(30)
            let first = try #require(running.first), last = try #require(running.last)
            #expect(last.pixels.contains { $0 != PixelRGBA(0, 0, 0) }, "the video is drawn: \(last.pixels)")
            #expect(first.pixels != last.pixels, "the video plays: \(first.pixels) then \(last.pixels)")

            try await session.client.pause()
            try await Task.sleep(nanoseconds: 1_000_000_000)
            let pid = try #require(session.client.hostPID)
            let before = try #require(ProcessMetrics.usage(pid: pid))
            let start = Date()
            try await Task.sleep(nanoseconds: 4_000_000_000)
            let after = try #require(ProcessMetrics.usage(pid: pid))
            let seconds = Date().timeIntervalSince(start)
            let wakeups = Double(after.idleWakeups - before.idleWakeups) / seconds
            // The stats line every 2 s is the host's own wake-up; the unpatched decoder added
            // about 57 per second (measured on this Mac).
            #expect(wakeups < 8, "wake-ups per second of the paused host: \(wakeups)")
            let cpu = after.cpuSeconds - before.cpuSeconds
            #expect(cpu < 0.04, "CPU time of the paused host over \(seconds) s: \(cpu) s")

            // Resuming starts the decoder again: the picture moves.
            try await session.client.resume()
            _ = try await session.frames(5)
            let resumed = try await session.frames(30)
            let resumedFirst = try #require(resumed.first), resumedLast = try #require(resumed.last)
            #expect(resumedFirst.pixels != resumedLast.pixels,
                    "the video plays after resume: \(resumedFirst.pixels) then \(resumedLast.pixels)")
            #expect(session.recorder.exit == nil)
        }
    }
}
