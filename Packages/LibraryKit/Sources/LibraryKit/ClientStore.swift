import Foundation

// Schema 7 in the store: the owner's subscriptions, the rows that follow what the Steam client is
// downloading, the manifest of an imported copy, the installed row as a base source, and the two
// `meta` values of the Workshop tab (amendment of 2026-12-02 to the increment 11 contract).
//
// The library never downloads. A `downloads` row is a record of something the library is waiting
// for; the client does the work, and `syncClient` moves the row along from what the client's files
// say (`ClientWorkshopSnapshot`).

/// One subscription as far as the library knows it.
public struct SubscriptionRecord: Codable, Sendable, Equatable {
    public enum State: String, Codable, Sendable, CaseIterable {
        case subscribed
        /// «Подписаться» was pressed here; the click on Steam's own button is awaited.
        case pendingSubscribe = "pending-subscribe"
        /// «Отписаться» was confirmed here; our copy goes when the client drops the id.
        case pendingUnsubscribe = "pending-unsubscribe"
        /// The id left the client's list: «отписано в Steam». Our copy stays until he removes it.
        case unsubscribed
        /// Removed from the Workshop or hidden (result 9) and not listed by the client.
        case gone
    }

    public enum Source: String, Codable, Sendable {
        /// The client's Workshop manifest lists (or listed) the id.
        case client
        /// Only a wanted list of kind subscriptions names it.
        case wanted
    }

    public var workshopID: String
    public var state: State
    public var source: Source
    /// Seconds since 1970; nil when nobody said when.
    public var timeSubscribed: Int64?
    /// When the client's list or a wanted list last held the id.
    public var lastSeen: Int64?
    public var title: String
    /// The library holds the files.
    public var filesPresent: Bool
    /// The state of the row in `downloads`, when there is one.
    public var downloadState: DownloadJob.State?
    /// Steam answers Access Denied (15) for the item: «нет доступа в Steam». Such a subscription
    /// is not counted as missing.
    public var noAccess: Bool
    /// He removed the copy here (or the library forgot the item) while the subscription stays:
    /// the importer leaves the client's unchanged files alone, so nothing is waited for. It ends
    /// with «Подписаться» here, with a new subscription in Steam, or when Steam changes the files.
    public var removedHere: Bool

    public static let unsubscribedInSteamText = "отписано в Steam"

    /// The words the window shows for a subscription that is not simply there: «отписано в
    /// Steam», «нет доступа в Steam»; nil otherwise.
    public var statusText: String? {
        if state == .unsubscribed { return SubscriptionRecord.unsubscribedInSteamText }
        if noAccess { return DownloadJob.accessDeniedText }
        return nil
    }

    /// Subscribed, without files, not one Steam refuses and not one he removed here: the client
    /// still has to fetch it, or the library to take it.
    public var isMissing: Bool { state == .subscribed && !filesPresent && !noAccess && !removedHere }
}

public struct SubscriptionCounts: Codable, Sendable, Equatable {
    public var subscribed = 0
    /// Subscribed with files in the library.
    public var present = 0
    /// Subscribed without files, not counting the ones Steam refuses and the ones removed here.
    public var missing = 0
    public var noAccess = 0
    /// Subscribed, and the copy was removed here.
    public var removedHere = 0
    public var pendingSubscribe = 0
    public var pendingUnsubscribe = 0
    /// «отписано в Steam».
    public var unsubscribed = 0
    public var gone = 0

    public init() {}
}

/// One row of `downloads`: something the library waits for while the Steam client fetches it.
public struct DownloadJob: Codable, Sendable, Equatable {
    public enum State: String, Codable, Sendable, CaseIterable {
        /// The client does not list the id yet: «ждёт подписки в Steam».
        case pendingSubscribe = "pending-subscribe"
        /// The client has (or will have) it and has not begun. `reasonCode` is `steam` or `row`.
        case waiting
        /// «Steam скачивает».
        case downloading
        /// The client has the files; the library takes them when they are complete and stable.
        case importing
        case done
        /// `reasonCode` says why (`access-denied`, or the client's result as a word).
        case failed
        case cancelled
    }

    public enum Origin: String, Codable, Sendable {
        /// Asked for here («Подписаться»), or seen in the client's downloads.
        case client
        /// Found by the sync: a subscription whose files the library lacks.
        case sync
    }

    public static let reasonSteam = "steam"
    /// The row of app 431960 is not installed in the client, so the client downloads nothing.
    public static let reasonRow = "row"
    public static let reasonAccessDenied = "access-denied"
    /// A job ended as `cancelled` because the copy was removed here: nothing is waited for.
    public static let reasonRemovedHere = "removed-here"
    public static let accessDeniedText = "нет доступа в Steam"

    public var workshopID: String
    public var state: State
    public var origin: Origin
    public var reasonCode: String?
    public var reasonText: String?
    /// The size the Workshop names, when known.
    public var bytesTotal: Int64?
    /// Always nil today: the client states no number and preallocates its files, so progress is
    /// indeterminate.
    public var bytesDone: Int64?
    public var requestedAt: Int64
    public var startedAt: Int64?
    public var finishedAt: Int64?
    /// The display the wallpaper is to be applied on when it arrives; set by the window.
    public var applyDisplay: String?
    public var title: String

    /// Not done and not cancelled: what the window still shows as a job (a failed one included).
    public var isActive: Bool { state != .done && state != .cancelled }
}

/// What one `syncClient` changed.
public struct ClientSyncSummary: Codable, Sendable, Equatable {
    /// The client's Workshop manifest was read. False: only the wanted lists were looked at.
    public var manifestRead: Bool
    /// How many ids the client lists.
    public var listed: Int
    /// New subscriptions found in the client's list.
    public var added: [String] = []
    /// `pending-subscribe` rows the client now lists.
    public var confirmed: [String] = []
    /// Rows that were unsubscribed or gone and are listed again.
    public var resubscribed: [String] = []
    /// Marked «отписано в Steam»; the copies stay.
    public var unsubscribedInSteam: [String] = []
    /// Copies removed after his own confirmed «Отписаться», now that the client dropped the id.
    public var removedCopies: [String] = []
    /// New rows from wanted lists of kind subscriptions.
    public var wantedAdded: [String] = []
    /// Rows known only from a wanted list that no wanted list of kind subscriptions names any more.
    public var wantedDropped: [String] = []
    /// Ids the client's list no longer holds, seen missing for the first time or not long enough
    /// yet: nothing was marked and nothing removed for them in this call (`syncClient`).
    public var awaitingConfirmation: [String] = []
    public var gone: [String] = []
    public var jobsCreated: [String] = []
    public var jobsChanged: [String] = []
    /// Jobs that reached `done` in this call (the window applies one that names a display).
    public var arrived: [DownloadJob] = []

    public init(manifestRead: Bool, listed: Int) {
        self.manifestRead = manifestRead
        self.listed = listed
    }
}

extension LibraryStore {
    /// A folder of the client's downloads counts as "being downloaded" while it changed within
    /// this many seconds; an older one is a leftover of a download that stopped.
    static let activeDownloadSeconds: Int64 = 3600

    // MARK: The manifest of a copy

    func setInstalledManifest(key: String, _ manifest: String?) throws {
        try locked {
            _ = try database.run("UPDATE items SET installed_manifest = ? WHERE key = ?", [.optional(manifest), .text(key)])
        }
    }

    /// Records the manifest the client names for a copy the library already holds unchanged.
    public func noteInstalledManifest(of download: SteamDownload) throws {
        guard download.kind == .workshopItem, let id = download.workshopID, let manifest = download.installedManifest else { return }
        try setInstalledManifest(key: id, manifest)
    }

    /// Takes the client's copy of an item as the origin of the copy the library already holds,
    /// when both hold the same files by name and size. Nothing is copied: the row gets the
    /// client's manifest as its baseline and the client's folder as its source, so that the next
    /// look finds the item unchanged and a later update by the client is told by its manifest.
    /// False when the files differ (the caller then imports the client's copy).
    public func adoptClientCopy(_ download: SteamDownload, gate: SteamGate) throws -> Bool {
        guard download.kind == .workshopItem, let id = download.workshopID, let manifest = download.installedManifest else { return false }
        return try locked {
            guard let held = try item(key: id), held.filesPresent else { return false }
            let snapshot = try gate.snapshot(of: download.location)
            guard snapshot.digest == download.sourceDigest,
                  !snapshot.entries.contains(where: { $0.kind == .symlink || $0.kind == .other }) else { return false }
            var ours: [String: Int64] = [:]
            for row in try database.query("SELECT path, size FROM files WHERE owner = ?", [.text(id)]) {
                if let path = row.string("path") { ours[path] = row.int("size") ?? 0 }
            }
            var theirs: [String: Int64] = [:]
            for entry in snapshot.files { theirs[entry.path] = entry.size }
            guard !ours.isEmpty, ours == theirs else { return false }
            _ = try database.run("UPDATE items SET installed_manifest = ?, source_path = ?, source_digest = ? WHERE key = ?",
                                 [.text(manifest), .text(download.location.path), .text(download.sourceDigest), .text(id)])
            return true
        }
    }

    // MARK: The installed row as a base source

    /// The build of the row the library's base installation was taken from or compared with.
    public func baseBuildID() throws -> String? {
        try locked { try meta("base.buildid") }
    }

    /// True when the row's `assets` and `projects` hold exactly the files of the library's base
    /// installation, by name and size.
    private func rowHoldsTheBase(_ root: String) throws -> Bool {
        var theirs: [String: Int64] = [:]
        for part in ["assets", "projects"] where FileTree.entryKind(atPath: root + "/" + part) == .directory {
            let snapshot = try FileTree.snapshot(root: root + "/" + part)
            if snapshot.entries.contains(where: { $0.kind == .symlink || $0.kind == .other }) { return false }
            for entry in snapshot.files { theirs[part + "/" + entry.path] = entry.size }
        }
        var ours: [String: Int64] = [:]
        for row in try database.query("SELECT path, size FROM files WHERE owner = ?", [.text(LibraryStore.baseOwner)]) {
            if let path = row.string("path") { ours[path] = row.int("size") ?? 0 }
        }
        return !ours.isEmpty && ours == theirs
    }

    /// The installed row of app 431960 as the base installation. A row that holds the files the
    /// library already has (the usual case: both came from the same build) is only noted, with its
    /// build; a different one (a newer build the client installed) is imported like a depot download.
    func importRowBase(_ download: SteamDownload, folder: URL, options importOptions: ImportOptions) throws -> ImportResult {
        try locked {
            let root = PathTools.canonical(folder)
            if !importOptions.force, FileTree.entryKind(atPath: paths.baseAssets.path + "/shaders") == .directory, try rowHoldsTheBase(root) {
                try setMeta("base.row_digest", download.sourceDigest)
                try setMeta("base.buildid", download.buildID)
                return ImportResult(key: LibraryStore.baseKey, action: .unchanged, kind: "base", title: "Base installation",
                                    fileCount: Int(try meta("base.file_count") ?? "") ?? 0, sizeBytes: Int64(try meta("base.size_bytes") ?? "") ?? 0,
                                    clonedFiles: 0, copiedFiles: 0, skipped: [], verification: importOptions.verification, stockItems: nil,
                                    notes: ["the installed row holds the files of the library's base installation (same names and sizes); nothing was copied"])
            }
            // A depot download keeps its own memory (`base.tree_digest`): it is "imported" as long
            // as that folder does not change, whatever the row brings.
            let depotDigest = try meta("base.tree_digest")
            let result = try importBase(from: folder, options: importOptions)
            if let depotDigest { try setMeta("base.tree_digest", depotDigest) }
            try setMeta("base.row_digest", download.sourceDigest)
            try setMeta("base.buildid", download.buildID)
            return result
        }
    }

    // MARK: The Workshop tab's two values

    /// The filter state of the Workshop tab, JSON in Wallpaper Engine's own shape
    /// (`WorkshopFilterDefaults`). The store keeps the text as it is given.
    public func workshopFilterInfo() throws -> String {
        try locked { try meta(WorkshopFilterDefaults.metaKey) ?? WorkshopFilterDefaults.json }
    }

    public func setWorkshopFilterInfo(_ json: String) throws {
        guard let data = json.data(using: .utf8), (try? JSONSerialization.jsonObject(with: data)) is [String: Any] else {
            throw LibraryError.invalid("the filter state must be a JSON object")
        }
        try locked { try setMeta(WorkshopFilterDefaults.metaKey, json) }
    }

    /// Whether the age question of the Workshop tab was answered with an adult's date. Only this
    /// flag is kept, never the date.
    public func ageGateConfirmed() throws -> Bool {
        try locked { try meta(WorkshopFilterDefaults.ageGateKey) == "1" }
    }

    public func setAgeGateConfirmed(_ confirmed: Bool) throws {
        try locked { try setMeta(WorkshopFilterDefaults.ageGateKey, confirmed ? "1" : "0") }
    }

    // MARK: Wallpaper Engine's own keys of the window

    /// A value of the window that Wallpaper Engine keeps under a `browser.` key of its config
    /// (`browser.lastselectedmonitor` and the like), kept here in the library's `meta` table.
    /// Only names that begin with `browser.` can be read or written through this door.
    public func browserValue(_ name: String) throws -> String? {
        guard LibraryStore.isBrowserKey(name) else { throw LibraryError.invalid("\(name) is not a browser. key") }
        return try locked { try meta(name) }
    }

    /// Stores a value under a `browser.` key; nil removes it.
    public func setBrowserValue(_ name: String, _ value: String?) throws {
        guard LibraryStore.isBrowserKey(name) else { throw LibraryError.invalid("\(name) is not a browser. key") }
        if let value, value.utf8.count > 65_536 { throw LibraryError.invalid("the value of \(name) is larger than 64 KiB") }
        try locked { try setMeta(name, value) }
    }

    static func isBrowserKey(_ name: String) -> Bool {
        name.hasPrefix("browser.") && name.utf8.count > 8 && name.utf8.count <= 96
            && name.utf8.allSatisfy { ($0 >= 0x61 && $0 <= 0x7A) || ($0 >= 0x30 && $0 <= 0x39) || $0 == 0x2E || $0 == 0x5F || $0 == 0x2D }
    }

    // MARK: Subscriptions

    private static let subscriptionSelect = """
        SELECT s.workshop_id, s.state, s.source, s.time_subscribed, s.last_seen, COALESCE(i.title, '') AS title,
               COALESCE(i.files_present, 0) AS present, d.state AS job_state, d.reason_code AS job_reason,
               (CASE WHEN (COALESCE(i.files_present, 0) = 0 AND i.source_digest IS NOT NULL) OR f.workshop_id IS NOT NULL THEN 1 ELSE 0 END) AS removed_here
        FROM subscriptions s LEFT JOIN items i ON i.key = s.workshop_id LEFT JOIN downloads d ON d.workshop_id = s.workshop_id
             LEFT JOIN forgotten f ON f.workshop_id = s.workshop_id
        """

    private static func subscription(from row: SQLRow) -> SubscriptionRecord {
        let jobState = row.string("job_state").flatMap { DownloadJob.State(rawValue: $0) }
        return SubscriptionRecord(
            workshopID: row.string("workshop_id") ?? "",
            state: SubscriptionRecord.State(rawValue: row.string("state") ?? "") ?? .subscribed,
            source: SubscriptionRecord.Source(rawValue: row.string("source") ?? "") ?? .wanted,
            timeSubscribed: row.int("time_subscribed"), lastSeen: row.int("last_seen"),
            title: row.string("title") ?? "", filesPresent: row.bool("present"), downloadState: jobState,
            noAccess: jobState == .failed && row.string("job_reason") == DownloadJob.reasonAccessDenied && !row.bool("present"),
            removedHere: row.bool("removed_here") && !row.bool("present"))
    }

    /// The subscriptions, newest first (those without a date last, by id).
    public func subscriptions(states: Set<SubscriptionRecord.State>? = nil) throws -> [SubscriptionRecord] {
        try locked {
            try database.query(LibraryStore.subscriptionSelect + " ORDER BY s.time_subscribed IS NULL, s.time_subscribed DESC, s.workshop_id")
                .map(LibraryStore.subscription(from:))
                .filter { states?.contains($0.state) ?? true }
        }
    }

    public func subscription(workshopID: String) throws -> SubscriptionRecord? {
        try locked {
            try database.query(LibraryStore.subscriptionSelect + " WHERE s.workshop_id = ?", [.text(workshopID)]).first.map(LibraryStore.subscription(from:))
        }
    }

    public func subscriptionState(workshopID: String) throws -> SubscriptionRecord.State? {
        try locked {
            try database.query("SELECT state FROM subscriptions WHERE workshop_id = ?", [.text(workshopID)]).first?.string("state")
                .flatMap { SubscriptionRecord.State(rawValue: $0) }
        }
    }

    public func subscriptionCounts() throws -> SubscriptionCounts {
        var counts = SubscriptionCounts()
        for record in try subscriptions() {
            switch record.state {
            case .subscribed:
                counts.subscribed += 1
                if record.filesPresent {
                    counts.present += 1
                } else if record.noAccess {
                    counts.noAccess += 1
                } else if record.removedHere {
                    counts.removedHere += 1
                } else {
                    counts.missing += 1
                }
            case .pendingSubscribe: counts.pendingSubscribe += 1
            case .pendingUnsubscribe: counts.pendingUnsubscribe += 1
            case .unsubscribed: counts.unsubscribed += 1
            case .gone: counts.gone += 1
            }
        }
        return counts
    }

    /// Sets the state of a subscription by hand (the catalogue marks an item `gone`; the window
    /// takes back a `pending-unsubscribe`). A row is made when there is none.
    public func setSubscriptionState(workshopID: String, _ state: SubscriptionRecord.State) throws {
        guard let id = WorkshopID.normalize(workshopID) else { throw LibraryError.invalid("\(workshopID) is not a Workshop id") }
        try locked {
            try database.transaction {
                let now = nowSeconds
                try ensurePlaceholder(workshopID: id, title: nil, moment: now)
                try database.run("""
                    INSERT INTO subscriptions(workshop_id, state, time_subscribed, last_seen, source) VALUES(?, ?, NULL, ?, 'client')
                    ON CONFLICT(workshop_id) DO UPDATE SET state = excluded.state
                    """, [.text(id), .text(state.rawValue), .integer(now)])
            }
        }
    }

    /// «Подписаться»: the library starts waiting for the item. The subscription becomes
    /// `pending-subscribe` (unless the client lists it already) and a job is made in that state;
    /// the click on Steam's own button is the owner's, and the client downloads. An item he removed
    /// here earlier is taken again when it arrives.
    @discardableResult
    public func requestSubscribe(workshopID: String, applyDisplay: String? = nil) throws -> DownloadJob {
        guard let id = WorkshopID.normalize(workshopID) else { throw LibraryError.invalid("\(workshopID) is not a Workshop id") }
        return try locked {
            try database.transaction {
                let now = nowSeconds
                try ensurePlaceholder(workshopID: id, title: nil, moment: now)
                let state = try subscriptionState(workshopID: id)
                switch state {
                case nil:
                    try database.run("INSERT INTO subscriptions(workshop_id, state, time_subscribed, last_seen, source) VALUES(?, 'pending-subscribe', NULL, ?, 'client')",
                                     [.text(id), .integer(now)])
                case .unsubscribed?, .gone?:
                    try database.run("UPDATE subscriptions SET state = 'pending-subscribe' WHERE workshop_id = ?", [.text(id)])
                case .pendingUnsubscribe?:
                    // He changed his mind before the client dropped it: it is still subscribed there.
                    try database.run("UPDATE subscriptions SET state = 'subscribed' WHERE workshop_id = ?", [.text(id)])
                case .subscribed?, .pendingSubscribe?:
                    break
                }
                // What he removed earlier must not keep the arrival out.
                try clearRemovalMemory(of: id)
                let present = try database.scalarInt("SELECT files_present FROM items WHERE key = ?", [.text(id)]) == 1
                let listed = state == .subscribed || state == .pendingUnsubscribe
                let jobState: DownloadJob.State = present ? .done : (listed ? .waiting : .pendingSubscribe)
                try database.run("""
                    INSERT INTO downloads(workshop_id, state, origin, reason_code, reason_text, bytes_total, bytes_done, requested_at, started_at, finished_at, apply_display)
                    VALUES(?, ?, 'client', ?, NULL, (SELECT file_size FROM workshop_metadata WHERE workshop_id = ?), NULL, ?, NULL, ?, ?)
                    ON CONFLICT(workshop_id) DO UPDATE SET state = excluded.state, origin = 'client', reason_code = excluded.reason_code, reason_text = NULL,
                        requested_at = excluded.requested_at, started_at = NULL, finished_at = excluded.finished_at, apply_display = excluded.apply_display
                    """, [.text(id), .text(jobState.rawValue), .optional(jobState == .waiting ? DownloadJob.reasonSteam : nil), .text(id),
                          .integer(now), .optional(present ? now : nil), .optional(applyDisplay)])
                guard let job = try download(workshopID: id) else { throw LibraryError.database("the job of \(id) was not written") }
                return job
            }
        }
    }

    /// «Отписаться», already confirmed by him: the subscription becomes `pending-unsubscribe` and a
    /// job that was waiting is cancelled. Nothing is deleted here: our copy goes when the client
    /// drops the id (`syncClient`), and the click on Steam's own button is the owner's.
    @discardableResult
    public func requestUnsubscribe(workshopID: String) throws -> SubscriptionRecord {
        guard let id = WorkshopID.normalize(workshopID) else { throw LibraryError.invalid("\(workshopID) is not a Workshop id") }
        return try locked {
            try database.transaction {
                let now = nowSeconds
                try ensurePlaceholder(workshopID: id, title: nil, moment: now)
                try database.run("""
                    INSERT INTO subscriptions(workshop_id, state, time_subscribed, last_seen, source) VALUES(?, 'pending-unsubscribe', NULL, ?, 'client')
                    ON CONFLICT(workshop_id) DO UPDATE SET state = 'pending-unsubscribe'
                    """, [.text(id), .integer(now)])
                try database.run("UPDATE downloads SET state = 'cancelled', finished_at = ? WHERE workshop_id = ? AND state NOT IN ('done', 'cancelled')",
                                 [.integer(now), .text(id)])
                guard let record = try subscription(workshopID: id) else { throw LibraryError.database("the subscription of \(id) was not written") }
                return record
            }
        }
    }

    // MARK: Downloads

    private static let downloadSelect = """
        SELECT d.*, COALESCE(i.title, '') AS title FROM downloads d LEFT JOIN items i ON i.key = d.workshop_id
        """

    private static func job(from row: SQLRow) -> DownloadJob {
        DownloadJob(workshopID: row.string("workshop_id") ?? "",
                    state: DownloadJob.State(rawValue: row.string("state") ?? "") ?? .waiting,
                    origin: DownloadJob.Origin(rawValue: row.string("origin") ?? "") ?? .sync,
                    reasonCode: row.string("reason_code"), reasonText: row.string("reason_text"),
                    bytesTotal: row.int("bytes_total"), bytesDone: row.int("bytes_done"),
                    requestedAt: row.int("requested_at") ?? 0, startedAt: row.int("started_at"), finishedAt: row.int("finished_at"),
                    applyDisplay: row.string("apply_display"), title: row.string("title") ?? "")
    }

    /// The rows of `downloads`, oldest request first.
    public func downloads(activeOnly: Bool = false) throws -> [DownloadJob] {
        try locked {
            try database.query(LibraryStore.downloadSelect + " ORDER BY d.requested_at, d.workshop_id").map(LibraryStore.job(from:))
                .filter { !activeOnly || $0.isActive }
        }
    }

    public func download(workshopID: String) throws -> DownloadJob? {
        try locked {
            try database.query(LibraryStore.downloadSelect + " WHERE d.workshop_id = ?", [.text(workshopID)]).first.map(LibraryStore.job(from:))
        }
    }

    /// «Отменить загрузку»: the library stops waiting. A subscription that was only asked for here
    /// (`pending-subscribe`) is dropped with it. What the client itself is downloading cannot be
    /// stopped from here; if it arrives, it is imported like any arrival.
    @discardableResult
    public func cancelDownload(workshopID: String) throws -> DownloadJob {
        try locked {
            try database.transaction {
                guard try download(workshopID: workshopID) != nil else { throw LibraryError.notFound("no download of \(workshopID)") }
                try database.run("UPDATE downloads SET state = 'cancelled', finished_at = ? WHERE workshop_id = ? AND state != 'done'", [.integer(nowSeconds), .text(workshopID)])
                try database.run("DELETE FROM subscriptions WHERE workshop_id = ? AND state = 'pending-subscribe'", [.text(workshopID)])
                guard let job = try download(workshopID: workshopID) else { throw LibraryError.database("the job of \(workshopID) is gone") }
                return job
            }
        }
    }

    /// Drops the rows that are done or cancelled. Returns how many went.
    @discardableResult
    public func clearFinishedDownloads() throws -> Int {
        try locked { try database.run("DELETE FROM downloads WHERE state IN ('done', 'cancelled')") }
    }

    // MARK: Following the client

    /// A result of the client's log as a word for `reason_code`.
    static func reasonCode(forResult result: String) -> String {
        var code = ""
        for scalar in result.lowercased().unicodeScalars {
            if (scalar.value >= 0x61 && scalar.value <= 0x7A) || (scalar.value >= 0x30 && scalar.value <= 0x39) {
                code.unicodeScalars.append(scalar)
            } else if !code.hasSuffix("-") {
                code += "-"
            }
        }
        let trimmed = code.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return trimmed.isEmpty ? "failed" : String(trimmed.prefix(40))
    }

    static let absentMetaKey = "client.absent"

    /// Forgets that an item was removed here, so that the client's copy is taken again: what
    /// «Подписаться» here and a new subscription in Steam both mean.
    private func clearRemovalMemory(of id: String) throws {
        try database.run("DELETE FROM forgotten WHERE workshop_id = ?", [.text(id)])
        try database.run("UPDATE items SET source_digest = NULL WHERE key = ? AND files_present = 0", [.text(id)])
    }

    /// True for an item whose copy was removed here: the importer passes the client's unchanged
    /// files over (`libraryState` says `removed`), so no job may wait for them.
    private func isRemovedHere(_ id: String) throws -> Bool {
        if try database.scalarInt("SELECT 1 FROM items WHERE key = ? AND files_present = 0 AND source_digest IS NOT NULL", [.text(id)]) != nil { return true }
        return try database.scalarInt("SELECT 1 FROM forgotten WHERE workshop_id = ?", [.text(id)]) != nil
    }

    /// Brings `subscriptions` and `downloads` in line with one look at the client.
    ///
    /// - New ids of the client's list become subscriptions (`source` client); a `pending-subscribe`
    ///   row the client now lists is subscribed. A row that was `unsubscribed` or `gone` and is
    ///   listed again is subscribed again, and a copy he removed here is taken again.
    /// - An id that left the client's list is marked `unsubscribed` («отписано в Steam») and its
    ///   copy stays. Only a row that was `pending-unsubscribe` (his own confirmed «Отписаться»)
    ///   loses its copy. Both happen only while the client's manifest was read whole and the row
    ///   is installed, and only when the id is still missing in a later look, taken at least
    ///   `Options.clientAbsenceSeconds` after the first look that missed it (every look in between
    ///   must have been able to speak and must have missed it too). A list that is empty while
    ///   more than one subscription would end is believed only after
    ///   `Options.clientEmptyListSeconds`. Until then the ids are in `awaitingConfirmation`. A
    ///   missing, empty or damaged file never ends a subscription.
    /// - Wanted lists of kind subscriptions add rows with `source` wanted; such a row goes again
    ///   when no wanted list of that kind names its id any more.
    /// - A subscription without files gets a job (`origin` sync), unless the copy was removed
    ///   here; every job that is not done or cancelled is moved to the state the client's files
    ///   show. Access Denied (15) makes it `failed` with `access-denied` and stays so until the
    ///   item arrives.
    @discardableResult
    public func syncClient(_ snapshot: ClientWorkshopSnapshot) throws -> ClientSyncSummary {
        var summary = ClientSyncSummary(manifestRead: snapshot.manifestRead, listed: snapshot.listedIDs.count)
        var copiesToRemove: [String] = []
        try locked {
            try database.transaction {
                let now = nowSeconds
                let wantedNow = "SELECT w.workshop_id FROM wanted_items w JOIN wanted_lists l ON l.id = w.list_id WHERE l.kind = 'subscriptions'"
                for row in try database.query("""
                    SELECT DISTINCT w.workshop_id FROM wanted_items w JOIN wanted_lists l ON l.id = w.list_id
                    WHERE l.kind = 'subscriptions' AND w.workshop_id NOT IN (SELECT workshop_id FROM subscriptions) ORDER BY w.workshop_id
                    """) {
                    guard let id = row.string("workshop_id") else { continue }
                    try database.run("INSERT INTO subscriptions(workshop_id, state, time_subscribed, last_seen, source) VALUES(?, 'subscribed', NULL, ?, 'wanted')",
                                     [.text(id), .integer(now)])
                    summary.wantedAdded.append(id)
                }
                // A row that only a wanted list stood for goes with the list (or the list's entry),
                // unless the client lists the id: then it becomes the client's row below.
                let clientListed = Set(snapshot.manifestRead ? snapshot.listedIDs : [])
                for row in try database.query("SELECT workshop_id FROM subscriptions WHERE source = 'wanted' AND state = 'subscribed' AND workshop_id NOT IN (\(wantedNow)) ORDER BY workshop_id") {
                    guard let id = row.string("workshop_id"), !clientListed.contains(id) else { continue }
                    try database.run("DELETE FROM subscriptions WHERE workshop_id = ?", [.text(id)])
                    try database.run("DELETE FROM downloads WHERE workshop_id = ? AND origin = 'sync' AND state != 'done'", [.text(id)])
                    summary.wantedDropped.append(id)
                }

                // What earlier looks missed, and since when: id to the moment of the first such look.
                let missedBefore = JSONText.decode([String: Int64].self, from: try meta(LibraryStore.absentMetaKey)) ?? [:]
                var missedNow: [String: Int64] = [:]
                if snapshot.manifestRead {
                    var existing: [String: (state: SubscriptionRecord.State, source: String)] = [:]
                    for row in try database.query("SELECT workshop_id, state, source FROM subscriptions") {
                        guard let id = row.string("workshop_id"), let state = SubscriptionRecord.State(rawValue: row.string("state") ?? "") else { continue }
                        existing[id] = (state, row.string("source") ?? "")
                    }
                    let listed = snapshot.listedIDs
                    let listedSet = Set(listed)
                    for id in listed {
                        let subscribedAt = snapshot.log.subscribedAt[id]
                        if let row = existing[id] {
                            var state = row.state
                            switch row.state {
                            case .pendingSubscribe:
                                state = .subscribed
                                summary.confirmed.append(id)
                            case .unsubscribed, .gone:
                                state = .subscribed
                                summary.resubscribed.append(id)
                                // Subscribed anew in Steam: a copy that went with the unsubscribing
                                // (or that he removed here) is wanted again.
                                try clearRemovalMemory(of: id)
                            case .subscribed, .pendingUnsubscribe:
                                break
                            }
                            try database.run("UPDATE subscriptions SET state = ?, source = 'client', last_seen = ?, time_subscribed = COALESCE(time_subscribed, ?) WHERE workshop_id = ?",
                                             [.text(state.rawValue), .integer(now), .optional(subscribedAt), .text(id)])
                        } else {
                            try ensurePlaceholder(workshopID: id, title: nil, moment: now)
                            try database.run("INSERT INTO subscriptions(workshop_id, state, time_subscribed, last_seen, source) VALUES(?, 'subscribed', ?, ?, 'client')",
                                             [.text(id), .optional(subscribedAt), .integer(now)])
                            summary.added.append(id)
                        }
                    }
                    // Only with the row installed does the client keep the list itself; only then
                    // does an id that is not on it mean "no longer subscribed".
                    if snapshot.row.installed {
                        let missing = existing.sorted(by: { $0.key < $1.key }).filter { id, row in
                            !listedSet.contains(id) && (row.state == .pendingUnsubscribe || (row.state == .subscribed && row.source == SubscriptionRecord.Source.client.rawValue))
                        }
                        // An empty list where several subscriptions were is what a client in an
                        // odd state shows (another account, a reset) far more often than what he did.
                        let wait = (listed.isEmpty && missing.count > 1) ? options.clientEmptyListSeconds : options.clientAbsenceSeconds
                        for (id, row) in missing {
                            let first = min(missedBefore[id] ?? snapshot.takenAt, snapshot.takenAt)
                            guard snapshot.takenAt - first >= wait else {
                                missedNow[id] = first
                                summary.awaitingConfirmation.append(id)
                                continue
                            }
                            try database.run("UPDATE subscriptions SET state = 'unsubscribed' WHERE workshop_id = ?", [.text(id)])
                            if row.state == .pendingUnsubscribe {
                                copiesToRemove.append(id)
                            } else {
                                summary.unsubscribedInSteam.append(id)
                            }
                        }
                        // Known only from a list, not kept by the client, and the Workshop says
                        // result 9: removed or hidden.
                        for row in try database.query("""
                            SELECT s.workshop_id FROM subscriptions s JOIN workshop_metadata m ON m.workshop_id = s.workshop_id
                            LEFT JOIN items i ON i.key = s.workshop_id
                            WHERE s.state = 'subscribed' AND s.source = 'wanted' AND m.result = 9 AND COALESCE(i.files_present, 0) = 0 ORDER BY s.workshop_id
                            """) {
                            guard let id = row.string("workshop_id"), !listedSet.contains(id) else { continue }
                            try database.run("UPDATE subscriptions SET state = 'gone' WHERE workshop_id = ?", [.text(id)])
                            summary.gone.append(id)
                        }
                    }
                }
                // A look that could not speak (no whole manifest, no installed row) breaks the run
                // of looks: `missedNow` is empty then, and the count starts again.
                if missedNow != missedBefore {
                    try setMeta(LibraryStore.absentMetaKey, missedNow.isEmpty ? nil : JSONText.encode(missedNow))
                }
                try refreshDownloads(snapshot, summary: &summary, now: now)
            }
        }
        // His own «Отписаться», and the client has dropped the id: our copy goes (the record,
        // with settings and favourite mark, stays as for every removal).
        for id in copiesToRemove {
            if let held = try item(key: id), held.filesPresent, held.origin == .workshop {
                try remove(key: id)
                summary.removedCopies.append(id)
            }
        }
        return summary
    }

    private func refreshDownloads(_ snapshot: ClientWorkshopSnapshot, summary: inout ClientSyncSummary, now: Int64) throws {
        var client: [String: ClientWorkshopSnapshot.Item] = [:]
        for item in snapshot.items { client[item.workshopID] = item }
        let activeFolders = Set(snapshot.downloadFolders.filter { snapshot.takenAt - Int64($0.newestChange) <= LibraryStore.activeDownloadSeconds }.map(\.workshopID))

        // A subscription whose files the library lacks is something to wait for; not one whose
        // copy he removed here, which the importer passes over.
        for row in try database.query("""
            SELECT s.workshop_id FROM subscriptions s LEFT JOIN items i ON i.key = s.workshop_id LEFT JOIN downloads d ON d.workshop_id = s.workshop_id
            WHERE s.state IN ('subscribed', 'pending-subscribe') AND COALESCE(i.files_present, 0) = 0 AND d.workshop_id IS NULL
                AND NOT (i.source_digest IS NOT NULL AND COALESCE(i.files_present, 0) = 0)
                AND s.workshop_id NOT IN (SELECT workshop_id FROM forgotten)
            ORDER BY s.workshop_id
            """) {
            guard let id = row.string("workshop_id") else { continue }
            try database.run("""
                INSERT INTO downloads(workshop_id, state, origin, reason_code, requested_at, bytes_total)
                VALUES(?, 'waiting', 'sync', 'steam', ?, (SELECT file_size FROM workshop_metadata WHERE workshop_id = ?))
                """, [.text(id), .integer(now), .text(id)])
            summary.jobsCreated.append(id)
        }
        // What the client is fetching right now and nobody asked for here (a subscription made in
        // Steam itself, an update of an item the library holds).
        for id in activeFolders.sorted() {
            guard try database.scalarInt("SELECT 1 FROM downloads WHERE workshop_id = ? AND state NOT IN ('done', 'cancelled')", [.text(id)]) == nil else { continue }
            try ensurePlaceholder(workshopID: id, title: nil, moment: now)
            try database.run("""
                INSERT INTO downloads(workshop_id, state, origin, requested_at, started_at, bytes_total)
                VALUES(?, 'downloading', 'client', ?, ?, (SELECT file_size FROM workshop_metadata WHERE workshop_id = ?))
                ON CONFLICT(workshop_id) DO UPDATE SET state = 'downloading', origin = 'client', reason_code = NULL, reason_text = NULL,
                    requested_at = excluded.requested_at, started_at = excluded.started_at, finished_at = NULL
                """, [.text(id), .integer(now), .integer(now), .text(id)])
            summary.jobsCreated.append(id)
        }

        for job in try database.query(LibraryStore.downloadSelect + " WHERE d.state NOT IN ('done', 'cancelled') ORDER BY d.workshop_id").map(LibraryStore.job(from:)) {
            let id = job.workshopID
            let held = try database.query("SELECT files_present, installed_manifest FROM items WHERE key = ?", [.text(id)]).first
            let present = held?.bool("files_present") ?? false
            let entry = client[id]
            let downloading = activeFolders.contains(id) || (snapshot.log.jobRunning && snapshot.log.jobItem == id)
            let lastResult = snapshot.log.itemResults[id]
            var state = job.state
            var code: String?
            var text: String?
            if downloading {
                state = .downloading
            } else if present {
                if entry?.installed == true, let theirs = entry?.manifest, let ours = held?.string("installed_manifest"), theirs != ours,
                   try meta(LibraryStore.updatesAutomaticKey) != "0" {
                    state = .importing
                } else {
                    state = .done
                }
            } else if try isRemovedHere(id) {
                // He removed the copy here: the importer leaves the client's unchanged files
                // alone, so this job would wait for ever.
                state = .cancelled
                code = DownloadJob.reasonRemovedHere
                text = "the copy was removed from the library here; it is taken again when it is subscribed to anew or Steam changes its files"
            } else if entry?.installed == true {
                state = .importing
            } else if snapshot.log.accessDenied.contains(id)
                        || (job.state == .failed && job.reasonCode == DownloadJob.reasonAccessDenied && lastResult?.isOK != true) {
                state = .failed
                code = DownloadJob.reasonAccessDenied
                text = DownloadJob.accessDeniedText
            } else if let lastResult, !lastResult.isOK, (lastResult.at ?? 0) >= job.requestedAt {
                state = .failed
                code = LibraryStore.reasonCode(forResult: lastResult.result)
                text = lastResult.result
            } else if !snapshot.manifestRead {
                // Nothing is known about the client: the row keeps saying what it said, except
                // that nothing is being fetched or taken right now.
                if job.state == .downloading || job.state == .importing || job.state == .failed {
                    state = .waiting
                    code = DownloadJob.reasonSteam
                } else {
                    code = job.reasonCode
                    text = job.reasonText
                }
            } else if entry?.listed == true || job.origin == .sync {
                state = .waiting
                code = snapshot.row.installed ? DownloadJob.reasonSteam : DownloadJob.reasonRow
                if entry?.listed != true { text = "the Steam client does not list this subscription" }
            } else {
                state = .pendingSubscribe
            }
            let startedAt = job.startedAt ?? ((state == .downloading || state == .importing) ? now : nil)
            let finishedAt: Int64? = (state == .done || state == .failed || state == .cancelled) ? (job.finishedAt ?? now) : nil
            guard state != job.state || code != job.reasonCode || text != job.reasonText || startedAt != job.startedAt || finishedAt != job.finishedAt else { continue }
            try database.run("""
                UPDATE downloads SET state = ?, reason_code = ?, reason_text = ?, started_at = ?, finished_at = ?,
                    bytes_total = COALESCE(bytes_total, (SELECT file_size FROM workshop_metadata WHERE workshop_id = ?)) WHERE workshop_id = ?
                """, [.text(state.rawValue), .optional(code), .optional(text), .optional(startedAt), .optional(finishedAt), .text(id), .text(id)])
            summary.jobsChanged.append(id)
            if state == .done, let done = try download(workshopID: id) { summary.arrived.append(done) }
        }
    }
}

/// One pass of following the client: look, bring the subscriptions in line, import what arrived
/// or was updated, bring the jobs in line. The window runs one every few seconds while it is open
/// (the same rhythm as `steam watch`); `requireStable` then makes an arrival wait for a second
/// look that finds it unchanged.
public struct ClientWorkshopSession: Sendable {
    public struct Pass: Sendable {
        public var snapshot: ClientWorkshopSnapshot
        /// What the look changed in `subscriptions` and `downloads`, the jobs that arrived included.
        public var sync: ClientSyncSummary
        /// What the importer did with the client's folders in this pass.
        public var events: [SteamImportEvent]
        /// The rows of `downloads` that are not done or cancelled, after the pass.
        public var jobs: [DownloadJob]
    }

    public let store: LibraryStore
    public let client: ClientWorkshop
    private var importer: SteamImporter

    public init(store: LibraryStore, client: ClientWorkshop, importOptions: ImportOptions = ImportOptions()) {
        self.store = store
        self.client = client
        importer = SteamImporter(store: store, bridge: client.bridge, importOptions: importOptions)
    }

    public mutating func pass(requireStable: Bool = true) throws -> Pass {
        let snapshot = client.snapshot()
        var sync = try store.syncClient(snapshot)
        importer.holdClientUpdates = !(try store.automaticUpdates())
        let (_, events) = importer.pass(requireStable: requireStable, repeatWaiting: false)
        // The imports of this pass move their jobs on at once.
        if events.contains(where: { $0.kind == .imported || $0.kind == .replaced }) {
            let after = try store.syncClient(snapshot)
            sync.jobsChanged += after.jobsChanged.filter { !sync.jobsChanged.contains($0) }
            sync.arrived += after.arrived
        }
        return Pass(snapshot: snapshot, sync: sync, events: events, jobs: try store.downloads(activeOnly: true))
    }

    /// «Обновить» on a tile marked «Обновление» while «Обновлять автоматически» is off (or to
    /// take a held update at once): imports the client's newer copy of this one item now, beside
    /// the old one and swapped in, without waiting for a second look. Nothing is downloaded: an
    /// item the client has not fetched yet gives no `replaced` event.
    public mutating func applyUpdate(workshopID: String) throws -> Pass {
        guard let id = WorkshopID.normalize(workshopID) else { throw LibraryError.invalid("\(workshopID) is not a Workshop id") }
        let snapshot = client.snapshot()
        var sync = try store.syncClient(snapshot)
        let (_, events) = importer.pass(requireStable: false, onlyIDs: [id], includeBase: false, repeatWaiting: true)
        if events.contains(where: { $0.kind == .imported || $0.kind == .replaced }) {
            let after = try store.syncClient(snapshot)
            sync.jobsChanged += after.jobsChanged.filter { !sync.jobsChanged.contains($0) }
            sync.arrived += after.arrived
        }
        return Pass(snapshot: snapshot, sync: sync, events: events, jobs: try store.downloads(activeOnly: true))
    }
}
