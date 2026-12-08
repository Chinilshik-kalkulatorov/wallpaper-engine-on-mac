import Foundation
import Testing
@testable import AgentCore

/// These tests run the real pipeline without a screen: ffmpeg generates tiny clips, AVFoundation
/// probes them, the remuxer converts what AVFoundation cannot open. They are skipped (and reported
/// as skipped) when no ffmpeg is installed.
private let installedFFmpeg = RemuxCache.locateFFmpeg(environment: [:])

private func generate(_ name: String, codec: [String], in scratch: Scratch, audio: Bool = false) async throws -> URL {
    let ffmpeg = try #require(installedFFmpeg)
    let output = scratch.url.appendingPathComponent(name)
    var arguments = ["-nostdin", "-hide_banner", "-loglevel", "error", "-y",
                     "-f", "lavfi", "-i", "testsrc2=size=160x120:rate=30:duration=1"]
    if audio { arguments += ["-f", "lavfi", "-i", "anullsrc=r=48000:cl=stereo", "-shortest"] }
    arguments += codec + [output.path]
    let outcome = try await HelperProcess.run(executable: ffmpeg, arguments: arguments, timeout: 120)
    try #require(outcome.status == 0, "ffmpeg could not generate \(name): \(outcome.standardError)")
    return output
}

@Suite("Media probing and remuxing", .enabled(if: installedFFmpeg != nil, "needs ffmpeg to generate test clips"), .serialized)
struct MediaTests {
    init() {
        MediaProbe.registerSupplementalDecoders()
    }

    private func preparer(_ scratch: Scratch, ffmpeg: URL? = installedFFmpeg, probeTimeout: TimeInterval = TimeLimits.probe) -> MediaPreparer {
        MediaPreparer(remuxer: Remuxer(cacheDirectory: scratch.url.appendingPathComponent("cache/remux"), ffmpeg: ffmpeg,
                                       diskReserveBytes: 1 << 20), probeTimeout: probeTimeout)
    }

    @Test func h264InMP4PlaysDirectly() async throws {
        let scratch = try Scratch()
        let clip = try await generate("plain.mp4", codec: ["-c:v", "libx264", "-pix_fmt", "yuv420p"], in: scratch)
        let prepared = try await preparer(scratch).prepare(clip).get()
        #expect(!prepared.remuxed)
        #expect(prepared.playback == clip)
        #expect(prepared.info.codec == "avc1")
        #expect(prepared.info.width == 160 && prepared.info.height == 120)
        #expect(abs(prepared.info.frameRate - 30) < 0.5)
        #expect(abs(prepared.info.duration - 1) < 0.1)
        #expect(!prepared.info.hasAudio)
        #expect(!FileManager.default.fileExists(atPath: scratch.url.appendingPathComponent("cache/remux").path))
    }

    @Test func vp9WebMIsRemuxedIntoTheCacheWithoutReencoding() async throws {
        let scratch = try Scratch()
        let clip = try await generate("loop.webm", codec: ["-c:v", "libvpx-vp9", "-b:v", "200k", "-pix_fmt", "yuv420p"], in: scratch)
        // AVFoundation itself cannot open the container.
        guard case .failure = await MediaProbe.probe(url: clip) else {
            Issue.record("AVFoundation opened a WebM file directly; the remux path is not exercised")
            return
        }
        let pipeline = preparer(scratch)
        let prepared = try await pipeline.prepare(clip).get()
        #expect(prepared.remuxed)
        #expect(prepared.original == clip)
        #expect(prepared.playback.deletingLastPathComponent().path == scratch.url.appendingPathComponent("cache/remux").path)
        #expect(prepared.playback.lastPathComponent == RemuxCache.fileName(for: try RemuxCache.fingerprint(of: clip)))
        #expect(prepared.info.codec == "vp09")  // the stream was copied, not transcoded
        #expect(prepared.info.width == 160 && prepared.info.height == 120)

        // The second request reuses the cache entry instead of running ffmpeg again.
        let modified = try FileManager.default.attributesOfItem(atPath: prepared.playback.path)[.creationDate] as? Date
        let again = try await pipeline.remuxer.remux(source: clip)
        #expect(again.fromCache)
        #expect(again.url == prepared.playback)
        #expect(try FileManager.default.attributesOfItem(atPath: again.url.path)[.creationDate] as? Date == modified)
        // No partial files are left behind.
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: prepared.playback.deletingLastPathComponent().path)
        #expect(leftovers == [prepared.playback.lastPathComponent])
    }

    @Test func webMWithoutFFmpegFailsExplicitly() async throws {
        let scratch = try Scratch()
        let clip = try await generate("loop.webm", codec: ["-c:v", "libvpx-vp9", "-b:v", "200k"], in: scratch)
        let result = await preparer(scratch, ffmpeg: nil).prepare(clip)
        guard case .failure(let error) = result else {
            Issue.record("a WebM file must not be reported as playable without ffmpeg")
            return
        }
        #expect(error.description.contains("cannot play loop.webm"))
        #expect(error.description.contains("ffmpeg is not installed"))
    }

    @Test func vp8CannotBeRemuxedAndSaysSo() async throws {
        let scratch = try Scratch()
        let clip = try await generate("old.webm", codec: ["-c:v", "libvpx", "-b:v", "200k"], in: scratch)
        let result = await preparer(scratch).prepare(clip)
        guard case .failure(let error) = result else {
            Issue.record("VP8 has no decoder on this Mac; it must not be reported as playable")
            return
        }
        #expect(error.description.contains("cannot play old.webm"))
        // Nothing unusable stays in the cache.
        let cache = scratch.url.appendingPathComponent("cache/remux").path
        let leftovers = (try? FileManager.default.contentsOfDirectory(atPath: cache)) ?? []
        #expect(leftovers.isEmpty)
    }

    @Test func aFileThatIsNotMediaFailsExplicitly() async throws {
        let scratch = try Scratch()
        let file = try scratch.write("notes.mp4", "this is not a video")
        let result = await preparer(scratch).prepare(file)
        guard case .failure(let error) = result else {
            Issue.record("a text file must not be reported as playable")
            return
        }
        #expect(error.description.contains("cannot play notes.mp4"))
    }

    @Test func remuxKeepsAnOpusAudioTrack() async throws {
        let scratch = try Scratch()
        let clip = try await generate("sound.webm", codec: ["-c:v", "libvpx-vp9", "-b:v", "200k", "-c:a", "libopus"], in: scratch, audio: true)
        let prepared = try await preparer(scratch).prepare(clip).get()
        #expect(prepared.remuxed)
        #expect(prepared.info.hasAudio)
    }

    // MARK: Review regressions

    @Test func hevcInMatroskaIsRemuxedWithTheTagAVFoundationPlays() async throws {
        let scratch = try Scratch()
        let clip = try await generate("film.mkv", codec: ["-c:v", "hevc_videotoolbox", "-f", "matroska"], in: scratch)
        let prepared = try await preparer(scratch).prepare(clip).get()
        #expect(prepared.remuxed)
        // A plain stream copy writes the sample entry as "hev1", which AVFoundation refuses.
        #expect(prepared.info.codec == "hvc1")
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: prepared.playback.deletingLastPathComponent().path)
        #expect(leftovers == [prepared.playback.lastPathComponent])
    }

    @Test func anMP4TaggedHev1IsRetagged() async throws {
        let scratch = try Scratch()
        let clip = try await generate("tagged.mp4", codec: ["-c:v", "hevc_videotoolbox", "-tag:v", "hev1"], in: scratch)
        guard case .failure(.notDecodable(codec: "hev1")) = await MediaProbe.probe(url: clip) else {
            Issue.record("AVFoundation accepted an hev1-tagged MP4 directly; the retag path is not exercised")
            return
        }
        let prepared = try await preparer(scratch).prepare(clip).get()
        #expect(prepared.remuxed)
        #expect(prepared.info.codec == "hvc1")
    }

    @Test func aStillImageIsNotAVideoWallpaper() async throws {
        let scratch = try Scratch()
        let picture = try await generate("still.jpg", codec: ["-frames:v", "1"], in: scratch)
        let result = await preparer(scratch).prepare(picture)
        guard case .failure(let error) = result else {
            Issue.record("a JPEG must not be accepted as a video wallpaper")
            return
        }
        #expect(error.description.contains("cannot play still.jpg"))
        #expect(error.description.contains("a still image or a single frame, not a video"))
        // The one-frame MP4 that ffmpeg makes of a picture does not stay in the cache.
        let leftovers = (try? FileManager.default.contentsOfDirectory(atPath: scratch.url.appendingPathComponent("cache/remux").path)) ?? []
        #expect(leftovers.isEmpty)
    }

    @Test func anAudioFileWithCoverArtIsNotAVideoWallpaper() async throws {
        let scratch = try Scratch()
        let ffmpeg = try #require(installedFFmpeg)
        let cover = try await generate("cover.jpg", codec: ["-frames:v", "1"], in: scratch)
        let song = scratch.url.appendingPathComponent("song.mp3")
        let outcome = try await HelperProcess.run(executable: ffmpeg, arguments: [
            "-nostdin", "-hide_banner", "-loglevel", "error", "-y", "-f", "lavfi", "-i", "sine=duration=1",
            "-i", cover.path, "-map", "0:a", "-map", "1:v", "-c:a", "libmp3lame", "-c:v", "copy",
            "-id3v2_version", "3", "-disposition:v", "attached_pic", song.path], timeout: 120)
        try #require(outcome.status == 0, "ffmpeg could not generate song.mp3: \(outcome.standardError)")
        let result = await preparer(scratch).prepare(song)
        guard case .failure(let error) = result else {
            Issue.record("an MP3 with cover art must not be accepted as a video wallpaper")
            return
        }
        #expect(error.description.contains("cannot play song.mp3"))
        #expect(error.description.contains("no video stream"))
        let leftovers = (try? FileManager.default.contentsOfDirectory(atPath: scratch.url.appendingPathComponent("cache/remux").path)) ?? []
        #expect(leftovers.isEmpty)
    }

    @Test func aVideoOfAFewFramesIsRefused() async throws {
        let scratch = try Scratch()
        let clip = try await generate("blink.mp4", codec: ["-c:v", "libx264", "-pix_fmt", "yuv420p", "-frames:v", "3"], in: scratch)
        let result = await preparer(scratch).prepare(clip)
        guard case .failure(let error) = result else {
            Issue.record("a 0.1 s clip would loop ten times per second; it must be refused")
            return
        }
        #expect(error.description.contains("cannot play blink.mp4"))
        #expect(error.description.contains("0.10 s"))
    }

    @Test func aSymbolicLinkIsPreparedLikeItsTarget() async throws {
        let scratch = try Scratch()
        let clip = try await generate("real.webm", codec: ["-c:v", "libvpx-vp9", "-b:v", "200k", "-pix_fmt", "yuv420p"], in: scratch)
        let link = scratch.url.appendingPathComponent("link.webm")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: clip)
        let item = try ItemResolver.resolve(path: link.path).get()
        let prepared = try await preparer(scratch).prepare(item.media).get()
        #expect(prepared.remuxed)
        // The cache entry belongs to the file the link points at, so a link that is redirected
        // does not keep playing the copy of its old target.
        #expect(prepared.playback.lastPathComponent == RemuxCache.fileName(for: try RemuxCache.fingerprint(of: clip)))
        #expect(try RemuxCache.fingerprint(of: link) == RemuxCache.fingerprint(of: clip))
    }

    @Test func allFFmpegWorkOfOneRequestSharesOneDeadline() async throws {
        let scratch = try Scratch()
        let clip = try await generate("late.webm", codec: ["-c:v", "libvpx-vp9", "-b:v", "200k"], in: scratch)
        let remuxer = Remuxer(cacheDirectory: scratch.url.appendingPathComponent("cache/remux"), ffmpeg: installedFFmpeg,
                              timeout: 60, diskReserveBytes: 1 << 20)
        await #expect(throws: RemuxError.timedOut(seconds: 60)) {
            try await remuxer.remux(source: clip, deadline: Date().addingTimeInterval(-1))
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: remuxer.cacheDirectory.path).isEmpty)
    }

    @Test func evictionKeepsTheCacheUnderItsLimit() async throws {
        let scratch = try Scratch()
        let cache = scratch.url.appendingPathComponent("cache/remux")
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        for (index, name) in ["a.mp4", "b.mp4", "c.mp4"].enumerated() {
            let file = cache.appendingPathComponent(name)
            try Data(count: 1000).write(to: file)
            try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(Double(index - 10) * 60)], ofItemAtPath: file.path)
        }
        try Data(count: 10).write(to: cache.appendingPathComponent("unrelated.txt"))
        Remuxer(cacheDirectory: cache, ffmpeg: nil, limitBytes: 2500).evict(keep: ["a.mp4"])
        let left = try FileManager.default.contentsOfDirectory(atPath: cache.path).sorted()
        #expect(left == ["a.mp4", "c.mp4", "unrelated.txt"])
    }

    /// Kept last in this suite: for as long as AVFoundation is stuck on the pipe, its later attempts
    /// to open files it does not know (WebM) wait as well. The test releases it before it ends.
    @Test func aFileThatNeverAnswersIsGivenUpOn() async throws {
        // A named pipe nobody writes to: opening it blocks for ever. (The item resolver refuses
        // pipes; this is the second line of defence, for a file on a volume that stopped answering.)
        let scratch = try Scratch()
        let pipe = scratch.url.appendingPathComponent("stuck.mp4")
        #expect(mkfifo(pipe.path, 0o600) == 0)
        let started = Date()
        let result = await preparer(scratch, probeTimeout: 1).prepare(pipe)
        #expect(Date().timeIntervalSince(started) < 10)

        // Release the readers AVFoundation left behind: it opens the pipe more than once, and each
        // open returns when a writer appears and sees the end of the data when the writer goes.
        var lastOpened = Date()
        let releaseStarted = Date()
        while Date().timeIntervalSince(lastOpened) < 1.5, Date().timeIntervalSince(releaseStarted) < 15 {
            let writer = open(pipe.path, O_WRONLY | O_NONBLOCK)
            if writer >= 0 {
                close(writer)
                lastOpened = Date()
            }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        let unknown = try scratch.write("notes.webm", "this is not a video")
        #expect(await MediaProbe.probe(url: unknown, timeout: 10) != .failure(.timedOut(seconds: 10)),
                "AVFoundation is still stuck on the pipe; later media tests would time out")

        guard case .failure(let error) = result else {
            Issue.record("a named pipe must not be reported as playable")
            return
        }
        #expect(error.description.contains("cannot play stuck.mp4"))
        #expect(error.description.contains("did not answer within 1 s"))
        // ffmpeg was not started on it: the cache folder was never created.
        #expect(!FileManager.default.fileExists(atPath: scratch.url.appendingPathComponent("cache/remux").path))
    }
}

@Suite("Helper processes")
struct HelperProcessTests {
    @Test func reportsExitStatusAndStandardError() async throws {
        let outcome = try await HelperProcess.run(executable: URL(fileURLWithPath: "/bin/sh"),
                                                  arguments: ["-c", "echo problem >&2; exit 7"], timeout: 10)
        #expect(outcome.status == 7)
        #expect(outcome.standardError == "problem\n")
        #expect(!outcome.timedOut)
    }

    @Test func aHelperThatHangsIsEnded() async throws {
        let started = Date()
        let outcome = try await HelperProcess.run(executable: URL(fileURLWithPath: "/bin/sleep"), arguments: ["30"], timeout: 0.5)
        #expect(outcome.timedOut)
        #expect(Date().timeIntervalSince(started) < 10)
    }

    @Test func aHelperThatIgnoresTheRequestToEndIsKilled() async throws {
        let started = Date()
        let outcome = try await HelperProcess.run(executable: URL(fileURLWithPath: "/bin/sh"),
                                                  arguments: ["-c", "trap '' TERM; while :; do sleep 1; done"],
                                                  timeout: 0.5, killGrace: 0.5)
        #expect(outcome.timedOut)
        #expect(outcome.status == SIGKILL)
        #expect(Date().timeIntervalSince(started) < 10)
    }

    @Test func aMissingExecutableThrows() async {
        await #expect(throws: (any Error).self) {
            try await HelperProcess.run(executable: URL(fileURLWithPath: "/nonexistent/tool"), arguments: [], timeout: 1)
        }
    }

    @Test func cancellingTheWaitingTaskEndsTheHelper() async throws {
        let started = Date()
        let task = Task {
            try await HelperProcess.run(executable: URL(fileURLWithPath: "/bin/sleep"), arguments: ["30"], timeout: 60)
        }
        try await Task.sleep(nanoseconds: 300_000_000)
        task.cancel()
        let outcome = try await task.value
        #expect(outcome.cancelled)
        #expect(!outcome.timedOut)
        #expect(outcome.status != 0)
        #expect(Date().timeIntervalSince(started) < 10)
    }

    @Test func aTaskCancelledBeforeTheLaunchEndsTheHelperToo() async throws {
        let started = Date()
        let task = Task {
            // Cancelled before the helper exists.
            while !Task.isCancelled { await Task.yield() }
            return try await HelperProcess.run(executable: URL(fileURLWithPath: "/bin/sleep"), arguments: ["30"], timeout: 60)
        }
        task.cancel()
        let outcome = try await task.value
        #expect(outcome.cancelled)
        #expect(Date().timeIntervalSince(started) < 10)
    }

    @Test func errorFilesOfDeadProcessesAreRemoved() throws {
        let scratch = try Scratch()
        let dead = try scratch.write("driftglass-helper-4242-AAAA.err", "")
        let alive = try scratch.write("driftglass-helper-4243-BBBB.err", "")
        let own = try scratch.write("driftglass-helper-\(getpid())-CCCC.err", "")
        let unrelated = try scratch.write("something-else.err", "")
        let legacy = try scratch.write("driftglass-helper-6F9619FF-8B86-D011-B42D-00C04FC964FF.err", "")
        let removed = HelperProcess.removeStaleErrorFiles(in: scratch.url) { $0 == 4243 }
        #expect(removed == 1)
        let manager = FileManager.default
        #expect(!manager.fileExists(atPath: dead.path))
        for kept in [alive, own, unrelated, legacy] {
            #expect(manager.fileExists(atPath: kept.path))
        }
    }

    @Test func pidsAreReadFromFileNames() {
        #expect(HelperProcess.ownerPID(ofFileNamed: ".partial-123-ABCD.mp4", prefix: ".partial-") == 123)
        #expect(HelperProcess.ownerPID(ofFileNamed: ".partial-ABCD.mp4", prefix: ".partial-") == nil)
        #expect(HelperProcess.ownerPID(ofFileNamed: ".partial--5-x.mp4", prefix: ".partial-") == nil)
        #expect(HelperProcess.ownerPID(ofFileNamed: "other-123-x", prefix: ".partial-") == nil)
        #expect(HelperProcess.ownerPID(ofFileNamed: ".partial-99999999999999999999-x", prefix: ".partial-") == nil)
        #expect(HelperProcess.isAlive(getpid()))
        #expect(!HelperProcess.isAlive(0))
    }
}
