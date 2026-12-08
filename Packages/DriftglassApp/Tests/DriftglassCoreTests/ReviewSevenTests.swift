import CoreGraphics
import Foundation
import Testing
@testable import DriftglassCore

// The review of increment 7, the window side: each finding that a unit test can hold. The
// minutes typed into «Через» and lost to «Готово» live in the sheet (the Driftglass target);
// their regression test is the self-test step `minutesTypedSteps`, and the pure rule of what
// is sent is here.

@Suite struct ReviewSevenWordingTests {
    @Test func batteryIsWordedAfterTheRuleThatHolds() {
        let status = ScreensaverStatus(enabled: true, blockedBy: "battery")
        func words(_ reasons: Set<String>) -> String { Text.screensaverState(status, context: ScreensaverContext(pauseReasons: reasons)) }
        let lowPower = words(["low-power"])
        #expect(lowPower.contains("режим энергосбережения") && lowPower.contains("«\(Text.ruleLabel(.lowPowerMode))»") && !lowPower.contains("аккумулятор"))
        let battery = words(["battery"])
        #expect(battery.contains("от аккумулятора") && battery.contains("«\(Text.ruleLabel(.onBattery))»") && !battery.contains(Text.ruleLabel(.lowPowerMode)))
        let both = words(["battery", "low-power", "user"])
        #expect(both.contains(Text.ruleLabel(.onBattery)) && both.contains(Text.ruleLabel(.lowPowerMode)))
        // No display says which (none shows a wallpaper): both rules are named as possible, neither is asserted.
        #expect(words([]) == "Не включится: правило питания ставит обои на паузу (работа от аккумулятора или режим энергосбережения).")
    }

    @Test func aMissingWallpaperOfTheScreensaverIsNotCalledCurrent() {
        let item = ScreensaverStatus(enabled: true, source: .item(path: "/lib/items/gone"), blockedBy: "no-wallpaper")
        #expect(Text.screensaverState(item) == "Не включится: файлов обоев, выбранных для заставки, больше нет.")
        let current = ScreensaverStatus(enabled: true, source: .current, blockedBy: "no-wallpaper")
        #expect(Text.screensaverState(current).contains("«\(Text.screensaverCurrent)»"))
    }

    @Test func waitingForInputAndAnUnknownStateAreSaid() {
        let waits = ScreensaverStatus(enabled: true, idleMinutes: 5, waitsForInputForTest: true)
        #expect(Text.screensaverState(waits) == "Заставка включена и ждёт: она появится после следующего движения мыши или нажатия клавиши и 5 мин без действий.")
        // An agent that lists the capability and reports no state: not «включена».
        #expect(Text.screensaverState(ScreensaverStatus()) == Text.screensaverStateUnknown)
        #expect(Text.screensaverState(ScreensaverStatus(enabled: true)) == "Заставка включена.")
    }

    @Test func theProgramThatHoldsTheDisplayIsNamed() {
        var status = ScreensaverStatus(enabled: true, blockedBy: "media")
        status.mediaHeldBy = ["caffeinate"]
        #expect(Text.screensaverState(status) == "Не включится: идёт видео (дисплею не даёт уснуть: caffeinate).")
        status.mediaHeldBy = []
        #expect(Text.screensaverState(status) == "Не включится: идёт видео.")
    }

    @Test func theAgentsNoteAboutWebPagesInSpanIsRussian() {
        let note = "web pages are not stretched across the displays (the layout span): each display shows the page at its own size"
        #expect(Text.rendererNotes([note]) == "Замечания: " + Text.spanWebNote)
        #expect(Text.rendererNotes(["something else"]) == "Замечания: something else")
    }

    @Test func theFieldsOfTheAgentOfIncrementSevenAreRead() throws {
        let line = #"{"ok":true,"state":{"version":2,"screensaver":{"enabled":true,"idleMinutes":10,"source":"current","respectMedia":true,"active":false,"idleSeconds":700,"waitsForInput":true,"mediaHeldBy":["caffeinate",3,""]}}}"#
        let saver = try #require(try AgentReply.parse(line: line).state?.screensaver)
        #expect(saver.waitsForInput == true && saver.mediaHeldBy == ["caffeinate"] && saver.startsIn == nil && saver.blockedBy == nil)
    }
}

@Suite struct ReviewSevenMinutesTests {
    @Test func whatTheFieldSendsWhenItsEditingEnds() {
        // The value the agent has: nothing to send (ending the editing without a change).
        #expect(ScreensaverView.minutesToSend(typed: "10", shown: 10, alreadySent: nil) == nil)
        #expect(ScreensaverView.minutesToSend(typed: " 15 ", shown: 10, alreadySent: nil) == 15)
        // Return in the field sent it; «Готово» ends the same editing again: once only.
        #expect(ScreensaverView.minutesToSend(typed: "15", shown: 10, alreadySent: "15") == nil)
        // Not a whole number: 0, which the model refuses with words.
        #expect(ScreensaverView.minutesToSend(typed: "abc", shown: 10, alreadySent: nil) == 0)
        #expect(ScreensaverView.minutesToSend(typed: "", shown: 10, alreadySent: nil) == 0)
    }
}

@Suite @MainActor struct ReviewSevenModelTests {
    @Test func noDisplayIsNotOneDisplay() async throws {
        let fixture = try await sevenFixture()
        defer { fixture.sandbox.remove() }
        fixture.agent.reportsNoDisplays = true
        await fixture.model.refresh(includeJob: false)
        let view = fixture.model.monitorsView
        #expect(view.displays.isEmpty && view.arrangementNote == Text.displaysNone && view.singleDisplayNote == nil && view.legend == nil)
    }

    @Test func twoOrMoreDisplaysHaveALegend() async throws {
        let fixture = try await sevenFixture()
        defer { fixture.sandbox.remove() }
        fixture.agent.otherDisplays = [display(2, 1470, 0, 1080, 1920), display(3, -1920, 0, 1920, 1080)]
        await fixture.model.refresh(includeJob: false)
        let view = fixture.model.monitorsView
        let names = view.displays.map(Text.monitorShortName)
        #expect(names.count == 3 && view.legend == "1 — \(names[0]) · 2 — Дисплей 2 · 3 — Дисплей 3")
        #expect(Text.monitorShortName(DisplayInfo(id: 9, name: "  ", pointWidth: nil, pointHeight: nil, playing: false, pauseReasons: [], wallpaper: nil, error: nil))
            == Text.displayNumber(9))
    }

    @Test func showNowIsOffWhileTheAgentWouldRefuseIt() async throws {
        let fixture = try await sevenFixture()
        defer { fixture.sandbox.remove() }
        for block in ["locked", "display-asleep", "system-screen-saver", "no-wallpaper"] {
            fixture.agent.screensaver.enabled = true
            fixture.agent.screensaver.blockedBy = block
            await fixture.model.refresh(includeJob: false)
            let view = fixture.model.screensaverView
            #expect(!view.canShowNow && view.showNowReason == Text.screensaverCannotShow(Text.screensaverBlock(block, status: fixture.model.snapshot?.screensaver)), "\(block)")
        }
        // Only starting by itself is held by these: a start on request is his wish.
        for block in ["disabled", "media", "battery"] {
            fixture.agent.screensaver.blockedBy = block
            await fixture.model.refresh(includeJob: false)
            #expect(fixture.model.screensaverView.canShowNow, "\(block)")
        }
    }

    @Test func theSheetNamesLowPowerModeFromThePauseReasons() async throws {
        let fixture = try await sevenFixture()
        defer { fixture.sandbox.remove() }
        var other = display(2, 1470, 0, 1920, 1080)
        other.pauseReasons = ["low-power"]
        fixture.agent.otherDisplays = [other]
        fixture.agent.screensaver.enabled = true
        fixture.agent.screensaver.blockedBy = "battery"
        await fixture.model.refresh(includeJob: false)
        let state = fixture.model.screensaverView.state
        #expect(state.contains("режим энергосбережения") && !state.contains("аккумулятор"), "\(state)")
    }

    @Test func anUnreadableStateIsNotCalledOn() async throws {
        let fixture = try await sevenFixture()
        defer { fixture.sandbox.remove() }
        fixture.agent.screensaver = ScreensaverStatus()
        await fixture.model.refresh(includeJob: false)
        let view = fixture.model.screensaverView
        #expect(view.available && !view.enabled && view.state == Text.screensaverStateUnknown)
    }
}

@Suite struct ReviewSevenDrawingTests {
    @Test func theDrawingIsAsTallAsTheArrangementNeedsWithinLimits() {
        let width: CGFloat = 572
        // One display of this Mac: wide enough to want more than the most; the most.
        #expect(DisplayArrangement.drawingHeight([display(1, 0, 0, 1470, 956)], width: width, margin: 18) == DisplayArrangement.drawingHeights.upperBound)
        // A wide row of three: less than the most, at least the least.
        let row = [display(1, 0, 0, 1470, 956), display(2, 1470, 0, 2560, 1440), display(3, 4030, 0, 1920, 1080)]
        let rowHeight = DisplayArrangement.drawingHeight(row, width: width, margin: 18)
        #expect(rowHeight >= DisplayArrangement.drawingHeights.lowerBound && rowHeight < DisplayArrangement.drawingHeights.upperBound)
        // Four stacked: the most, and each drawn taller than in the fixed 230 pt of before.
        let stacked = [display(1, 0, 0, 1470, 956), display(2, 0, 956, 1920, 1080), display(3, 0, 2036, 2560, 1440), display(4, 0, 3476, 1920, 1080)]
        let height = DisplayArrangement.drawingHeight(stacked, width: width, margin: 18)
        #expect(height == DisplayArrangement.drawingHeights.upperBound)
        let tall = DisplayArrangement.place(stacked, in: CGSize(width: width, height: height), margin: 18).placed
        let before = DisplayArrangement.place(stacked, in: CGSize(width: width, height: 230), margin: 18).placed
        #expect(zip(tall, before).allSatisfy { $0.rect.height > $1.rect.height * 1.3 })
        #expect(DisplayArrangement.drawingHeight([], width: width) == DisplayArrangement.drawingHeights.lowerBound)
    }
}

extension ScreensaverStatus {
    init(enabled: Bool, idleMinutes: Int, waitsForInputForTest: Bool) {
        self.init(enabled: enabled, idleMinutes: idleMinutes)
        waitsForInput = waitsForInputForTest
    }
}
