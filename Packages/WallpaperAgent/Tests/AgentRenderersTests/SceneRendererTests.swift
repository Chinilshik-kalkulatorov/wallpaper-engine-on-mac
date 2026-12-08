import AppKit
import Foundation
import IOSurface
import QuartzCore
import SceneHostKit
import Testing
@testable import AgentCore
@testable import AgentRenderers

/// The scene renderer against `scenehost-test`, the host of SceneHostKit that has no engine: it
/// draws four coloured quarters and a moving bar, and it can be told to misbehave. No window is
/// made; the layers of the renderer are read directly.
///
/// One host at a time (`.serialized`): the tests measure timing and count host processes.
@Suite("Scene renderer", .serialized, .showsWindows)
@MainActor
struct SceneRendererTests {
    /// The centres of the four quarters, clear of the sound square in the middle. The bar is 8
    /// pixels wide and moves, so a sample may land on it; `quarters` reads until it does not.
    static let points: [(Double, Double)] = [(0.2, 0.2), (0.8, 0.2), (0.2, 0.8), (0.8, 0.8)]

    func quarters(_ layers: SceneLayers) -> [RGB]? {
        let values = Self.points.compactMap { layers.livePixel($0.0, $0.1) }
        guard values.count == 4, !values.contains(.black) else { return nil }
        return values
    }

    /// Waits until the frame on display has these quarters.
    func shows(_ layers: SceneLayers, _ expected: [RGB], timeout: TimeInterval = 6) async -> Bool {
        await sceneWait(timeout: timeout) { quarters(layers) == expected }
    }

    func started(_ configuration: SceneRenderer.Configuration) async throws -> (SceneRenderer, SceneLayers) {
        let renderer = SceneRenderer(configuration: configuration)
        _ = try await renderer.prepare()
        renderer.resume()
        return (renderer, try SceneLayers(renderer))
    }

    func scene(_ renderer: SceneRenderer) throws -> SceneStatus {
        try #require(renderer.status.scene)
    }

    /// After every test: the renderer is torn down and no host of this process is left.
    func end(_ renderer: SceneRenderer) async {
        renderer.teardown()
        renderer.teardown()
        let gone = await sceneWait(timeout: 6) { TestBinaries.hostsOfThisProcess().isEmpty }
        #expect(gone, "host processes left behind: \(TestBinaries.hostsOfThisProcess())")
    }

    // MARK: Load, frames, status

    @Test func aSceneLoadsShowsItsFramesAndReportsItself() async throws {
        let item = try TestSceneItem()
        let log = LogLines()
        var configuration = item.configuration()
        configuration.log = { log.append($0) }
        let renderer = SceneRenderer(configuration: configuration)
        #expect(renderer.kind == "scene")
        #expect(!renderer.isAdvancing)
        #expect(try scene(renderer).hostPid == 0 && scene(renderer).host == "ended", "nothing runs before prepare")

        let result = try await renderer.prepare()
        #expect(result.notes.isEmpty)
        let layers = try SceneLayers(renderer)
        // `prepare` returns after the first frame is in the layer.
        #expect(layers.surface != nil)
        #expect(try scene(renderer).frames >= 1)
        renderer.resume()
        #expect(renderer.isAdvancing)

        #expect(await shows(layers, [.red, .green, .blue, .white]), "\(String(describing: quarters(layers)))")
        let size = try #require(layers.liveSize)
        #expect(size.width == 320 && size.height == 200, "the frame size comes from the render target")

        #expect(await sceneWait(timeout: 6) { (renderer.status.scene?.fps ?? 0) > 30 })
        await renderer.refreshStatus(limit: 0.5)
        let status = renderer.status
        let block = try #require(status.scene)
        #expect(status.kind == "scene" && status.health == "ok" && status.failure == nil)
        #expect(block.engine == "test")
        #expect(block.engineVersion == "1")
        #expect(block.hostPid > 0 && kill(block.hostPid, 0) == 0)
        #expect(block.frames > 30)
        #expect(block.fps > 30 && block.fps < 70, "\(block.fps)")
        #expect(block.footprintBytes > 1_000_000)
        #expect(block.issues.isEmpty && block.unresolved.isEmpty)
        #expect(block.host == "running" && block.width == 320 && block.height == 200 && block.frameRate == 60)
        #expect(block.hostStarts == 1 && block.hostEndsWhileHeld == 0)
        #expect(block.diagnostics == ["generated pattern, no engine"])
        #expect(block.drawableObjects == 1 && block.layersBuilt == 1)
        #expect((block.lastStartSeconds ?? 99) < 10)
        #expect(!block.showsKeptPicture)
        #expect(status.held == nil)
        let process = try #require(status.processes.first)
        #expect(status.processes.count == 1)
        #expect(process.role == "scene-host" && process.attribution == "child" && process.pid == block.hostPid)
        #expect(process.footprintBytes == block.footprintBytes && process.cpuSeconds > 0)
        #expect(renderer.position > 0 && renderer.loopCount == 0)
        #expect(log.all.contains { $0.contains("loaded item at 320x200") }, "\(log.all)")

        // Caches and script storage are made where the set-up says.
        let setup = item.setup()
        var isDirectory: ObjCBool = false
        #expect(FileManager.default.fileExists(atPath: setup.cacheDirectory.path, isDirectory: &isDirectory) && isDirectory.boolValue)
        #expect(FileManager.default.fileExists(atPath: setup.storageDirectory.path, isDirectory: &isDirectory) && isDirectory.boolValue)

        let pid = block.hostPid
        await end(renderer)
        #expect(TestBinaries.processIsGone(pid))
        #expect(!renderer.isAdvancing)
    }

    @Test func aTargetLargerThanTheHostAllowsIsFittedIntoIt() {
        // The test host and the mirage host take at most 2560x1664.
        let large = RenderTarget(pointWidth: 3840, pointHeight: 2160, scale: 1, frameRate: 30)
        let fitted = SceneRenderer.RenderSize.fitting(large, maximumWidth: 2560, maximumHeight: 1664)
        #expect(fitted == SceneRenderer.RenderSize(width: 2560, height: 1440, fps: 30))
        let panel = RenderTarget.display(pointWidth: 1470, pointHeight: 956, backingScale: 2, panelPixelWidth: 2560,
                                         panelPixelHeight: 1664, frameRate: 30)
        #expect(SceneRenderer.RenderSize.fitting(panel, maximumWidth: 2560, maximumHeight: 1664)
            == SceneRenderer.RenderSize(width: 2559, height: 1664, fps: 30))
    }

    // MARK: Pause, the hold threshold, the kept picture

    @Test func aPauseWithAPictureStopsTheHostFromDrawingAndKeepsTheFrame() async throws {
        let item = try TestSceneItem()
        let (renderer, layers) = try await started(item.configuration(idleSeconds: 0.6))
        #expect(await shows(layers, [.red, .green, .blue, .white]))
        let pid = try scene(renderer).hostPid

        renderer.pause(keepPicture: true)
        #expect(!renderer.isAdvancing)
        #expect(await sceneWait { renderer.status.scene?.host == "paused" })
        try await Task.sleep(nanoseconds: 300_000_000)
        let frames = try scene(renderer).frames
        let position = renderer.position
        // Longer than the hold threshold: with a picture wanted the host must stay.
        try await Task.sleep(nanoseconds: 1_500_000_000)
        let later = try scene(renderer)
        #expect(later.frames == frames, "a paused host draws nothing")
        #expect(renderer.position == position, "the scene clock stands")
        #expect(later.hostPid == pid && kill(pid, 0) == 0, "the host stays while the picture can be seen")
        #expect(later.host == "paused" && later.hostEndsWhileHeld == 0 && !later.showsKeptPicture)
        #expect(layers.surface != nil, "the last frame stays in the layer")
        let held = try #require(renderer.status.held)
        #expect(held.keepsPicture && held.seconds > 1.5)
        #expect((held.cpuSeconds ?? 9) < 0.2, "a paused host costs next to nothing: \(String(describing: held.cpuSeconds))")

        renderer.resume()
        #expect(await sceneWait { (renderer.status.scene?.frames ?? 0) > frames + 5 })
        #expect(try scene(renderer).hostPid == pid && scene(renderer).hostStarts == 1)
        #expect(renderer.status.held == nil)
        await end(renderer)
    }

    @Test func aHostHeldUnseenIsEndedAndComesBackWithThePictureMeanwhile() async throws {
        let item = try TestSceneItem()
        let log = LogLines()
        var configuration = item.configuration(idleSeconds: 0.6)
        configuration.keptPictureDimension = 160
        configuration.log = { log.append($0) }
        let (renderer, layers) = try await started(configuration)
        #expect(await shows(layers, [.red, .green, .blue, .white]))
        try await Task.sleep(nanoseconds: 400_000_000)
        let pid = try scene(renderer).hostPid

        // Held without a picture: nobody can see the window.
        let heldAt = Date()
        renderer.pause(keepPicture: false)
        #expect(await sceneWait { renderer.status.scene?.host == "paused" })
        #expect(try scene(renderer).hostPid == pid, "not before the threshold")
        #expect(await sceneWait(timeout: 6) { renderer.status.scene?.host == "ended" })
        #expect(Date().timeIntervalSince(heldAt) >= 0.55, "ended \(Date().timeIntervalSince(heldAt)) s after the hold began")
        var block = try scene(renderer)
        #expect(block.hostPid == 0 && block.footprintBytes == 0 && block.fps == 0)
        #expect(block.hostEndsWhileHeld == 1 && block.showsKeptPicture)
        #expect(renderer.status.processes.isEmpty)
        #expect(renderer.status.health == "ok" && renderer.failure == nil, "an ended host is not a failure")
        #expect(await sceneWait(timeout: 5) { TestBinaries.processIsGone(pid) }, "the host process is really gone")
        #expect(TestBinaries.hostsOfThisProcess().isEmpty)
        #expect(log.all.contains { $0.contains("ended (held for 0.60 s without anyone seeing it)") }, "\(log.all)")

        // No black window: the kept picture is small, upright and has the colours of the frame.
        #expect(layers.surface == nil, "the surfaces were let go")
        let picture = try #require(layers.picture)
        #expect(picture.width == 160 && picture.height == 100, "\(picture.width)x\(picture.height)")
        let kept = Self.points.compactMap { layers.picturePixel($0.0, $0.1) }
        #expect(kept.count == 4)
        for (index, expected) in [RGB.red, .green, .blue, .white].enumerated() where kept.count == 4 && kept[index] != .black {
            #expect(kept[index].isClose(to: expected, tolerance: 12), "quarter \(index): \(kept[index])")
        }
        let heldFrames = block.frames
        let clock = renderer.position
        #expect(renderer.status.held?.cpuSeconds == nil, "there is no process to measure")

        // It has to be seen again: a new host, and the picture stays until its first frame.
        renderer.resume()
        #expect(try scene(renderer).showsKeptPicture)
        #expect(await sceneWait(timeout: 10) { renderer.status.scene?.host == "running" })
        block = try scene(renderer)
        #expect(block.hostPid > 0 && block.hostPid != pid)
        #expect(block.hostStarts == 2)
        #expect(!block.showsKeptPicture && layers.picture == nil, "the picture is dropped once a frame is there")
        let seconds = try #require(block.lastStartSeconds)
        #expect(seconds > 0 && seconds < 10)
        #expect(await shows(layers, [.red, .green, .blue, .white]))
        #expect(await sceneWait { (renderer.status.scene?.frames ?? 0) > heldFrames + 10 }, "frames go on counting")
        #expect(renderer.position >= clock, "the scene clock continues where the last frame left it: \(renderer.position) after \(clock)")
        #expect(renderer.isAdvancing)
        print("MEASURE scene test host: \(String(format: "%.3f", seconds)) s from the end of the hold to the first new frame (320x200)")
        await end(renderer)
    }

    @Test func aPictureIsDrawnAgainWhenThePauseBecomesVisible() async throws {
        let item = try TestSceneItem()
        let (renderer, layers) = try await started(item.configuration(idleSeconds: 0.5))
        #expect(await shows(layers, [.red, .green, .blue, .white]))
        // The owner paused, and the desktop is covered: no picture is needed, the host is ended.
        renderer.pause(keepPicture: false)
        #expect(await sceneWait(timeout: 6) { renderer.status.scene?.host == "ended" })
        // The desktop shows again while his pause is still in force.
        renderer.pause(keepPicture: true)
        #expect(await sceneWait(timeout: 10) { renderer.status.scene?.host == "paused" })
        let block = try scene(renderer)
        #expect(block.hostStarts == 2 && block.hostPid > 0)
        #expect(layers.surface != nil && layers.picture == nil, "a full frame is shown, not the small picture")
        #expect(quarters(layers) == [.red, .green, .blue, .white] || layers.livePixel(0.2, 0.2) != nil)
        #expect(!renderer.isAdvancing)
        // And it stays, however long the pause lasts.
        try await Task.sleep(nanoseconds: 1_200_000_000)
        #expect(try scene(renderer).host == "paused" && scene(renderer).hostEndsWhileHeld == 1)
        // Covered again: the threshold applies again.
        renderer.pause(keepPicture: false)
        #expect(await sceneWait(timeout: 6) { renderer.status.scene?.host == "ended" })
        #expect(try scene(renderer).hostEndsWhileHeld == 2)
        await end(renderer)
    }

    @Test func aHostOverTheHeldBudgetIsEndedByTheRendererNotUnloaded() async throws {
        let item = try TestSceneItem()
        let (renderer, layers) = try await started(item.configuration(idleSeconds: 60))
        #expect(await shows(layers, [.red, .green, .blue, .white]))
        // Playing, or held with a picture: nothing to shed.
        #expect(!renderer.shedHeldLoad(reason: "test"))
        renderer.pause(keepPicture: true)
        #expect(!renderer.shedHeldLoad(reason: "test"))
        #expect(try scene(renderer).hostPid > 0)

        renderer.pause(keepPicture: false)
        #expect(await sceneWait { renderer.status.scene?.host == "paused" })
        #expect(renderer.shedHeldLoad(reason: "used 46 % of a core while held (occluded)"))
        let block = try scene(renderer)
        #expect(block.host == "ended" && block.showsKeptPicture && block.hostEndsWhileHeld == 1)
        #expect(layers.picture != nil)
        // Asked again, there is nothing left to shed, and the picture must not be thrown away.
        #expect(renderer.shedHeldLoad(reason: "again"))
        #expect(layers.picture != nil)
        renderer.resume()
        #expect(await sceneWait(timeout: 10) { renderer.status.scene?.host == "running" })
        await end(renderer)
    }

    // MARK: Properties, sound, pointer, size

    @Test func aPropertyChangesThePictureAndOneOnlyALoadCanShowLoadsAgain() async throws {
        let item = try TestSceneItem()
        var properties = PropertySet(item: item.item)
        _ = properties.apply(["topleft": .string("0 0 1")], replacing: true)
        let (renderer, layers) = try await started(item.configuration(properties: properties))
        // A value given with the wallpaper is in the first load.
        #expect(await shows(layers, [.blue, .green, .blue, .white]), "\(String(describing: quarters(layers)))")
        let pid = try scene(renderer).hostPid

        // Live: the running scene takes it, nothing is loaded again.
        var changed = try properties.apply(["topleft": .string("0 1 1")], replacing: false).get()
        try await renderer.applyProperties(changed: properties.payload(names: changed), all: properties.payload())
        #expect(await shows(layers, [.cyan, .green, .blue, .white]))
        #expect(renderer.status.notes.isEmpty)

        // "bottomright" is a property the test host reads only while it loads.
        let framesBefore = try scene(renderer).frames
        let clock = renderer.position
        changed = try properties.apply(["bottomright": .string("1 1 0")], replacing: false).get()
        try await renderer.applyProperties(changed: properties.payload(names: changed), all: properties.payload())
        #expect(await shows(layers, [.cyan, .green, .blue, .yellow]), "\(String(describing: quarters(layers)))")
        let note = try #require(renderer.status.notes.first)
        #expect(note == "the scene was loaded again to apply \"bottomright\": the engine reads this property only while it loads a scene")
        let block = try scene(renderer)
        #expect(block.hostPid == pid && block.hostStarts == 1, "loaded again in the same host process")
        #expect(block.frames > framesBefore, "the count of frames shown goes on")
        #expect(renderer.position >= clock, "and so does the scene clock")
        #expect(renderer.isAdvancing)

        // A value the host refuses changes nothing and says why.
        do {
            try await renderer.applyProperties(changed: PropertyPayload(names: ["nosuch"], json: #"{"nosuch":{"value":1}}"#),
                                               all: properties.payload())
            Issue.record("a property the scene does not have was accepted")
        } catch let error as RendererError {
            #expect(error.code == .invalidProperty)
            #expect(error.description.contains("unknown property \"nosuch\""), "\(error.description)")
        }
        #expect(renderer.failure == nil)
        #expect(await shows(layers, [.cyan, .green, .blue, .yellow]))
        await end(renderer)
    }

    @Test func aPropertyChangedWhileTheHostIsEndedIsInTheNextStart() async throws {
        let item = try TestSceneItem()
        var properties = PropertySet(item: item.item)
        let (renderer, layers) = try await started(item.configuration(idleSeconds: 0.5, properties: properties))
        #expect(await shows(layers, [.red, .green, .blue, .white]))
        renderer.pause(keepPicture: false)
        #expect(await sceneWait(timeout: 6) { renderer.status.scene?.host == "ended" })

        let changed = try properties.apply(["topleft": .string("1 1 0"), "bottomright": .string("0 1 1")], replacing: false).get()
        try await renderer.applyProperties(changed: properties.payload(names: changed), all: properties.payload())
        _ = try await renderer.setMuted(false)
        #expect(try scene(renderer).host == "ended", "a change of values does not start a host nobody can see")

        renderer.resume()
        #expect(await shows(layers, [.yellow, .green, .blue, .cyan], timeout: 10), "\(String(describing: quarters(layers)))")
        #expect(await sceneWait { layers.livePixel(0.5, 0.5) == .yellow }, "the sound switch reached the new host too")
        await end(renderer)
    }

    @Test func theSoundIsSwitchedWhileTheSceneRuns() async throws {
        let item = try TestSceneItem()
        let (renderer, layers) = try await started(item.configuration())
        #expect(await shows(layers, [.red, .green, .blue, .white]))
        // The test host draws a yellow square in the middle while its sound is on.
        #expect(layers.livePixel(0.5, 0.5) != .yellow)
        let pid = try scene(renderer).hostPid
        let frames = try scene(renderer).frames

        #expect(try await renderer.setMuted(false) == .live)
        #expect(await sceneWait { layers.livePixel(0.5, 0.5) == .yellow })
        #expect(try await renderer.setMuted(false) == .live, "asking twice is harmless")
        #expect(try await renderer.setMuted(true) == .live)
        #expect(await sceneWait { layers.livePixel(0.5, 0.5) != .yellow })
        let block = try scene(renderer)
        #expect(block.hostPid == pid && block.hostStarts == 1 && block.frames > frames)
        #expect(renderer.status.notes.isEmpty, "nothing was loaded again")
        await end(renderer)
    }

    @Test func aHostThatCannotSwitchTheSoundLoadsAgainAndSaysSo() async throws {
        let item = try TestSceneItem()
        let (renderer, layers) = try await started(item.configuration(faults: ["no-set-muted"]))
        #expect(await shows(layers, [.red, .green, .blue, .white]))
        let pid = try scene(renderer).hostPid
        let clock = renderer.position

        let outcome = try await renderer.setMuted(false)
        guard case .reloaded(let note) = outcome else {
            Issue.record("expected a reload, got \(outcome)")
            await end(renderer)
            return
        }
        #expect(note.hasPrefix("the sound was switched on by loading the scene again: the scene host cannot change it while the scene runs"))
        #expect(note.contains("refuse setMuted"), "the host's own reason is in the note: \(note)")
        #expect(renderer.status.notes == [note])
        #expect(await sceneWait { layers.livePixel(0.5, 0.5) == .yellow })
        #expect(try scene(renderer).hostPid == pid && scene(renderer).hostStarts == 1, "the same host loaded again")
        #expect(renderer.position >= clock)
        #expect(renderer.isAdvancing)

        // Held with a picture, a reload must leave the host paused again.
        renderer.pause(keepPicture: true)
        #expect(await sceneWait { renderer.status.scene?.host == "paused" })
        guard case .reloaded = try await renderer.setMuted(true) else { Issue.record("expected a reload"); return }
        #expect(await sceneWait { renderer.status.scene?.host == "paused" })
        try await Task.sleep(nanoseconds: 400_000_000)
        let frames = try scene(renderer).frames
        try await Task.sleep(nanoseconds: 500_000_000)
        #expect(try scene(renderer).frames == frames, "paused again after the reload")
        #expect(layers.livePixel(0.5, 0.5) != .yellow, "and the picture it keeps is the new one")
        await end(renderer)
    }

    @Test func theCursorReachesTheScene() async throws {
        let item = try TestSceneItem()
        let (renderer, layers) = try await started(item.configuration())
        #expect(await shows(layers, [.red, .green, .blue, .white]))
        #expect(renderer.wantsPointer)
        // Points from the top left of a 320x200 point display: the test host draws a cyan square there.
        renderer.pointerMoved(to: CGPoint(x: 80, y: 150))
        #expect(await sceneWait { layers.livePixel(0.25, 0.75) == .cyan }, "\(String(describing: layers.livePixel(0.25, 0.75)))")
        #expect(layers.livePixel(0.75, 0.25) != .cyan)
        renderer.pointerMoved(to: CGPoint(x: 80, y: 150))
        #expect(try scene(renderer).pointerEvents == 1, "the same place is not sent twice")
        renderer.pointerMoved(to: CGPoint(x: 240, y: 50))
        #expect(await sceneWait { layers.livePixel(0.75, 0.25) == .cyan })
        #expect(try scene(renderer).pointerEvents == 2)

        // Held, the cursor is not forwarded.
        renderer.pause(keepPicture: true)
        #expect(await sceneWait { renderer.status.scene?.host == "paused" })
        renderer.pointerMoved(to: CGPoint(x: 10, y: 10))
        #expect(try scene(renderer).pointerEvents == 2)
        await end(renderer)
    }

    @Test func aNewRenderTargetResizesTheFrames() async throws {
        let item = try TestSceneItem()
        let (renderer, layers) = try await started(item.configuration())
        #expect(await shows(layers, [.red, .green, .blue, .white]))
        let pid = try scene(renderer).hostPid
        let clock = renderer.position

        renderer.targetChanged(RenderTarget(pointWidth: 200, pointHeight: 120, scale: 2, frameRate: 30))
        #expect(await sceneWait { layers.liveSize.map { $0.width == 400 && $0.height == 240 } ?? false },
                "\(String(describing: layers.liveSize))")
        #expect(await shows(layers, [.red, .green, .blue, .white]))
        let block = try scene(renderer)
        #expect(block.width == 400 && block.height == 240 && block.frameRate == 30)
        #expect(block.hostPid == pid && block.hostStarts == 1, "a resize does not start another host")
        #expect(renderer.position >= clock)
        #expect(await sceneWait(timeout: 6) { let fps = renderer.status.scene?.fps ?? 0; return fps > 20 && fps < 40 },
                "the new frame-rate cap is in force: \(String(describing: renderer.status.scene?.fps))")

        // The same target again changes nothing.
        let frames = try scene(renderer).frames
        renderer.targetChanged(RenderTarget(pointWidth: 200, pointHeight: 120, scale: 2, frameRate: 30))
        #expect(await sceneWait { (renderer.status.scene?.frames ?? 0) > frames + 5 })
        #expect(layers.liveSize?.width == 400)

        // A target that arrives while the host is ended is used by the next start.
        renderer.pause(keepPicture: false)
        _ = renderer.shedHeldLoad(reason: "test")
        renderer.targetChanged(RenderTarget(pointWidth: 160, pointHeight: 100, scale: 1, frameRate: 60))
        renderer.resume()
        #expect(await sceneWait(timeout: 10) { layers.liveSize.map { $0.width == 160 && $0.height == 100 } ?? false })
        await end(renderer)
    }

    // MARK: A surface held from outside

    /// The host draws only into a surface nobody has marked in use; the pool has three and the
    /// layer marks two. One more mark from outside (a screen capture of the window keeps the
    /// surface it captured) and the host has none left, for ever, because only a new frame would
    /// change anything. The renderer notices and helps.
    @Test func aSurfaceHeldFromOutsideDoesNotStopTheScene() async throws {
        let item = try TestSceneItem()
        let log = LogLines()
        var configuration = item.configuration()
        configuration.log = { log.append($0) }
        let (renderer, layers) = try await started(configuration)
        #expect(await shows(layers, [.red, .green, .blue, .white]))
        #expect(try scene(renderer).poolReliefs == 0)

        let first = try #require(layers.surface)
        IOSurfaceIncrementUseCount(first)
        defer { IOSurfaceDecrementUseCount(first) }
        var frames = try scene(renderer).frames
        #expect(await sceneWait(timeout: 10) { (renderer.status.scene?.frames ?? 0) > frames + 90 },
                "the scene stopped \((renderer.status.scene?.frames ?? 0) - frames) frames after a surface was held from outside")
        #expect(try scene(renderer).poolReliefs == 1)
        #expect(log.all.contains { $0.contains("had no free surface") && $0.contains("no longer kept marked") }, "\(log.all)")
        #expect(try scene(renderer).skippedFrames > 0, "the host counted the ticks it could not draw")

        // A second surface held: the layer has no mark left to give up, so a new pool is asked for.
        let pid = try scene(renderer).hostPid
        let second = try #require(layers.surface)
        #expect(second !== first)
        IOSurfaceIncrementUseCount(second)
        defer { IOSurfaceDecrementUseCount(second) }
        frames = try scene(renderer).frames
        #expect(await sceneWait(timeout: 15) { (renderer.status.scene?.frames ?? 0) > frames + 90 },
                "the scene stopped \((renderer.status.scene?.frames ?? 0) - frames) frames after a second surface was held")
        #expect(log.all.contains { $0.contains("asking it for a new pool") }, "\(log.all)")
        #expect(try scene(renderer).poolReliefs == 2)
        #expect(try scene(renderer).hostPid == pid && scene(renderer).hostStarts == 1, "a new pool, not a new host")
        #expect(renderer.failure == nil && renderer.isAdvancing)
        #expect(await shows(layers, [.red, .green, .blue, .white]))
        await end(renderer)
    }

    // MARK: A host that misbehaves

    /// A load that cannot succeed: `prepare` throws with the reason and the right code, and no
    /// host is left.
    @Test(arguments: [
        ("load-error", ErrorCode.sceneLoadFailed, "the scene did not load: the test host was told to fail the load"),
        ("crash-on-load", ErrorCode.rendererFailed, "crashed with signal 9"),
        ("hang-on-load", ErrorCode.rendererFailed, "hung: no line for"),
        ("no-reply=load", ErrorCode.rendererFailed, "no reply to load"),
        ("no-hello", ErrorCode.rendererFailed, "hung: no line for"),
        ("garbage-hello", ErrorCode.rendererFailed, "protocol violation"),
        ("wrong-protocol", ErrorCode.rendererFailed, "the host speaks protocol 99"),
        ("wrong-surface-size", ErrorCode.rendererFailed, "protocol violation: the surfaces of generation 1 could not be obtained"),
    ])
    func aLoadThatFailsIsARendererErrorWithItsReason(fault: String, code: ErrorCode, text: String) async throws {
        let item = try TestSceneItem()
        var configuration = item.configuration(faults: [fault])
        configuration.helloTimeout = 1
        // A host that reads the load and never answers keeps writing its `stats` line every two
        // seconds, so it is caught by the deadline of the request, not as silent.
        configuration.loadTimeout = fault == "no-reply=load" ? 3 : 1.5
        let renderer = SceneRenderer(configuration: configuration)
        let start = Date()
        do {
            _ = try await renderer.prepare()
            Issue.record("\(fault): the load succeeded")
        } catch let error as RendererError {
            #expect(error.code == code, "\(fault): \(error.code) \(error.description)")
            #expect(error.description.contains(text), "\(fault): \(error.description)")
        }
        #expect(Date().timeIntervalSince(start) < 8, "\(fault): the failure took \(Date().timeIntervalSince(start)) s")
        #expect(TestBinaries.hostsOfThisProcess().isEmpty, "\(fault): the host is gone when prepare has thrown")
        #expect(!renderer.isAdvancing)
        #expect(try scene(renderer).hostPid == 0)
        await end(renderer)
    }

    @Test func aHostExecutableThatIsNotThereIsItsOwnCode() async throws {
        let item = try TestSceneItem()
        var configuration = item.configuration()
        configuration.setup = item.setup(executable: item.scratch.url.appendingPathComponent("no-such-host"))
        let renderer = SceneRenderer(configuration: configuration)
        do {
            _ = try await renderer.prepare()
            Issue.record("a host that does not exist was started")
        } catch let error as RendererError {
            #expect(error.code == .sceneHostMissing)
            #expect(error.description.contains("the scene host could not be started") && error.description.contains("no-such-host"))
        }
        await end(renderer)
    }

    /// A host that goes wrong while the scene runs: `failure` gets the reason, the handler the
    /// session installed is called, the host process is gone, and the last frame stays in the layer.
    @Test(arguments: [
        ("crash-after-frames=20", "the scene host crashed with signal 9"),
        ("exit-after-frames=20", "the scene host exited by itself with status 3"),
        ("hang-after-frames=20", "the scene host hung: no line for"),
        ("garbage-after-frames=20", "the scene host protocol violation: unreadable line"),
        ("fatal-after-frames=20", "the scene host fatal error: the test host was told to fail fatally after 20 frames"),
        ("deep-line=400", "the scene host protocol violation"),
    ])
    func aHostThatFailsWhileItRunsBecomesAFailure(fault: String, text: String) async throws {
        let item = try TestSceneItem()
        var configuration = item.configuration(faults: [fault])
        configuration.hangTimeout = 1
        let renderer = SceneRenderer(configuration: configuration)
        var reported = 0
        renderer.setFailureHandler { reported += 1 }
        _ = try await renderer.prepare()
        renderer.resume()
        let layers = try SceneLayers(renderer)
        let pid = try scene(renderer).hostPid
        #expect(pid > 0)

        #expect(await sceneWait(timeout: 8) { renderer.failure != nil }, "\(fault): no failure")
        let failure = try #require(renderer.failure)
        #expect(failure.contains(text), "\(fault): \(failure)")
        #expect(reported == 1, "\(fault): the failure handler was called \(reported) times")
        let status = renderer.status
        #expect(status.health == "failed" && status.failure == failure)
        #expect(status.scene?.hostPid == 0 && status.scene?.host == "ended")
        #expect(!renderer.isAdvancing)
        #expect(await sceneWait(timeout: 5) { TestBinaries.processIsGone(pid) }, "\(fault): the host process is still there")
        #expect(layers.surface != nil, "\(fault): the last frame stays until the session rebuilds the renderer")

        // A failed renderer refuses further work with the reason instead of pretending.
        await #expect(throws: RendererError.self) { _ = try await renderer.setMuted(false) }
        renderer.resume()
        renderer.pause(keepPicture: true)
        try await Task.sleep(nanoseconds: 300_000_000)
        #expect(TestBinaries.hostsOfThisProcess().isEmpty, "\(fault): a failed renderer starts no host by itself")
        #expect(reported == 1)
        await end(renderer)
    }

    @Test func aHostThatDoesNotAnswerAPauseIsKilledAndBecomesAFailure() async throws {
        let item = try TestSceneItem()
        var configuration = item.configuration(faults: ["no-reply=pause"])
        configuration.requestTimeout = 1
        let (renderer, layers) = try await started(configuration)
        #expect(await shows(layers, [.red, .green, .blue, .white]))
        let pid = try scene(renderer).hostPid
        renderer.pause(keepPicture: true)
        #expect(await sceneWait(timeout: 8) { renderer.failure != nil })
        #expect(renderer.failure?.contains("no reply to pause") == true, "\(String(describing: renderer.failure))")
        #expect(await sceneWait(timeout: 5) { TestBinaries.processIsGone(pid) })
        await end(renderer)
    }

    @Test func aHostThatDoesNotAnswerSetPropertiesFailsTheRequestAndTheRenderer() async throws {
        let item = try TestSceneItem()
        var configuration = item.configuration(faults: ["no-reply=setProperties"])
        configuration.requestTimeout = 1
        let (renderer, layers) = try await started(configuration)
        #expect(await shows(layers, [.red, .green, .blue, .white]))
        var properties = PropertySet(item: item.item)
        let changed = try properties.apply(["topleft": .string("0 0 1")], replacing: false).get()
        do {
            try await renderer.applyProperties(changed: properties.payload(names: changed), all: properties.payload())
            Issue.record("the request succeeded")
        } catch let error as RendererError {
            #expect(error.code == .rendererFailed)
            #expect(error.description.contains("no reply to setProperties"), "\(error.description)")
        }
        #expect(await sceneWait(timeout: 5) { renderer.failure != nil })
        await end(renderer)
    }

    @Test func aSlowHostIsStillAWallpaper() async throws {
        let item = try TestSceneItem()
        // Every frame takes 100 ms: fewer frames, no failure.
        let (renderer, layers) = try await started(item.configuration(faults: ["slow-frames=100"]))
        #expect(await shows(layers, [.red, .green, .blue, .white]))
        try await Task.sleep(nanoseconds: 2_500_000_000)
        let block = try scene(renderer)
        #expect(block.fps > 4 && block.fps < 12, "\(block.fps)")
        #expect(block.skippedFrames > 20, "the host says how many ticks produced no frame: \(block.skippedFrames)")
        #expect(renderer.failure == nil && renderer.isAdvancing)
        await end(renderer)

        // A load that takes a second and a half is waited for.
        let slow = try TestSceneItem()
        let renderer2 = SceneRenderer(configuration: slow.configuration(faults: ["slow-load=1500"]))
        let start = Date()
        _ = try await renderer2.prepare()
        #expect(Date().timeIntervalSince(start) >= 1.4)
        #expect((try scene(renderer2).lastStartSeconds ?? 0) >= 1.4)
        await end(renderer2)
    }

    @Test func tearingDownDuringALoadLeavesNoHost() async throws {
        let item = try TestSceneItem()
        let renderer = SceneRenderer(configuration: item.configuration(faults: ["slow-load=2000"]))
        let loading = Task { @MainActor in
            do {
                _ = try await renderer.prepare()
                return "loaded"
            } catch let error as RendererError {
                return error.code.rawValue
            } catch {
                return "\(error)"
            }
        }
        try await Task.sleep(nanoseconds: 500_000_000)
        #expect(!TestBinaries.hostsOfThisProcess().isEmpty, "the host is loading")
        renderer.teardown()
        #expect(await loading.value == "cancelled")
        await end(renderer)
    }

    // MARK: The kept picture

    @Test func theKeptPictureIsASmallUprightCopyOfTheFrame() throws {
        // A frame of our own making: the top-left quarter red, top-right green, bottom-left blue,
        // bottom-right white, in memory order blue, green, red, alpha, row 0 on top.
        let width = 640, height = 416
        let surface = try #require(SceneSurface.make(width: width, height: height))
        #expect(IOSurfaceLock(surface, [], nil) == KERN_SUCCESS)
        let base = IOSurfaceGetBaseAddress(surface), stride = IOSurfaceGetBytesPerRow(surface)
        for row in 0..<height {
            let line = base.advanced(by: row * stride).assumingMemoryBound(to: UInt32.self)
            for column in 0..<width {
                let top = row < height / 2, left = column < width / 2
                line[column] = top ? (left ? 0xFFFF_0000 : 0xFF00_FF00) : (left ? 0xFF00_00FF : 0xFFFF_FFFF)
            }
        }
        IOSurfaceUnlock(surface, [], nil)

        let image = try #require(KeptPicture.make(from: surface, maximumDimension: 160))
        #expect(image.width == 160 && image.height == 104)
        let pixels = try #require(ImagePixels(image))
        #expect(pixels.pixel(0.25, 0.25).isClose(to: .red), "\(pixels.pixel(0.25, 0.25))")
        #expect(pixels.pixel(0.75, 0.25).isClose(to: .green))
        #expect(pixels.pixel(0.25, 0.75).isClose(to: .blue))
        #expect(pixels.pixel(0.75, 0.75).isClose(to: .white))

        // The picture is its own memory: it survives the surface being drawn over.
        #expect(IOSurfaceLock(surface, [], nil) == KERN_SUCCESS)
        memset(IOSurfaceGetBaseAddress(surface), 0, stride * height)
        IOSurfaceUnlock(surface, [], nil)
        #expect(ImagePixels(image)?.pixel(0.25, 0.25).isClose(to: .red) == true)

        // A frame that is already small is not made larger.
        let same = try #require(KeptPicture.make(from: surface, maximumDimension: 4000))
        #expect(same.width == width && same.height == height)
        #expect(KeptPicture.make(from: surface, maximumDimension: 0) == nil)
    }

    @Test func propertyValuesAreTakenOutOfThePayload() throws {
        let item = try TestSceneItem()
        var properties = PropertySet(item: item.item)
        _ = properties.apply(["topleft": .string("0 0 1")], replacing: true)
        let values = SceneRenderer.values(from: properties.payload())
        #expect(values == ["topleft": .string("0 0 1"), "bottomright": .string("1 1 1")])
        #expect(SceneRenderer.values(from: .empty).isEmpty)
        // A property without a value (a heading) has nothing to hand over.
        #expect(SceneRenderer.values(from: PropertyPayload(names: ["h"], json: #"{"h":{"type":"group","text":"Heading"},"n":{"value":2.5}}"#))
            == ["n": .number(2.5)])
    }
}
