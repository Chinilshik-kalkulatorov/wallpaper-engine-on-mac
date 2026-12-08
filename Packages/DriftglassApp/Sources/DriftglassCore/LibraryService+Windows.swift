import Foundation
import LibraryKit

// Increment 9 through the one door to LibraryKit: «Перенести с Windows…» (scan and transfer), the
// download plan in batches (the calibration of the Steam console from `workshop_log.txt`) and the
// progress of the plan per item. Every call blocks and is meant for `LibraryService.run`.

public typealias WindowsScan = LibraryKit.WindowsScan
public typealias WindowsImportResult = LibraryKit.WindowsImportResult
public typealias WindowsTransferProgress = LibraryKit.WindowsTransferProgress
public typealias WindowsNote = LibraryKit.WindowsNote
public typealias ConsoleCalibration = LibraryKit.ConsoleCalibration
public typealias ConsoleBatchCheck = LibraryKit.ConsoleBatchCheck
public typealias DownloadProgress = LibraryKit.DownloadProgress
public typealias SteamAddresses = LibraryKit.SteamAddresses

/// A flag the window sets («Остановить») and the transfer asks between items. Safe from any thread.
public final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var set = false

    public init() {}

    public var isSet: Bool { lock.withLock { set } }
    public func raise() { lock.withLock { set = true } }
}

/// The next line of the download plan for the console: up to the calibration's number of
/// commands joined by "; ". `workshopIDs` is empty when nothing is left to ask for.
public struct ConsoleBatch: Sendable, Equatable {
    public var workshopIDs: [String] = []
    public var line = ""
    /// What the wallpapers of the line take, as far as their sizes are known.
    public var bytes: Int64 = 0
    public var calibration = ConsoleCalibration()
    /// Wanted wallpapers left out of the line because the log shows them asked for or arriving.
    public var inProgress = 0
    /// Wanted wallpapers that do not fit above the free-space floor or have no known size.
    public var notFitting = 0

    public init() {}
    public var isEmpty: Bool { workshopIDs.isEmpty }
}

/// The plan per item: every wanted, not public or downloaded wallpaper of the plan, in plan order,
/// with what the log and the library say about it.
public struct DownloadProgressReport: Sendable, Equatable {
    public struct Row: Sendable, Equatable {
        public var workshopID: String
        public var title: String
        public var progress: DownloadProgress
    }

    public var rows: [Row] = []
    /// `workshop_log.txt` exists (without it nothing can be requested, as far as the app can see).
    public var logFound = false

    public init(rows: [Row] = [], logFound: Bool = false) {
        self.rows = rows
        self.logFound = logFound
    }

    public func count(_ state: DownloadProgress.State) -> Int { rows.filter { $0.progress.state == state }.count }
    /// Rows the log speaks of in the window that was asked for: requested at some point (also
    /// those that arrived in the library since), or with a start or a result.
    public var active: [Row] { rows.filter { $0.progress.requestedAt != nil || $0.progress.eventAt != nil } }
}

extension LibraryService {
    /// The options of «Перенести с Windows…»: the contract's floor (6 GiB) unless a test names
    /// another, and the library's verification of copies.
    var windowsOptions: WindowsTransferOptions {
        var options = WindowsTransferOptions()
        options.verification = environment.verification
        if let floor = environment.windowsFloorBytes { options.floorBytes = floor }
        return options
    }

    /// Looks at the chosen folders and files, read only, and says what a transfer would do.
    public func windowsScan(_ paths: [String]) throws -> WindowsScan {
        try store().windowsScan(paths.map { URL(fileURLWithPath: $0) }, options: windowsOptions)
    }

    /// Carries the transfer out. `progress` is called on the library queue after each step;
    /// `cancel` is asked between items. The selection of the monitors is returned, never applied.
    public func windowsImport(_ paths: [String], progress: @escaping @Sendable (WindowsTransferProgress) -> Void,
                              cancel: CancelFlag) throws -> WindowsImportResult {
        try store().windowsImport(paths.map { URL(fileURLWithPath: $0) }, options: windowsOptions,
                                  progress: { progress($0) }, shouldCancel: { cancel.isSet })
    }

    // MARK: - The console in batches

    public func consoleCalibration() throws -> ConsoleCalibration {
        try store().consoleCalibration()
    }

    /// Forgets what was found: the next copy is a trial line again.
    public func resetConsoleCalibration() throws -> ConsoleCalibration {
        let store = try store()
        try store.resetConsoleCalibration()
        return try store.consoleCalibration()
    }

    /// What the log says, or nil when there is no log or it cannot be read (the plan is then made
    /// as though nothing had been asked for).
    func logSignals() -> SteamLogSignals? {
        guard let signals = try? bridge().workshopLogSignals() else { return nil }
        return signals
    }

    /// The next line for the console: the wanted wallpapers of the plan that fit above the floor,
    /// in plan order, without those the log shows asked for, arriving or downloaded since `since`;
    /// as many as the calibration allows (3 while it is not known, 50 for batches, 1 for single
    /// commands). Its ids are empty when nothing is left to ask for.
    public func nextConsoleBatch(since: Date) throws -> ConsoleBatch {
        let store = try store()
        let calibration = try store.consoleCalibration()
        var plan = try store.sizePlan(order: .favouritesFirst)
        let wanted = plan.rows.filter { $0.status == .wanted || $0.status == .notPublic }.map(\.workshopID)
        let progress = try store.downloadProgress(workshopIDs: wanted, signals: logSignals(), since: since)
        let busy = Set(progress.filter { [.requested, .downloading, .downloaded].contains($0.state) }.map(\.workshopID))
        plan.rows = plan.rows.filter { !busy.contains($0.workshopID) }
        var options = LibraryStore.CommandOptions()
        options.fittingOnly = true
        options.commandsPerLine = calibration.commandsPerLine
        options.limit = calibration.commandsPerLine
        let commands = try LibraryStore.downloadCommands(plan: plan, options: options)
        var batch = ConsoleBatch()
        batch.calibration = calibration
        batch.inProgress = busy.count
        batch.notFitting = commands.skippedNotFitting
        guard let first = commands.batches.first else { return batch }
        let sizes = Dictionary(plan.rows.map { ($0.workshopID, $0.sizeBytes ?? 0) }, uniquingKeysWith: { first, _ in first })
        batch.workshopIDs = first.workshopIDs
        batch.line = first.line
        batch.bytes = first.workshopIDs.reduce(Int64(0)) { $0 + (sizes[$1] ?? 0) }
        return batch
    }

    /// Reads the log for the ids of a line copied at `copiedAt` and keeps what it shows.
    public func checkConsoleBatch(workshopIDs: [String], copiedAt: Date) throws -> ConsoleBatchCheck {
        try store().checkConsoleBatch(workshopIDs: workshopIDs, copiedAt: copiedAt, bridge: bridge())
    }

    // MARK: - Progress per item

    /// Every row of the plan that is wanted, not public or downloaded, with what the log says
    /// about it since `since` and whether the library holds it.
    public func downloadProgress(since: Date) throws -> DownloadProgressReport {
        let store = try store()
        let plan = try store.sizePlan(order: .favouritesFirst)
        let rows = plan.rows.filter { $0.status == .wanted || $0.status == .notPublic || $0.status == .present }
        let signals = logSignals()
        let states = try store.downloadProgress(workshopIDs: rows.map(\.workshopID), signals: signals, since: since)
        let byID = Dictionary(states.map { ($0.workshopID, $0) }, uniquingKeysWith: { first, _ in first })
        var report = DownloadProgressReport(logFound: signals != nil)
        for row in rows {
            guard let progress = byID[row.workshopID] else { continue }
            let title = DisplayText.clean(row.title)
            report.rows.append(DownloadProgressReport.Row(workshopID: row.workshopID, title: title.isEmpty ? row.workshopID : title, progress: progress))
        }
        return report
    }
}
