import Foundation
import Testing
@testable import AgentCore

/// The pure parts of the picture check (increment 5, capability `picture-check`): the verdict
/// from looks, the later looks at a blank picture, which of several blank engines stays, and the shapes
/// that carry the answer (status, remembered outcome, menu).
@Suite("Picture check")
struct PictureCheckTests {
    private func flat(_ red: UInt8, _ green: UInt8, _ blue: UInt8, count: Int = 384) -> [PicturePoint] {
        Array(repeating: PicturePoint(red: red, green: green, blue: blue), count: count)
    }

    @Test func fourUniformLooksAreBlankAndNotOneLess() {
        var check = PictureCheck()
        #expect(check.verdict == .unchecked && check.looks == 0 && check.colour == nil)
        #expect(check.nextLookTime == 1)
        for (index, next) in [2.0, 3.0, 4.0].enumerated() {
            #expect(check.look(flat(12, 12, 12)) == .unchecked, "look \(index + 1) alone decides nothing")
            #expect(check.nextLookTime == next)
        }
        #expect(check.look(flat(12, 12, 12)) == .blank)
        #expect(check.looks == 4 && check.duration == 4)
        #expect(check.colour == PicturePoint(red: 12, green: 12, blue: 12))
        #expect(PictureCheck.text(check.colour!) == "12 12 12")
    }

    @Test func oneLookThatIsNotUniformIsOkAndEndsTheLooking() {
        var check = PictureCheck()
        var points = flat(0, 0, 0)
        points[100] = PicturePoint(red: 0, green: 40, blue: 0)
        #expect(check.look(points) == .ok)
        #expect(check.looks == 1 && check.nextLookTime == nil && check.colour == nil)
        #expect(check.look(flat(0, 0, 0)) == .ok && check.looks == 1, "the looking has ended")
    }

    @Test func theToleranceIsTwoOfTwoHundredFiftyFivePerChannel() {
        // Two apart in every channel: still one colour.
        var within = PictureCheck()
        for _ in 0..<4 {
            var points = flat(100, 100, 100)
            points[0] = PicturePoint(red: 102, green: 98 + 2, blue: 101)
            points[1] = PicturePoint(red: 100, green: 102, blue: 102)
            within.look(points)
        }
        #expect(within.verdict == .blank)
        // Three apart in one channel only: a picture.
        for channel in 0..<3 {
            var beyond = PictureCheck()
            var points = flat(100, 100, 100)
            points[7] = PicturePoint(red: channel == 0 ? 103 : 100, green: channel == 1 ? 103 : 100, blue: channel == 2 ? 103 : 100)
            #expect(beyond.look(points) == .ok, "channel \(channel)")
        }
        // The spread counts over all looks together: 100 in one look and 103 in the next.
        var drifting = PictureCheck()
        #expect(drifting.look(flat(100, 100, 100)) == .unchecked)
        #expect(drifting.look(flat(100, 103, 100)) == .ok, "a flat colour that changes is a picture too")
    }

    /// A scene that fades in: black for the first looks, a picture later. Never blank.
    @Test func aSceneThatFadesInIsOk() {
        var check = PictureCheck()
        #expect(check.look(flat(0, 0, 0)) == .unchecked)
        #expect(check.look(flat(0, 0, 0)) == .unchecked)
        #expect(check.look(flat(0, 0, 0)) == .unchecked)
        var last = flat(0, 0, 0)
        last[200] = PicturePoint(red: 255, green: 255, blue: 255)
        #expect(check.look(last) == .ok, "the fourth look is the last chance, and it is taken")
    }

    @Test func aLookWithoutPointsChangesNothingAndOtherTimesCanBeGiven() {
        var check = PictureCheck(times: [0.6, 0.2, 0.4])
        #expect(check.times == [0.2, 0.4, 0.6] && check.nextLookTime == 0.2 && check.duration == 0.6)
        #expect(check.look([]) == .unchecked && check.looks == 0)
        check.look(flat(1, 2, 3)); check.look(flat(1, 2, 3))
        #expect(check.look(flat(1, 2, 3)) == .blank, "three times given, three looks")
        #expect(PictureCheck(times: []).times == PictureCheck.lookTimes, "no usable time: the default")
        #expect(PictureCheck(times: [-.infinity, .nan]).times == PictureCheck.lookTimes)
        #expect(PictureCheck.lookTimes == [1, 2, 3, 4], "the times of the contract")
        #expect(PictureCheck.tolerance == 2)
    }

    @Test func aKnownAnswerNeedsNoLookOfTheCheck() {
        let known = PictureCheck(known: .blank, colour: PicturePoint(red: 9, green: 8, blue: 7))
        #expect(known.verdict == .blank && known.looks == 4)
        #expect(known.nextLookTime == 9, "only the later looks at a blank picture are left: 4 s and 5 more")
        #expect(known.colour == PicturePoint(red: 9, green: 8, blue: 7))
        #expect(PictureCheck(known: .ok).nextLookTime == nil)
    }

    // MARK: Review of increment 5

    /// A look is the lowest and the highest value of each channel over every pixel of the
    /// frame, so one pixel that differs is a picture, wherever it is.
    @Test func aLookIsTheRangeOfTheWholeFrame() {
        var check = PictureCheck()
        let black = PicturePoint(red: 0, green: 0, blue: 0)
        #expect(check.look(lowest: black, highest: black) == .unchecked && check.looks == 1)
        #expect(check.look(lowest: black, highest: PicturePoint(red: 2, green: 2, blue: 2)) == .unchecked, "within the tolerance")
        #expect(check.look(lowest: black, highest: PicturePoint(red: 0, green: 0, blue: 255)) == .ok, "one channel of one pixel is enough")
        #expect(check.looks == 3 && check.nextLookTime == nil)
        // The list of points is the same thing.
        var listed = PictureCheck(), ranged = PictureCheck()
        var points = flat(7, 7, 7)
        points[300] = PicturePoint(red: 7, green: 9, blue: 7)
        for _ in 0..<4 {
            listed.look(points)
            ranged.look(lowest: PicturePoint(red: 7, green: 7, blue: 7), highest: PicturePoint(red: 7, green: 9, blue: 7))
        }
        #expect(listed == ranged && listed.verdict == .blank && listed.colour == PicturePoint(red: 7, green: 8, blue: 7))
    }

    /// A blank verdict is not final: the picture is looked at again every few seconds of
    /// playing, and the first look that finds something makes it ok.
    @Test func aBlankPictureIsLookedAtAgainAndCanBecomeOk() {
        var check = PictureCheck()
        for _ in 0..<4 { check.look(flat(0, 0, 0)) }
        #expect(check.verdict == .blank && check.looks == 4 && check.laterLooks == 0)
        #expect(PictureCheck.againEvery == 5)
        #expect(check.nextLookTime == 9, "five seconds of playing after the last look of the check")
        #expect(check.look(flat(0, 0, 0)) == .blank && check.looks == 4 && check.laterLooks == 1, "still blank; the check keeps its four looks")
        #expect(check.nextLookTime == 14)
        #expect(check.look(flat(1, 2, 0)) == .blank && check.nextLookTime == 19, "noise within the tolerance is no picture")
        var points = flat(0, 0, 0)
        points[17] = PicturePoint(red: 90, green: 0, blue: 0)
        #expect(check.look(points) == .ok, "the scene began to draw")
        #expect(check.laterLooks == 3 && check.nextLookTime == nil && check.colour == nil)
        #expect(check.look(flat(0, 0, 0)) == .ok && check.laterLooks == 3, "ok ends the looking for good")
        // A flat colour that is another one than before is a picture too.
        var other = PictureCheck(known: .blank, colour: PicturePoint(red: 0, green: 0, blue: 0))
        #expect(other.look(flat(40, 40, 40)) == .ok)
        // Other intervals can be given (tests); one that makes no sense is the default.
        var quick = PictureCheck(times: [0.1, 0.2], again: 0.5)
        quick.look(flat(3, 3, 3)); quick.look(flat(3, 3, 3))
        #expect(quick.verdict == .blank && quick.nextLookTime == 0.7)
        #expect(PictureCheck(again: 0).again == 5 && PictureCheck(again: -.infinity).again == 5)
    }

    @Test func aPixelOfAFrameIsReadAsBlueGreenRedInMemory() {
        // Bytes in memory: blue 0x11, green 0x22, red 0x33, alpha 0xFF.
        let point = PicturePoint(bgra: 0xFF33_2211)
        #expect(point == PicturePoint(red: 0x33, green: 0x22, blue: 0x11))
    }

    /// When every engine draws nothing, the one with the better load report stays; the one that
    /// was looked at first wins a tie.
    @Test func ofBlankEnginesTheOneWithTheBetterLoadReportStays() {
        func entry(_ name: String, _ issues: Int, _ unresolved: Int) -> BlankEngine {
            BlankEngine(engine: name, defects: SceneDefects(issues: issues, unresolved: unresolved), colour: "0 0 0")
        }
        #expect(BlankEngine.best(of: []) == nil)
        #expect(BlankEngine.best(of: [entry("wm", 0, 0), entry("mirage", 0, 0)])?.engine == "wm", "a tie: the first")
        #expect(BlankEngine.best(of: [entry("wm", 2, 0), entry("mirage", 0, 5)])?.engine == "mirage", "issues count first")
        #expect(BlankEngine.best(of: [entry("wm", 1, 3), entry("mirage", 1, 2)])?.engine == "mirage", "then unresolved files")
        #expect(BlankEngine.best(of: [entry("mirage", 0, 0), entry("wm", 0, 0)])?.engine == "mirage",
                "the first that was looked at, whatever its name")
        #expect(BlankEngine.best(of: [entry("a", 3, 0), entry("b", 1, 0), entry("c", 1, 0)])?.engine == "b")
    }

    // MARK: The shapes

    @Test func theCapabilityAndTheCodeHaveTheNamesOfTheContract() {
        #expect(AgentCapability.pictureCheck.rawValue == "picture-check")
        #expect(AgentCapability.names(sceneHostAvailable: true).contains("picture-check"))
        #expect(AgentCapability.names(sceneHostAvailable: false).contains("picture-check"))
        #expect(ErrorCode.sceneBlank.rawValue == "scene-blank")
        #expect(PictureVerdict.allCases.map(\.rawValue) == ["unchecked", "ok", "blank"])
    }

    @Test func theStatusCarriesThePictureAndAnOlderReplyStillDecodes() throws {
        var scene = SceneStatus(engine: "wm", width: 10, height: 10, frameRate: 30, idleSeconds: 20, itemKey: "k")
        #expect(scene.picture == nil)
        scene.picture = PictureVerdict.blank.rawValue
        scene.pictureLooks = 4
        scene.pictureColour = "0 0 0"
        let data = try JSONEncoder().encode(scene)
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["picture"] as? String == "blank" && object["pictureLooks"] as? Int == 4 && object["pictureColour"] as? String == "0 0 0")
        #expect(try JSONDecoder().decode(SceneStatus.self, from: data) == scene)
        // What agent 0.4.1 sent: no picture.
        var old = object
        old["picture"] = nil; old["pictureLooks"] = nil; old["pictureColour"] = nil
        let decoded = try JSONDecoder().decode(SceneStatus.self, from: JSONSerialization.data(withJSONObject: old))
        #expect(decoded.picture == nil && decoded.engine == "wm")
    }

    /// The remembered outcome gained `picture`; a state file of 0.4.1 has none and still reads,
    /// and an outcome is still forgotten when the scene file changed.
    @Test func theRememberedOutcomeCarriesThePictureAndIsForgottenWhenTheItemChanges() throws {
        let old = #"{"engine":"mirage","others":[{"engine":"wm","code":"scene-incomplete","error":"x"}],"sceneModified":42,"decided":1000}"#
        let decoded = try JSONDecoder().decode(SceneEngineOutcome.self, from: Data(old.utf8))
        #expect(decoded.picture == nil && decoded.engine == "mirage")
        let blank = SceneEngineAttempt(engine: "wm", code: ErrorCode.sceneBlank.rawValue, error: "drew nothing")
        let hosts = ["wm": "1 bytes, modified 1.000", "mirage": "2 bytes, modified 2.000"]
        let outcome = SceneEngineOutcome(engine: "mirage", others: [blank], sceneModified: 42, decided: 2000, picture: "ok", hosts: hosts)
        var state = PersistedState()
        state.recordSceneOutcome(outcome, itemKey: "item")
        let saved = try JSONDecoder().decode(PersistedState.self, from: JSONEncoder().encode(state))
        #expect(saved.sceneOutcome(itemKey: "item", sceneModified: 42, hosts: hosts) == outcome)
        #expect(saved.sceneOutcome(itemKey: "item", sceneModified: 42, hosts: hosts)?.picture == "ok")
        #expect(saved.sceneOutcome(itemKey: "item", sceneModified: 43, hosts: hosts) == nil, "the scene file changed: forgotten")
        #expect(saved.sceneOutcome(itemKey: "other", sceneModified: 42, hosts: hosts) == nil)
    }

    /// Review of increment 5: an outcome belongs to the host executables it was found with. A
    /// host that was replaced (an update, a build), an engine that came or went, and an outcome
    /// of an agent that did not record its hosts: none of them is used. It can also be dropped.
    @Test func aRememberedOutcomeHoldsOnlyForTheHostsItWasFoundWith() throws {
        let blank = SceneEngineAttempt(engine: "mirage", code: ErrorCode.sceneBlank.rawValue, error: "drew nothing")
        let hosts = ["wm": "10 bytes, modified 5.000", "mirage": "20 bytes, modified 6.000"]
        var state = PersistedState()
        state.recordSceneOutcome(SceneEngineOutcome(engine: "wm", others: [blank], sceneModified: 7, decided: 1, picture: "blank", hosts: hosts),
                                 itemKey: "item")
        #expect(state.sceneOutcome(itemKey: "item", sceneModified: 7, hosts: hosts)?.picture == "blank")
        var replaced = hosts
        replaced["wm"] = "11 bytes, modified 9.000"
        #expect(state.sceneOutcome(itemKey: "item", sceneModified: 7, hosts: replaced) == nil, "the wm host is another build")
        #expect(state.sceneOutcome(itemKey: "item", sceneModified: 7, hosts: ["wm": hosts["wm"]!]) == nil, "an engine is gone")
        var more = hosts
        more["third"] = "1 bytes, modified 1.000"
        #expect(state.sceneOutcome(itemKey: "item", sceneModified: 7, hosts: more) == nil, "an engine was added")
        // What an agent before 0.5.0 wrote says nothing about its hosts.
        state.recordSceneOutcome(SceneEngineOutcome(engine: "wm", others: [blank], sceneModified: 7, decided: 1), itemKey: "old")
        #expect(state.sceneOutcome(itemKey: "old", sceneModified: 7, hosts: hosts) == nil)
        #expect(state.sceneOutcome(itemKey: "old", sceneModified: 7, hosts: [:]) == nil)
        // Dropped by name.
        #expect(state.forgetSceneOutcome(itemKey: "item") && state.sceneOutcomes?["item"] == nil)
        #expect(!state.forgetSceneOutcome(itemKey: "item") && !state.forgetSceneOutcome(itemKey: "never"))
        #expect(state.sceneOutcomes?["old"] != nil, "the others stay")
        // The identity of a host file: its size and modification time; another file, another identity.
        let scratch = try Scratch()
        let file = scratch.url.appendingPathComponent("host")
        try Data("one".utf8).write(to: file)
        let first = SceneEngines.hostIdentity(file)
        #expect(first.hasPrefix("3 bytes, modified ") && SceneEngines.hostIdentity(file) == first)
        try Data("three".utf8).write(to: file)
        #expect(SceneEngines.hostIdentity(file) != first && SceneEngines.hostIdentity(file).hasPrefix("5 bytes, "))
        let link = scratch.url.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
        #expect(SceneEngines.hostIdentity(link) == SceneEngines.hostIdentity(file), "a link is followed")
        #expect(SceneEngines.hostIdentity(scratch.url.appendingPathComponent("nothing")) == "missing")
    }

    // MARK: The menu

    private func state(picture: String?, notes: [String] = [], playing: Bool = true) -> AgentState {
        var scene = SceneStatus(engine: "wm", width: 10, height: 10, frameRate: 30, idleSeconds: 20, itemKey: "k")
        scene.picture = picture
        let renderer = RendererStatus(kind: "scene", notes: notes, scene: scene)
        let wallpaper = WallpaperState(source: "/x", kind: "scene", title: "Arsenal", media: "/x/scene.pkg", playbackFile: "/x/scene.pkg",
                                       remuxed: false, muted: true, codec: "", videoWidth: 0, videoHeight: 0, frameRate: 0, duration: 0,
                                       position: 0, loopCount: 0, renderer: renderer)
        let display = DisplayState(id: 1, uuid: nil, name: "Built-in", pointWidth: 100, pointHeight: 100, layerScale: 1,
                                   layerPixelWidth: 100, layerPixelHeight: 100, windowNumber: nil, windowVisible: true,
                                   wallpaper: wallpaper, playing: playing, pauseReasons: [], error: nil)
        return AgentState(pid: 1, level: "desktop", levelValue: 0, displays: [display],
                          process: ProcessStats(footprintBytes: 0, cpuSeconds: 0, uptimeSeconds: 0))
    }

    @Test func theMenuSaysInWordsThatASceneDrawsNothing() {
        let note = "the scene loaded, but the engine wm draws nothing: every pixel of its frames was one colour (0 0 0 of 255) during 4 s of playing"
        let blankState = state(picture: "blank", notes: [note])
        let blank = StatusMenu.entries(state: blankState, appBundle: nil)
        #expect(blank[0].title == "«Arsenal» — сцена загрузилась, но рисует пустой кадр")
        #expect(blank[0].enabled == false && blank[0].action == nil, "a line that informs")
        let lines = StatusMenu.details(blankState)
        #expect(lines.contains("«Arsenal»") && lines.contains(MenuText.playing))
        #expect(lines.contains(MenuText.blankPicture + " (" + note + ")"), "the agent's own text is in the tooltip: \(lines)")
        #expect(blank[0].detail?.contains(note) == true)
        #expect(MenuText.blankPicture == "Сцена загрузилась, но рисует пустой кадр")
        // While another engine is being started for it.
        let trying = StatusMenu.details(state(picture: "blank", notes: [note + "; another engine is being tried"]))
        #expect(trying.contains { $0.hasPrefix(MenuText.blankPictureTrying) } && !trying.contains { $0.hasPrefix(MenuText.blankPicture) })
        // Nothing of it for a picture that is fine, not looked at yet, or from an older agent.
        for picture in ["ok", "unchecked", nil] as [String?] {
            let entries = StatusMenu.entries(state: state(picture: picture), appBundle: nil)
            #expect(!entries.contains { $0.title.contains("пустой кадр") || $0.detail?.contains("пустой кадр") == true }, "\(picture ?? "nil")")
        }
        #expect(MenuText.error(code: "scene-blank") == "сцена загрузилась, но рисует пустой кадр")
    }
}
