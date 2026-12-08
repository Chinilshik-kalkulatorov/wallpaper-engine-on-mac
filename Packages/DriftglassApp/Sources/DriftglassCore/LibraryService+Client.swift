import Foundation
import LibraryKit

// Increment 11, round 1 as amended: the Steam client downloads Workshop content, and the library
// follows it (`ClientWorkshop`, the tables `subscriptions` and `downloads` of schema 7). This
// file is the window's door to that, and to what the tab «Мастерская» keeps in the library: the
// filter state, the answered age question, the marks of the tiles.

/// Where the library stands towards one Workshop file, for a tile of the tab «Мастерская».
public struct WorkshopMark: Sendable, Equatable {
    /// The library holds the files.
    public var installed = false
    /// The library has a record of it (with or without files).
    public var known = false
    public var favourite = false
    public var subscription: SubscriptionRecord.State?
    /// Steam answered «Access Denied (15)» for it.
    public var noAccess = false
    /// The job that is not done and not cancelled, when there is one.
    public var job: DownloadJob?
    public var title: String?

    public init() {}
}

/// What «Отписаться» did in the library.
public struct UnsubscribeResult: Sendable, Equatable {
    public var record: SubscriptionRecord
    /// Our copy went at once (the row is not installed, so the client's list never changes).
    public var removedCopy = false
    /// Playlists the wallpaper was taken out of.
    public var playlists: [String] = []
}

extension LibraryService {
    /// The client's Workshop as this run reads it: through the read gate, with this run's look at
    /// the process table (a test names its own).
    func clientWorkshop() -> ClientWorkshop {
        ClientWorkshop(bridge: bridge(), steamIsRunning: environment.steamIsRunning)
    }

    /// One look at the client's own files, brought into `subscriptions` and `downloads`
    /// (`syncClient`). Nothing is imported here: `steamLook` does both in the order LibraryKit's
    /// `ClientWorkshopSession.pass` does (look, sync, import, sync again when something came).
    ///
    /// `onDisplays`: the keys of the wallpapers a display shows right now. `syncClient` deletes
    /// the copy of a `pending-unsubscribe` subscription in the very call that finds Steam has
    /// dropped the id; under a wallpaper that plays that must not happen. Such a subscription is
    /// therefore shown to the sync as `subscribed` for the length of the call: Steam dropping the
    /// id then only marks it `unsubscribed` and leaves the copy, and the id is returned in `held`
    /// (the window clears the display and removes the copy). When Steam has not dropped it, the
    /// row is `pending-unsubscribe` again after the call, as if nothing had happened.
    func clientSync(store: LibraryStore, onDisplays: Set<String> = []) -> (snapshot: ClientWorkshopSnapshot, summary: ClientSyncSummary?, held: [String]) {
        let snapshot = clientWorkshop().snapshot()
        var shielded: [String] = []
        for id in onDisplays.sorted() where (try? store.subscriptionState(workshopID: id)) == .pendingUnsubscribe {
            if (try? store.setSubscriptionState(workshopID: id, .subscribed)) != nil { shielded.append(id) }
        }
        var summary = try? store.syncClient(snapshot)
        var held: [String] = []
        for id in shielded {
            switch try? store.subscriptionState(workshopID: id) {
            case .subscribed?:
                // Steam still lists it (or is not believed yet): the owner's «Отписаться» stands.
                try? store.setSubscriptionState(workshopID: id, .pendingUnsubscribe)
            case .unsubscribed?:
                // Steam dropped it: his own unsubscribing, not Steam's doing.
                held.append(id)
                summary?.unsubscribedInSteam.removeAll { $0 == id }
            case nil:
                // A row that only a wanted list stood for went with its list entry in this very
                // call: his «Отписаться» is put back, so the copy still goes once nothing shows it.
                try? store.setSubscriptionState(workshopID: id, .pendingUnsubscribe)
            default:
                break
            }
        }
        return (snapshot, summary, held)
    }

    static func clientLook(snapshot: ClientWorkshopSnapshot, first: ClientSyncSummary?, second: ClientSyncSummary?, held: [String] = [],
                           store: LibraryStore) -> ClientLook {
        var look = ClientLook(state: ClientWorkshopState(snapshot: snapshot))
        look.jobs = (try? store.downloads(activeOnly: true)) ?? []
        look.counts = try? store.subscriptionCounts()
        look.arrived = (first?.arrived ?? []) + (second?.arrived ?? []).filter { job in !(first?.arrived ?? []).contains { $0.workshopID == job.workshopID } }
        look.unsubscribedInSteam = first?.unsubscribedInSteam ?? []
        look.removedCopies = (first?.removedCopies ?? []) + (second?.removedCopies ?? [])
        look.heldOnDisplay = held
        return look
    }

    // MARK: - What the window keeps in the library

    /// A value of the window in the library's `meta` table; only names beginning `browser.`
    /// (Wallpaper Engine's own names, such as `browser.lastselectedmonitor`).
    public func browserValue(_ name: String) throws -> String? {
        try store().browserValue(name)
    }

    public func setBrowserValue(_ name: String, _ value: String?) throws {
        try store().setBrowserValue(name, value)
    }

    // MARK: - Subscriptions

    /// The states of every subscription the library knows, by Workshop id.
    public func subscriptionStates() throws -> [String: SubscriptionRecord] {
        var states: [String: SubscriptionRecord] = [:]
        for record in try store().subscriptions() { states[record.workshopID] = record }
        return states
    }

    /// «Подписаться»: what is known about the tiles is kept, and the library starts waiting for
    /// each file (`pending-subscribe`). The click on Steam's own button is the owner's; the client
    /// downloads. `applyDisplay` (for a single file): where it is shown when it arrives.
    public func subscribe(ids: [String], tiles: [WorkshopBrowseItem], applyDisplay: String?) throws -> [DownloadJob] {
        let store = try store()
        let known = tiles.filter { ids.contains($0.workshopID) }
        if !known.isEmpty { try store.saveWorkshop(items: known) }
        var jobs: [DownloadJob] = []
        for id in ids {
            jobs.append(try store.requestSubscribe(workshopID: id, applyDisplay: ids.count == 1 ? applyDisplay : nil))
        }
        return jobs
    }

    public func cancelDownload(id: String) throws -> DownloadJob {
        try store().cancelDownload(workshopID: id)
    }

    /// The titles of the presets of the library that build on this wallpaper.
    public func dependents(of id: String) throws -> [String] {
        try store().search(ItemQuery()).filter { $0.dependency == id && $0.key != id }.map { item in
            let title = DisplayText.clean(item.title)
            return title.isEmpty ? item.key : title
        }
    }

    /// «Отписаться», already confirmed: the wallpaper leaves the playlists, the subscription
    /// becomes `pending-unsubscribe` and a waiting job is cancelled. Our copy goes when the client
    /// drops the id (LibraryKit's sync), or at once with `removeCopyNow` (no installed row: the
    /// client's list never changes then).
    public func unsubscribe(id: String, removeCopyNow: Bool) throws -> UnsubscribeResult {
        let store = try store()
        var playlists: [String] = []
        for playlist in try store.playlists() where try store.removeFromPlaylist(name: playlist.name, keys: [id]) > 0 {
            playlists.append(playlist.name)
        }
        var result = UnsubscribeResult(record: try store.requestUnsubscribe(workshopID: id))
        result.playlists = playlists
        if removeCopyNow, let item = try store.item(key: id), item.filesPresent {
            try store.remove(key: id)
            result.removedCopy = true
        }
        return result
    }

    // MARK: - The tab «Мастерская»

    /// The marks of the tiles of one page.
    public func workshopMarks(ids: [String]) throws -> [String: WorkshopMark] {
        let store = try store()
        var marks: [String: WorkshopMark] = [:]
        for id in ids {
            var mark = WorkshopMark()
            if let item = try store.item(key: id) {
                mark.known = true
                mark.installed = item.filesPresent
                mark.favourite = item.isFavourite
                let title = DisplayText.clean(item.title)
                mark.title = title.isEmpty ? nil : title
            }
            if let record = try store.subscription(workshopID: id) {
                mark.subscription = record.state
                mark.noAccess = record.noAccess
            }
            if let job = try store.download(workshopID: id), job.isActive { mark.job = job }
            marks[id] = mark
        }
        return marks
    }

    /// The stored filter state of the tab and whether the age question was answered.
    public func workshopFilterState() throws -> (filter: WorkshopFilter, ageGateConfirmed: Bool) {
        let store = try store()
        return (try store.workshopFilter(), try store.ageGateConfirmed())
    }

    public func saveWorkshopFilter(_ filter: WorkshopFilter) throws {
        try store().setWorkshopFilter(filter)
    }

    /// Only the flag is stored, never the date.
    public func confirmAgeGate() throws {
        try store().setAgeGateConfirmed(true)
    }

    /// The heart of a tile: ours, kept in the library. A file the library has no record of gets
    /// one first (on the wanted list of the tab, as «В список загрузки» did), with what the tile
    /// says about it. The library remembers which records only a heart made
    /// (`browser.heartrecords`): when the heart is taken off again and nothing else holds such a
    /// record (no files, no subscription, no other list, no collection, playlist or settings),
    /// it leaves the list and goes, so that a heart tried and taken back leaves no «не загружено»
    /// tile in «Установлено» and no line in the download plan.
    public func setWorkshopFavourite(ids: [String], tiles: [WorkshopBrowseItem], _ favourite: Bool) throws -> Int {
        let store = try store()
        let known = tiles.filter { ids.contains($0.workshopID) }
        if !known.isEmpty { try store.saveWorkshop(items: known) }
        var made = try heartRecords(store)
        if favourite {
            let missing = try ids.filter { try store.item(key: $0) == nil }
            if !missing.isEmpty {
                let entries = missing.map { id in WantedEntry(workshopID: id, title: known.first { $0.workshopID == id }?.title) }
                _ = try store.saveWantedList(name: WorkshopBar.listName, kind: .custom, source: "the Workshop tab of the application",
                                             declaredTotal: nil, entries: entries, append: true, markFavourites: false)
                made.formUnion(missing)
                try saveHeartRecords(made, store)
            }
            return try setFavourite(keys: ids, favourite)
        }
        let changed = try setFavourite(keys: ids, favourite)
        var dropped = false
        for id in ids where made.contains(id) {
            made.remove(id)
            dropped = true
            guard let item = try store.item(key: id), !item.filesPresent, item.origin == .workshop, !item.isFavourite,
                  try store.subscription(workshopID: id) == nil, try store.download(workshopID: id)?.isActive != true,
                  try store.wantedLists(containing: id).map(\.name) == [WorkshopBar.listName],
                  try !carriesMarks(item, store: store) else { continue }
            let rest = try store.wantedItems(list: WorkshopBar.listName).filter { $0.workshopID != id }
            if rest.isEmpty {
                try store.deleteWantedList(name: WorkshopBar.listName)
            } else {
                _ = try store.saveWantedList(name: WorkshopBar.listName, kind: .custom, source: "the Workshop tab of the application", declaredTotal: nil,
                                             entries: rest.map { WantedEntry(workshopID: $0.workshopID, title: $0.title) }, append: false, markFavourites: false)
            }
            try store.remove(key: id, forget: true)
        }
        if dropped { try saveHeartRecords(made, store) }
        return changed
    }

    /// The name, in the library's `meta` table, of the ids whose record exists only because a
    /// heart of the tab «Мастерская» made it.
    static let heartRecordsKey = "browser.heartrecords"

    private func heartRecords(_ store: LibraryStore) throws -> Set<String> {
        guard let text = try store.browserValue(LibraryService.heartRecordsKey), let data = text.data(using: .utf8),
              let ids = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        return Set(ids)
    }

    private func saveHeartRecords(_ ids: Set<String>, _ store: LibraryStore) throws {
        // Only ids that still have a record without files are worth remembering.
        let kept = try ids.sorted().filter { id in try store.item(key: id).map { !$0.filesPresent } ?? false }.suffix(2000)
        guard !kept.isEmpty else {
            try store.setBrowserValue(LibraryService.heartRecordsKey, nil)
            return
        }
        try store.setBrowserValue(LibraryService.heartRecordsKey, String(decoding: try JSONEncoder().encode(Array(kept)), as: UTF8.self))
    }

    public func saveWorkshop(details: WorkshopItemDetails) throws {
        try store().saveWorkshop(details: details)
    }

    public func noteWorkshopGone(id: String) throws {
        _ = try store().noteWorkshopGone(workshopID: id)
    }
}
