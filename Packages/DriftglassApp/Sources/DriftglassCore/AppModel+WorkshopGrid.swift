import Foundation
import LibraryKit

// Increment 11, round 1, stage B with the amendment of 2026-12-02: the tab «Мастерская» as a
// native grid. The tiles come from Steam's public pages through the catalogue (signed out, one
// request per page he looks at and one per file he selects). «Подписаться» makes the library wait
// for the file and opens its page in his Steam client, where the click on Steam's own button is
// his; the client downloads, the library imports, and a file that is still selected when it
// arrives is shown.

extension AppModel {
    func executeWorkshopGrid(_ action: Action) async {
        switch action {
        case .workshopOpen:
            await workshopOpen()
        case .workshopSearch(let text):
            await workshopSearch(text)
        case .workshopExactPhrase(let on):
            guard workshop.exactPhrase != on else { return }
            workshop.exactPhrase = on
            workshop.page = 1
            changed()
            if workshop.offersExactPhrase { await loadWorkshopPage(refresh: false) }
        case .workshopSort(let name):
            await workshopSort(name)
        case .workshopFilterBox(let groupName, let tag, let on):
            guard let group = WorkshopFilter.Group(rawValue: groupName) else { return }
            // The first box of 12+ or 18+ asks for a birth date first; the window shows the question.
            if on, group == .rating, WorkshopFilter.gatedRatings.contains(tag), !workshop.ageGateConfirmed {
                workshop.ageQuestion = AgeQuestion(tag: tag)
                changed()
                return
            }
            workshop.filter.set(tag, in: group, on: on)
            await workshopFilterChanged()
        case .workshopFilterAll(let groupName, let tags, let on):
            guard let group = WorkshopFilter.Group(rawValue: groupName), group == .genre || group == .resolution else { return }
            // «Все» and «Ничего» switch every box, but in the tab «Мастерская» «Неопределенный жанр»
            // always stays off with them, as in Wallpaper Engine (its own box still switches it).
            for tag in tags { workshop.filter.set(tag, in: group, on: on && !(group == .genre && tag == WorkshopFilterPanel.unspecifiedGenre)) }
            await workshopFilterChanged()
        case .workshopResetFilters:
            workshop.filter.resetBoxes()
            await workshopFilterChanged()
        case .workshopAgeAnswer(let year, let month, let day):
            await workshopAgeAnswer(year: year, month: month, day: day)
        case .workshopAgeCancel:
            workshop.ageQuestion = nil
            changed()
        case .workshopPage(let page):
            // A search that still waits for its 650 ms starts at page 1: the pager on screen
            // belongs to the text of before, and its button must not ask page N of the new text.
            guard !workshopSearchWaiting, !workshopFilterWaiting else { return }
            let last = max(1, min(workshop.result?.totalPages ?? WorkshopQuery.maximumPage, WorkshopQuery.maximumPage))
            let wanted = min(max(page, 1), last)
            guard wanted != workshop.page || workshop.result == nil else { return }
            workshop.page = wanted
            await loadWorkshopPage(refresh: false)
        case .workshopReload:
            await loadWorkshopPage(refresh: true)
        case .workshopSelect(let ids):
            await workshopSelect(ids)
        case .workshopSubscribe(let ids):
            await workshopSubscribe(ids)
        case .workshopSubscribePreset(let preset, let base):
            await workshopSubscribe([preset, base], presetWithBase: true)
        case .workshopCancelDownload(let id):
            await workshopCancelDownload(id)
        case .workshopUnsubscribe(let id):
            await workshopUnsubscribe(id)
        case .workshopFavourite(let ids, let on):
            await workshopFavourite(ids, on)
        case .workshopCopyLink(let id):
            let link = WorkshopSite.publicItemAddress(id)
            copy(link, success: Text.workshopLinkCopied(link))
        case .workshopOpenInSteam(let id):
            if openSteamItemPage(id) { say(Text.steamItemPageOpened) } else { fail(Text.steamPageNotOpened) }
        case .workshopShowSteamPages(let on):
            workshop.showsSteamPages = on
            changed()
        case .workshopToggleFilterPanel:
            // 1.1.0: remembered in `window.panels`.
            setPanel(.workshopLeft, shown: !workshop.filterPanelShown)
        default:
            break
        }
    }

    // MARK: - Pages

    private func workshopOpen() async {
        guard !workshop.opened else { return }
        workshop.opened = true
        if case .success(let stored) = await library.run({ try $0.workshopFilterState() }) {
            workshop.filter = stored.filter
            workshop.ageGateConfirmed = stored.ageGateConfirmed
        }
        // Round 3: the files of blocked authors go behind the stub tile.
        await readBlockedAuthors()
        await loadWorkshopPage(refresh: false)
    }

    /// Asks the catalogue for the page the state names. An answer that was overtaken by a newer
    /// question is dropped.
    ///
    /// 1.1.0 (the fast Workshop): a page the catalogue holds (in memory or on disk, younger than a
    /// day) shows at once, without a spinner, and is asked of Steam again only when it is older
    /// than its ten fresh minutes. Without one, 30 placeholder tiles stand in until Steam answers.
    /// A newer question cancels the request of the older one, so a request that has not started
    /// is never sent.
    func loadWorkshopPage(refresh: Bool) async {
        // Round 3: a related view (a row's «Больше», presets, an author's files, a collection)
        // takes the place of the filter panel's query until its banner is closed.
        switch workshop.related {
        case .author?, .collection?:
            await loadRelatedPage(refresh: refresh)
            return
        default:
            break
        }
        workshopBrowseGeneration += 1
        let generation = workshopBrowseGeneration
        let query = relatedBrowseQuery() ?? workshop.query
        // A new page view: what was asked ahead for the one before is no longer wanted.
        workshopLoadTask?.cancel()
        workshopLoadTask = nil
        endWorkshopPrefetch()
        workshopHoverCount = 0
        let catalog = library.catalog
        var shownHeld = false
        if !refresh, let held = await catalog.cachedBrowse(query) {
            guard generation == workshopBrowseGeneration else { return }
            showWorkshopPage(held, query: query)
            shownHeld = true
            if !(held.staleness?.isStale ?? false) {
                // Fresh: Steam is not asked.
                workshop.loading = false
                workshop.revalidating = false
                workshop.placeholders = false
                changed()
                await refreshWorkshopMarks()
                return
            }
            workshop.revalidating = true
            changed()
            await refreshWorkshopMarks()
            guard generation == workshopBrowseGeneration else { return }
        }
        workshop.loading = !shownHeld
        // Nothing of this query is held: placeholders instead of the tiles of another page.
        workshop.placeholders = !shownHeld && workshop.result?.query.normalized != query.normalized
        changed()
        let policy: WorkshopCachePolicy = refresh ? .refresh : .normal
        let priority: WorkshopRequest.Priority = shownHeld ? .revalidate : .interactive
        let request = Task { try await catalog.browse(query, policy: policy, priority: priority) }
        workshopLoadTask = request
        var page: WorkshopBrowsePage?
        var failure: WorkshopFailure?
        do {
            page = try await request.value
        } catch is CancellationError {
            return
        } catch {
            failure = WorkshopFailure(error)
        }
        guard generation == workshopBrowseGeneration else { return }
        workshopLoadTask = nil
        workshop.loading = false
        workshop.revalidating = false
        workshop.placeholders = false
        if let page {
            showWorkshopPage(page, query: query)
            changed()
            await refreshWorkshopMarks()
        } else if shownHeld {
            // The held page stays; Steam could not be asked again just now.
            changed()
        } else {
            workshop.result = nil
            workshop.relatedPaging = nil
            workshop.tiles = []
            workshop.blockedTiles = []
            workshop.selection = []
            workshop.details = nil
            workshop.detailsID = nil
            workshop.failure = failure
            changed()
        }
    }

    /// Puts a page in place. Tiles keep their marks; the selection stays where its tiles stay.
    private func showWorkshopPage(_ page: WorkshopBrowsePage, query: WorkshopQuery) {
        workshop.result = page
        workshop.relatedPaging = nil
        // Round 3: N of «Просмотр (N) пресетов» is the `total_count` of the presets query.
        if case .presets(let base, _)? = workshop.related { workshop.presetCounts[base] = page.totalCount }
        workshop.page = max(1, page.currentPage)
        workshop.failure = nil
        // Collections show only where they were asked for (the row «Коллекции» of «Рекомендации»).
        setWorkshopTiles(page.items.filter { !$0.isCollection || query.section == .collections })
        let kept = workshop.selection.filter { id in workshop.tile(id) != nil }
        if kept != workshop.selection {
            workshop.selection = kept
            if kept.count != 1 {
                workshop.details = nil
                workshop.detailsID = nil
            }
        }
    }

    /// Where the library stands towards the tiles that show: read again after every reading of
    /// the library and every look at the Steam client.
    func refreshWorkshopMarks() async {
        // Round 3: the tiles of «Рекомендации» too.
        await refreshExploreMarks()
        let ids = workshop.tiles.map(\.id) + workshop.blockedTiles.map(\.id)
        guard !ids.isEmpty else { return }
        guard case .success(let marks) = await library.run({ try $0.workshopMarks(ids: ids) }) else { return }
        var differs = false
        for index in workshop.tiles.indices {
            guard let mark = marks[workshop.tiles[index].id], workshop.tiles[index].mark != mark else { continue }
            workshop.tiles[index].mark = mark
            differs = true
        }
        for index in workshop.blockedTiles.indices {
            guard let mark = marks[workshop.blockedTiles[index].id], workshop.blockedTiles[index].mark != mark else { continue }
            workshop.blockedTiles[index].mark = mark
            differs = true
        }
        if differs {
            applyWorkshopProgress()
            changed()
        }
    }

    // MARK: - Search, sort, filters

    private func workshopSearch(_ typed: String) async {
        let text = String(typed.replacingOccurrences(of: "\n", with: " ").prefix(WorkshopQuery.maximumSearchCharacters))
        guard text != workshop.searchText else { return }
        let wasEmpty = workshop.searchText.trimmingCharacters(in: .whitespaces).isEmpty
        let isEmpty = text.trimmingCharacters(in: .whitespaces).isEmpty
        workshop.searchText = text
        // Typing switches the order to «Лидеры рейтинга»; an emptied box brings the order back.
        if wasEmpty, !isEmpty {
            workshop.sortBeforeSearch = workshop.filter.sortName
            workshop.filter.sortName = WorkshopSort.topRated.rawValue
        } else if !wasEmpty, isEmpty, let before = workshop.sortBeforeSearch {
            workshop.filter.sortName = before
            workshop.sortBeforeSearch = nil
        }
        workshop.page = 1
        changed()
        workshopSearchGeneration += 1
        let generation = workshopSearchGeneration
        // The query goes 650 ms after the last key.
        workshopSearchWaiting = true
        try? await Task.sleep(nanoseconds: UInt64(max(0, workshopSearchDelay) * 1_000_000_000))
        guard generation == workshopSearchGeneration else { return }
        workshopSearchWaiting = false
        workshop.page = 1
        await loadWorkshopPage(refresh: false)
    }

    private func workshopSort(_ name: String) async {
        guard let entry = WorkshopSort.menu.first(where: { $0.name == name }) else { return }
        guard let sort = entry.sort else {
            fail(Text.workshopSortSteamOnly(entry.title))
            return
        }
        workshop.filter.sort = sort
        // An order he chose himself is the one that stays, also after the search box is emptied.
        workshop.sortBeforeSearch = nil
        await workshopFilterChanged()
    }

    /// After every change of a box or of the order: a new query from page 1, 300 ms after the
    /// last click (1.1.0: five quick clicks are one request), and the state stored one second
    /// after the last change.
    private func workshopFilterChanged() async {
        workshop.page = 1
        workshopFilterUnsaved = true
        changed()
        workshopFilterGeneration += 1
        let filterGeneration = workshopFilterGeneration
        workshopSaveGeneration += 1
        let generation = workshopSaveGeneration
        let delay = workshopSaveDelay
        let save = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(0, delay) * 1_000_000_000))
            guard let self, generation == self.workshopSaveGeneration else { return }
            await self.saveWorkshopFilterNow()
        }
        pending.append(save)
        workshopFilterWaiting = true
        try? await Task.sleep(nanoseconds: UInt64(max(0, workshopFilterDelay) * 1_000_000_000))
        guard filterGeneration == workshopFilterGeneration else { return }
        workshopFilterWaiting = false
        await loadWorkshopPage(refresh: false)
    }

    /// Stores the filter state when it has changed since it was stored last. The window calls it
    /// before it closes, so a change of the last second is not lost. The order typing switched to
    /// is not what is stored: the order of before the search is.
    public func saveWorkshopFilterNow() async {
        guard workshopFilterUnsaved, !frozenForRemoval else { return }
        workshopFilterUnsaved = false
        var stored = workshop.filter
        if let before = workshop.sortBeforeSearch { stored.sortName = before }
        let toStore = stored
        if case .failure(let failure) = await library.run({ try $0.saveWorkshopFilter(toStore) }) {
            workshopFilterUnsaved = true
            fail(Text.workshopFilterNotSaved(Text.failure(failure)))
        }
    }

    private func workshopAgeAnswer(year: Int, month: Int, day: Int) async {
        guard let question = workshop.ageQuestion else { return }
        workshop.ageQuestion = nil
        guard let age = AgeQuestion.age(birthYear: year, month: month, day: day, on: today()) else {
            fail(Text.ageDateInvalid)
            return
        }
        guard age >= AgeQuestion.minimumAge else {
            fail(Text.ageTooYoung)
            return
        }
        // Only the outcome is kept; the date is forgotten here.
        if case .failure(let failure) = await library.run({ try $0.confirmAgeGate() }) {
            fail(Text.workshopFilterNotSaved(Text.failure(failure)))
            return
        }
        workshop.ageGateConfirmed = true
        workshop.filter.set(question.tag, in: .rating, on: true)
        await workshopFilterChanged()
    }

    // MARK: - Selection and details

    private func workshopSelect(_ ids: [String]) async {
        var seen = Set<String>()
        let valid = ids.filter { id in workshop.tile(id) != nil && seen.insert(id).inserted }
        guard valid != workshop.selection else { return }
        workshop.selection = valid
        guard valid.count == 1 else {
            workshopDetailsGeneration += 1
            workshop.details = nil
            workshop.detailsID = nil
            changed()
            return
        }
        await loadWorkshopDetails(valid[0])
    }

    /// One request for the item page of the selected file: the description, further pictures, the
    /// counts and what a preset needs. The tile's own values show until it answers.
    private func loadWorkshopDetails(_ id: String) async {
        workshopDetailsGeneration += 1
        let generation = workshopDetailsGeneration
        workshop.detailsID = id
        workshop.details = .loading
        let catalog = library.catalog
        let tile = workshop.tile(id)?.item
        // 1.1.0: details held from an earlier look (up to 7 days) show at once and are asked of
        // Steam again only after their fresh hour.
        let held = await catalog.cachedDetails(id: id, tile: tile)
        guard generation == workshopDetailsGeneration, workshop.selection == [id] else { return }
        if let held {
            workshop.details = .loaded(held)
            changed()
            if !(held.staleness?.isStale ?? false) {
                await learnAuthorCount(held.creator ?? tile?.creator)
                return
            }
        } else {
            changed()
        }
        var state: WorkshopDetailsState
        do {
            state = .loaded(try await catalog.details(id: id, tile: tile, policy: .normal, priority: .interactive))
        } catch is CancellationError {
            return
        } catch let error as WorkshopCatalogError {
            if held != nil {
                // What was held stays; Steam could not be asked again just now.
                return
            }
            if case .gone = error {
                // Removed from the Workshop or hidden: the library remembers that.
                _ = await library.run { try $0.noteWorkshopGone(id: id) }
            }
            state = .failed(WorkshopFailure(error).text)
        } catch {
            state = .failed(WorkshopFailure(error).text)
        }
        guard generation == workshopDetailsGeneration, workshop.selection == [id] else { return }
        workshop.details = state
        changed()
        await learnAuthorCount(state.details?.creator ?? tile?.creator)
    }

    // MARK: - Subscribing

    /// Asks the Steam client to show the page of a Workshop file (`steam://url/CommunityFilePage/<id>`).
    func openSteamItemPage(_ id: String) -> Bool {
        guard let address = SteamClientAddresses.itemPage(id), let openAddress else { return false }
        return openAddress(address)
    }

    private func workshopSubscribe(_ asked: [String], presetWithBase: Bool = false) async {
        var seen = Set<String>()
        let ids = asked.compactMap { WorkshopID.normalize($0) }.filter { seen.insert($0).inserted }
        // «Подписаться на оба» names two different files; anything else is an ordinary selection.
        let presetPair = presetWithBase && ids.count == 2
        guard !ids.isEmpty else {
            fail(Text.workshopNothingSelected)
            return
        }
        // Round 3: the files of «Рекомендации» and of blocked authors are known too.
        var tiles = knownBrowseItems
        // The pages of Steam shown here (the fallback of the grid): what the bar knows about the
        // file of the open page is kept, so the tile has a title, a kind and a size at once.
        if let bar = workshopPage?.bar, ids == [bar.id], !tiles.contains(where: { $0.workshopID == bar.id }), let facts = bar.facts, facts.kind == .wallpaper {
            var item = WorkshopBrowseItem(workshopID: bar.id, title: facts.title ?? "")
            item.fileSize = facts.sizeBytes
            if let kind = facts.itemKind, !kind.isEmpty { item.tags = [kind.prefix(1).uppercased() + kind.dropFirst()] }
            tiles.append(item)
        }
        let display = targetDisplay.map { String($0) } ?? AppModel.allMonitorsKey
        busyCount += 1
        changed()
        let known = tiles
        let result = await library.run { service -> (jobs: [DownloadJob], keptAfterUnsubscribe: [String]) in
            // He pressed «Отписаться» earlier and the Steam client has not dropped the file yet.
            let pending = try ids.filter { try service.store().subscriptionState(workshopID: $0) == .pendingUnsubscribe }
            return (try service.subscribe(ids: ids, tiles: known, applyDisplay: display), pending)
        }
        busyCount -= 1
        switch result {
        case .failure(let failure):
            fail(Text.subscribeFailed(Text.failure(failure)))
        case .success(let done):
            let jobs = done.jobs
            let here = jobs.filter { $0.state == .done }.count
            // 1.1.0: one click, through his own Steam client, when the helper can be used.
            var fallback: String?
            // Ids whose «Отписаться» went through the helper are no longer subscribed in Steam:
            // nothing is kept for them, Steam has to be asked again.
            var kept = done.keptAfterUnsubscribe
            if steamUGC != nil {
                switch await oneClickSubscribe(ids, jobs: jobs, keptAfterUnsubscribe: done.keptAfterUnsubscribe) {
                case .handled: return
                case .notNeeded: break
                case .fallback(let why):
                    fallback = why
                    kept = kept.filter { !oneClickUnsubscribed.contains($0) }
                }
            }
            // One file: its page in his Steam client, for his click on Steam's own button (unless
            // he switched that off). Several: they are listed under «Ждут подписки в Steam».
            // After a change of mind («Отписаться», then «Подписаться» before Steam dropped the
            // file) he is still subscribed there: nothing is to be clicked, so no page is opened.
            var opened = false
            // A preset and its base (1.1.0, «Подписаться на оба?») whose one click fell back: the
            // preset's page, where Steam asks about the base itself.
            let single = ids.count == 1 || (fallback != nil && presetPair)
            if single, kept.isEmpty, windowState.openSteamPageOnSubscribe { opened = openSteamItemPage(ids[0]) }
            await reloadLibrary(report: false)
            await refreshJobs()
            let name = ids.count == 1 ? (knownBrowseItems.first { $0.workshopID == ids[0] }?.title ?? title(forKey: ids[0]) ?? ids[0]) : ""
            if !ids.isEmpty, kept.count == ids.count {
                // A change of mind after «Отписаться»: the subscription simply stays.
                say(Text.subscriptionKept(count: kept.count))
            } else if here == jobs.count, !(fallback != nil && ids.contains(where: oneClickUnsubscribed.contains)) {
                // (Not after a one-click «Отписаться»: the files are still here, but Steam has to
                // be asked again on its page.)
                say(Text.subscribeAlreadyHere(count: jobs.count))
            } else if single {
                let pageName = ids.count == 1 ? name : (knownBrowseItems.first { $0.workshopID == ids[0] }?.title ?? title(forKey: ids[0]) ?? ids[0])
                let text = Text.subscribeAsked(DisplayText.clean(pageName), opened: opened, pageWanted: windowState.openSteamPageOnSubscribe)
                    + (fallback.map { " " + Text.oneClickFallback($0) } ?? "")
                if windowState.openSteamPageOnSubscribe, !opened { fail(text) } else { say(text) }
            } else {
                say(Text.subscribeQueued(jobs.count - here, here: here) + (fallback.map { " " + Text.oneClickFallback($0) } ?? ""))
            }
        }
    }

    private func workshopCancelDownload(_ id: String) async {
        // 1.1.0: a file subscribed here in one click is unsubscribed in Steam the same way, or the
        // client would fetch it anyway and the subscription would stay.
        if steamUGC != nil, isOneClickSubscription(id) {
            await oneClickCancelDownload(id)
            return
        }
        let result = await library.run { try $0.cancelDownload(id: id) }
        await reloadLibrary(report: false)
        await refreshJobs()
        switch result {
        case .success: say(Text.downloadCancelled)
        case .failure(let failure): fail(Text.failure(failure))
        }
    }

    /// «Отписаться», after the question: the displays that show the wallpaper are cleared, it
    /// leaves the playlists, the subscription waits for the client to drop it (our copy goes
    /// then; at once when no row is installed), and the file's page opens in his Steam client.
    private func workshopUnsubscribe(_ id: String) async {
        // 1.1.0: one click, through his own Steam client, when the helper can be used; a refusal
        // changes nothing here.
        var oneClick = false
        var fallback: String?
        if steamUGC != nil {
            busyCount += 1
            changed()
            let outcome = await oneClickUnsubscribe(id)
            busyCount -= 1
            if !outcome.done, outcome.fallback == nil {
                changed()
                return
            }
            oneClick = outcome.done
            fallback = outcome.fallback
        }
        busyCount += 1
        changed()
        var folder: String?
        var hasCopy = false
        var shownTitle = workshop.tile(id)?.item.title ?? title(forKey: id) ?? id
        if case .success(let entry?) = await library.run({ try $0.entry(key: id) }) {
            folder = entry.folderPath
            hasCopy = entry.isPresent
            shownTitle = entry.title
        }
        // The displays that show it are cleared first. One the agent does not clear (it refuses,
        // or does not answer in time) keeps the copy: files are never deleted under a wallpaper
        // that plays, exactly as «Удалить копию…» does it.
        let cleared = await takeOffDisplays(folders: folder.map { [$0] } ?? [])
        let stillShowing = folder.map(cleared.stillShowing.contains) ?? false
        let rowInstalled = client?.state.row.installed ?? false
        let removeNow = !rowInstalled && !stillShowing
        if removeNow { beginFileWork() }
        let result = await library.run { try $0.unsubscribe(id: id, removeCopyNow: removeNow) }
        if removeNow { endFileWork() }
        busyCount -= 1
        switch result {
        case .failure(let failure):
            await reloadLibrary(report: false)
            fail(Text.unsubscribeFailed(Text.failure(failure)))
        case .success(let done):
            // A display that plays one of these playlists gets it again, without the wallpaper.
            playlistsToResend.formUnion(done.playlists)
            let opened = oneClick ? false : openSteamItemPage(id)
            await reloadLibrary(report: false)
            await refreshJobs()
            await refreshWorkshopMarks()
            let copy: Text.UnsubscribedCopy = done.removedCopy ? .removed : !hasCopy ? .none
                : stillShowing ? .keptOnDisplay(goesWithSteam: rowInstalled) : rowInstalled ? .goesWithSteam : .none
            var text = Text.unsubscribed(DisplayText.clean(shownTitle), copy: copy, playlists: done.playlists.count, displays: cleared.stopped, opened: opened,
                                         oneClick: oneClick)
            if let fallback { text += " " + Text.oneClickFallback(fallback) }
            if (opened || oneClick), !stillShowing { say(text) } else { fail(text) }
        }
    }

    private func workshopFavourite(_ ids: [String], _ on: Bool) async {
        guard !ids.isEmpty else { return }
        let tiles = knownBrowseItems
        let result = await library.run { try $0.setWorkshopFavourite(ids: ids, tiles: tiles, on) }
        await reloadLibrary(report: false)
        switch result {
        case .success(let count): say(on ? Text.favouriteAdded(count, asked: ids.count) : Text.favouriteRemoved(count, asked: ids.count))
        case .failure(let failure): fail(Text.failure(failure))
        }
    }

    // MARK: - What the window draws

    /// Reads the rows of `downloads` that are not done and not cancelled (after a click that
    /// changed them; every look at the Steam client reads them too).
    func refreshJobs() async {
        guard case .success(let jobs) = await library.run({ try $0.store().downloads(activeOnly: true) }) else { return }
        let pruned = pruneOneClick(jobs: jobs)
        guard jobs != downloadJobs || pruned else { return }
        downloadJobs = jobs
        changed()
    }

    /// The files the library waits for his click in Steam for («Ждут подписки в Steam»). 1.1.0: not
    /// those subscribed in one click, which wait for nothing he has to do.
    public var waitingForSubscription: [DownloadJob] {
        presentedJobs.filter { $0.state == .pendingSubscribe }
    }

    /// The library's jobs as the window tells them: a one-click subscription the client does not
    /// list yet is a subscription made, waiting for Steam («ждёт Steam»), not one to click.
    public var presentedJobs: [DownloadJob] {
        downloadJobs.map { job in
            guard job.state == .pendingSubscribe, isOneClickSubscription(job.workshopID) else { return job }
            var shown = job
            shown.state = .waiting
            shown.reasonCode = DownloadJob.reasonSteam
            return shown
        }
    }

    public var workshopFilterPanel: WorkshopFilterPanel { WorkshopFilterPanel(workshop.filter, ageGateConfirmed: workshop.ageGateConfirmed) }

    /// The details of the one selected tile; nil with none or several.
    public var workshopDetailsView: WorkshopDetailsView? {
        guard let tile = workshop.selectedTile else { return nil }
        var view = WorkshopDetailsView(tile: tile, state: workshop.detailsID == tile.id ? workshop.details : nil)
        addRelated(to: &view, tile: tile, details: workshop.detailsID == tile.id ? workshop.details?.details : nil)
        return view
    }

    /// Every Workshop file a tab shows now: the grid's tiles, those of blocked authors, the rows
    /// of «Рекомендации».
    var knownBrowseItems: [WorkshopBrowseItem] {
        var seen = Set<String>()
        return (workshop.tiles.map(\.item) + workshop.blockedTiles.map(\.item) + explore.items).filter { seen.insert($0.workshopID).inserted }
    }

    /// Puts the tiles of a page in place: the files of blocked authors go behind the stub tile.
    func setWorkshopTiles(_ items: [WorkshopBrowseItem]) {
        let before = Dictionary((workshop.tiles + workshop.blockedTiles).map { ($0.id, $0.mark) }, uniquingKeysWith: { first, _ in first })
        let parts = AuthorBlock.partition(items, blocked: workshop.blocked)
        workshop.tiles = parts.shown.map { WorkshopTile(item: $0, mark: before[$0.workshopID] ?? WorkshopMark()) }
        workshop.blockedTiles = parts.hidden.map { WorkshopTile(item: $0, mark: before[$0.workshopID] ?? WorkshopMark(), blockedAuthor: true) }
        applyWorkshopProgress()
    }
}
