import Foundation
import LibraryKit

// Increment 11, round 3: the tab «Рекомендации» (Wallpaper Engine's Discover; docs/02-architecture.md,
// "Round 3", «Рекомендации»). Rows made from public browse queries only, each one request, 20 of
// its 30 files, always Wallpaper plus Everyone (LibraryKit's `ExploreRows` and
// `WorkshopCatalog.exploreRow`). Like, dislike, follow and his own rows («+»: a keyword, an author
// or a collection) are kept in the library (`browser.explore`). «Больше» opens a row as a query of
// the tab «Мастерская». Only the rows he looks at are asked: the first ones when the tab opens,
// the others when they come into view.

extension AppModel {
    /// How many rows are asked for when the tab opens (the window asks for the others as they
    /// come into view).
    nonisolated public static let exploreInitialRows = 3

    func executeExplore(_ action: Action) async {
        switch action {
        case .exploreOpen:
            guard !explore.opened else { return }
            explore.opened = true
            await readBlockedAuthors()
            await readExploreRows()
            // 1.1.0: the rows are asked together (the page lane of the transport still keeps them
            // a second apart; a row held on disk shows at once).
            await loadExploreRows(explore.rows.prefix(AppModel.exploreInitialRows).map(\.id), refresh: false)
        case .exploreReload:
            explore.opened = true
            await readBlockedAuthors()
            await readExploreRows()
            let asked = explore.rows.filter { explore.contents[$0.id] != nil || explore.failures[$0.id] != nil }.map(\.id)
            explore.contents = [:]
            explore.failures = [:]
            changed()
            await loadExploreRows(asked.isEmpty ? explore.rows.prefix(AppModel.exploreInitialRows).map(\.id) : asked, refresh: true)
        case .exploreLoadRow(let id):
            guard explore.contents[id] == nil, !explore.loading.contains(id) else { return }
            await loadExploreRow(id, refresh: false)
        case .exploreFollow(let id, let on):
            await changeExploreState(Text.exploreFollowed(on)) { try $0.store().followExploreRow(id, on) }
        case .exploreRate(let id, let word):
            guard let rating = ExploreState.Rating(rawValue: word) else { return }
            await changeExploreState(Text.exploreRated(rating)) { try $0.store().rateExploreRow(id, rating) }
        case .exploreFollowedOnly(let on):
            guard explore.followedOnly != on else { return }
            explore.followedOnly = on
            changed()
            await readExploreRows()
            for row in explore.rows.prefix(AppModel.exploreInitialRows) where explore.contents[row.id] == nil { await loadExploreRow(row.id, refresh: false) }
        case .exploreAddRow(let categoryName, let value, let sortName):
            await addExploreRow(categoryName: categoryName, value: value, sortName: sortName)
        case .exploreRemoveRow(let id):
            let title = explore.rows.first { $0.id == id }?.title ?? id
            let result = await library.run { try $0.store().removeExploreCustomRow(id) }
            switch result {
            case .failure(let failure): fail(Text.exploreNotSaved(Text.failure(failure)))
            case .success:
                explore.contents[id] = nil
                explore.failures[id] = nil
                if explore.selectionRow == id { clearExploreSelection() }
                await readExploreRows()
                say(Text.exploreRowRemoved(title))
            }
        case .exploreMore(let id):
            await exploreMore(id)
        case .exploreSelect(let rowID, let id):
            await exploreSelect(rowID: rowID, id: id)
        default:
            break
        }
    }

    /// Reads the rows of the library in the order shown (no network).
    func readExploreRows() async {
        let followed = explore.followedOnly
        let now = today()
        switch await library.run({ try $0.store().exploreRows(now: now, followedOnly: followed) }) {
        case .success(let rows):
            explore.rows = rows
            explore.failure = nil
        case .failure(let failure):
            explore.failure = Text.exploreNotRead(Text.failure(failure))
        }
        changed()
    }

    /// Several rows at once, each its own request.
    func loadExploreRows(_ ids: [String], refresh: Bool) async {
        await withTaskGroup(of: Void.self) { group in
            for id in ids {
                group.addTask { await self.loadExploreRow(id, refresh: refresh) }
            }
        }
    }

    /// One request for the row (held ten minutes by the catalogue): 20 of its files, the files
    /// of blocked authors left out.
    func loadExploreRow(_ id: String, refresh: Bool) async {
        guard let row = explore.rows.first(where: { $0.id == id }) else { return }
        explore.loading.insert(id)
        explore.failures[id] = nil
        changed()
        let catalog = library.catalog
        let blocked = workshop.blocked
        do {
            let content = try await catalog.exploreRow(row, blocked: blocked, refresh: refresh)
            explore.loading.remove(id)
            explore.contents[id] = content
            changed()
            // His own author's or collection's row learns its name from Steam.
            if row.isCustom, let name = content.learnedTitle, !name.isEmpty, name != row.title {
                _ = await library.run { try $0.store().setExploreCustomTitle(id, name) }
                await readExploreRows()
            }
            await refreshExploreMarks()
        } catch {
            explore.loading.remove(id)
            explore.failures[id] = WorkshopFailure(error).text
            changed()
        }
    }

    /// Where the library stands towards the files of the rows.
    func refreshExploreMarks() async {
        let ids = Array(Set(explore.items.map(\.workshopID)))
        guard !ids.isEmpty else { return }
        guard case .success(let marks) = await library.run({ try $0.workshopMarks(ids: ids) }) else { return }
        if marks != explore.marks.filter({ ids.contains($0.key) }) {
            explore.marks = marks
            changed()
        }
    }

    private func changeExploreState(_ done: String, _ work: @escaping @Sendable (LibraryService) throws -> ExploreState) async {
        switch await library.run(work) {
        case .failure(let failure):
            fail(Text.exploreNotSaved(Text.failure(failure)))
        case .success:
            await readExploreRows()
            say(done)
        }
    }

    private func addExploreRow(categoryName: String, value: String, sortName: String?) async {
        guard let category = ExploreCustomRow.Category(rawValue: categoryName) else {
            fail(Text.exploreNotSaved(categoryName))
            return
        }
        let sort = sortName.flatMap(WorkshopSort.init(rawValue:))
        let result = await library.run { try $0.store().addExploreCustomRow(category: category, value: value, sort: sort) }
        switch result {
        case .failure(let failure):
            fail(Text.exploreRowRefused(Text.exploreRefusal(failure)))
        case .success(let made):
            await readExploreRows()
            say(Text.exploreRowAdded(made.title ?? made.value))
            await loadExploreRow(made.id, refresh: false)
        }
    }

    /// «Больше»: a row of a browse query opens as that query in «Мастерская»; an author's row as
    /// his files, a collection's row as the collection.
    private func exploreMore(_ id: String) async {
        guard let row = explore.rows.first(where: { $0.id == id }) else { return }
        if let query = row.moreQuery {
            await showRelated(.query(query, title: row.title))
        } else if let author = row.authorID {
            await showRelated(.author(steamID: author, name: row.title, sort: .newest))
        } else if let collection = row.collectionID {
            await showRelated(.collection(id: collection, title: row.title))
        }
    }

    private func exploreSelect(rowID: String, id: String) async {
        guard let tile = explore.tile(id) else { return }
        // A collection of the row «Коллекции» opens as a grid.
        if tile.item.isCollection {
            await showRelated(.collection(id: id, title: tile.item.title))
            return
        }
        explore.selectionRow = rowID
        explore.selectionID = id
        exploreDetailsGeneration += 1
        let generation = exploreDetailsGeneration
        explore.details = .loading
        changed()
        let catalog = library.catalog
        var state: WorkshopDetailsState
        do {
            state = .loaded(try await catalog.details(id: id, tile: tile.item))
        } catch let error as WorkshopCatalogError {
            if case .gone = error { _ = await library.run { try $0.noteWorkshopGone(id: id) } }
            state = .failed(WorkshopFailure(error).text)
        } catch {
            state = .failed(WorkshopFailure(error).text)
        }
        guard generation == exploreDetailsGeneration, explore.selectionID == id else { return }
        explore.details = state
        changed()
        await learnAuthorCount(state.details?.creator ?? tile.item.creator)
    }

    func clearExploreSelection() {
        exploreDetailsGeneration += 1
        explore.selectionRow = nil
        explore.selectionID = nil
        explore.details = nil
    }

    /// The details of the selected tile of «Рекомендации»; nil with none.
    public var exploreDetailsView: WorkshopDetailsView? {
        guard let id = explore.selectionID, let tile = explore.tile(id) else { return nil }
        var view = WorkshopDetailsView(tile: tile, state: explore.details)
        addRelated(to: &view, tile: tile, details: explore.details?.details)
        return view
    }

    /// The rows as the window draws them, and whether the tab has any to show.
    public var exploreRowViews: [ExploreRowView] { explore.rowViews }
}
