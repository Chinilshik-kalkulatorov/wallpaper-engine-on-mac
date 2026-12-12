import Foundation
import LibraryKit

// 1.1.1 (docs/02-architecture.md, "Increment 13 contract: 1.1.1, the Steam row keeps itself"), the
// window's side: the keeper's service as the window runs it (`driftglass-steamrow service
// install|remove|status --json`), the two settings of `<support>/steamrow-settings.json`, and the
// panel that a reset of the row brings up («Перезапустить Steam» / «Не сейчас»). Everything here
// is plain values and an injectable runner: no test and no self-test step ever starts the real
// helper against the real Steam folder or installs the real label.

/// The settings file of the keeper (LibraryKit's type): `{"keep": bool, "onReset": "ask|restart|nothing"}`.
public typealias SteamRowSettings = LibraryKit.SteamRowSettings
/// One answer of `driftglass-steamrow service … --json` (LibraryKit's type).
public typealias SteamRowServiceReport = LibraryKit.SteamRowService.Report

/// The three verbs of the service.
public enum SteamRowServiceAction: String, Sendable, CaseIterable {
    case install, remove, status
}

/// What one run of `service` said: its JSON object, or why it could not be read.
public enum SteamRowServiceOutcome: Sendable, Equatable {
    case report(SteamRowServiceReport)
    case unreadable(String)

    public var report: SteamRowServiceReport? {
        if case .report(let report) = self { return report }
        return nil
    }

    /// Reads the one JSON object the helper prints (its last line that starts with a brace).
    public static func parse(output: String) -> SteamRowServiceOutcome {
        for line in output.split(whereSeparator: \.isNewline).reversed() {
            let text = line.trimmingCharacters(in: .whitespaces)
            guard text.hasPrefix("{"), let data = text.data(using: .utf8) else { continue }
            if let report = try? JSONDecoder().decode(SteamRowServiceReport.self, from: data) { return .report(report) }
        }
        return .unreadable(DisplayText.clean(output, limit: 200))
    }
}

/// The service as the window uses it. The application runs it; tests and the self-test put a
/// scripted one in.
public protocol SteamRowServiceRunning: Sendable {
    func run(_ action: SteamRowServiceAction) -> SteamRowServiceOutcome
}

/// `driftglass-steamrow service <action> --json` as a child process, through an injectable command
/// runner. The real label is the helper's default; it is used only by the installed bundle
/// (`main.swift` makes this only for `/Applications/<name>.app`, the real folders, no self-test).
/// `extraArguments` exist for a test label (`--label local.driftglass.steamrow.test-…`,
/// `--support`, `--launch-agents`, `--steam-root`).
public struct ProcessSteamRowService: SteamRowServiceRunning {
    public var path: String
    public var extraArguments: [String]
    public var runner: any CommandRunning

    public init(path: String, extraArguments: [String] = [], runner: any CommandRunning = SystemCommandRunner(timeout: 40)) {
        self.path = path
        self.extraArguments = extraArguments
        self.runner = runner
    }

    public func arguments(_ action: SteamRowServiceAction) -> [String] {
        ["service", action.rawValue, "--json"] + extraArguments
    }

    public func run(_ action: SteamRowServiceAction) -> SteamRowServiceOutcome {
        guard FileManager.default.isExecutableFile(atPath: path) else { return .unreadable(Text.steamRowHelperMissing) }
        let result = runner.run(path, arguments(action))
        if result.timedOut { return .unreadable(Text.steamRowServiceTimedOut) }
        return SteamRowServiceOutcome.parse(output: result.output)
    }
}

/// The service as the window last saw it.
public struct SteamRowServiceState: Sendable, Equatable {
    /// The last answer of the service (status, install or remove); nil when none could be read.
    public var report: SteamRowServiceReport?
    /// Why the answer could not be read.
    public var problem: String?
    public var at: Date

    public init(report: SteamRowServiceReport?, problem: String?, at: Date = Date()) {
        self.report = report
        self.problem = problem
        self.at = at
    }

    public init(_ outcome: SteamRowServiceOutcome, at: Date = Date()) {
        switch outcome {
        case .report(let report): self.init(report: report, problem: nil, at: at)
        case .unreadable(let why): self.init(report: nil, problem: why, at: at)
        }
    }
}

// MARK: - The panel

/// The panel of a reset row (rule 3): first the question, then the steps of the restart, then its
/// result. The model holds it; the window draws it as a sheet on its window, or as a panel of its
/// own when no window is open (a process started only for it).
public struct RowResetPanel: Sendable, Equatable {
    public enum Stage: Sendable, Equatable {
        /// «Перезапустить Steam» / «Не сейчас», with the check box.
        case question
        /// The restart runs; its steps show.
        case running
        /// The restart has ended; `result` says how.
        case finished
    }

    public enum StepState: Sendable, Equatable {
        case waiting, active, done, failed
    }

    public struct Step: Sendable, Equatable {
        public var title: String
        public var state: StepState
    }

    public static let quitStep = 0
    public static let patchStep = 1
    public static let startStep = 2

    public var stage: Stage = .question
    /// The text of the question (the contract's words).
    public var text = Text.rowResetText
    /// Set when the restart was chosen in «Настройки» but an application runs or updates in
    /// Steam: why the panel asks after all.
    public var busyNote: String?
    /// «Больше не спрашивать: перезапускать Steam сразу».
    public var dontAskAgain = false
    public var steps: [Step] = [
        Step(title: Text.rowResetStepQuitting, state: .waiting),
        Step(title: Text.rowResetStepPatched, state: .waiting),
        Step(title: Text.rowResetStepStarting, state: .waiting),
    ]
    /// A line under the steps while the restart runs (Steam did not quit in time, …).
    public var note: String?
    /// «Закрыть Steam»: offered when the client has not ended 60 s after `steam://exit`; it is
    /// carried out only on his click.
    public var offersCloseSteam = false
    /// The client was asked to close through `NSRunningApplication.terminate` (his click).
    public var closeSteamAsked = false
    /// The result of the restart, read back from the helper's `status`.
    public var result: String?
    public var resultIsError = false
    /// The application's process was started only for this panel (`--steam-row-reset` with no
    /// running instance): it ends when the panel is closed or the restart has finished.
    public var standalone = false

    public init(standalone: Bool = false, busyNote: String? = nil) {
        self.standalone = standalone
        self.busyNote = busyNote
    }

    public var isRunning: Bool { stage == .running }
}
