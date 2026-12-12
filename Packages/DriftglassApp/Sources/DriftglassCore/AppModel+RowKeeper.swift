import Foundation
import LibraryKit

// 1.1.1 (docs/02-architecture.md, "Increment 13 contract", rules 3 and 4), the window's side of the
// keeper: the two settings of `<support>/steamrow-settings.json`, the service (`driftglass-steamrow
// service install|remove|status --json`, through `steamRowService`, which only the installed bundle
// gets), and the panel the keeper's `--steam-row-reset` brings up. The restart itself is the flow
// of 1.0.0 (`runSteamRestart`, AppModel+Skeleton.swift) with the panel's steps.

extension AppModel {
    func executeRowKeeper(_ action: Action) async {
        switch action {
        case .steamRowReset(let processForPanel):
            await steamRowResetArrived(processForPanel: processForPanel)
        case .rowPanelRestart:
            await rowPanelRestart()
        case .setSteamRowKeep(let on):
            await setSteamRowKeep(on)
        case .setSteamRowOnReset(let word):
            setSteamRowOnReset(word)
        case .steamRowServiceStatus:
            await refreshSteamRowService()
        case .ensureSteamRowService:
            await ensureSteamRowService()
        default:
            break
        }
    }

    // MARK: - The settings file

    /// Reads `<support>/steamrow-settings.json` (absent, unreadable or broken: `keep` true, `ask`).
    public func loadSteamRowSettings() {
        steamRowSettings = SteamRowSettings.read(supportDirectory: paths.supportDirectory)
    }

    /// Writes the settings file (atomically, LibraryKit's writer); a failure is said and nothing changes.
    @discardableResult
    func writeSteamRowSettings(_ settings: SteamRowSettings) -> Bool {
        guard !frozenForRemoval else { return false }
        do {
            try settings.write(supportDirectory: paths.supportDirectory)
            steamRowSettings = settings
            changed()
            return true
        } catch {
            fail(Text.steamRowSettingsNotSaved(error.localizedDescription))
            return false
        }
    }

    // MARK: - The service

    /// What the service is doing now; the answer stays in `steamRowServiceState`.
    func refreshSteamRowService() async {
        guard let service = steamRowService else { return }
        let outcome = await Task.detached { service.run(.status) }.value
        steamRowServiceState = SteamRowServiceState(outcome)
        changed()
    }

    /// Install or remove, as the setting asks. Returns true when the service answered with exit 0.
    @discardableResult
    func runSteamRowService(_ action: SteamRowServiceAction, quiet: Bool) async -> Bool {
        guard let service = steamRowService else { return false }
        busyCount += 1
        defer {
            busyCount -= 1
            changed()
        }
        let outcome = await Task.detached { service.run(action) }.value
        steamRowServiceState = SteamRowServiceState(outcome)
        switch outcome {
        case .report(let report) where report.exitCode == 0:
            if !quiet { say(Text.steamRowServiceDone(action, report)) }
            return true
        case .report(let report):
            fail(Text.steamRowServiceFailed(action, Text.steamRowServiceDetail(report)))
            return false
        case .unreadable(let why):
            fail(Text.steamRowServiceFailed(action, why))
            return false
        }
    }

    /// «Возвращать кнопку «ЗАПУСТИТЬ» в Steam»: the file first (the keeper reads it at each event),
    /// then the service is installed (on) or removed (off). A build that does not manage the
    /// service only writes the setting and says so.
    func setSteamRowKeep(_ on: Bool) async {
        loadSteamRowSettings()
        var settings = steamRowSettings
        settings.keep = on
        guard writeSteamRowSettings(settings) else { return }
        guard steamRowService != nil else {
            say(on ? Text.steamRowKeepOnNoService : Text.steamRowKeepOffNoService)
            return
        }
        await runSteamRowService(on ? .install : .remove, quiet: false)
    }

    /// «Когда Steam убирает кнопку «ЗАПУСТИТЬ»»: `ask`, `restart` or `nothing`.
    func setSteamRowOnReset(_ word: String) {
        guard let choice = SteamRowSettings.OnReset(rawValue: word) else {
            fail(Text.steamRowOnResetUnknown(word))
            return
        }
        loadSteamRowSettings()
        guard steamRowSettings.onReset != choice else { return }
        var settings = steamRowSettings
        settings.onReset = choice
        if writeSteamRowSettings(settings) { say(Text.steamRowOnResetChanged(choice)) }
    }

    /// At the start of the window (not of a process started only for the panel): the service is
    /// installed when this build manages it (the installed bundle with the real folders), the
    /// setting is on and the row is installed. `install` of a service that already runs this
    /// helper answers «already» and changes nothing.
    func ensureSteamRowService() async {
        guard steamRowService != nil, !frozenForRemoval else { return }
        loadSteamRowSettings()
        guard steamRowSettings.keep, client?.state.row.installed == true else {
            await refreshSteamRowService()
            return
        }
        await runSteamRowService(.install, quiet: true)
    }

    /// The line about the service in «Настройки → Общее», next to the row's state.
    public var steamRowServiceLine: String {
        guard steamRowService != nil else { return Text.steamRowServiceNotManaged }
        guard let state = steamRowServiceState else { return Text.steamRowServiceChecking }
        guard let report = state.report else { return Text.steamRowServiceUnknown(state.problem ?? "") }
        return Text.steamRowServiceState(report)
    }

    // MARK: - The panel

    /// `--steam-row-reset`: the keeper saw the row reset while the client runs. What happens is the
    /// setting «Когда Steam убирает кнопку «ЗАПУСТИТЬ»»: «Спросить» opens the panel; «Перезапускать
    /// Steam сразу» restarts at once with the panel's steps unless the client's content log says an
    /// application runs or updates (then it asks); «Ничего не делать» does nothing.
    /// `processForPanel`: this process was started only for the panel.
    func steamRowResetArrived(processForPanel: Bool) async {
        loadSteamRowSettings()
        switch rowResetArrival {
        case .restartRunning, .alreadyAsking:
            // A restart under way patches the newest change anyway; a question already open is
            // brought forward by the window (`AppDelegate.handOver`), which also logs the event.
            changed()
            return
        case .replacesFinished:
            // The result of an earlier restart is still shown: this is a new reset (a new client
            // run or change number), so the panel starts again.
            rowPanel = nil
        case .new:
            break
        }
        switch steamRowSettings.onReset {
        case .nothing:
            return
        case .ask:
            rowPanel = RowResetPanel(standalone: processForPanel)
            changed()
        case .restart:
            // 1.1.1 touch-up: Wallpaper Engine itself (the keeper's attach, or his «ЗАПУСТИТЬ») is
            // no reason to ask: the restart leaves the wallpapers playing and the keeper lists them
            // in Steam again. Its own updates are waited for by the keeper before it tells the window.
            let running = (await appsRunningOrUpdating()).map { $0.filter { $0 != (Int(SteamGate.appID) ?? 431_960) } }
            switch running {
            case .success(let apps) where apps.isEmpty:
                rowPanel = RowResetPanel(standalone: processForPanel)
                rowPanel?.stage = .running
                changed()
                await runPanelRestart()
            case .success(let apps):
                rowPanel = RowResetPanel(standalone: processForPanel, busyNote: Text.rowResetBusy(apps))
                changed()
            case .failure(let failure):
                rowPanel = RowResetPanel(standalone: processForPanel, busyNote: Text.rowResetBusyUnknown(failure.description))
                changed()
            }
        }
    }

    /// What a `--steam-row-reset` that arrives now does to the panel (the window logs it).
    public enum RowResetArrival: Equatable, Sendable {
        /// No panel open, no restart under way.
        case new
        /// The panel shows the result of an earlier restart: it is replaced by the new event.
        case replacesFinished
        /// The panel asks already: it is brought forward.
        case alreadyAsking
        /// A restart runs (from the panel or the status bar): the event is not needed.
        case restartRunning
    }

    public var rowResetArrival: RowResetArrival {
        if steamRestart != nil || rowPanel?.stage == .running { return .restartRunning }
        switch rowPanel?.stage {
        case .question?: return .alreadyAsking
        case .finished?: return .replacesFinished
        default: return .new
        }
    }

    /// The applications `logs/content_log.txt` says run or update (LibraryKit reads the whole log up to 16 MiB; any app, also
    /// Wallpaper Engine itself, whose «ЗАКРЫТЬ» a restart of Steam would end).
    func appsRunningOrUpdating() async -> Result<[Int], UninstallFailure> {
        let reader = appsRunningInSteam ?? { [root = library.environment.steamRoot] in try SteamContentLog.appsRunningOrUpdating(steamRoot: root) }
        return await Task.detached { () -> Result<[Int], UninstallFailure> in
            do {
                return .success(try reader())
            } catch {
                return .failure(UninstallFailure("\(error)"))
            }
        }.value
    }

    /// 1.1.1 touch-up: Steam is being restarted by the program (this window or another of its
    /// processes): its «Terminating» is no «ЗАКРЫТЬ».
    /// The marker's name in the support folder (for the self-test, which writes one by hand).
    public static let steamRestartMarkerName = SteamRowAttach.restartMarkerName

    public var steamRestartUnderWay: Bool {
        steamRestart != nil || SteamRowAttach.restartUnderWay(in: paths.supportDirectory)
    }

    /// Review fix: «ЗАКРЫТЬ» is about to stop the wallpapers; when the Steam client is gone soon
    /// after, the keeper takes it for Steam's own exit and starts them again.
    public func markSteamCloseStopped() { SteamRowAttach.markCloseStopped(in: paths.supportDirectory) }

    /// Review fix: the launcher's word that this reopen is Steam's «ЗАПУСТИТЬ» (taken once).
    public func takeSteamLaunchRequest() -> Bool { SteamRowAttach.takeLaunchRequest(in: paths.supportDirectory) }

    public var agentIsRunning: Bool {
        if case .running = agent { return true }
        return false
    }

    /// «Перезапустить Steam» of the panel: with «Больше не спрашивать» ticked the choice becomes
    /// «Перезапускать Steam сразу» first, then the restart runs with its steps.
    func rowPanelRestart() async {
        guard let panel = rowPanel, panel.stage == .question else { return }
        if panel.dontAskAgain, steamRowSettings.onReset != .restart {
            var settings = steamRowSettings
            settings.onReset = .restart
            writeSteamRowSettings(settings)
        }
        await runPanelRestart()
    }

    private func runPanelRestart() async {
        await runSteamRestart(withPanel: true)
        // A process started only for the panel ends when the restart has finished: after a
        // moment to read the result when it went well, at his «Закрыть» when it did not.
        guard let panel = rowPanel, panel.standalone, panel.stage == .finished, !panel.resultIsError else { return }
        try? await Task.sleep(nanoseconds: UInt64(max(0, rowPanelLinger) * 1_000_000_000))
        if rowPanel?.stage == .finished { closeRowPanel() }
    }

    /// The restart has ended: the panel shows how, and the window's message says the same.
    func finishRowPanel(_ text: String, isError: Bool) {
        if rowPanel != nil {
            rowPanel?.stage = .finished
            rowPanel?.offersCloseSteam = false
            rowPanel?.result = text
            rowPanel?.resultIsError = isError
        }
        if isError { fail(text) } else { say(text) }
    }

    /// «Больше не спрашивать: перезапускать Steam сразу».
    public func setRowPanelDontAsk(_ on: Bool) {
        guard rowPanel?.stage == .question else { return }
        rowPanel?.dontAskAgain = on
        changed()
    }

    /// «Не сейчас», «Закрыть», the panel's close button: the panel goes. While the restart runs
    /// it does nothing: once `steam://exit` was sent, Steam may close at any moment and is then
    /// started again, so the restart is never left half way (only «Отмена», offered with
    /// «Закрыть Steam», ends the wait). A quit held for the restart goes on when the panel closes.
    public func closeRowPanel() {
        guard let panel = rowPanel, panel.stage != .running else { return }
        rowPanel = nil
        changed()
        onRowPanelClosed?()
        if quitAfterRowPanel {
            quitAfterRowPanel = false
            onQuitReady?()
        }
    }

    /// «Отмена», offered together with «Закрыть Steam» when the client has outlasted the wait: the
    /// panel stops offering and watches the client once more as long. If it ends then, the restart
    /// goes on (patch, Steam started again); if not, nothing is touched and Steam keeps running.
    public func cancelRowPanelRestart() {
        guard rowPanel?.stage == .running, rowPanel?.offersCloseSteam == true else { return }
        rowRestartCancelled = true
    }

    /// «Закрыть Steam»: offered 60 s after `steam://exit` when the client has not ended; asks it to
    /// close as ⌘Q in Steam does. Nothing ever kills the client.
    public func rowPanelCloseSteam() {
        guard let panel = rowPanel, panel.stage == .running, panel.offersCloseSteam else { return }
        guard let terminateSteam else {
            rowPanel?.note = Text.rowResetCloseSteamUnavailable
            changed()
            return
        }
        let asked = terminateSteam()
        rowPanel?.closeSteamAsked = asked
        rowPanel?.note = asked ? Text.rowResetCloseSteamAsked : Text.rowResetCloseSteamFailed
        changed()
    }
}
