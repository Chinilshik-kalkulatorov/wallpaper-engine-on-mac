import Foundation

// «Обновления» and «Сверить подписки со Steam» (increment 11 contract, round 3, as the amendment
// of 2026-12-02 has them). The Steam client keeps his items up to date by itself; the library
// reads the client (`appworkshop_431960.acf` `WorkshopItemDetails` and the `workshop_log.txt`
// signals of round 1) and, for the present Workshop items the client does not hold, the keyless
// details of the Workshop. Nothing is downloaded by the program.

/// What the window shows on a tile whose copy is behind the Workshop, or whose file left it.
public struct UpdateMark: Codable, Sendable, Equatable, Identifiable {
    public enum State: String, Codable, Sendable {
        /// «Обновление»: a newer version exists (the client has it or will fetch it; or, for an
        /// item the client does not hold, the Workshop says so).
        case update
        /// The client is fetching the newer version right now.
        case updating
        /// Result 9: removed from the Workshop or hidden. The files here stay.
        case gone
    }

    public enum Source: String, Codable, Sendable {
        /// The client's Workshop manifest and log.
        case client
        /// The keyless details of the Workshop (the client does not hold the item).
        case api
    }

    public var key: String
    public var workshopID: String
    public var title: String
    public var state: State
    public var source: Source
    /// The manifest of our copy (`items.installed_manifest`).
    public var installedManifest: String?
    /// The manifest the Workshop has now, as far as it is known.
    public var latestManifest: String?
    /// The client holds the item (its files are in the client's Workshop folder).
    public var clientHolds: Bool
    /// The client has the newer files, and «Обновлять автоматически» is off: the copy here is
    /// replaced only by «Обновить» (`ClientWorkshopSession.applyUpdate`).
    public var held: Bool

    public var id: String { key }

    public static let updateBadge = "Обновление"
    public static let goneText = "удалено из Мастерской, копия сохранена"

    /// The words for the tile and the details.
    public var text: String {
        switch state {
        case .gone: return UpdateMark.goneText
        case .updating: return "Steam скачивает обновление"
        case .update:
            if held { return "Обновление скачано Steam: нажмите «Обновить»" }
            if clientHolds { return "Обновление: Steam скачает его сам" }
            return "Обновление: Steam не хранит эти обои; подпишитесь в Steam, чтобы он скачал новую версию"
        }
    }
}

/// What one «Проверить обновления» found.
public struct UpdateCheckReport: Codable, Sendable, Equatable {
    public var checkedAt: Int64
    /// Present Workshop items of the library.
    public var present: Int
    /// The client's Workshop manifest was read.
    public var clientRead: Bool
    /// Present items the client holds (their updates come from the client).
    public var clientHeld: Int
    /// Present items the keyless details were asked for (the client does not hold them).
    public var askedAPI: Int
    /// Requests made (one per 100 ids).
    public var requests: Int
    /// Items without a known manifest that took the Workshop's as their baseline (their
    /// `time_updated` is not later than their import).
    public var baselinesSet: [String]
    /// Items the Workshop answered with result 9 in this check.
    public var gone: [String]
    /// Why the Workshop could not be asked (Russian), when it could not.
    public var failure: String?
    /// «Обновлять автоматически».
    public var automatic: Bool
    /// Every mark after the check.
    public var marks: [UpdateMark]

    public var updateCount: Int { marks.filter { $0.state != .gone }.count }
}

/// What «Сверить подписки со Steam» found. Nothing is deleted by it.
public struct SubscriptionCheckReport: Codable, Sendable, Equatable {
    public var checkedAt: Int64
    public var steamRootExists: Bool
    /// The client's list of subscriptions (`WorkshopItemDetails`) was read whole.
    public var manifestRead: Bool
    /// The row of app 431960 is installed, so the client keeps the list itself.
    public var rowInstalled: Bool
    /// Ids the client lists.
    public var listed: Int
    /// Subscriptions the library learned now.
    public var added: [String]
    /// Ids that wait for the client's download now (jobs made by this check; `waiting(steam)`).
    public var queued: [String]
    /// Ids that left the client's list and are now marked «отписано в Steam» (the copy stays).
    public var left: [String]
    /// Ids the client's list missed for the first time; they are marked at a later look.
    public var awaitingConfirmation: [String]
    /// Every subscription marked «отписано в Steam» whose copy is still here: «Удалить копию»
    /// on his click (`LibraryStore.remove(key:)`).
    public var unsubscribedWithCopy: [String]
    /// «нет доступа в Steam» (Access Denied (15)); not counted as missing.
    public var noAccess: [String]
    /// Subscriptions without files here that the client should still bring.
    public var missing: [String]
    /// Copies removed because his own confirmed «Отписаться» is now done in Steam.
    public var removedCopies: [String]
    public var counts: SubscriptionCounts
    /// Why the client's list could not be read (Russian); nil when it was read.
    public var problem: String?
    public var notes: [String]
}

extension LibraryStore {
    static let updatesCheckedKey = "updates.checked_at"
    static let updatesAutomaticKey = "updates.automatic"
    /// A day between two checks of their own (the window also checks on «Проверить обновления»).
    public static let updateCheckInterval: Int64 = 86_400

    /// «Обновлять автоматически» (default on): the client's newer files replace the copy here
    /// by themselves. Off: the copy stays until «Обновить».
    public func automaticUpdates() throws -> Bool {
        try locked { try meta(LibraryStore.updatesAutomaticKey) != "0" }
    }

    public func setAutomaticUpdates(_ on: Bool) throws {
        try locked { try setMeta(LibraryStore.updatesAutomaticKey, on ? "1" : "0") }
    }

    /// When the last check that reached the Workshop (or needed not to) ended; nil: never.
    public func lastUpdateCheck() throws -> Int64? {
        try locked { try meta(LibraryStore.updatesCheckedKey).flatMap { Int64($0) } }
    }

    /// True when a day has passed since the last check (or there was none).
    public func updateCheckDue(now: Date? = nil) throws -> Bool {
        guard let last = try lastUpdateCheck() else { return true }
        let moment = Int64((now ?? options.now()).timeIntervalSince1970)
        return moment - last >= LibraryStore.updateCheckInterval || moment < last
    }

    struct PresentWorkshopItem {
        var key: String
        var workshopID: String
        var title: String
        var installedManifest: String?
        var importedAt: Int64?
        var result: Int?
        var hcontentFile: String?
        var timeUpdated: Int64?
        var fetchedAt: Int64?
    }

    func presentWorkshopItems() throws -> [PresentWorkshopItem] {
        try locked {
            try database.query("""
                SELECT i.key, i.workshop_id, i.title, i.installed_manifest, i.imported_at, m.result, m.hcontent_file, m.time_updated, m.fetched_at
                FROM items i LEFT JOIN workshop_metadata m ON m.workshop_id = i.workshop_id
                WHERE i.origin = 'workshop' AND i.files_present = 1 AND i.workshop_id IS NOT NULL ORDER BY i.workshop_id
                """).compactMap { row in
                guard let key = row.string("key"), let id = row.string("workshop_id") else { return nil }
                return PresentWorkshopItem(key: key, workshopID: id, title: row.string("title") ?? "", installedManifest: row.string("installed_manifest").flatMap { $0.isEmpty ? nil : $0 },
                                           importedAt: row.int("imported_at"), result: row.int("result").map { Int($0) },
                                           hcontentFile: row.string("hcontent_file").flatMap { $0.isEmpty || $0 == "0" ? nil : $0 },
                                           timeUpdated: row.int("time_updated"), fetchedAt: row.int("fetched_at"))
            }
        }
    }

    /// The marks of every present Workshop item, from one look at the client (nil: none) and
    /// the stored details of the Workshop. No request is made; the window calls it after every
    /// pass of `ClientWorkshopSession` and after a check.
    ///
    /// - An item the client holds: «Обновление» when the client's files or the version it knows
    ///   (`latest_manifest`, the log's «changed cached item … new manifest …») differ from the
    ///   manifest of the copy here; `updating` while the client fetches it. A copy without a
    ///   known manifest gets no mark (the next pass takes the client's as its baseline).
    /// - Any other: «Обновление» when the Workshop's `hcontent_file`, asked for after the import,
    ///   differs from the copy's manifest, or, for a copy without a known manifest, when the
    ///   Workshop's `time_updated` is later than the import.
    /// - Result 9 (stored): «удалено из Мастерской, копия сохранена».
    public func updateMarks(snapshot: ClientWorkshopSnapshot?) throws -> [UpdateMark] {
        let automatic = try automaticUpdates()
        var marks: [UpdateMark] = []
        for item in try presentWorkshopItems() {
            let client = snapshot.flatMap { $0.manifestRead ? $0.item(item.workshopID) : nil }
            let holds = client?.installed == true
            func mark(_ state: UpdateMark.State, _ source: UpdateMark.Source, latest: String?, held: Bool = false) {
                marks.append(UpdateMark(key: item.key, workshopID: item.workshopID, title: item.title, state: state, source: source,
                                        installedManifest: item.installedManifest, latestManifest: latest, clientHolds: holds, held: held))
            }
            if item.result == 9 {
                mark(.gone, .api, latest: nil)
                continue
            }
            if let client, let snapshot, holds {
                guard let ours = item.installedManifest else { continue }
                let theirs = client.manifest.flatMap { $0.isEmpty ? nil : $0 }
                let latest = snapshot.log.newManifests[item.workshopID] ?? client.latestManifest.flatMap { $0.isEmpty || $0 == "0" ? nil : $0 } ?? theirs
                let behind = (theirs != nil && theirs != ours) || (latest != nil && latest != ours)
                guard behind else { continue }
                if snapshot.isDownloading(item.workshopID) {
                    mark(.updating, .client, latest: latest)
                } else {
                    mark(.update, .client, latest: latest, held: !automatic && theirs != nil && theirs != ours)
                }
                continue
            }
            guard let latest = item.hcontentFile, (item.fetchedAt ?? 0) >= (item.importedAt ?? 0) else { continue }
            if let ours = item.installedManifest {
                if latest != ours { mark(.update, .api, latest: latest) }
            } else if let updated = item.timeUpdated, updated > (item.importedAt ?? Int64.max) {
                // No baseline, and the Workshop's version is newer than the copy's import.
                mark(.update, .api, latest: latest)
            }
        }
        return marks
    }

    /// «Проверить обновления» (and the check of its own once a day, `updateCheckDue`): one look at
    /// the client, then the keyless details of every present Workshop item the client does not
    /// hold (100 ids a request). The details are stored (`workshop_metadata`); an item without a
    /// known manifest whose `time_updated` is not later than its import takes the Workshop's
    /// `hcontent_file` as its baseline; result 9 is stored and the files stay. Nothing is
    /// downloaded. A failure of the Workshop is reported in `failure` (the client's part still
    /// counts) and the moment of the check is not stored, so that the next one is due.
    public func checkUpdates(client: ClientWorkshop?, catalog: WorkshopCatalog?) async throws -> UpdateCheckReport {
        let snapshot = client?.snapshot()
        let items = try presentWorkshopItems()
        let held = Set(items.filter { item in snapshot.flatMap { $0.manifestRead ? $0.item(item.workshopID) : nil }?.installed == true }.map(\.workshopID))
        let ask = items.filter { !held.contains($0.workshopID) }
        var report = UpdateCheckReport(checkedAt: nowSeconds, present: items.count, clientRead: snapshot?.manifestRead ?? false, clientHeld: held.count,
                                       askedAPI: 0, requests: 0, baselinesSet: [], gone: [], failure: nil, automatic: try automaticUpdates(), marks: [])
        if let catalog, !ask.isEmpty {
            report.askedAPI = ask.count
            var byID: [String: PresentWorkshopItem] = [:]
            for item in ask { byID[item.workshopID] = item }
            do {
                var index = 0
                let ids = ask.map(\.workshopID)
                while index < ids.count {
                    let batch = Array(ids[index..<min(ids.count, index + 100)])
                    index += 100
                    let records = try await catalog.fileDetails(ids: batch)
                    report.requests += 1
                    for record in records {
                        guard let item = byID[record.workshopID] else { continue }
                        if record.result == 9 {
                            if item.result != 9 { report.gone.append(record.workshopID) }
                            try noteWorkshopGone(workshopID: record.workshopID, fetchedAt: record.fetchedAt)
                            continue
                        }
                        try saveMetadata([record])
                        if item.installedManifest == nil, let latest = record.hcontentFile, !latest.isEmpty, latest != "0",
                           let updated = record.timeUpdated, let imported = item.importedAt, updated <= imported {
                            try setInstalledManifest(key: item.key, latest)
                            report.baselinesSet.append(item.key)
                        }
                    }
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch let error as WorkshopCatalogError {
                report.failure = error.russianText
            } catch let error as LibraryError {
                throw error
            } catch {
                report.failure = WorkshopCatalogError.unavailableText
            }
        } else if catalog == nil, !ask.isEmpty {
            report.failure = "Мастерская не спрошена: проверены только обои, которые хранит Steam"
        }
        if report.failure == nil {
            try locked { try setMeta(LibraryStore.updatesCheckedKey, String(report.checkedAt)) }
        }
        report.marks = try updateMarks(snapshot: snapshot)
        return report
    }

    /// Builds the report of «Сверить подписки со Steam» from one pass (`ClientWorkshopSession.
    /// checkSubscriptions` makes the pass).
    func subscriptionCheckReport(_ pass: ClientWorkshopSession.Pass) throws -> SubscriptionCheckReport {
        let snapshot = pass.snapshot
        let records = try subscriptions()
        var problem: String?
        if !snapshot.steamRootExists {
            problem = "Папка Steam не найдена: список подписок не прочитан"
        } else if !snapshot.manifestRead {
            problem = "Список подписок Steam (appworkshop_431960.acf) не прочитан: Steam ещё не записал его целиком или запись Wallpaper Engine не установлена"
        } else if !snapshot.row.installed {
            problem = "Запись Wallpaper Engine в Steam не установлена: Steam не хранит подписки сам, ушедшие подписки не отмечаются"
        }
        let listed = Set(snapshot.manifestRead ? snapshot.listedIDs : [])
        return SubscriptionCheckReport(
            checkedAt: snapshot.takenAt, steamRootExists: snapshot.steamRootExists, manifestRead: snapshot.manifestRead, rowInstalled: snapshot.row.installed,
            listed: listed.count, added: pass.sync.added, queued: pass.sync.jobsCreated.filter { listed.contains($0) || pass.sync.added.contains($0) },
            left: pass.sync.unsubscribedInSteam, awaitingConfirmation: pass.sync.awaitingConfirmation,
            unsubscribedWithCopy: records.filter { $0.state == .unsubscribed && $0.filesPresent }.map(\.workshopID),
            noAccess: records.filter(\.noAccess).map(\.workshopID), missing: records.filter(\.isMissing).map(\.workshopID),
            removedCopies: pass.sync.removedCopies, counts: try subscriptionCounts(), problem: problem, notes: snapshot.notes)
    }
}

extension ClientWorkshopSession {
    /// «Сверить подписки со Steam» (his click): one pass over the client's list (new ids become
    /// subscriptions and wait for the client's download, ids that left are marked «отписано в
    /// Steam» with the copy kept, his own confirmed «Отписаться» is finished) and a report.
    /// Nothing is deleted without his click: «Удалить копию» is `LibraryStore.remove(key:)`.
    public mutating func checkSubscriptions() throws -> SubscriptionCheckReport {
        let pass = try pass()
        return try store.subscriptionCheckReport(pass)
    }
}
