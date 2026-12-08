import Foundation
import SceneHostKit
import Testing

/// The mirage host as a process, driven through SceneHostClient, on the synthetic items.
/// One test at a time: they start processes, use the GPU and measure time.
@Suite(.serialized) struct MirageHostTests {
    static let backdropPoint = (640, 100)
    static let tilePoint = (320, 540)

    // MARK: Identity

    @Test func helloIdentifiesTheEngine() async throws {
        let client = SceneHostClient(configuration: .init(executable: MirageSupport.host), deliveryQueue: DispatchQueue(label: "test"))
        let hello = try await client.start()
        #expect(hello.engine == "mirage")
        #expect(hello.engineVersion == "a0c3335+driftglass.3")
        #expect(hello.protocolVersion == 1)
        #expect(hello.maximumWidth == 2560 && hello.maximumHeight == 1664, "the panel, never the 2x backing size")
        #expect(hello.transport == .machRendezvous)
        let exit = await client.terminate()
        #expect(exit == .requested)
        #expect(MirageSupport.processIsGone(Int32(hello.pid)))
    }

    // MARK: Pixels

    @Test func theSyntheticSceneHasTheComputedPixelsAtTheReportedTimes() async throws {
        try await withMirageHost(points: [Self.backdropPoint, Self.tilePoint]) { session in
            let loaded = try await session.client.load(session.parameters("dg-synthetic"))
            #expect(loaded.ok)
            #expect(loaded.sceneWidth == 1280 && loaded.sceneHeight == 720)
            #expect(loaded.drawableObjects == 2 && loaded.layersBuilt == 2)
            #expect(loaded.issues.isEmpty, "\(loaded.issues)")
            #expect(loaded.properties == [DeclaredProperty(name: "tilecolor", type: "color", label: "Tile colour", value: "1 0.5 0")])

            let samples = SyntheticScene.awayFromWrap(try await session.frames(30))
            #expect(samples.count >= 20)
            for sample in samples {
                #expect(sample.width == 1280 && sample.height == 720)
                let backdrop = SyntheticScene.backdrop(x: 640, y: 100, time: sample.time)
                let tile = SyntheticScene.tile(x: 320, y: 540, time: sample.time)
                #expect(sample.pixels[0].isClose(to: backdrop, tolerance: 1), "frame \(sample.number) at \(sample.time) s: backdrop \(sample.pixels[0]), computed \(backdrop)")
                #expect(sample.pixels[1].isClose(to: tile, tolerance: 1), "frame \(sample.number) at \(sample.time) s: tile \(sample.pixels[1]), computed \(tile)")
                #expect(sample.pixels[0].alpha == 255 && sample.pixels[1].alpha == 255, "frames are opaque")
            }
            // The numbers the engine evaluation measured with the engine's own tool: (128, 36, b)
            // on the backdrop and (159, 159, b) on the tile.
            #expect(samples[0].pixels[0].red == 128 && samples[0].pixels[0].green == 36)
            #expect(samples[0].pixels[1].red == 159 && samples[0].pixels[1].green == 159)
            // The picture moves: blue follows the scene clock.
            let blues = Set(samples.map { $0.pixels[0].blue })
            #expect(blues.count >= 10, "blue took \(blues.count) values over \(samples.count) frames")
            // GPU time is measured.
            #expect(samples.allSatisfy { $0.gpuMilliseconds > 0 && $0.gpuMilliseconds < 100 })
        }
    }

    /// A red tile near the top-left corner and a blue one near the bottom-right corner, read on the
    /// client side: top row first, and red in the red channel.
    @Test func framesAreTopRowFirstAndBGRA() async throws {
        try await withMirageHost(points: [(160, 90), (1120, 630), (640, 100), (640, 600), (100, 360), (1100, 360)]) { session in
            let loaded = try await session.client.load(session.parameters("dg-corners"))
            #expect(loaded.layersBuilt == 3)
            for sample in try await session.frames(5) {
                #expect(sample.pixels[0] == PixelRGBA(255, 0, 0), "top-left tile: \(sample.pixels[0])")
                #expect(sample.pixels[1] == PixelRGBA(0, 0, 255), "bottom-right tile: \(sample.pixels[1])")
                #expect(sample.pixels[2].green < sample.pixels[3].green, "green grows downwards")
                #expect(sample.pixels[4].red < sample.pixels[5].red, "red grows to the right")
            }
        }
    }

    @Test func aPropertyOverrideAtLoadChangesThePicture() async throws {
        try await withMirageHost(points: [Self.tilePoint]) { session in
            let loaded = try await session.client.load(session.parameters("dg-synthetic", properties: ["tilecolor": "0 0 1"]))
            #expect(loaded.properties.first?.value == "0 0 1", "the value in effect is reported")
            for sample in SyntheticScene.awayFromWrap(try await session.frames(10)) {
                let expected = SyntheticScene.tile(x: 320, y: 540, time: sample.time, colour: (0, 0, 1))
                #expect(sample.pixels[0].isClose(to: expected, tolerance: 1), "\(sample.pixels[0]) / \(expected)")
                #expect(sample.pixels[0].red == 32 && sample.pixels[0].green == 96, "\(sample.pixels[0])")
            }
        }
    }

    @Test func setPropertiesChangesThePictureWhileItRuns() async throws {
        try await withMirageHost(points: [Self.tilePoint]) { session in
            try await session.client.load(session.parameters("dg-synthetic"))
            var sample = try #require(try await session.frames(5).last)
            #expect(sample.pixels[0].red == 159 && sample.pixels[0].green == 159)

            try await session.client.setProperties(["tilecolor": "0 1 0"])
            // The engine takes the value at the top of its next frame.
            sample = try #require(SyntheticScene.awayFromWrap(try await session.frames(6)).last)
            let expected = SyntheticScene.tile(x: 320, y: 540, time: sample.time, colour: (0, 1, 0))
            #expect(sample.pixels[0].isClose(to: expected, tolerance: 1), "\(sample.pixels[0]) / \(expected)")
            #expect(sample.pixels[0].red == 32 && sample.pixels[0].green == 223)

            // A name the project does not declare is refused, and says which.
            do {
                try await session.client.setProperties(["tilecolour": "1 1 1"])
                Issue.record("should have failed")
            } catch SceneHostClientError.requestFailed(let text) {
                #expect(text.contains("\"tilecolour\""), "\(text)")
            }
            sample = try #require(try await session.frames(3).last)
            #expect(sample.pixels[0].red == 32 && sample.pixels[0].green == 223, "a refused change changes nothing")
        }
    }

    @Test func pauseStopsTheFramesTheClockAndTheCPU() async throws {
        try await withMirageHost(points: [Self.backdropPoint]) { session in
            try await session.client.load(session.parameters("dg-synthetic"))
            _ = try await session.frames(10)
            try await session.client.pause()
            try await Task.sleep(nanoseconds: 300_000_000)
            let lastBefore = try #require(session.recorder.samples.last)
            session.recorder.clear()

            let pid = try #require(session.client.hostPID)
            let usageBefore = try #require(ProcessMetrics.usage(pid: pid))
            try await Task.sleep(nanoseconds: 3_000_000_000)
            let usageAfter = try #require(ProcessMetrics.usage(pid: pid))
            #expect(session.recorder.samples.isEmpty, "no frame while paused")
            let cpu = usageAfter.cpuSeconds - usageBefore.cpuSeconds
            #expect(cpu < 0.03, "CPU time of the paused host over 3 s: \(cpu) s")
            #expect(session.recorder.stats.contains { $0.paused }, "the keep-alive continues")
            #expect(session.recorder.exit == nil)

            try await session.client.resume()
            let after = try await session.frames(5)
            let firstAfter = try #require(after.first)
            #expect(firstAfter.number > lastBefore.number)
            #expect(firstAfter.time >= lastBefore.time && firstAfter.time - lastBefore.time < 0.5,
                    "the scene clock stood still: \(lastBefore.time) then \(firstAfter.time)")
            let expected = SyntheticScene.backdrop(x: 640, y: 100, time: firstAfter.time)
            if SyntheticScene.awayFromWrap([firstAfter]).count == 1 {
                #expect(firstAfter.pixels[0].isClose(to: expected, tolerance: 1))
            }
        }
    }

    // MARK: Sizes

    @Test func thePanelSizeIsTheLargestOutput() async throws {
        try await withMirageHost(points: [(1280, 832), (1280, 100), (1280, 1500), (200, 832), (2300, 832)]) { session in
            let loaded = try await session.client.load(session.parameters("dg-synthetic", width: 2560, height: 1664))
            #expect(loaded.ok)
            for sample in try await session.frames(5) {
                #expect(sample.width == 2560 && sample.height == 1664)
                // The 16:9 scene covers the 2560x1664 panel: the centre of the picture is the
                // centre of the scene (u = v = 0.5).
                #expect(abs(Int(sample.pixels[0].red) - 128) <= 2 && abs(Int(sample.pixels[0].green) - 128) <= 2, "\(sample.pixels[0])")
                #expect(sample.pixels[1].green < sample.pixels[2].green)
                #expect(sample.pixels[3].red < sample.pixels[4].red)
            }
            for (width, height) in [(2561, 1664), (2560, 1665), (5120, 3328)] {
                do {
                    _ = try await session.client.load(session.parameters("dg-synthetic", width: width, height: height))
                    Issue.record("\(width)x\(height) should have been refused")
                } catch SceneHostClientError.loadFailed(let event) {
                    #expect(event.error?.contains("above the limit of 2560x1664") == true, "\(event.error ?? "")")
                }
            }
        }
    }

    @Test func resizeKeepsThePropertiesAndTheClock() async throws {
        try await withMirageHost(points: [(320, 50)]) { session in
            try await session.client.load(session.parameters("dg-synthetic", properties: ["tilecolor": "0 0 1"]))
            try await session.client.setProperties(["tilecolor": "0 1 0"])
            let before = try #require(try await session.frames(5).last)

            let loaded = try await session.client.resize(width: 640, height: 360)
            #expect(loaded.ok)
            #expect(loaded.properties.first?.value == "0 1 0", "the last value set survives the resize")
            session.recorder.setPoints([(320, 50), (160, 270)])
            let after = try #require(SyntheticScene.awayFromWrap(try await session.frames(6)).last)
            #expect(after.width == 640 && after.height == 360)
            #expect(after.time > before.time, "the scene clock goes on")
            // Half the size: pixel (320, 50) of 640x360 is the same place as (640.5, 100.5) of 1280x720.
            let backdrop = SyntheticScene.backdrop(x: 320, y: 50, time: after.time, width: 640, height: 360)
            #expect(after.pixels[0].isClose(to: backdrop, tolerance: 2), "\(after.pixels[0]) / \(backdrop)")
            // The tile, still green, at half scale.
            #expect(abs(Int(after.pixels[1].red) - 32) <= 2 && abs(Int(after.pixels[1].green) - 223) <= 2, "\(after.pixels[1])")
        }
    }

    // MARK: Load results

    @Test func aLoadThatProducesNothingIsAFailure() async throws {
        try await withMirageHost(points: [Self.backdropPoint]) { session in
            do {
                _ = try await session.client.load(session.parameters("dg-missing"))
                Issue.record("a scene whose every object is missing must not load")
            } catch SceneHostClientError.loadFailed(let event) {
                #expect(!event.ok)
                #expect(event.error?.contains("produced nothing") == true, "\(event.error ?? "")")
                #expect(event.drawableObjects == 3 && event.layersBuilt == 0)
                #expect(event.unresolved.contains("models/util/solidlayer.json"), "\(event.unresolved)")
                #expect(event.unresolved.contains("particles/presets/rain.json"), "\(event.unresolved)")
                let kinds = Set(event.issues.map(\.kind))
                #expect(kinds.contains("model") && kinds.contains("particle"), "\(event.issues)")
                #expect(event.issues.contains { $0.object == 1 && $0.message.contains("models/util/solidlayer.json") })
                #expect(!kinds.contains("other"), "every engine diagnostic is classified: \(event.issues)")
            }
            // No frame of the failed load, and the host is ready for the next one.
            try await Task.sleep(nanoseconds: 300_000_000)
            #expect(session.recorder.samples.isEmpty)
            let loaded = try await session.client.load(session.parameters("dg-synthetic"))
            #expect(loaded.ok)
            #expect(try await session.frames(3).count >= 3)
        }
    }

    @Test func aPartLoadSucceedsAndListsWhatIsMissing() async throws {
        try await withMirageHost(points: [Self.backdropPoint]) { session in
            let loaded = try await session.client.load(session.parameters("dg-partial"))
            #expect(loaded.ok)
            #expect(loaded.drawableObjects == 3 && loaded.layersBuilt == 2)
            #expect(loaded.issues == [LoadIssue(kind: "model", object: 30, message: "model not found: models/does_not_exist.json")], "\(loaded.issues)")
            #expect(loaded.unresolved.contains("models/does_not_exist.json"))
            let sample = try #require(SyntheticScene.awayFromWrap(try await session.frames(5)).last)
            #expect(sample.pixels[0].isClose(to: SyntheticScene.backdrop(x: 640, y: 100, time: sample.time), tolerance: 1))
        }
    }

    @Test func aShaderThatDoesNotCompileIsNamed() async throws {
        try await withMirageHost(points: [Self.tilePoint]) { session in
            let loaded = try await session.client.load(session.parameters("dg-badshader"))
            #expect(loaded.ok, "the backdrop still draws")
            #expect(loaded.drawableObjects == 2 && loaded.layersBuilt == 1)
            let issue = try #require(loaded.issues.first)
            #expect(issue.kind == "shader" && issue.object == 20, "\(loaded.issues)")
            #expect(issue.message.hasPrefix("shader dg_tile failed"), "\(issue.message)")
            // Where the tile would be, the backdrop shows.
            let sample = try #require(SyntheticScene.awayFromWrap(try await session.frames(5)).last)
            #expect(sample.pixels[0].isClose(to: SyntheticScene.backdrop(x: 320, y: 540, time: sample.time), tolerance: 1))
        }
    }

    @Test func itemsThatCannotBeScenesAreRefusedWithAReason() async throws {
        try await withMirageHost { session in
            func failure(_ parameters: LoadParameters) async -> String {
                do {
                    _ = try await session.client.load(parameters)
                    return "(loaded)"
                } catch SceneHostClientError.loadFailed(let event) {
                    return event.error ?? "(no text)"
                } catch {
                    return "unexpected: \(error)"
                }
            }
            #expect(await failure(session.parameters("dg-empty")).contains("nothing to draw"))
            #expect(await failure(session.parameters("not-a-scene")).contains("not a scene item (project.json says type \"video\")"))
            #expect(await failure(session.parameters("no-such-fixture")).hasPrefix("item folder not found: "))
            var parameters = session.parameters("dg-synthetic")
            parameters.assets = session.scratch.appendingPathComponent("no-assets-here").path
            #expect(await failure(parameters).hasPrefix("assets folder not found: "))
            // A folder without project.json.
            parameters = session.parameters("dg-synthetic")
            parameters.item = session.scratch.path
            #expect(await failure(parameters).hasPrefix("project.json cannot be read"))
            #expect(session.recorder.exit == nil, "refusing a load does not end the host")
        }
    }

    // MARK: Where the host writes

    @Test func cachesGoOnlyToTheDirectoryTheClientNamed() async throws {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let upstreamCache = home.appendingPathComponent("Library/Caches/Mirage")
        let preferences = home.appendingPathComponent("Library/Preferences/driftglass-scenehost-mirage.plist")
        let cacheExisted = FileManager.default.fileExists(atPath: upstreamCache.path)
        let preferencesExisted = FileManager.default.fileExists(atPath: preferences.path)

        try await withMirageHost(points: [Self.tilePoint]) { session in
            try await session.client.load(session.parameters("dg-synthetic"))
            _ = try await session.frames(3)
            let shaders = try FileManager.default.contentsOfDirectory(atPath: session.cache.appendingPathComponent("shaders").path)
            #expect(shaders.count == 2 && shaders.allSatisfy { $0.hasSuffix(".json") }, "one cached program per shader pair: \(shaders)")
            #expect(FileManager.default.fileExists(atPath: session.cache.appendingPathComponent("engine-assets/shaders/commands/copy.frag").path))

            // Without a cache directory the scene still renders; the host says what is off.
            var parameters = session.parameters("dg-synthetic")
            parameters.cacheDirectory = nil
            parameters.storageDirectory = nil
            let loaded = try await session.client.load(parameters)
            #expect(loaded.diagnostics.contains { $0.hasPrefix("no cache directory") })
            let sample = try #require(try await session.frames(3).last)
            #expect(sample.pixels[0].red == 159 && sample.pixels[0].green == 159)
            #expect(try FileManager.default.contentsOfDirectory(atPath: session.cache.appendingPathComponent("shaders").path).count == 2)
        }
        #expect(FileManager.default.fileExists(atPath: upstreamCache.path) == cacheExisted, "nothing appears under ~/Library/Caches/Mirage")
        #expect(FileManager.default.fileExists(atPath: preferences.path) == preferencesExisted, "nothing is written to UserDefaults")
    }

    @Test func scriptStorageGoesToTheDirectoryTheClientNamed() async throws {
        let scratch = try MirageSupport.makeScratch()
        defer { try? FileManager.default.removeItem(at: scratch) }
        let storage = scratch.appendingPathComponent("storage")
        let file = storage.appendingPathComponent("scripts.localStorage.default.json")

        for run in 1...2 {
            try await withMirageHost { session in
                var parameters = session.parameters("dg-storage")
                parameters.storageDirectory = storage.path
                let loaded = try await session.client.load(parameters)
                #expect(loaded.ok && loaded.issues.isEmpty, "\(loaded.issues)")
                _ = try await session.frames(3)
            }
            let object = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: String]
            #expect(object == ["dg_runs": "\(run)"], "after run \(run): \(String(describing: object))")
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: storage.path) == ["scripts.localStorage.default.json"])
    }

    // MARK: Pointer and sound

    @Test func thePointerMovesAParallaxLayer() async throws {
        // The tile covers x 120..<520 at rest. With the pointer at the right edge it shifts by
        // tens of pixels, so one of the two points near its side edges falls onto the backdrop.
        try await withMirageHost(points: [(135, 540), (505, 540)]) { session in
            try await session.client.load(session.parameters("dg-parallax"))
            try await session.client.pointerAndWait(x: 0.5, y: 0.5)
            var sample = try #require(try await session.frames(8).last)
            #expect(sample.pixels[0].red > 128 && sample.pixels[1].red > 128, "at rest both points are on the tile: \(sample.pixels)")

            try await session.client.pointerAndWait(x: 1, y: 0.5, buttons: 1)
            sample = try #require(try await session.frames(8).last)
            let onBackdrop = sample.pixels.filter { $0.red < 115 }.count
            #expect(onBackdrop == 1, "the tile moved off exactly one of the points: \(sample.pixels)")

            try await session.client.pointerAndWait(x: 0.5, y: 0.5)
            sample = try #require(try await session.frames(8).last)
            #expect(sample.pixels[0].red > 128 && sample.pixels[1].red > 128, "and back: \(sample.pixels)")
        }
    }

    /// A WAV file of pure digital silence: the sound path runs, nothing can be heard.
    func makeSoundItem(in scratch: URL) throws -> URL {
        let item = scratch.appendingPathComponent("dg-sound")
        try FileManager.default.copyItem(at: MirageSupport.fixture("dg-corners"), to: item)
        var scene = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: item.appendingPathComponent("scene.json"))) as? [String: Any])
        var objects = try #require(scene["objects"] as? [[String: Any]])
        objects.append(["id": 40, "name": "silence", "sound": ["sounds/silence.wav"], "playbackmode": "loop", "volume": 1])
        scene["objects"] = objects
        try JSONSerialization.data(withJSONObject: scene).write(to: item.appendingPathComponent("scene.json"))

        let sampleRate: UInt32 = 8000, sampleCount: UInt32 = 4000          // half a second, 16-bit mono
        var wav = Data()
        func append32(_ value: UInt32) { withUnsafeBytes(of: value.littleEndian) { wav.append(contentsOf: $0) } }
        func append16(_ value: UInt16) { withUnsafeBytes(of: value.littleEndian) { wav.append(contentsOf: $0) } }
        wav.append(contentsOf: Array("RIFF".utf8)); append32(36 + sampleCount * 2)
        wav.append(contentsOf: Array("WAVEfmt ".utf8)); append32(16); append16(1); append16(1)
        append32(sampleRate); append32(sampleRate * 2); append16(2); append16(16)
        wav.append(contentsOf: Array("data".utf8)); append32(sampleCount * 2)
        wav.append(Data(count: Int(sampleCount) * 2))
        try FileManager.default.createDirectory(at: item.appendingPathComponent("sounds"), withIntermediateDirectories: true)
        try wav.write(to: item.appendingPathComponent("sounds/silence.wav"))
        return item
    }

    @Test func sceneSoundIsOffUnlessAskedFor() async throws {
        try await withMirageHost(points: [(160, 90)]) { session in
            let item = try makeSoundItem(in: session.scratch)
            var parameters = session.parameters("dg-corners")
            parameters.item = item.path

            // Muted is the default of the protocol.
            #expect(parameters.muted)
            var loaded = try await session.client.load(parameters)
            #expect(loaded.diagnostics.contains("1 sound object(s) not played: the load asked for muted"), "\(loaded.diagnostics)")
            #expect(!loaded.diagnostics.contains { $0.contains("playing") })
            #expect(loaded.drawableObjects == 3, "a sound object is not a drawable object")
            _ = try await session.frames(3)

            // Asked for: the player is built and takes the (silent) file.
            parameters.muted = false
            loaded = try await session.client.load(parameters)
            #expect(loaded.diagnostics.contains("1 sound object(s) playing"), "\(loaded.diagnostics)")
            #expect(!loaded.issues.contains { $0.kind == "sound" }, "\(loaded.issues)")
            let sample = try #require(try await session.frames(10).last)
            #expect(sample.pixels[0] == PixelRGBA(255, 0, 0))
            // Pause and resume go through the sound player too.
            try await session.client.pause()
            try await session.client.resume()
            _ = try await session.frames(3)

            // A sound file that is not there is reported, and the picture still plays.
            try FileManager.default.removeItem(at: item.appendingPathComponent("sounds/silence.wav"))
            loaded = try await session.client.load(parameters)
            #expect(loaded.ok)
            #expect(loaded.issues.contains { $0.kind == "sound" && $0.message.contains("sounds/silence.wav") }, "\(loaded.issues)")
        }
    }

    /// The sound switch of a running scene (`setMuted`): the player is built when the sound is
    /// switched on and released when it is switched off. Nothing is loaded again: the frame
    /// numbers and the scene clock go on.
    @Test func theSoundOfARunningSceneIsSwitchedWithoutALoad() async throws {
        try await withMirageHost(points: [(160, 90)]) { session in
            let recorder = session.recorder
            let item = try makeSoundItem(in: session.scratch)
            var parameters = session.parameters("dg-corners")
            parameters.item = item.path
            let loaded = try await session.client.load(parameters)
            #expect(loaded.diagnostics.contains("1 sound object(s) not played: the load asked for muted"), "\(loaded.diagnostics)")
            let first = try #require(try await session.frames(3).last)

            try await session.client.setMuted(false)
            #expect(await MirageSupport.waitUntil(timeout: 5) { recorder.logs.contains("scene sound switched on: 1 sound object(s) playing") },
                    "\(recorder.logs)")
            let second = try #require(try await session.frames(5).last)
            #expect(second.number > first.number && second.time > first.time, "the scene was not loaded again")
            #expect(second.pixels[0] == PixelRGBA(255, 0, 0))
            #expect(!recorder.logs.contains { $0.hasPrefix("sound:") }, "the player took the file: \(recorder.logs)")

            // Asking twice changes nothing.
            try await session.client.setMuted(false)
            try await session.client.setMuted(true)
            #expect(await MirageSupport.waitUntil(timeout: 5) { recorder.logs.contains("scene sound switched off") }, "\(recorder.logs)")
            #expect(recorder.logs.filter { $0.hasPrefix("scene sound switched on") }.count == 1)
            let third = try #require(try await session.frames(3).last)
            #expect(third.number > second.number)

            // A resize keeps the switch (the runtime loads with the value in force), and pause
            // and resume go through the player that was built by the switch.
            try await session.client.setMuted(false)
            let resized = try await session.client.resize(width: 640, height: 360)
            #expect(resized.diagnostics.contains("1 sound object(s) playing"), "\(resized.diagnostics)")
            try await session.client.pause()
            try await session.client.resume()

            // A scene without a sound object takes either value.
            try await session.client.load(session.parameters("dg-corners"))
            try await session.client.setMuted(false)
            #expect(await MirageSupport.waitUntil(timeout: 5) { recorder.logs.contains("scene sound switched on: the scene has no sound object") })
            try await session.client.setMuted(true)
            _ = try await session.frames(3)
        }
    }

    @Test func setMutedNeedsAScene() async throws {
        try await withMirageHost { session in
            do {
                try await session.client.setMuted(false)
                Issue.record("should have failed")
            } catch SceneHostClientError.requestFailed(let text) {
                #expect(text == "no scene is loaded")
            }
        }
    }

    // MARK: What only a load can change

    /// `dg-reload` binds the tile's `size` to the property `tilesize`. The engine reads an
    /// object's size while it builds the scene, so the running picture cannot show a new value:
    /// the host says so in its reply, and a load with the value in force shows it.
    @Test func aPropertyTheEngineReadsOnlyAtLoadIsNamedInTheReply() async throws {
        // (150, 540) is inside the tile at its width of 400 (x 120..<520) and outside it at 200
        // (x 220..<420); (320, 540) is inside it either way.
        try await withMirageHost(points: [(150, 540), (320, 540)]) { session in
            let loaded = try await session.client.load(session.parameters("dg-reload"))
            #expect(loaded.properties.map(\.name) == ["tilecolor", "tilesize"])
            var sample = try #require(SyntheticScene.awayFromWrap(try await session.frames(6)).last)
            #expect(sample.pixels[0].isClose(to: SyntheticScene.tile(x: 150, y: 540, time: sample.time), tolerance: 1), "\(sample.pixels[0])")

            // A colour is resolved for every frame: nothing to load again.
            #expect(try await session.client.setProperties(["tilecolor": "0 1 0"]) == [])
            // The size is not: taken, named, and the picture keeps the old size.
            #expect(try await session.client.setProperties(["tilesize": "200 240"]) == ["tilesize"])
            sample = try #require(SyntheticScene.awayFromWrap(try await session.frames(8)).last)
            #expect(sample.pixels[0].isClose(to: SyntheticScene.tile(x: 150, y: 540, time: sample.time, colour: (0, 1, 0)), tolerance: 1),
                    "still the tile, now green: \(sample.pixels[0])")

            // Loaded again with the values in force, the tile is 200 wide.
            try await session.client.load(session.parameters("dg-reload", properties: ["tilesize": "200 240", "tilecolor": "0 1 0"]))
            sample = try #require(SyntheticScene.awayFromWrap(try await session.frames(8)).last)
            #expect(sample.pixels[0].isClose(to: SyntheticScene.backdrop(x: 150, y: 540, time: sample.time), tolerance: 1),
                    "the backdrop shows where the tile was: \(sample.pixels[0])")
            #expect(sample.pixels[1].isClose(to: SyntheticScene.tile(x: 320, y: 540, time: sample.time, colour: (0, 1, 0)), tolerance: 1),
                    "\(sample.pixels[1])")

            // In a scene without such a binding no property needs a load.
            try await session.client.load(session.parameters("dg-synthetic"))
            #expect(try await session.client.setProperties(["tilecolor": "0 0 1"]) == [])
        }
    }

    // MARK: A scene that hangs

    /// A scene script in an endless loop blocks the render thread: no more lines. The client
    /// notices, kills the host and says "hung".
    @Test func anEndlessScriptLoopIsDetectedAndTheHostIsKilled() async throws {
        try await withMirageHost(configure: { $0.hangTimeout = 2 }) { session in
            let pid = try #require(session.client.hostPID)
            try await session.client.load(session.parameters("dg-loop"))
            let recorder = session.recorder
            let start = Date()
            #expect(await MirageSupport.waitUntil(timeout: 10) { recorder.exit != nil })
            guard case .hung(let silent)? = recorder.exit else {
                Issue.record("expected hung, got \(String(describing: recorder.exit))")
                return
            }
            #expect(silent > 2 && silent < 4)
            #expect(Date().timeIntervalSince(start) < 8)
            #expect(recorder.samples.count >= 5 && recorder.samples.count <= 13, "\(recorder.samples.count) frames before the loop")
            #expect(MirageSupport.processIsGone(pid), "a hung host is killed and collected")
        }
    }

    // MARK: The executable by itself

    private func runHost(_ arguments: [String], closeInputAfter delay: TimeInterval?) throws -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = MirageSupport.host
        process.arguments = arguments
        let input = Pipe(), output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        if let delay {
            Thread.sleep(forTimeInterval: delay)
            try input.fileHandleForWriting.close()
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 10) { if process.isRunning { kill(process.processIdentifier, SIGKILL) } }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    @Test func theHostLeavesWhenItsInputCloses() throws {
        // The global-id transport needs no rendezvous name, so the host can be started bare.
        let start = Date()
        let run = try runHost(["--surface-transport", "global-id"], closeInputAfter: 0.5)
        #expect(run.status == 0)
        #expect(Date().timeIntervalSince(start) < 5)
        let first = try #require(run.output.split(separator: "\n").first)
        #expect(try ProtocolCodec.decodeEvent(String(first)) == .hello(HelloEvent(
            engine: "mirage", engineVersion: "a0c3335+driftglass.3", pid: Int(try #require(JSONValue.parse(String(first))?["pid"].intValue)),
            maximumWidth: 2560, maximumHeight: 1664, transport: .globalID,
            takes: ["setMuted", "setVolume", "setRate", "fps"])))
    }

    @Test func theHostRefusesToStartWithoutARendezvousName() throws {
        let run = try runHost([], closeInputAfter: nil)
        #expect(run.status == 64)
        #expect(run.output.isEmpty, "nothing on the event channel")
        #expect(try runHost(["--rendezvous", "x", "--window"], closeInputAfter: nil).status == 64)
        let help = try runHost(["--help"], closeInputAfter: nil)
        #expect(help.status == 0)
    }
}
