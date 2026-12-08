import CoreGraphics
import Foundation
import Testing
@testable import AgentCore

/// The parts of the "Increment 4 contract" (docs/02-architecture.md) that need no screen: the
/// requests and their codes, the playback options, the geometry of the scaling modes, the scene
/// engine registry with its order, and what is saved.
@Suite struct IncrementFourRequestTests {
    private func parsed(_ line: String) throws -> ControlRequest {
        try ControlRequest.parse(line: line).get()
    }

    private func refusal(_ line: String) -> RequestError? {
        if case .failure(let error) = ControlRequest.parse(line: line) { return error }
        return nil
    }

    @Test func setTakesAnEngineAndOptions() throws {
        #expect(try parsed(#"{"request":"set","path":"/i"}"#) == .set(path: "/i", display: nil, muted: true), "auto and no option by default")
        #expect(try parsed(#"{"request":"set","path":"/i","engine":"auto"}"#) == .set(path: "/i", display: nil, muted: true))
        #expect(try parsed(#"{"request":"set","path":"/i","engine":"WM","options":{"volume":0.5,"scaling":"fit","flip":true,"fps":60,"rate":2,"background":"1 0.5 0"}}"#)
            == .set(path: "/i", display: nil, muted: true, engine: "wm",
                    options: OptionChanges(volume: 0.5, rate: 2, scaling: .fit, background: "1 0.5 0", flip: true, fps: 60)))
        #expect(try parsed(#"{"request":"set","path":"/i","options":{},"engine":null}"#) == .set(path: "/i", display: nil, muted: true))
        #expect(refusal(#"{"request":"set","path":"/i","engine":3}"#)?.code == .badRequest)
        #expect(refusal(#"{"request":"set","path":"/i","engine":""}"#)?.code == .badRequest)
    }

    @Test func setOptionsChangesTheNamesGiven() throws {
        #expect(try parsed(#"{"request":"set-options","options":{"flip":true},"display":4}"#)
            == .setOptions(options: OptionChanges(flip: true), display: 4))
        #expect(refusal(#"{"request":"set-options"}"#)?.message == "\"set-options\" needs \"options\"")
        #expect(refusal(#"{"request":"set-options","options":{}}"#)?.message == "\"options\" names no option")
        #expect(refusal(#"{"request":"set-options","options":[1]}"#)?.code == .badRequest)
    }

    /// A value out of range answers `invalid-property`, an unknown name `bad-request`.
    @Test func aValueOutOfRangeAndAnUnknownNameHaveTheirCodes() {
        let outOfRange = [
            #"{"volume":1.5}"#, #"{"volume":-0.1}"#, #"{"volume":"loud"}"#, #"{"volume":true}"#,
            #"{"rate":0.05}"#, #"{"rate":4.5}"#,
            #"{"scaling":"cover"}"#, #"{"scaling":1}"#,
            #"{"background":"red"}"#, #"{"background":"0 0 2"}"#, #"{"background":"0 0"}"#, #"{"background":7}"#,
            #"{"flip":1}"#, #"{"flip":"yes"}"#,
            #"{"fps":9}"#, #"{"fps":121}"#, #"{"fps":30.5}"#, #"{"fps":"30"}"#,
        ]
        for options in outOfRange {
            for request in ["set-options", "set"] {
                let error = refusal(#"{"request":"\#(request)","path":"/i","options":\#(options)}"#)
                #expect(error?.code == .invalidProperty, "\(request) \(options): \(String(describing: error))")
                #expect(error?.message.hasPrefix("option \"") == true, "\(error?.message ?? "")")
            }
        }
        // (`brightness` was the unknown name here until increment 6 made it an option.)
        let unknown = refusal(#"{"request":"set-options","options":{"volume":0.5,"sharpness":1}}"#)
        #expect(unknown?.code == .badRequest)
        // (Round 2 of 1.0.0 added `audio`, `position`, `panX`, `panY` and `zoom`.)
        #expect(unknown?.message == "unknown option \"sharpness\" (known: volume, rate, scaling, background, flip, fps, color, brightness, "
                + "contrast, saturation, hue, filter, filterStrength, parallax, audio, position, panX, panY, zoom)")
        // The text names the option, what it takes and what it got.
        #expect(refusal(#"{"request":"set-options","options":{"fps":500}}"#)?.message
            == "option \"fps\" takes a whole number from 10 to 120, not 500")
        #expect(refusal(#"{"request":"set-options","options":{"scaling":"cover"}}"#)?.message
            == "option \"scaling\" takes fill, fit, stretch, center or free, not \"cover\"")
        // The limits themselves are inside.
        #expect(try! ControlRequest.parse(line: #"{"request":"set-options","options":{"volume":0,"rate":0.25,"fps":10}}"#).get()
            == .setOptions(options: OptionChanges(volume: 0, rate: 0.25, fps: 10), display: nil))
        #expect(try! ControlRequest.parse(line: #"{"request":"set-options","options":{"volume":1,"rate":4,"fps":120}}"#).get()
            == .setOptions(options: OptionChanges(volume: 1, rate: 4, fps: 120), display: nil))
    }

    @Test(arguments: [
        ControlRequest.set(path: "/a", display: 3, muted: false, engine: "mirage",
                           options: OptionChanges(volume: 0.25, rate: 1.5, scaling: .center, background: "0 0.5 1", flip: true, fps: 24)),
        .set(path: "/a", display: nil, muted: true, properties: ["n": .number(2)], allowNetwork: true),
        .setOptions(options: OptionChanges(scaling: .stretch), display: nil),
        .setOptions(options: OptionChanges(volume: 0, fps: 120), display: 9),
    ])
    func everyRequestRoundTrips(_ request: ControlRequest) throws {
        #expect(try ControlRequest.parse(line: request.encodedLine()).get() == request)
    }

    @Test func theLineOfAPlainSetIsTheOneAnOlderAgentKnows() {
        let line = ControlRequest.set(path: "/a.mp4", display: nil, muted: true).encodedLine()
        #expect(line == #"{"muted":true,"path":"/a.mp4","request":"set"}"#)
    }

    @Test func theAgentSaysWhatItCanDo() {
        let names = AgentCapability.names(sceneHostAvailable: true)
        #expect(names.contains("scene-engines") && names.contains("options"))
        #expect(AgentCapability.names(sceneHostAvailable: false).contains("scene-engines"), "the list of engines is there without a host")
        #expect(!AgentCapability.names(sceneHostAvailable: false).contains("scene"))
    }
}

@Suite struct PlaybackOptionTests {
    @Test func whatIsNotSetHasItsDefault() {
        let options = OptionChanges().resolved(defaultFPS: 30)
        #expect(options == PlaybackOptions(volume: 1, rate: 1, scaling: "fill", background: "0 0 0", flip: false, fps: 30))
        #expect(OptionChanges().resolved(defaultFPS: 60).fps == 60, "the frame rate follows the rule")
        #expect(OptionChanges(fps: 24).resolved(defaultFPS: 60).fps == 24)
        #expect(OptionChanges().isEmpty && OptionChanges().names.isEmpty)
        #expect(OptionChanges(volume: 0.5, flip: true).names == ["volume", "flip"])
    }

    @Test func aChangeKeepsWhatItDoesNotName() {
        let saved = OptionChanges(volume: 0.5, scaling: .fit, background: "1 0 0")
        let merged = OptionChanges(scaling: .center, fps: 60).merged(over: saved)
        #expect(merged == OptionChanges(volume: 0.5, scaling: .center, background: "1 0 0", fps: 60))
    }

    @Test func aColourIsSavedTheSameHoweverItWasSpelled() throws {
        let changes = try OptionChanges.parse(["background": "1.0  0.50 0e0"]).get()
        #expect(changes.background == "1 0.5 0")
        let options = changes.resolved(defaultFPS: 30)
        #expect(options.backgroundComponents.red == 1 && options.backgroundComponents.green == 0.5 && options.backgroundComponents.blue == 0)
        #expect(options.backgroundColour.components?.prefix(3).map { Double($0) } == [1, 0.5, 0])
    }

    @Test func theOptionsOfAWallpaperEncodeWithEveryName() throws {
        let data = try JSONEncoder().encode(OptionChanges(flip: true).resolved(defaultFPS: 30))
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(Set(object.keys) == Set(PlaybackOptions.names))
        let support = OptionSupport(volume: .live, rate: .none, scaling: .reload, background: .live, flip: .live, fps: .reload)
        let text = String(decoding: try JSONEncoder().encode(support), as: UTF8.self)
        #expect(text.contains(#""scaling":"reload""#) && text.contains(#""rate":"none""#) && text.contains(#""volume":"live""#))
        #expect(support.reach(of: "fps") == .reload && support.reach(of: "nothing") == .none)
    }
}

@Suite struct ScalingGeometryTests {
    let display = CGSize(width: 1470, height: 956)

    @Test func fillCoversAndCropsEvenly() {
        // A 16:9 picture on this 1.54:1 display: as high as the display, wider than it.
        let rect = ScalingGeometry.contentRect(mode: .fill, content: CGSize(width: 1280, height: 720), bounds: display, pixelsPerPoint: 1.74)
        #expect(abs(rect.height - 956) < 0.01 && abs(rect.width - 956 * 1280 / 720) < 0.01)
        #expect(abs(rect.midX - 735) < 0.01 && abs(rect.midY - 478) < 0.01)
        #expect(rect.minX < 0, "what sticks out is cropped by the display")
    }

    @Test func fitShowsAllAndLeavesBars() {
        let rect = ScalingGeometry.contentRect(mode: .fit, content: CGSize(width: 1280, height: 720), bounds: display, pixelsPerPoint: 1.74)
        #expect(abs(rect.width - 1470) < 0.01 && abs(rect.height - 1470 * 720 / 1280) < 0.01)
        #expect(abs(rect.minX) < 0.01 && rect.minY > 60, "bars above and below: \(rect)")
        // A tall picture gets its bars left and right.
        let tall = ScalingGeometry.contentRect(mode: .fit, content: CGSize(width: 500, height: 1000), bounds: display, pixelsPerPoint: 1)
        #expect(abs(tall.height - 956) < 0.01 && abs(tall.width - 478) < 0.01 && tall.minX > 400)
    }

    @Test func stretchFillsExactlyAndCenterKeepsThePixels() {
        #expect(ScalingGeometry.contentRect(mode: .stretch, content: CGSize(width: 10, height: 1000), bounds: display, pixelsPerPoint: 2)
            == CGRect(x: 0, y: 0, width: 1470, height: 956))
        // 640x400 pixels on a display with two pixels per point: 320x200 points in the middle.
        let rect = ScalingGeometry.contentRect(mode: .center, content: CGSize(width: 640, height: 400), bounds: display, pixelsPerPoint: 2)
        #expect(rect == CGRect(x: (1470 - 320) / 2, y: (956 - 200) / 2, width: 320, height: 200))
        // A picture larger than the display is cropped around its middle.
        let large = ScalingGeometry.contentRect(mode: .center, content: CGSize(width: 3840, height: 2160), bounds: display, pixelsPerPoint: 1)
        #expect(large.minX < 0 && large.minY < 0 && large.midX == 735 && large.midY == 478)
        // Nothing to place: the whole display.
        #expect(ScalingGeometry.contentRect(mode: .fit, content: .zero, bounds: display, pixelsPerPoint: 1).size == display)
    }

    @Test func thePointerIsAPlaceInThePicture() {
        let rect = CGRect(x: 100, y: 50, width: 200, height: 100)
        #expect(ScalingGeometry.position(of: CGPoint(x: 150, y: 75), in: rect, flip: false) == CGPoint(x: 0.25, y: 0.25))
        #expect(ScalingGeometry.position(of: CGPoint(x: 150, y: 75), in: rect, flip: true) == CGPoint(x: 0.75, y: 0.25))
        #expect(ScalingGeometry.position(of: CGPoint(x: 50, y: 75), in: rect, flip: false) == nil, "over a bar, not over the picture")
    }

    @Test func aHostIsAskedForFramesOfTheShapeTheModeNeeds() {
        let target = (width: 2559, height: 1664), maximum = (width: 2560, height: 1664)
        let scene = (width: 1280, height: 720)
        func size(_ mode: ScalingMode, scene: (width: Int, height: Int)? = scene, scale: Double = 1) -> [Int] {
            let size = ScalingGeometry.renderSize(mode: mode, scene: scene, target: target, maximum: maximum, sceneScale: scale)
            return [size.width, size.height]
        }
        #expect(size(.fill) == [2559, 1664], "the host covers the display itself")
        #expect(size(.fit) == [2559, 1439], "the scene's shape, as large as fits")
        #expect(size(.stretch) == [2559, 1439])
        #expect(size(.center) == [1280, 720], "the scene's own pixels")
        #expect(size(.fit, scene: nil) == [2559, 1664], "without a scene size every mode is fill")
        // A scene larger than the host accepts is drawn smaller, in its shape.
        #expect(size(.center, scene: (3840, 2160)) == [2560, 1440])
        // The share of the pixels of the rule sceneScale.
        #expect(size(.fill, scale: 0.5) == [1279, 832])
        #expect(size(.fit, scale: 0.5) == [1279, 719])
        // Never below what a host accepts.
        #expect(size(.center, scene: (8, 8)) == [16, 16])
        // A target above the host's limit keeps its shape, as before this increment.
        let large = ScalingGeometry.renderSize(mode: .fill, scene: nil, target: (3840, 2160), maximum: maximum, sceneScale: 1)
        #expect(large.width == 2560 && large.height == 1440)
    }
}

@Suite struct SceneEngineOrderTests {
    @Test func theDefaultOrderIsOneLine() throws {
        #expect(SceneEngines.all.map(\.name) == ["wm", "mirage"])
        #expect(try SceneEngines.order(environment: [:]).get().map(\.name) == ["wm", "mirage"])
        #expect(try SceneEngines.choose(environment: [:]).get().name == "wm")
        #expect(SceneEngineEntry(name: "wm").executableName == "driftglass-scenehost-wm")
        #expect(SceneEngineEntry(name: "wm").environmentVariable == "DRIFTGLASS_SCENEHOST_WM")
    }

    @Test func theOrderCanBeGivenAndOneEngineCanBeNamed() throws {
        func order(_ environment: [String: String]) throws -> [String] { try SceneEngines.order(environment: environment).get().map(\.name) }
        #expect(try order([SceneEngines.orderVariable: "mirage,wm"]) == ["mirage", "wm"])
        #expect(try order([SceneEngines.orderVariable: " mirage , WM ,mirage"]) == ["mirage", "wm"], "spaces, case and repeats do not matter")
        #expect(try order([SceneEngines.orderVariable: "mirage"]) == ["mirage"], "an engine that is not named is not used")
        // One engine, without fallback; it wins over the order.
        #expect(try order([SceneEngines.engineVariable: "mirage", SceneEngines.orderVariable: "wm,mirage"]) == ["mirage"])
        for environment in [[SceneEngines.orderVariable: "wm,unreal"], [SceneEngines.orderVariable: ","], [SceneEngines.engineVariable: "unreal"]] {
            guard case .failure(let failure) = SceneEngines.order(environment: environment) else {
                Issue.record("\(environment) was accepted")
                continue
            }
            #expect(failure.code == .sceneHostMissing && failure.message.contains("registered: wm, mirage"), "\(failure.message)")
            #expect(SceneEngines.orderProblem(environment: environment) != nil)
        }
        #expect(SceneEngines.orderProblem(environment: [:]) == nil)
    }

    @Test func aRequestNamesOneEngineOrLeavesTheChoice() throws {
        #expect(try SceneEngines.entries(for: "auto", environment: [:]).get().map(\.name) == ["wm", "mirage"])
        #expect(try SceneEngines.entries(for: "mirage", environment: [:]).get().map(\.name) == ["mirage"])
        // A name wins over the order of the agent: with a name, only that engine is used.
        #expect(try SceneEngines.entries(for: "wm", environment: [SceneEngines.orderVariable: "mirage"]).get().map(\.name) == ["wm"])
        guard case .failure(let failure) = SceneEngines.entries(for: "unreal", environment: [:]) else {
            Issue.record("an unknown engine was accepted")
            return
        }
        #expect(failure.code == .sceneHostMissing)
        #expect(failure.message == "the scene engine \"unreal\" is not registered (registered: wm, mirage; \"auto\" leaves the choice to the agent)")
    }

    @Test func theStateListsEveryEngineOfTheOrderWithItsHost() throws {
        let scratch = try Scratch()
        let agent = try scratch.write("bin/driftglass-agent", "")
        let host = try scratch.write("bin/driftglass-scenehost-mirage", "#!/bin/sh\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: host.path)
        let hosts = scratch.url.appendingPathComponent("hosts", isDirectory: true)
        var states = SceneEngines.states(environment: [:], agentExecutable: agent, hostsDirectory: hosts)
        #expect(states == [SceneEngineState(name: "wm", available: false), SceneEngineState(name: "mirage", available: true, path: host.path)])
        #expect(SceneEngines.hostAvailable(environment: [:], agentExecutable: agent, hostsDirectory: hosts), "one engine with a host is enough")
        // Encoded: `path` only for an engine that was found.
        let text = String(decoding: try JSONEncoder().encode(states), as: UTF8.self)
        #expect(text.contains(#"{"name":"wm","available":false}"#) || text.contains(#"{"available":false,"name":"wm"}"#), "\(text)")

        states = SceneEngines.states(environment: [SceneEngines.orderVariable: "mirage"], agentExecutable: agent, hostsDirectory: hosts)
        #expect(states.map(\.name) == ["mirage"])
        states = SceneEngines.states(environment: [SceneEngines.engineVariable: "wm"], agentExecutable: agent, hostsDirectory: hosts)
        #expect(states == [SceneEngineState(name: "wm", available: false)])
        #expect(!SceneEngines.hostAvailable(environment: [SceneEngines.engineVariable: "wm"], agentExecutable: agent, hostsDirectory: hosts))
        #expect(SceneEngines.states(environment: [SceneEngines.engineVariable: "unreal"], agentExecutable: agent, hostsDirectory: hosts).isEmpty)
    }

    @Test func theTestHookCanGiveOneEngineItsOwnArguments() {
        let environment = [SceneEngines.testArgumentsVariable: "--pool 4",
                           "DRIFTGLASS_TEST_SCENEHOST_ARGS_WM": "--fault load-error",
                           "DRIFTGLASS_TEST_SCENEHOST_ARGS_MIRAGE": "--issues 2"]
        #expect(SceneEngines.testArguments(environment: environment) == ["--pool", "4"])
        #expect(SceneEngines.testArguments(environment: environment, engine: SceneEngineEntry(name: "wm")) == ["--pool", "4", "--fault", "load-error"])
        #expect(SceneEngines.testArguments(environment: environment, engine: SceneEngineEntry(name: "mirage")) == ["--pool", "4", "--issues", "2"])
    }

    /// The second host ends itself, with a reason, when it stays above a budget of its own. The
    /// agent sets that budget: two thirds of the limit above which its client kills a host.
    @Test func aHostWithABudgetOfItsOwnGetsItFromTheAgent() throws {
        let wm = try #require(SceneEngines.entry(named: "wm")), mirage = try #require(SceneEngines.entry(named: "mirage"))
        #expect(wm.hostArguments(memoryLimitBytes: SceneEngines.defaultMemoryLimitBytes) == ["--footprint-budget", "1024"])
        #expect(wm.hostArguments(memoryLimitBytes: 3000 * 1_048_576) == ["--footprint-budget", "2000"])
        #expect(wm.hostArguments(memoryLimitBytes: 64 * 1_048_576) == ["--footprint-budget", "42"])
        #expect(wm.hostArguments(memoryLimitBytes: nil) == [], "no limit of the client: the host keeps its own default")
        #expect(mirage.hostArguments(memoryLimitBytes: SceneEngines.defaultMemoryLimitBytes) == [], "a host without a budget is told nothing")
    }

    @Test func fewerDefectsMeansFewerIssuesFirst() {
        let none = SceneDefects(issues: 0, unresolved: 0)
        #expect(none.isEmpty && !SceneDefects(issues: 0, unresolved: 1).isEmpty)
        #expect(SceneDefects(issues: 1, unresolved: 9).isFewer(than: SceneDefects(issues: 2, unresolved: 0)), "issues first")
        #expect(SceneDefects(issues: 1, unresolved: 1).isFewer(than: SceneDefects(issues: 1, unresolved: 2)), "then unresolved files")
        #expect(!SceneDefects(issues: 1, unresolved: 1).isFewer(than: SceneDefects(issues: 1, unresolved: 1)), "a tie is not fewer: the earlier engine stays")
        #expect(SceneDefects(issues: 1, unresolved: 2).description == "1 issue and 2 unresolved files")
    }

    private func setup(_ engine: String) -> SceneSetup {
        SceneSetup(engine: engine, hostExecutable: URL(fileURLWithPath: "/hosts/\(engine)"), assets: URL(fileURLWithPath: "/assets"),
                   cacheDirectory: URL(fileURLWithPath: "/cache"), storageDirectory: URL(fileURLWithPath: "/storage"), itemKey: "item")
    }

    @Test func aRebuildStartsWithTheEngineThatWasShowingAndTheNextOneGetsOneTry() throws {
        let remembered = SceneEngineOutcome(engine: "wm", others: [], sceneModified: 1, decided: 2)
        let plan = ScenePlan(request: "auto", candidates: [setup("wm"), setup("mirage")], remembered: remembered)
        #expect(plan.isAutomatic && !ScenePlan(setup: setup("mirage")).isAutomatic)
        #expect(ScenePlan(setup: setup("mirage")).request == "mirage")
        // A rebuild: the same engine first, the other one still there for a failure at load.
        let rebuilt = try #require(plan.reordered(preferring: "mirage"))
        #expect(rebuilt.candidates.map(\.engine) == ["mirage", "wm"])
        #expect(rebuilt.remembered == nil, "a remembered comparison names another engine than the one that is put first")
        #expect(plan.reordered(preferring: "wm")?.remembered == remembered)
        #expect(plan.reordered(preferring: "unknown")?.candidates.map(\.engine) == ["wm", "mirage"])
        // The limit of rebuilds is reached: the engine that kept failing is left out.
        #expect(plan.reordered(preferring: nil, excluding: ["wm"])?.candidates.map(\.engine) == ["mirage"])
        #expect(plan.reordered(preferring: nil, excluding: ["wm", "mirage"]) == nil, "nothing is left to try")
        #expect(ScenePlan(setup: setup("wm")).reordered(preferring: nil, excluding: ["wm"]) == nil)
    }
}

@Suite struct IncrementFourStateTests {
    @Test func theEngineAndTheOptionsAreSavedWithTheWallpaper() throws {
        var state = PersistedState()
        state.recordSet(path: "/items/scene", muted: false, displayUUID: nil, engine: "mirage",
                        options: OptionChanges(volume: 0.4, flip: true))
        #expect(state.all?.engine == "mirage" && state.all?.options == OptionChanges(volume: 0.4, flip: true))
        let scratch = try Scratch()
        let file = scratch.url.appendingPathComponent("agent-state.json")
        try state.save(to: file)
        #expect(try PersistedState.load(from: file) == state)

        // `auto` and no option leave the entry as it was before this increment.
        var plain = PersistedState()
        plain.recordSet(path: "/clips/a.mp4", muted: true, displayUUID: "D1")
        try plain.save(to: file)
        let text = try String(contentsOf: file, encoding: .utf8)
        #expect(!text.contains("engine") && !text.contains("options") && !text.contains("sceneOutcomes"), "\(text)")
        #expect(try PersistedState.load(from: file).displays["D1"]?.engine == nil)
    }

    @Test func aFileWrittenBeforeThisIncrementStillLoads() throws {
        let scratch = try Scratch()
        let file = try scratch.write("agent-state.json", #"{"version":1,"all":{"path":"/a.mp4","muted":true},"displays":{}}"#)
        let state = try PersistedState.load(from: file)
        #expect(state.all?.path == "/a.mp4" && state.all?.engine == nil && state.all?.options == nil && state.sceneOutcomes == nil)
    }

    @Test func setOptionsUpdatesTheEntryThatRestoresTheDisplay() {
        var state = PersistedState()
        state.recordSet(path: "/a", muted: true, displayUUID: nil, options: OptionChanges(volume: 0.5))
        state.recordOptions(OptionChanges(volume: 0.5, scaling: .fit), path: "/a", displayUUID: "D1")
        #expect(state.all?.options == OptionChanges(volume: 0.5, scaling: .fit), "a display without an entry of its own is restored from the one for all")
        state.recordSet(path: "/b", muted: true, displayUUID: "D1")
        state.recordOptions(OptionChanges(flip: true), path: "/b", displayUUID: "D1")
        #expect(state.displays["D1"]?.options == OptionChanges(flip: true) && state.all?.options == OptionChanges(volume: 0.5, scaling: .fit))
        // Another wallpaper than the saved one: nothing is recorded.
        state.recordOptions(OptionChanges(fps: 60), path: "/other", displayUUID: "D1")
        #expect(state.displays["D1"]?.options == OptionChanges(flip: true))
        state.recordOptions(OptionChanges(), path: "/b", displayUUID: "D1")
        #expect(state.displays["D1"]?.options == nil, "no option set is no entry in the file")
    }

    @Test func aComparisonIsRememberedPerItemAndForOneSceneFile() throws {
        var state = PersistedState()
        let attempt = SceneEngineAttempt(engine: "wm", code: "scene-incomplete", error: "loaded the scene with 1 issue and 0 unresolved files")
        // Since 0.5.0 an outcome is remembered with the host executables it was found with.
        let hosts = ["wm": "100 bytes, modified 1.000", "mirage": "200 bytes, modified 2.000"]
        let outcome = SceneEngineOutcome(engine: "mirage", others: [attempt], sceneModified: 1_700_000_000.5, decided: 1_800_000_000,
                                         hosts: hosts)
        state.recordSceneOutcome(outcome, itemKey: "123")
        #expect(state.sceneOutcome(itemKey: "123", sceneModified: 1_700_000_000.5, hosts: hosts) == outcome)
        #expect(state.sceneOutcome(itemKey: "123", sceneModified: 1_700_000_050, hosts: hosts) == nil, "the scene file changed: compare again")
        #expect(state.sceneOutcome(itemKey: "456", sceneModified: 1_700_000_000.5, hosts: hosts) == nil)
        let scratch = try Scratch()
        let file = scratch.url.appendingPathComponent("agent-state.json")
        try state.save(to: file)
        #expect(try PersistedState.load(from: file).sceneOutcome(itemKey: "123", sceneModified: 1_700_000_000.5, hosts: hosts) == outcome)
        // A stop or a set of another wallpaper does not forget it.
        state.recordStop(displayUUID: nil)
        #expect(state.sceneOutcomes?.count == 1)
        // The list is bounded; the oldest go first.
        for index in 0..<(PersistedState.maximumSceneOutcomes + 5) {
            state.recordSceneOutcome(SceneEngineOutcome(engine: "wm", others: [], sceneModified: 1, decided: Double(2_000_000_000 + index)),
                                     itemKey: "item-\(index)")
        }
        #expect(state.sceneOutcomes?.count == PersistedState.maximumSceneOutcomes)
        #expect(state.sceneOutcomes?["123"] == nil && state.sceneOutcomes?["item-0"] == nil)
        #expect(state.sceneOutcomes?["item-\(PersistedState.maximumSceneOutcomes + 4)"] != nil)
    }

    @Test func aReplyOfAnOlderAgentStillDecodes() throws {
        // No options, no optionSupport, no engine, no sceneEngines.
        let line = #"{"ok":true,"state":{"version":2,"pid":1,"level":"desktop","levelValue":-1,"displays":[],"process":{"footprintBytes":1,"cpuSeconds":0,"uptimeSeconds":1}}}"#
        let reply = try ControlReply.decode(line: line)
        #expect(reply.state.sceneEngines == nil)
        let scene = SceneStatus(engine: "mirage", width: 10, height: 10, frameRate: 30, idleSeconds: 20, itemKey: "k")
        let decoded = try JSONDecoder().decode(SceneStatus.self, from: try JSONEncoder().encode(scene))
        #expect(decoded.tried == nil && decoded.requested == nil && decoded.still == nil)
    }
}

@Suite struct IncrementFourClientTests {
    private func parse(_ arguments: String...) throws -> ClientInvocation {
        try ClientInvocation.parse(arguments, currentDirectory: "/work", home: "/Users/someone")
    }

    @Test func setTakesAnEngineAndOptions() throws {
        #expect(try parse("set", "/item", "--engine", "WM", "--option", "volume=0.5", "--option", "scaling=fit",
                          "--option", "background=0 0.5 1", "--option", "flip=true", "--option", "fps=60", "--option", "rate=2").action
            == .request(.set(path: "/item", display: nil, muted: true, engine: "wm",
                             options: OptionChanges(volume: 0.5, rate: 2, scaling: .fit, background: "0 0.5 1", flip: true, fps: 60))))
        #expect(try parse("set", "/item", "--engine", "auto").action == .request(.set(path: "/item", display: nil, muted: true)))
        #expect(try parse("set", "/item", "--option", "background=\"1 1 1\"").action
            == .request(.set(path: "/item", display: nil, muted: true, options: OptionChanges(background: "1 1 1"))))
    }

    @Test func setOptionsTakesItsValuesAsArguments() throws {
        #expect(try parse("set-options", "flip=true", "fps=24", "--display", "2").action
            == .request(.setOptions(options: OptionChanges(flip: true, fps: 24), display: 2)))
        #expect(try parse("engines").action == .engines)
    }

    @Test func whatTheAgentWouldRefuseIsAUsageErrorWithTheSameWords() {
        func message(_ arguments: String...) -> String {
            do {
                _ = try ClientInvocation.parse(arguments, currentDirectory: "/work", home: "/Users/someone")
                return "(accepted)"
            } catch {
                return "\(error)"
            }
        }
        #expect(message("set-options") == "set-options needs at least one <name>=<value>")
        #expect(message("set-options", "volume=2") == "option \"volume\" takes a number from 0 to 1, not 2")
        #expect(message("set-options", "sharpness=1").hasPrefix("unknown option \"sharpness\""))
        #expect(message("set-options", "flip") == "an option is written <name>=<value>, not \"flip\"")
        #expect(message("set-options", "flip=true", "flip=false") == "option \"flip\" is given twice")
        #expect(message("set-options", "--option", "flip=true") == "set-options takes its values as arguments, without --option")
        #expect(message("pause", "--engine", "wm") == "--engine only applies to set, set-playlist and set-screensaver")
        #expect(message("pause", "--option", "flip=true").hasPrefix("--option only applies to set"))
        #expect(message("set", "/i", "--option", "scaling=cover") == "option \"scaling\" takes fill, fit, stretch, center or free, not \"cover\"")
    }
}
