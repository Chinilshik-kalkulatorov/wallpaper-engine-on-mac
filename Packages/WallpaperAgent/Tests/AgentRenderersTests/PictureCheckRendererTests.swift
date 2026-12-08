import AppKit
import Foundation
import QuartzCore
import SceneHostKit
import Testing
@testable import AgentCore
@testable import AgentRenderers

/// The picture check of increment 5 in the scene renderer, against `scenehost-test` with its
/// `--picture` switch: a scene that draws, one that draws one flat colour, one that fades in,
/// one that stands still; time that does not count; and under `auto` the engine that takes the
/// place of one that drew nothing. No window is made and no desktop is needed: the renderer
/// reads the frame its layer holds.
///
/// The looks are taken at 0.25, 0.5, 0.75 and 1 s here instead of 1, 2, 3 and 4 s, so that the
/// suite stays short; the times of the contract are the default of the renderer and are used by
/// the end-to-end tests through the agent.
///
/// Part of the one suite of scene renderer tests, so that only one of them runs at a time: they
/// count the host processes of the test process.
extension SceneRendererTests {
    static let quickLooks: [Double] = [0.25, 0.5, 0.75, 1]

    private func pictureSetup(_ item: TestSceneItem, _ engine: String, _ arguments: [String] = []) -> SceneSetup {
        let base = item.setup()
        return SceneSetup(engine: engine, hostExecutable: TestBinaries.testHost, hostArguments: arguments, assets: base.assets,
                          cacheDirectory: base.cacheDirectory, storageDirectory: base.storageDirectory, itemKey: "item", idleSeconds: 60)
    }

    private func pictureConfiguration(_ item: TestSceneItem, plan: ScenePlan, looks: [Double] = SceneRendererTests.quickLooks,
                                      again: Double? = nil, rate: Double? = nil,
                                      outcomes: LockedBox<[SceneEngineOutcome]>? = nil, log: LogLines? = nil) -> SceneRenderer.Configuration {
        var configuration = SceneRenderer.Configuration(item: item.item.folder ?? item.scratch.url, plan: plan,
                                                        target: RenderTarget(pointWidth: 320, pointHeight: 200, scale: 1, frameRate: 60))
        configuration.properties = PropertySet(item: item.item).payload()
        configuration.hostStandardError = URL(fileURLWithPath: "/dev/null")
        configuration.pictureLookTimes = looks
        if let again { configuration.pictureLookAgainEvery = again }
        if let rate { configuration.options = OptionChanges(rate: rate).resolved(defaultFPS: 60) }
        if let outcomes { configuration.onOutcome = { outcome in outcomes.update { $0.append(outcome) } } }
        if let log { configuration.log = { log.append($0) } }
        return configuration
    }

    private func picture(_ renderer: SceneRenderer) -> String? { renderer.status.scene?.picture }

    /// Waits until the picture has been decided and returns the verdict.
    private func decided(_ renderer: SceneRenderer, timeout: TimeInterval = 15) async -> String? {
        _ = await sceneWait(timeout: timeout) { picture(renderer) != "unchecked" }
        return picture(renderer)
    }

    // MARK: One engine

    @Test func aSceneThatDrawsIsOkAfterTheFirstLook() async throws {
        let item = try TestSceneItem()
        let log = LogLines()
        let (renderer, layers) = try await started(pictureConfiguration(item, plan: ScenePlan(setup: pictureSetup(item, "test")), log: log))
        #expect(picture(renderer) == "unchecked", "nothing is known right after the first frame")
        #expect(try scene(renderer).pictureLooks == 0)
        #expect(await decided(renderer) == "ok")
        let status = try scene(renderer)
        #expect(status.pictureLooks == 1 && status.pictureColour == nil, "one look was enough, and the looking ended")
        #expect(renderer.status.notes.isEmpty, "nothing to say about a picture that is fine: \(renderer.status.notes)")
        try await Task.sleep(nanoseconds: 1_300_000_000)
        #expect(try scene(renderer).pictureLooks == 1, "no look after the verdict")
        #expect(log.all.filter { $0.contains("picture check") }.count == 1, "\(log.all)")
        #expect(log.all.contains { $0.contains("look 1 of 4") && $0.contains("of 320x200 read in") && $0.contains("the picture is ok") }, "\(log.all)")
        #expect(await shows(layers, [.red, .green, .blue, .white]), "the scene goes on playing")
        #expect(try scene(renderer).hostStarts == 1)
        await end(renderer)
    }

    @Test func aFlatPictureIsBlankAndANamedEngineIsNotSwitched() async throws {
        let item = try TestSceneItem()
        let outcomes = LockedBox<[SceneEngineOutcome]>([])
        let log = LogLines()
        // The engine is named: a plan with that one engine and its name as the request.
        let plan = ScenePlan(request: "first", candidates: [pictureSetup(item, "first", ["--picture", "flat=10,20,30"])])
        let (renderer, _) = try await started(pictureConfiguration(item, plan: plan, outcomes: outcomes, log: log))
        #expect(picture(renderer) == "unchecked")
        let begun = Date()
        #expect(await decided(renderer) == "blank")
        #expect(Date().timeIntervalSince(begun) > 0.6, "four looks, the last at 1 s of playing")
        let status = try scene(renderer)
        #expect(status.engine == "first" && status.hostStarts == 1 && status.tried == [], "nothing was switched: \(String(describing: status.tried))")
        #expect(status.pictureLooks == 4 && status.pictureColour == "10 20 30")
        let note = try #require(renderer.status.notes.first { $0.contains("draws nothing") })
        #expect(note.contains("the engine first draws nothing") && note.contains("10 20 30 of 255") && note.contains("asked for by name"), "\(note)")
        #expect(renderer.failure == nil && renderer.isAdvancing, "a blank picture is not a failure: the scene plays")
        #expect(log.all.filter { $0.contains("picture check") }.count == 4, "\(log.all)")
        #expect(log.all.contains { $0.contains("look 4 of 4") && $0.contains("every pixel of 320x200 read in") && $0.contains("the picture is blank") },
                "\(log.all)")
        try await Task.sleep(nanoseconds: 600_000_000)
        #expect(outcomes.value.isEmpty, "nothing was compared, so nothing is to be remembered")
        #expect(TestBinaries.hostsOfThisProcess().count == 1)
        await end(renderer)
    }

    /// A scene that fades in is black at the first looks and a picture later: never blank.
    @Test func aSceneThatFadesInIsNotCalledBlank() async throws {
        let item = try TestSceneItem()
        let plan = ScenePlan(setup: pictureSetup(item, "test", ["--picture", "flat-for=1.1"]))
        let (renderer, layers) = try await started(pictureConfiguration(item, plan: plan, looks: [0.4, 0.8, 1.2, 1.6]))
        try await Task.sleep(nanoseconds: 500_000_000)
        #expect(layers.livePixel(0.2, 0.2) == .black, "black while it fades in")
        #expect(picture(renderer) == "unchecked", "one black look decides nothing")
        #expect(await decided(renderer) == "ok", "the later look saw the picture")
        #expect(try scene(renderer).pictureLooks ?? 0 >= 2)
        #expect(await shows(layers, [.red, .green, .blue, .white]))
        await end(renderer)
    }

    /// An engine that draws on demand publishes one frame and then only says "unchanged". The
    /// check does not wait for frames: it looks at the frame the layer has.
    @Test func aSceneThatStandsStillIsLookedAtAllTheSame() async throws {
        let item = try TestSceneItem()
        let flat = ScenePlan(request: "test", candidates: [pictureSetup(item, "test", ["--picture", "flat", "--fault", "still-after-frames=1"])])
        var (renderer, _) = try await started(pictureConfiguration(item, plan: flat))
        #expect(await decided(renderer) == "blank")
        let stood = try scene(renderer)
        #expect(stood.pictureColour == "0 0 0" && stood.frames <= 3, "frames: \(stood.frames)")
        await end(renderer)
        let still = ScenePlan(setup: pictureSetup(item, "test", ["--fault", "still-after-frames=1"]))
        (renderer, _) = try await started(pictureConfiguration(item, plan: still))
        #expect(await decided(renderer) == "ok")
        await end(renderer)
    }

    /// Time during which the wallpaper is paused or unseen does not count.
    @Test func timeHeldDoesNotCount() async throws {
        let item = try TestSceneItem()
        let plan = ScenePlan(request: "test", candidates: [pictureSetup(item, "test", ["--picture", "flat"])])
        let renderer = SceneRenderer(configuration: pictureConfiguration(item, plan: plan))
        _ = try await renderer.prepare()
        // Held from the start, with the picture kept (the owner paused it).
        renderer.pause(keepPicture: true)
        try await Task.sleep(nanoseconds: 2_000_000_000)
        #expect(picture(renderer) == "unchecked", "two seconds held: still nothing decided")
        #expect(try scene(renderer).pictureLooks ?? 9 <= 1, "at most the look that was due before the pause arrived")
        // Played for a moment, held again without a picture (covered), played again.
        renderer.resume()
        try await Task.sleep(nanoseconds: 350_000_000)
        renderer.pause(keepPicture: false)
        let looksAtHold = try scene(renderer).pictureLooks ?? 0
        try await Task.sleep(nanoseconds: 1_500_000_000)
        let afterHold = try scene(renderer).pictureLooks ?? 9
        #expect(picture(renderer) == "unchecked" && afterHold <= looksAtHold + 1, "the hold did not count: \(afterHold) looks")
        renderer.resume()
        #expect(await decided(renderer) == "blank")
        #expect(try scene(renderer).pictureLooks == 4)
        await end(renderer)
    }

    /// A blank picture is looked at again when a property changes (a value may be what the
    /// scene was missing); nothing is switched for that.
    @Test func aBlankPictureIsLookedAtAgainAfterAPropertyChanged() async throws {
        let item = try TestSceneItem()
        let plan = ScenePlan(request: "test", candidates: [pictureSetup(item, "test", ["--picture", "flat"])])
        let (renderer, _) = try await started(pictureConfiguration(item, plan: plan))
        #expect(await decided(renderer) == "blank")
        var properties = PropertySet(item: item.item)
        let changed = try properties.apply(["topleft": .string("0 1 0")], replacing: false).get()
        try await renderer.applyProperties(changed: properties.payload(names: changed), all: properties.payload())
        #expect(picture(renderer) == "unchecked", "it is looked at again")
        #expect(await decided(renderer) == "blank", "and is as blank as before with this host")
        #expect(try scene(renderer).hostStarts == 1 && scene(renderer).engine == "test")
        await end(renderer)
    }

    // MARK: Review of increment 5

    /// A scene whose only drawing is thin or small is a picture: a line one pixel thick, a dot
    /// of three pixels. (A look used to read 384 single points and missed both: the line of
    /// the test host lies on row 66 of 200 and its dot at column 106, between the points.)
    @Test func aThinLineAndASmallDotAreNotCalledBlank() async throws {
        let item = try TestSceneItem()
        for picture in ["line=1", "dot=3", "line=2", "dot=1"] {
            let log = LogLines()
            let plan = ScenePlan(request: "test", candidates: [pictureSetup(item, "test", ["--picture", picture])])
            let (renderer, layers) = try await started(pictureConfiguration(item, plan: plan, log: log))
            #expect(layers.livePixel(0.5, 0.75) == .black, "\(picture): black nearly everywhere")
            #expect(await decided(renderer) == "ok", "\(picture): \(log.all.filter { $0.contains("picture check") })")
            #expect(try scene(renderer).pictureLooks == 1, "\(picture): the first look sees it")
            #expect(!renderer.status.notes.contains { $0.contains("draws nothing") }, "\(picture): \(renderer.status.notes)")
            await end(renderer)
        }
    }

    /// The looks are timed in the scene's own clock. A scene that is black for the first
    /// 0.8 s of its clock and plays at half the rate is black for 1.6 s of the wall clock: the
    /// last look (at 1 s of the scene's time, 2 s of ours) sees the picture. Counted in wall
    /// time the four looks were over after 1 s, with the scene's clock at 0.5 s.
    @Test func theLooksCountTheScenesOwnTimeAtAnotherPlaybackRate() async throws {
        let item = try TestSceneItem()
        let log = LogLines()
        let plan = ScenePlan(request: "test", candidates: [pictureSetup(item, "test", ["--picture", "flat-for=0.8"])])
        let begun = Date()
        let (renderer, layers) = try await started(pictureConfiguration(item, plan: plan, rate: 0.5, log: log))
        #expect(try scene(renderer).rate == 0.5, "the host plays at half the rate")
        try await Task.sleep(nanoseconds: 1_200_000_000)
        #expect(picture(renderer) == "unchecked", "1.2 s of ours are 0.6 s of the scene: not decided, and not blank")
        #expect(try scene(renderer).pictureLooks ?? 9 <= 3)
        #expect(await decided(renderer) == "ok", "\(log.all.filter { $0.contains("picture check") })")
        #expect(Date().timeIntervalSince(begun) > 1.5, "not before the scene's own clock passed 0.8 s")
        #expect(await shows(layers, [.red, .green, .blue, .white]))
        await end(renderer)

        // And at four times the rate the four looks are over within a quarter of the time.
        let flat = ScenePlan(request: "test", candidates: [pictureSetup(item, "test", ["--picture", "flat"])])
        let quick = Date()
        let (fast, _) = try await started(pictureConfiguration(item, plan: flat, looks: [1, 2, 3, 4], rate: 4))
        #expect(await decided(fast) == "blank")
        let took = Date().timeIntervalSince(quick)
        #expect(took < 3 && took > 0.8, "4 s of the scene's time at four times the rate: \(took) s")
        await end(fast)
    }

    /// The rate is changed while the looks are being taken: the time counted so far stays,
    /// and the rest is counted at the new rate.
    @Test func aNewRateInTheMiddleOfTheLooksIsCountedFromThere() async throws {
        let item = try TestSceneItem()
        let plan = ScenePlan(request: "test", candidates: [pictureSetup(item, "test", ["--picture", "flat"])])
        let (renderer, _) = try await started(pictureConfiguration(item, plan: plan, looks: [1, 2, 3, 4], rate: 0.25))
        try await Task.sleep(nanoseconds: 2_000_000_000)
        #expect(picture(renderer) == "unchecked", "2 s at a quarter of the rate: 0.5 s of the scene")
        #expect(try scene(renderer).pictureLooks == 0)
        _ = try await renderer.setOptions(OptionChanges(rate: 4).resolved(defaultFPS: 60), changed: ["rate"])
        let changed = Date()
        #expect(await decided(renderer) == "blank")
        let took = Date().timeIntervalSince(changed)
        #expect(took < 2.5, "3.5 s of the scene's time were left, at four times the rate: \(took) s")
        await end(renderer)
    }

    /// A blank verdict is taken back: the picture is looked at again while it is blank, and a
    /// scene that begins to draw later is `ok` from then on, with nothing said about it any more.
    @Test func aBlankPictureThatBeginsToDrawIsOk() async throws {
        let item = try TestSceneItem()
        let outcomes = LockedBox<[SceneEngineOutcome]>([])
        let log = LogLines()
        // Flat for 3.5 s: the look that makes the picture blank waits for the host's first
        // `stats` line (about 2 s after its start), which says whether the scene reads sound
        // (increment 6), so the scene must stay flat for longer than that.
        let plan = ScenePlan(request: "test", candidates: [pictureSetup(item, "test", ["--picture", "flat-for=3.5"])])
        let (renderer, layers) = try await started(pictureConfiguration(item, plan: plan, looks: [0.2, 0.4, 0.6, 0.8], again: 0.4,
                                                                         outcomes: outcomes, log: log))
        #expect(await decided(renderer) == "blank", "black for longer than the four looks take")
        #expect(renderer.status.notes.contains { $0.contains("the engine test draws nothing") }, "\(renderer.status.notes)")
        #expect(await sceneWait(timeout: 10) { picture(renderer) == "ok" }, "\(log.all.filter { $0.contains("picture check") })")
        let status = try scene(renderer)
        #expect(status.pictureLooks == 4 && status.pictureColour == nil && status.hostStarts == 1 && status.tried == [])
        #expect(!renderer.status.notes.contains { $0.contains("draws nothing") }, "the note is gone: \(renderer.status.notes)")
        #expect(log.all.contains { $0.contains("the picture was blank and has something in it") }, "\(log.all)")
        #expect(log.all.filter { $0.contains("picture check") }.count == 5, "four looks and the change; later looks that find nothing say nothing")
        #expect(await shows(layers, [.red, .green, .blue, .white]))
        #expect(outcomes.value.isEmpty, "a named engine remembers nothing")
        await end(renderer)
    }

    /// Under `auto`: no engine draws within the four looks, the first one stays and `blank` is
    /// remembered; then the scene begins to draw, and what is remembered is corrected.
    /// The first engine is flat for 4 s of its scene clock, the last quick look is at 1 s: under a
    /// full run with a load average of 12 (the owner at work) a margin of 1.5 s (`flat-for=2.5`)
    /// was not enough, the four looks found it drawing, and nothing was remembered (review fixes
    /// of increment 9).
    @Test func aRememberedBlankIsCorrectedWhenTheSceneDrawsLater() async throws {
        let item = try TestSceneItem()
        let outcomes = LockedBox<[SceneEngineOutcome]>([])
        var plan = ScenePlan(request: "auto", candidates: [pictureSetup(item, "first", ["--picture", "flat-for=4"]),
                                                           pictureSetup(item, "second", ["--picture", "flat"])], sceneModified: 9)
        var (renderer, layers) = try await started(pictureConfiguration(item, plan: plan, again: 0.4, outcomes: outcomes))
        #expect(await sceneWait(timeout: 20) { outcomes.value.count == 1 }, "\(String(describing: renderer.status.scene))")
        #expect(outcomes.value.first?.engine == "first" && outcomes.value.first?.picture == "blank")
        #expect(await sceneWait(timeout: 15) { outcomes.value.count == 2 }, "\(String(describing: renderer.status.scene))")
        let corrected = try #require(outcomes.value.last)
        #expect(corrected.engine == "first" && corrected.picture == "ok" && corrected.sceneModified == 9, "\(corrected)")
        #expect(corrected.others.map(\.engine) == ["second"] && corrected.others.first?.code == "scene-blank")
        var status = try scene(renderer)
        #expect(status.engine == "first" && status.picture == "ok" && status.hostStarts == 3, "\(status)")
        #expect(!renderer.status.notes.contains { $0.contains("the engine first draws nothing") }, "\(renderer.status.notes)")
        #expect(await shows(layers, [.red, .green, .blue, .white]))
        try await Task.sleep(nanoseconds: 600_000_000)
        #expect(outcomes.value.count == 2, "said once")
        await end(renderer)

        // A start that finds `blank` remembered and a scene that draws at once: corrected at
        // the first look, with one host.
        let blank = SceneEngineAttempt(engine: "second", code: ErrorCode.sceneBlank.rawValue, error: "loaded the scene and drew nothing")
        plan = ScenePlan(request: "auto", candidates: [pictureSetup(item, "first"), pictureSetup(item, "second", ["--picture", "flat"])],
                         remembered: SceneEngineOutcome(engine: "first", others: [blank], sceneModified: 9, decided: 1_800_000_000, picture: "blank"),
                         sceneModified: 9)
        let again = LockedBox<[SceneEngineOutcome]>([])
        (renderer, layers) = try await started(pictureConfiguration(item, plan: plan, outcomes: again))
        #expect(await decided(renderer) == "ok")
        #expect(again.value.count == 1 && again.value.first?.engine == "first" && again.value.first?.picture == "ok", "\(again.value)")
        #expect(again.value.first?.others.map(\.code) == ["scene-blank"])
        status = try scene(renderer)
        #expect(status.hostStarts == 1 && status.tried?.first?.code == "scene-blank")
        await end(renderer)
    }

    /// The other way round: `ok` is remembered for an engine, and that engine now draws
    /// nothing. The engine that drew nothing before is not started again; what is remembered
    /// becomes `blank`.
    @Test func aRememberedOkThatTheEngineContradictsBecomesBlank() async throws {
        let item = try TestSceneItem()
        let blank = SceneEngineAttempt(engine: "first", code: ErrorCode.sceneBlank.rawValue, error: "loaded the scene and drew nothing")
        let plan = ScenePlan(request: "auto", candidates: [pictureSetup(item, "second", ["--picture", "flat=5,5,5"]), pictureSetup(item, "first")],
                             remembered: SceneEngineOutcome(engine: "second", others: [blank], sceneModified: 4, decided: 1_800_000_000, picture: "ok"),
                             sceneModified: 4)
        let outcomes = LockedBox<[SceneEngineOutcome]>([])
        let (renderer, _) = try await started(pictureConfiguration(item, plan: plan, outcomes: outcomes))
        #expect(await decided(renderer) == "blank")
        #expect(await sceneWait(timeout: 10) { outcomes.value.count == 1 }, "\(outcomes.value)")
        #expect(outcomes.value.first?.engine == "second" && outcomes.value.first?.picture == "blank")
        #expect(outcomes.value.first?.others.map(\.engine) == ["first"])
        #expect(try scene(renderer).engine == "second" && scene(renderer).hostStarts == 1, "nothing was started for it")
        await end(renderer)
    }

    /// A load of the scene inside its host (here: the sound, which this host changes only with
    /// a load) before the picture was decided: the looks start over with the first frame of
    /// that load, and the time of the load does not count.
    @Test func aLoadInsideTheHostStartsTheLooksOver() async throws {
        let item = try TestSceneItem()
        let log = LogLines()
        let setup = pictureSetup(item, "test", ["--picture", "flat", "--fault", "no-set-muted"])
        let (renderer, _) = try await started(pictureConfiguration(item, plan: ScenePlan(request: "test", candidates: [setup]),
                                                                   looks: [0.5, 1, 1.5, 2], log: log))
        #expect(await sceneWait(timeout: 10) { (try? scene(renderer).pictureLooks) == 2 }, "two looks in")
        guard case .reloaded = try await renderer.setMuted(false) else { Issue.record("expected a load inside the host"); return }
        #expect(picture(renderer) == "unchecked", "the looks start over")
        #expect(try scene(renderer).pictureLooks == 0, "the looks start over")
        let begun = Date()
        #expect(await decided(renderer) == "blank")
        #expect(Date().timeIntervalSince(begun) > 1.7, "four looks over 2 s of the new load: \(Date().timeIntervalSince(begun)) s")
        #expect(log.all.filter { $0.contains("picture check") && $0.contains("look 1 of 4") }.count == 2, "\(log.all)")
        await end(renderer)
    }

    // MARK: Under auto

    /// Under `auto` a blank picture is treated like a weak load: the next engine is started,
    /// takes the place of the one that drew nothing, and is looked at in turn.
    @Test func underAutoTheNextEngineTakesThePlaceOfOneThatDrawsNothing() async throws {
        let item = try TestSceneItem()
        let outcomes = LockedBox<[SceneEngineOutcome]>([])
        let log = LogLines()
        let plan = ScenePlan(request: "auto", candidates: [pictureSetup(item, "first", ["--picture", "flat"]), pictureSetup(item, "second")],
                             sceneModified: 42)
        let (renderer, layers) = try await started(pictureConfiguration(item, plan: plan, outcomes: outcomes, log: log))
        #expect(try scene(renderer).engine == "first" && picture(renderer) == "unchecked", "the load itself was fine")
        #expect(await sceneWait(timeout: 15) { (try? scene(renderer).engine) == "second" && picture(renderer) == "ok" },
                "\(String(describing: renderer.status.scene))")
        let status = try scene(renderer)
        #expect(status.requested == "auto" && status.hostStarts == 2)
        let tried = try #require(status.tried?.first)
        #expect(status.tried?.count == 1 && tried.engine == "first" && tried.code == "scene-blank", "\(String(describing: status.tried))")
        #expect(tried.error.contains("drew nothing") && tried.error.contains("0 0 0 of 255"), "\(tried.error)")
        let choice = try #require(status.choice)
        #expect(choice.hasPrefix("the scene is shown by the engine second: first loaded the scene and drew nothing"), "\(choice)")
        #expect(renderer.status.notes.contains(choice), "the switch is a note: \(renderer.status.notes)")
        #expect(!renderer.status.notes.contains { $0.contains("the engine second draws nothing") })
        #expect(await shows(layers, [.red, .green, .blue, .white]), "the second engine's frames are in the layer")
        #expect(await sceneWait { TestBinaries.hostsOfThisProcess().count == 1 }, "the host that drew nothing is gone: \(TestBinaries.hostsOfThisProcess())")
        #expect(status.hostPid == TestBinaries.hostsOfThisProcess().first)
        // Remembered: the engine that draws, and what the other one did.
        let remembered = try #require(outcomes.value.last)
        #expect(outcomes.value.count == 1 && remembered.engine == "second" && remembered.picture == "ok" && remembered.sceneModified == 42)
        #expect(remembered.others.map(\.engine) == ["first"] && remembered.others.first?.code == "scene-blank")
        #expect(log.all.contains { $0.contains("its picture is blank; trying second") }, "\(log.all)")
        #expect(renderer.failure == nil && renderer.isAdvancing)
        await end(renderer)

        // The next start with that outcome: the plan begins with the engine that draws, and
        // nothing is tried again.
        let known = ScenePlan(request: "auto", candidates: [pictureSetup(item, "second"), pictureSetup(item, "first", ["--picture", "flat"])],
                              remembered: remembered, sceneModified: 42)
        let again = LockedBox<[SceneEngineOutcome]>([])
        let (second, _) = try await started(pictureConfiguration(item, plan: known, outcomes: again))
        #expect(await decided(second) == "ok")
        let later = try scene(second)
        #expect(later.engine == "second" && later.hostStarts == 1)
        #expect(later.tried?.first?.code == "scene-blank" && later.tried?.first?.error.contains("(compared on 20") == true,
                "\(String(describing: later.tried))")
        #expect(again.value.isEmpty)
        await end(second)
    }

    /// When every engine is blank, the one with the better load report stays and the picture
    /// stays blank.
    @Test func whenEveryEngineIsBlankTheOneWithTheBetterLoadReportStays() async throws {
        let item = try TestSceneItem()
        // A tie of two clean loads: the first engine of the order stays.
        var outcomes = LockedBox<[SceneEngineOutcome]>([])
        var plan = ScenePlan(request: "auto", candidates: [pictureSetup(item, "first", ["--picture", "flat"]),
                                                           pictureSetup(item, "second", ["--picture", "flat=40,40,40"])], sceneModified: 7)
        var (renderer, layers) = try await started(pictureConfiguration(item, plan: plan, outcomes: outcomes))
        #expect(await sceneWait(timeout: 20) { outcomes.value.count == 1 }, "\(String(describing: renderer.status.scene))")
        var status = try scene(renderer)
        #expect(status.engine == "first" && status.picture == "blank" && status.pictureColour == "0 0 0", "\(status)")
        #expect(status.hostStarts == 3, "first, second, and first again: \(status.hostStarts)")
        #expect(status.tried?.map(\.engine) == ["second"] && status.tried?.first?.code == "scene-blank")
        #expect(status.tried?.first?.error.contains("40 40 40 of 255") == true)
        #expect(renderer.status.notes.contains { $0.contains("the engine first draws nothing") && $0.contains("no other engine draws it either") },
                "\(renderer.status.notes)")
        #expect(await sceneWait { layers.livePixel(0.5, 0.5) == .black }, "the first engine's frames are in the layer again")
        #expect(await sceneWait { TestBinaries.hostsOfThisProcess().count == 1 }, "\(TestBinaries.hostsOfThisProcess())")
        var remembered = try #require(outcomes.value.first)
        #expect(remembered.engine == "first" && remembered.picture == "blank" && remembered.others.map(\.code) == ["scene-blank"])
        #expect(renderer.failure == nil && renderer.isAdvancing)
        await end(renderer)

        // With that remembered, the next start loads one host and switches nothing.
        let again = LockedBox<[SceneEngineOutcome]>([])
        plan.remembered = remembered
        (renderer, _) = try await started(pictureConfiguration(item, plan: plan, outcomes: again))
        #expect(await decided(renderer) == "blank")
        try await Task.sleep(nanoseconds: 500_000_000)
        #expect(try scene(renderer).engine == "first" && scene(renderer).hostStarts == 1 && again.value.isEmpty)
        #expect(try scene(renderer).tried?.first?.code == "scene-blank")
        await end(renderer)

        // The second engine has the better load report: it stays, although it comes second.
        // (The loads are compared first, as before: second has fewer defects and shows the
        // scene; then its picture is blank, the first one is looked at, and is blank too.)
        outcomes = LockedBox<[SceneEngineOutcome]>([])
        plan = ScenePlan(request: "auto", candidates: [pictureSetup(item, "first", ["--picture", "flat", "--issues", "2"]),
                                                       pictureSetup(item, "second", ["--picture", "flat"])], sceneModified: 7)
        (renderer, layers) = try await started(pictureConfiguration(item, plan: plan, outcomes: outcomes))
        #expect(try scene(renderer).engine == "second", "the load with fewer defects")
        #expect(await sceneWait(timeout: 20) { outcomes.value.last?.picture == "blank" }, "\(outcomes.value)")
        status = try scene(renderer)
        #expect(status.engine == "second" && status.picture == "blank", "\(status)")
        #expect(status.hostStarts == 4, "first and second for the loads, first for its picture, second again: \(status.hostStarts)")
        #expect(status.tried?.map(\.engine) == ["first"] && status.tried?.first?.code == "scene-blank", "\(String(describing: status.tried))")
        remembered = try #require(outcomes.value.last)
        #expect(remembered.engine == "second" && remembered.others.map(\.engine) == ["first"])
        #expect(await sceneWait { TestBinaries.hostsOfThisProcess().count == 1 })
        await end(renderer)
    }

    /// The other engine cannot load the scene at all: the engine that drew nothing stays, and
    /// that is remembered too, so the failing engine is not started at every `set`.
    @Test func anEngineThatCannotLoadTheSceneDoesNotReplaceABlankOne() async throws {
        let item = try TestSceneItem()
        let outcomes = LockedBox<[SceneEngineOutcome]>([])
        let plan = ScenePlan(request: "auto", candidates: [pictureSetup(item, "first", ["--picture", "flat"]),
                                                           pictureSetup(item, "second", ["--fault", "load-error"])], sceneModified: 3)
        let (renderer, _) = try await started(pictureConfiguration(item, plan: plan, outcomes: outcomes))
        #expect(await sceneWait(timeout: 20) { outcomes.value.count == 1 }, "\(String(describing: renderer.status.scene))")
        let status = try scene(renderer)
        #expect(status.engine == "first" && status.picture == "blank" && status.hostStarts == 2, "\(status)")
        #expect(status.tried?.map(\.engine) == ["second"] && status.tried?.first?.code == "scene-load-failed", "\(String(describing: status.tried))")
        #expect(status.choice?.contains("second could not show it (the scene did not load: the test host was told to fail the load)") == true,
                "\(status.choice ?? "")")
        #expect(renderer.status.notes.contains { $0.contains("the engine first draws nothing") }, "\(renderer.status.notes)")
        #expect(!renderer.status.notes.contains { $0.contains("no other engine draws it either") }, "the other one did not load it at all")
        let remembered = try #require(outcomes.value.first)
        #expect(remembered.engine == "first" && remembered.picture == "blank" && remembered.others.first?.code == "scene-load-failed")
        #expect(renderer.failure == nil && renderer.isAdvancing, "the first engine was never stopped")
        #expect(await sceneWait { TestBinaries.hostsOfThisProcess().count == 1 })
        await end(renderer)
    }

    /// An earlier comparison of load reports knows nothing about pictures: a blank picture
    /// still leads to the other engine once, also when that engine loaded with more defects.
    @Test func aRememberedLoadComparisonDoesNotStopTheLookAtTheOtherEngine() async throws {
        let item = try TestSceneItem()
        let outcomes = LockedBox<[SceneEngineOutcome]>([])
        let weaker = SceneEngineAttempt(engine: "second", code: "scene-incomplete", error: "loaded the scene with 1 issue and 0 unresolved files")
        let earlier = SceneEngineOutcome(engine: "first", others: [weaker], sceneModified: 5, decided: 1_800_000_000)
        var plan = ScenePlan(request: "auto", candidates: [pictureSetup(item, "first", ["--picture", "flat"]),
                                                           pictureSetup(item, "second", ["--issues", "1"])],
                             remembered: earlier, sceneModified: 5)
        var (renderer, layers) = try await started(pictureConfiguration(item, plan: plan, outcomes: outcomes))
        #expect(try scene(renderer).hostStarts == 1, "the loads are not compared again")
        #expect(await sceneWait(timeout: 15) { (try? scene(renderer).engine) == "second" && picture(renderer) == "ok" })
        #expect(await shows(layers, [.red, .green, .blue, .white]))
        let remembered = try #require(outcomes.value.last)
        #expect(remembered.engine == "second" && remembered.picture == "ok" && remembered.others.map(\.code) == ["scene-blank"])
        #expect(try scene(renderer).issues.count == 1, "the engine that draws is the one with the issue")
        await end(renderer)

        // An engine the earlier comparison saw fail its load is not started for the picture.
        let failed = SceneEngineAttempt(engine: "second", code: "scene-load-failed", error: "the scene did not load")
        plan.remembered = SceneEngineOutcome(engine: "first", others: [failed], sceneModified: 5, decided: 1_800_000_000)
        (renderer, layers) = try await started(pictureConfiguration(item, plan: plan))
        #expect(await decided(renderer) == "blank")
        try await Task.sleep(nanoseconds: 700_000_000)
        #expect(try scene(renderer).engine == "first" && scene(renderer).hostStarts == 1)
        await end(renderer)
    }

    /// Another scene is faded in while the next engine is being started for a blank picture:
    /// that start is given up, and no host of this renderer is left next to the new scene's.
    @Test func aFadeGivesUpTheEngineThatWasBeingStartedForABlankPicture() async throws {
        let item = try TestSceneItem()
        let outcomes = LockedBox<[SceneEngineOutcome]>([])
        let plan = ScenePlan(request: "auto", candidates: [pictureSetup(item, "first", ["--picture", "flat"]),
                                                           pictureSetup(item, "second", ["--fault", "slow-load=4000"])])
        let (renderer, _) = try await started(pictureConfiguration(item, plan: plan, outcomes: outcomes))
        #expect(await sceneWait(timeout: 10) { TestBinaries.hostsOfThisProcess().count == 2 }, "the second engine is being started")
        #expect(renderer.status.notes.contains { $0.contains("another engine is being tried") }, "\(renderer.status.notes)")
        let kept = await renderer.releaseForTransition()
        #expect(kept, "a picture of the last frame stays for the fade")
        #expect(TestBinaries.hostsOfThisProcess().isEmpty, "no host of this renderer is left: \(TestBinaries.hostsOfThisProcess())")
        #expect(try scene(renderer).engine == "first" && picture(renderer) == "blank")
        #expect(outcomes.value.isEmpty, "nothing was decided, so nothing is remembered")
        try await Task.sleep(nanoseconds: 500_000_000)
        #expect(TestBinaries.hostsOfThisProcess().isEmpty, "and none comes back by itself")
        await end(renderer)
    }
}
