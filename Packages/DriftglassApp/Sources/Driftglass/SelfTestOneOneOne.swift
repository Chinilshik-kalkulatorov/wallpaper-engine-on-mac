import AppKit
import DriftglassCore
import LibraryKit

// The self-test steps of 1.1.1 (docs/02-architecture.md, "Increment 13 contract", rules 3 and 4):
// the hand-off of `--steam-row-reset`, the panel (its words, «Не сейчас», the check box, the
// restart with its steps, «already» from the keeper, the result read back, «Закрыть Steam» on the
// click only, «Перезапускать Steam сразу» with and without something running in Steam, «Ничего не
// делать»), «Настройки → Общее» (the row, the service, the switch, the choice, the file), the
// service at the start, and «Удалить…» taking the service first. Against the contract stand-in of
// the agent, the fake Steam tree of the run (invented values), a scripted row helper and a
// scripted service: nothing is put on screen, no address is opened, the helper is never started,
// no launchd job is made, Steam is never asked to close.
//
//   DRIFTGLASS_SELFTEST_ONLY=v111 Driftglass --selftest <folder>

/// The row helper of these steps: every verb recorded, `patch` and `status` answered from a script.
final class SelfTestScriptedRowHelper: SteamRowHelping, @unchecked Sendable {
    private let lock = NSLock()
    private var log: [SteamRowVerb] = []
    private var patchResult = "patched"
    private var statusPatched = true

    var calls: [SteamRowVerb] { lock.withLock { log } }

    func script(patch: String, statusPatched: Bool) {
        lock.withLock {
            patchResult = patch
            self.statusPatched = statusPatched
        }
    }

    func forget() { lock.withLock { log = [] } }

    func run(_ verb: SteamRowVerb) -> SteamRowOutcome {
        let (patch, patched) = lock.withLock { () -> (String, Bool) in
            log.append(verb)
            return (patchResult, statusPatched)
        }
        let result = verb == .patch ? patch : (verb == .unpatch ? "unpatched" : "ok")
        let isPatched = verb == .status ? patched : verb != .unpatch
        return SteamRowOutcome.parse(output: """
            {"backup":null,"changeNumber":40000002,"detail":null,"installed":true,"launcher":"present","patched":\(isPatched),"result":"\(result)","steamRunning":false}
            """)
    }
}

/// The keeper's service of these steps: every action recorded, answered from a script, nothing run.
final class SelfTestRowService: SteamRowServiceRunning, @unchecked Sendable {
    private let lock = NSLock()
    private var log: [SteamRowServiceAction] = []
    private var failRemove = false
    let label = "local.driftglass.steamrow.test-selftest"

    var calls: [SteamRowServiceAction] { lock.withLock { log } }
    func forget() { lock.withLock { log = [] } }
    func setFailRemove(_ on: Bool) { lock.withLock { failRemove = on } }

    func run(_ action: SteamRowServiceAction) -> SteamRowServiceOutcome {
        let failing = lock.withLock { () -> Bool in
            log.append(action)
            return failRemove
        }
        let result: String
        let loaded: Bool
        switch action {
        case .install: (result, loaded) = ("installed", true)
        case .remove: (result, loaded) = failing ? ("failed", true) : ("removed", false)
        case .status: (result, loaded) = ("ok", true)
        }
        let detail = action == .remove && failing ? "\"bootout: 5: Input/output error\"" : "null"
        return SteamRowServiceOutcome.parse(output: """
            {"action":"\(action.rawValue)","description":"/invented/launchd/\(label).plist","descriptionPresent":\(loaded),"detail":\(detail),\
            "label":"\(label)","loaded":\(loaded),"loginCopy":\(loaded),"loginCopyPath":"/invented/LaunchAgents/\(label).plist","pid":\(loaded ? "5150" : "null"),\
            "program":\(loaded ? "\"/invented/driftglass-steamrow\"" : "null"),"result":"\(result)","settings":{"keep":true,"onReset":"ask"}}
            """)
    }
}

extension SelfTest {
    private static let label111 = "1.1.1: "

    /// The whole of 1.1.1 as its own run.
    func oneOneOneOnly(opened: () -> [URL]) async {
        check("only the steps of 1.1.1 were asked for", true, "\(Self.onlyVariable)=v111: no agent is started, no launchd job is made")
        await model.start(startAgent: false)
        window.render()
        guard let agent = selfTestAgent else {
            check("a stand-in for 1.1.1", false, "the run has no stand-in")
            return
        }
        agent.setStandIn(true)
        await model.refresh(includeJob: false)
        await settle()
        await oneOneOneFlows(agent: agent, opened: opened)
        agent.setStandIn(false)
    }

    private func steam111(_ relative: String) -> URL { SelfTestWorld.steamRoot(paths: delegate.paths).appendingPathComponent(relative) }

    private func writeSteam111(_ relative: String, _ text: String) {
        let url = steam111(relative)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data(text.utf8).write(to: url)
    }

    private func press111(_ control: NSControl) {
        _ = control.sendAction(control.action, to: control.target)
    }

    /// Waits for the panel's restart (it is not waited for by `settle` while it waits for Steam).
    private func waitForPanel(_ condition: @escaping () -> Bool) async -> Bool {
        await waitUntil(seconds: 10, condition)
    }

    func oneOneOneFlows(agent: SelfTestAgent, opened: () -> [URL]) async {
        let label = Self.label111
        let support = delegate.paths.supportDirectory
        let settingsFile = SteamRowSettings.file(in: support)
        let helper = SelfTestScriptedRowHelper()
        let service = SelfTestRowService()
        let helperBefore = model.steamRowHelper
        let openBefore = window.openAddressHandler
        var steamStarts = 0
        var terminations = 0
        var exits = 0
        model.steamRowHelper = helper
        model.steamRowService = service
        model.steamExitPoll = 0.02
        model.rowPanelLinger = 0.05
        model.startSteam = {
            steamStarts += 1
            return true
        }
        // The opener of the run records; asked for `steam://exit`, the stand-in client ends unless
        // a step keeps it.
        var clientStays = false
        window.openAddressHandler = { address in
            if address.absoluteString == SteamClientAddresses.exit {
                exits += 1
                if !clientStays { SelfTestWorld.steamRunning.value = false }
            }
            return openBefore(address)
        }
        model.terminateSteam = {
            terminations += 1
            SelfTestWorld.steamRunning.value = false
            return true
        }
        // The installed row of the fake Steam tree (invented values).
        writeSteam111("steamapps/appmanifest_431960.acf",
                      "\"AppState\"\n{\n\t\"appid\"\t\t\"431960\"\n\t\"StateFlags\"\t\t\"4\"\n\t\"installdir\"\t\t\"wallpaper_engine\"\n\t\"buildid\"\t\t\"1000\"\n}\n")
        writeSteam111("steamapps/common/wallpaper_engine/launcher.exe", "MZ")
        let presenter = delegate.rowPresenter
        defer {
            model.steamRowHelper = helperBefore
            model.steamRowService = nil
            model.terminateSteam = nil
            model.startSteam = nil
            model.closeRowPanel()
            window.openAddressHandler = openBefore
            SelfTestWorld.steamRunning.value = false
            try? FileManager.default.removeItem(at: settingsFile)
            try? FileManager.default.removeItem(at: steam111("logs/content_log.txt"))
            model.loadSteamRowSettings()
        }
        try? FileManager.default.removeItem(at: settingsFile)
        model.loadSteamRowSettings()

        // MARK: The hand-off

        let request = LaunchRequest.parse(["--steam-row-reset"])
        check(label + "`--steam-row-reset` is read and handed to a running instance like `--show`",
              request.steamRowReset && LaunchRequest.received(request.handOver).steamRowReset && request.handOver == ["steam-row-reset": "1"],
              "\(request.handOver)")
        SelfTestWorld.steamRunning.value = true
        delegate.handOver(request)
        await settle()
        let view = presenter.makeView()
        let panel = model.rowPanel
        check(label + "the hand-off with «Спросить» (the default) opens the panel with the contract's words, buttons and check box, nothing else",
              panel?.stage == .question && panel?.standalone == false && view.textLabel.stringValue == Text.rowResetText
                && view.textLabel.stringValue == "Steam обновил данные Wallpaper Engine и убрал кнопку «ЗАПУСТИТЬ». Чтобы вернуть её, нужно перезапустить Steam."
                && view.restartButton.title == "Перезапустить Steam" && view.notNowButton.title == "Не сейчас"
                && view.dontAskBox.title == "Больше не спрашивать: перезапускать Steam сразу" && !view.restartButton.isHidden && !view.dontAskBox.isHidden
                && view.closeSteamButton.isHidden && view.closeButton.isHidden && helper.calls.isEmpty && exits == 0,
              view.textLabel.stringValue)
        check(label + "the panel is a sheet on an open window and a panel of its own otherwise; in the self-test it is never on the screen",
              RowResetPresenter.place(panelOpen: true, windowOnScreen: true) == .sheet && RowResetPresenter.place(panelOpen: true, windowOnScreen: false) == .standalone
                && RowResetPresenter.place(panelOpen: false, windowOnScreen: true) == .none && presenter.wanted == .standalone
                && presenter.presentation == .none && presenter.panelWindow == nil,
              "now: \(presenter.wanted), shown: \(presenter.presentation)")
        picture("v111-panel-question", view: view)
        press111(view.notNowButton)
        await settle()
        check(label + "«Не сейчас» closes the panel and touches nothing", model.rowPanel == nil && helper.calls.isEmpty && exits == 0 && steamStarts == 0, "")

        // MARK: The restart from the panel

        helper.script(patch: "already", statusPatched: true)
        delegate.handOver(request)
        await settle()
        view.dontAskBox.state = .on
        press111(view.dontAskBox)
        press111(view.restartButton)
        _ = await waitForPanel { self.model.rowPanel?.stage == .finished }
        await settle()
        let done = model.rowPanel
        check(label + "«Перезапустить Steam»: Steam is asked to quit, the helper's «already» (the keeper was first) counts, the result is read back from status, Steam starts",
              done?.stage == .finished && done?.resultIsError == false && done?.steps.map(\.state) == [.done, .done, .done]
                && helper.calls == [.patch, .status] && exits == 1 && steamStarts == 1 && terminations == 0
                && done?.result == "Кнопка «ЗАПУСТИТЬ» возвращена (изменение 40000002): служба успела раньше окна. Steam запускается."
                && view.resultLabel.stringValue == done?.result && !view.closeButton.isHidden,
              "\(helper.calls.map(\.rawValue)); \(done?.result ?? "no result")")
        check(label + "the panel showed the contract's three steps", view.stepLabels.map(\.stringValue) == ["Steam закрывается…", "Кнопка возвращена", "Steam запускается…"]
                && (0..<3).allSatisfy { view.stepSymbol($0) == "checkmark.circle.fill" }, view.stepLabels.map(\.stringValue).joined(separator: " | "))
        check(label + "«Больше не спрашивать» made the choice «Перезапускать Steam сразу» in steamrow-settings.json",
              SteamRowSettings.read(supportDirectory: support).onReset == .restart
                && (try? String(contentsOf: settingsFile, encoding: .utf8)) == "{\"keep\":true,\"onReset\":\"restart\"}\n", "")
        picture("v111-panel-result", view: view)
        press111(view.closeButton)
        await settle()

        // MARK: «Перезапускать Steam сразу»

        helper.forget()
        helper.script(patch: "patched", statusPatched: true)
        SelfTestWorld.steamRunning.value = true
        writeSteam111("logs/content_log.txt", "[2030-01-02 03:04:05] AppID 7654321 state changed : Fully Installed,App Running,\r\n")
        delegate.handOver(request)
        await settle()
        check(label + "«Перезапускать Steam сразу» asks after all while content_log says an application runs",
              model.rowPanel?.stage == .question && model.rowPanel?.busyNote == Text.rowResetBusy([7654321]) && !view.busyLabel.isHidden
                && helper.calls.isEmpty && exits == 1, model.rowPanel?.busyNote ?? "no note")
        picture("v111-panel-busy", view: view)
        model.closeRowPanel()
        writeSteam111("logs/content_log.txt", "[2030-01-02 03:04:05] AppID 7654321 state changed : Fully Installed,\r\n")
        delegate.handOver(request)
        _ = await waitForPanel { self.model.rowPanel?.stage == .finished }
        await settle()
        check(label + "«Перезапускать Steam сразу» with nothing running restarts at once, with the panel's steps",
              model.rowPanel?.stage == .finished && model.rowPanel?.resultIsError == false && helper.calls == [.patch, .status] && exits == 2 && steamStarts == 2,
              model.rowPanel?.result ?? "")
        model.closeRowPanel()

        // MARK: «Закрыть Steam»

        helper.forget()
        try? SteamRowSettings(keep: true, onReset: .ask).write(supportDirectory: support)
        model.steamExitTimeout = 0.2
        clientStays = true
        SelfTestWorld.steamRunning.value = true
        delegate.handOver(request)
        await settle()
        model.perform(.rowPanelRestart)
        let offered = await waitForPanel { self.model.rowPanel?.offersCloseSteam == true }
        try? await Task.sleep(nanoseconds: 300_000_000)
        window.render()
        check(label + "a client still there after the wait gets «Закрыть Steam» and nothing closes it by itself",
              offered && model.rowPanel?.stage == .running && terminations == 0 && helper.calls.isEmpty && !view.closeSteamButton.isHidden
                && view.closeSteamButton.title == "Закрыть Steam" && !view.cancelButton.isHidden && view.noteLabel.stringValue == Text.rowResetNotQuit(seconds: 0),
              view.noteLabel.stringValue)
        picture("v111-panel-close-steam", view: view)
        press111(view.closeSteamButton)
        _ = await waitForPanel { self.model.rowPanel?.stage == .finished }
        await settle()
        check(label + "«Закрыть Steam» asks the client to close (his click), then the restart goes on",
              terminations == 1 && model.rowPanel?.resultIsError == false && helper.calls == [.patch, .status] && steamStarts == 3, model.rowPanel?.result ?? "")
        model.closeRowPanel()
        clientStays = false
        model.steamExitTimeout = 60

        // MARK: «Ничего не делать»

        try? SteamRowSettings(keep: true, onReset: .nothing).write(supportDirectory: support)
        delegate.handOver(request)
        await settle()
        check(label + "«Ничего не делать»: no panel, nothing asked", model.rowPanel == nil && helper.calls == [.patch, .status] && exits == 3, "")
        try? SteamRowSettings().write(supportDirectory: support)

        // MARK: The review of 1.1.1

        check(label + "the panel is a panel of its own while another sheet («Настройки», a question) is on the window, where a sheet would wait unseen",
              RowResetPresenter.place(panelOpen: true, windowOnScreen: true, otherSheet: true) == .standalone
                && RowResetPresenter.place(panelOpen: true, windowOnScreen: true, otherSheet: false) == .sheet, "")
        helper.forget()
        model.steamExitTimeout = 2
        clientStays = true
        SelfTestWorld.steamRunning.value = true
        let quitBefore = model.onQuitReady
        var quitsReady = 0
        model.onQuitReady = { quitsReady += 1 }
        let startsBefore = steamStarts
        let exitsBefore = exits
        delegate.handOver(request)
        await settle()
        model.perform(.rowPanelRestart)
        _ = await waitForPanel { exits == exitsBefore + 1 }
        model.closeRowPanel()
        model.cancelRowPanelRestart()
        let heldQuit = delegate.mayEndNow()
        window.render()
        check(label + "after `steam://exit` neither the close button nor «Отмена» ends the restart, and a quit (Steam's «ЗАКРЫТЬ», ⌘Q) is held for it",
              model.rowPanel?.stage == .running && model.rowPanel?.offersCloseSteam == false && view.cancelButton.isHidden && !heldQuit
                && model.quitHeldForRestart && delegate.log.tail().contains(Text.logQuitHeldForSteamRestart) && steamStarts == startsBefore && helper.calls.isEmpty,
              "stage: \(String(describing: model.rowPanel?.stage)), held: \(model.quitHeldForRestart)")
        _ = await waitForPanel { self.model.rowPanel?.offersCloseSteam == true }
        window.render()
        let cancelShown = !view.cancelButton.isHidden && !view.closeSteamButton.isHidden
        press111(view.cancelButton)
        let watching = await waitForPanel { self.model.rowPanel?.note == Text.rowResetCancelWatching(seconds: 2) }
        SelfTestWorld.steamRunning.value = false
        _ = await waitForPanel { quitsReady == 1 }
        await settle()
        check(label + "«Отмена», offered with «Закрыть Steam», watches on: a client that ends then gets the patch and Steam started again once, and the held quit goes on after",
              cancelShown && watching && helper.calls == [.patch, .status] && steamStarts == startsBefore + 1 && quitsReady == 1 && model.rowPanel == nil
                && !model.quitHeldForRestart && !model.quitAfterRowPanel && terminations == 1,
              "\(helper.calls.map(\.rawValue)); starts \(steamStarts - startsBefore); quits \(quitsReady)")
        model.onQuitReady = quitBefore
        clientStays = false
        model.steamExitTimeout = 60

        // MARK: «Настройки → Общее»

        await look111()
        window.showSettings(nil)
        await settle()
        if let sheet = window.settingsSheet {
            sheet.panel.showTab(1)
            sheet.panel.update(model.settingsWindowView, busy: model.isBusy)
            let outline = sheet.panel.general.outline
            let steamLines = sheet.panel.general.lineLabels.filter { $0.key.hasPrefix("steam|") }.sorted { $0.key < $1.key }.map(\.value.stringValue)
            let keep = sheet.panel.row(SettingsWindowView.steamRowKeepID)
            let choice = sheet.panel.row(SettingsWindowView.steamRowOnResetID)
            check(label + "«Общее»: the row's state, the service's state from `service status`, the switch and the reset choice in the contract's words",
                  outline.contains("Кнопка «ЗАПУСТИТЬ» в Steam") && outline.contains("Возвращать кнопку «ЗАПУСТИТЬ» в Steam")
                    && outline.contains("Когда Steam убирает кнопку «ЗАПУСТИТЬ»") && keep?.checkbox?.state == .on
                    && choice?.popup?.itemTitles == ["Спросить", "Перезапускать Steam сразу", "Ничего не делать"] && service.calls.contains(.status)
                    && steamLines.contains("Служба кнопки «ЗАПУСТИТЬ» работает (процесс 5150).") && steamLines.contains("Кнопка «ЗАПУСТИТЬ» в Steam включена.") == (model.steamRow?.patched == true),
                  steamLines.joined(separator: " | "))
            picture("v111-settings-general", view: sheet.panel)
            service.forget()
            if let box = keep?.checkbox {
                box.state = .off
                press111(box)
                await settle()
                let off = SteamRowSettings.read(supportDirectory: support)
                box.state = .on
                press111(box)
                await settle()
                check(label + "the switch off writes keep false and removes the service; on writes keep true and installs it",
                      !off.keep && SteamRowSettings.read(supportDirectory: support).keep && service.calls == [.remove, .install], "\(service.calls.map(\.rawValue))")
            } else {
                check(label + "the switch «Возвращать кнопку «ЗАПУСТИТЬ» в Steam»", false, "no check box")
            }
            if let popup = choice?.popup {
                popup.selectItem(withTitle: "Ничего не делать")
                press111(popup)
                await settle()
                check(label + "the reset choice is written to steamrow-settings.json at once", SteamRowSettings.read(supportDirectory: support).onReset == .nothing,
                      (try? String(contentsOf: settingsFile, encoding: .utf8)) ?? "no file")
                popup.selectItem(withTitle: "Спросить")
                press111(popup)
                await settle()
            }
            window.closeSettings()
            await settle()
        } else {
            check(label + "«Настройки»", false, "not built")
        }

        // MARK: The service at the start

        service.forget()
        await model.perform(.ensureSteamRowService).value
        let installedAtStart = service.calls == [.install]
        try? SteamRowSettings(keep: false).write(supportDirectory: support)
        service.forget()
        await model.perform(.ensureSteamRowService).value
        let notWhenOff = service.calls == [.status]
        try? SteamRowSettings().write(supportDirectory: support)
        model.steamRowService = nil
        await model.perform(.ensureSteamRowService).value
        check(label + "at the start the service is installed only with the setting on and the row installed, and never by a build that does not manage it",
              installedAtStart && notWhenOff && model.client?.state.row.installed == true && model.steamRowServiceLine == Text.steamRowServiceNotManaged,
              "on: \(installedAtStart), off: \(notWhenOff)")
        model.steamRowService = service

        // MARK: «Удалить…» takes the service first

        await uninstallService111(label: label)
    }

    private func look111() async {
        model.perform(.steamWatch)
        await settle()
    }

    /// A throw-away world with the launchd stand-in: the sheet names the service first, a service
    /// that cannot be removed stops everything, and one that can goes before the job.
    private func uninstallService111(label: String) async {
        let root = delegate.paths.supportDirectory.appendingPathComponent("v111-uninstall", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let support = root.appendingPathComponent("Driftglass", isDirectory: true)
        let paths = AppPaths(supportDirectory: support, isOverridden: true, loginAgentsDirectory: root.appendingPathComponent("LaunchAgents", isDirectory: true))
        try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let program = root.appendingPathComponent("agent-stand-in/driftglass-agent")
        try? FileManager.default.createDirectory(at: program.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data("#!/bin/sh\nexit 0\n".utf8).write(to: program)
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
        for file in [paths.steamRowLog, paths.steamRowJobLog, paths.steamRowSettings, paths.steamRowWatchLock, paths.agentState] {
            try? Data("x\n".utf8).write(to: file)
        }
        let standIn = StandInLaunchd()
        let jobLabel = "\(jobManager.job.label)-v111"
        let jobs = AgentJobManager(job: AgentJobDescription.make(paths: paths, agentPath: program.path, label: jobLabel, hiddenWindows: true),
                                   descriptionFile: paths.jobDescription(label: jobLabel), loginFile: paths.loginJobDescription(label: jobLabel),
                                   domain: jobManager.domain, runner: standIn)
        guard (try? jobs.ensureRunning()) != nil else {
            check(label + "«Удалить…»: the throw-away job", false, "the stand-in did not load it")
            return
        }
        let service = SelfTestRowService()
        var target = UninstallTarget(paths: paths, jobs: jobs, transport: StandInAgent(launchd: standIn, target: jobs.target), application: nil,
                                     applicationIdentifier: appBundleIdentifier, runner: StandInRemover(), trash: { _ in nil },
                                     home: root.appendingPathComponent("home", isDirectory: true), waitSeconds: 3)
        target.rowService = service
        let survey = UninstallSurvey.make(target)
        var state = UninstallState()
        state.survey = survey
        let sheet = UninstallView.make(state, available: true, fileWork: false)
        check(label + "«Удалить…»: the sheet names the service first", sheet.goes.first?.text == Text.uninstallServiceLine(service.label, loaded: true)
                && !survey.foreignEntries.contains { $0.name.hasPrefix("steamrow") }, sheet.goes.first?.text ?? "nothing goes")
        service.setFailRemove(true)
        let refused = await Uninstaller.perform(target, includeLibrary: false)
        check(label + "«Удалить…»: a service that cannot be removed stops everything before the job",
              refused.failure == Text.uninstallServiceFailed("bootout: 5: Input/output error") && jobs.loaded() != nil
                && FileManager.default.fileExists(atPath: paths.agentState.path), refused.failure ?? "no failure")
        service.setFailRemove(false)
        service.forget()
        let removed = await Uninstaller.perform(target, includeLibrary: false)
        check(label + "«Удалить…»: the service goes first, then the job and the keeper's files",
              removed.failure == nil && removed.lines.first == Text.uninstallServiceRemoved(service.label) && service.calls == [.remove] && jobs.loaded() == nil
                && !FileManager.default.fileExists(atPath: paths.steamRowSettings.path) && !FileManager.default.fileExists(atPath: paths.steamRowLog.path),
              removed.lines.joined(separator: " | "))
        if jobs.loaded() != nil { _ = try? jobs.stop() }
    }
}
