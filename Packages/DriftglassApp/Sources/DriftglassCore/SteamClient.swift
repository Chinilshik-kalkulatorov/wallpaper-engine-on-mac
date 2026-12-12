import Foundation
import LibraryKit

// Increment 11, round 1 as amended on 2026-12-02: the Steam client downloads, the window follows
// it. Everything here is plain values: what the agent says about the Steam row
// (`state.steamRow`), the row helper as the window runs it for «Перезапустить Steam» and for
// «Удалить…», the addresses the application may hand to the system, and the status bar.

/// One row of the library's `downloads` table (LibraryKit's type): a Workshop file the library
/// waits for while the Steam client downloads it.
public typealias DownloadJob = LibraryKit.DownloadJob
/// What one run of the row helper printed (LibraryKit's type).
public typealias SteamRowReport = LibraryKit.SteamRowReport

/// The steam:// addresses the application opens, each only on the owner's click. LibraryKit's
/// `SteamAddresses` names four (the console, the two list pages, the page of one Workshop file);
/// rule 5 of the increment 11 contract adds the `openurl` family for the public Workshop pages of
/// application 431960, and the amendment adds `steam://exit` for «Перезапустить Steam».
public enum SteamClientAddresses {
    /// Asks the Steam client to quit. Only from «Перезапустить Steam».
    public static let exit = SteamAddresses.exit

    /// The page of one Workshop file in the owner's Steam client.
    public static func itemPage(_ workshopID: String) -> URL? {
        SteamAddresses.communityFilePage(workshopID).flatMap { URL(string: $0) }
    }

    /// True for every steam:// address the application may open. The list itself is LibraryKit's
    /// (`SteamAddresses.isAllowedForClient`): its four addresses of increment 9, the `openurl`
    /// family of rule 5 and `steam://exit`. One list for the library's command and the window.
    public static func isAllowed(_ address: String) -> Bool {
        SteamAddresses.isAllowedForClient(address)
    }
}

/// `state.steamRow` (capability `steam-row`): what the agent's last run of the row helper said.
public struct SteamRowStatus: Sendable, Equatable {
    public var installed: Bool
    public var patched: Bool
    public var steamRunning: Bool
    /// Seconds since 1970 when the helper was last started; nil before the first run.
    public var lastRunAt: Double?
    /// The helper's `result`, or the agent's own word (`not-run`, `disabled`, `helper-missing`,
    /// `helper-failed`).
    public var lastResult: String?
    public var lastDetail: String?
    /// Beyond the contract, when the agent reports them.
    public var launcher: String?
    public var changeNumber: Int?

    public init(installed: Bool, patched: Bool, steamRunning: Bool, lastRunAt: Double? = nil, lastResult: String? = nil, lastDetail: String? = nil,
                launcher: String? = nil, changeNumber: Int? = nil) {
        self.installed = installed
        self.patched = patched
        self.steamRunning = steamRunning
        self.lastRunAt = lastRunAt
        self.lastResult = lastResult
        self.lastDetail = lastDetail
        self.launcher = launcher
        self.changeNumber = changeNumber
    }

    static func parse(_ raw: Any?) -> SteamRowStatus? {
        guard let object = raw as? [String: Any], let installed = Lenient.bool(object["installed"]), let patched = Lenient.bool(object["patched"]) else { return nil }
        return SteamRowStatus(installed: installed, patched: patched, steamRunning: Lenient.bool(object["steamRunning"]) ?? false,
                              lastRunAt: Lenient.double(object["lastRunAt"]),
                              lastResult: (object["lastResult"] as? String).map { DisplayText.clean($0, limit: 40) },
                              lastDetail: (object["lastDetail"] as? String).map { DisplayText.clean($0, limit: 300) },
                              launcher: (object["launcher"] as? String).map { DisplayText.clean($0, limit: 20) },
                              changeNumber: Lenient.int(object["changeNumber"]).map(Int.init))
    }

    /// The helper has looked at the row at least once and could read it: only then do `installed`
    /// and `patched` mean anything.
    public var isKnown: Bool {
        guard let lastResult else { return false }
        return !["not-run", "disabled", "helper-missing", "helper-failed"].contains(lastResult)
    }
}

/// `state.snapshot` (capability `snapshot`): present while the agent holds one.
public struct HeldSnapshot: Sendable, Equatable {
    public var takenAt: Double?
    public var layout: String?
    public var entries: Int?

    static func parse(_ raw: Any?) -> HeldSnapshot? {
        guard let object = raw as? [String: Any] else { return nil }
        return HeldSnapshot(takenAt: Lenient.double(object["takenAt"]), layout: (object["layout"] as? String).map { DisplayText.clean($0, limit: 20) },
                            entries: Lenient.int(object["entries"]).map(Int.init))
    }
}

/// What one run of `driftglass-steamrow` said: its JSON object, or why it could not be read.
public enum SteamRowOutcome: Sendable, Equatable {
    case report(SteamRowReport)
    /// The helper is not there, did not start, ran too long, or printed nothing that can be read.
    case unreadable(String)

    public var report: SteamRowReport? {
        if case .report(let report) = self { return report }
        return nil
    }

    /// Reads the one JSON object the helper prints (its last line that starts with a brace).
    public static func parse(output: String) -> SteamRowOutcome {
        for line in output.split(whereSeparator: \.isNewline).reversed() {
            let text = line.trimmingCharacters(in: .whitespaces)
            guard text.hasPrefix("{"), let data = text.data(using: .utf8) else { continue }
            if let report = try? JSONDecoder().decode(SteamRowReport.self, from: data) { return .report(report) }
        }
        return .unreadable(DisplayText.clean(output, limit: 200))
    }
}

/// The row helper as the window uses it: `patch` for «Перезапустить Steam», `unpatch` for
/// «Удалить…», `status` for the sheet of «Удалить…». The application itself never writes into a
/// Steam folder: the helper does, behind its own gate (`SteamRowGate` of LibraryKit).
public protocol SteamRowHelping: Sendable {
    func run(_ verb: SteamRowVerb) -> SteamRowOutcome
}

public enum SteamRowVerb: String, Sendable, CaseIterable {
    case status, patch, unpatch
}

/// The helper next to the application (`Contents/Helpers/driftglass-steamrow`), run as a child
/// process. The support folder is always named, so that the helper of a run with a moved folder
/// keeps its backups there; the Steam root only when it is not the account's own.
public struct ProcessSteamRowHelper: SteamRowHelping {
    public static let executableName = "driftglass-steamrow"

    public var path: String
    public var supportDirectory: URL
    /// Named for a run whose Steam folder is not the real one (tests, the self-test).
    public var steamRoot: URL?
    public var runner: any CommandRunning

    public init(path: String, supportDirectory: URL, steamRoot: URL? = nil, runner: any CommandRunning = SystemCommandRunner(timeout: 60)) {
        self.path = path
        self.supportDirectory = supportDirectory
        self.steamRoot = steamRoot
        self.runner = runner
    }

    public func arguments(_ verb: SteamRowVerb) -> [String] {
        var arguments = [verb.rawValue, "--json", "--support-dir", supportDirectory.path]
        if let steamRoot { arguments += ["--steam-root", steamRoot.path] }
        return arguments
    }

    public func run(_ verb: SteamRowVerb) -> SteamRowOutcome {
        guard FileManager.default.isExecutableFile(atPath: path) else { return .unreadable(Text.steamRowHelperMissing) }
        let result = runner.run(path, arguments(verb))
        if result.timedOut { return .unreadable(Text.steamRowHelperTimedOut) }
        return SteamRowOutcome.parse(output: result.output)
    }
}

/// A run of the helper the window itself made, with its moment.
public struct OwnRowReport: Sendable, Equatable {
    public var report: SteamRowReport
    public var at: Date
}

/// The steps of «Перезапустить Steam», for the status bar while it runs.
public enum SteamRestartPhase: Sendable, Equatable {
    case quitting
    case patching
    case starting
}

/// The line at the bottom of the window about the Steam client, with the one thing to do.
public struct SteamBar: Sendable, Equatable {
    public enum Button: Sendable, Equatable {
        case restartSteam
    }

    public var text: String
    public var tip: String
    public var button: Button?
    public var isWarning: Bool
    /// «Перезапустить Steam» is under way.
    public var busy: Bool

    public init(text: String, tip: String = "", button: Button? = nil, isWarning: Bool = false, busy: Bool = false) {
        self.text = text
        self.tip = tip
        self.button = button
        self.isWarning = isWarning
        self.busy = busy
    }

    /// What the bar says, in this order of importance: a restart under way; the row that is not
    /// installed; the button Steam switched off (with «Перезапустить Steam»); a client that does
    /// not run; what the client downloads; what waits; nothing to say.
    /// `row`: the agent's `state.steamRow` (nil from an agent without the capability);
    /// `client`: the last look at the client's own files (nil before the first look).
    public static func make(row: SteamRowStatus?, client: ClientWorkshopState?, jobs: [DownloadJob], restart: SteamRestartPhase?,
                            helperAvailable: Bool) -> SteamBar {
        if let restart { return SteamBar(text: Text.steamRestartPhase(restart), busy: true) }
        guard let client else { return SteamBar(text: Text.steamBarChecking) }
        guard client.steamRootExists else { return SteamBar(text: Text.steamBarNoSteam, isWarning: true) }
        let installed = client.row.installed
        guard installed else { return SteamBar(text: Text.steamBarRowNotInstalled, tip: Text.steamBarRowNotInstalledTip, isWarning: true) }
        // The agent's helper could read the row, and the launch entry is gone: Valve's newer
        // record replaced it.
        if let row, row.isKnown, row.installed, !row.patched {
            return SteamBar(text: Text.steamBarButtonOff, tip: helperAvailable ? Text.steamBarButtonOffTip : Text.steamRowHelperMissing,
                            button: helperAvailable ? .restartSteam : nil, isWarning: true)
        }
        let running = client.steamRunning
        let pending = jobs.filter { $0.state == .pendingSubscribe }.count
        guard running else {
            return SteamBar(text: Text.steamBarNotRunning(waiting: jobs.filter(\.isActive).count), tip: Text.steamBarNotRunningTip)
        }
        let downloading = max(jobs.filter { $0.state == .downloading }.count, client.jobs.filter { $0.state == .downloading }.count)
        if downloading > 0 { return SteamBar(text: Text.steamBarDownloading(downloading, pending: pending)) }
        let importing = jobs.filter { $0.state == .importing }.count
        if importing > 0 { return SteamBar(text: Text.steamBarImporting(importing)) }
        if pending > 0 { return SteamBar(text: Text.steamBarPending(pending), tip: Text.steamBarPendingTip) }
        return SteamBar(text: Text.steamBarIdle(listed: client.listedCount, noAccess: client.accessDenied.count))
    }
}

/// What one look at the Steam client gives the window, besides the import status of before.
public struct ClientLook: Sendable, Equatable {
    public var state: ClientWorkshopState
    /// The rows of `downloads` that are not done and not cancelled.
    public var jobs: [DownloadJob]
    /// The jobs that reached `done` in this look; one with `applyDisplay` is to be applied there.
    public var arrived: [DownloadJob]
    /// nil when the library could not be asked.
    public var counts: SubscriptionCounts?
    /// Ids that left the client's list in this look («отписано в Steam»; our copies stay).
    public var unsubscribedInSteam: [String]
    /// Copies that went in this look because the owner's own «Отписаться» was carried out.
    public var removedCopies: [String]
    /// The owner's own «Отписаться», confirmed by Steam in this look, of wallpapers a display
    /// showed at that moment: their copies were left alone (files are never deleted under a
    /// wallpaper that plays). The window clears the displays and removes them.
    public var heldOnDisplay: [String]

    public init(state: ClientWorkshopState, jobs: [DownloadJob] = [], arrived: [DownloadJob] = [], counts: SubscriptionCounts? = nil,
                unsubscribedInSteam: [String] = [], removedCopies: [String] = [], heldOnDisplay: [String] = []) {
        self.state = state
        self.jobs = jobs
        self.arrived = arrived
        self.counts = counts
        self.unsubscribedInSteam = unsubscribedInSteam
        self.removedCopies = removedCopies
        self.heldOnDisplay = heldOnDisplay
    }
}

/// What the window remembers between runs: the display the grid acts on and whether
/// «Подписаться» opens the page in the Steam client.
///
/// The display is kept where Wallpaper Engine keeps it, as `browser.lastselectedmonitor` in the
/// library's `meta` table (LibraryKit's `browserValue` / `setBrowserValue`); here it is only held
/// in memory. The switch is ours and stays in `<support>/window-state.json`. A build of round 1
/// wrote the display into that file too: such a value is read once and moved into the library
/// (`AppModel.loadTargetDisplay`), and the file is written without it from then on.
public struct WindowState: Codable, Sendable, Equatable {
    /// The name of the display's key in the library (`meta`), Wallpaper Engine's own.
    public static let monitorKey = "browser.lastselectedmonitor"

    /// The UUID of the display the grid acts on, or `id:<number>` for an agent that reports no
    /// UUID, or `all`; nil: not chosen yet. Stored in the library, not in the file.
    public var lastSelectedMonitor: String?
    /// «Открывать страницу в Steam при подписке».
    public var openSteamPageOnSubscribe: Bool
    /// A display that an earlier build left in the file and the library has not been given yet.
    public var monitorFromFile: String?
    /// Round 3: «Выцветание» for a wallpaper changed in the window (on by default; the agent's
    /// `set-transition` carries it).
    public var fadeTransition: Bool
    /// Round 3: the theme of the window chosen in the first-run wizard: `system`, `light`, `dark`.
    public var theme: String
    /// Round 3: «Установлено ▾ → Настроить заставку»: «Настраивается отдельно» (true) or
    /// «Совпадает с обоями».
    public var screensaverSeparate: Bool
    /// 1.1.0: the skin of the window: `plain` («Обычная»), `winter` («Зимняя»), `seasonal`
    /// («Авто по сезону», the default: winter from 1 December to the end of February).
    public var skin: String
    /// 1.1.0: «Падающий снег» of the winter skin (on by default).
    public var snowfall: Bool
    /// 1.1.0: which side panels show, by `PanelKey` (`installed.left`, `installed.right`,
    /// `workshop.left`, `workshop.right`). A missing key means the panel's default; an unknown
    /// key is ignored.
    public var panels: [String: Bool]
    /// 1.1.1 touch-up: besides the side panels, the open groups of the filter column of
    /// «Установлено» (`installed.filter.<group>`), at most 32 of them.
    public static let filterSectionPrefix = "installed.filter."
    static func keepsPanelKey(_ key: String) -> Bool {
        PanelKey(rawValue: key) != nil || (key.hasPrefix(filterSectionPrefix) && key.count <= filterSectionPrefix.count + 32
            && key.dropFirst(filterSectionPrefix.count).allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" })
    }
    /// 1.1.0: the files subscribed in one click (through the helper) whose arrival the library
    /// still waits for. Such a file is no longer «ждёт подписки в Steam» (the subscription is made),
    /// and «Отменить загрузку» undoes the subscription in Steam too. Each id leaves the list when
    /// the library stops waiting for it.
    public var oneClickSubscribed: [String]

    /// At most this many ids are kept in `oneClickSubscribed`.
    public static let oneClickLimit = 500

    public static let themes = ["system", "light", "dark"]

    enum CodingKeys: String, CodingKey {
        case lastSelectedMonitor = "browser.lastselectedmonitor"
        case openSteamPageOnSubscribe = "workshop.opensteampageonsubscribe"
        case fadeTransition = "window.transition.fade"
        case theme = "window.theme"
        case screensaverSeparate = "screensaver.separate"
        case skin = "window.skin"
        case snowfall = "window.winter.snowfall"
        case panels = "window.panels"
        case oneClickSubscribed = "workshop.oneclick.subscribed"
    }

    public init(lastSelectedMonitor: String? = nil, openSteamPageOnSubscribe: Bool = true, monitorFromFile: String? = nil, fadeTransition: Bool = true,
                theme: String = "system", screensaverSeparate: Bool = false, skin: String = WindowSkin.defaultChoice, snowfall: Bool = true,
                panels: [String: Bool] = [:], oneClickSubscribed: [String] = []) {
        self.lastSelectedMonitor = lastSelectedMonitor
        self.openSteamPageOnSubscribe = openSteamPageOnSubscribe
        self.monitorFromFile = monitorFromFile
        self.fadeTransition = fadeTransition
        self.theme = WindowState.themes.contains(theme) ? theme : "system"
        self.screensaverSeparate = screensaverSeparate
        self.skin = WindowSkin.choices.contains(skin) ? skin : WindowSkin.defaultChoice
        self.snowfall = snowfall
        self.panels = panels.filter { WindowState.keepsPanelKey($0.key) }
        self.oneClickSubscribed = WindowState.cleanIDs(oneClickSubscribed)
    }

    /// Workshop ids only, each once, in order, at most `oneClickLimit`.
    static func cleanIDs(_ ids: [String]) -> [String] {
        var seen = Set<String>()
        return Array(ids.compactMap { WorkshopID.normalize($0) }.filter { seen.insert($0).inserted }.suffix(oneClickLimit))
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        monitorFromFile = try container.decodeIfPresent(String.self, forKey: .lastSelectedMonitor)
        // Until the library has been read, the file's value stands.
        lastSelectedMonitor = monitorFromFile
        openSteamPageOnSubscribe = try container.decodeIfPresent(Bool.self, forKey: .openSteamPageOnSubscribe) ?? true
        fadeTransition = (try? container.decodeIfPresent(Bool.self, forKey: .fadeTransition)) ?? true
        let theme = (try? container.decodeIfPresent(String.self, forKey: .theme)) ?? "system"
        self.theme = WindowState.themes.contains(theme) ? theme : "system"
        screensaverSeparate = (try? container.decodeIfPresent(Bool.self, forKey: .screensaverSeparate)) ?? false
        let skin = (try? container.decodeIfPresent(String.self, forKey: .skin)) ?? WindowSkin.defaultChoice
        self.skin = WindowSkin.choices.contains(skin) ? skin : WindowSkin.defaultChoice
        snowfall = (try? container.decodeIfPresent(Bool.self, forKey: .snowfall)) ?? true
        let panels = (try? container.decodeIfPresent([String: Bool].self, forKey: .panels)) ?? [:]
        self.panels = panels.filter { WindowState.keepsPanelKey($0.key) }
        oneClickSubscribed = WindowState.cleanIDs((try? container.decodeIfPresent([String].self, forKey: .oneClickSubscribed)) ?? [])
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(openSteamPageOnSubscribe, forKey: .openSteamPageOnSubscribe)
        try container.encode(fadeTransition, forKey: .fadeTransition)
        try container.encode(theme, forKey: .theme)
        try container.encode(screensaverSeparate, forKey: .screensaverSeparate)
        try container.encode(skin, forKey: .skin)
        try container.encode(snowfall, forKey: .snowfall)
        try container.encode(panels, forKey: .panels)
        if !oneClickSubscribed.isEmpty { try container.encode(oneClickSubscribed, forKey: .oneClickSubscribed) }
        // Only a value the library has not taken over yet stays in the file.
        try container.encodeIfPresent(monitorFromFile, forKey: .lastSelectedMonitor)
    }

    /// Reads the file; a missing or unreadable one gives the defaults.
    public static func load(from url: URL) -> WindowState {
        guard let data = try? Data(contentsOf: url), data.count < 65_536, let state = try? JSONDecoder().decode(WindowState.self, from: data) else {
            return WindowState()
        }
        return state
    }

    /// Writes the file whole (a temporary file, then a rename), owner-only.
    @discardableResult
    public func save(to url: URL) -> Bool {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        guard let data = try? encoder.encode(self) else { return false }
        do {
            try data.write(to: url, options: [.atomic])
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            return true
        } catch {
            return false
        }
    }
}

/// What the command line of the application's executable asks for (increment 11, round 1):
/// `--show <place>` from the menu-bar item and from the Steam row's launcher, `--quit-window`
/// from the launcher when Steam's «ЗАКРЫТЬ» is pressed.
public enum ShowPlace: String, Sendable, CaseIterable, Equatable {
    /// `workshop` is what the agent's «Открыть Мастерскую» passes: in Wallpaper Engine that opens
    /// the tab «Рекомендации» (round 3); `explore` names it too, `browse` the tab «Мастерская».
    case installed, workshop, screensaver, monitors, settings, explore, browse
}

public struct LaunchRequest: Sendable, Equatable {
    public var show: ShowPlace?
    /// `--show` named a place this version does not know: the window opens as it would without it.
    public var unknownPlace: String?
    public var quitWindow = false
    /// 1.1.1: `--steam-row-reset`, the keeper's word that Steam took the button «ЗАПУСТИТЬ» away
    /// while the client runs. A running instance is handed it like `--show`; a process started for
    /// it alone shows only the panel.
    public var steamRowReset = false
    /// 1.1.1 touch-up: `--steam-close`, Steam's «ЗАКРЫТЬ» from the row's launcher: the window
    /// closes and the wallpapers stop (unless the program itself is restarting Steam).
    public var steamClose = false

    public init(show: ShowPlace? = nil, unknownPlace: String? = nil, quitWindow: Bool = false, steamRowReset: Bool = false, steamClose: Bool = false) {
        self.steamClose = steamClose
        self.show = show
        self.unknownPlace = unknownPlace
        self.quitWindow = quitWindow
        self.steamRowReset = steamRowReset
    }

    /// The argument the keeper starts the application with (LibraryKit's `SteamRowWindowOpener`).
    public static let steamRowResetArgument = SteamRowWindowOpener.resetArgument

    public static func parse(_ arguments: [String]) -> LaunchRequest {
        var request = LaunchRequest()
        if arguments.contains("--quit-window") { request.quitWindow = true }
        if arguments.contains(steamRowResetArgument) { request.steamRowReset = true }
        if arguments.contains(steamCloseArgument) { request.steamClose = true }
        if let index = arguments.firstIndex(of: "--show"), index + 1 < arguments.count {
            let name = arguments[index + 1].lowercased()
            if let place = ShowPlace(rawValue: name) {
                request.show = place
            } else {
                request.unknownPlace = DisplayText.clean(name, limit: 40)
            }
        }
        return request
    }

    /// What a second start hands to the running instance through the distributed notification.
    public var handOver: [String: String] {
        var fields: [String: String] = [:]
        if let show { fields[LaunchRequest.showKey] = show.rawValue }
        if quitWindow { fields[LaunchRequest.quitKey] = "1" }
        if steamRowReset { fields[LaunchRequest.steamRowResetKey] = "1" }
        if steamClose { fields[LaunchRequest.steamCloseKey] = "1" }
        return fields
    }

    /// The argument Steam's «ЗАКРЫТЬ» starts the application with (LibraryKit's `SteamRowAttach`).
    public static let steamCloseArgument = SteamRowAttach.closeArgument
    public static let steamCloseKey = "steam-close"
    /// Neither a window to show nor a panel: a start that only carries a word to the running one.
    public var bringsNothingForward: Bool { quitWindow || steamClose }

    public static let showKey = "show"
    public static let quitKey = "quit-window"
    public static let steamRowResetKey = "steam-row-reset"

    /// Reads what `handOver` wrote (the values arrive as property-list objects).
    public static func received(_ userInfo: [AnyHashable: Any]?) -> LaunchRequest {
        var request = LaunchRequest()
        if let name = userInfo?[showKey] as? String { request.show = ShowPlace(rawValue: name) }
        if let quit = userInfo?[quitKey] as? String, quit == "1" { request.quitWindow = true }
        if let close = userInfo?[steamCloseKey] as? String, close == "1" { request.steamClose = true }
        if let reset = userInfo?[steamRowResetKey] as? String, reset == "1" { request.steamRowReset = true }
        return request
    }
}
