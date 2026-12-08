import Foundation

/// What the download logs say about app 431960. The logs are read for nothing else.
public struct SteamLogSignals: Sendable, Equatable {
    public enum ItemEvent: Sendable, Equatable {
        case started(at: Date?)
        case finished(result: String, at: Date?)

        public var isOK: Bool {
            if case .finished(let result, _) = self { return result.uppercased() == "OK" }
            return false
        }
    }

    /// One line of `console_log.txt` about a depot download (`download_depot`, `download_item`).
    public enum DepotEvent: Sendable, Equatable {
        /// `Downloading depot 431961 (…) ...`: a download of the base depot began.
        case started(at: Date?)
        /// `Depot download complete : "<folder>" (manifest …)`. The folder is written with `/` as
        /// the only separator (the client mixes `/` and `\`).
        case completed(path: String, at: Date?)
        /// `Depot download failed : <reason>` while a download of the base depot was running.
        case failed(reason: String, at: Date?)
    }

    /// What the console log says about one depot folder.
    public struct DepotEvidence: Sendable, Equatable {
        /// True when a `Depot download complete` line names the folder.
        public var completionLogged = false
        /// The stamp of the last such line.
        public var completedAt: Date?
        /// True when a download of the base depot began after that line and no end is logged.
        public var inProgress = false
        public var startedAt: Date?
        /// The reason of a failure that is the last end logged for the base depot.
        public var failure: String?
        public var failedAt: Date?

        public init() {}
    }

    /// The last event per Workshop id in `workshop_log.txt`.
    public var itemEvents: [String: ItemEvent] = [:]
    /// The stamp of the last `Download item <id> requested by app` line per Workshop id (increment
    /// 9): what the console wrote when a `workshop_download_item` command reached the client. Lines
    /// without a readable stamp are not kept here. Seen in the real log of this Mac on 2026-11-28.
    /// This does not change `itemEvents`, so the bridge decides about a folder as before.
    public var requestedAt: [String: Date] = [:]
    /// When `content_log.txt` last showed an update of the app starting without a later end.
    public var appUpdateStartedAt: Date?
    public var appUpdateInProgress = false
    /// When `content_log.txt` last showed an update of the app ending well (`finished update`,
    /// `fully installed`). A cancelled update does not count.
    public var appUpdateEndedAt: Date?
    /// The depot downloads in `console_log.txt`, oldest first.
    public var depotEvents: [DepotEvent] = []

    public init() {}

    /// Lines look like `[2026-11-18 03:12:45] [AppID 431960] Download item 123 result : OK` and
    /// `[…] [AppID 431960] Starting Workshop download job (requested item 123 )`. Both were seen
    /// in the real log of this Mac on 2026-11-28 (`docs/03-library-recovery.md`).
    public mutating func readWorkshopLog(_ text: String) {
        for line in SteamLogSignals.lines(of: text) {
            guard line.contains(SteamGate.appID) else { continue }
            let stamp = SteamLogSignals.timestamp(of: line)
            if let range = line.range(of: "Download item "), let resultRange = line.range(of: " result : ") , range.upperBound <= resultRange.lowerBound {
                let idText = line[range.upperBound..<resultRange.lowerBound]
                if let id = WorkshopID.normalize(String(idText)) {
                    let result = line[resultRange.upperBound...].trimmingCharacters(in: .whitespaces)
                    itemEvents[id] = .finished(result: String(result.prefix(200)), at: stamp)
                }
            } else if let range = line.range(of: "Download item "), let requestRange = line.range(of: " requested by app"),
                      range.upperBound <= requestRange.lowerBound {
                let idText = line[range.upperBound..<requestRange.lowerBound]
                if let id = WorkshopID.normalize(String(idText)), let stamp {
                    requestedAt[id] = max(requestedAt[id] ?? stamp, stamp)
                }
            } else if let range = line.range(of: "requested item ") {
                let digits = line[range.upperBound...].prefix(while: { $0.isASCII && $0.isNumber })
                if let id = WorkshopID.normalize(String(digits)) {
                    itemEvents[id] = .started(at: stamp)
                }
            }
        }
    }

    /// Lines look like `AppID 431960 update started : …`, `AppID 431960 finished update, …`,
    /// `AppID 431960 update canceled : …` and `AppID 431960 scheduler finished : removed from
    /// schedule (result No Error, state 0x0)`.
    ///
    /// Seen in the real log of this Mac on 2026-11-28: a Workshop download writes `update started`
    /// and ends with `scheduler finished`, never with `finished update`; `download_depot` writes
    /// `update started` and no end at all (its end is in `console_log.txt`). So `scheduler
    /// finished` ends what was running, and it is no word about the base depot: it does not set
    /// `appUpdateEndedAt`.
    public mutating func readContentLog(_ text: String) {
        let marker = "AppID \(SteamGate.appID) "
        for line in SteamLogSignals.lines(of: text) {
            guard let range = line.range(of: marker) else { continue }
            let rest = line[range.upperBound...]
            if rest.hasPrefix("update started") {
                appUpdateInProgress = true
                appUpdateStartedAt = SteamLogSignals.timestamp(of: line)
            } else if rest.hasPrefix("finished update") || rest.hasPrefix("fully installed") {
                appUpdateInProgress = false
                appUpdateEndedAt = SteamLogSignals.timestamp(of: line)
            } else if rest.hasPrefix("update canceled") || rest.hasPrefix("scheduler finished") {
                appUpdateInProgress = false
            }
        }
    }

    /// Lines look like
    /// `[2026-11-28 11:01:47] Downloading depot 431961 (6301 files, 359 MB) ... ` and
    /// `[2026-11-28 11:02:12] Depot download complete : "/…/MacOS\steamapps\content\app_431960\depot_431961" (manifest 5060075082323178717) `
    /// (both seen in the real log of this Mac on 2026-11-28; the folder really is written with
    /// both separators). A failure is `Depot download failed : <reason>` by the client's own
    /// strings; that line has not been seen in a real log.
    ///
    /// Only these lines are looked at. Of a completion only folders inside `app_431960` are kept;
    /// a failure is kept only while a download of the base depot is running, because the line
    /// does not say which download failed.
    public mutating func readConsoleLog(_ text: String) {
        let startMarker = "Downloading depot "
        let completeMarker = "Depot download complete : \""
        let failedMarker = "Depot download failed"
        var baseRunning = false
        if case .started? = depotEvents.last { baseRunning = true }
        for line in SteamLogSignals.lines(of: text) {
            if let range = line.range(of: completeMarker) {
                let rest = line[range.upperBound...]
                guard let quote = rest.firstIndex(of: "\"") else { continue }
                let path = SteamLogSignals.slashPath(String(rest[..<quote]))
                let components = path.split(separator: "/", omittingEmptySubsequences: true)
                guard components.count >= 2, components[components.count - 2].lowercased() == "app_\(SteamGate.appID)" else { continue }
                depotEvents.append(.completed(path: path, at: SteamLogSignals.timestamp(of: line)))
                if components.last?.lowercased() == "depot_\(SteamGate.baseDepotID)" { baseRunning = false }
            } else if let range = line.range(of: startMarker) {
                let digits = line[range.upperBound...].prefix(while: { $0.isASCII && $0.isNumber })
                guard digits == SteamGate.baseDepotID else { continue }
                depotEvents.append(.started(at: SteamLogSignals.timestamp(of: line)))
                baseRunning = true
            } else if let range = line.range(of: failedMarker), baseRunning {
                var reason = line[range.upperBound...].trimmingCharacters(in: .whitespaces)
                if reason.hasPrefix(":") { reason = String(reason.dropFirst()).trimmingCharacters(in: .whitespaces) }
                depotEvents.append(.failed(reason: String(reason.prefix(200)), at: SteamLogSignals.timestamp(of: line)))
                baseRunning = false
            }
        }
    }

    /// A folder as the console log writes it, with `/` as the only separator and none at the end.
    static func slashPath(_ raw: String) -> String {
        var path = raw.replacingOccurrences(of: "\\", with: "/")
        while path.contains("//") { path = path.replacingOccurrences(of: "//", with: "/") }
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        return path
    }

    /// What the console log says about the depot folder at `folderPath` (canonical). A download of
    /// the base depot that began after the folder's completion counts against it, whichever folder
    /// it writes into: the start line names no folder.
    public func depotEvidence(forFolder folderPath: String) -> DepotEvidence {
        let key = PathTools.comparisonKey(SteamLogSignals.slashPath(folderPath))
        var evidence = DepotEvidence()
        for event in depotEvents {
            switch event {
            case .started(let at):
                evidence.inProgress = true
                evidence.startedAt = at
                evidence.failure = nil
                evidence.failedAt = nil
            case .completed(let path, let at):
                let isBase = path.split(separator: "/").last?.lowercased() == "depot_\(SteamGate.baseDepotID)"
                if isBase {
                    evidence.inProgress = false
                    evidence.failure = nil
                    evidence.failedAt = nil
                }
                if PathTools.comparisonKey(PathTools.canonical(path)) == key || PathTools.comparisonKey(path) == key {
                    evidence.completionLogged = true
                    evidence.completedAt = at
                }
            case .failed(let reason, let at):
                evidence.inProgress = false
                evidence.failure = reason
                evidence.failedAt = at
            }
        }
        return evidence
    }

    /// The lines of a log. Steam writes its logs with CR LF, on a Mac too (seen 2026-11-28), and
    /// in Swift that pair is one `Character`, equal to neither `"\n"` nor `"\r"`.
    static func lines(of text: String) -> [Substring] {
        text.split(whereSeparator: \.isNewline)
    }

    /// The `[yyyy-MM-dd HH:mm:ss]` stamp at the start of a log line, in the local time zone.
    static func timestamp(of line: Substring) -> Date? {
        guard line.hasPrefix("["), let end = line.firstIndex(of: "]") else { return nil }
        let inside = line[line.index(after: line.startIndex)..<end]
        let numbers = inside.split(whereSeparator: { !($0.isASCII && $0.isNumber) }).compactMap { Int($0) }
        guard numbers.count == 6 else { return nil }
        var components = DateComponents()
        components.year = numbers[0]
        components.month = numbers[1]
        components.day = numbers[2]
        components.hour = numbers[3]
        components.minute = numbers[4]
        components.second = numbers[5]
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone.current
        return calendar.date(from: components)
    }
}

/// One thing Steam has downloaded for app 431960.
public struct SteamDownload: Sendable, Equatable {
    public enum Kind: String, Sendable, Codable {
        /// `steamapps/workshop/content/431960/<id>/`
        case workshopItem
        /// `steamapps/content/app_431960/item_<id>/`
        case depotItem
        /// The base installation: `steamapps/content/app_431960/depot_431961/` (a depot download),
        /// or, with `isRowInstall`, the installed row `steamapps/common/wallpaper_engine/`.
        case baseDepot
    }

    public enum LibraryState: String, Sendable, Codable {
        /// Not in the library.
        case new
        /// In the library and unchanged since it was imported.
        case imported
        /// In the library, and the files in the Steam folder differ from what was imported.
        case changed
        /// The owner removed our copy; the same files are still in the Steam folder. It is not
        /// imported again unless it is asked for by id.
        case removed
    }

    public var kind: Kind
    public var workshopID: String?
    public var location: SteamGate.Location
    public var hasProject: Bool
    /// True when the folder holds `assets/shaders`.
    public var isBase: Bool
    public var fileCount: Int
    public var totalBytes: Int64
    /// Seconds since 1970 of the newest change in the tree.
    public var newestChange: Double
    public var sourceDigest: String
    public var isComplete: Bool
    /// Why the download does not count as complete yet.
    public var reasons: [String]
    /// The same reasons, one for one, with what they are made of (`SteamWaitReason`).
    public var waitReasons: [SteamWaitReason] = []
    public var notes: [String]
    public var libraryState: LibraryState?
    /// True when Steam itself said the download ended: for an item the Workshop manifest or a
    /// logged OK; for the base installation (and an `item_<id>` folder) the line `Depot download
    /// complete` of `console_log.txt` that names the folder, not older than the folder's last
    /// change, or an update of app 431960 logged as finished after the last change. A complete
    /// download without it was accepted on the quiet period alone.
    public var endSignal: Bool = false
    /// For a Workshop item: the manifest the client's `appworkshop_431960.acf` names for the files
    /// it has installed (amendment of 2026-12-02). Nil when the client's file does not list it.
    public var installedManifest: String? = nil
    /// For the installed row: the build the client's `appmanifest_431960.acf` names.
    public var buildID: String? = nil

    /// True for the base installation that is the installed row of app 431960, not a depot download.
    public var isRowInstall: Bool { location.rule == .rowInstall }
}

extension SteamDownload: Encodable {
    private enum CodingKeys: String, CodingKey {
        case kind, workshopID, path, rootKind, hasProject, isBase, fileCount, totalBytes, newestChange, isComplete, reasons, waitReasons, notes, libraryState, endSignal
        case installedManifest, buildID, rowInstall
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(kind, forKey: .kind)
        try container.encodeIfPresent(workshopID, forKey: .workshopID)
        try container.encode(location.path, forKey: .path)
        try container.encode(location.root.kind, forKey: .rootKind)
        try container.encode(hasProject, forKey: .hasProject)
        try container.encode(isBase, forKey: .isBase)
        try container.encode(fileCount, forKey: .fileCount)
        try container.encode(totalBytes, forKey: .totalBytes)
        try container.encode(Int64(newestChange), forKey: .newestChange)
        try container.encode(isComplete, forKey: .isComplete)
        try container.encode(reasons, forKey: .reasons)
        try container.encode(waitReasons, forKey: .waitReasons)
        try container.encode(notes, forKey: .notes)
        try container.encodeIfPresent(libraryState, forKey: .libraryState)
        try container.encode(endSignal, forKey: .endSignal)
        try container.encodeIfPresent(installedManifest, forKey: .installedManifest)
        try container.encodeIfPresent(buildID, forKey: .buildID)
        if isRowInstall { try container.encode(true, forKey: .rowInstall) }
    }
}

/// Why a download in the Steam folders is not taken yet, in a shape a client can put into its
/// own words (the window shows them in Russian). `text` is the reason as LibraryKit says it,
/// the same line as in `SteamDownload.reasons`; the other fields carry what the line is made of.
public struct SteamWaitReason: Sendable, Equatable, Codable {
    public enum Code: String, Sendable, Codable, CaseIterable {
        /// An item folder without `project.json` yet.
        case noProject = "no-project"
        /// The base installation without `assets/shaders` yet.
        case noShaders = "no-shaders"
        /// Something in the folder changed `seconds` ago; `waitSeconds` without a change are needed.
        case changedRecently = "changed-recently"
        /// `count` temporary or partial files; the first names are in `detail`.
        case partialFiles = "partial-files"
        /// `workshop_log.txt`: the last download ended with the result in `detail`, which is not OK.
        case workshopResult = "workshop-result"
        /// `workshop_log.txt`: a download started and no result is logged yet.
        case workshopStarted = "workshop-started"
        /// The Workshop manifest does not list the item as installed.
        case notInManifest = "not-in-manifest"
        /// `content_log.txt`: an update of the app started and no end is logged yet.
        case appUpdateRunning = "app-update-running"
        /// `console_log.txt`: Steam logged that the download of the base depot failed (`detail`).
        case depotFailed = "depot-failed"
        /// `console_log.txt`: the download of the base depot started and its end is not logged yet.
        case depotRunning = "depot-running"
        /// `console_log.txt`: the download of the base depot started long ago and never ended.
        case depotStalled = "depot-stalled"
        /// No log says anything about the end; `waitSeconds` without a change are needed,
        /// `seconds` have passed.
        case noEndLogged = "no-end-logged"
        /// Another copy of the same item in the Steam folders is newer.
        case newerCopy = "newer-copy"
        /// The folder could not be read (`detail`).
        case unreadable
        /// Seen in this state for the first time; taken when the next look finds it unchanged.
        case firstSeen = "first-seen"
        /// The files changed while they were being copied.
        case changedWhileCopying = "changed-while-copying"
    }

    public var code: Code
    public var text: String
    public var seconds: Int?
    public var waitSeconds: Int?
    public var count: Int?
    public var detail: String?
    /// Set for a reason that does not keep the download out for good: after this many seconds
    /// without a change the folder is taken anyway.
    public var acceptedAfterSeconds: Int?
    /// The line for the Steam console that sets the download going again, where one helps.
    public var command: String?

    public init(_ code: Code, _ text: String, seconds: Int? = nil, waitSeconds: Int? = nil, count: Int? = nil, detail: String? = nil,
                acceptedAfterSeconds: Int? = nil, command: String? = nil) {
        self.code = code
        self.text = text
        self.seconds = seconds
        self.waitSeconds = waitSeconds
        self.count = count
        self.detail = detail
        self.acceptedAfterSeconds = acceptedAfterSeconds
        self.command = command
    }

    /// The console line that downloads the base installation.
    public static let baseCommand = "download_depot \(SteamGate.appID) \(SteamGate.baseDepotID)"
}

public struct SteamScan: Sendable, Encodable {
    public struct RootReport: Sendable, Encodable, Equatable {
        public var path: String
        public var kind: SteamGate.RootKind
        public var hasWorkshopContent: Bool
        public var hasDepotContent: Bool
        public var hasWorkshopManifest: Bool
        /// True when the root holds the install folder of the row (`common/wallpaper_engine`).
        public var hasRowInstall: Bool = false
    }

    public var steamRoot: String
    public var steamRootExists: Bool
    public var roots: [RootReport] = []
    public var downloads: [SteamDownload] = []
    public var notes: [String] = []

    public var completeDownloads: [SteamDownload] { downloads.filter(\.isComplete) }
}

/// Finds what Steam has downloaded for Wallpaper Engine and decides whether each download is
/// complete. Reads only through `SteamGate`; writes nothing anywhere.
public struct SteamBridge: Sendable {
    public struct Policy: Sendable {
        /// A download counts as complete only after this long without a change in its folder.
        public var quietSeconds: Double = 60
        /// When something speaks against completeness (a temporary file, a log line, an item the
        /// manifest does not list), the folder is accepted only after this long without a change.
        public var longQuietSeconds: Double = 900
        /// The base installation (depot 431961, about 0.8 GB) when no log says anything about its
        /// download (the lines have left `console_log.txt`, or the folder was filled by another
        /// program): accepted only after this long without a change, as provisional. A stalled
        /// download leaves preallocated files that look finished; a short quiet period would hand
        /// scene hosts a broken assets folder. With the end logged in `console_log.txt` the base
        /// installation is taken after `quietSeconds`; with a start logged there and no end it is
        /// not taken at all.
        public var depotQuietSeconds: Double = 3600
        /// Log lines older than this say nothing about a running download.
        public var logWindowSeconds: Double = 3600
        public var logTailBytes = 256 * 1024
        /// File name endings that mark a temporary or partial file (compared without regard to case).
        public var partialSuffixes = [".tmp", ".temp", ".part", ".partial", ".download", ".downloading", ".crdownload", ".incomplete"]

        public init() {}
    }

    public private(set) var gate: SteamGate
    public var policy: Policy
    public var now: @Sendable () -> Date
    private var libraryFolderNotes: [String]

    public init(steamRoot: URL = SteamGate.defaultSteamRoot, policy: Policy = Policy(),
                now: @escaping @Sendable () -> Date = { Date() }) {
        var gate = SteamGate(steamRoot: steamRoot)
        libraryFolderNotes = gate.addLibraryFolders()
        self.gate = gate
        self.policy = policy
        self.now = now
    }

    struct CompletenessInput {
        var kind: SteamDownload.Kind
        var hasProject: Bool
        var isBase: Bool
        var newestChange: Date
        var partialFiles: [String]
        var totalBytes: Int64
        var manifestPresent: Bool
        var manifestEntry: WorkshopManifest.Installed?
        var itemEvent: SteamLogSignals.ItemEvent?
        var appUpdateStartedAt: Date?
        var appUpdateInProgress: Bool
        var now: Date
        var appUpdateEndedAt: Date? = nil
        /// What `console_log.txt` says about this folder (depot folders only).
        var depot = SteamLogSignals.DepotEvidence()
    }

    /// The decision, kept free of file access so that it can be tested on its own.
    static func decide(_ input: CompletenessInput, policy: Policy) -> (complete: Bool, reasons: [String], notes: [String], endSignal: Bool) {
        let decision = decideInDetail(input, policy: policy)
        return (decision.complete, decision.reasons.map(\.text), decision.notes, decision.endSignal)
    }

    /// `decide` with every reason in the shape of `SteamWaitReason`.
    static func decideInDetail(_ input: CompletenessInput, policy: Policy) -> (complete: Bool, reasons: [SteamWaitReason], notes: [String], endSignal: Bool) {
        var hard: [SteamWaitReason] = []
        var soft: [SteamWaitReason] = []
        var notes: [String] = []
        var endSignal = false
        let age = input.now.timeIntervalSince(input.newestChange)

        switch input.kind {
        case .workshopItem, .depotItem:
            if !input.hasProject { hard.append(SteamWaitReason(.noProject, "no project.json yet")) }
        case .baseDepot:
            if !input.isBase { hard.append(SteamWaitReason(.noShaders, "assets/shaders is not there yet")) }
        }
        if age < policy.quietSeconds {
            let seconds = max(0, Int(age.rounded()))
            hard.append(SteamWaitReason(.changedRecently, "changed \(seconds) s ago; waiting for \(Int(policy.quietSeconds)) s without changes",
                                        seconds: seconds, waitSeconds: Int(policy.quietSeconds)))
        }

        if !input.partialFiles.isEmpty {
            let shown = input.partialFiles.prefix(3).joined(separator: ", ")
            soft.append(SteamWaitReason(.partialFiles, "temporary or partial files: \(shown)\(input.partialFiles.count > 3 ? " and \(input.partialFiles.count - 3) more" : "")",
                                        count: input.partialFiles.count, detail: shown))
        }
        func recent(_ date: Date?) -> Bool {
            guard let date else { return true }
            return input.now.timeIntervalSince(date) < policy.logWindowSeconds
        }
        if input.kind == .workshopItem {
            var confirmed = false
            if let entry = input.manifestEntry {
                confirmed = true
                notes.append("appworkshop_\(SteamGate.appID).acf lists the item as installed")
                if let size = entry.size, size != input.totalBytes {
                    notes.append("the manifest says \(size) bytes, the folder holds \(input.totalBytes)")
                }
            }
            switch input.itemEvent {
            case .finished(let result, let at)?:
                if result.uppercased() == "OK" {
                    confirmed = true
                    notes.append("workshop_log.txt: download result OK")
                } else if recent(at) {
                    soft.append(SteamWaitReason(.workshopResult, "workshop_log.txt: the last download result was \"\(result)\"", detail: result))
                }
            case .started(let at)?:
                if recent(at) { soft.append(SteamWaitReason(.workshopStarted, "workshop_log.txt: a download started and no result is logged yet")) }
            case nil:
                break
            }
            if input.manifestPresent, input.manifestEntry == nil, !confirmed {
                soft.append(SteamWaitReason(.notInManifest, "appworkshop_\(SteamGate.appID).acf does not list the item as installed"))
            }
            endSignal = confirmed
        }
        // The console log names the folder of a depot download that ended. The line counts when
        // the folder did not change after it (log stamps have whole seconds) and, for the base
        // depot, no new download of it began since.
        var consoleEnd = false
        if input.kind != .workshopItem, input.depot.completionLogged, let completed = input.depot.completedAt,
           completed.timeIntervalSince(input.newestChange) >= -2, !(input.kind == .baseDepot && input.depot.inProgress) {
            consoleEnd = true
            endSignal = true
            notes.append("console_log.txt: Steam logged the end of this download")
        }
        if input.kind != .workshopItem, !consoleEnd, input.appUpdateInProgress, recent(input.appUpdateStartedAt) {
            soft.append(SteamWaitReason(.appUpdateRunning, "content_log.txt: an update of app \(SteamGate.appID) started and no end is logged yet"))
        }
        if input.kind == .baseDepot, !consoleEnd {
            if let failure = input.depot.failure {
                // The last word of the console about the depot is a failure: what lies in the
                // folder is whatever the download left. No quiet period makes that complete.
                hard.append(SteamWaitReason(.depotFailed, "console_log.txt: Steam logged that the download of depot \(SteamGate.baseDepotID) failed (\(failure)); type download_depot \(SteamGate.appID) \(SteamGate.baseDepotID) in the Steam console again",
                                            detail: failure, command: SteamWaitReason.baseCommand))
            } else if input.depot.inProgress {
                // A start with no end. While it is fresh the download is running; later Steam was
                // closed or the download stalled. Either way the folder is not complete.
                if recent(input.depot.startedAt) {
                    hard.append(SteamWaitReason(.depotRunning, "console_log.txt: the download of depot \(SteamGate.baseDepotID) started and Steam has not logged its end yet"))
                } else {
                    hard.append(SteamWaitReason(.depotStalled, "console_log.txt: the download of depot \(SteamGate.baseDepotID) started and Steam never logged its end; type download_depot \(SteamGate.appID) \(SteamGate.baseDepotID) in the Steam console again (Steam goes on where it stopped)",
                                                command: SteamWaitReason.baseCommand))
                }
            } else if !input.appUpdateInProgress, let ended = input.appUpdateEndedAt, ended.timeIntervalSince(input.newestChange) >= -2 {
                // An update of the app logged as finished no earlier than the last change of the folder.
                endSignal = true
                notes.append("content_log.txt: the update of app \(SteamGate.appID) is logged as finished")
            } else if age < policy.depotQuietSeconds {
                if age >= policy.quietSeconds {
                    hard.append(SteamWaitReason(.noEndLogged, "no end of the download is logged; waiting for \(Int(policy.depotQuietSeconds / 60)) min without changes (\(Int(age / 60)) min so far)",
                                                seconds: max(0, Int(age)), waitSeconds: Int(policy.depotQuietSeconds)))
                }
            } else {
                notes.append("no end of the download is logged; accepted after \(Int(age / 60)) min without changes, as provisional")
            }
        }

        if hard.isEmpty, !soft.isEmpty, age >= policy.longQuietSeconds {
            notes.append("accepted after \(Int(age / 60)) min without changes although: " + soft.map(\.text).joined(separator: "; "))
            soft = []
        } else if !soft.isEmpty {
            soft = soft.map { reason in
                var accepted = reason
                accepted.text = "\(reason.text) (accepted after \(Int(policy.longQuietSeconds / 60)) min without changes)"
                accepted.acceptedAfterSeconds = Int(policy.longQuietSeconds)
                return accepted
            }
        }
        let reasons = hard + soft
        return (reasons.isEmpty, reasons, notes, endSignal)
    }

    private func isPartialName(_ path: String) -> Bool {
        let lower = path.lowercased()
        return policy.partialSuffixes.contains { lower.hasSuffix($0) }
    }

    /// Looks at every place where a download for app 431960 can land.
    public func scan() -> SteamScan {
        let steamRoot = gate.steamRoot
        var scan = SteamScan(steamRoot: steamRoot.path, steamRootExists: FileTree.entryKind(atPath: steamRoot.path) == .directory)
        scan.notes = libraryFolderNotes
        guard scan.steamRootExists else {
            scan.notes.append("the Steam folder \(steamRoot.path) does not exist")
            return scan
        }
        let moment = now()

        var signals = SteamLogSignals()
        for name in ["logs/workshop_log.txt", "logs/content_log.txt", "logs/console_log.txt"] {
            guard let location = try? gate.location(in: steamRoot, name), gate.entryKind(location) == .file else { continue }
            do {
                let text = try gate.readTail(location, maximumBytes: policy.logTailBytes)
                switch name {
                case "logs/workshop_log.txt": signals.readWorkshopLog(text)
                case "logs/content_log.txt": signals.readContentLog(text)
                default: signals.readConsoleLog(text)
                }
            } catch {
                scan.notes.append("\(name) could not be read: \(error)")
            }
        }

        for root in gate.roots {
            var report = SteamScan.RootReport(path: root.path, kind: root.kind, hasWorkshopContent: false, hasDepotContent: false, hasWorkshopManifest: false)
            var manifest: WorkshopManifest?
            if let location = try? gate.location(in: root, "steamapps/workshop/appworkshop_\(SteamGate.appID).acf"), gate.entryKind(location) == .file {
                do {
                    manifest = WorkshopManifest(root: try VDF.parse(try gate.readText(location), quotingKeys: false))
                    report.hasWorkshopManifest = true
                } catch {
                    scan.notes.append("\(location.path) could not be read: \(error)")
                }
            }

            if let base = try? gate.location(in: root, "steamapps/workshop/content/\(SteamGate.appID)"), gate.entryKind(base) == .directory {
                report.hasWorkshopContent = true
                for child in (try? gate.children(of: base)) ?? [] {
                    guard let id = WorkshopID.normalize(child.name), id == child.name else {
                        if !FileTree.ignoredNames.contains(child.name) {
                            scan.notes.append("\(child.path): not a Workshop id; ignored")
                        }
                        continue
                    }
                    if let download = examine(child, kind: .workshopItem, workshopID: id, manifest: manifest, signals: signals, moment: moment, notes: &scan.notes) {
                        scan.downloads.append(download)
                    }
                }
            }
            if let base = try? gate.location(in: root, "steamapps/content/app_\(SteamGate.appID)"), gate.entryKind(base) == .directory {
                report.hasDepotContent = true
                for child in (try? gate.children(of: base)) ?? [] {
                    let name = child.name
                    if name == "depot_\(SteamGate.baseDepotID)" {
                        if let download = examine(child, kind: .baseDepot, workshopID: nil, manifest: nil, signals: signals, moment: moment, notes: &scan.notes) {
                            scan.downloads.append(download)
                        }
                    } else if name.hasPrefix("item_"), let id = WorkshopID.normalize(String(name.dropFirst(5))), "item_" + id == name {
                        if let download = examine(child, kind: .depotItem, workshopID: id, manifest: nil, signals: signals, moment: moment, notes: &scan.notes) {
                            scan.downloads.append(download)
                        }
                    } else if name.hasPrefix("state_\(SteamGate.appID)_"), name.hasSuffix(".patch") {
                        // Steam's own record of a depot download (`state_431960_431961.patch`,
                        // seen 2026-11-28). It stays after the download ended and says nothing here.
                        continue
                    } else if !FileTree.ignoredNames.contains(name) {
                        scan.notes.append("\(child.path): neither item_<id> nor depot_\(SteamGate.baseDepotID); ignored")
                    }
                }
            }
            // The installed row of app 431960: a second source of the base installation
            // (amendment of 2026-12-02). The client updates it by itself when a new build is public.
            if let folder = gate.rowInstallLocation(in: root), gate.entryKind(folder) == .directory {
                report.hasRowInstall = true
                if let download = examineRow(folder, manifest: readAppManifest(in: root, notes: &scan.notes), moment: moment, notes: &scan.notes) {
                    scan.downloads.append(download)
                }
            }
            scan.roots.append(report)
        }

        // The same item in two places: the copy that changed last is the one to import.
        var newestByID: [String: Double] = [:]
        for download in scan.downloads {
            guard let id = download.workshopID else { continue }
            newestByID[id] = max(newestByID[id] ?? 0, download.newestChange)
        }
        var seen: Set<String> = []
        for index in scan.downloads.indices {
            guard let id = scan.downloads[index].workshopID else { continue }
            let isNewest = scan.downloads[index].newestChange >= (newestByID[id] ?? 0) && !seen.contains(id)
            if isNewest {
                seen.insert(id)
            } else {
                scan.downloads[index].isComplete = false
                let reason = SteamWaitReason(.newerCopy, "another copy of item \(id) in the Steam folders is newer", detail: id)
                scan.downloads[index].reasons.append(reason.text)
                scan.downloads[index].waitReasons.append(reason)
            }
        }
        return scan
    }

    /// What `workshop_log.txt` of the Steam root says, for the console calibration and the
    /// progress of the download plan (increment 9). Nil when the log does not exist. Only the last
    /// `maximumBytes` (default: `policy.logTailBytes`) are read, through the gate, as `scan()` does;
    /// a link or anything else than a regular file under that name is refused.
    public func workshopLogSignals(maximumBytes: Int? = nil) throws -> SteamLogSignals? {
        let location = try gate.location(in: gate.steamRoot, "logs/workshop_log.txt")
        switch gate.entryKind(location) {
        case .absent:
            return nil
        case .file:
            break
        default:
            throw LibraryError.steamAccessDenied("\(location.path) is not a regular file")
        }
        var signals = SteamLogSignals()
        signals.readWorkshopLog(try gate.readTail(location, maximumBytes: max(1024, maximumBytes ?? policy.logTailBytes)))
        return signals
    }

    /// What `appmanifest_431960.acf` of a root says; nil when the file is not there or not readable.
    func readAppManifest(in root: SteamGate.Root, notes: inout [String]) -> SteamAppManifest? {
        guard let location = gate.appManifestLocation(in: root), gate.entryKind(location) == .file else { return nil }
        do {
            return SteamAppManifest(root: try VDF.parse(try gate.readText(location), quotingKeys: false))
        } catch {
            notes.append("\(location.path) could not be read: \(error)")
            return nil
        }
    }

    /// The row of app 431960 in the client's library: its app manifest and whether its install
    /// folder is there. The first root that has the manifest counts.
    public func rowInstall() -> (manifest: SteamAppManifest?, folderPresent: Bool, hasBase: Bool, path: String?) {
        var notes: [String] = []
        for root in gate.roots {
            guard let manifest = readAppManifest(in: root, notes: &notes) else { continue }
            guard let folder = gate.rowInstallLocation(in: root), gate.entryKind(folder) == .directory else { return (manifest, false, false, nil) }
            return (manifest, true, FileTree.entryKind(atPath: folder.path + "/assets/shaders") == .directory, folder.path)
        }
        return (nil, false, false, nil)
    }

    /// The Workshop manifests of the client, one per root that has one, in the order of the roots.
    ///
    /// Only a whole manifest counts (`WorkshopManifest.isWhole`): an empty file, a file of NUL
    /// bytes or blank space, or one with only its head (what a crash or a rewrite in progress
    /// leaves) is noted and passed over, exactly like a file that is not there. Otherwise "the
    /// client lists nothing" would be read out of a file that says nothing.
    public func workshopManifests() -> (manifests: [WorkshopManifest], notes: [String]) {
        var manifests: [WorkshopManifest] = []
        var notes: [String] = []
        for root in gate.roots {
            guard let location = gate.workshopManifestLocation(in: root), gate.entryKind(location) == .file else { continue }
            do {
                // (no word of the file in an error: it holds the number of the Steam account)
                let manifest = WorkshopManifest(root: try VDF.parse(try gate.readText(location), quotingKeys: false))
                guard manifest.isWhole else {
                    notes.append("\(location.path) is not a whole Workshop manifest (no AppWorkshop block of app \(SteamGate.appID) with WorkshopItemDetails); it says nothing about subscriptions")
                    continue
                }
                manifests.append(manifest)
            } catch {
                notes.append("\(location.path) could not be read: \(error)")
            }
        }
        return (manifests, notes)
    }

    /// The item folders of the client's downloads folders, every root.
    public func downloadFolders() -> [SteamGate.DownloadFolder] {
        var byID: [String: SteamGate.DownloadFolder] = [:]
        for root in gate.roots {
            for folder in gate.downloadFolders(in: root) where byID[folder.workshopID] == nil { byID[folder.workshopID] = folder }
        }
        return byID.values.sorted { $0.workshopID < $1.workshopID }
    }

    /// The last `maximumBytes` of one of the three logs; nil when it is not there.
    public func logTail(_ log: SteamGate.Log, maximumBytes: Int? = nil) -> String? {
        guard let location = gate.logLocation(log), gate.entryKind(location) == .file else { return nil }
        return try? gate.readTail(location, maximumBytes: max(1024, maximumBytes ?? policy.logTailBytes))
    }

    /// The installed row as a source of the base installation. It counts as complete when the
    /// client's app manifest says "installed" with nothing pending and nothing in the folder
    /// changed for the quiet period.
    private func examineRow(_ location: SteamGate.Location, manifest: SteamAppManifest?, moment: Date, notes: inout [String]) -> SteamDownload? {
        let snapshot: TreeSnapshot
        do {
            snapshot = try gate.snapshot(of: location)
        } catch {
            return SteamDownload(kind: .baseDepot, workshopID: nil, location: location, hasProject: false, isBase: false,
                                 fileCount: 0, totalBytes: 0, newestChange: moment.timeIntervalSince1970, sourceDigest: "",
                                 isComplete: false, reasons: ["the folder could not be read: \(error)"],
                                 waitReasons: [SteamWaitReason(.unreadable, "the folder could not be read: \(error)", detail: "\(error)")],
                                 notes: [], libraryState: nil)
        }
        let isBase = snapshot.entries.contains { $0.path == "assets/shaders" && $0.kind == .directory }
        var reasons: [SteamWaitReason] = []
        var rowNotes: [String] = []
        if !isBase { reasons.append(SteamWaitReason(.noShaders, "assets/shaders is not there yet")) }
        let age = moment.timeIntervalSince1970 - snapshot.newestChange
        if age < policy.quietSeconds {
            let seconds = max(0, Int(age.rounded()))
            reasons.append(SteamWaitReason(.changedRecently, "changed \(seconds) s ago; waiting for \(Int(policy.quietSeconds)) s without changes",
                                           seconds: seconds, waitSeconds: Int(policy.quietSeconds)))
        }
        if let manifest, manifest.isSettled {
            rowNotes.append("appmanifest_\(SteamGate.appID).acf: installed, build \(manifest.buildID ?? "?")")
        } else if let manifest {
            reasons.append(SteamWaitReason(.appUpdateRunning, "appmanifest_\(SteamGate.appID).acf: StateFlags \(manifest.stateFlags), the client is installing or updating the app",
                                           detail: String(manifest.stateFlags)))
        } else {
            reasons.append(SteamWaitReason(.appUpdateRunning, "appmanifest_\(SteamGate.appID).acf is not there: the client does not call the app installed"))
        }
        return SteamDownload(kind: .baseDepot, workshopID: nil, location: location, hasProject: false, isBase: isBase,
                             fileCount: snapshot.fileCount, totalBytes: snapshot.totalBytes, newestChange: snapshot.newestChange,
                             sourceDigest: snapshot.digest, isComplete: reasons.isEmpty, reasons: reasons.map(\.text), waitReasons: reasons,
                             notes: rowNotes, libraryState: nil, endSignal: manifest?.isSettled ?? false, buildID: manifest?.buildID)
    }

    private func examine(_ location: SteamGate.Location, kind: SteamDownload.Kind, workshopID: String?,
                         manifest: WorkshopManifest?, signals: SteamLogSignals, moment: Date,
                         notes: inout [String]) -> SteamDownload? {
        switch gate.entryKind(location) {
        case .directory:
            break
        case .symlink:
            notes.append("\(location.path) is a symbolic link; not followed")
            return nil
        default:
            notes.append("\(location.path) is not a folder; ignored")
            return nil
        }
        let snapshot: TreeSnapshot
        do {
            snapshot = try gate.snapshot(of: location)
        } catch {
            // A folder that changes while it is read is a download in progress.
            return SteamDownload(kind: kind, workshopID: workshopID, location: location, hasProject: false, isBase: false,
                                 fileCount: 0, totalBytes: 0, newestChange: moment.timeIntervalSince1970, sourceDigest: "",
                                 isComplete: false, reasons: ["the folder could not be read: \(error)"],
                                 waitReasons: [SteamWaitReason(.unreadable, "the folder could not be read: \(error)", detail: "\(error)")],
                                 notes: [], libraryState: nil)
        }
        let hasProject = snapshot.entries.contains { $0.path == "project.json" && $0.kind == .file }
        let isBase = snapshot.entries.contains { $0.path == "assets/shaders" && $0.kind == .directory }
        let partial = snapshot.entries.filter { $0.kind == .file && isPartialName($0.path) }.map(\.path)
        let input = CompletenessInput(
            kind: kind, hasProject: hasProject, isBase: isBase,
            newestChange: Date(timeIntervalSince1970: snapshot.newestChange), partialFiles: partial,
            totalBytes: snapshot.totalBytes, manifestPresent: manifest != nil,
            manifestEntry: workshopID.flatMap { manifest?.installed[$0] },
            itemEvent: workshopID.flatMap { signals.itemEvents[$0] },
            appUpdateStartedAt: signals.appUpdateStartedAt, appUpdateInProgress: signals.appUpdateInProgress, now: moment,
            appUpdateEndedAt: signals.appUpdateEndedAt,
            depot: kind == .workshopItem ? SteamLogSignals.DepotEvidence() : signals.depotEvidence(forFolder: location.path))
        let decision = SteamBridge.decideInDetail(input, policy: policy)
        return SteamDownload(kind: kind, workshopID: workshopID, location: location, hasProject: hasProject, isBase: isBase,
                             fileCount: snapshot.fileCount, totalBytes: snapshot.totalBytes, newestChange: snapshot.newestChange,
                             sourceDigest: snapshot.digest, isComplete: decision.complete, reasons: decision.reasons.map(\.text),
                             waitReasons: decision.reasons, notes: decision.notes, libraryState: nil, endSignal: decision.endSignal,
                             installedManifest: workshopID.flatMap { manifest?.installed[$0]?.manifest }.flatMap { $0.isEmpty ? nil : $0 })
    }
}
