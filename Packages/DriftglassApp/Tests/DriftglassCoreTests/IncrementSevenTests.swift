import CoreGraphics
import Foundation
import LibraryKit
import Testing
@testable import DriftglassCore

// Increment 7, the window side: what the agent reports about its displays (capability `layout`)
// and its screensaver (capability `screensaver`), the drawing of «Мониторы» to scale, the two
// sheets' views and actions against the fake agent of `AppModelTests.swift`, with and without
// each capability. The agent of this increment is written by a colleague against the same
// contract.

let incrementSeven = incrementSix + ["screensaver", "layout"]

@MainActor
func sevenFixture(capabilities: [String]? = incrementSeven) async throws -> ModelFixture {
    try await sixFixture(capabilities: capabilities)
}

/// A display of the fake arrangements.
func display(_ id: UInt32, _ x: Double, _ y: Double, _ width: Double, _ height: Double, main: Bool = false) -> DisplayInfo {
    var info = DisplayInfo(id: id, name: "Дисплей \(id)", pointWidth: Int(width), pointHeight: Int(height), playing: false, pauseReasons: [],
                           wallpaper: nil, error: nil)
    info.frame = DisplayFrame(x: x, y: y, width: width, height: height)
    info.isMain = main
    return info
}

@Suite struct IncrementSevenStatusTests {
    @Test func theDisplaysTheLayoutAndTheScreensaverAreRead() throws {
        let line = #"""
        {"ok":true,"state":{"version":2,"capabilities":["layout","screensaver"],"layout":"span",
         "screensaver":{"enabled":true,"idleMinutes":7,"source":{"path":"/lib/items/100","muted":true,"engine":"wm"},"respectMedia":false,
                        "active":false,"idleSeconds":61.5,"startsIn":358.5,"intendedLevel":1000},
         "displays":[{"id":1,"name":"Встроенный","uuid":"37D8832A","frame":{"x":0,"y":0,"width":1470,"height":956},
                      "pixels":{"width":2560,"height":1664},"main":true,"builtin":true},
                     {"id":2,"name":"Слева","frame":{"x":-2560,"y":-200.5,"width":2560,"height":1440},"pixels":{"width":5120,"height":2880},
                      "main":false,"builtin":false}]}}
        """#.replacingOccurrences(of: "\n", with: "")
        let state = try #require(try AgentReply.parse(line: line).state)
        #expect(state.layout == "span")
        #expect(state.displays.count == 2)
        let first = state.displays[0], second = state.displays[1]
        #expect(first.uuid == "37D8832A" && first.frame == DisplayFrame(x: 0, y: 0, width: 1470, height: 956)
            && first.pixels == PixelSize(width: 2560, height: 1664) && first.isMain == true && first.isBuiltin == true)
        #expect(second.uuid == nil && second.frame == DisplayFrame(x: -2560, y: -200.5, width: 2560, height: 1440) && second.isMain == false)
        let saver = try #require(state.screensaver)
        #expect(saver == ScreensaverStatus(enabled: true, idleMinutes: 7, source: .item(path: "/lib/items/100"), respectMedia: false, active: false,
                                           idleSeconds: 61.5, startsIn: 358.5, blockedBy: nil))
    }

    @Test func whatCannotBeReadIsLeftOut() throws {
        let line = #"""
        {"ok":true,"state":{"version":2,"screensaver":{"enabled":"yes","idleMinutes":500,"source":{"path":"relative"},"active":1,
                   "idleSeconds":-3,"startsIn":"soon","blockedBy":"media"},
         "displays":[{"id":1,"frame":{"x":0,"y":0,"width":0,"height":956},"pixels":{"width":-1,"height":10}},
                     {"id":2,"frame":{"x":"0","y":0,"width":10,"height":10},"pixels":"2560x1664","main":"yes"},
                     {"id":3,"frame":[0,0,10,10]}]}}
        """#.replacingOccurrences(of: "\n", with: "")
        let state = try #require(try AgentReply.parse(line: line).state)
        #expect(state.displays.allSatisfy { $0.frame == nil && $0.pixels == nil && $0.isMain == nil })
        #expect(state.layout == nil)
        let saver = try #require(state.screensaver)
        #expect(saver.enabled == nil && saver.idleMinutes == nil && saver.source == nil && !saver.active && saver.idleSeconds == nil
            && saver.startsIn == nil && saver.blockedBy == "media")
        // An agent of before says nothing of either.
        let old = try #require(try AgentReply.parse(line: #"{"ok":true,"state":{"version":2,"displays":[{"id":1}]}}"#).state)
        #expect(old.screensaver == nil && old.layout == nil && old.displays[0].frame == nil)
        #expect(try AgentReply.parse(line: #"{"ok":true,"state":{"screensaver":{"source":"current"}}}"#).state?.screensaver?.source == .current)
    }

    @Test func theRequestsAreWrittenAsTheContractHasThem() throws {
        #expect(try AgentRequest.setLayout(.clone).line == #"{"layout":"clone","request":"set-layout"}"#)
        #expect(try AgentRequest.setScreensaver(["enabled": true]).line == #"{"request":"set-screensaver","screensaver":{"enabled":true}}"#)
        #expect(try AgentRequest.setScreensaver(["source": ["path": "/x/100", "muted": true]]).line
            == #"{"request":"set-screensaver","screensaver":{"source":{"muted":true,"path":"/x/100"}}}"#)
        #expect(try AgentRequest.screensaver(start: true).line == #"{"action":"start","request":"screensaver"}"#)
        #expect(try AgentRequest.screensaver(start: false).line == #"{"action":"stop","request":"screensaver"}"#)
        // A layout and a start prepare wallpapers as `set` does.
        #expect(try AgentRequest.setLayout(.span).defaultTimeout == 720 && AgentRequest.screensaver(start: true).defaultTimeout == 720)
        #expect(try AgentRequest.setScreensaver(["enabled": false]).defaultTimeout == 60)
    }
}

@Suite struct ArrangementGeometryTests {
    let size = CGSize(width: 572, height: 230)

    /// Every rectangle where its frame puts it, at one scale, inside the margins.
    func toScale(_ displays: [DisplayInfo]) -> [CGRect]? {
        let result = DisplayArrangement.place(displays, in: size, margin: 18)
        guard result.positionsKnown, result.placed.count == displays.count, let first = result.placed.first?.rect, let base = displays.first?.frame else { return nil }
        let scale = first.width / base.width
        let inside = CGRect(origin: .zero, size: size).insetBy(dx: 17.99, dy: 17.99)
        for (placed, display) in zip(result.placed, displays) {
            guard let frame = display.frame, placed.id == display.id else { return nil }
            let expected = CGRect(x: first.minX + (frame.x - base.x) * scale, y: first.minY + (frame.y - base.y) * scale,
                                  width: frame.width * scale, height: frame.height * scale)
            guard abs(placed.rect.minX - expected.minX) < 1e-6, abs(placed.rect.minY - expected.minY) < 1e-6,
                  abs(placed.rect.width - expected.width) < 1e-6, abs(placed.rect.height - expected.height) < 1e-6,
                  inside.contains(placed.rect) else { return nil }
        }
        return result.placed.map(\.rect)
    }

    @Test func oneDisplayFillsTheDrawingInTheMiddle() throws {
        let rects = try #require(toScale([display(1, 0, 0, 1470, 956, main: true)]))
        #expect(abs(rects[0].midX - size.width / 2) < 1e-6 && abs(rects[0].midY - size.height / 2) < 1e-6)
        #expect(abs(rects[0].height - (size.height - 36)) < 1e-6, "the height is what limits a display of 1470×956 here")
    }

    @Test func twoSideBySideTouchAtTheirEdges() throws {
        let rects = try #require(toScale([display(1, 0, 0, 1470, 956, main: true), display(2, 1470, 0, 1920, 1080)]))
        #expect(abs(rects[1].minX - rects[0].maxX) < 1e-6 && rects[1].minY == rects[0].minY)
        #expect(abs(rects[1].width / rects[0].width - 1920.0 / 1470.0) < 1e-9)
    }

    @Test func oneAboveIsDrawnAbove() throws {
        // AppKit's global coordinates: y grows upward, so the display above has y = 956.
        let rects = try #require(toScale([display(1, 0, 0, 1470, 956, main: true), display(2, -225, 956, 1920, 1080)]))
        #expect(abs(rects[1].minY - rects[0].maxY) < 1e-6 && rects[1].minX < rects[0].minX)
    }

    @Test func oneToTheLeftWithNegativeCoordinatesIsDrawnToTheLeft() throws {
        let rects = try #require(toScale([display(1, 0, 0, 1470, 956, main: true), display(2, -2560, -200, 2560, 1440)]))
        #expect(abs(rects[1].maxX - rects[0].minX) < 1e-6 && rects[1].minY < rects[0].minY)
    }

    @Test func threeOfDifferentSizesKeepTheirProportions() throws {
        let displays = [display(1, 0, 0, 1470, 956, main: true), display(2, 1470, 0, 1920, 1080), display(3, 3390, -300, 1080, 1920)]
        let rects = try #require(toScale(displays))
        #expect(abs(rects[2].height / rects[0].height - 1920.0 / 956.0) < 1e-9 && rects[2].height > rects[2].width)
        for i in 0..<3 { for j in (i + 1)..<3 { #expect(rects[i].intersection(rects[j]).width < 1e-6) } }
    }

    @Test func withoutFramesTheyStandInARowInTheAgentsOrder() {
        var first = display(1, 0, 0, 1470, 956)
        first.frame = nil
        var second = display(2, 0, 0, 1920, 1080)
        second.frame = nil
        var unknown = DisplayInfo(id: 3, name: "", pointWidth: nil, pointHeight: nil, playing: false, pauseReasons: [], wallpaper: nil, error: nil)
        unknown.frame = nil
        let result = DisplayArrangement.place([first, second, unknown], in: size)
        #expect(!result.positionsKnown && result.placed.map(\.id) == [1, 2, 3])
        #expect(result.placed[0].rect.maxX < result.placed[1].rect.minX && result.placed[1].rect.maxX < result.placed[2].rect.minX)
        #expect(result.placed.allSatisfy { $0.rect.minY == result.placed[0].rect.minY })
        #expect(abs(result.placed[2].rect.width / result.placed[2].rect.height - 1.6) < 0.01, "a display without a size is drawn as 16:10")
    }

    @Test func aPointFindsTheDisplayUnderIt() throws {
        let placed = DisplayArrangement.place([display(1, 0, 0, 1470, 956, main: true), display(2, 1470, 0, 1920, 1080)], in: size).placed
        let second = try #require(placed.last?.rect)
        #expect(DisplayArrangement.display(at: CGPoint(x: second.midX, y: second.midY), in: placed) == 2)
        #expect(DisplayArrangement.display(at: CGPoint(x: 1, y: 1), in: placed) == nil)
        #expect(DisplayArrangement.place([], in: size).placed.isEmpty)
        #expect(DisplayArrangement.place([display(1, 0, 0, 10, 10)], in: CGSize(width: 20, height: 20), margin: 16).placed.isEmpty)
    }
}

@Suite struct IncrementSevenWordingTests {
    @Test func theStateOfTheScreensaverInWords() {
        func words(_ status: ScreensaverStatus) -> String { Text.screensaverState(status) }
        #expect(words(ScreensaverStatus(enabled: false, blockedBy: "disabled")) == "Заставка выключена.")
        #expect(words(ScreensaverStatus(enabled: true, startsIn: 450)) == "Заставка включится через 7 мин 30 с.")
        #expect(words(ScreensaverStatus(enabled: true, active: true)) == "Заставка показывается.")
        #expect(words(ScreensaverStatus(enabled: true, blockedBy: "media")) == "Не включится: идёт видео.")
        #expect(words(ScreensaverStatus(enabled: true, blockedBy: "locked")) == "Не включится: экран заблокирован.")
        #expect(words(ScreensaverStatus(enabled: true, blockedBy: "display-asleep")) == "Не включится: дисплей спит.")
        #expect(words(ScreensaverStatus(enabled: true, blockedBy: "system-screen-saver")) == "Не включится: показывается заставка macOS.")
        // The review of increment 7: `battery` names the rule the pause reasons show (ReviewSevenTests).
        #expect(Text.screensaverState(ScreensaverStatus(enabled: true, blockedBy: "battery"), context: ScreensaverContext(pauseReasons: ["battery"]))
            .contains("«\(Text.ruleLabel(.onBattery))»"))
        #expect(words(ScreensaverStatus(enabled: true, blockedBy: "no-wallpaper")).contains("«Текущие обои»"))
        #expect(words(ScreensaverStatus(enabled: true, blockedBy: "new-reason")) == "Не включится: причина «new-reason».")
        #expect(words(ScreensaverStatus(enabled: true)) == "Заставка включена.")
        #expect(Text.countdown(0.4) == "1 с" && Text.countdown(59) == "59 с" && Text.countdown(600) == "10 мин" && Text.countdown(3660) == "1 ч 1 мин"
            && Text.countdown(7200) == "2 ч" && Text.countdown(-5) == "0 с")
        #expect(Text.screensaverIdle(150) == "Без действий: 2 мин 30 с.")
    }

    @Test func theNewCodeAndPauseReasonAreRussian() {
        #expect(Text.agentCodeMeaning("screensaver-blocked")?.contains("Заставку сейчас не показать") == true)
        #expect(Text.pauseReason("screensaver") == "показывается заставка")
        #expect(Text.layoutTitle(.separate) == "Отдельно для каждого монитора" && Text.layoutTitle(.clone) == "Одинаково на всех"
            && Text.layoutTitle(.span) == "Растянуть на все мониторы")
        #expect(Text.layoutNote(.span).contains("Веб-страницы не растягиваются"))
        #expect(Text.monitorApplyAllNote(.separate) == nil && Text.monitorApplyAllNote(.clone) != nil)
    }
}

@Suite @MainActor struct MonitorsModelTests {
    @Test func oneDisplayWithTheCapabilityOffersTheLayoutsWithTheNote() async throws {
        let fixture = try await sevenFixture()
        defer { fixture.sandbox.remove() }
        let view = fixture.model.monitorsView
        #expect(view.reason == nil && view.positionsKnown && view.layoutOffered && view.layout == .separate && view.layoutReason == nil)
        #expect(view.singleDisplayNote == Text.monitorsSingleDisplay && view.arrangementNote == nil && view.displays.count == 1)
        #expect(view.displays[0].frame == DisplayFrame(x: 0, y: 0, width: 1470, height: 956))
    }

    @Test func twoDisplaysHaveNoSingleDisplayNote() async throws {
        let fixture = try await sevenFixture()
        defer { fixture.sandbox.remove() }
        fixture.agent.otherDisplays = [display(2, 1470, 0, 1920, 1080)]
        await fixture.model.refresh(includeJob: false)
        let view = fixture.model.monitorsView
        #expect(view.displays.count == 2 && view.positionsKnown && view.singleDisplayNote == nil)
    }

    @Test func withoutTheCapabilityTheLayoutsAreAbsentAndNothingIsSent() async throws {
        let fixture = try await sevenFixture(capabilities: incrementSix)
        defer { fixture.sandbox.remove() }
        let view = fixture.model.monitorsView
        #expect(!view.layoutOffered && view.layout == nil && view.layoutReason == Text.layoutNotInAgent)
        #expect(!view.positionsKnown && view.arrangementNote == Text.monitorsPositionsUnknown)
        let before = fixture.agent.actions.count
        await fixture.model.execute(.setLayout(.clone))
        #expect(fixture.agent.actions.count == before && fixture.model.message?.text == Text.layoutNotInAgent && fixture.model.message?.isError == true)
    }

    @Test func withoutAnAgentTheSheetSaysSo() async throws {
        let fixture = try await fourFixture(running: false)
        defer { fixture.sandbox.remove() }
        await fixture.model.start(startAgent: false)
        #expect(fixture.model.monitorsView.reason == Text.monitorsNeedAgent && fixture.model.screensaverView.reason == Text.screensaverNeedsAgent)
        await fixture.model.execute(.setLayout(.span))
        #expect(fixture.model.message?.text == Text.monitorsNeedAgent)
        #expect(fixture.agent.actions.isEmpty)
    }

    @Test func aLayoutIsSentAndWhatTheAgentReportsIsShown() async throws {
        let fixture = try await sevenFixture()
        defer { fixture.sandbox.remove() }
        await fixture.model.execute(.setLayout(.clone))
        #expect(fixture.agent.actions.last == #"{"layout":"clone","request":"set-layout"}"#)
        #expect(fixture.model.monitorsView.layout == .clone && fixture.model.message?.text == Text.layoutChanged(.clone))
        await fixture.model.execute(.setLayout(.span))
        #expect(fixture.model.snapshot?.layout == "span")
    }

    @Test func thePopUpOffersPlaylistsAndWallpapersButNoWindowsProgram() async throws {
        let fixture = try await sevenFixture()
        defer { fixture.sandbox.remove() }
        let folder = try fixture.sandbox.folder("sources/400")
        try Data(#"{"file":"tool.exe","title":"Овцы"}"#.utf8).write(to: folder.appendingPathComponent("project.json"))
        try Data("MZ".utf8).write(to: folder.appendingPathComponent("tool.exe"))
        _ = fixture.world.service.importPaths([folder.path])
        await fixture.model.execute(.createPlaylist("Вечер", adding: ["100", "300"]))
        await fixture.model.execute(.loadWallpaperChoices)
        #expect(fixture.model.items.contains { $0.kind == .application })
        #expect(fixture.model.wallpaperChoices.map(\.id) == ["200", "100", "300"])
        let choices = fixture.model.monitorsView.choices
        #expect(choices.first == MonitorChoiceItem(choice: .playlist(name: "Вечер"), title: Text.monitorChoicePlaylist("Вечер", count: 2)))
        #expect(choices.dropFirst().map(\.choice) == [.wallpaper(id: "200"), .wallpaper(id: "100"), .wallpaper(id: "300")])
        #expect(choices[1].title == "Город — сцена")
        // An agent without playlists is offered none.
        fixture.agent.capabilities = incrementSeven.filter { $0 != "playlist" }
        await fixture.model.refresh(includeJob: false)
        #expect(fixture.model.monitorsView.choices.count == 3)
    }

    @Test func applyForOneDisplayAndWhatItShowsIsChosenAgain() async throws {
        let fixture = try await sevenFixture()
        defer { fixture.sandbox.remove() }
        await fixture.model.execute(.loadWallpaperChoices)
        await fixture.model.execute(AppModel.applyAction(.wallpaper(id: "100"), display: 1))
        #expect(fixture.agent.actions.last?.contains(#""display":1"#) == true && fixture.agent.actions.last?.contains(#""request":"set""#) == true)
        #expect(fixture.model.currentChoice(display: 1) == .wallpaper(id: "100"))
        #expect(fixture.model.currentChoice(display: 9) == nil)
        #expect(AppModel.applyAction(.playlist(name: "Вечер"), display: 2) == .assignPlaylist("Вечер", display: 2))
        await fixture.model.execute(.createPlaylist("Вечер", adding: ["100", "300"]))
        await fixture.model.execute(AppModel.applyAction(.playlist(name: "Вечер"), display: 1))
        #expect(fixture.agent.actions.last?.contains(#""request":"set-playlist""#) == true)
        #expect(fixture.model.currentChoice(display: 1) == .playlist(name: "Вечер"))
    }
}

@Suite @MainActor struct ScreensaverModelTests {
    @Test func theSheetFollowsTheAgent() async throws {
        let fixture = try await sevenFixture()
        defer { fixture.sandbox.remove() }
        var view = fixture.model.screensaverView
        #expect(view.available && view.reason == nil && !view.enabled && view.minutes == 10 && view.respectMedia && view.sourceItemID == nil
            && view.state == "Заставка выключена." && view.detail == "Без действий: 0 с." && view.canShowNow)
        fixture.agent.screensaver = ScreensaverStatus(enabled: true, idleMinutes: 5, source: .item(path: fixture.folder("300")), respectMedia: false,
                                                      active: false, idleSeconds: 90, startsIn: 210)
        await fixture.model.refresh(includeJob: false)
        view = fixture.model.screensaverView
        #expect(view.enabled && view.minutes == 5 && !view.respectMedia && view.sourceItemID == "300" && view.sourceElsewhere == nil
            && view.state == "Заставка включится через 3 мин 30 с." && view.detail == "Без действий: 1 мин 30 с.")
        fixture.agent.screensaver.source = .item(path: "/elsewhere/9999")
        fixture.agent.screensaver.active = true
        await fixture.model.refresh(includeJob: false)
        view = fixture.model.screensaverView
        #expect(view.sourceItemID == nil && view.sourceElsewhere == "9999" && view.state == "Заставка показывается." && !view.canShowNow
            && view.showNowReason == Text.screensaverAlreadyShown)
    }

    @Test func eachSettingTravelsAloneAndTheMinutesAreChecked() async throws {
        let fixture = try await sevenFixture()
        defer { fixture.sandbox.remove() }
        await fixture.model.execute(.setScreensaver(.enabled(true)))
        #expect(fixture.agent.actions.last == #"{"request":"set-screensaver","screensaver":{"enabled":true}}"#)
        #expect(fixture.model.message?.text == Text.screensaverTurnedOn(minutes: 10) && fixture.model.screensaverView.state == "Заставка включится через 10 мин.")
        await fixture.model.execute(.setScreensaver(.idleMinutes(25)))
        #expect(fixture.agent.actions.last == #"{"request":"set-screensaver","screensaver":{"idleMinutes":25}}"#)
        await fixture.model.execute(.setScreensaver(.respectMedia(false)))
        #expect(fixture.agent.actions.last == #"{"request":"set-screensaver","screensaver":{"respectMedia":false}}"#)
        let before = fixture.agent.actions.count
        for wrong in [0, 121, -3] {
            await fixture.model.execute(.setScreensaver(.idleMinutes(wrong)))
            #expect(fixture.model.message?.text == Text.screensaverMinutesRefused && fixture.model.message?.isError == true)
        }
        #expect(fixture.agent.actions.count == before)
        await fixture.model.execute(.setScreensaver(.source(itemID: nil)))
        #expect(fixture.agent.actions.last == #"{"request":"set-screensaver","screensaver":{"source":"current"}}"#)
    }

    @Test func aWallpaperTravelsAsSetCarriesIt() async throws {
        let fixture = try await sevenFixture()
        defer { fixture.sandbox.remove() }
        // The owner's sound and a playback option saved for it come along.
        await fixture.model.execute(.setItemSound(itemID: "100", on: true))
        await fixture.model.execute(.setOption(itemID: "100", name: .flip, value: .bool(true)))
        await fixture.model.execute(.setScreensaver(.source(itemID: "100")))
        let line = try #require(fixture.agent.actions.last)
        let object = try #require(try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
        let source = try #require((object["screensaver"] as? [String: Any])?["source"] as? [String: Any])
        #expect(source["path"] as? String == fixture.folder("100") && source["muted"] as? Bool == false)
        #expect((source["options"] as? [String: Any])?["flip"] as? Bool == true)
        #expect(fixture.model.message?.text == Text.screensaverShowsItem("Океан") && fixture.model.screensaverView.sourceItemID == "100")
    }

    @Test func aWindowsProgramOrAWallpaperThatIsNotHereIsRefusedWithoutAsking() async throws {
        let fixture = try await sevenFixture()
        defer { fixture.sandbox.remove() }
        let folder = try fixture.sandbox.folder("sources/400")
        try Data(#"{"file":"tool.exe","title":"Овцы"}"#.utf8).write(to: folder.appendingPathComponent("project.json"))
        try Data("MZ".utf8).write(to: folder.appendingPathComponent("tool.exe"))
        _ = fixture.world.service.importPaths([folder.path])
        await fixture.model.execute(.reloadLibrary)
        let program = try #require(fixture.model.items.first { $0.kind == .application })
        let before = fixture.agent.actions.count
        await fixture.model.execute(.setScreensaver(.source(itemID: program.id)))
        #expect(fixture.model.message?.text == Text.kindNotPlayable(.application, title: "Овцы") && fixture.agent.actions.count == before)
        await fixture.model.execute(.setScreensaver(.source(itemID: "no-such-key")))
        #expect(fixture.model.message?.isError == true && fixture.agent.actions.count == before)
    }

    @Test func showNowSendsStart() async throws {
        let fixture = try await sevenFixture()
        defer { fixture.sandbox.remove() }
        await fixture.model.execute(.showScreensaver)
        #expect(fixture.agent.actions.last == #"{"action":"start","request":"screensaver"}"#)
        #expect(fixture.model.message?.text == Text.screensaverStarted && fixture.model.screensaverView.state == "Заставка показывается.")
        // A refusal of the agent is said with the meaning of its code.
        fixture.agent.refusedRequests["screensaver"] = ("the screensaver cannot be shown now: locked", "screensaver-blocked")
        await fixture.model.execute(.showScreensaver)
        #expect(fixture.model.message?.text == Text.agentRefusal(code: "screensaver-blocked", words: "the screensaver cannot be shown now: locked"))
    }

    @Test func withoutTheCapabilityTheControlsAreAbsentAndNothingIsSent() async throws {
        let fixture = try await sevenFixture(capabilities: incrementSix)
        defer { fixture.sandbox.remove() }
        let view = fixture.model.screensaverView
        #expect(!view.available && view.reason == Text.screensaverNotInAgent && !view.canShowNow)
        for action: AppModel.Action in [.showScreensaver, .setScreensaver(.enabled(true)), .setScreensaver(.source(itemID: "100"))] {
            await fixture.model.execute(action)
            #expect(fixture.model.message?.text == Text.screensaverNotInAgent)
        }
        #expect(!fixture.agent.actions.contains { $0.contains("screensaver") })
    }

    @Test func theChoicesAreReadAgainWhileASheetWantsThem() async throws {
        let fixture = try await sevenFixture()
        defer { fixture.sandbox.remove() }
        #expect(fixture.model.wallpaperChoices.isEmpty)
        fixture.model.wantsWallpaperChoices = true
        await fixture.model.reloadLibrary(report: false)
        #expect(fixture.model.wallpaperChoices.map(\.id) == ["200", "100", "300"])
        // The grid's filter does not narrow them.
        var filter = LibraryFilter()
        filter.text = "Океан"
        fixture.model.setFilter(filter)
        await fixture.model.waitUntilIdle()
        #expect(fixture.model.items.map(\.id) == ["100"] && fixture.model.wallpaperChoices.count == 3)
        // A wallpaper the grid does not show now is applied from «Мониторы» all the same.
        await fixture.model.execute(AppModel.applyAction(.wallpaper(id: "300"), display: 1))
        #expect(fixture.model.message?.isError == false && fixture.model.displays.first?.wallpaper?.source == fixture.folder("300"))
    }
}
