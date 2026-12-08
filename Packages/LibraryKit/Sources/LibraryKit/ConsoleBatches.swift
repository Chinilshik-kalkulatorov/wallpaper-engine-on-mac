import Foundation

// The download plan in batches (increment 9 contract, "The download plan in batches").
//
// Whether the console of the Steam client runs several commands from one line joined by "; " is
// not known from any public source (`NOTES.md`, "Windows files", the console). So the library
// finds out on this Mac: the window copies a line of a few commands, and afterwards
// `checkConsoleBatch` reads `workshop_log.txt` (through `SteamBridge`, the existing reader) for the
// line `Download item <id> requested by app` of each id, written after the copy. Every id seen:
// the console takes batches, and the next copy holds up to 50. Only the first seen: it does not,
// and the window goes back to one command per copy (that one line still was a working command).
// The finding is kept in the library (`meta`, no schema change) until it is reset.
//
// The progress of the plan per item comes from the same log and from the library: requested,
// downloading, downloaded (the log says OK and the import watcher has not taken it yet),
// imported, failed with the log's result text.

/// What the library knows about the console of the Steam client.
public struct ConsoleCalibration: Codable, Sendable, Equatable {
    public enum Mode: String, Codable, Sendable, CaseIterable {
        /// Not found out yet: the next copy is a trial line of `trialBatch` commands.
        case unknown
        /// «Консоль Steam принимает пачки»: every command of a line was run.
        case batches
        /// «Консоль Steam берёт по одной команде»: only the first command of a line was run.
        case single
    }

    public var mode: Mode
    /// When it was found out (seconds since 1970); nil for `unknown`.
    public var decidedAt: Int64?
    /// What it was found from, in words ("3 of 3 ids requested after the copy").
    public var evidence: String?
    /// With `batches`: the most commands a line was seen to run when a longer line ran only its
    /// first ones (the console cut it); nil when no line was cut, which allows `maximumBatch`.
    public var lineLimit: Int?

    public init(mode: Mode = .unknown, decidedAt: Int64? = nil, evidence: String? = nil, lineLimit: Int? = nil) {
        self.mode = mode
        self.decidedAt = decidedAt
        self.evidence = evidence
        self.lineLimit = lineLimit
    }

    /// The most commands one line holds.
    public static let maximumBatch = 50
    /// The commands of the trial line while the mode is `unknown`.
    public static let trialBatch = 3
    /// How long after the copy of a trial line a look that finds none of its commands counts as a
    /// trial that did not work (the line was refused as a whole, or never pasted).
    public static let trialPatienceSeconds: Int64 = 600
    /// After this many such trials (of different copies) the console is taken as one command per
    /// line: a single command always works.
    public static let failedTrialsForSingle = 2

    /// How many commands the next copied line should hold.
    public var commandsPerLine: Int {
        switch mode {
        case .unknown: return ConsoleCalibration.trialBatch
        case .batches: return min(ConsoleCalibration.maximumBatch, max(2, lineLimit ?? ConsoleCalibration.maximumBatch))
        case .single: return 1
        }
    }
}

/// What one look at `workshop_log.txt` after a copied line found.
public struct ConsoleBatchCheck: Codable, Sendable, Equatable {
    public enum Outcome: String, Codable, Sendable {
        /// Every id of the line was requested after the copy: the console takes batches. Also when
        /// only its first k ids (2 <= k < all) were: the console takes lines of k commands
        /// (`calibration.lineLimit`), and `seen` holds them.
        case batches
        /// Only the first id was requested: the console runs one command per line. Also when
        /// `ConsoleCalibration.failedTrialsForSingle` trial lines brought no request at all within
        /// `trialPatienceSeconds` of their copies (`seen` is then empty).
        case single
        /// None of them was requested after the copy: the line has not been run yet (or Steam is
        /// not running). Nothing is decided; look again later.
        case nothingYet = "nothing-yet"
        /// Some ids, but neither only the first nor the first few in order; or a line of fewer
        /// than two different ids, which says nothing. Nothing is decided.
        case inconclusive
        /// `workshop_log.txt` does not exist. Nothing is decided.
        case noLog = "no-log"
    }

    /// The ids of the copied line, in its order.
    public var workshopIDs: [String]
    /// The moment of the copy (seconds since 1970).
    public var copiedAt: Int64
    /// The ids with a `requested by app` line stamped at or after the copy.
    public var seen: [String]
    public var missing: [String]
    public var outcome: Outcome
    /// The calibration as it is stored after this check.
    public var calibration: ConsoleCalibration
    /// True when this check changed what is stored.
    public var changed: Bool
}

/// How far one wanted item has come, from `workshop_log.txt` and the library.
public struct DownloadProgress: Codable, Sendable, Equatable {
    public enum State: String, Codable, Sendable, CaseIterable {
        /// The log has no request for it (after `since`), and the library does not hold it.
        case notRequested = "not-requested"
        /// `Download item <id> requested by app`, nothing after it yet.
        case requested
        /// `Starting Workshop download job (requested item <id> )`, no result yet.
        case downloading
        /// `Download item <id> result : OK`; the import watcher has not taken it into the library yet.
        case downloaded
        /// The library holds its files (downloaded and imported).
        case imported
        /// `Download item <id> result : <text>` with a result other than OK; `result` holds the text.
        case failed
    }

    public var workshopID: String
    public var state: State
    /// Seconds since 1970 of the last request line.
    public var requestedAt: Int64?
    /// Seconds since 1970 of the last start or result line.
    public var eventAt: Int64?
    /// The log's result text ("OK", "No subscription", …) of the last result line.
    public var result: String?
}

/// The steam:// addresses the window may open, each on the owner's click only (increment 9
/// contract): the console, the page of one Workshop file, and the owner's subscriptions and
/// favourites pages through `steam://openurl/`. There is no other.
public enum SteamAddresses {
    public static let console = "steam://open/console"
    public static let subscriptionsPage = "steam://openurl/https://steamcommunity.com/my/myworkshopfiles/?appid=\(SteamGate.appID)&browsefilter=mysubscriptions"
    public static let favouritesPage = "steam://openurl/https://steamcommunity.com/my/myworkshopfiles/?appid=\(SteamGate.appID)&browsefilter=myfavorites"

    /// `steam://url/CommunityFilePage/<id>`; nil for a text that is not a Workshop id.
    public static func communityFilePage(_ workshopID: String) -> String? {
        guard let id = WorkshopID.normalize(workshopID), id == workshopID.trimmingCharacters(in: .whitespaces) else { return nil }
        return "steam://url/CommunityFilePage/\(id)"
    }

    /// True for exactly the four kinds of address above.
    public static func isAllowed(_ address: String) -> Bool {
        if address == console || address == subscriptionsPage || address == favouritesPage { return true }
        let prefix = "steam://url/CommunityFilePage/"
        guard address.hasPrefix(prefix) else { return false }
        let id = String(address.dropFirst(prefix.count))
        return communityFilePage(id) == address
    }

    // The additions of the increment 11 contract (rule 5) and its amendment (rule 4). `isAllowed`
    // above keeps its meaning; `isAllowedForClient` is the whole list.

    /// Asks the Steam client to quit: only from «Перезапустить Steam», on his click.
    public static let exit = "steam://exit"
    static let openURLPrefix = "steam://openurl/https://steamcommunity.com"
    /// The paths of the community site that `steam://openurl/` may name, besides
    /// `/profiles/<17 digits>/myworkshopfiles/`.
    public static let openURLPaths = ["/my/myworkshopfiles/", "/workshop/browse/", "/app/\(SteamGate.appID)/workshop/"]

    /// `steam://openurl/https://steamcommunity.com/<path>?<query>` for one of the four paths of
    /// rule 5; nil for another path, or a query that does not name `appid=431960` or could lead
    /// away from the page.
    public static func openURL(path: String, query: String) -> String? {
        let address = openURLPrefix + path + "?" + query
        return isOpenURL(address) ? address : nil
    }

    /// True for `steam://openurl/https://steamcommunity.com/<path>?…appid=431960…` with one of
    /// the four paths of rule 5 and a query without a fragment, a second address or a blank.
    public static func isOpenURL(_ address: String) -> Bool {
        guard address.hasPrefix(openURLPrefix) else { return false }
        let rest = String(address.dropFirst(openURLPrefix.count))
        let parts = rest.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2 else { return false }
        let path = parts[0]
        var pathAllowed = openURLPaths.contains(path)
        if !pathAllowed, path.hasPrefix("/profiles/"), path.hasSuffix("/myworkshopfiles/"), path.count > "/profiles//myworkshopfiles/".count {
            let id = path.dropFirst("/profiles/".count).dropLast("/myworkshopfiles/".count)
            pathAllowed = id.utf8.count == 17 && id.utf8.allSatisfy { $0 >= 0x30 && $0 <= 0x39 }
        }
        guard pathAllowed else { return false }
        let query = parts[1]
        guard !query.contains("#"), !query.contains("://"), !query.unicodeScalars.contains(where: { $0.value <= 0x20 || $0.value == 0x7F }) else { return false }
        return query.split(separator: "&").contains { $0 == "appid=\(SteamGate.appID)" }
    }

    /// True for every steam:// address the application may open: the four of `isAllowed`, the
    /// `openurl` family of rule 5, and `steam://exit`.
    public static func isAllowedForClient(_ address: String) -> Bool {
        address == exit || isAllowed(address) || isOpenURL(address)
    }
}

extension LibraryStore {
    static let calibrationModeKey = "console.batch_mode"
    static let calibrationDecidedKey = "console.batch_decided_at"
    static let calibrationEvidenceKey = "console.batch_evidence"
    static let calibrationLimitKey = "console.batch_line_limit"
    /// The copy times (seconds) of trial lines that brought no request within the patience.
    static let calibrationFailedTrialsKey = "console.batch_failed_trials"

    /// What is known about the console (`unknown` until a check decided it).
    public func consoleCalibration() throws -> ConsoleCalibration {
        try locked {
            let mode = ConsoleCalibration.Mode(rawValue: try meta(LibraryStore.calibrationModeKey) ?? "") ?? .unknown
            guard mode != .unknown else { return ConsoleCalibration() }
            var limit = Int(try meta(LibraryStore.calibrationLimitKey) ?? "")
            if mode != .batches || !(limit.map { (2..<ConsoleCalibration.maximumBatch).contains($0) } ?? false) { limit = nil }
            return ConsoleCalibration(mode: mode, decidedAt: Int64(try meta(LibraryStore.calibrationDecidedKey) ?? ""),
                                      evidence: try meta(LibraryStore.calibrationEvidenceKey), lineLimit: limit)
        }
    }

    /// Stores a finding (or `unknown`, which is the same as `resetConsoleCalibration`). `lineLimit`
    /// counts only with `batches` (2 to 49; anything else means no limit below `maximumBatch`).
    @discardableResult
    public func setConsoleCalibration(_ mode: ConsoleCalibration.Mode, evidence: String? = nil, lineLimit: Int? = nil) throws -> ConsoleCalibration {
        try locked {
            try database.transaction {
                // Trials that did not work are counted only while nothing is known.
                try setMeta(LibraryStore.calibrationFailedTrialsKey, nil)
                if mode == .unknown {
                    for key in [LibraryStore.calibrationModeKey, LibraryStore.calibrationDecidedKey, LibraryStore.calibrationEvidenceKey,
                                LibraryStore.calibrationLimitKey] { try setMeta(key, nil) }
                } else {
                    try setMeta(LibraryStore.calibrationModeKey, mode.rawValue)
                    try setMeta(LibraryStore.calibrationDecidedKey, String(nowSeconds))
                    try setMeta(LibraryStore.calibrationEvidenceKey, evidence.map { String($0.prefix(500)) })
                    let limit = mode == .batches ? lineLimit.flatMap { (2..<ConsoleCalibration.maximumBatch).contains($0) ? $0 : nil } : nil
                    try setMeta(LibraryStore.calibrationLimitKey, limit.map(String.init))
                }
            }
            return try consoleCalibration()
        }
    }

    /// The ids of a copied line as the console sees them: valid ids, each once, in order.
    static func distinctIDs(_ workshopIDs: [String]) -> [String] {
        var seen: Set<String> = []
        return workshopIDs.compactMap { WorkshopID.normalize($0) }.filter { seen.insert($0).inserted }
    }

    /// Forgets the finding: the next copy is a trial line again.
    public func resetConsoleCalibration() throws {
        try setConsoleCalibration(.unknown)
    }

    /// The decision for one copied line, from what the log says; touches nothing.
    ///
    /// A request line counts when its stamp (whole seconds, local time, as Steam writes it) is not
    /// earlier than the second of the copy, so a request written before the copy (an earlier line
    /// with the same ids) never counts.
    public static func judgeConsoleBatch(workshopIDs: [String], copiedAt: Date, signals: SteamLogSignals)
        -> (outcome: ConsoleBatchCheck.Outcome, seen: [String], missing: [String]) {
        let ids = distinctIDs(workshopIDs)
        let threshold = copiedAt.timeIntervalSince1970.rounded(.down)
        var seen: [String] = []
        var missing: [String] = []
        for id in ids {
            if let stamp = signals.requestedAt[id], stamp.timeIntervalSince1970 >= threshold {
                seen.append(id)
            } else {
                missing.append(id)
            }
        }
        let outcome: ConsoleBatchCheck.Outcome
        if seen.isEmpty {
            outcome = .nothingYet
        } else if ids.count < 2 {
            outcome = .inconclusive
        } else if missing.isEmpty {
            outcome = .batches
        } else if seen == [ids[0]] {
            outcome = .single
        } else if seen == Array(ids.prefix(seen.count)) {
            // The first k in order, k >= 2: the console ran a line of k commands and cut the rest.
            outcome = .batches
        } else {
            outcome = .inconclusive
        }
        return (outcome, seen, missing)
    }

    /// Reads `workshop_log.txt` through the bridge for the ids of a line copied at `copiedAt` and
    /// stores what it shows (`batches` or `single`); any other outcome leaves the stored value as
    /// it is. A later decisive check replaces an earlier finding.
    ///
    /// A line whose first k commands (2 <= k < all) were requested stores `batches` with a line
    /// limit of k (or keeps a smaller limit found before). While nothing is known, a trial line
    /// none of whose commands was requested `trialPatienceSeconds` after its copy is counted (in
    /// `meta`); after `failedTrialsForSingle` such copies the console is taken as one command per
    /// line, since the joined line may have been refused as a whole.
    public func checkConsoleBatch(workshopIDs: [String], copiedAt: Date, bridge: SteamBridge) throws -> ConsoleBatchCheck {
        let ids = LibraryStore.distinctIDs(workshopIDs)
        guard !ids.isEmpty else { throw LibraryError.invalid("the copied line names no Workshop id") }
        let before = try consoleCalibration()
        let copied = Int64(copiedAt.timeIntervalSince1970.rounded(.down))
        guard let signals = try bridge.workshopLogSignals() else {
            return ConsoleBatchCheck(workshopIDs: ids, copiedAt: copied, seen: [], missing: ids, outcome: .noLog, calibration: before, changed: false)
        }
        let judged = LibraryStore.judgeConsoleBatch(workshopIDs: ids, copiedAt: copiedAt, signals: signals)
        var outcome = judged.outcome
        var after = before
        switch judged.outcome {
        case .batches where judged.missing.isEmpty:
            // A whole line ran; a limit found before stays (this line was not longer than it).
            let limit = before.mode == .batches ? before.lineLimit : nil
            after = try setConsoleCalibration(.batches, evidence: "\(judged.seen.count) of \(ids.count) commands of one line were requested after the copy",
                                              lineLimit: limit.map { max($0, ids.count) })
        case .batches:
            let limit = min(judged.seen.count, before.mode == .batches ? (before.lineLimit ?? ConsoleCalibration.maximumBatch) : ConsoleCalibration.maximumBatch)
            after = try setConsoleCalibration(.batches, evidence: "only the first \(judged.seen.count) of \(ids.count) commands of one line were requested after the copy; a line holds \(limit)",
                                              lineLimit: limit)
        case .single:
            after = try setConsoleCalibration(.single, evidence: "only the first of \(ids.count) commands of one line was requested after the copy")
        case .nothingYet:
            guard before.mode == .unknown, ids.count >= 2, nowSeconds - copied >= ConsoleCalibration.trialPatienceSeconds else { break }
            let failed = try locked { () throws -> [Int64] in
                var list = (try meta(LibraryStore.calibrationFailedTrialsKey) ?? "").split(separator: ",").compactMap { Int64($0) }
                if !list.contains(copied) { list.append(copied) }
                list = Array(list.suffix(10))
                try setMeta(LibraryStore.calibrationFailedTrialsKey, list.map(String.init).joined(separator: ","))
                return list
            }
            if failed.count >= ConsoleCalibration.failedTrialsForSingle {
                after = try setConsoleCalibration(.single, evidence: "\(failed.count) trial lines of several commands brought no request within \(ConsoleCalibration.trialPatienceSeconds / 60) minutes of their copies; one command per copy always works")
                outcome = .single
            }
        case .inconclusive, .noLog:
            break
        }
        return ConsoleBatchCheck(workshopIDs: ids, copiedAt: copied, seen: judged.seen, missing: judged.missing, outcome: outcome,
                                 calibration: after, changed: after.mode != before.mode || after.lineLimit != before.lineLimit)
    }

    /// The progress of each id, from the log (`signals`; nil when there is no log) and the
    /// library. Lines stamped before `since` are left out; a line without a stamp counts only when
    /// `since` is nil.
    public func downloadProgress(workshopIDs: [String], signals: SteamLogSignals?, since: Date? = nil) throws -> [DownloadProgress] {
        try locked {
            var result: [DownloadProgress] = []
            var seen: Set<String> = []
            for raw in workshopIDs {
                guard let id = WorkshopID.normalize(raw), seen.insert(id).inserted else { continue }
                let present = try database.scalarInt("SELECT 1 FROM items WHERE key = ? AND files_present = 1", [.text(id)]) != nil
                result.append(LibraryStore.progress(of: id, present: present, signals: signals, since: since))
            }
            return result
        }
    }

    static func progress(of id: String, present: Bool, signals: SteamLogSignals?, since: Date?) -> DownloadProgress {
        func counts(_ date: Date?) -> Bool {
            guard let since else { return true }
            guard let date else { return false }
            return date.timeIntervalSince1970 >= since.timeIntervalSince1970.rounded(.down)
        }
        var progress = DownloadProgress(workshopID: id, state: present ? .imported : .notRequested)
        let requested = signals?.requestedAt[id].flatMap { counts($0) ? $0 : nil }
        progress.requestedAt = requested.map { Int64($0.timeIntervalSince1970) }
        var eventState: DownloadProgress.State?
        var eventDate: Date?
        switch signals?.itemEvents[id] {
        case .finished(let text, let at)? where counts(at):
            eventState = text.uppercased() == "OK" ? .downloaded : .failed
            eventDate = at
            progress.result = text
        case .started(let at)? where counts(at):
            eventState = .downloading
            eventDate = at
        default:
            break
        }
        progress.eventAt = eventDate.map { Int64($0.timeIntervalSince1970) }
        guard !present else { return progress }
        if let eventState {
            // A request after the last start or result is a new attempt that has not begun.
            if let requested, let eventDate, requested > eventDate {
                progress.state = .requested
            } else {
                progress.state = eventState
            }
        } else if requested != nil {
            progress.state = .requested
        }
        return progress
    }

    /// The progress of every row of a plan that is wanted, not public or present, in plan order.
    public func downloadProgress(plan: SizePlan, bridge: SteamBridge, since: Date? = nil) throws -> [DownloadProgress] {
        let ids = plan.rows.filter { $0.status == .wanted || $0.status == .notPublic || $0.status == .present }.map(\.workshopID)
        return try downloadProgress(workshopIDs: ids, signals: try bridge.workshopLogSignals(), since: since)
    }
}
