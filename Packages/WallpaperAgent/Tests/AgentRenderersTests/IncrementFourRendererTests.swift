import AppKit
import AVFoundation
import Foundation
import JavaScriptCore
import QuartzCore
import SceneHostKit
import Testing
import WebKit
@testable import AgentCore
@testable import AgentRenderers

/// The scene renderer of increment 4 against `scenehost-test`: the playback options with a host
/// that takes every optional part of the protocol and with one that takes none, a scene that
/// stands still, and the choice of engine (fallback at load, the comparison of a load with
/// defects). No window is made; the layers of the renderer are read directly.
///
/// Part of the one suite of scene renderer tests, so that only one of them runs at a time: they
/// count the host processes of the test process.
extension SceneRendererTests {
    static let displayBounds = CGRect(x: 0, y: 0, width: 320, height: 200)

    private func options(_ changes: OptionChanges = OptionChanges(), fps: Int = 60) -> PlaybackOptions {
        changes.resolved(defaultFPS: fps)
    }

    /// A host of the test engine under a name of its own, with these arguments.
    private func setup(_ item: TestSceneItem, _ engine: String = "test", _ arguments: [String] = [],
                       executable: URL = TestBinaries.testHost) -> SceneSetup {
        let base = item.setup()
        return SceneSetup(engine: engine, hostExecutable: executable, hostArguments: arguments, assets: base.assets,
                          cacheDirectory: base.cacheDirectory, storageDirectory: base.storageDirectory, itemKey: "item", idleSeconds: 60)
    }

    private func configuration(_ item: TestSceneItem, plan: ScenePlan, options: OptionChanges = OptionChanges(),
                               muted: Bool = true) -> SceneRenderer.Configuration {
        var configuration = SceneRenderer.Configuration(item: item.item.folder ?? item.scratch.url, plan: plan,
                                                        target: RenderTarget(pointWidth: 320, pointHeight: 200, scale: 1, frameRate: 60))
        configuration.properties = PropertySet(item: item.item).payload()
        configuration.hostStandardError = URL(fileURLWithPath: "/dev/null")
        configuration.options = self.options(options)
        configuration.muted = muted
        return configuration
    }

    private func configuration(_ item: TestSceneItem, arguments: [String], options: OptionChanges = OptionChanges(),
                               muted: Bool = true) -> SceneRenderer.Configuration {
        configuration(item, plan: ScenePlan(setup: setup(item, "test", arguments)), options: options, muted: muted)
    }

    /// Prepares the renderer, gives its layer the size of a 320x200 display and lets it play.
    private func startedOnDisplay(_ configuration: SceneRenderer.Configuration) async throws -> (SceneRenderer, SceneLayers) {
        let renderer = SceneRenderer(configuration: configuration)
        let layers = try SceneLayers(renderer)
        layers.container.frame = Self.displayBounds
        layers.container.layoutIfNeeded()
        _ = try await renderer.prepare()
        renderer.resume()
        return (renderer, layers)
    }

    /// The frame of the layer that shows the live frames, after a layout.
    private func pictureFrame(_ layers: SceneLayers) -> CGRect {
        layers.container.layoutIfNeeded()
        return layers.surfaceLayer?.frame ?? .null
    }

    private func close(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) < 0.6 && abs(a.minY - b.minY) < 0.6 && abs(a.width - b.width) < 0.6 && abs(a.height - b.height) < 0.6
    }

    private func mirrored(_ layers: SceneLayers) -> Bool { layers.container.sublayerTransform.m11 == -1 }

    /// How fast the scene clock runs against the wall clock. The position of a renderer is the
    /// clock of the last frame that was delivered, and frames are delivered on the main thread,
    /// which other tests keep busy: a measurement that falls outside what is expected is taken
    /// again, twice.
    private func clockRate(_ renderer: SceneRenderer, expecting range: ClosedRange<Double>) async throws -> Double {
        var ratio = 0.0
        for _ in 0..<3 {
            let before = renderer.position, began = Date()
            try await Task.sleep(nanoseconds: 1_500_000_000)
            ratio = (renderer.position - before) / Date().timeIntervalSince(began)
            if range.contains(ratio) { break }
        }
        return ratio
    }

    private func background(_ layers: SceneLayers) -> [Double] {
        (layers.container.backgroundColor?.components ?? []).prefix(3).map { (Double($0) * 100).rounded() / 100 }
    }

    // MARK: A host that takes nothing: the agent's layers do the work

    /// The scene is 200x100, twice as wide as high, on a display of 320x200.
    @Test func scalingIsDoneByTheLayersForAHostThatTakesNothing() async throws {
        let item = try TestSceneItem()
        let (renderer, layers) = try await startedOnDisplay(configuration(item, arguments: ["--takes", "none", "--scene-size", "200x100"],
                                                                 options: OptionChanges(scaling: .fit, background: "0 0 1")))
        // fit: the host draws the whole scene at its own shape (320x160), the layer puts it into
        // the middle of the display, and the bars above and below are the container's colour.
        let fit = try #require(layers.liveSize)
        #expect(fit.width == 320 && fit.height == 160, "frames of the scene's shape: \(fit)")
        #expect(close(pictureFrame(layers), CGRect(x: 0, y: 20, width: 320, height: 160)), "\(pictureFrame(layers))")
        #expect(background(layers) == [0, 0, 1])
        #expect(await sceneWait { quarters(layers) == [.red, .green, .blue, .white] }, "the whole pattern: \(String(describing: quarters(layers)))")
        var status = try scene(renderer)
        #expect(status.scalingBy == "layer" && status.sceneWidth == 200 && status.sceneHeight == 100)
        #expect(status.width == 320 && status.height == 160 && status.hostTakes == [])
        #expect(renderer.optionSupport == OptionSupport(volume: .none, rate: .none, scaling: .reload, background: .live, flip: .live, fps: .reload)
            .with(colour: .live, filter: .none, parallax: .none, position: .live))
        #expect(layers.pictureLayer?.frame == layers.surfaceLayer?.frame, "the kept picture is placed like the frames")

        // stretch: the same frames, placed over the whole display. Nothing is loaded again.
        var outcome = try await renderer.setOptions(options(OptionChanges(scaling: .stretch, background: "0 0 1")), changed: ["scaling"])
        #expect(outcome.notes.isEmpty && !outcome.needsRebuild)
        #expect(close(pictureFrame(layers), Self.displayBounds))
        #expect(layers.liveSize?.height == 160)

        // center: the scene's own pixels, 200x100 in the middle. The host loads at that size,
        // and the layers follow when the first frame of it is in.
        outcome = try await renderer.setOptions(options(OptionChanges(scaling: .center, background: "0 1 0")), changed: ["scaling", "background"])
        #expect(outcome.notes.count == 1 && outcome.notes[0].contains("loaded again inside its host") && outcome.notes[0].contains("200x100"),
                "\(outcome.notes)")
        #expect(await sceneWait { layers.liveSize?.width == 200 && close(pictureFrame(layers), CGRect(x: 60, y: 50, width: 200, height: 100)) },
                "\(String(describing: layers.liveSize)) in \(pictureFrame(layers))")
        #expect(background(layers) == [0, 1, 0], "the colour of the bars changes at once")
        #expect(renderer.status.notes.contains { $0.contains("loaded again inside its host") })

        // fill: the host covers the display again.
        _ = try await renderer.setOptions(options(OptionChanges(scaling: .fill)), changed: ["scaling", "background"])
        #expect(await sceneWait { layers.liveSize?.width == 320 && layers.liveSize?.height == 200 && close(pictureFrame(layers), Self.displayBounds) })
        status = try scene(renderer)
        #expect(status.hostStarts == 1, "one host process all along: \(status.hostStarts)")
        #expect(renderer.failure == nil)
        await end(renderer)
    }

    @Test func flipIsAMirrorOfTheLayersAndThePointerFollowsIt() async throws {
        let item = try TestSceneItem()
        let (renderer, layers) = try await startedOnDisplay(configuration(item, arguments: ["--takes", "none"]))
        #expect(!mirrored(layers))
        let outcome = try await renderer.setOptions(options(OptionChanges(flip: true)), changed: ["flip"])
        #expect(outcome.notes.isEmpty)
        #expect(mirrored(layers), "the container mirrors its sublayers")
        // The host's own picture is not mirrored: the layer shows it mirrored.
        #expect(await sceneWait { quarters(layers) == [.red, .green, .blue, .white] })
        // A cursor a quarter in from the left of the display is three quarters in from the left
        // of the unmirrored picture.
        renderer.pointerMoved(to: CGPoint(x: 80, y: 50))
        #expect(await sceneWait { layers.livePixel(0.75, 0.25) == .cyan }, "\(String(describing: layers.livePixel(0.75, 0.25)))")
        #expect(await sceneWait { layers.livePixel(0.25, 0.25) == .red })
        #expect(try scene(renderer).pointerEvents == 1)

        _ = try await renderer.setOptions(options(), changed: ["flip"])
        #expect(!mirrored(layers))
        await end(renderer)
    }

    /// With bars, a cursor over a bar is not over the scene.
    @Test func thePointerIsAPlaceInThePictureNotInTheDisplay() async throws {
        let item = try TestSceneItem()
        let (renderer, layers) = try await startedOnDisplay(configuration(item, arguments: ["--takes", "none", "--scene-size", "200x100"],
                                                                 options: OptionChanges(scaling: .fit)))
        #expect(close(pictureFrame(layers), CGRect(x: 0, y: 20, width: 320, height: 160)))
        renderer.pointerMoved(to: CGPoint(x: 160, y: 5))
        try await Task.sleep(nanoseconds: 200_000_000)
        #expect(try scene(renderer).pointerEvents == 0, "over the bar above the picture")
        // The middle of the lower half of the picture: y = 20 + 120 of 160.
        renderer.pointerMoved(to: CGPoint(x: 160, y: 140))
        #expect(await sceneWait { layers.livePixel(0.5, 0.75) == .cyan }, "\(String(describing: layers.livePixel(0.5, 0.75)))")
        await end(renderer)
    }

    /// Volume and rate need the host; a host without them is told nothing and says "none".
    @Test func aHostThatTakesNothingHasNoVolumeAndNoRateAndAFrameRateOnlyByALoad() async throws {
        let item = try TestSceneItem()
        let (renderer, layers) = try await startedOnDisplay(configuration(item, arguments: ["--takes", "none"],
                                                                 options: OptionChanges(volume: 0.25, rate: 3), muted: false))
        #expect(renderer.optionSupport.volume == .none && renderer.optionSupport.rate == .none)
        #expect(await sceneWait { layers.livePixel(0.5, 0.5) == .yellow }, "full loudness: the host has no volume")
        let ratio = try await clockRate(renderer, expecting: 0.8...1.25)
        #expect(ratio > 0.8 && ratio < 1.25, "the clock runs at its own rate: \(ratio)")
        #expect(try scene(renderer).rate == 1)
        // The values are taken (they are saved with the wallpaper) and change nothing.
        let outcome = try await renderer.setOptions(options(OptionChanges(volume: 0.5, rate: 2)), changed: ["volume", "rate"])
        #expect(outcome.notes.isEmpty)
        #expect(layers.livePixel(0.5, 0.5) == .yellow || layers.livePixel(0.5, 0.5) == .black)

        // A new frame rate: this host takes it only with a load (a resize), and the note says so.
        let slower = try await renderer.setOptions(options(OptionChanges(fps: 10)), changed: ["fps"])
        #expect(slower.notes.count == 1 && slower.notes[0].contains("takes a new frame rate only with a load"), "\(slower.notes)")
        #expect(await sceneWait(timeout: 8) { (renderer.status.scene?.fps ?? 99) < 14 && (renderer.status.scene?.fps ?? 0) > 6 },
                "\(String(describing: renderer.status.scene?.fps))")
        #expect(try scene(renderer).frameRate == 10 && scene(renderer).hostStarts == 1)
        await end(renderer)
    }

    // MARK: A host that takes everything

    @Test func aHostThatTakesEverythingPlacesMirrorsAndTurnsDownItself() async throws {
        let item = try TestSceneItem()
        let (renderer, layers) = try await startedOnDisplay(configuration(
            item, arguments: ["--scene-size", "200x100"],
            options: OptionChanges(volume: 0.5, scaling: .fit, background: "0 0 1", flip: true), muted: false))
        #expect(renderer.optionSupport == OptionSupport(volume: .live, rate: .live, scaling: .live, background: .live, flip: .live, fps: .live)
            .with(colour: .live, filter: .live, parallax: .live, audio: .live))
        let status = try scene(renderer)
        #expect(status.scalingBy == "host" && status.hostTakes == HostTake.all)
        // The host draws the display's size: bars and mirror are in its own picture, and the
        // layers do neither.
        #expect(layers.liveSize?.width == 320 && layers.liveSize?.height == 200)
        #expect(close(pictureFrame(layers), Self.displayBounds) && !mirrored(layers))
        #expect(layers.livePixel(0.5, 0.03) == .blue && layers.livePixel(0.5, 0.97) == .blue, "the bars are in the frame")
        // Mirrored by the host: green on the left of the upper half, red on the right.
        #expect(await sceneWait { layers.livePixel(0.2, 0.3) == .green && layers.livePixel(0.8, 0.3) == .red },
                "\(String(describing: layers.livePixel(0.2, 0.3)))")
        // The sound square is as bright as the volume.
        #expect(await sceneWait { layers.livePixel(0.5, 0.5) == RGB(128, 128, 0) }, "\(String(describing: layers.livePixel(0.5, 0.5)))")

        var outcome = try await renderer.setOptions(
            options(OptionChanges(volume: 0.25, scaling: .stretch, background: "0 0 1", flip: false)), changed: ["volume", "scaling", "flip"])
        #expect(outcome.notes.isEmpty, "nothing is loaded again: \(outcome.notes)")
        #expect(await sceneWait { layers.livePixel(0.5, 0.5) == RGB(64, 64, 0) }, "\(String(describing: layers.livePixel(0.5, 0.5)))")
        #expect(await sceneWait { layers.livePixel(0.2, 0.03) == .red && layers.livePixel(0.8, 0.97) == .white }, "stretched over the bars, unmirrored")
        #expect(layers.liveSize?.width == 320 && layers.liveSize?.height == 200)

        // The rate of the scene clock.
        outcome = try await renderer.setOptions(options(OptionChanges(volume: 0.25, rate: 4, scaling: .stretch, background: "0 0 1")), changed: ["rate"])
        let ratio = try await clockRate(renderer, expecting: 3.2...4.8)
        #expect(ratio > 3.2 && ratio < 4.8, "the scene clock runs four times as fast: \(ratio)")
        #expect(try scene(renderer).rate == 4)

        // A new frame rate while the scene runs: no load, the same host, the same frames.
        outcome = try await renderer.setOptions(
            options(OptionChanges(volume: 0.25, rate: 4, scaling: .stretch, background: "0 0 1", fps: 10)), changed: ["fps"])
        #expect(outcome.notes.isEmpty, "\(outcome.notes)")
        #expect(await sceneWait(timeout: 8) { (renderer.status.scene?.fps ?? 99) < 14 && (renderer.status.scene?.fps ?? 0) > 6 },
                "\(String(describing: renderer.status.scene?.fps))")
        #expect(try scene(renderer).frameRate == 10 && scene(renderer).hostStarts == 1)
        #expect(renderer.status.notes.allSatisfy { !$0.contains("loaded again") }, "\(renderer.status.notes)")
        await end(renderer)
    }

    /// An engine with limits of its own (the second engine plays at 0.1 to 2 times).
    @Test func aRateTheEngineCannotPlayIsRefusedAndALoadPlaysTheNearest() async throws {
        let item = try TestSceneItem()
        let (renderer, _) = try await startedOnDisplay(configuration(item, arguments: ["--rate-range", "0.5-2"], options: OptionChanges(rate: 3)))
        #expect(try scene(renderer).rate == 2 && scene(renderer).minimumRate == 0.5 && scene(renderer).maximumRate == 2)
        #expect(renderer.status.notes.contains { $0.contains("plays at 0.5 to 2 times the normal rate") && $0.contains("plays at 2, not at 3") },
                "\(renderer.status.notes)")
        let ratio = try await clockRate(renderer, expecting: 1.6...2.4)
        #expect(ratio > 1.6 && ratio < 2.4, "\(ratio)")

        do {
            _ = try await renderer.setOptions(options(OptionChanges(rate: 4)), changed: ["rate"])
            Issue.record("a rate the engine cannot play was accepted")
        } catch let error as RendererError {
            #expect(error.code == .invalidProperty)
            #expect(error.description == "the scene engine test plays at 0.5 to 2 times the normal rate, not at 4")
        }
        #expect(try scene(renderer).rate == 2, "nothing changed")
        _ = try await renderer.setOptions(options(OptionChanges(rate: 1.5)), changed: ["rate"])
        #expect(try scene(renderer).rate == 1.5)
        await end(renderer)
    }

    /// The options of a wallpaper whose host was ended while it was held are in the next start.
    @Test func optionsChangedWhileTheHostIsEndedAreInTheNextStart() async throws {
        let item = try TestSceneItem()
        var configuration = configuration(item, arguments: ["--scene-size", "200x100"], muted: false)
        configuration.plan.candidates[0].idleSeconds = 0.6
        let (renderer, layers) = try await startedOnDisplay(configuration)
        renderer.pause(keepPicture: false)
        #expect(await sceneWait(timeout: 6) { renderer.status.scene?.host == "ended" })
        _ = try await renderer.setOptions(options(OptionChanges(volume: 0.5, flip: true)), changed: ["volume", "flip"])
        #expect(renderer.optionSupport.volume == .live, "what the last host took is remembered")
        renderer.resume()
        #expect(await sceneWait(timeout: 8) { layers.livePixel(0.5, 0.5) == RGB(128, 128, 0) }, "\(String(describing: layers.livePixel(0.5, 0.5)))")
        #expect(await sceneWait { layers.livePixel(0.2, 0.2) == .green }, "mirrored by the new host")
        #expect(try scene(renderer).hostStarts == 2)
        await end(renderer)
    }

    // MARK: A scene that stands still

    /// An engine that draws on demand publishes no frame while nothing changes. That is not a
    /// stall: the host counts the ticks, and the renderer takes a growing count as alive.
    @Test func aSceneThatStandsStillStaysHealthy() async throws {
        let item = try TestSceneItem()
        var still = item.configuration(faults: ["still-after-frames=3"], frameRate: 30)
        still.stallTimeout = 1.5
        let (renderer, layers) = try await startedOnDisplay(still)
        try await Task.sleep(nanoseconds: 4_500_000_000)
        await renderer.checkHealth()
        #expect(renderer.failure == nil, "\(renderer.failure ?? "")")
        #expect(renderer.status.health == "ok" && renderer.isAdvancing)
        let status = try scene(renderer)
        // (Three were published; one may have been dropped in favour of a newer one on its way here.)
        #expect(status.frames >= 1 && status.frames <= 3 && status.fps == 0,
                "no frame since the picture stopped changing: \(status.frames) frames, \(status.fps) fps")
        #expect(status.still == true && (status.unchangedTicks ?? 0) > 60, "\(String(describing: status.unchangedTicks))")
        #expect(layers.surface != nil, "the last frame stays in the layer")
        // A pause and a resume, after which a host of this kind sends no frame either.
        renderer.pause(keepPicture: true)
        try await Task.sleep(nanoseconds: 300_000_000)
        renderer.resume()
        try await Task.sleep(nanoseconds: 3_000_000_000)
        await renderer.checkHealth()
        #expect(renderer.failure == nil, "\(renderer.failure ?? "")")
        await end(renderer)

        // The contrast: a host whose frames fail counts nothing as unchanged, and is a failure.
        var failing = item.configuration(faults: ["frames-fail-after=3"], frameRate: 30)
        failing.stallTimeout = 1.5
        let (broken, _) = try await startedOnDisplay(failing)
        #expect(await sceneWait(timeout: 8) { broken.failure != nil }, "a host that shows nothing and says nothing is a failure")
        #expect(broken.failure?.contains("has shown no frame") == true, "\(broken.failure ?? "")")
        await end(broken)
    }

    // MARK: Which engine

    private func prepared(_ configuration: SceneRenderer.Configuration) async throws -> (SceneRenderer, SceneLayers) {
        try await startedOnDisplay(configuration)
    }

    @Test func theNextEngineShowsTheSceneWhenTheFirstCannot() async throws {
        let item = try TestSceneItem()
        let log = LogLines()
        for (arguments, code, text) in [(["--fault", "load-error"], "scene-load-failed", "the test host was told to fail the load"),
                                        (["--fault", "crash-on-load"], "renderer-failed", "crashed with signal 9"),
                                        (["--fault", "frames-fail-from-load=1"], "scene-load-failed", "no frame arrived")] {
            var configuration = configuration(item, plan: ScenePlan(request: "auto", candidates: [setup(item, "first", arguments), setup(item, "second")]))
            configuration.firstFrameTimeout = 1.5
            configuration.log = { log.append($0) }
            let (renderer, layers) = try await prepared(configuration)
            let status = try scene(renderer)
            #expect(status.engine == "second" && status.requested == "auto")
            #expect(status.tried?.count == 1 && status.tried?.first?.engine == "first" && status.tried?.first?.code == code, "\(String(describing: status.tried))")
            #expect(status.tried?.first?.error.contains(text) == true, "\(String(describing: status.tried))")
            let choice = try #require(status.choice)
            #expect(choice.hasPrefix("the scene is shown by the engine second: first could not show it (") && choice.contains(text), "\(choice)")
            #expect(renderer.status.notes.contains(choice), "a fallback is a note too: \(renderer.status.notes)")
            #expect(await sceneWait { quarters(layers) == [.red, .green, .blue, .white] })
            #expect(TestBinaries.hostsOfThisProcess().count == 1, "the host of the engine that failed is gone")
            #expect(log.all.contains { $0.contains("the scene engine first cannot show this scene") && $0.contains("trying second") }, "\(log.all)")
            await end(renderer)
        }
        // A host that never answers its load (the client ends it at the load limit), and one
        // that passes its memory limit while it loads (the client kills it).
        var hangs = configuration(item, plan: ScenePlan(request: "auto", candidates: [setup(item, "first", ["--fault", "hang-on-load"]),
                                                                                      setup(item, "second")]))
        hangs.loadTimeout = 1.5
        var hung = try await prepared(hangs)
        var tried = try #require(try scene(hung.0).tried?.first)
        #expect(try scene(hung.0).engine == "second" && tried.engine == "first" && tried.code == "renderer-failed", "\(tried)")
        #expect(await sceneWait { TestBinaries.hostsOfThisProcess().count == 1 }, "the host that hung is gone")
        await end(hung.0)
        var greedy = setup(item, "first", ["--fault", "grow-on-load=400"])
        greedy.memoryLimitBytes = 120 * 1_048_576
        hung = try await prepared(configuration(item, plan: ScenePlan(request: "auto", candidates: [greedy, setup(item, "second")])))
        tried = try #require(try scene(hung.0).tried?.first)
        #expect(try scene(hung.0).engine == "second" && tried.engine == "first" && tried.code == "renderer-failed", "\(tried)")
        #expect(tried.error.contains("memory") || tried.error.contains("MB"), "the reason is the memory limit: \(tried.error)")
        #expect(await sceneWait { TestBinaries.hostsOfThisProcess().count == 1 }, "the host that was killed is gone")
        await end(hung.0)
        // A host that cannot even be started.
        let missing = setup(item, "first", [], executable: item.scratch.url.appendingPathComponent("no-such-host"))
        let (renderer, _) = try await prepared(configuration(item, plan: ScenePlan(request: "auto", candidates: [missing, setup(item, "second")])))
        #expect(try scene(renderer).engine == "second" && scene(renderer).tried?.first?.code == "scene-host-missing")
        await end(renderer)
    }

    @Test func whenEveryEngineFailsTheErrorHasTheCodeOfTheFirstAndTheTextsOfAll() async throws {
        let item = try TestSceneItem()
        let plan = ScenePlan(request: "auto", candidates: [setup(item, "first", ["--fault", "load-error"]),
                                                           setup(item, "second", ["--fault", "crash-on-load"])])
        let renderer = SceneRenderer(configuration: configuration(item, plan: plan))
        do {
            _ = try await renderer.prepare()
            Issue.record("a scene no engine could load was shown")
        } catch let error as RendererError {
            #expect(error.code == .sceneLoadFailed, "the code of the first failure: \(error.code)")
            #expect(error.description.hasPrefix("no scene engine could show the scene (first: the scene did not load: "), "\(error.description)")
            #expect(error.description.contains("; second: the scene host is gone: crashed with signal 9"), "\(error.description)")
        }
        await end(renderer)
        // One engine alone: its own text, as before this increment.
        let alone = SceneRenderer(configuration: configuration(item, plan: ScenePlan(setup: setup(item, "only", ["--fault", "load-error"]))))
        do {
            _ = try await alone.prepare()
            Issue.record("should have failed")
        } catch let error as RendererError {
            #expect(error.description == "the scene did not load: the test host was told to fail the load")
        }
        await end(alone)
    }

    /// A load with defects is a weak success: under `auto` the next engine is loaded too, the
    /// load with fewer defects is kept, and the other host is gone before a frame is shown.
    @Test func aLoadWithDefectsIsComparedWithTheNextEngineOnce() async throws {
        let item = try TestSceneItem()
        struct Case {
            var first: [String], second: [String], kept: String, other: String, code: String, text: String
        }
        let cases = [
            Case(first: ["--issues", "2"], second: [], kept: "second", other: "first", code: "scene-incomplete",
                 text: "loaded the scene with 2 issues and 0 unresolved files"),
            Case(first: ["--issues", "1"], second: ["--issues", "1"], kept: "first", other: "second", code: "scene-incomplete",
                 text: "no fewer than first"),
            Case(first: ["--unresolved", "2"], second: ["--unresolved", "1"], kept: "second", other: "first", code: "scene-incomplete",
                 text: "second loaded it with 0 issues and 1 unresolved file and shows it"),
            Case(first: ["--issues", "1"], second: ["--unresolved", "5"], kept: "second", other: "first", code: "scene-incomplete",
                 text: "issues first"),
            Case(first: ["--issues", "1"], second: ["--fault", "load-error"], kept: "first", other: "second", code: "scene-load-failed",
                 text: "the test host was told to fail the load"),
        ]
        for entry in cases {
            let outcomes = LockedBox<[SceneEngineOutcome]>([])
            var configuration = configuration(item, plan: ScenePlan(request: "auto", candidates: [
                setup(item, "first", entry.first), setup(item, "second", entry.second)], sceneModified: 42))
            configuration.onOutcome = { outcome in outcomes.update { $0.append(outcome) } }
            let (renderer, layers) = try await prepared(configuration)
            let status = try scene(renderer)
            #expect(status.engine == entry.kept, "\(entry.first) against \(entry.second): \(status.engine)")
            #expect(status.tried?.map(\.engine) == [entry.other] && status.tried?.first?.code == entry.code, "\(String(describing: status.tried))")
            if entry.text != "issues first" {
                #expect(status.tried?.first?.error.contains(entry.text) == true, "\(String(describing: status.tried?.first?.error))")
            }
            #expect(status.hostStarts == 2, "both were loaded")
            #expect(await sceneWait { TestBinaries.hostsOfThisProcess().count == 1 }, "two hosts never stay alive: \(TestBinaries.hostsOfThisProcess())")
            #expect(status.hostPid == TestBinaries.hostsOfThisProcess().first)
            #expect(await sceneWait { quarters(layers) == [.red, .green, .blue, .white] }, "the kept engine plays")
            // What is to be remembered: the engine that was kept and what the other one reported.
            let remembered = try #require(outcomes.value.first)
            #expect(outcomes.value.count == 1 && remembered.engine == entry.kept && remembered.sceneModified == 42)
            #expect(remembered.others.map(\.engine) == [entry.other])
            #expect(renderer.status.notes.contains { $0.hasPrefix("the scene is shown by the engine \(entry.kept)") }, "\(renderer.status.notes)")
            await end(renderer)
        }
    }

    @Test func nothingIsComparedForANamedEngineARememberedSceneOrACleanLoad() async throws {
        let item = try TestSceneItem()
        let outcomes = LockedBox<[SceneEngineOutcome]>([])
        // A clean load of the first engine.
        var clean = configuration(item, plan: ScenePlan(request: "auto", candidates: [setup(item, "first"), setup(item, "second")]))
        clean.onOutcome = { outcome in outcomes.update { $0.append(outcome) } }
        var (renderer, _) = try await prepared(clean)
        #expect(try scene(renderer).engine == "first" && scene(renderer).hostStarts == 1 && scene(renderer).tried == [])
        #expect(try scene(renderer).choice == nil && renderer.status.notes.isEmpty)
        await end(renderer)

        // An engine that was named: only that engine, also with defects.
        var named = configuration(item, plan: ScenePlan(request: "first", candidates: [setup(item, "first", ["--issues", "3"])]))
        named.onOutcome = { outcome in outcomes.update { $0.append(outcome) } }
        (renderer, _) = try await prepared(named)
        #expect(try scene(renderer).engine == "first" && scene(renderer).hostStarts == 1 && scene(renderer).issues.count == 3)
        #expect(try scene(renderer).requested == "first")
        await end(renderer)

        // A remembered comparison: its engine goes first (the plan is built that way), nothing
        // is loaded twice, and the status still says what the other engine reported.
        let attempt = SceneEngineAttempt(engine: "first", code: "scene-incomplete", error: "loaded the scene with 2 issues and 0 unresolved files")
        let remembered = SceneEngineOutcome(engine: "second", others: [attempt], sceneModified: 42, decided: 1_800_000_000)
        var known = configuration(item, plan: ScenePlan(request: "auto", candidates: [setup(item, "second", ["--issues", "1"]), setup(item, "first", ["--issues", "2"])],
                                                        remembered: remembered, sceneModified: 42))
        known.onOutcome = { outcome in outcomes.update { $0.append(outcome) } }
        (renderer, _) = try await prepared(known)
        let status = try scene(renderer)
        #expect(status.engine == "second" && status.hostStarts == 1)
        #expect(status.tried?.count == 1 && status.tried?.first?.engine == "first")
        #expect(status.tried?.first?.error.hasPrefix("loaded the scene with 2 issues and 0 unresolved files (compared on 20") == true,
                "\(String(describing: status.tried?.first?.error))")
        await end(renderer)
        #expect(outcomes.value.isEmpty, "nothing was compared, so nothing is to be remembered")
    }

    /// An engine without a host executable is named in `tried`, without a note.
    @Test func anEngineThatIsNotInstalledIsNamed() async throws {
        let item = try TestSceneItem()
        let missing = SceneEngineAttempt(engine: "wm", code: "scene-host-missing", error: "the host of the scene engine \"wm\" was not found")
        let plan = ScenePlan(request: "auto", candidates: [setup(item, "mirage")], unavailable: [missing])
        let (renderer, _) = try await prepared(configuration(item, plan: plan))
        let status = try scene(renderer)
        #expect(status.engine == "mirage" && status.tried == [missing])
        #expect(status.choice == "the scene is shown by the engine mirage: wm is not installed")
        #expect(renderer.status.notes.isEmpty, "not a note: nothing went wrong")
        await end(renderer)
    }
}

/// A value shared between a callback and the test.
final class LockedBox<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value
    init(_ value: Value) { stored = value }
    var value: Value { lock.withLock { stored } }
    func update(_ change: (inout Value) -> Void) { lock.withLock { change(&stored) } }
}

private let ffmpegForOptionTests = RemuxCache.locateFFmpeg(environment: [:])

/// The playback options of a video, on the renderer by itself (a player plays without a window).
@Suite("Video renderer: options", .enabled(if: ffmpegForOptionTests != nil, "needs ffmpeg to generate the test clip"), .serialized)
@MainActor
struct VideoOptionTests {
    /// 160x120, 6 s, with a silent stereo track.
    private func clip(in scratch: Scratch) async throws -> PreparedMedia {
        let ffmpeg = try #require(ffmpegForOptionTests)
        let file = scratch.url.appendingPathComponent("clip.mp4")
        let outcome = try await HelperProcess.run(executable: ffmpeg, arguments: [
            "-nostdin", "-hide_banner", "-loglevel", "error", "-y",
            "-f", "lavfi", "-i", "testsrc2=size=160x120:rate=30:duration=6",
            "-f", "lavfi", "-i", "anullsrc=r=48000:cl=stereo", "-shortest",
            "-c:v", "libx264", "-pix_fmt", "yuv420p", "-g", "15", "-c:a", "aac", file.path,
        ], timeout: 120)
        try #require(outcome.status == 0, "ffmpeg could not generate the clip: \(outcome.standardError)")
        let info = try await MediaProbe.probe(url: file).get()
        return PreparedMedia(original: file, playback: file, remuxed: false, info: info)
    }

    private func video(_ renderer: VideoRenderer) throws -> VideoStatus { try #require(renderer.status.video) }

    private func rect(_ status: VideoStatus) -> CGRect {
        CGRect(x: status.pictureX, y: status.pictureY, width: status.pictureWidth, height: status.pictureHeight)
    }

    private func close(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) < 0.6 && abs(a.minY - b.minY) < 0.6 && abs(a.width - b.width) < 0.6 && abs(a.height - b.height) < 0.6
    }

    @Test func scalingBackgroundAndFlipAreInTheLayers() async throws {
        let scratch = try Scratch()
        let target = RenderTarget(pointWidth: 320, pointHeight: 200, scale: 2, frameRate: 30)
        let renderer = VideoRenderer(media: try await clip(in: scratch), muted: true, target: target,
                                     options: OptionChanges(scaling: .fit, background: "0 0 1").resolved(defaultFPS: 30))
        defer { renderer.teardown() }
        guard case .layer(let container) = renderer.presentation else {
            Issue.record("a video renderer presents a layer")
            return
        }
        container.frame = CGRect(x: 0, y: 0, width: 320, height: 200)
        container.layoutIfNeeded()
        _ = try await renderer.prepare()
        let player = try #require(container.sublayers?.first as? AVPlayerLayer)
        #expect(renderer.optionSupport == OptionSupport(volume: .live, rate: .live, scaling: .live, background: .live, flip: .live, fps: .none)
            .with(colour: .live, filter: .none, parallax: .none, position: .live))

        // fit: the 4:3 clip as high as the 320x200 display, bars left and right.
        let fitted = rect(try video(renderer))
        #expect(close(fitted, CGRect(x: 26.67, y: 0, width: 266.67, height: 200)), "\(fitted)")
        #expect(close(player.frame, CGRect(x: 26.67, y: 0, width: 266.67, height: 200)), "\(player.frame)")
        #expect((container.backgroundColor?.components ?? []).prefix(3).map { Double($0) } == [0, 0, 1])
        #expect(player.videoGravity == .resize, "the rectangle has the shape; the video fills it")

        func set(_ changes: OptionChanges, _ names: [String]) async throws {
            let outcome = try await renderer.setOptions(changes.resolved(defaultFPS: 30), changed: names)
            #expect(outcome == OptionOutcome(), "a video takes every option while it plays")
            container.layoutIfNeeded()
        }
        try await set(OptionChanges(scaling: .fill), ["scaling", "background"])
        #expect(close(player.frame, CGRect(x: 0, y: -20, width: 320, height: 240)), "covering, cropped above and below: \(player.frame)")
        try await set(OptionChanges(scaling: .stretch), ["scaling"])
        #expect(close(player.frame, CGRect(x: 0, y: 0, width: 320, height: 200)))
        // center: 160x120 pixels on a display with two pixels per point are 80x60 points.
        try await set(OptionChanges(scaling: .center, background: "1 0 0"), ["scaling", "background"])
        #expect(close(player.frame, CGRect(x: 120, y: 70, width: 80, height: 60)), "\(player.frame)")
        #expect((container.backgroundColor?.components ?? []).prefix(3).map { Double($0) } == [1, 0, 0])
        var flipped = try video(renderer).flipped
        #expect(container.sublayerTransform.m11 == 1 && !flipped)
        try await set(OptionChanges(scaling: .center, background: "1 0 0", flip: true), ["flip"])
        flipped = try video(renderer).flipped
        #expect(container.sublayerTransform.m11 == -1 && flipped)
        // Another display scale (a display mode change) moves the centred picture.
        renderer.targetChanged(RenderTarget(pointWidth: 320, pointHeight: 200, scale: 1, frameRate: 30))
        container.layoutIfNeeded()
        #expect(close(player.frame, CGRect(x: 80, y: 40, width: 160, height: 120)), "\(player.frame)")
    }

    @Test func rateAndVolumeAreThePlayers() async throws {
        let scratch = try Scratch()
        let renderer = VideoRenderer(media: try await clip(in: scratch), muted: false,
                                     options: OptionChanges(volume: 0.3, rate: 2).resolved(defaultFPS: 30))
        defer { renderer.teardown() }
        _ = try await renderer.prepare()
        #expect(try video(renderer).rate == 0 && video(renderer).playbackRate == 2, "nothing plays before the session says so")
        #expect(abs(try video(renderer).volume - 0.3) < 0.01)
        renderer.resume()
        #expect(await sceneWait(timeout: 10) { renderer.isAdvancing && renderer.position > 0.3 })
        #expect(try video(renderer).rate == 2, "it starts at the rate of the option")
        var before = renderer.position, began = Date()
        try await Task.sleep(nanoseconds: 1_000_000_000)
        var ratio = (renderer.position - before) / Date().timeIntervalSince(began)
        #expect(ratio > 1.6 && ratio < 2.4, "the video runs twice as fast: \(ratio)")

        // Changed while it plays: at once, and the position goes on.
        _ = try await renderer.setOptions(OptionChanges(volume: 0.8, rate: 0.5).resolved(defaultFPS: 30), changed: ["volume", "rate"])
        #expect(try video(renderer).rate == 0.5 && abs(video(renderer).volume - 0.8) < 0.01)
        try await Task.sleep(nanoseconds: 300_000_000)
        before = renderer.position
        began = Date()
        try await Task.sleep(nanoseconds: 1_000_000_000)
        ratio = (renderer.position - before) / Date().timeIntervalSince(began)
        #expect(ratio > 0.35 && ratio < 0.65, "half as fast: \(ratio)")

        // A pause and a resume keep the rate.
        renderer.pause(keepPicture: true)
        #expect(await sceneWait { !renderer.isAdvancing })
        #expect(try video(renderer).rate == 0)
        renderer.resume()
        #expect(await sceneWait { renderer.isAdvancing })
        #expect(try video(renderer).rate == 0.5)
        // Changed while it is held: not started by the change, and in force when it plays.
        renderer.pause(keepPicture: true)
        _ = try await renderer.setOptions(OptionChanges(rate: 4).resolved(defaultFPS: 30), changed: ["volume", "rate"])
        let held = try video(renderer)
        #expect(!renderer.isAdvancing && held.rate == 0 && held.playbackRate == 4)
        renderer.resume()
        #expect(await sceneWait { renderer.isAdvancing })
        #expect(try video(renderer).rate == 4)
        // The sound switch builds another player item; the rate and the volume stay.
        #expect(try await renderer.setMuted(true) == .live)
        #expect(await sceneWait { renderer.isAdvancing })
        #expect(try video(renderer).rate == 4 && video(renderer).volume == 1)
        #expect(renderer.failure == nil)
    }
}

/// The playback options of a web page: a real page in a web view that is never put on screen
/// (so animation frames do not run there; what the injected script does with them is tested on
/// its own below).
@Suite("Web renderer: options", .serialized, .showsWindows)
@MainActor
struct WebOptionTests {
    private func renderer(in scratch: Scratch, page: String, options: OptionChanges = OptionChanges(), muted: Bool = true) throws -> WebRenderer {
        try scratch.write("item/project.json", #"{"type":"web","file":"index.html","title":"Options"}"#)
        try scratch.write("item/index.html", page)
        let item = try ItemResolver.resolve(path: scratch.url.appendingPathComponent("item").path).get()
        let folder = try #require(item.folder)
        let identity = WebItemIdentity.derive(folder: folder, libraryItems: nil, runtimeDirectory: scratch.url)
        var configuration = WebRenderer.Configuration(folder: folder, entry: item.payload, identity: identity,
                                                      rulesDirectory: scratch.url.appendingPathComponent("rules", isDirectory: true))
        configuration.storage = .ephemeral
        configuration.size = CGSize(width: 800, height: 600)
        configuration.muted = muted
        configuration.options = options.resolved(defaultFPS: 30)
        return WebRenderer(configuration: configuration)
    }

    private func read(_ renderer: WebRenderer, _ expression: String) async -> Any? {
        guard let text = await renderer.evaluateForTesting("JSON.stringify(\(expression))"),
              let value = try? JSONSerialization.jsonObject(with: Data(text.utf8), options: [.fragmentsAllowed]) else { return nil }
        return value is NSNull ? nil : value
    }

    private func wait(timeout: TimeInterval = 15, _ condition: () async -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if await condition() { return true }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        return await condition()
    }

    static let page = """
    <!doctype html><html><head><meta charset="utf-8"></head><body>
    <audio id="a"></audio><video id="v"></video>
    <script>
      var general = [];
      window.wallpaperPropertyListener = { applyGeneralProperties: function (p) { general.push(p.fps); }, applyUserProperties: function () {} };
      document.getElementById('a').volume = 0.8;
      var late = new Audio();
    </script></body></html>
    """

    @Test func volumeTurnsThePagesOwnSoundSourcesDown() async throws {
        let scratch = try Scratch()
        let renderer = try renderer(in: scratch, page: Self.page, options: OptionChanges(volume: 0.5), muted: false)
        defer { renderer.teardown() }
        _ = try await renderer.prepare()
        #expect(renderer.optionSupport == OptionSupport(volume: .live, rate: .none, scaling: .none, background: .none, flip: .live, fps: .live)
            .with(colour: .live, filter: .none, parallax: .none, audio: .live))
        // The page set 0.8 on its element; with the factor of the load the element plays at 0.4,
        // and the page still reads back the value it set.
        #expect(await read(renderer, "document.getElementById('a').volume") as? Double == 0.8)
        let state = try #require(await read(renderer, "JSON.parse(window.__driftglassPlayback.state())") as? [String: Any])
        #expect(state["volume"] as? Double == 0.5 && state["elementVolume"] as? Bool == true)
        #expect((state["levels"] as? [Double])?.contains { abs($0 - 0.4) < 0.001 } == true, "\(state)")

        // An element the page makes and starts later takes the factor when it is told to play.
        _ = await renderer.evaluateForTesting("late.volume = 0.5; try { late.play().catch(function () {}); } catch (e) {}; 'ok'")
        _ = try await renderer.setOptions(OptionChanges(volume: 0.25).resolved(defaultFPS: 30), changed: ["volume"])
        let after = try #require(await read(renderer, "JSON.parse(window.__driftglassPlayback.state())") as? [String: Any])
        let levels = try #require(after["levels"] as? [Double])
        #expect(after["volume"] as? Double == 0.25)
        #expect(levels.contains { abs($0 - 0.2) < 0.001 } && levels.contains { abs($0 - 0.125) < 0.001 }, "0.8 and 0.5 times a quarter: \(levels)")
        #expect(await read(renderer, "[document.getElementById('a').volume, late.volume]") as? [Double] == [0.8, 0.5], "the page's own values")
        // A value the engine itself refuses is still refused by the engine's own setter.
        #expect(await renderer.evaluateForTesting("(function () { try { late.volume = 3; return 'taken'; } catch (e) { return e.name; } })()") == "IndexSizeError")

        // Web Audio: what is connected to a destination goes through a gain with the factor.
        let audio = await renderer.evaluateForTesting("""
        (function () {
          try {
            var context = new AudioContext();
            var source = context.createOscillator();
            var result = source.connect(context.destination);
            return JSON.stringify({ returned: result === context.destination, outputs: source.numberOfOutputs });
          } catch (error) { return 'error ' + String(error); }
        })()
        """)
        #expect(audio?.contains("\"returned\":true") == true, "\(audio ?? "nil")")
        let withAudio = try #require(await read(renderer, "JSON.parse(window.__driftglassPlayback.state())") as? [String: Any])
        #expect(withAudio["contexts"] as? Int == 1, "\(withAudio)")
        await renderer.refreshStatus(limit: 1.5)
        let web = try #require(renderer.status.web)
        #expect(web.volume == 0.25 && (web.mediaElements ?? 0) >= 2 && web.audioContexts == 1)
    }

    @Test func theFrameRateLimitIsToldToThePageAndHeldByTheScript() async throws {
        let scratch = try Scratch()
        let renderer = try renderer(in: scratch, page: Self.page, options: OptionChanges(fps: 24))
        defer { renderer.teardown() }
        _ = try await renderer.prepare()
        #expect(await wait { (await self.read(renderer, "general.length") as? Int ?? 0) >= 1 })
        #expect(await read(renderer, "general") as? [Int] == [24], "applyGeneralProperties carries the limit of the option")
        // The page's requestAnimationFrame is the wrapper, not the engine's own function.
        #expect(await renderer.evaluateForTesting("String(window.requestAnimationFrame).indexOf('[native code]') < 0 ? 'wrapped' : 'native'") == "wrapped")
        var state = try #require(await read(renderer, "JSON.parse(window.__driftglassPlayback.state())") as? [String: Any])
        #expect(state["frameLimit"] as? Int == 24 && state["throttled"] as? Bool == true)

        _ = try await renderer.setOptions(OptionChanges(fps: 60).resolved(defaultFPS: 30), changed: ["fps"])
        state = try #require(await read(renderer, "JSON.parse(window.__driftglassPlayback.state())") as? [String: Any])
        #expect(state["frameLimit"] as? Int == 60)
        #expect(await read(renderer, "general") as? [Int] == [24, 60], "the page is told again")
        await renderer.refreshStatus(limit: 1.5)
        #expect(renderer.status.web?.frameLimit == 60 && renderer.status.web?.announcedFrameRate == 60)
    }

    @Test func flipMirrorsTheViewAndThePointer() async throws {
        let scratch = try Scratch()
        let page = """
        <!doctype html><html><body style="margin:0"><script>
          var moves = [];
          window.addEventListener('mousemove', function (event) { moves.push(event.clientX); });
        </script></body></html>
        """
        let renderer = try renderer(in: scratch, page: page)
        defer { renderer.teardown() }
        guard case .view(let container) = renderer.presentation else {
            Issue.record("a web renderer presents a view")
            return
        }
        _ = try await renderer.prepare()
        renderer.resume()
        #expect(container.layer?.sublayerTransform.m11 == 1)
        _ = try await renderer.setOptions(OptionChanges(flip: true).resolved(defaultFPS: 30), changed: ["flip"])
        let transform = try #require(container.layer?.sublayerTransform)
        #expect(transform.m11 == -1, "the web view is shown mirrored")
        // The axis is the middle of the view wherever AppKit put the layer's anchor: a point at
        // the left edge lands on the right edge.
        let anchor = container.layer?.anchorPoint.x ?? 0
        let left = -anchor * container.bounds.width
        #expect(abs((transform.m11 * left + transform.m41) - (left + container.bounds.width)) < 0.01, "\(transform.m41) for anchor \(anchor)")
        #expect(renderer.status.web?.flipped == true)
        // The cursor 100 points from the left of the display is 100 points from the right of the page.
        renderer.pointerMoved(to: CGPoint(x: 100, y: 50))
        let moved = await wait(timeout: 5) { (await self.read(renderer, "moves") as? [Double])?.last == container.bounds.width - 100 }
        let moves = await read(renderer, "moves")
        #expect(moved, "\(String(describing: moves))")
        _ = try await renderer.setOptions(OptionChanges().resolved(defaultFPS: 30), changed: ["flip"])
        #expect(container.layer?.sublayerTransform.m11 == 1)
    }
}

/// The script that holds a page to a frame rate and a volume, run in a plain JavaScript context
/// with a display that ticks 60 times a second and stand-ins for the media and audio interfaces.
/// A web view that is not on screen gets no animation frames, so this is where the pacing can be
/// counted.
@Suite struct WebPlaybackScriptTests {
    /// A context with `window`, a fake `requestAnimationFrame` whose callbacks the test runs with
    /// `tick(time)`, and the playback script.
    private func context(volume: Double = 1, limit: Int, harness: String = "") throws -> JSContext {
        let context = try #require(JSContext())
        context.exceptionHandler = { _, exception in Issue.record("script exception: \(exception?.toString() ?? "?")") }
        context.evaluateScript("""
        var window = this;
        var nativeQueue = [];
        window.requestAnimationFrame = function (callback) { nativeQueue.push(callback); return nativeQueue.length; };
        window.cancelAnimationFrame = function () {};
        window.performance = { now: function () { return window.__now || 0; } };
        var timers = [];
        function setTimeout(callback) { timers.push(callback); }
        function tick(time) { window.__now = time; var run = nativeQueue; nativeQueue = []; run.forEach(function (callback) { callback(time); }); }
        \(harness)
        """)
        context.evaluateScript(WebScripts.playback(volume: volume, frameLimit: limit))
        return context
    }

    /// Runs a page that asks for a frame in every frame for `seconds` of a 60 Hz display and
    /// returns how often its callback ran.
    private func framesRun(limit: Int, seconds: Double = 2) throws -> Int {
        let context = try context(limit: limit)
        context.evaluateScript("var ran = 0; function frame() { ran += 1; window.requestAnimationFrame(frame); } window.requestAnimationFrame(frame);")
        let ticks = Int(seconds * 60)
        for index in 1...ticks { context.evaluateScript("tick(\(Double(index) * 1000 / 60))") }
        return Int(context.evaluateScript("ran").toInt32())
    }

    @Test func animationFramesAreHeldToTheLimit() throws {
        #expect(try framesRun(limit: 60) == 120, "a limit at the display's rate changes nothing")
        #expect(try framesRun(limit: 120) == 120, "a limit above it neither")
        let thirty = try framesRun(limit: 30)
        #expect(thirty >= 59 && thirty <= 61, "every other tick: \(thirty)")
        let twentyFour = try framesRun(limit: 24)
        #expect(twentyFour >= 47 && twentyFour <= 49, "24 a second on average, two and three ticks apart: \(twentyFour)")
        let ten = try framesRun(limit: 10)
        #expect(ten >= 19 && ten <= 21, "\(ten)")
    }

    @Test func theLimitChangesWhileThePageRunsAndCancelStillWorks() throws {
        let context = try context(limit: 60)
        context.evaluateScript("var ran = 0, cancelled = 0; function frame() { ran += 1; window.requestAnimationFrame(frame); } window.requestAnimationFrame(frame);")
        for index in 1...60 { context.evaluateScript("tick(\(Double(index) * 1000 / 60))") }
        #expect(context.evaluateScript("ran").toInt32() == 60)
        #expect(context.evaluateScript("window.__driftglassPlayback.setFrameLimit(20)").toInt32() == 20)
        for index in 61...180 { context.evaluateScript("tick(\(Double(index) * 1000 / 60))") }
        let slow = context.evaluateScript("ran").toInt32() - 60
        #expect(slow >= 39 && slow <= 41, "20 a second for two seconds: \(slow)")
        // What the script counted over the last second.
        let state = try #require(context.evaluateScript("window.__driftglassPlayback.state()").toString())
        #expect(state.contains("\"frameLimit\":20") && (state.contains("\"frames\":20") || state.contains("\"frames\":21") || state.contains("\"frames\":19")), "\(state)")
        // A callback that was cancelled does not run; one that was not does.
        context.evaluateScript("var id = window.requestAnimationFrame(function () { cancelled += 1; }); window.cancelAnimationFrame(id);")
        for index in 181...200 { context.evaluateScript("tick(\(Double(index) * 1000 / 60))") }
        #expect(context.evaluateScript("cancelled").toInt32() == 0)
        // A callback that throws does not stop the others of the same frame.
        context.evaluateScript("var after = 0; window.__driftglassPlayback.setFrameLimit(60);")
        context.exceptionHandler = { _, _ in }
        context.evaluateScript("window.requestAnimationFrame(function () { throw new Error('page bug'); }); window.requestAnimationFrame(function () { after += 1; });")
        context.evaluateScript("try { tick(5000); } catch (error) {}")
        #expect(context.evaluateScript("after").toInt32() == 1)
    }

    static let mediaHarness = """
    function HTMLMediaElement() { this._volume = 1; this.played = 0; }
    Object.defineProperty(HTMLMediaElement.prototype, 'volume', { configurable: true, enumerable: true,
      get: function () { return this._volume; },
      set: function (value) { if (!(value >= 0 && value <= 1)) { throw new Error('IndexSizeError'); } this._volume = value; } });
    HTMLMediaElement.prototype.play = function () { this.played += 1; return 'playing'; };
    window.HTMLMediaElement = HTMLMediaElement;
    function AudioNode() { this.connections = []; }
    AudioNode.prototype.connect = function (target) { this.connections.push(target); return target; };
    AudioNode.prototype.disconnect = function (target) { this.connections = this.connections.filter(function (c) { return c !== target; }); };
    function AudioDestinationNode(context) { AudioNode.call(this); this.context = context; }
    AudioDestinationNode.prototype = Object.create(AudioNode.prototype);
    function GainNode() { AudioNode.call(this); this.gain = { value: 1 }; }
    GainNode.prototype = Object.create(AudioNode.prototype);
    function AudioContext() { this.destination = new AudioDestinationNode(this); this.gains = []; }
    AudioContext.prototype.createGain = function () { var gain = new GainNode(); this.gains.push(gain); return gain; };
    AudioContext.prototype.createMediaElementSource = function (element) { var node = new AudioNode(); node.element = element; return node; };
    window.AudioNode = AudioNode; window.AudioDestinationNode = AudioDestinationNode; window.AudioContext = AudioContext;
    """

    @Test func theVolumeOfMediaElementsIsThePagesValueTimesTheFactor() throws {
        let context = try context(volume: 0.5, limit: 30, harness: Self.mediaHarness)
        context.evaluateScript("var a = new HTMLMediaElement(); a.volume = 0.8; var b = new HTMLMediaElement();")
        #expect(context.evaluateScript("a._volume").toDouble() == 0.4, "what plays: the page's 0.8 times a half")
        #expect(context.evaluateScript("a.volume").toDouble() == 0.8, "what the page reads back")
        #expect(context.evaluateScript("b._volume").toDouble() == 1, "an element the page never touched, before it plays")
        #expect(context.evaluateScript("b.play()").toString() == "playing")
        #expect(context.evaluateScript("b._volume").toDouble() == 0.5 && context.evaluateScript("b.volume").toDouble() == 1)
        #expect(context.evaluateScript("window.__driftglassPlayback.setVolume(0.25)").toDouble() == 0.25)
        #expect(abs(context.evaluateScript("a._volume").toDouble() - 0.2) < 1e-9 && context.evaluateScript("b._volume").toDouble() == 0.25)
        context.evaluateScript("a.volume = 1;")
        #expect(context.evaluateScript("a._volume").toDouble() == 0.25)
        // Out of range: the engine's own error, and nothing changes.
        #expect(context.evaluateScript("(function () { try { a.volume = 2; return 'taken'; } catch (e) { return e.message; } })()").toString() == "IndexSizeError")
        #expect(context.evaluateScript("a.volume").toDouble() == 1)
        #expect(context.evaluateScript("window.__driftglassPlayback.setVolume(7)").toDouble() == 1, "the factor never amplifies")
        let state = try #require(context.evaluateScript("window.__driftglassPlayback.state()").toString())
        #expect(state.contains("\"elements\":2") && state.contains("\"volume\":1"), "\(state)")
    }

    @Test func webAudioGoesThroughOneGainPerContext() throws {
        let context = try context(volume: 0.5, limit: 30, harness: Self.mediaHarness)
        context.evaluateScript("""
        var audio = new AudioContext();
        var first = new AudioNode(), second = new AudioNode();
        var returned = first.connect(audio.destination);
        second.connect(audio.destination);
        """)
        #expect(context.evaluateScript("returned === audio.destination").toBool(), "connect answers as the page expects")
        #expect(context.evaluateScript("audio.gains.length").toInt32() == 1, "one gain for the context")
        #expect(context.evaluateScript("first.connections[0] === audio.gains[0] && second.connections[0] === audio.gains[0]").toBool())
        #expect(context.evaluateScript("audio.gains[0].connections[0] === audio.destination").toBool(), "the gain is what reaches the destination")
        #expect(context.evaluateScript("audio.gains[0].gain.value").toDouble() == 0.5)
        context.evaluateScript("window.__driftglassPlayback.setVolume(0.1)")
        #expect(context.evaluateScript("audio.gains[0].gain.value").toDouble() == 0.1)
        // Other connections are left alone, and a disconnect from the destination is one from the gain.
        context.evaluateScript("var other = new AudioNode(); first.connect(other); first.disconnect(audio.destination);")
        #expect(context.evaluateScript("first.connections.length === 1 && first.connections[0] === other").toBool())
        // An element that feeds the graph is turned down once, by the gain.
        context.evaluateScript("var element = new HTMLMediaElement(); element.volume = 0.6; audio.createMediaElementSource(element);")
        #expect(context.evaluateScript("element._volume").toDouble() == 0.6, "not turned down a second time")
        let state = try #require(context.evaluateScript("window.__driftglassPlayback.state()").toString())
        #expect(state.contains("\"contexts\":1"), "\(state)")
    }
}
