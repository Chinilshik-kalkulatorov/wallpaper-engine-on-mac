import Foundation
import LibraryKit

// Increment 11, round 3: related wallpapers in the tab «Мастерская» (docs/02-architecture.md,
// "Round 3", «Related»). «Просмотр (N) пресетов» asks Steam's browse page with
// `childpublishedfileid` (N is its `total_count`); «Просмотреть всё от {author} (N)» reads the
// author's public page (newest first; the two other orders are sorted by LibraryKit over at most
// 300 files); a collection opens as a grid with «Загрузить все». Each shows under a banner with a
// close cross that brings the query of the filter panel back. A local block list hides the files
// of authors he blocked behind the stub tile «Заблокированных обоев: N».

extension AppModel {
    func executeRelated(_ action: Action) async {
        switch action {
        case .workshopShowPresets(let id, let title):
            await showRelated(.presets(workshopID: id, title: title))
        case .workshopShowAuthor(let steamID, let name):
            await showRelated(.author(steamID: steamID, name: name, sort: .newest))
        case .workshopAuthorSort(let raw):
            guard case .author(let steamID, let name, _)? = workshop.related, let sort = AuthorFilesSort(rawValue: raw) else { return }
            await showRelated(.author(steamID: steamID, name: name, sort: sort))
        case .workshopShowCollection(let id, let title):
            await showRelated(.collection(id: id, title: title))
        case .workshopCloseRelated:
            guard workshop.related != nil else { return }
            workshop.related = nil
            workshop.collection = nil
            workshop.relatedPaging = nil
            workshop.page = 1
            workshop.showBlocked = false
            changed()
            await loadWorkshopPage(refresh: false)
        case .workshopDownloadAll:
            await downloadAll()
        case .workshopShowBlocked(let on):
            guard workshop.showBlocked != on else { return }
            workshop.showBlocked = on
            changed()
        case .blockAuthor(let steamID, let name):
            await block(steamID: steamID, name: name)
        case .unblockAuthor(let steamID):
            await unblock(steamID: steamID)
        case .loadBlockedAuthors:
            await readBlockedAuthors()
        default:
            break
        }
    }

    /// Shows a related view in the tab «Мастерская» from its first page.
    func showRelated(_ related: WorkshopRelated) async {
        if !workshop.opened {
            workshop.opened = true
            if case .success(let stored) = await library.run({ try $0.workshopFilterState() }) {
                workshop.filter = stored.filter
                workshop.ageGateConfirmed = stored.ageGateConfirmed
            }
            await readBlockedAuthors()
        }
        workshop.related = related
        workshop.relatedNotes = []
        workshop.collection = nil
        workshop.relatedPaging = nil
        workshop.result = nil
        workshop.page = 1
        workshop.showBlocked = false
        workshop.selection = []
        workshop.details = nil
        workshop.detailsID = nil
        workshop.showsSteamPages = false
        changed()
        onShowWorkshop?()
        await loadWorkshopPage(refresh: false)
    }

    /// The browse query of a related view that is one (a row's «Больше», presets); nil for the
    /// filter panel's own query and for the views that are not browse pages.
    func relatedBrowseQuery() -> WorkshopQuery? {
        switch workshop.related {
        case .query(let query, _)?:
            var paged = query
            paged.page = workshop.page
            return paged
        case .presets(let id, _)?:
            return try? WorkshopQuery.presets(of: id, filter: workshop.filter, ageGateConfirmed: workshop.ageGateConfirmed, page: workshop.page)
        default:
            return nil
        }
    }

    /// An author's files or a collection: what LibraryKit read, as tiles with the paging.
    func loadRelatedPage(refresh: Bool) async {
        guard let related = workshop.related else { return }
        workshopBrowseGeneration += 1
        let generation = workshopBrowseGeneration
        workshop.loading = true
        changed()
        let catalog = library.catalog
        let age = workshop.ageGateConfirmed
        let page = workshop.page
        var items: [WorkshopBrowseItem] = []
        var paging: RelatedPaging?
        var collection: WorkshopCollection?
        var failure: WorkshopFailure?
        var notes: [String] = []
        do {
            switch related {
            case .author(let steamID, _, let sort):
                let files = try await catalog.authorFiles(steamID: steamID, sort: sort, page: page, ageGateConfirmed: age, refresh: refresh)
                // 1.1.1 touch-up (review fix): nothing for a portrait (phone) display here either.
                items = files.items.filter { !$0.tags.contains(where: WorkshopFilterDefaults.isPortrait) }
                paging = RelatedPaging(page: files.page, totalPages: max(1, files.totalPages), totalCount: files.totalCount)
                if files.hiddenByAge > 0 { notes.append(Text.relatedHiddenByAge(files.hiddenByAge)) }
                if files.sortLimited { notes.append(Text.relatedSortLimited(WorkshopAuthorFiles.sortLimit)) }
                workshop.authorCounts[steamID] = files.totalCount
            case .collection(let id, _):
                var read = try await catalog.collection(id: id, ageGateConfirmed: age, refresh: refresh)
                // 1.1.1 touch-up (review fix): no phone wallpapers, also not in «Загрузить все».
                read.items.removeAll { $0.tags.contains(where: WorkshopFilterDefaults.isPortrait) }
                collection = read
                items = read.items
                paging = RelatedPaging(page: 1, totalPages: 1, totalCount: read.childCount)
                if read.hiddenByAge > 0 { notes.append(Text.relatedHiddenByAge(read.hiddenByAge)) }
                if !read.unavailable.isEmpty { notes.append(Text.collectionUnavailable(read.unavailable.count)) }
                if !read.nestedCollections.isEmpty { notes.append(Text.collectionNested(read.nestedCollections.count)) }
                if read.notRead > 0 { notes.append(Text.collectionNotRead(read.notRead)) }
            default:
                return
            }
        } catch {
            failure = WorkshopFailure(error)
        }
        guard generation == workshopBrowseGeneration, workshop.related == related else { return }
        workshop.loading = false
        workshop.result = nil
        if let failure {
            workshop.relatedPaging = nil
            workshop.tiles = []
            workshop.blockedTiles = []
            workshop.selection = []
            workshop.details = nil
            workshop.detailsID = nil
            workshop.failure = failure
            workshop.relatedNotes = []
            changed()
            return
        }
        workshop.failure = nil
        workshop.relatedPaging = paging
        workshop.collection = collection
        workshop.relatedNotes = notes
        if let collection, case .collection(let id, let title) = related, title.isEmpty, let named = collection.title, !named.isEmpty {
            workshop.related = .collection(id: id, title: named)
        }
        setWorkshopTiles(items)
        workshop.selection = workshop.selection.filter { workshop.tile($0) != nil }
        changed()
        await refreshWorkshopMarks()
    }

    /// «Загрузить все»: every file of the collection is asked for (the client downloads after his
    /// subscription), and the collection's page opens in his Steam client, where Steam's own
    /// «Подписаться на все» is his click.
    private func downloadAll() async {
        guard case .collection(let id, let title)? = workshop.related, let collection = workshop.collection else {
            fail(Text.collectionNotLoaded)
            return
        }
        // The files of blocked authors stay out, as the grid hides them, unless he chose to see
        // them («Заблокированных обоев: N» pressed).
        let blockedIDs = workshop.showBlocked ? Set<String>()
            : Set(collection.items.filter { $0.creator.map(workshop.blocked.contains) == true }.map(\.workshopID))
        let ids = collection.itemIDs.filter { !blockedIDs.contains($0) }
        let skipped = collection.itemIDs.count - ids.count
        guard !ids.isEmpty else {
            fail(Text.collectionEmpty)
            return
        }
        let display = targetDisplay.map { String($0) } ?? AppModel.allMonitorsKey
        let tiles = collection.items.filter { !blockedIDs.contains($0.workshopID) }
        busyCount += 1
        changed()
        // What the tiles know is kept (a title, a kind and a size at once), and the library waits
        // for every file (`requestSubscribe` for each, as LibraryKit's `requestSubscribeAll`).
        let result = await library.run { try $0.subscribe(ids: ids, tiles: tiles, applyDisplay: ids.count == 1 ? display : nil) }
        busyCount -= 1
        switch result {
        case .failure(let failure):
            fail(Text.subscribeFailed(Text.failure(failure)))
        case .success(let jobs):
            let opened = openSteamItemPage(id)
            await reloadLibrary(report: false)
            await refreshJobs()
            let here = jobs.filter { $0.state == .done }.count
            let text = Text.downloadAllAsked(title: DisplayText.clean(title, limit: 120), count: jobs.count, here: here, opened: opened, skippedBlocked: skipped)
            if opened { say(text) } else { fail(text) }
        }
    }

    // MARK: - The block list

    /// Reads the block list into the tab's state and into the window «Заблокированные авторы».
    func readBlockedAuthors() async {
        guard case .success(let list) = await library.run({ try $0.store().blockedAuthors() }) else { return }
        let ids = Set(list.map(\.steamID))
        if list != blockedAuthors || ids != workshop.blocked {
            blockedAuthors = list
            workshop.blocked = ids
            changed()
        }
    }

    private func block(steamID: String, name: String) async {
        let shown = DisplayText.clean(name, limit: 80)
        let result = await library.run { try $0.store().blockAuthor(steamID: steamID, name: shown.isEmpty ? steamID : shown) }
        switch result {
        case .failure(let failure):
            fail(Text.blockFailed(Text.failure(failure)))
        case .success(let blocked):
            await readBlockedAuthors()
            // What shows now is sorted again: his files go behind the stub.
            await regroupBlocked(unblocked: false)
            say(Text.authorBlocked(blocked.name))
        }
    }

    private func unblock(steamID: String) async {
        let name = blockedAuthors.first { $0.steamID == steamID }?.name ?? steamID
        let result = await library.run { try $0.store().unblockAuthor(steamID: steamID) }
        switch result {
        case .failure(let failure):
            fail(Text.blockFailed(Text.failure(failure)))
        case .success(let removed):
            await readBlockedAuthors()
            await regroupBlocked(unblocked: removed)
            if removed { say(Text.authorUnblocked(name)) } else { fail(Text.authorWasNotBlocked(name)) }
        }
    }

    /// After a change of the block list: the tiles of the page and of «Рекомендации» are parted again.
    /// A row of «Рекомендации» keeps only what it shows, so a block takes the files out of it, and
    /// an unblock asks the catalogue for the row again (from its ten-minute memory; a row read
    /// longer ago is asked again, as «Обновить» would) — only the rows that hid files.
    func regroupBlocked(unblocked: Bool) async {
        setWorkshopTiles(workshop.tiles.map(\.item) + workshop.blockedTiles.map(\.item))
        if workshop.blockedTiles.isEmpty { workshop.showBlocked = false }
        workshop.selection = workshop.selection.filter { workshop.tile($0) != nil }
        for (rowID, content) in explore.contents {
            let parts = AuthorBlock.partition(content.items, blocked: workshop.blocked)
            guard !parts.hidden.isEmpty else { continue }
            var kept = content
            kept.items = parts.shown
            kept.hiddenByBlock += parts.hidden.count
            explore.contents[rowID] = kept
        }
        changed()
        guard unblocked else { return }
        let catalog = library.catalog
        let wanted = explore.contents.filter { $0.value.hiddenByBlock > 0 }.map(\.key)
        for rowID in wanted {
            guard let row = explore.rows.first(where: { $0.id == rowID }) else { continue }
            let blocked = workshop.blocked
            guard let again = try? await catalog.exploreRow(row, blocked: blocked, refresh: false) else { continue }
            // The row may have been reloaded or removed meanwhile, or the list changed again.
            guard explore.contents[rowID] != nil, blocked == workshop.blocked else { continue }
            explore.contents[rowID] = again
            changed()
        }
        await refreshExploreMarks()
    }

    /// «Просмотреть всё от {author} (N)»: N from the author's public page (one request, the
    /// newest-first page the button opens, then held in the catalogue's memory), read once an
    /// author per run when the details of one of his files are shown.
    func learnAuthorCount(_ creator: String?) async {
        guard let creator, WorkshopID.isSteamID(creator), workshop.authorCounts[creator] == nil, authorCountsAsked.insert(creator).inserted else { return }
        let catalog = library.catalog
        do {
            // 1.1.0: after the details and their picture, behind what he looks at.
            let page = try await catalog.author(steamID: creator, page: 1, policy: .normal, priority: .prefetch)
            if workshop.authorCounts[creator] == nil {
                workshop.authorCounts[creator] = page.totalCount
                changed()
            }
        } catch {
            // Asked again at the next selection of one of his files.
            authorCountsAsked.remove(creator)
        }
    }

    // MARK: - What the details offer

    /// The related buttons for any tile (a context menu on a tile that is not selected).
    public func workshopDetailsView(for tile: WorkshopTile) -> WorkshopDetailsView {
        var view = WorkshopDetailsView(tile: tile, state: nil)
        addRelated(to: &view, tile: tile, details: nil)
        return view
    }

    /// Fills the related buttons of the details: presets, the author's files, the block.
    func addRelated(to view: inout WorkshopDetailsView, tile: WorkshopTile, details: WorkshopItemDetails?) {
        let isPreset = details?.isPreset ?? tile.item.isPreset
        let base = isPreset ? details?.presetBaseID : tile.id
        if let base, !tile.item.isCollection {
            let count = base == tile.id ? (workshop.presetCounts[base] ?? details?.presetCount.map(Int.init)) : workshop.presetCounts[base]
            view.presetsButton = RelatedTexts.presetsMenuTitle(count: count)
            view.presetsOf = base
        }
        let creator = details?.creator ?? tile.item.creator
        let name = (details?.authorName ?? tile.item.authorName).map { DisplayText.clean($0, limit: 80) }.flatMap { $0.isEmpty ? nil : $0 }
        if let creator, WorkshopID.isSteamID(creator) {
            let shownName = name ?? creator
            view.authorID = creator
            view.authorName = shownName
            view.authorButton = RelatedTexts.authorMenuTitle(author: shownName, count: workshop.authorCounts[creator])
            view.authorBlocked = workshop.blocked.contains(creator)
            view.blockButton = view.authorBlocked ? RelatedTexts.unblockMenuTitle(author: shownName) : RelatedTexts.blockMenuTitle(author: shownName)
        }
    }

}

extension WorkshopID {
    /// A public Steam id of an account: 17 digits beginning 7656.
    static func isSteamID(_ text: String) -> Bool {
        text.count == 17 && text.hasPrefix("7656") && text.allSatisfy(\.isASCIIDigit)
    }
}

extension Character {
    var isASCIIDigit: Bool { ("0"..."9").contains(self) }
}
