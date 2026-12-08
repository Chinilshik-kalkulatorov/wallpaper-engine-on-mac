import Foundation

// The tab «Мастерская»: the model knows the address and the title of the page the tab shows
// (nothing else of a page is ever read), says what the address is, and keeps the bar of an item
// page: what the file is (asked of the keyless Web API with nothing but its id), where it stands
// in the library, and the three things that can be done with it. Nothing is downloaded here: a
// wallpaper goes onto the wanted list `browser`, a collection becomes a wanted list of its own,
// and the console line is copied.

extension AppModel {
    func executeWorkshop(_ action: Action) async {
        switch action {
        case .workshopVisited(let address, let title):
            await workshopVisited(address: address, title: title)
        case .workshopAdd:
            await workshopAdd()
        case .workshopCopyCommand:
            workshopCopyCommand()
        case .workshopImportCollection:
            await workshopImportCollection()
        default:
            break
        }
    }

    private func workshopVisited(address: String, title: String) async {
        let kind = URL(string: address).map { workshopSite.classify($0) } ?? .outside(.otherPage)
        let shownTitle = DisplayText.clean(title, limit: 200)
        if let page = workshopPage, page.address == address, page.kind == kind {
            // The same page: only its title can have arrived.
            if page.title != shownTitle {
                workshopPage?.title = shownTitle
                changed()
            }
            return
        }
        workshopGeneration += 1
        let generation = workshopGeneration
        guard let id = kind.itemID else {
            workshopPage = WorkshopPage(address: address, title: shownTitle, kind: kind)
            changed()
            return
        }
        var bar = WorkshopBar(id: id, subject: workshopFacts[id].map { .known($0) } ?? .checking, presence: WorkshopPresence())
        if let shown = workshopPage?.bar, shown.id == id { bar.presence = shown.presence }
        workshopPage = WorkshopPage(address: address, title: shownTitle, kind: kind, bar: bar)
        changed()
        await refreshWorkshopPresence()
        guard generation == workshopGeneration, workshopFacts[id] == nil else { return }
        await loadWorkshopFacts(id: id)
    }

    /// Asks the Web API what the file of the open item page is. Only the id is sent.
    private func loadWorkshopFacts(id: String) async {
        let service = library
        let subject: WorkshopBar.Subject
        do {
            let facts = try await service.workshopFacts(id: id)
            if workshopFacts.count >= 200 { workshopFacts.removeAll() }
            workshopFacts[id] = facts
            subject = .known(facts)
        } catch {
            subject = .unknown(Text.workshopFactsFailed(LibraryFailure(error)))
        }
        guard workshopPage?.bar?.id == id, workshopPage?.bar?.subject != subject else { return }
        workshopPage?.bar?.subject = subject
        changed()
    }

    /// Where the library stands towards the file of the open item page. Called after every
    /// reading of the library, so the bar follows an import or a removal.
    func refreshWorkshopPresence() async {
        guard let id = workshopPage?.bar?.id else { return }
        guard case .success(let presence) = await library.run({ try $0.workshopPresence(id: id) }) else { return }
        guard workshopPage?.bar?.id == id, workshopPage?.bar?.presence != presence else { return }
        workshopPage?.bar?.presence = presence
        changed()
    }

    private func workshopAdd() async {
        guard var bar = workshopPage?.bar else {
            fail(Text.workshopNothingToAdd)
            return
        }
        // The Web API did not answer when the page was opened: it is asked once more, so that a
        // collection or a file of another application is not put on the list as a wallpaper.
        if case .unknown = bar.subject {
            await loadWorkshopFacts(id: bar.id)
            bar = workshopPage?.bar ?? bar
        }
        guard bar.showsAdd, bar.addDisabledReason == nil else {
            fail(Text.workshopAddRefused(bar.addDisabledReason ?? Text.workshopBarIsCollection))
            return
        }
        let id = bar.id
        let title = bar.facts?.title ?? bar.presence.title
        busyCount += 1
        changed()
        let result = await library.run { try $0.addBrowserItem(id: id, title: title) }
        busyCount -= 1
        await reloadLibrary(report: false)
        await reloadWanted()
        switch result {
        case .success:
            let summary = LibraryPresentation.Summary(text: Text.workshopAdded(title, id: id), isError: false)
            say(summary.text)
            // Title, size and picture, straight away, as for every other list.
            if wanted.needingMetadata > 0 || wanted.needingPreviews > 0 { await refreshMetadata(announce: false, prefix: summary) }
        case .failure(let failure):
            fail(Text.workshopAddRefused(Text.failure(failure)))
        }
    }

    private func workshopCopyCommand() {
        guard let bar = workshopPage?.bar, bar.canCopyCommand else {
            fail(Text.workshopNothingToAdd)
            return
        }
        copy(bar.command + "\n", success: Text.workshopCommandCopied(bar.id))
    }

    private func workshopImportCollection() async {
        guard let bar = workshopPage?.bar, bar.canImportCollection else {
            fail(Text.workshopNothingToAdd)
            return
        }
        await importCollection(bar.id)
    }
}
