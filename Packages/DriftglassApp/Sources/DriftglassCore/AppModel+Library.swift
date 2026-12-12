import Foundation

// The library side of the model: the grid, adding and removing, favourites and collections, the
// read-only look at Steam, the wanted lists and the Workshop metadata. Library work runs on the
// queue of `LibraryService`, never on the main thread.

extension AppModel {
    // MARK: - Reading

    /// Narrows or reorders the grid. The list is read again from the library at once.
    public func setFilter(_ newFilter: LibraryFilter) {
        guard newFilter != filter else { return }
        filter = newFilter
        // Another search or collection begins on its first page.
        installed.page = 1
        changed()
        perform(.reloadLibraryQuietly)
    }

    /// Reads the wallpapers the filter lets through. A reading that was overtaken by a newer one
    /// is dropped, so the grid never shows the answer to an older question.
    public func reloadLibrary(report: Bool, note: String? = nil) async {
        reloadGeneration += 1
        let generation = reloadGeneration
        let wantedFilter = filter
        // Round 2: the grid is a page of «Установлено» as its filter column and order leave it.
        // A narrowing of the kind the window had before (a kind, the presence, a rating, another
        // order), which only older callers still set, is read the way it was read then.
        let page: InstalledPageRequest? = usesLegacyFilter ? nil
            : InstalledPageRequest(filter: installed.filter, page: installed.page, perPage: installed.perPage)
        let result = await library.run { try $0.snapshot(filter: wantedFilter, installed: page) }
        guard generation == reloadGeneration else { return }
        switch result {
        case .success(let snapshot):
            items = snapshot.entries
            // Round 3: the badge «Обновление» of the last look at the client.
            applyUpdateMarks()
            if let info = snapshot.installed {
                installed.take(info)
            } else {
                installed.takeLegacy(shown: snapshot.entries.count, total: snapshot.totalCount)
            }
            noteStripChanges(from: stripKeys, to: snapshot.stripKeys)
            stripKeys = snapshot.stripKeys
            totalCount = snapshot.totalCount
            presentCount = snapshot.presentCount
            missingCount = snapshot.missingCount
            collections = snapshot.collections
            notePlaylistChanges(from: playlists, to: snapshot.playlists)
            playlists = snapshot.playlists
            playlistsReading = generation
            base = snapshot.base
            steam.base = snapshot.base
            libraryLoaded = true
            libraryFailure = nil
            // A collection that no longer exists cannot stay the filter.
            if let chosen = filter.collection, !collections.contains(where: { $0.name == chosen }) {
                filter.collection = nil
                changed()
                await reloadLibrary(report: report, note: note)
                return
            }
            // 1.1.1 touch-up: nor a playlist as the place: «Главная» again.
            if let chosen = filter.place.playlistName, !playlists.contains(where: { $0.isNamed(chosen) }) {
                filter.place = .main
                changed()
                await reloadLibrary(report: report, note: note)
                return
            }
            if report {
                say([note, Text.libraryReloaded(present: presentCount, missing: missingCount)].compactMap { $0 }.joined(separator: " "))
            } else {
                changed()
            }
            // The wallpaper in the settings panel may have arrived, changed or gone.
            if let key = settingsItemID { await loadSettingsSubject(key) }
            // So may the one of the item page the tab «Мастерская» shows.
            await refreshWorkshopPresence()
            // And the marks of the tiles of the grid of «Мастерская» (increment 11).
            await refreshWorkshopMarks()
            // And what the open sheet «Мониторы» or «Заставка» offers (increment 7).
            if wantsWallpaperChoices { await loadWallpaperChoices() }
            // Round 2: the strip of the target display, and the agent's menu.
            await reloadStrip()
            scheduleCatalogue()
        case .failure(let failure):
            libraryLoaded = true
            libraryFailure = Text.libraryCannotOpen(Text.failure(failure))
            items = []
            if report {
                fail(libraryFailure ?? "")
            } else {
                changed()
            }
        }
    }

    public func reloadWanted() async {
        guard case .success(let summary) = await library.run({ try $0.wantedSummary() }) else { return }
        if summary != wanted {
            wanted = summary
            changed()
        }
        // Increment 9: the console's calibration and the plan per item go with the plan.
        await reloadDownloadState()
    }

    /// "Обновить": the library, the wanted lists and the Steam folders, without importing anything.
    /// What an import that was cut short left in the library folder is cleared up first: half a
    /// copy goes, a complete copy without a record comes back into the grid.
    func reloadEverything() async {
        busyCount += 1
        changed()
        var note: String?
        if case .success(let found) = await library.run({ try $0.recover() }), !found.isEmpty { note = Text.recovered(found) }
        await steamLook(.statusOnly, quiet: true)
        await reloadWanted()
        busyCount -= 1
        await reloadLibrary(report: true, note: note)
    }

    func executeLibrary(_ action: Action) async {
        switch action {
        case .reloadLibraryQuietly:
            await reloadLibrary(report: false)
        case .addPaths(let paths):
            await addPaths(paths)
        case .removeItems(let keys):
            await removeItems(keys)
        case .setFavourite(let keys, let favourite):
            await setFavourite(keys: keys, favourite)
        case .createCollection(let name, let keys):
            await changeCollections(success: { _ in Text.collectionCreated(name, added: keys.count) }) {
                try $0.createCollection(name)
                if keys.isEmpty { return 0 }
                return try $0.addToCollection(name, keys: keys)
            }
        case .renameCollection(let old, let new):
            let wasFilter = filter.collection == old
            await changeCollections(success: { _ in Text.collectionRenamed(old, new) }) {
                try $0.renameCollection(old, to: new)
                return 0
            } afterwards: { [weak self] in
                // The filter follows the collection it showed.
                if wasFilter { self?.filter.collection = new.trimmingCharacters(in: .whitespacesAndNewlines) }
            }
        case .deleteCollection(let name):
            await changeCollections(success: { _ in Text.collectionDeleted(name) }) {
                try $0.deleteCollection(name)
                return 0
            }
        case .addToCollection(let name, let keys):
            await changeCollections(success: { Text.collectionAdded(name, added: $0, asked: keys.count) }) { try $0.addToCollection(name, keys: keys) }
        case .removeFromCollection(let name, let keys):
            await changeCollections(success: { Text.collectionRemoved(name, removed: $0) }) { try $0.removeFromCollection(name, keys: keys) }
        case .steamImport:
            await steamLook(.now, quiet: false)
        case .steamImportItems(let ids):
            await steamLook(.only(ids), quiet: false)
        case .steamWatch:
            // Increment 9: what the log says about a copied console line, and the plan per item,
            // only after a look that ran. A look skipped because another one waits (behind a
            // transfer or an import on the library queue) queues nothing either: otherwise every
            // tick of a long copy would leave one more task waiting for the library.
            guard await steamLook(.watch, quiet: true), !quitHeld else { break }
            await checkPendingBatch()
            await reloadDownloadState()
            // Round 3: the Workshop is asked about updates once a day.
            await dailyUpdateCheckIfDue()
        case .openSteamConsole:
            openSteamConsole()
        case .copyBaseCommand:
            copy(SteamCommands.base + "\n", success: Text.copiedBaseCommand)
        case .copyItemCommands(let keys):
            copyItemCommands(keys)
        case .copyPlanCommands(let limit):
            await copyPlanCommands(limit: limit)
        case .saveCommands(let path):
            await saveCommands(path: path)
        case .importCollection(let text):
            await importCollection(text)
        case .importWantedFiles(let paths):
            await importWantedFiles(paths)
        case .deleteWantedList(let name):
            await deleteWantedList(name)
        case .refreshMetadata:
            await refreshMetadata(announce: true)
        default:
            break
        }
    }

    // MARK: - Adding and removing

    /// Returns the keys of the wallpapers that are in the library afterwards, in the order of the paths.
    @discardableResult
    func addPaths(_ paths: [String]) async -> [String] {
        let absolute = paths.filter { $0.hasPrefix("/") }
        guard !absolute.isEmpty else { return [] }
        busyCount += 1
        importRunning = true
        beginFileWork()
        let token = beginProgress(Text.importStarting)
        let lines = await library.run { service in
            service.importPaths(absolute) { done, total, name in
                Task { @MainActor [weak self] in
                    self?.updateProgress(token, text: name.isEmpty ? Text.importFinishing : Text.importProgress(name), done: done, total: total)
                }
            }
        }
        endProgress(token)
        importRunning = false
        endFileWork()
        busyCount -= 1
        await reloadLibrary(report: false)
        await reloadWanted()
        switch lines {
        case .success(let lines):
            let summary = LibraryPresentation.importMessage(lines)
            if summary.isError { fail(summary.text) } else { say(summary.text) }
            return lines.compactMap(\.key)
        case .failure(let failure):
            fail(Text.failure(failure))
            return []
        }
    }

    /// What "remove" would do to these wallpapers, for the question the window asks first.
    public struct RemovalPlan: Equatable, Sendable {
        /// Wallpapers whose copy in the library would be deleted.
        public var copies: [LibraryEntry] = []
        /// Records without files that would be dropped (wallpapers that are not downloaded).
        public var records: [LibraryEntry] = []
        /// Stock wallpapers: they go only together with the base files.
        public var stock: [LibraryEntry] = []
        /// How many of the records are favourites, are in a collection, have saved settings.
        /// All of that goes with a record and cannot be brought back.
        public var recordFavourites = 0
        public var recordsInCollections = 0
        public var recordsWithSettings = 0
        public var recordsInPlaylists = 0

        public var copyBytes: Int64 { copies.reduce(0) { $0 + ($1.sizeBytes ?? 0) } }
        /// Copies of the owner's own wallpapers: their records go with the files.
        public var localCopies: Int { copies.filter { $0.origin == .local }.count }
        /// A record that would be dropped carries something the owner made for it.
        public var recordsCarryMarks: Bool { recordFavourites + recordsInCollections + recordsWithSettings + recordsInPlaylists > 0 }
        /// What the records carry, in words; nil when they carry nothing.
        public var recordMarks: String? {
            Text.recordMarks(favourites: recordFavourites, collections: recordsInCollections, settings: recordsWithSettings,
                             playlists: recordsInPlaylists)
        }
        /// Files would be deleted, or something the owner made would go for good: ask first.
        public var needsConfirmation: Bool { !copies.isEmpty || recordsCarryMarks }
        public var isEmpty: Bool { copies.isEmpty && records.isEmpty }
        public var keys: [String] { (copies + records).map(\.id) }
    }

    public func removalPlan(for keys: [String]) -> RemovalPlan {
        var plan = RemovalPlan()
        for key in keys {
            guard let item = items.first(where: { $0.id == key }) else { continue }
            if item.origin == .stock {
                plan.stock.append(item)
            } else if item.isPresent {
                plan.copies.append(item)
            } else {
                plan.records.append(item)
                if item.isFavourite { plan.recordFavourites += 1 }
                if collections.contains(where: { $0.contains(item.id) }) { plan.recordsInCollections += 1 }
                if item.hasSavedSettings { plan.recordsWithSettings += 1 }
                if playlists.contains(where: { $0.contains(item.id) }) { plan.recordsInPlaylists += 1 }
            }
        }
        return plan
    }

    private func removeItems(_ keys: [String]) async {
        let plan = removalPlan(for: keys)
        guard !plan.isEmpty else {
            fail(plan.stock.isEmpty ? Text.itemGone : Text.failure(.stockItem))
            return
        }
        busyCount += 1
        beginFileWork()
        changed()
        // A wallpaper that is on a display is taken off it first: its files are about to go.
        // When the agent does not take it off (it refuses, or does not answer in time), its copy
        // stays: files are not deleted under a wallpaper that is playing, and that is said.
        let (stopped, stillShowing) = await takeOffDisplays(folders: Set(plan.copies.compactMap(\.folderPath)))
        let held = plan.copies.filter { $0.folderPath.map(stillShowing.contains) == true }
        let wantedKeys = plan.keys.filter { key in !held.contains { $0.id == key } }
        var result = await library.run { $0.remove(keys: wantedKeys) }
        if case .success(let removals) = result, !held.isEmpty {
            result = .success(removals + held.map {
                LibraryService.Removal(key: $0.id, title: $0.title, deletedFiles: false, keptAsMissing: false, failure: .stillShowing)
            })
        }
        endFileWork()
        busyCount -= 1
        await reloadLibrary(report: false)
        await reloadWanted()
        switch result {
        case .success(let removals):
            let summary = LibraryPresentation.removalMessage(removals, stoppedDisplays: stopped)
            if summary.isError { fail(summary.text) } else { say(summary.text) }
        case .failure(let failure):
            fail(Text.failure(failure))
        }
    }

    // MARK: - Favourites and collections

    private func setFavourite(keys: [String], _ favourite: Bool) async {
        guard !keys.isEmpty else { return }
        let result = await library.run { try $0.setFavourite(keys: keys, favourite) }
        await reloadLibrary(report: false)
        switch result {
        case .success(let changed):
            say(favourite ? Text.favouriteAdded(changed, asked: keys.count) : Text.favouriteRemoved(changed, asked: keys.count))
        case .failure(let failure):
            fail(Text.failure(failure))
        }
    }

    private func changeCollections(success: @escaping (Int) -> String, _ work: @escaping @Sendable (LibraryService) throws -> Int,
                                   afterwards: (() -> Void)? = nil) async {
        let result = await library.run(work)
        if case .success = result { afterwards?() }
        await reloadLibrary(report: false)
        switch result {
        case .success(let count): say(success(count))
        case .failure(let failure): fail(Text.collectionFailed(Text.failure(failure)))
        }
    }

    /// The names of the collections that hold every one of these wallpapers.
    public func collectionsHoldingAll(_ keys: [String]) -> Set<String> {
        guard !keys.isEmpty else { return [] }
        return Set(collections.filter { collection in keys.allSatisfy { collection.contains($0) } }.map(\.name))
    }

    // MARK: - Steam, read-only

    /// One look at the Steam folders through the read-only bridge. Looks never overlap: a regular
    /// look that finds another one under way is skipped.
    /// Returns false when it did not look (another look under way, or the application ending).
    @discardableResult
    func steamLook(_ mode: LibraryService.LookMode, quiet: Bool) async -> Bool {
        if steamLookRunning {
            if !quiet { fail(Text.steamBusy) }
            return false
        }
        // The application is about to end: the regular look starts no new import.
        if quitHeld, mode == .watch { return false }
        steamLookRunning = true
        // An import the owner asked for counts as file work from the start; the regular look
        // only while the library really copies (`LibraryService.fileWorkInProgress`).
        let importsOnRequest = mode != .statusOnly && mode != .watch
        if importsOnRequest { beginFileWork() }
        if !quiet {
            busyCount += 1
            changed()
        }
        // No copy goes under a wallpaper that a display shows (or is about to show).
        let onDisplays = keysOnDisplays()
        let result = await library.run { $0.steamLook(mode, onDisplays: onDisplays) }
        steamLookRunning = false
        if importsOnRequest { endFileWork() }
        if !quiet { busyCount -= 1 }
        guard case .success(let look) = result else {
            if case .failure(let failure) = result, !quiet { fail(Text.failure(failure)) }
            return true
        }
        let statusChanged = look.status != steam || !steamChecked
        steam = look.status
        steamChecked = true
        base = look.status.base
        // Increment 11: what the Steam client lists and does; the tiles and the status bar follow.
        let clientChanged = noteClient(look.client)
        // Round 3: the badges «Обновление» (no network).
        noteUpdateMarks(look.updateMarks)
        let summary = LibraryPresentation.steamMessage(look, mode: mode)
        if look.changedLibrary {
            lastSteamNote = LibraryPresentation.steamTakenNote(look) ?? lastSteamNote
            await reloadLibrary(report: false)
            await reloadWanted()
        } else if clientChanged {
            // A job moved on: the tiles say so.
            await reloadLibrary(report: false)
        }
        if let client = look.client { await followClient(client) }
        if let summary, !quiet || look.changedLibrary || summary.isError {
            if summary.isError { fail(summary.text) } else { say(summary.text) }
        } else if statusChanged || clientChanged {
            changed()
        }
        return true
    }

    /// Opens the console tab of the Steam client, only when the owner presses the button that says
    /// so. With the two list pages and the page of one Workshop file it is one of the four
    /// steam:// addresses the application ever opens (`SteamAddresses.isAllowed`).
    private func openSteamConsole() {
        guard let address = URL(string: SteamCommands.consoleAddress), let openAddress else {
            fail(Text.steamConsoleNotOpened)
            return
        }
        if openAddress(address) {
            say(Text.steamConsoleOpened)
        } else {
            fail(Text.steamConsoleNotOpened)
        }
    }

    func copy(_ text: String, success: String) {
        guard let copyText, copyText(text) else {
            fail(Text.copyFailed)
            return
        }
        say(success)
    }

    private func copyItemCommands(_ keys: [String]) {
        let chosen = keys.compactMap { key in items.first(where: { $0.id == key }) }
        let ids = chosen.compactMap { $0.isPresent ? nil : $0.workshopID }
        guard !ids.isEmpty else {
            fail(Text.nothingToDownloadInSelection)
            return
        }
        copy(SteamCommands.lines(for: ids), success: Text.copiedItemCommands(ids.count, skipped: chosen.count - ids.count))
    }

    private func copyPlanCommands(limit: Int) async {
        let result = await library.run { try $0.commands(limit: max(1, limit), fittingOnly: true) }
        await reloadWanted()
        switch result {
        case .success(let batch):
            guard batch.itemCount > 0 else {
                fail(Text.noCommandsFit(wanted))
                return
            }
            copy(batch.text, success: Text.copiedPlanCommands(batch.itemCount, bytes: batch.totalBytes))
        case .failure(let failure):
            fail(Text.failure(failure))
        }
    }

    private func saveCommands(path: String) async {
        let result = await library.run { try $0.saveCommands(to: path) }
        switch result {
        case .success(let batch):
            if batch.itemCount == 0 {
                say(Text.commandsSavedEmpty(path))
            } else {
                say(Text.commandsSaved(path, count: batch.itemCount, notPublic: batch.notPublicIncluded))
            }
        case .failure(let failure):
            fail(Text.failure(failure))
        }
    }

    // MARK: - Wanted lists and metadata

    func importCollection(_ text: String) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            fail(Text.failure(.notWorkshopAddress))
            return
        }
        busyCount += 1
        changed()
        let service = library
        let result: Result<WantedImportReport, LibraryFailure>
        do {
            result = .success(try await service.importCollection(trimmed))
        } catch {
            result = .failure(LibraryFailure(error))
        }
        busyCount -= 1
        await finishWantedImport(result)
    }

    private func importWantedFiles(_ paths: [String]) async {
        guard !paths.isEmpty else { return }
        busyCount += 1
        changed()
        let result = await library.run { try $0.importWantedFiles(paths) }
        busyCount -= 1
        await finishWantedImport(result)
    }

    private func finishWantedImport(_ result: Result<WantedImportReport, LibraryFailure>) async {
        await reloadLibrary(report: false)
        await reloadWanted()
        switch result {
        case .success(let report):
            let summary = LibraryPresentation.wantedImportMessage(report)
            if summary.isError { fail(summary.text) } else { say(summary.text) }
            // Titles, sizes and pictures of what is new, straight away.
            if wanted.needingMetadata > 0 || wanted.needingPreviews > 0 { await refreshMetadata(announce: false, prefix: summary) }
        case .failure(let failure):
            fail(Text.wantedImportFailed(Text.failure(failure)))
        }
    }

    private func deleteWantedList(_ name: String) async {
        let result = await library.run { try $0.deleteWantedList(name) }
        await reloadLibrary(report: false)
        await reloadWanted()
        switch result {
        case .success(let dropped): say(Text.wantedListDeleted(name, droppedTiles: dropped))
        case .failure(let failure): fail(Text.failure(failure))
        }
    }

    /// Titles, sizes and preview pictures from the Workshop, with the progress shown as it goes.
    func refreshMetadata(announce: Bool, prefix: LibraryPresentation.Summary? = nil) async {
        guard !metadataRunning else {
            if announce { fail(Text.metadataAlreadyRunning) }
            return
        }
        metadataRunning = true
        let token = beginProgress(Text.metadataStarting)
        let service = library
        let report = await service.refreshMetadata { phase, done, total in
            Task { @MainActor [weak self] in
                self?.updateProgress(token, text: phase == .details ? Text.metadataProgress(done, total) : Text.previewProgress(done, total),
                                     done: done, total: total)
                // The pictures appear in the grid while they arrive.
                if phase == .previews, done % 8 == 0 { self?.perform(.reloadLibraryQuietly) }
            }
        }
        endProgress(token)
        metadataRunning = false
        await reloadLibrary(report: false)
        await reloadWanted()
        let summary = LibraryPresentation.metadataMessage(report)
        let text = [prefix?.text, summary.text].compactMap { $0 }.joined(separator: " ")
        if summary.isError || prefix?.isError == true { fail(text) } else { say(text) }
    }

    // MARK: - Progress

    func beginProgress(_ text: String) -> Int {
        progressToken += 1
        progress = ProgressInfo(text: text, done: 0, total: 0)
        changed()
        return progressToken
    }

    /// Progress arrives from background work through the main queue and may come late; a report
    /// for a piece of work that has ended is dropped.
    func updateProgress(_ token: Int, text: String, done: Int, total: Int) {
        guard token == progressToken, progress != nil else { return }
        progress = ProgressInfo(text: text, done: done, total: total)
        changed()
    }

    func endProgress(_ token: Int) {
        guard token == progressToken else { return }
        progressToken += 1
        progress = nil
        changed()
    }
}

/// What an action did, put into the words of the string table. Kept free of the model so that the
/// wording can be tested on its own.
public enum LibraryPresentation {
    public struct Summary: Equatable, Sendable {
        public var text: String
        public var isError: Bool
    }

    public static func importMessage(_ lines: [ImportLine]) -> Summary {
        var imported: [String] = []
        var replaced: [String] = []
        var unchanged: [String] = []
        var parts: [String] = []
        var failures: [String] = []
        for line in lines {
            switch line.outcome {
            case .imported: imported.append(line.title)
            case .replaced: replaced.append(line.title)
            case .unchanged: unchanged.append(line.title)
            case .base(let stockItems): parts.append(Text.importedBase(stockItems: stockItems, bytes: line.bytes, provisional: line.provisional))
            case .failed(let failure): failures.append(Text.importFailedLine(LaunchFactsCollector.mask(line.path, identity: .current), Text.failure(failure)))
            }
        }
        if !imported.isEmpty { parts.insert(Text.importedItems(imported), at: 0) }
        if !replaced.isEmpty { parts.append(Text.replacedItems(replaced)) }
        if !unchanged.isEmpty { parts.append(Text.unchangedItems(unchanged)) }
        if lines.isEmpty { parts.append(Text.nothingToImport) }
        if !failures.isEmpty, failures.count > 4 {
            failures = Array(failures.prefix(4)) + [Text.andMore(failures.count - 4)]
        }
        return Summary(text: (parts + failures).joined(separator: " "), isError: !failures.isEmpty)
    }

    public static func removalMessage(_ removals: [LibraryService.Removal], stoppedDisplays: Int) -> Summary {
        let failed = removals.filter { $0.failure != nil }
        let deleted = removals.filter { $0.failure == nil && $0.deletedFiles }
        let dropped = removals.filter { $0.failure == nil && !$0.deletedFiles }
        var parts: [String] = []
        if !deleted.isEmpty { parts.append(Text.removedCopies(deleted.map(\.title), keptAsMissing: deleted.filter(\.keptAsMissing).count)) }
        if !dropped.isEmpty { parts.append(Text.removedRecords(dropped.count, withMarks: dropped.filter(\.lostMarks).count)) }
        if stoppedDisplays > 0 { parts.append(Text.removedWasShowing) }
        for removal in failed.prefix(3) {
            parts.append(Text.removeFailedLine(removal.title, Text.failure(removal.failure ?? .other(""))))
        }
        if removals.isEmpty { parts.append(Text.itemGone) }
        return Summary(text: parts.joined(separator: " "), isError: !failed.isEmpty || removals.isEmpty)
    }

    /// The names of what an import from Steam took, for the live line of the panel.
    public static func steamTakenNote(_ look: SteamLook) -> String? {
        var parts: [String] = []
        if let base = look.taken.first(where: \.isBase) { parts.append(Text.steamTookBase(provisional: base.provisional, stockItems: base.stockItems)) }
        let wallpapers = look.taken.filter { !$0.isBase }
        if !wallpapers.isEmpty { parts.append(Text.steamTookItems(wallpapers.map(\.title))) }
        if look.baseConfirmed { parts.append(Text.steamBaseConfirmed) }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    /// What a look at the Steam folders did; nil when there is nothing to say (a regular look that
    /// found nothing new).
    public static func steamMessage(_ look: SteamLook, mode: LibraryService.LookMode) -> Summary? {
        var parts: [String] = []
        if let taken = steamTakenNote(look) { parts.append(taken) }
        let failures = look.failures.map { Text.steamImportFailed(Text.failure($0)) }
        parts += failures.prefix(3)
        if case .only = mode {
            if !look.notDownloaded.isEmpty { parts.append(Text.steamHasNotDownloaded(look.notDownloaded)) }
            if !look.stillArriving.isEmpty { parts.append(Text.steamStillArriving(look.stillArriving)) }
            if parts.isEmpty { parts.append(Text.steamNothingNew) }
            return Summary(text: parts.joined(separator: " "), isError: !failures.isEmpty || !look.notDownloaded.isEmpty || !look.stillArriving.isEmpty)
        }
        if mode == .now {
            if !look.status.steamFound {
                return Summary(text: Text.steamNotFound, isError: true)
            }
            if parts.isEmpty { parts.append(Text.steamNothingNew) }
            if !look.status.arriving.isEmpty { parts.append(Text.steamArrivingCount(look.status.arriving.count)) }
            if look.status.removedEarlier > 0 { parts.append(Text.steamRemovedEarlier(look.status.removedEarlier)) }
        }
        guard !parts.isEmpty else { return nil }
        return Summary(text: parts.joined(separator: " "), isError: !failures.isEmpty)
    }

    public static func wantedImportMessage(_ report: WantedImportReport) -> Summary {
        var parts = [Text.wantedImported(list: Text.wantedListName(report.listName, kind: report.kind), total: report.total, added: report.added, present: report.present)]
        if report.favouritesMarked > 0 { parts.append(Text.wantedFavouritesMarked(report.favouritesMarked)) }
        var incomplete = false
        if let declared = report.declaredTotal, report.complete == false {
            incomplete = true
            parts.append(Text.wantedIncomplete(declared: declared, found: report.total, missingPages: report.missingPages))
        }
        if report.rejectedLines > 0 { parts.append(Text.wantedRejectedLines(report.rejectedLines)) }
        if report.kindGuessed { parts.append(Text.wantedKindGuessed) }
        return Summary(text: parts.joined(separator: " "), isError: incomplete)
    }

    public static func metadataMessage(_ report: MetadataReport) -> Summary {
        var parts: [String] = []
        if report.asked == 0, report.previewsWanted == 0, report.failure == nil {
            return Summary(text: Text.metadataNothingToDo, isError: false)
        }
        if report.asked > 0, report.failure == nil || report.answered > 0 {
            parts.append(Text.metadataDone(asked: report.asked, answered: report.answered, notPublic: report.notPublic, unanswered: report.unanswered))
        }
        if report.previewsWanted > 0 {
            parts.append(Text.previewsDone(fetched: report.previewsFetched, failed: report.previewsFailed, wanted: report.previewsWanted))
        }
        if let failure = report.failure { parts.append(Text.metadataOffline(failure)) }
        return Summary(text: parts.joined(separator: " "), isError: report.failure != nil || report.previewsFailed > 0)
    }
}
