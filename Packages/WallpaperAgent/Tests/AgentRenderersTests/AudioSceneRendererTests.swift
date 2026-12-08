import AppKit
import Foundation
import QuartzCore
import SceneHostKit
import Testing
@testable import AgentCore
@testable import AgentRenderers

/// The scene side of audio response (docs/02-architecture.md, "Scenes" and "Picture check"),
/// against `scenehost-test`, which takes `audio`, says `readsAudio` with `--reads-audio`, and
/// draws a pink bar of the ring's loudness at its bottom left while it is handed sound. The ring
/// is SceneHostKit's own, written by its `AudioRingPump` with a synthetic tone: no device.
///
/// Part of the one suite of scene renderer tests (they count the host processes of the test
/// process).
extension SceneRendererTests {
    private func audioSetup(_ item: TestSceneItem, _ engine: String, _ arguments: [String] = []) -> SceneSetup {
        let base = item.setup()
        return SceneSetup(engine: engine, hostExecutable: TestBinaries.testHost, hostArguments: arguments, assets: base.assets,
                          cacheDirectory: base.cacheDirectory, storageDirectory: base.storageDirectory, itemKey: "item", idleSeconds: 60)
    }

    private func audioConfiguration(_ item: TestSceneItem, plan: ScenePlan, log: LogLines) -> SceneRenderer.Configuration {
        var configuration = SceneRenderer.Configuration(item: item.item.folder ?? item.scratch.url, plan: plan,
                                                        target: RenderTarget(pointWidth: 320, pointHeight: 200, scale: 1, frameRate: 60))
        configuration.properties = PropertySet(item: item.item).payload()
        configuration.hostStandardError = URL(fileURLWithPath: "/dev/null")
        // The contract's look times: the host's first `stats` line (which says that the scene
        // reads sound) comes about two seconds after its start.
        configuration.pictureLookTimes = PictureCheck.lookTimes
        configuration.log = { log.append($0) }
        return configuration
    }

    /// A ring with a tone pumped into it at real speed, in a folder of its own.
    final class TonedRing {
        let folder: URL
        let file: AudioRingFile
        let pump: AudioRingPump

        init(_ signal: String = "tone:760@-6") throws {
            folder = FileManager.default.temporaryDirectory.appendingPathComponent("dg-ring-\(UUID().uuidString.prefix(8))", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            file = try AudioRingFile.create(at: folder.appendingPathComponent("pcm.ring").path)
            pump = AudioRingPump(file: file, source: try AudioTestSource(signal: try AudioTestSignal.parse(signal), sampleRate: 48_000))
            pump.start()
        }

        var path: String { file.path }

        func end() {
            pump.stop()
            try? FileManager.default.removeItem(at: folder)
        }
    }

    /// The colour at the bottom left of the frame in the layer, where the test host draws its bar.
    private func barCorner(_ layers: SceneLayers) -> RGB? {
        layers.livePixel(0.03, 0.98)
    }

    /// A scene that reads sound and hears none: every look finds one flat colour, and none of them
    /// counts. The picture stays `unchecked` (the status and a note say it waits for sound), and
    /// under `auto` no other engine is started. Then the ring with a tone: the host hears it
    /// (`audioFrames`, `audioPeak`, `hearsSound`), draws its bar, and the next look finds more
    /// than one colour: `ok`, with the first engine. Sound off again: silence.
    @Test func aSceneThatReadsSoundIsNotJudgedFromSilentLooksAndHearsTheRing() async throws {
        let item = try TestSceneItem()
        let log = LogLines()
        let plan = ScenePlan(request: "auto", candidates: [audioSetup(item, "first", ["--reads-audio", "--picture", "flat"]),
                                                           audioSetup(item, "second")])
        let (renderer, layers) = try await started(audioConfiguration(item, plan: plan, log: log))
        var changes = 0
        renderer.setAudioChangeHandler { changes += 1 }
        #expect(await sceneWait(timeout: 6) { renderer.readsAudio }, "the host says the scene reads sound")
        #expect(changes >= 1, "the session hears of it at once")
        // Four looks would have been taken by 4 s of playing; wait well beyond.
        try await Task.sleep(nanoseconds: 7_000_000_000)
        var status = try scene(renderer)
        // Looks taken before the host said that the scene reads sound (its first `stats` line,
        // about two seconds after the start, the second look's time) count as ordinary looks;
        // none of them can conclude (the last look waits for that line). Usually that is one
        // look; under a full run with the machine loaded the line once came after the second
        // (pictureLooks 2; review fixes of increment 9). What must hold: no look taken after
        // that line counts, and the check has not concluded.
        let lines = log.all
        let known = lines.firstIndex { $0.contains("the scene reads the audio spectrum") }
        let counted = lines.indices.filter { lines[$0].contains("picture check (first): look ") }
        #expect(known != nil, "\(lines)")
        #expect(counted.allSatisfy { $0 < (known ?? -1) }, "a look counted after the host said the scene reads sound: \(lines)")
        #expect(status.engine == "first" && status.picture == "unchecked" && (status.pictureLooks ?? 9) < PictureCheck.lookTimes.count,
                "\(status); \(MachineLoad.summary())")
        if (status.pictureLooks ?? 0) > 1 { print("MEASURE \(status.pictureLooks ?? 0) looks counted before the host said the scene reads sound") }
        #expect(status.pictureWaitsForSound == true && status.readsAudio == true && status.hearsSound == false)
        #expect(status.audioFeed == "silence", "the host was told: no ring")
        #expect(status.hostStarts == 1 && (status.tried ?? []).isEmpty, "no other engine was started from a silent look")
        #expect(renderer.status.notes.contains { $0.hasPrefix(SceneRenderer.waitsForSoundNote) }, "\(renderer.status.notes)")
        #expect(log.all.contains { $0.contains("heard none: the look does not count") }, "\(log.all)")

        let ring = try TonedRing()
        defer { ring.end() }
        renderer.setAudioFeed(AudioFeed(ring: ring.path, enabled: true))
        #expect(await sceneWait(timeout: 10) { (try? scene(renderer).hearsSound) == true }, "\(String(describing: renderer.status.scene))")
        status = try scene(renderer)
        #expect(status.audioFeed == "sound" && (status.audioFrames ?? 0) > 4800 && (status.audioPeak ?? 0) > 0.4, "\(status)")
        #expect(await sceneWait(timeout: 10) { (try? scene(renderer).picture) == "ok" }, "a look with sound finds the bar: \(String(describing: renderer.status.scene))")
        status = try scene(renderer)
        #expect(status.engine == "first" && status.hostStarts == 1, "still the engine that reads sound")
        #expect(await sceneWait(timeout: 5) { barCorner(layers).map { $0.red > 200 && $0.green < 60 && $0.blue > 90 } ?? false },
                "the pink bar of the ring's level: \(String(describing: barCorner(layers)))")

        renderer.setAudioFeed(AudioFeed(ring: ring.path, enabled: false))
        #expect(await sceneWait(timeout: 6) { (try? scene(renderer).audioFeed) == "silence" && (try? scene(renderer).hearsSound) == false })
        #expect(await sceneWait(timeout: 5) { barCorner(layers).map { !($0.red > 200 && $0.green < 60 && $0.blue > 90) } ?? false },
                "the bar is gone without sound")
        await end(renderer)
    }

    /// A host that is started later is told about the ring before its load; a host that does
    /// not take `audio` is told nothing, and its scene is never taken for one that reads sound.
    @Test func aHostIsToldAboutTheRingBeforeItsLoadAndOneThatDoesNotTakeItIsToldNothing() async throws {
        let item = try TestSceneItem()
        let log = LogLines()
        let ring = try TonedRing()
        defer { ring.end() }
        let configuration = audioConfiguration(item, plan: ScenePlan(setup: audioSetup(item, "test", ["--reads-audio"])), log: log)
        let renderer = SceneRenderer(configuration: configuration)
        renderer.setAudioFeed(AudioFeed(ring: ring.path, enabled: true))
        _ = try await renderer.prepare()
        renderer.resume()
        let layers = try SceneLayers(renderer)
        #expect(await sceneWait(timeout: 8) { (try? scene(renderer).hearsSound) == true }, "\(String(describing: renderer.status.scene))")
        #expect(try scene(renderer).audioFeed == "sound")
        _ = layers
        await end(renderer)

        let none = SceneRenderer(configuration: audioConfiguration(item, plan: ScenePlan(setup: audioSetup(item, "test", ["--takes", "none"])), log: log))
        none.setAudioFeed(AudioFeed(ring: ring.path, enabled: true))
        _ = try await none.prepare()
        none.resume()
        try await Task.sleep(nanoseconds: 2_500_000_000)
        let status = try scene(none)
        #expect(status.audioFeed == "not-taken" && status.readsAudio == nil && status.hearsSound == nil, "\(status)")
        #expect(!none.readsAudio)
        await end(none)
    }
}
