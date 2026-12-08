import Foundation

// The Steam client's own Workshop, read (amendment of 2026-12-02 to the increment 11 contract).
//
// With the row of app 431960 installed in the client's library, the client keeps the owner's
// subscriptions by itself, as on Windows: it lists them in its Workshop manifest, downloads new
// ones, updates changed ones and says what it does in its Workshop log. The library never downloads
// anything; it reads what the client did and follows. Everything here is read through `SteamGate`
// (by way of `SteamBridge`); this file names no path and writes nothing.

/// What the client's Workshop log says, as far as the library has a use for it.
///
/// The parser was written from the shapes of the lines of a real client log of this Mac
/// (2026-12-02); the tests use invented lines in those shapes. A line looks like
/// `[2026-12-02 04:39:31] [AppID 431960] Detected workshop change : added subscribed item 123`.
public struct ClientWorkshopLog: Sendable, Equatable {
    public enum Event: Sendable, Equatable {
        /// `Starting Workshop download job (downloading updating )`: the words between the
        /// brackets, or `(requested item <id> )` with the id.
        case jobStarted(flags: [String], item: String?)
        /// `Download item <id> result : <result>`.
        case itemResult(id: String, result: String)
        /// `Finished Workshop download job : <result>`.
        case jobFinished(result: String)
        /// `Update canceled: <reason>`: the job ended without a result of its own.
        case jobCancelled(reason: String)
        /// `… changed cached item <id>, new manifest <manifest>`: the Workshop has a new version.
        case manifestChanged(id: String, manifest: String)
        /// `… added subscribed item <id>`.
        case subscribed(id: String)
        /// `skipping item <id> because item entry result = Access Denied (15)`.
        case accessDenied(id: String)
        /// `… removing unknown item <id>`.
        case removedUnknown(id: String)
    }

    public struct Entry: Sendable, Equatable {
        public var at: Date?
        public var event: Event
    }

    /// The recognised lines, oldest first.
    public private(set) var entries: [Entry] = []

    public init() {}

    public init(text: String) {
        read(text)
    }

    private static func digits(after marker: String, in line: Substring) -> (id: String, rest: Substring)? {
        guard let range = line.range(of: marker) else { return nil }
        let tail = line[range.upperBound...]
        let run = tail.prefix(while: { $0.isASCII && $0.isNumber })
        guard let id = WorkshopID.normalize(String(run)) else { return nil }
        return (id, tail[run.endIndex...])
    }

    private static func text(after marker: String, in line: Substring) -> String? {
        guard let range = line.range(of: marker) else { return nil }
        return String(line[range.upperBound...].trimmingCharacters(in: .whitespaces).prefix(200))
    }

    public mutating func read(_ text: String) {
        let appMarker = "[AppID \(SteamGate.appID)]"
        for line in SteamLogSignals.lines(of: text) {
            guard line.contains(appMarker) else { continue }
            let at = SteamLogSignals.timestamp(of: line)
            func add(_ event: Event) { entries.append(Entry(at: at, event: event)) }
            if let range = line.range(of: "Starting Workshop download job") {
                var flags: [String] = []
                var item: String?
                let rest = line[range.upperBound...]
                if let open = rest.firstIndex(of: "("), let close = rest.lastIndex(of: ")"), open < close {
                    let inside = rest[rest.index(after: open)..<close]
                    if let requested = ClientWorkshopLog.digits(after: "requested item ", in: inside) {
                        item = requested.id
                        flags = ["requested"]
                    } else {
                        flags = inside.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
                    }
                }
                add(.jobStarted(flags: flags, item: item))
            } else if let found = ClientWorkshopLog.digits(after: "Download item ", in: line), let result = ClientWorkshopLog.text(after: " result : ", in: found.rest) {
                add(.itemResult(id: found.id, result: result))
            } else if let result = ClientWorkshopLog.text(after: "Finished Workshop download job : ", in: line) {
                add(.jobFinished(result: result))
            } else if let reason = ClientWorkshopLog.text(after: "Update canceled: ", in: line) {
                add(.jobCancelled(reason: reason))
            } else if let found = ClientWorkshopLog.digits(after: "changed cached item ", in: line),
                      let manifest = ClientWorkshopLog.digits(after: "new manifest ", in: found.rest) {
                add(.manifestChanged(id: found.id, manifest: manifest.id))
            } else if let found = ClientWorkshopLog.digits(after: "added subscribed item ", in: line) {
                add(.subscribed(id: found.id))
            } else if let found = ClientWorkshopLog.digits(after: "skipping item ", in: line), found.rest.contains("Access Denied") {
                add(.accessDenied(id: found.id))
            } else if let found = ClientWorkshopLog.digits(after: "removing unknown item ", in: line) {
                add(.removedUnknown(id: found.id))
            }
        }
    }

    /// What one item's last download ended with.
    public struct ItemResult: Sendable, Equatable, Codable {
        public var result: String
        /// Seconds since 1970; nil when the line had no readable stamp.
        public var at: Int64?
        public var isOK: Bool { result.uppercased() == "OK" }
    }

    /// The log boiled down to what is true at its end.
    public struct Summary: Sendable, Equatable, Codable {
        /// A download job started and neither a result for its item, a finish nor a cancel followed.
        public var jobRunning = false
        public var jobStartedAt: Int64?
        /// The words of the running or last job (`downloading`, `updating`, `requested`).
        public var jobFlags: [String] = []
        /// The item the running or last job was started for, when the line named one.
        public var jobItem: String?
        /// `No Error`, or `canceled: <reason>`.
        public var lastJobResult: String?
        public var lastJobEndedAt: Int64?
        /// The last result per Workshop id.
        public var itemResults: [String: ItemResult] = [:]
        /// Ids the client passes over because the Workshop answers Access Denied (15), sorted. An
        /// id leaves the list when a later download of it ends with OK.
        public var accessDenied: [String] = []
        /// The newest manifest the client heard of per id (`changed cached item`).
        public var newManifests: [String: String] = [:]
        /// When the client noticed a subscription (`added subscribed item`).
        public var subscribedAt: [String: Int64] = [:]
        /// Ids the client dropped as unknown, sorted.
        public var removedUnknown: [String] = []

        public init() {}
    }

    /// - Parameters:
    ///   - now: a job that started more than `staleAfter` seconds before this moment and never
    ///     ended is not called running (the client was closed in the middle).
    public func summary(now: Date = Date(), staleAfter: Double = 3600) -> Summary {
        var summary = Summary()
        var denied: Set<String> = []
        var unknown: Set<String> = []
        func seconds(_ date: Date?) -> Int64? { date.map { Int64($0.timeIntervalSince1970) } }
        for entry in entries {
            switch entry.event {
            case .jobStarted(let flags, let item):
                summary.jobRunning = true
                summary.jobStartedAt = seconds(entry.at)
                summary.jobFlags = flags
                summary.jobItem = item
            case .itemResult(let id, let result):
                let record = ItemResult(result: result, at: seconds(entry.at))
                summary.itemResults[id] = record
                if record.isOK {
                    denied.remove(id)
                } else if result.lowercased().contains("access denied") {
                    denied.insert(id)
                }
                // A job that was started for one item ends with that item's result.
                if summary.jobRunning, summary.jobItem == id {
                    summary.jobRunning = false
                    summary.lastJobResult = result
                    summary.lastJobEndedAt = seconds(entry.at)
                }
            case .jobFinished(let result):
                summary.jobRunning = false
                summary.lastJobResult = result
                summary.lastJobEndedAt = seconds(entry.at)
            case .jobCancelled(let reason):
                summary.jobRunning = false
                summary.lastJobResult = "canceled: " + reason
                summary.lastJobEndedAt = seconds(entry.at)
            case .manifestChanged(let id, let manifest):
                summary.newManifests[id] = manifest
            case .subscribed(let id):
                if let at = seconds(entry.at) { summary.subscribedAt[id] = at }
                unknown.remove(id)
            case .accessDenied(let id):
                denied.insert(id)
            case .removedUnknown(let id):
                unknown.insert(id)
            }
        }
        if summary.jobRunning, let started = summary.jobStartedAt, now.timeIntervalSince1970 - Double(started) > staleAfter {
            summary.jobRunning = false
        }
        summary.accessDenied = denied.sorted()
        summary.removedUnknown = unknown.sorted()
        return summary
    }
}

/// One look at the client's Workshop: its manifest, its log, its downloads folder and the row.
public struct ClientWorkshopSnapshot: Sendable, Equatable, Codable {
    public struct Item: Sendable, Equatable, Codable {
        public var workshopID: String
        /// The client lists it (`WorkshopItemDetails`): it keeps the item for the account.
        public var listed: Bool
        /// The client calls its files installed (`WorkshopItemsInstalled`).
        public var installed: Bool
        public var sizeBytes: Int64?
        /// The manifest of the files the client has.
        public var manifest: String?
        public var timeUpdated: Int64?
        /// The manifest the Workshop has now.
        public var latestManifest: String?
        /// The client knows a newer version than the one it holds.
        public var updateDue: Bool
    }

    public struct Row: Sendable, Equatable, Codable {
        /// `appmanifest_431960.acf` exists and could be read.
        public var manifestPresent = false
        /// StateFlags has bit 4 and an install folder is named.
        public var installed = false
        /// Installed and nothing pending.
        public var settled = false
        public var stateFlags: Int?
        public var buildID: String?
        public var installDir: String?
        /// The install folder is there.
        public var folderPresent = false
        /// The install folder holds `assets/shaders`: it can serve as the base installation.
        public var hasBase = false

        public init() {}
    }

    public var steamRoot: String
    public var steamRootExists: Bool
    /// A `steam_osx` process exists.
    public var steamRunning: Bool
    /// Seconds since 1970.
    public var takenAt: Int64
    /// The client's Workshop manifest was found and read. False: nothing below says anything
    /// about subscriptions, and nobody may conclude that one ended.
    public var manifestRead = false
    /// Every id the manifest names, listed ones first in the order of the file.
    public var items: [Item] = []
    public var needsDownload = false
    public var needsUpdate = false
    public var row = Row()
    public var logRead = false
    public var log = ClientWorkshopLog.Summary()
    /// What lies in the client's downloads folder right now: the items it is fetching.
    public var downloadFolders: [SteamGate.DownloadFolder] = []
    public var notes: [String] = []

    public init(steamRoot: String, steamRootExists: Bool, steamRunning: Bool, takenAt: Int64) {
        self.steamRoot = steamRoot
        self.steamRootExists = steamRootExists
        self.steamRunning = steamRunning
        self.takenAt = takenAt
    }

    /// The ids the client keeps for the account, in the order of its file.
    public var listedIDs: [String] { items.filter(\.listed).map(\.workshopID) }

    public func item(_ workshopID: String) -> Item? {
        items.first { $0.workshopID == workshopID }
    }

    /// True when the client is fetching this item right now, as far as a look can tell.
    public func isDownloading(_ workshopID: String) -> Bool {
        downloadFolders.contains { $0.workshopID == workshopID } || (log.jobRunning && log.jobItem == workshopID)
    }
}

/// Reads the client's Workshop. Read-only; every file goes through the gate of the bridge.
public struct ClientWorkshop: Sendable {
    public let bridge: SteamBridge
    /// Whether a Steam client runs. Replaceable for tests; the default asks the process table.
    public var steamIsRunning: @Sendable () -> Bool

    public init(bridge: SteamBridge, steamIsRunning: @escaping @Sendable () -> Bool = { ProcessList.steamClientIsRunning() }) {
        self.bridge = bridge
        self.steamIsRunning = steamIsRunning
    }

    public init(steamRoot: URL = SteamGate.defaultSteamRoot, steamIsRunning: @escaping @Sendable () -> Bool = { ProcessList.steamClientIsRunning() }) {
        self.init(bridge: SteamBridge(steamRoot: steamRoot), steamIsRunning: steamIsRunning)
    }

    public func snapshot() -> ClientWorkshopSnapshot {
        let now = bridge.now()
        let root = bridge.gate.steamRoot.path
        var snapshot = ClientWorkshopSnapshot(steamRoot: root, steamRootExists: FileTree.entryKind(atPath: root) == .directory,
                                              steamRunning: steamIsRunning(), takenAt: Int64(now.timeIntervalSince1970))
        guard snapshot.steamRootExists else {
            snapshot.notes.append("the Steam folder \(root) does not exist")
            return snapshot
        }

        let (manifests, notes) = bridge.workshopManifests()
        snapshot.notes += notes
        if !manifests.isEmpty {
            snapshot.manifestRead = true
            var seen: Set<String> = []
            var listed: [ClientWorkshopSnapshot.Item] = []
            var others: [ClientWorkshopSnapshot.Item] = []
            for manifest in manifests {
                snapshot.needsDownload = snapshot.needsDownload || manifest.needsDownload
                snapshot.needsUpdate = snapshot.needsUpdate || manifest.needsUpdate
                for id in manifest.detailsOrder where seen.insert(id).inserted {
                    let detail = manifest.details[id]
                    let installed = manifest.installed[id]
                    listed.append(ClientWorkshopSnapshot.Item(
                        workshopID: id, listed: true, installed: installed != nil, sizeBytes: installed?.size,
                        manifest: installed?.manifest ?? detail?.manifest, timeUpdated: installed?.timeUpdated ?? detail?.timeUpdated,
                        latestManifest: detail?.latestManifest,
                        updateDue: detail.map { WorkshopManifest.Detail(manifest: installed?.manifest ?? $0.manifest, timeUpdated: nil,
                                                                        latestManifest: $0.latestManifest, latestTimeUpdated: nil).updateDue } ?? false))
                }
                for id in manifest.installedOrder where seen.insert(id).inserted {
                    let installed = manifest.installed[id]
                    others.append(ClientWorkshopSnapshot.Item(workshopID: id, listed: false, installed: true, sizeBytes: installed?.size,
                                                              manifest: installed?.manifest, timeUpdated: installed?.timeUpdated,
                                                              latestManifest: nil, updateDue: false))
                }
            }
            snapshot.items = listed + others
        }

        let row = bridge.rowInstall()
        if let manifest = row.manifest {
            snapshot.row.manifestPresent = true
            snapshot.row.stateFlags = manifest.stateFlags
            snapshot.row.buildID = manifest.buildID
            snapshot.row.installDir = manifest.installDir
            snapshot.row.folderPresent = row.folderPresent
            snapshot.row.hasBase = row.hasBase
            // The gate knows one install folder; a manifest that names another is not this row.
            let named = manifest.installDir?.lowercased() == SteamGate.rowInstallFolderName
            snapshot.row.installed = manifest.isInstalled && named && row.folderPresent
            snapshot.row.settled = manifest.isSettled && named && row.folderPresent
            if manifest.isInstalled, !named {
                snapshot.notes.append("the app manifest names the install folder \(manifest.installDir ?? "?"), not \(SteamGate.rowInstallFolderName)")
            }
        }

        if let text = bridge.logTail(.workshop) {
            snapshot.logRead = true
            snapshot.log = ClientWorkshopLog(text: text).summary(now: now, staleAfter: bridge.policy.logWindowSeconds)
        }
        snapshot.downloadFolders = bridge.downloadFolders()
        return snapshot
    }
}

/// The client as the window's status bar and `driftglass-library steam client` show it.
public struct ClientWorkshopState: Sendable, Equatable, Codable {
    public struct Row: Sendable, Equatable, Codable {
        public var installed: Bool
        /// Nil when the application cache was not looked at.
        public var patched: Bool?
        /// `present`, `missing` or `written`; nil when not looked at.
        public var launcher: String?
        public var changeNumber: Int?
        public var stateFlags: Int?
        public var buildID: String?
        public var installDir: String?
        public var folderPresent: Bool
        /// The result and the detail of the row helper's status, when it was asked.
        public var result: String?
        public var detail: String?
    }

    /// Something the client is doing, or has to do, for one item.
    public struct Job: Sendable, Equatable, Codable {
        public enum Kind: String, Sendable, Codable { case download, update }
        public enum State: String, Sendable, Codable {
            /// Its files are in the client's downloads folder, or the running job was started for it.
            case downloading
            /// Listed and not installed, or a newer version is known: the client will fetch it.
            case queued
            /// The last download ended with something else than OK (`result`).
            case failed
            /// Access Denied (15): «нет доступа в Steam».
            case noAccess = "no-access"
        }

        public var workshopID: String
        public var kind: Kind
        public var state: State
        /// What lies in the downloads folder. Steam preallocates: this is no progress.
        public var bytesOnDisk: Int64?
        public var result: String?
    }

    public var steamRoot: String
    public var steamRootExists: Bool
    public var steamRunning: Bool
    public var row: Row
    public var manifestRead: Bool
    /// How many items the client keeps for the account, and how many of them it has installed.
    public var listedCount: Int
    public var installedCount: Int
    public var needsDownload: Bool
    public var needsUpdate: Bool
    public var jobRunning: Bool
    public var jobStartedAt: Int64?
    public var lastJobResult: String?
    public var jobs: [Job]
    public var accessDenied: [String]
    public var notes: [String]

    /// - Parameter row: the status of the row helper (`SteamRowGate.status()`), when it was asked.
    public init(snapshot: ClientWorkshopSnapshot, row report: SteamRowReport? = nil) {
        steamRoot = snapshot.steamRoot
        steamRootExists = snapshot.steamRootExists
        steamRunning = snapshot.steamRunning
        row = Row(installed: report?.installed ?? snapshot.row.installed, patched: report?.patched, launcher: report?.launcher.rawValue,
                  changeNumber: report?.changeNumber, stateFlags: snapshot.row.stateFlags, buildID: snapshot.row.buildID,
                  installDir: snapshot.row.installDir, folderPresent: snapshot.row.folderPresent,
                  result: report?.result.rawValue, detail: report?.detail)
        manifestRead = snapshot.manifestRead
        listedCount = snapshot.items.filter(\.listed).count
        installedCount = snapshot.items.filter { $0.listed && $0.installed }.count
        needsDownload = snapshot.needsDownload
        needsUpdate = snapshot.needsUpdate
        jobRunning = snapshot.log.jobRunning
        jobStartedAt = snapshot.log.jobStartedAt
        lastJobResult = snapshot.log.lastJobResult
        accessDenied = snapshot.log.accessDenied
        notes = snapshot.notes

        var found: [String: Job] = [:]
        let installed = Set(snapshot.items.filter(\.installed).map(\.workshopID))
        for folder in snapshot.downloadFolders {
            found[folder.workshopID] = Job(workshopID: folder.workshopID, kind: installed.contains(folder.workshopID) ? .update : .download,
                                           state: .downloading, bytesOnDisk: folder.bytes, result: nil)
        }
        if snapshot.log.jobRunning, let id = snapshot.log.jobItem, found[id] == nil {
            found[id] = Job(workshopID: id, kind: installed.contains(id) ? .update : .download, state: .downloading, bytesOnDisk: nil, result: nil)
        }
        for item in snapshot.items where item.listed && found[item.workshopID] == nil {
            if !item.installed {
                found[item.workshopID] = Job(workshopID: item.workshopID, kind: .download, state: .queued, bytesOnDisk: nil, result: nil)
            } else if item.updateDue {
                found[item.workshopID] = Job(workshopID: item.workshopID, kind: .update, state: .queued, bytesOnDisk: nil, result: nil)
            }
        }
        for (id, result) in snapshot.log.itemResults where !result.isOK && !installed.contains(id) {
            guard found[id]?.state != .downloading else { continue }
            found[id] = Job(workshopID: id, kind: .download, state: .failed, bytesOnDisk: nil, result: result.result)
        }
        for id in snapshot.log.accessDenied where found[id]?.state != .downloading && !installed.contains(id) {
            found[id] = Job(workshopID: id, kind: .download, state: .noAccess, bytesOnDisk: nil, result: "Access Denied (15)")
        }
        jobs = found.values.sorted { $0.workshopID < $1.workshopID }
    }
}
