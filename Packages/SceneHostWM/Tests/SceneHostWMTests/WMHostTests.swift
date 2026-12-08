import CoreGraphics
import Foundation
import IOSurface
import SceneHostKit
import Testing

/// driftglass-scenehost-wm as a process, driven through SceneHostClient: the client the agent
/// uses, which does not know which engine is behind. One test at a time: they start processes,
/// use the GPU and measure time.
///
/// Where a test has a twin in Packages/SceneHostMirage/Tests it has the same name and checks the
/// same pixels. Where the two engines differ the expectation is this engine's, and the test says
/// what the difference is (see also EngineDifferenceTests.swift).
@Suite(.serialized) struct WMHostTests {
    static let backdropPoint = (640, 100)
    static let tilePoint = (320, 540)

    // MARK: Identity

    @Test func helloIdentifiesTheEngine() async throws {
        let client = SceneHostClient(configuration: .init(executable: WMSupport.host), deliveryQueue: DispatchQueue(label: "test"))
        let hello = try await client.start()
        #expect(hello.engine == "wm")
        #expect(hello.engineVersion == "a27c032+driftglass.6")
        #expect(hello.protocolVersion == 1)
        #expect(hello.maximumWidth == 2560 && hello.maximumHeight == 1664, "the panel, never the 2x backing size")
        #expect(hello.transport == .machRendezvous)
        let exit = await client.terminate()
        #expect(exit == .requested)
        #expect(WMSupport.processIsGone(Int32(hello.pid)))
    }

    // MARK: Pixels

    @Test func theSyntheticSceneHasTheComputedPixelsAtTheReportedTimes() async throws {
        try await withWMHost(points: [Self.backdropPoint, Self.tilePoint]) { session in
            let loaded = try await session.client.load(session.parameters("dg-synthetic"))
            #expect(loaded.ok)
            #expect(loaded.sceneWidth == 1280 && loaded.sceneHeight == 720)
            #expect(loaded.drawableObjects == 2 && loaded.layersBuilt == 2)
            #expect(loaded.issues.isEmpty, "\(loaded.issues)")
            #expect(loaded.properties == [DeclaredProperty(name: "tilecolor", type: "color", label: "Tile colour", value: "1 0.5 0")])

            // Everything since the load, frame 1 included (`frames` would start counting from now).
            let recorder = session.recorder
            #expect(await WMSupport.waitUntil(timeout: 20) { recorder.samples.count >= 30 }, "\(recorder.samples.count) frames")
            let all = recorder.samples
            #expect(all.first?.number == 1, "the first frame after a load is frame 1: \(String(describing: all.first?.number))")
            #expect(zip(all, all.dropFirst()).allSatisfy { $0.number < $1.number && $0.time < $1.time }, "numbers and clock go up")
            let samples = SyntheticScene.awayFromWrap(all)
            #expect(samples.count >= 20)
            for sample in samples {
                #expect(sample.width == 1280 && sample.height == 720)
                let backdrop = SyntheticScene.backdrop(x: 640, y: 100, time: sample.time)
                let tile = SyntheticScene.tile(x: 320, y: 540, time: sample.time)
                #expect(sample.pixels[0].isClose(to: backdrop, tolerance: 1), "frame \(sample.number) at \(sample.time) s: backdrop \(sample.pixels[0]), computed \(backdrop)")
                #expect(sample.pixels[1].isClose(to: tile, tolerance: 1), "frame \(sample.number) at \(sample.time) s: tile \(sample.pixels[1]), computed \(tile)")
                #expect(sample.pixels[0].alpha == 255 && sample.pixels[1].alpha == 255, "frames are opaque")
            }
            // The numbers the engine evaluations measured: (128, 36, b) on the backdrop and
            // (159, 159, b) on the tile.
            #expect(samples[0].pixels[0].red == 128 && samples[0].pixels[0].green == 36)
            #expect(samples[0].pixels[1].red == 159 && samples[0].pixels[1].green == 159)
            // The picture moves: blue follows the scene clock.
            let blues = Set(samples.map { $0.pixels[0].blue })
            #expect(blues.count >= 10, "blue took \(blues.count) values over \(samples.count) frames")
            // GPU time and the time from the surface to the end of GPU work are measured.
            #expect(samples.allSatisfy { $0.gpuMilliseconds > 0 && $0.gpuMilliseconds < 100 })
            #expect(samples.allSatisfy { $0.renderMilliseconds > 0 && $0.renderMilliseconds < 500 })
        }
    }

    /// A red tile near the top-left corner and a blue one near the bottom-right corner, read on the
    /// client side: top row first, and red in the red channel.
    @Test func framesAreTopRowFirstAndBGRA() async throws {
        try await withWMHost(points: [(160, 90), (1120, 630), (640, 100), (640, 600), (100, 360), (1100, 360)]) { session in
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

    /// The same item as one `scene.pkg` (the fixture of the engine audit): the same pixels.
    @Test func aPackedItemGivesTheSamePixels() async throws {
        try await withWMHost(points: [Self.backdropPoint, Self.tilePoint]) { session in
            let loaded = try await session.client.load(session.parameters("dg-packed"))
            #expect(loaded.ok && loaded.drawableObjects == 2 && loaded.layersBuilt == 2, "\(loaded)")
            #expect(loaded.properties.map(\.name) == ["tilecolor"])
            for sample in SyntheticScene.awayFromWrap(try await session.frames(10)) {
                #expect(sample.pixels[0].isClose(to: SyntheticScene.backdrop(x: 640, y: 100, time: sample.time), tolerance: 1), "\(sample.pixels[0])")
                #expect(sample.pixels[1].isClose(to: SyntheticScene.tile(x: 320, y: 540, time: sample.time), tolerance: 1), "\(sample.pixels[1])")
            }
        }
    }

    /// The whole surface, not sample points: every pixel is opaque, and the surface carries the
    /// sRGB colour space the protocol asks for. A client that holds a frame is never drawn over.
    @Test func framesAreOpaqueTaggedSRGBAndNeverDrawnOverWhileHeld() async throws {
        final class Holder: @unchecked Sendable {
            let lock = NSLock()
            var held: (surface: IOSurfaceRef, number: Int64, pixels: Data)?
            var later = 0
            var transparent = -1
            var colourSpace: AnyObject?
        }
        let holder = Holder()
        try await withWMHost { session in
            session.client.onFrame = { frame in
                holder.lock.withLock {
                    if frame.number == 5, holder.held == nil, let pixels = SceneSurface.copyBGRA(frame.surface) {
                        // Held the way a client holds what it shows: one more use count.
                        IOSurfaceIncrementUseCount(frame.surface)
                        holder.held = (frame.surface, frame.number, pixels)
                        holder.transparent = stride(from: 3, to: pixels.count, by: 4).reduce(0) { $0 + (pixels[$1] == 255 ? 0 : 1) }
                        holder.colourSpace = IOSurfaceCopyValue(frame.surface, kIOSurfaceColorSpace)
                    } else if frame.number > 5 {
                        holder.later += 1
                    }
                }
            }
            try await session.client.load(session.parameters("dg-synthetic", width: 640, height: 360))
            #expect(await WMSupport.waitUntil(timeout: 20) { holder.lock.withLock { holder.later >= 45 } }, "frames go on while one is held")
            let held = try #require(holder.lock.withLock { holder.held })
            defer { IOSurfaceDecrementUseCount(held.surface) }
            #expect(holder.transparent == 0, "pixels of frame 5 whose alpha is not 255: \(holder.transparent) of \(640 * 360)")
            // The attachment is the property list of the sRGB colour space, whatever form it has.
            let expectedSpace = try #require(CGColorSpace(name: CGColorSpace.sRGB)?.copyPropertyList())
            let taggedSpace = try #require(holder.colourSpace, "the surface has no colour space attachment")
            #expect(CFEqual(taggedSpace, expectedSpace), "the surface is tagged sRGB: \(taggedSpace)")
            #expect(CGColorSpace(propertyListPlist: taggedSpace)?.name == CGColorSpace.sRGB)
            #expect(IOSurfaceGetPixelFormat(held.surface) == SceneSurface.pixelFormat && IOSurfaceGetBytesPerElement(held.surface) == 4)
            // One and a half seconds and 45 frames later the held surface still holds frame 5:
            // the same number in its attachment and the same bytes (the picture's blue channel
            // follows the clock, so any later frame would differ).
            #expect(SceneSurface.frameNumber(held.surface) == held.number, "\(String(describing: SceneSurface.frameNumber(held.surface)))")
            #expect(SceneSurface.copyBGRA(held.surface) == held.pixels, "the held frame was drawn over")
        }
    }

    /// `time` of a load (a newer, optional field of the protocol): where the scene clock starts.
    /// The picture follows it: blue is fract(time / 4).
    @Test func theSceneClockStartsWhereTheLoadSays() async throws {
        try await withWMHost(points: [Self.backdropPoint]) { session in
            var parameters = session.parameters("dg-synthetic")
            parameters.startTime = 1001.5
            try await session.client.load(parameters)
            let recorder = session.recorder
            #expect(await WMSupport.waitUntil(timeout: 20) { recorder.samples.count >= 10 })
            let samples = recorder.samples
            let first = try #require(samples.first)
            #expect(first.number == 1 && first.time >= 1001.5 && first.time < 1002.5, "frame 1 at \(first.time) s")
            for sample in SyntheticScene.awayFromWrap(samples) {
                // At a clock of a thousand seconds the shader's 32-bit float has steps of 61
                // microseconds: nothing that shows at one step of blue per 15.7 ms.
                #expect(sample.pixels[0].isClose(to: SyntheticScene.backdrop(x: 640, y: 100, time: sample.time), tolerance: 1),
                        "at \(sample.time) s: \(sample.pixels[0])")
            }
            #expect(await WMSupport.waitUntil(timeout: 5) { (recorder.stats.last?.time ?? 0) > 1001.5 }, "stats carry the same clock")
        }
    }

    @Test func aPropertyOverrideAtLoadChangesThePicture() async throws {
        try await withWMHost(points: [Self.tilePoint]) { session in
            let loaded = try await session.client.load(session.parameters("dg-synthetic", properties: ["tilecolor": "0 0 1"]))
            #expect(loaded.properties.first?.value == "0 0 1", "the value in effect is reported")
            for sample in SyntheticScene.awayFromWrap(try await session.frames(10)) {
                let expected = SyntheticScene.tile(x: 320, y: 540, time: sample.time, colour: (0, 0, 1))
                #expect(sample.pixels[0].isClose(to: expected, tolerance: 1), "\(sample.pixels[0]) / \(expected)")
                #expect(sample.pixels[0].red == 32 && sample.pixels[0].green == 96, "\(sample.pixels[0])")
            }
            // An override for a name the project does not declare is noted, not refused.
            let again = try await session.client.load(session.parameters("dg-synthetic", properties: ["nosuch": 1]))
            #expect(again.diagnostics.contains("override for a property the project does not declare: nosuch"), "\(again.diagnostics)")
        }
    }

    @Test func setPropertiesChangesThePictureWhileItRuns() async throws {
        try await withWMHost(points: [Self.tilePoint]) { session in
            try await session.client.load(session.parameters("dg-synthetic"))
            var sample = try #require(try await session.frames(5).last)
            #expect(sample.pixels[0].red == 159 && sample.pixels[0].green == 159)
            let before = sample

            #expect(try await session.client.setProperties(["tilecolor": "0 1 0"]) == [], "a colour needs no load")
            sample = try #require(SyntheticScene.awayFromWrap(try await session.frames(6)).last)
            let expected = SyntheticScene.tile(x: 320, y: 540, time: sample.time, colour: (0, 1, 0))
            #expect(sample.pixels[0].isClose(to: expected, tolerance: 1), "\(sample.pixels[0]) / \(expected)")
            #expect(sample.pixels[0].red == 32 && sample.pixels[0].green == 223)
            #expect(sample.number > before.number && sample.time > before.time, "nothing was loaded again: numbers and clock go on")

            // A name the project does not declare is refused, and says which.
            do {
                _ = try await session.client.setProperties(["tilecolour": "1 1 1"])
                Issue.record("should have failed")
            } catch SceneHostClientError.requestFailed(let text) {
                #expect(text.contains("\"tilecolour\""), "\(text)")
            }
            sample = try #require(try await session.frames(3).last)
            #expect(sample.pixels[0].red == 32 && sample.pixels[0].green == 223, "a refused change changes nothing")

            // While the scene is paused (the wallpaper is covered) a change is taken at once and
            // shows in the first frame after the resume.
            try await session.client.pause()
            try await Task.sleep(nanoseconds: 200_000_000)
            #expect(try await session.client.setProperties(["tilecolor": "0 0 1"]) == [])
            try await session.client.resume()
            sample = try #require(SyntheticScene.awayFromWrap(try await session.frames(4)).first)
            #expect(sample.pixels[0].red == 32 && sample.pixels[0].green == 96, "blue from the first frame after the resume: \(sample.pixels[0])")
        }
    }

    @Test func pauseStopsTheFramesTheClockAndTheCPU() async throws {
        try await withWMHost(points: [Self.backdropPoint]) { session in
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
            let wakeups = Double(usageAfter.idleWakeups - usageBefore.idleWakeups) / 3
            #expect(wakeups < 8, "wake-ups per second of the paused host: \(wakeups)")
            #expect(session.recorder.stats.contains { $0.paused }, "the keep-alive continues")
            #expect(session.recorder.exit == nil)
            // Pausing twice and resuming twice is allowed.
            try await session.client.pause()

            try await session.client.resume()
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
        try await withWMHost(points: [(1280, 832), (1280, 100), (1280, 1500), (200, 832), (2300, 832), (0, 832), (2559, 832)]) { session in
            let loaded = try await session.client.load(session.parameters("dg-synthetic", width: 2560, height: 1664))
            #expect(loaded.ok)
            for sample in try await session.frames(5) {
                #expect(sample.width == 2560 && sample.height == 1664)
                // The 16:9 scene covers the 2560x1664 panel ("fill", not the engine's default
                // "fit" with bars): the centre of the picture is the centre of the scene.
                #expect(abs(Int(sample.pixels[0].red) - 128) <= 2 && abs(Int(sample.pixels[0].green) - 128) <= 2, "\(sample.pixels[0])")
                #expect(sample.pixels[1].green < sample.pixels[2].green)
                #expect(sample.pixels[3].red < sample.pixels[4].red)
                // Cropped evenly at the sides: the scene is 2958 pixels wide at this height, so
                // 199 of them are cut off on each side (u = 0.067 and 0.933).
                #expect(abs(Int(sample.pixels[5].red) - 17) <= 2 && abs(Int(sample.pixels[6].red) - 238) <= 2, "\(sample.pixels[5]) \(sample.pixels[6])")
                #expect(sample.pixels.allSatisfy { $0.alpha == 255 })
            }
            for (width, height) in [(2561, 1664), (2560, 1665), (5120, 3328)] {
                do {
                    _ = try await session.client.load(session.parameters("dg-synthetic", width: width, height: height))
                    Issue.record("\(width)x\(height) should have been refused")
                } catch SceneHostClientError.loadFailed(let event) {
                    #expect(event.error?.contains("above the limit of 2560x1664") == true, "\(event.error ?? "")")
                }
            }
            // A request that is refused before it starts leaves the loaded scene as it is.
            #expect(try await session.frames(3).count >= 3)
        }
    }

    @Test func resizeKeepsThePropertiesTheClockAndTheNumbering() async throws {
        try await withWMHost(points: [(320, 50)]) { session in
            try await session.client.load(session.parameters("dg-synthetic", properties: ["tilecolor": "0 0 1"]))
            _ = try await session.client.setProperties(["tilecolor": "0 1 0"])
            let before = try #require(try await session.frames(5).last)

            let loaded = try await session.client.resize(width: 640, height: 360)
            #expect(loaded.ok)
            #expect(loaded.properties.first?.value == "0 1 0", "the last value set survives the resize")
            session.recorder.setPoints([(320, 50), (160, 270)])
            let frames = try await session.frames(6)
            let after = try #require(SyntheticScene.awayFromWrap(frames).last)
            #expect(after.width == 640 && after.height == 360)
            #expect(after.time > before.time, "the scene clock goes on: \(before.time) then \(after.time)")
            #expect(after.time - before.time < 5)
            #expect(try #require(frames.first).number > before.number, "frame numbers continue across a resize")
            // Half the size: pixel (320, 50) of 640x360 is the same place as (640.5, 100.5) of 1280x720.
            let backdrop = SyntheticScene.backdrop(x: 320, y: 50, time: after.time, width: 640, height: 360)
            #expect(after.pixels[0].isClose(to: backdrop, tolerance: 2), "\(after.pixels[0]) / \(backdrop)")
            // The tile, still green, at half scale.
            #expect(abs(Int(after.pixels[1].red) - 32) <= 2 && abs(Int(after.pixels[1].green) - 223) <= 2, "\(after.pixels[1])")

            // Paused stays paused across a resize.
            try await session.client.pause()
            try await Task.sleep(nanoseconds: 200_000_000)
            let resized = try await session.client.resize(width: 320, height: 180)
            #expect(resized.ok)
            try await Task.sleep(nanoseconds: 500_000_000)
            session.recorder.clear()
            try await Task.sleep(nanoseconds: 700_000_000)
            #expect(session.recorder.samples.isEmpty, "still paused after the resize")
            #expect(session.recorder.stats.allSatisfy { $0.paused })
            try await session.client.resume()
            #expect(try #require(try await session.frames(3).last).width == 320)
        }
    }

    @Test func requestsNeedAScene() async throws {
        try await withWMHost { session in
            func refused(_ request: () async throws -> Void) async -> String {
                do {
                    try await request()
                    return "(accepted)"
                } catch SceneHostClientError.requestFailed(let text) {
                    return text
                } catch SceneHostClientError.loadFailed(let event) {
                    return event.error ?? "(no text)"
                } catch {
                    return "unexpected: \(error)"
                }
            }
            #expect(await refused { try await session.client.setMuted(false) } == "no scene is loaded")
            #expect(await refused { try await session.client.pause() } == "no scene is loaded")
            #expect(await refused { try await session.client.resume() } == "no scene is loaded")
            #expect(await refused { _ = try await session.client.setProperties(["a": 1]) } == "no scene is loaded")
            #expect(await refused { try await session.client.pointerAndWait(x: 0.5, y: 0.5) } == "no scene is loaded")
            #expect(await refused { _ = try await session.client.resize(width: 640, height: 360) } == "no scene is loaded")
            // Unloading nothing succeeds, and the idle host still reports every two seconds.
            try await session.client.unload()
            let recorder = session.recorder
            #expect(await WMSupport.waitUntil(timeout: 5) { recorder.stats.contains { !$0.loaded } })
        }
    }

    // MARK: Load results

    @Test func aLoadThatProducesNothingIsAFailure() async throws {
        try await withWMHost(points: [Self.backdropPoint]) { session in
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
                #expect(kinds.contains("model") && kinds.contains("particle") && kinds.contains("text"), "\(event.issues)")
                #expect(event.issues.contains { $0.object == 1 && $0.message.contains("models/util/solidlayer.json") })
                #expect(!kinds.contains("other"), "every issue is classified: \(event.issues)")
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
        try await withWMHost(points: [Self.backdropPoint]) { session in
            let loaded = try await session.client.load(session.parameters("dg-partial"))
            #expect(loaded.ok)
            #expect(loaded.drawableObjects == 3 && loaded.layersBuilt == 2)
            #expect(loaded.issues == [LoadIssue(kind: "model", object: 30, message: "model not found: models/does_not_exist.json")], "\(loaded.issues)")
            #expect(loaded.unresolved.contains("models/does_not_exist.json"))
            let sample = try #require(SyntheticScene.awayFromWrap(try await session.frames(5)).last)
            #expect(sample.pixels[0].isClose(to: SyntheticScene.backdrop(x: 640, y: 100, time: sample.time), tolerance: 1))
        }
    }

    @Test func itemsThatCannotBeScenesAreRefusedWithAReason() async throws {
        try await withWMHost { session in
            #expect(await session.failure(session.parameters("dg-empty")).contains("nothing to draw"))
            #expect(await session.failure(session.parameters("not-a-scene")).contains("not a scene item (project.json says type \"video\")"))
            #expect(await session.failure(session.parameters("no-such-fixture")).hasPrefix("item folder not found: "))
            var parameters = session.parameters("dg-synthetic")
            parameters.assets = session.scratch.appendingPathComponent("no-assets-here").path
            #expect(await session.failure(parameters).hasPrefix("assets folder not found: "))
            // A folder without project.json.
            parameters = session.parameters("dg-synthetic")
            parameters.item = session.scratch.path
            #expect(await session.failure(parameters).hasPrefix("project.json cannot be read"))
            // Bad requests.
            parameters = session.parameters("dg-synthetic", fps: 500)
            #expect(await session.failure(parameters).contains("outside 1...240"))
            parameters = session.parameters("dg-synthetic", width: 8, height: 8)
            #expect(await session.failure(parameters).contains("too small"))
            parameters = session.parameters("dg-synthetic")
            parameters.item = "relative/path"
            #expect(await session.failure(parameters) == "item must be an absolute path")
            #expect(session.recorder.exit == nil, "refusing a load does not end the host")
            // And the host still loads.
            let loaded = try await session.client.load(session.parameters("dg-synthetic"))
            #expect(loaded.ok)
        }
    }

    /// Items that are damaged in different places: each is a failed load with a reason, and the
    /// host goes on.
    @Test func aDamagedItemIsAFailedLoadWithAReason() async throws {
        try await withWMHost(points: [Self.tilePoint]) { session in
            let files = FileManager.default
            func copy(_ fixture: String, as name: String) throws -> URL {
                let item = session.scratch.appendingPathComponent(name)
                try files.copyItem(at: WMSupport.fixture(fixture), to: item)
                return item
            }
            func failure(_ item: URL) async -> String {
                var parameters = session.parameters("dg-synthetic")
                parameters.item = item.path
                return await session.failure(parameters)
            }
            // project.json cut in the middle.
            var item = try copy("dg-synthetic", as: "cut-project")
            var data = try Data(contentsOf: item.appendingPathComponent("project.json"))
            try data.prefix(data.count / 2).write(to: item.appendingPathComponent("project.json"))
            var text = await failure(item)
            #expect(text.hasPrefix("project.json cannot be read"), "\(text)")

            // scene.json cut in the middle.
            item = try copy("dg-synthetic", as: "cut-scene")
            data = try Data(contentsOf: item.appendingPathComponent("scene.json"))
            try data.prefix(data.count / 2).write(to: item.appendingPathComponent("scene.json"))
            text = await failure(item)
            #expect(text != "(loaded)" && !text.hasPrefix("unexpected"), "\(text)")
            #expect(text.contains("engine"), "the reason is the engine's: \(text)")

            // scene.json missing.
            item = try copy("dg-synthetic", as: "no-scene")
            try files.removeItem(at: item.appendingPathComponent("scene.json"))
            text = await failure(item)
            #expect(text != "(loaded)" && !text.hasPrefix("unexpected"), "\(text)")

            // scene.pkg overwritten with noise of the same length.
            item = try copy("dg-packed", as: "noise-package")
            let size = try Data(contentsOf: item.appendingPathComponent("scene.pkg")).count
            try Data((0..<size).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ 7) }).write(to: item.appendingPathComponent("scene.pkg"))
            text = await failure(item)
            #expect(text != "(loaded)" && !text.hasPrefix("unexpected"), "\(text)")

            // scene.pkg cut in the middle.
            item = try copy("dg-packed", as: "cut-package")
            data = try Data(contentsOf: item.appendingPathComponent("scene.pkg"))
            try data.prefix(data.count / 2).write(to: item.appendingPathComponent("scene.pkg"))
            text = await failure(item)
            #expect(text != "(loaded)" && !text.hasPrefix("unexpected"), "\(text)")

            // A shader file that is empty.
            item = try copy("dg-synthetic", as: "empty-shader")
            try Data().write(to: item.appendingPathComponent("shaders/dg_backdrop.frag"))
            do {
                var parameters = session.parameters("dg-synthetic")
                parameters.item = item.path
                let loaded = try await session.client.load(parameters)
                #expect(!loaded.issues.isEmpty || loaded.layersBuilt != 2, "an empty shader is not silently fine: \(loaded)")
            } catch SceneHostClientError.loadFailed(let event) {
                #expect(event.error?.isEmpty == false)
            }

            #expect(session.recorder.exit == nil, "the host survives every one of them")
            let loaded = try await session.client.load(session.parameters("dg-synthetic"))
            #expect(loaded.ok)
            let sample = try #require(try await session.frames(3).last)
            #expect(sample.pixels[0].red == 159 && sample.pixels[0].green == 159)
        }
    }

    /// "No first frame within the time limit" is a failed load with that reason. The limit is
    /// set to a millisecond here, which no load meets.
    @Test func noFirstFrameWithinTheTimeLimitIsAFailedLoad() async throws {
        try await withWMHost(arguments: ["--load-timeout", "0.001"]) { session in
            let text = await session.failure(session.parameters("dg-synthetic"))
            #expect(text.contains("within 0.001 s"), "\(text)")
            try await Task.sleep(nanoseconds: 400_000_000)
            #expect(session.recorder.samples.isEmpty, "no frame of a failed load")
            #expect(session.recorder.exit == nil)
            let recorder = session.recorder
            #expect(await WMSupport.waitUntil(timeout: 4) { recorder.stats.contains { !$0.loaded } }, "the host has no scene")
        }
    }

    // MARK: Where the host writes

    @Test func cachesGoOnlyToTheDirectoryTheClientNamed() async throws {
        let userTemporary = FileManager.default.temporaryDirectory
        func engineFiles(in directory: URL) -> [String] {
            ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? [])
                .filter { $0.hasPrefix("wallpaper-machine-video-") || $0.hasPrefix("owe-pipelines-") }.sorted()
        }
        let before = engineFiles(in: userTemporary)

        try await withWMHost(points: [Self.tilePoint]) { session in
            try await session.client.load(session.parameters("dg-synthetic"))
            _ = try await session.frames(3)
            let pid = try #require(session.client.hostPID)
            let programs = session.cache.appendingPathComponent("shaders/dg-synthetic/programs01")
            #expect(try FileManager.default.contentsOfDirectory(atPath: programs.path).count >= 2, "the translated shader programs are cached")
            // The engine's temporary directory is the host's own, inside the cache directory.
            var isDirectory: ObjCBool = false
            #expect(FileManager.default.fileExists(atPath: session.cache.appendingPathComponent("tmp-\(pid)").path, isDirectory: &isDirectory) && isDirectory.boolValue)
            let top = try FileManager.default.contentsOfDirectory(atPath: session.cache.path).sorted()
            #expect(top == ["shaders", "tmp-\(pid)"], "nothing else in the cache directory (no Metal pipeline archive): \(top)")

            // A directory a killed host left behind is removed by the next load; one of a
            // process that lives is not.
            let stale = session.cache.appendingPathComponent("tmp-999999")
            let alive = session.cache.appendingPathComponent("tmp-\(getpid())")
            try FileManager.default.createDirectory(at: stale, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: alive, withIntermediateDirectories: true)
            try await session.client.load(session.parameters("dg-synthetic"))
            #expect(!FileManager.default.fileExists(atPath: stale.path))
            #expect(FileManager.default.fileExists(atPath: alive.path))

            // Without a cache directory the scene still renders; the host says what is off.
            var parameters = session.parameters("dg-synthetic")
            parameters.cacheDirectory = nil
            parameters.storageDirectory = nil
            let loaded = try await session.client.load(parameters)
            #expect(loaded.diagnostics.contains { $0.hasPrefix("no cache directory") }, "\(loaded.diagnostics)")
            let sample = try #require(try await session.frames(3).last)
            #expect(sample.pixels[0].red == 159 && sample.pixels[0].green == 159)
            #expect(!FileManager.default.fileExists(atPath: session.cache.appendingPathComponent("tmp-\(pid)").path),
                    "the host took its temporary directory out of the cache directory it no longer has")
            await session.client.terminate()
            let left = try FileManager.default.contentsOfDirectory(atPath: session.cache.path).sorted()
            #expect(left == ["shaders", "tmp-\(getpid())"], "\(left)")
        }
        #expect(engineFiles(in: userTemporary) == before, "nothing of the engine appears in the user's temporary directory")
    }

    /// The private temporary directory goes when the host ends.
    @Test func theTemporaryDirectoryGoesWithTheHost() async throws {
        try await withWMHost { session in
            try await session.client.load(session.parameters("dg-synthetic"))
            let pid = try #require(session.client.hostPID)
            let temporary = session.cache.appendingPathComponent("tmp-\(pid)")
            #expect(FileManager.default.fileExists(atPath: temporary.path))
            await session.client.terminate()
            #expect(WMSupport.processIsGone(pid))
            #expect(!FileManager.default.fileExists(atPath: temporary.path))
        }
    }

    // MARK: Sound

    /// A WAV file of pure digital silence: the sound path runs, nothing can be heard.
    private func makeSoundItem(in scratch: URL) throws -> URL {
        let item = try WMSupport.variant(of: "dg-corners", in: scratch, as: "dg-sound") { scene in
            var objects = try #require(scene["objects"] as? [[String: Any]])
            objects.append(["id": 40, "name": "silence", "sound": ["sounds/silence.wav"], "playbackmode": "loop", "volume": 1])
            scene["objects"] = objects
        }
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
        try await withWMHost(points: [(160, 90)]) { session in
            let item = try makeSoundItem(in: session.scratch)
            var parameters = session.parameters("dg-corners")
            parameters.item = item.path

            // Muted is the default of the protocol.
            #expect(parameters.muted)
            var loaded = try await session.client.load(parameters)
            #expect(loaded.ok && loaded.issues.isEmpty, "\(loaded.issues)")
            #expect(loaded.drawableObjects == 3 && loaded.layersBuilt == 3, "a sound object is not a drawable object")
            let muted = try #require(try await session.frames(3).last)
            #expect(muted.pixels[0] == PixelRGBA(255, 0, 0))

            // Asked for: the load succeeds with the (silent) file, and the picture plays.
            parameters.muted = false
            loaded = try await session.client.load(parameters)
            #expect(loaded.ok)
            #expect(!loaded.issues.contains { $0.kind == "sound" }, "\(loaded.issues)")
            let sample = try #require(try await session.frames(10).last)
            #expect(sample.pixels[0] == PixelRGBA(255, 0, 0))
            // Pause and resume go through the sound player too.
            try await session.client.pause()
            try await session.client.resume()
            _ = try await session.frames(3)

            // The switch of a running scene: nothing is loaded again.
            let first = try #require(try await session.frames(3).last)
            try await session.client.setMuted(true)
            try await session.client.setMuted(true)
            try await session.client.setMuted(false)
            let second = try #require(try await session.frames(3).last)
            #expect(second.number > first.number && second.time > first.time, "the scene was not loaded again")
            #expect(session.recorder.exit == nil)

            // A sound file that is not there is reported, and the picture still plays.
            try FileManager.default.removeItem(at: item.appendingPathComponent("sounds/silence.wav"))
            loaded = try await session.client.load(parameters)
            #expect(loaded.ok)
            #expect(loaded.issues.contains { $0.kind == "sound" && $0.message.contains("sounds/silence.wav") }, "\(loaded.issues) \(loaded.unresolved) \(loaded.diagnostics) HOST LOG: \(session.hostLog.suffix(3000))")
            #expect(loaded.drawableObjects == 3 && loaded.layersBuilt == 3)
        }
    }

    // MARK: The executable by itself

    private func runHost(_ arguments: [String], closeInputAfter delay: TimeInterval?) throws -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = WMSupport.host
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
        #expect(Date().timeIntervalSince(start) < 2.5, "within two seconds of the end of input")
        let first = try #require(run.output.split(separator: "\n").first)
        #expect(try ProtocolCodec.decodeEvent(String(first)) == .hello(HelloEvent(
            engine: "wm", engineVersion: "a27c032+driftglass.6", pid: Int(try #require(JSONValue.parse(String(first))?["pid"].intValue)),
            maximumWidth: 2560, maximumHeight: 1664, transport: .globalID,
            // Increment 6 added `audio` and the per-wallpaper options; round 2 of 1.0.0 `quality`.
            takes: ["setMuted", "setVolume", "setRate", "fps", "buttons", "audio", "color", "brightness", "contrast", "saturation",
                    "hue", "filter", "filterStrength", "parallax", "quality"], minimumRate: 0.1, maximumRate: 2)))
        // Nothing but protocol lines on standard output.
        for line in run.output.split(separator: "\n") {
            #expect((try? ProtocolCodec.decodeEvent(String(line))) != nil, "\(line)")
        }
    }

    @Test func theHostRefusesToStartWithoutARendezvousName() throws {
        let run = try runHost([], closeInputAfter: nil)
        #expect(run.status == 64)
        #expect(run.output.isEmpty, "nothing on the event channel")
        #expect(try runHost(["--rendezvous", "x", "--window"], closeInputAfter: nil).status == 64)
        #expect(try runHost(["--rendezvous", "x", "--load-timeout", "never"], closeInputAfter: nil).status == 64)
        let help = try runHost(["--help"], closeInputAfter: nil)
        #expect(help.status == 0)
    }

    /// The deprecated fallback transport works with this host as well.
    @Test func theGlobalIDTransportDeliversFrames() async throws {
        try await withWMHost(points: [Self.backdropPoint], configure: { $0.transport = .globalID }) { session in
            let loaded = try await session.client.load(session.parameters("dg-synthetic"))
            #expect(loaded.ok)
            for sample in SyntheticScene.awayFromWrap(try await session.frames(5)) {
                #expect(sample.pixels[0].isClose(to: SyntheticScene.backdrop(x: 640, y: 100, time: sample.time), tolerance: 1))
            }
        }
    }

    /// Malformed requests get an answer when they carry a number, an `error` event otherwise,
    /// and never end the host.
    @Test func malformedRequestsDoNotEndTheHost() throws {
        let process = Process()
        process.executableURL = WMSupport.host
        process.arguments = ["--surface-transport", "global-id"]
        let input = Pipe(), output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let deep = String(repeating: "[", count: 200) + String(repeating: "]", count: 200)
        let lines = [
            "this is not json",
            #"{"seq":1,"type":"frobnicate"}"#,
            #"{"seq":2,"type":"load"}"#,
            #"{"seq":3,"type":"setProperties","properties":{"a":\#(deep)}}"#,
            #"{"seq":4,"type":"pause"}"#,
            "",
            #"{"seq":5,"type":"unload"}"#,
            #"{"seq":6,"type":"quit"}"#,
        ]
        input.fileHandleForWriting.write(Data((lines.joined(separator: "\n") + "\n").utf8))
        DispatchQueue.global().asyncAfter(deadline: .now() + 10) { if process.isRunning { kill(process.processIdentifier, SIGKILL) } }
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
        let events = text.split(separator: "\n").compactMap { try? ProtocolCodec.decodeEvent(String($0)) }
        var replies: [Int: ReplyEvent] = [:]
        var errors: [String] = []
        for event in events {
            if case .reply(let reply) = event { replies[reply.seq] = reply }
            if case .error(let text, let fatal) = event { errors.append(text); #expect(!fatal) }
        }
        #expect(errors.contains { $0.contains("not JSON") }, "\(errors)")
        #expect(replies[1]?.ok == false && replies[1]?.error?.contains("frobnicate") == true, "\(String(describing: replies[1]))")
        #expect(replies[2]?.ok == false, "a load without its fields is answered: \(String(describing: replies[2]))")
        #expect(replies[3] == nil && errors.contains { $0.contains("nest deeper") }, "a line nested too deeply is dropped with an error: \(errors)")
        #expect(replies[4]?.error == "no scene is loaded")
        #expect(replies[5]?.ok == true)
        #expect(replies[6]?.ok == true)
    }
}
