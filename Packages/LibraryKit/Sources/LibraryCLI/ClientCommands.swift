import Foundation
import LibraryKit

// The commands about the Steam client's own Workshop (amendment of 2026-12-02): `steam client`,
// `subscriptions`, `downloads`. They read the client's files through the gate and write only the
// library's database; nothing here downloads or touches a Steam folder.

extension LibraryCLI {
    static func clientWorkshop(_ context: Context) -> ClientWorkshop {
        ClientWorkshop(bridge: context.bridge(quietSeconds: nil), steamIsRunning: context.environment.steamIsRunning)
    }

    /// The row helper's gate for a look (`status`): it reads and writes nothing here.
    static func rowStatus(_ context: Context) -> SteamRowReport {
        var configuration = SteamRowGate.Configuration(steamRoot: context.steamRoot, supportDirectory: LibraryPaths.applicationSupport,
                                                       bundle: URL(fileURLWithPath: "/Applications/Driftglass.app", isDirectory: true))
        configuration.steamIsRunning = context.environment.steamIsRunning
        return SteamRowGate(configuration).status()
    }

    // MARK: steam client

    static func steamClient(_ raw: [String], _ context: Context) throws {
        let arguments = try Arguments(raw)
        guard arguments.positional.isEmpty else { throw UsageError(message: "steam client takes no arguments") }
        let snapshot = clientWorkshop(context).snapshot()
        let state = ClientWorkshopState(snapshot: snapshot, row: snapshot.steamRootExists ? rowStatus(context) : nil)
        let out = context.output
        try out.emit(state)
        out.say("Steam folder: \(state.steamRoot) (\(state.steamRootExists ? "found" : "not found")); Steam client: \(state.steamRunning ? "running" : "not running")")
        var row = state.row.installed ? "installed" : "not installed"
        if let build = state.row.buildID { row += ", build \(build)" }
        if let patched = state.row.patched { row += patched ? ", patched (launchable)" : ", not patched" }
        if let launcher = state.row.launcher { row += ", launcher \(launcher)" }
        if let detail = state.row.detail { row += " (\(state.row.result ?? "?"): \(detail))" }
        out.say("row of app \(SteamGate.appID): \(row)")
        if state.manifestRead {
            out.say("Workshop: \(state.listedCount) kept for the account, \(state.installedCount) installed\(state.needsDownload ? ", downloads due" : "")\(state.needsUpdate ? ", updates due" : "")")
        } else {
            out.say("Workshop: the client's manifest is not there")
        }
        if state.jobRunning { out.say("a download job is running since \(date(state.jobStartedAt))") }
        if let last = state.lastJobResult { out.say("last job: \(last)") }
        for job in state.jobs {
            var line = "  \(pad(job.workshopID, 12)) \(pad(job.kind.rawValue, 9)) \(job.state.rawValue)"
            if let bytes = job.bytesOnDisk { line += ", \(ByteCount.text(bytes)) in the downloads folder" }
            if let result = job.result { line += ", \(result)" }
            out.say(line)
        }
        for note in state.notes { out.say("note: \(note)") }
        if !state.steamRootExists { out.raise(exitNotFound) }
    }

    // MARK: subscriptions

    struct SubscriptionsDocument: Encodable {
        var counts: SubscriptionCounts
        var subscriptions: [SubscriptionRecord]
    }

    struct SubscriptionSyncDocument: Encodable {
        var steamRoot: String
        var steamRootExists: Bool
        var rowInstalled: Bool
        var summary: ClientSyncSummary
        var counts: SubscriptionCounts
        var notes: [String]
    }

    static func subscriptions(_ raw: [String], _ context: Context) throws {
        let action = raw.first.flatMap { $0.hasPrefix("--") ? nil : $0 } ?? "list"
        let rest = raw.first == action ? Array(raw.dropFirst()) : raw
        let out = context.output
        switch action {
        case "list":
            let arguments = try Arguments(rest, values: ["--state"])
            guard arguments.positional.isEmpty else { throw UsageError(message: "subscriptions list takes no arguments") }
            var states: Set<SubscriptionRecord.State>?
            for text in arguments.all("--state") {
                guard let state = SubscriptionRecord.State(rawValue: text) else { throw UsageError(message: "\(text) is not a subscription state") }
                states = (states ?? []).union([state])
            }
            let store = try context.openStore()
            let records = try store.subscriptions(states: states)
            let counts = try store.subscriptionCounts()
            try out.emit(SubscriptionsDocument(counts: counts, subscriptions: records))
            for record in records {
                var line = "\(pad(record.workshopID, 12)) \(pad(record.state.rawValue, 19)) \(pad(record.source.rawValue, 6)) \(record.filesPresent ? "files" : "     ") \(record.title.isEmpty ? "(no title)" : record.title)"
                if let text = record.statusText { line += "  [\(text)]" }
                out.say(line)
            }
            out.say("\(counts.subscribed) subscribed (\(counts.present) with files, \(counts.missing) missing, \(counts.noAccess) without access in Steam, \(counts.removedHere) removed here), "
                + "\(counts.pendingSubscribe) waiting for Steam's subscribe, \(counts.pendingUnsubscribe) being unsubscribed, \(counts.unsubscribed) unsubscribed in Steam, \(counts.gone) gone")
        case "sync":
            let arguments = try Arguments(rest)
            guard arguments.positional.isEmpty else { throw UsageError(message: "subscriptions sync takes no arguments") }
            let snapshot = clientWorkshop(context).snapshot()
            let store = try context.openStore()
            let summary = try store.syncClient(snapshot)
            let counts = try store.subscriptionCounts()
            try out.emit(SubscriptionSyncDocument(steamRoot: snapshot.steamRoot, steamRootExists: snapshot.steamRootExists, rowInstalled: snapshot.row.installed,
                                                  summary: summary, counts: counts, notes: snapshot.notes))
            if summary.manifestRead {
                out.say("the Steam client lists \(summary.listed) items\(snapshot.row.installed ? "" : " (the row is not installed: nothing is marked as unsubscribed)")")
            } else {
                out.say("the Steam client's Workshop manifest was not found; only the wanted lists were read")
            }
            out.say("\(summary.added.count) new, \(summary.confirmed.count) confirmed, \(summary.resubscribed.count) subscribed again, \(summary.unsubscribedInSteam.count) unsubscribed in Steam (copies kept), "
                + "\(summary.removedCopies.count) copies removed after your own unsubscribe, \(summary.wantedAdded.count) from wanted lists, \(summary.gone.count) gone")
            if !summary.awaitingConfirmation.isEmpty {
                out.say("\(summary.awaitingConfirmation.count) no longer in the client's list; nothing is marked or removed until a later look still misses them")
            }
            if !summary.wantedDropped.isEmpty { out.say("\(summary.wantedDropped.count) dropped with their wanted list") }
            out.say("jobs: \(summary.jobsCreated.count) new, \(summary.jobsChanged.count) changed, \(summary.arrived.count) arrived")
            for note in snapshot.notes { out.say("note: \(note)") }
            if !snapshot.steamRootExists { out.raise(exitNotFound) }
        case "check":
            // «Сверить подписки со Steam» (round 3): one pass over the client (the importer included).
            let arguments = try Arguments(rest)
            guard arguments.positional.isEmpty else { throw UsageError(message: "subscriptions check takes no arguments") }
            let store = try context.openStore()
            var session = ClientWorkshopSession(store: store, client: clientWorkshop(context))
            let report = try session.checkSubscriptions()
            try out.emit(report)
            if let problem = report.problem { out.say(problem) }
            out.say("listed by the client: \(report.listed); new: \(report.added.count); waiting for the client: \(report.queued.count); "
                + "left the client's list (copies kept): \(report.left.count); to be confirmed by a later look: \(report.awaitingConfirmation.count)")
            out.say("marked «отписано в Steam» with a copy here: \(report.unsubscribedWithCopy.count); «нет доступа в Steam»: \(report.noAccess.count); "
                + "missing: \(report.missing.count); copies removed after your own unsubscribe: \(report.removedCopies.count)")
            for note in report.notes { out.say("note: \(note)") }
            if !report.steamRootExists { out.raise(exitNotFound) } else if !report.manifestRead { out.raise(exitPartial) }
        default:
            throw UsageError(message: "unknown subscriptions action \(action)")
        }
    }

    // MARK: downloads

    static func jobLine(_ job: DownloadJob) -> String {
        var state = job.state.rawValue
        if let code = job.reasonCode { state += "(\(code))" }
        var line = "\(pad(job.workshopID, 12)) \(pad(state, 26)) \(pad(job.origin.rawValue, 6)) \(job.title.isEmpty ? "(no title)" : job.title)"
        if let text = job.reasonText { line += "  [\(text)]" }
        return line
    }

    static func downloads(_ raw: [String], _ context: Context) throws {
        let action = raw.first.flatMap { $0.hasPrefix("--") ? nil : $0 } ?? "list"
        let rest = raw.first == action ? Array(raw.dropFirst()) : raw
        let out = context.output
        switch action {
        case "list":
            let arguments = try Arguments(rest, flags: ["--all", "--no-sync"])
            guard arguments.positional.isEmpty else { throw UsageError(message: "downloads list takes no arguments") }
            let store = try context.openStore()
            // The rows follow the client: a look at it first, unless told otherwise.
            if !arguments.has("--no-sync") { try store.syncClient(clientWorkshop(context).snapshot()) }
            let jobs = try store.downloads(activeOnly: !arguments.has("--all"))
            try out.emit(jobs)
            for job in jobs { out.say(jobLine(job)) }
            out.say("\(jobs.count) \(arguments.has("--all") ? "rows" : "jobs")")
        case "add":
            let arguments = try Arguments(rest, values: ["--display"])
            guard !arguments.positional.isEmpty else { throw UsageError(message: "downloads add needs a Workshop id") }
            var ids: [String] = []
            for text in arguments.positional {
                guard let id = WorkshopID.fromAddressOrID(text) else { throw UsageError(message: "\(text) is not a Workshop id") }
                ids.append(id)
            }
            let store = try context.openStore()
            let jobs = try ids.map { try store.requestSubscribe(workshopID: $0, applyDisplay: arguments.value("--display")) }
            try out.emit(jobs)
            for job in jobs { out.say(jobLine(job)) }
            if jobs.contains(where: { $0.state == .pendingSubscribe }) {
                out.say("the Steam client downloads: subscribe on the item's page in Steam (steam://url/CommunityFilePage/<id>)")
            }
        case "cancel":
            let arguments = try Arguments(rest)
            guard !arguments.positional.isEmpty else { throw UsageError(message: "downloads cancel needs a Workshop id") }
            let store = try context.openStore()
            var jobs: [DownloadJob] = []
            var missing: [String] = []
            for text in arguments.positional {
                guard let id = WorkshopID.fromAddressOrID(text) else { throw UsageError(message: "\(text) is not a Workshop id") }
                if try store.download(workshopID: id) == nil { missing.append(id) } else { jobs.append(try store.cancelDownload(workshopID: id)) }
            }
            try out.emit(jobs)
            for job in jobs { out.say(jobLine(job)) }
            for id in missing { out.say("no download of \(id)") }
            if !missing.isEmpty { out.raise(exitNotFound) }
        default:
            throw UsageError(message: "unknown downloads action \(action)")
        }
    }
}
