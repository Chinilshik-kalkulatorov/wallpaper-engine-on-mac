import Foundation
import LibraryKit
import Testing
@testable import DriftglassCore

// 1.1.1 (docs/02-architecture.md, "Increment 13 contract", rules 3 and 4), the window's part: the
// hand-off of `--steam-row-reset`, the panel and its restart, the two settings of
// `steamrow-settings.json`, the keeper's service in «Настройки → Общее», at the start and in
// «Удалить…». The service and the row helper are scripted, the Steam client is a FlagBox and files
// of a fake Steam tree with invented values; nothing starts the real helper, nothing is loaded into
// launchd, no address is opened and nothing asks Steam to close.

/// The keeper's service in memory: it records the actions and answers each with a scripted report.
final class FakeRowService: SteamRowServiceRunning, @unchecked Sendable {
    private let lock = NSLock()
    private var log: [SteamRowServiceAction] = []
    private var answers: [SteamRowServiceAction: SteamRowServiceOutcome] = [:]
    let label = "local.driftglass.steamrow.test-window"

    var calls: [SteamRowServiceAction] { lock.withLock { log } }

    static func json(action: String, label: String, result: String, loaded: Bool, pid: Int32?, detail: String? = nil, present: Bool = true) -> String {
        """
        {"action":"\(action)","description":"/invented/support/launchd/\(label).plist","descriptionPresent":\(present),"detail":\(detail.map { "\"\($0)\"" } ?? "null"),\
        "label":"\(label)","loaded":\(loaded),"loginCopy":\(present),"loginCopyPath":"/invented/LaunchAgents/\(label).plist","pid":\(pid.map(String.init) ?? "null"),\
        "program":\(loaded ? "\"/invented/driftglass-steamrow\"" : "null"),"result":"\(result)","settings":{"keep":true,"onReset":"ask"}}
        """
    }

    func answer(_ action: SteamRowServiceAction, result: String, loaded: Bool, pid: Int32? = nil, detail: String? = nil, present: Bool = true) {
        let outcome = SteamRowServiceOutcome.parse(output: Self.json(action: action.rawValue, label: label, result: result, loaded: loaded, pid: pid,
                                                                     detail: detail, present: present))
        lock.withLock { answers[action] = outcome }
    }

    /// The usual answers: install «installed», remove «removed», status running with process 4321.
    func scriptHealthy() {
        answer(.install, result: "installed", loaded: true, pid: 4321)
        answer(.remove, result: "removed", loaded: false, present: false)
        answer(.status, result: "ok", loaded: true, pid: 4321)
    }

    func run(_ action: SteamRowServiceAction) -> SteamRowServiceOutcome {
        lock.withLock {
            log.append(action)
            return answers[action] ?? .unreadable("no answer was scripted")
        }
    }
}

/// Records the command lines a `ProcessSteamRowService` would run, and answers with a script.
final class RecordingRunner: CommandRunning, @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [[String]] = []
    var answer = CommandResult(status: 0, output: "")

    var recorded: [[String]] { lock.withLock { lines } }

    func run(_ executable: String, _ arguments: [String]) -> CommandResult {
        lock.withLock {
            lines.append([executable] + arguments)
            return answer
        }
    }
}

extension LibraryWorld {
    /// The client's content log, CR LF as the client writes it (invented app ids).
    func writeContentLog(_ lines: [String]) throws {
        try sandbox.file("steam/logs/content_log.txt", lines.map { "[2030-01-02 03:04:05] \($0)" }.joined(separator: "\r\n") + "\r\n")
    }
}

@MainActor
private func rowFixture(service: FakeRowService? = FakeRowService(), helper: FakeRowHelper = FakeRowHelper()) throws -> (ModelFixture, FakeRowHelper, FakeRowService?) {
    let fixture = try ModelFixture()
    try fixture.world.writeRow()
    try fixture.world.writeClientManifest(listed: [], installed: [])
    service?.scriptHealthy()
    fixture.model.steamRowService = service
    fixture.model.steamRowHelper = helper
    fixture.model.steamExitPoll = 0.01
    fixture.model.rowPanelLinger = 0.01
    // The recorded opener stands in for Steam: asked to exit, the client "ends".
    let recorder = fixture.recorder
    let running = fixture.world.steamRunning
    fixture.model.openAddress = { address in
        recorder.opened.append(address)
        if address.absoluteString == SteamClientAddresses.exit { running.value = false }
        return true
    }
    return (fixture, helper, service)
}

@Suite struct SteamRowResetLaunchTests {
    @Test func theKeepersArgumentIsReadAndHandedOverLikeShow() {
        #expect(LaunchRequest.steamRowResetArgument == "--steam-row-reset")
        let request = LaunchRequest.parse(["-psn_0_1", "--steam-row-reset"])
        #expect(request.steamRowReset && request.show == nil && !request.quitWindow)
        #expect(request.handOver == ["steam-row-reset": "1"])
        #expect(LaunchRequest.received(request.handOver) == request)
        #expect(!LaunchRequest.parse(["--steam-row"]).steamRowReset)
        #expect(!LaunchRequest.received(["steam-row-reset": "0"]).steamRowReset)
        // With a place: both go over.
        let both = LaunchRequest.parse(["--show", "settings", "--steam-row-reset"])
        #expect(LaunchRequest.received(both.handOver) == LaunchRequest(show: .settings, steamRowReset: true))
    }
}

@Suite struct SteamRowServiceClientTests {
    @Test func theServiceIsRunWithItsVerbAndJSONAndOnlyItsOwnArguments() throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        // An executable that is never started: the runner records instead.
        let helper = try sandbox.file("Driftglass.app/Contents/Helpers/driftglass-steamrow", "#!/bin/sh\nexit 9\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: helper.path)
        let runner = RecordingRunner()
        runner.answer = CommandResult(status: 0, output: "a line\n" + FakeRowService.json(action: "status", label: "local.driftglass.steamrow", result: "ok", loaded: true, pid: 77))
        let service = ProcessSteamRowService(path: helper.path, runner: runner)
        let outcome = service.run(.status)
        #expect(runner.recorded == [[helper.path, "service", "status", "--json"]])
        #expect(outcome.report?.result == .ok && outcome.report?.pid == 77 && outcome.report?.settings == SteamRowSettings())
        let test = ProcessSteamRowService(path: helper.path, extraArguments: ["--label", "local.driftglass.steamrow.test-a"], runner: runner)
        #expect(test.arguments(.install) == ["service", "install", "--json", "--label", "local.driftglass.steamrow.test-a"])
        runner.answer = CommandResult(status: 1, output: "garbage")
        #expect(service.run(.remove) == .unreadable("garbage"))
        runner.answer = CommandResult(status: 0, output: "", timedOut: true)
        #expect(service.run(.install) == .unreadable(Text.steamRowServiceTimedOut))
        // No helper there: nothing is run.
        let missing = ProcessSteamRowService(path: sandbox.root.appendingPathComponent("nothing").path, runner: runner)
        let before = runner.recorded.count
        #expect(missing.run(.install) == .unreadable(Text.steamRowHelperMissing) && runner.recorded.count == before)
    }

    @Test func theServiceLineSaysWhatTheReportSays() {
        func report(_ result: String, loaded: Bool, pid: Int32?, present: Bool = true, detail: String? = nil) -> SteamRowServiceReport {
            SteamRowServiceOutcome.parse(output: FakeRowService.json(action: "status", label: "l", result: result, loaded: loaded, pid: pid,
                                                                    detail: detail, present: present)).report!
        }
        #expect(Text.steamRowServiceState(report("ok", loaded: true, pid: 12)) == "Служба кнопки «ЗАПУСТИТЬ» работает (процесс 12).")
        #expect(Text.steamRowServiceState(report("ok", loaded: true, pid: nil)) == "Служба кнопки «ЗАПУСТИТЬ» загружена, но сейчас не работает.")
        #expect(Text.steamRowServiceState(report("ok", loaded: false, pid: nil)) == "Служба кнопки «ЗАПУСТИТЬ» не запущена (её файлы есть).")
        #expect(Text.steamRowServiceState(report("ok", loaded: false, pid: nil, present: false)) == "Служба кнопки «ЗАПУСТИТЬ» не установлена.")
        #expect(Text.steamRowServiceState(report("failed", loaded: false, pid: nil, present: false, detail: "bootstrap: 5"))
            == "Служба кнопки «ЗАПУСТИТЬ» не установлена. Ошибка: bootstrap: 5.")
    }
}

@Suite @MainActor struct SteamRowSettingsTests {
    @Test func generalShowsTheRowTheServiceTheSwitchAndTheChoiceInTheContractsWords() async throws {
        let (fixture, _, _) = try rowFixture()
        defer { fixture.sandbox.remove() }
        await fixture.model.start(startAgent: false)
        await look(fixture.model)
        await fixture.model.perform(.settingsOpened).value
        let view = fixture.model.settingsWindowView
        let keeper = try #require(view.section("steamRow"))
        #expect(keeper.title == "Кнопка «ЗАПУСТИТЬ» в Steam")
        #expect(keeper.rows.map(\.label) == ["Возвращать кнопку «ЗАПУСТИТЬ» в Steam", "Когда Steam убирает кнопку «ЗАПУСТИТЬ»"])
        guard case .choice(let choices) = keeper.rows[1].control else {
            Issue.record("the reset choice is no pop-up")
            return
        }
        #expect(choices.map(\.title) == ["Спросить", "Перезапускать Steam сразу", "Ничего не делать"] && choices.map(\.value) == ["ask", "restart", "nothing"])
        #expect(keeper.rows[0].value == .bool(true) && keeper.rows[1].value == .string("ask"))
        // The row's state and the service's, in «Steam».
        let steam = try #require(view.section("steam"))
        #expect(steam.lines == fixture.model.steamRowLines + ["Служба кнопки «ЗАПУСТИТЬ» работает (процесс 4321)."])
        #expect(view.steamLines == fixture.model.steamRowLines && view.steamServiceLine == steam.lines.last)
        // The order of «Общее»: the keeper's section right after «Steam».
        let ids = view.general.map(\.id)
        #expect(ids.firstIndex(of: "steamRow") == ids.firstIndex(of: "steam").map { $0 + 1 })
        // Without a service (a build outside /Applications): said, nothing asked.
        fixture.model.steamRowService = nil
        #expect(fixture.model.settingsWindowView.steamServiceLine == Text.steamRowServiceNotManaged)
    }

    @Test func theSwitchWritesTheFileThenRemovesOrInstallsTheService() async throws {
        let (fixture, _, service) = try rowFixture()
        defer { fixture.sandbox.remove() }
        let support = fixture.sandbox.paths.supportDirectory
        #expect(!FileManager.default.fileExists(atPath: SteamRowSettings.file(in: support).path))
        await fixture.model.perform(.setSteamRowKeep(false)).value
        #expect(SteamRowSettings.read(supportDirectory: support) == SteamRowSettings(keep: false, onReset: .ask))
        #expect(service?.calls == [.remove] && fixture.model.message?.text == "Служба кнопки «ЗАПУСТИТЬ» остановлена и удалена.")
        #expect(String(decoding: try Data(contentsOf: SteamRowSettings.file(in: support)), as: UTF8.self) == "{\"keep\":false,\"onReset\":\"ask\"}\n")
        await fixture.model.perform(.setSteamRowKeep(true)).value
        #expect(SteamRowSettings.read(supportDirectory: support).keep && service?.calls == [.remove, .install])
        #expect(fixture.model.steamRowServiceLine == "Служба кнопки «ЗАПУСТИТЬ» работает (процесс 4321).")
        // A failing install is said in plain Russian, with the helper's words.
        service?.answer(.install, result: "failed", loaded: false, detail: "launchctl bootstrap: 5: Input/output error")
        await fixture.model.perform(.setSteamRowKeep(true)).value
        #expect(fixture.model.message?.isError == true
            && fixture.model.message?.text == "Службу кнопки «ЗАПУСТИТЬ» запустить не удалось: launchctl bootstrap: 5: Input/output error.")
        // The choice.
        await fixture.model.perform(.setSteamRowOnReset("restart")).value
        #expect(SteamRowSettings.read(supportDirectory: support) == SteamRowSettings(keep: true, onReset: .restart))
        #expect(fixture.model.message?.text == "Когда Steam убирает кнопку «ЗАПУСТИТЬ»: «Перезапускать Steam сразу».")
        await fixture.model.perform(.setSteamRowOnReset("sometimes")).value
        #expect(fixture.model.message?.isError == true && SteamRowSettings.read(supportDirectory: support).onReset == .restart)
        // Without a service only the file changes, and that is said.
        fixture.model.steamRowService = nil
        let calls = service?.calls.count
        await fixture.model.perform(.setSteamRowKeep(false)).value
        #expect(service?.calls.count == calls && !SteamRowSettings.read(supportDirectory: support).keep && fixture.model.message?.text == Text.steamRowKeepOffNoService)
    }

    @Test func cancelOfSettingsPutsTheKeepersSettingsBack() async throws {
        let (fixture, _, service) = try rowFixture()
        defer { fixture.sandbox.remove() }
        await fixture.model.start(startAgent: false)
        await fixture.model.perform(.settingsOpened).value
        fixture.model.perform(.setSteamRowKeep(false))
        fixture.model.perform(.setSteamRowOnReset("nothing"))
        await fixture.model.perform(.settingsCancelled).value
        await fixture.model.waitUntilIdle()
        #expect(SteamRowSettings.read(supportDirectory: fixture.sandbox.paths.supportDirectory) == SteamRowSettings())
        #expect(service?.calls.filter { $0 != .status } == [.remove, .install])
    }

    @Test func theStartEnsuresTheServiceOnlyWithTheSettingOnAndTheRowInstalled() async throws {
        let (fixture, _, service) = try rowFixture()
        defer { fixture.sandbox.remove() }
        await fixture.model.start(startAgent: false)
        // Before a look at the Steam folders the row is not known: nothing is installed.
        await fixture.model.perform(.ensureSteamRowService).value
        #expect(service?.calls == [.status])
        await look(fixture.model)
        await fixture.model.perform(.ensureSteamRowService).value
        #expect(service?.calls == [.status, .install] && fixture.model.message?.text != "Служба кнопки «ЗАПУСТИТЬ» запущена: она вернёт кнопку, когда Steam будет закрыт.")
        // The setting off: only asked.
        try SteamRowSettings(keep: false).write(supportDirectory: fixture.sandbox.paths.supportDirectory)
        await fixture.model.perform(.ensureSteamRowService).value
        #expect(service?.calls == [.status, .install, .status])
        // A build that does not manage the service: nothing at all.
        fixture.model.steamRowService = nil
        try SteamRowSettings().write(supportDirectory: fixture.sandbox.paths.supportDirectory)
        await fixture.model.perform(.ensureSteamRowService).value
        #expect(service?.calls.count == 3)
    }

    @Test func aRowThatIsNotInstalledGetsNoService() async throws {
        let (fixture, _, service) = try rowFixture()
        defer { fixture.sandbox.remove() }
        try fixture.world.writeRow(stateFlags: 2)
        await fixture.model.start(startAgent: false)
        await look(fixture.model)
        await fixture.model.perform(.ensureSteamRowService).value
        #expect(service?.calls == [.status])
    }
}

@Suite @MainActor struct RowResetPanelTests {
    @Test func askShowsTheQuestionAndNotNowClosesWithoutTouchingAnything() async throws {
        let (fixture, helper, _) = try rowFixture()
        defer { fixture.sandbox.remove() }
        fixture.world.steamRunning.value = true
        var closed = 0
        fixture.model.onRowPanelClosed = { closed += 1 }
        await fixture.model.perform(.steamRowReset(processForPanel: true)).value
        let panel = try #require(fixture.model.rowPanel)
        #expect(panel.stage == .question && panel.standalone && panel.busyNote == nil && !panel.dontAskAgain)
        #expect(panel.text == "Steam обновил данные Wallpaper Engine и убрал кнопку «ЗАПУСТИТЬ». Чтобы вернуть её, нужно перезапустить Steam.")
        #expect(Text.rowResetDontAsk == "Больше не спрашивать: перезапускать Steam сразу" && Text.buttonRestartSteam == "Перезапустить Steam"
            && Text.rowResetNotNow == "Не сейчас")
        // A second word of the keeper while the panel is open changes nothing.
        await fixture.model.perform(.steamRowReset(processForPanel: false)).value
        #expect(fixture.model.rowPanel == panel)
        fixture.model.closeRowPanel()
        #expect(fixture.model.rowPanel == nil && closed == 1 && helper.calls.isEmpty && fixture.recorder.opened.isEmpty)
    }

    @Test func nothingMeansNoPanel() async throws {
        let (fixture, helper, _) = try rowFixture()
        defer { fixture.sandbox.remove() }
        try SteamRowSettings(keep: true, onReset: .nothing).write(supportDirectory: fixture.sandbox.paths.supportDirectory)
        await fixture.model.perform(.steamRowReset(processForPanel: false)).value
        #expect(fixture.model.rowPanel == nil && helper.calls.isEmpty && fixture.recorder.opened.isEmpty)
    }

    @Test func theRestartShowsItsStepsAcceptsAlreadyAndReadsTheResultBack() async throws {
        let (fixture, helper, _) = try rowFixture()
        defer { fixture.sandbox.remove() }
        fixture.world.steamRunning.value = true
        // The keeper patched first (within 2 s of the client's end): the window's patch says «already».
        helper.answer(.patch, patched: true, result: "already")
        helper.answer(.status, patched: true, result: "ok")
        var started = 0
        fixture.model.startSteam = {
            started += 1
            return true
        }
        await fixture.model.start(startAgent: false)
        await fixture.model.perform(.steamRowReset(processForPanel: false)).value
        fixture.model.setRowPanelDontAsk(true)
        await fixture.model.perform(.rowPanelRestart).value
        let panel = try #require(fixture.model.rowPanel)
        #expect(panel.stage == .finished && !panel.resultIsError && panel.steps.map(\.state) == [.done, .done, .done])
        #expect(panel.steps.map(\.title) == ["Steam закрывается…", "Кнопка возвращена", "Steam запускается…"])
        #expect(panel.result == "Кнопка «ЗАПУСТИТЬ» возвращена (изменение 40000001): служба успела раньше окна. Steam запускается.")
        #expect(fixture.recorder.opened.map(\.absoluteString) == ["steam://exit"] && helper.calls == [.patch, .status] && started == 1)
        // «Больше не спрашивать» made the choice «Перезапускать Steam сразу».
        #expect(SteamRowSettings.read(supportDirectory: fixture.sandbox.paths.supportDirectory).onReset == .restart)
        // A panel of the window stays until «Закрыть».
        fixture.model.closeRowPanel()
        #expect(fixture.model.rowPanel == nil && fixture.model.steamRestart == nil && !fixture.model.isBusy)
    }

    @Test func restartAtOnceUnlessTheContentLogSaysSomethingRuns() async throws {
        let (fixture, helper, _) = try rowFixture()
        defer { fixture.sandbox.remove() }
        try SteamRowSettings(keep: true, onReset: .restart).write(supportDirectory: fixture.sandbox.paths.supportDirectory)
        helper.answer(.patch, patched: true, result: "patched")
        helper.answer(.status, patched: true, result: "ok")
        fixture.model.startSteam = { true }
        // An invented game runs: the panel asks, and says why.
        try fixture.world.writeContentLog(["AppID 7654321 state changed : Fully Installed,App Running,", "AppID 431960 state changed : Fully Installed,"])
        fixture.world.steamRunning.value = true
        await fixture.model.perform(.steamRowReset(processForPanel: false)).value
        var panel = try #require(fixture.model.rowPanel)
        #expect(panel.stage == .question && panel.busyNote == "Сейчас в Steam запущено или обновляется: AppID 7654321. Перезапуск Steam это прервёт, поэтому окно спрашивает.")
        #expect(helper.calls.isEmpty && fixture.recorder.opened.isEmpty)
        fixture.model.closeRowPanel()
        // 1.1.1 touch-up: Wallpaper Engine itself does not count any more. While the wallpapers
        // play Steam lists it as running (the keeper's attach); the restart leaves them playing
        // (its «Terminating» stops nothing) and the keeper waits for its own updates before it
        // tells the window. So the restart goes at once, with the panel's steps.
        try fixture.world.writeContentLog(["AppID 7654321 state changed : Fully Installed,", "AppID 431960 state changed : Fully Installed,App Running,"])
        await fixture.model.perform(.steamRowReset(processForPanel: false)).value
        panel = try #require(fixture.model.rowPanel)
        #expect(panel.stage == .finished && !panel.resultIsError && panel.busyNote == nil && helper.calls == [.patch, .status]
            && fixture.recorder.opened.count == 1)
        // The marker of the program's own restart was there during it and is gone afterwards.
        #expect(!fixture.model.steamRestartUnderWay)
    }

    @Test func aClientThatStaysGetsCloseSteamOnHisClickOnly() async throws {
        let (fixture, helper, _) = try rowFixture()
        defer { fixture.sandbox.remove() }
        helper.answer(.patch, patched: true, result: "patched")
        helper.answer(.status, patched: true, result: "ok")
        fixture.model.steamExitTimeout = 0.05
        fixture.model.startSteam = { true }
        let running = fixture.world.steamRunning
        running.value = true
        // `steam://exit` is "opened", but this client stays.
        let recorder = fixture.recorder
        fixture.model.openAddress = { address in
            recorder.opened.append(address)
            return true
        }
        var terminations = 0
        fixture.model.terminateSteam = {
            terminations += 1
            running.value = false
            return true
        }
        await fixture.model.perform(.steamRowReset(processForPanel: false)).value
        let restart = fixture.model.perform(.rowPanelRestart)
        for _ in 0..<200 where fixture.model.rowPanel?.offersCloseSteam != true { try await Task.sleep(nanoseconds: 10_000_000) }
        var panel = try #require(fixture.model.rowPanel)
        #expect(panel.offersCloseSteam && panel.stage == .running && panel.note == Text.rowResetNotQuit(seconds: 0) && terminations == 0 && helper.calls.isEmpty)
        // Nothing closes Steam by itself: still waiting a while later.
        try await Task.sleep(nanoseconds: 100_000_000)
        #expect(fixture.model.rowPanel?.stage == .running && terminations == 0)
        fixture.model.rowPanelCloseSteam()
        await restart.value
        panel = try #require(fixture.model.rowPanel)
        #expect(terminations == 1 && panel.stage == .finished && !panel.resultIsError && helper.calls == [.patch, .status])
    }

    @Test func cancelWhileWaitingTouchesNothing() async throws {
        let (fixture, helper, _) = try rowFixture()
        defer { fixture.sandbox.remove() }
        fixture.model.steamExitTimeout = 0.02
        var started = 0
        fixture.model.startSteam = {
            started += 1
            return true
        }
        fixture.world.steamRunning.value = true
        fixture.model.openAddress = { _ in true }
        await fixture.model.perform(.steamRowReset(processForPanel: false)).value
        let restart = fixture.model.perform(.rowPanelRestart)
        for _ in 0..<200 where fixture.model.rowPanel?.offersCloseSteam != true { try await Task.sleep(nanoseconds: 10_000_000) }
        fixture.model.cancelRowPanelRestart()
        await restart.value
        let panel = try #require(fixture.model.rowPanel)
        #expect(panel.stage == .finished && panel.resultIsError && panel.result == Text.rowResetCancelled && panel.steps[0].state == .failed)
        #expect(helper.calls.isEmpty && started == 0 && fixture.model.message?.text == Text.rowResetCancelled)
    }

    @Test func aStatusThatDisagreesIsSaidAndSteamStartsAllTheSame() async throws {
        let (fixture, helper, _) = try rowFixture()
        defer { fixture.sandbox.remove() }
        helper.answer(.patch, patched: true, result: "patched")
        helper.answer(.status, patched: false, result: "ok")
        var started = 0
        fixture.model.startSteam = {
            started += 1
            return true
        }
        await fixture.model.perform(.steamRowReset(processForPanel: false)).value
        await fixture.model.perform(.rowPanelRestart).value
        let panel = try #require(fixture.model.rowPanel)
        #expect(panel.stage == .finished && panel.resultIsError && panel.steps.map(\.state) == [.done, .failed, .done] && started == 1)
        #expect(panel.result?.hasPrefix("Кнопку «ЗАПУСТИТЬ» включить не удалось: проверка после записи показывает, что кнопки нет") == true
            && panel.result?.hasSuffix(Text.rowResetSteamStarting) == true)
        // A helper that is missing: said before anything is asked of Steam.
        fixture.model.closeRowPanel()
        fixture.model.steamRowHelper = nil
        await fixture.model.perform(.steamRowReset(processForPanel: false)).value
        await fixture.model.perform(.rowPanelRestart).value
        #expect(fixture.model.rowPanel?.result == Text.steamRowHelperMissing && fixture.model.rowPanel?.resultIsError == true && started == 1)
    }

    @Test func aProcessStartedForThePanelEndsWhenTheRestartWentWell() async throws {
        let (fixture, helper, _) = try rowFixture()
        defer { fixture.sandbox.remove() }
        helper.answer(.patch, patched: true, result: "patched")
        helper.answer(.status, patched: true, result: "ok")
        fixture.model.startSteam = { true }
        fixture.model.lookAfterRestart = false
        var closed = 0
        fixture.model.onRowPanelClosed = { closed += 1 }
        await fixture.model.perform(.steamRowReset(processForPanel: true)).value
        await fixture.model.perform(.rowPanelRestart).value
        #expect(fixture.model.rowPanel == nil && closed == 1)
    }
}

/// The review of 1.1.1: a restart that sent `steam://exit` always ends with Steam started again
/// when the client ends (no «Отмена» or close button before the 60 s offer, a watch after «Отмена»,
/// a quit held until the restart has finished), and no event of the keeper is dropped unseen.
@Suite @MainActor struct RowResetReviewTests {
    /// A Steam client that stays after `steam://exit` until the test lets it end.
    private func stayingClient(_ fixture: ModelFixture) -> FlagBox {
        let running = fixture.world.steamRunning
        running.value = true
        let recorder = fixture.recorder
        fixture.model.openAddress = { address in
            recorder.opened.append(address)
            return true
        }
        return running
    }

    private func waitFor(_ condition: () -> Bool) async throws {
        for _ in 0..<500 where !condition() { try await Task.sleep(nanoseconds: 10_000_000) }
    }

    @Test func cancelAndTheCloseButtonDoNothingBeforeTheOfferAndSteamIsStartedAgain() async throws {
        let (fixture, helper, _) = try rowFixture()
        defer { fixture.sandbox.remove() }
        helper.answer(.patch, patched: true, result: "patched")
        helper.answer(.status, patched: true, result: "ok")
        fixture.model.steamExitTimeout = 30
        var started = 0
        fixture.model.startSteam = {
            started += 1
            return true
        }
        let running = stayingClient(fixture)
        await fixture.model.perform(.steamRowReset(processForPanel: false)).value
        let restart = fixture.model.perform(.rowPanelRestart)
        try await waitFor { !fixture.recorder.opened.isEmpty }
        #expect(fixture.recorder.opened.map(\.absoluteString) == ["steam://exit"] && fixture.model.rowPanel?.offersCloseSteam == false)
        // «Отмена» is not offered yet and the panel's close button does nothing: Steam is quitting.
        fixture.model.cancelRowPanelRestart()
        fixture.model.closeRowPanel()
        #expect(!fixture.model.rowRestartCancelled && fixture.model.rowPanel?.stage == .running)
        try await Task.sleep(nanoseconds: 50_000_000)
        // The client ends a few seconds after the click: the restart goes on and Steam starts again.
        running.value = false
        await restart.value
        let panel = try #require(fixture.model.rowPanel)
        #expect(panel.stage == .finished && !panel.resultIsError && helper.calls == [.patch, .status] && started == 1)
    }

    @Test func cancelAfterTheOfferWatchesOnAndAClientThatEndsIsStartedAgainOnce() async throws {
        let (fixture, helper, _) = try rowFixture()
        defer { fixture.sandbox.remove() }
        helper.answer(.patch, patched: true, result: "patched")
        helper.answer(.status, patched: true, result: "ok")
        fixture.model.steamExitTimeout = 1
        var started = 0
        fixture.model.startSteam = {
            started += 1
            return true
        }
        let running = stayingClient(fixture)
        await fixture.model.perform(.steamRowReset(processForPanel: false)).value
        let restart = fixture.model.perform(.rowPanelRestart)
        try await waitFor { fixture.model.rowPanel?.offersCloseSteam == true }
        fixture.model.cancelRowPanelRestart()
        try await waitFor { fixture.model.rowPanel?.note == Text.rowResetCancelWatching(seconds: 1) }
        let watching = try #require(fixture.model.rowPanel)
        #expect(watching.stage == .running && !watching.offersCloseSteam && helper.calls.isEmpty && started == 0)
        #expect(watching.note?.contains("Steam не закрылся") != true)
        // Steam closes after all, within the watch: the patch, the read-back, Steam started once.
        running.value = false
        await restart.value
        let panel = try #require(fixture.model.rowPanel)
        #expect(panel.stage == .finished && !panel.resultIsError && helper.calls == [.patch, .status] && started == 1)
        #expect(panel.steps.map(\.state) == [.done, .done, .done])
    }

    @Test func theCancelledTextSaysSteamWasAskedToQuitNotThatItDidNot() {
        #expect(Text.rowResetCancelled.contains("Steam получил просьбу закрыться") && !Text.rowResetCancelled.contains("Steam не закрылся,"))
    }

    @Test func aQuitDuringTheStatusBarRestartIsHeldUntilSteamHasBeenStarted() async throws {
        let (fixture, helper, _) = try rowFixture()
        defer { fixture.sandbox.remove() }
        helper.answer(.patch, patched: true, result: "patched")
        fixture.model.steamExitTimeout = 30
        var events: [String] = []
        fixture.model.startSteam = {
            events.append("start")
            return true
        }
        fixture.model.onQuitReady = { events.append("quit") }
        let running = stayingClient(fixture)
        let restart = fixture.model.perform(.restartSteam)
        try await waitFor { !fixture.recorder.opened.isEmpty }
        // Steam's «ЗАКРЫТЬ» of Wallpaper Engine (caused by `steam://exit`) asks the window to end.
        #expect(fixture.model.answerQuit() == .afterSteamRestart && fixture.model.quitHeldForRestart)
        #expect(fixture.model.message?.text == Text.quitWaitsForSteamRestart)
        // A second request goes through, as for file work.
        #expect(fixture.model.answerQuit() == .now)
        #expect(events.isEmpty)
        running.value = false
        await restart.value
        #expect(events == ["start", "quit"] && !fixture.model.quitHeldForRestart && helper.calls == [.patch])
        // Without a restart nothing is held.
        #expect(fixture.model.answerQuit() == .now)
    }

    @Test func aQuitDuringThePanelsRestartWaitsForThePanel() async throws {
        let (fixture, helper, _) = try rowFixture()
        defer { fixture.sandbox.remove() }
        helper.answer(.patch, patched: true, result: "patched")
        helper.answer(.status, patched: false, result: "ok")
        fixture.model.steamExitTimeout = 30
        var events: [String] = []
        fixture.model.startSteam = {
            events.append("start")
            return true
        }
        fixture.model.onQuitReady = { events.append("quit") }
        fixture.model.onRowPanelClosed = { events.append("closed") }
        let running = stayingClient(fixture)
        await fixture.model.perform(.steamRowReset(processForPanel: false)).value
        let restart = fixture.model.perform(.rowPanelRestart)
        try await waitFor { !fixture.recorder.opened.isEmpty }
        #expect(fixture.model.answerQuit() == .afterSteamRestart)
        running.value = false
        await restart.value
        // The read-back disagrees: the result stays on the panel, now one of its own, until «Закрыть».
        let panel = try #require(fixture.model.rowPanel)
        #expect(panel.stage == .finished && panel.resultIsError && panel.standalone && fixture.model.quitAfterRowPanel)
        #expect(events == ["start"])
        fixture.model.closeRowPanel()
        #expect(events == ["start", "closed", "quit"] && !fixture.model.quitAfterRowPanel)

        // A restart that went well: the panel closes by itself after its moment, then the quit goes on.
        events = []
        helper.answer(.status, patched: true, result: "ok")
        running.value = true
        fixture.recorder.opened = []
        await fixture.model.perform(.steamRowReset(processForPanel: false)).value
        let second = fixture.model.perform(.rowPanelRestart)
        try await waitFor { !fixture.recorder.opened.isEmpty }
        #expect(fixture.model.answerQuit() == .afterSteamRestart)
        running.value = false
        await second.value
        #expect(fixture.model.rowPanel == nil && events == ["start", "closed", "quit"])
    }

    @Test func aReopenWithdrawsTheHeldQuit() async throws {
        let (fixture, helper, _) = try rowFixture()
        defer { fixture.sandbox.remove() }
        helper.answer(.patch, patched: true, result: "patched")
        fixture.model.steamExitTimeout = 30
        var quits = 0
        fixture.model.startSteam = { true }
        fixture.model.onQuitReady = { quits += 1 }
        let running = stayingClient(fixture)
        let restart = fixture.model.perform(.restartSteam)
        try await waitFor { !fixture.recorder.opened.isEmpty }
        #expect(fixture.model.answerQuit() == .afterSteamRestart)
        fixture.model.withdrawQuitHeldForRestart()
        running.value = false
        await restart.value
        #expect(quits == 0 && !fixture.model.quitHeldForRestart)
    }

    @Test func aLaterResetReplacesAFinishedPanelAndIsNeverDroppedUnseen() async throws {
        let (fixture, helper, _) = try rowFixture()
        defer { fixture.sandbox.remove() }
        helper.answer(.patch, patched: true, result: "patched")
        helper.answer(.status, patched: true, result: "ok")
        fixture.model.startSteam = { true }
        fixture.world.steamRunning.value = true
        #expect(fixture.model.rowResetArrival == .new)
        await fixture.model.perform(.steamRowReset(processForPanel: false)).value
        #expect(fixture.model.rowResetArrival == .alreadyAsking)
        await fixture.model.perform(.rowPanelRestart).value
        #expect(fixture.model.rowPanel?.stage == .finished && fixture.model.rowResetArrival == .replacesFinished)
        // The client runs again and Steam took a newer record: a new question replaces the result.
        fixture.world.steamRunning.value = true
        var closed = 0
        fixture.model.onRowPanelClosed = { closed += 1 }
        await fixture.model.perform(.steamRowReset(processForPanel: false)).value
        let panel = try #require(fixture.model.rowPanel)
        #expect(panel.stage == .question && panel.result == nil && panel.steps.allSatisfy { $0.state == .waiting } && closed == 0)
        // While a restart runs the event is not needed, and that is visible to the window.
        let running = stayingClient(fixture)
        fixture.model.steamExitTimeout = 30
        let restart = fixture.model.perform(.rowPanelRestart)
        try await waitFor { fixture.model.steamRestart != nil }
        #expect(fixture.model.rowResetArrival == .restartRunning)
        await fixture.model.perform(.steamRowReset(processForPanel: false)).value
        #expect(fixture.model.rowPanel?.stage == .running)
        running.value = false
        await restart.value
    }

    @Test func theReviewedWordsOfTheResultAndTheUninstallSheet() {
        #expect(Text.rowResetDone(change: 40000002, keeperFirst: false) == "Кнопка «ЗАПУСТИТЬ» возвращена (изменение 40000002).")
        let unloaded = Text.uninstallServiceLine("local.driftglass.steamrow", loaded: false)
        #expect(unloaded.contains("сейчас не загружена: её описание в папке launchd и копия для входа в систему будут удалены.") && !unloaded.contains("будет остановлена"))
        let loaded = Text.uninstallServiceLine("local.driftglass.steamrow", loaded: true)
        #expect(loaded.contains("(local.driftglass.steamrow): она будет остановлена") && !loaded.contains("не загружена"))
    }
}

@Suite @MainActor struct RowServiceUninstallTests {
    @Test func theServiceGoesFirstAndTheSheetSaysSo() async throws {
        let world = try UninstallWorld()
        defer { world.sandbox.remove() }
        let service = FakeRowService()
        service.scriptHealthy()
        var target = world.target()
        target.rowService = service
        // The keeper's files in the folder are the application's.
        for file in [world.paths.steamRowLog, world.paths.steamRowJobLog, world.paths.steamRowSettings, world.paths.steamRowWatchLock] {
            try Data("x\n".utf8).write(to: file)
        }
        try Data("old\n".utf8).write(to: URL(fileURLWithPath: world.paths.steamRowLog.path + ".1"))
        let survey = UninstallSurvey.make(target)
        #expect(survey.serviceManaged && survey.service?.loaded == true && !survey.foreignEntries.contains { $0.name.hasPrefix("steamrow") })
        var state = UninstallState()
        state.survey = survey
        let view = UninstallView.make(state, available: true, fileWork: false)
        #expect(view.goes.first?.text == Text.uninstallServiceLine(service.label, loaded: true) && view.goes.first?.text.hasPrefix("Сначала — служба") == true)
        let report = await Uninstaller.perform(target, includeLibrary: false)
        #expect(report.failure == nil && report.lines.first == Text.uninstallServiceRemoved(service.label) && service.calls == [.status, .remove])
        for file in [world.paths.steamRowLog, world.paths.steamRowJobLog, world.paths.steamRowSettings, world.paths.steamRowWatchLock] {
            #expect(!FileManager.default.fileExists(atPath: file.path), "\(file.lastPathComponent)")
        }
    }

    @Test func aServiceThatCannotBeRemovedStopsEverything() async throws {
        let world = try UninstallWorld()
        defer { world.sandbox.remove() }
        let service = FakeRowService()
        service.answer(.remove, result: "failed", loaded: true, pid: 4321, detail: "bootout: 5")
        var target = world.target()
        target.rowService = service
        let report = await Uninstaller.perform(target, includeLibrary: false)
        #expect(report.failure == Text.uninstallServiceFailed("bootout: 5") && report.lines.isEmpty && !report.unloaded)
        #expect(world.manager.loaded() != nil && FileManager.default.fileExists(atPath: world.paths.agentState.path))
    }
}

/// 1.1.1 touch-up (2026-12-11): the head of the installed details as Wallpaper Engine shows it: the
/// author's name and avatar from the item page, the number of the author's files, the green trophy
/// and the stars, joined with what the library holds (invented values).
@Suite @MainActor struct DetailsHeadTests {
    @Test func theHeadJoinsTheLibraryTheItemPageAndTheAuthorsCount() throws {
        let fixture = try ModelFixture(items: false)
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        let author = "76561199800000055"
        let details = WorkshopDetails(workshopID: "3900000555", author: author, sizeBytes: 1000, tags: ["Anime"], contentRating: "Everyone",
                                      approved: true, starRating: 4.4)
        // Before the item page: what the library holds.
        let before = try #require(model.detailsHead(details))
        #expect(before.authorName == nil && before.authorID == author && before.approved && before.stars == 4)
        #expect(before.authorWorks == nil && before.avatarAddress == nil)
        // The item page and the author's page answered.
        let page = WorkshopItemPage(workshopID: "3900000555", title: "Kelp",
                                    tagGroups: [WorkshopItemPage.TagGroup(name: "Miscellaneous", tags: ["Approved"])],
                                    author: WorkshopItemPage.Author(name: "Brine & Co", steamID: author, profilePath: "id/brine",
                                                                    avatarURL: "https://avatars.example.steamstatic.com/55_medium.jpg"),
                                    ratingStars: 5, ratingCount: 1531)
        model.installedItemPages["3900000555"] = WorkshopItemDetails(page: page, fetchedAt: 0)
        model.workshop.authorCounts[author] = 13
        let after = try #require(model.detailsHead(details))
        #expect(after.authorName == "Brine & Co" && after.avatarAddress == "https://avatars.example.steamstatic.com/55_medium.jpg")
        #expect(after.authorWorks == 13 && after.stars == 5 && after.ratingCount == 1531 && after.approved)
        // A file that is not from the Workshop has no head.
        #expect(model.detailsHead(nil) == nil)
        // The words of the head.
        #expect(Text.subscribedButton == "Вы подписаны" && Text.workshopTag("Approved") == "Рекомендованные")
        #expect(Text.starsTip(nil, count: nil).hasPrefix("Оценок") && Text.starsTip(4, count: 12) == "Оценка в Мастерской: 4 из 5 (12 оценок)")
    }
}
