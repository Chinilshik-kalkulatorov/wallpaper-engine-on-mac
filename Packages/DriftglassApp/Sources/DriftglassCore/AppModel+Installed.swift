import Foundation
import LibraryKit

// Increment 11, round 2: the tab «Установлено» as Wallpaper Engine has it. The filter column
// with its groups and the counter «Фильтры (N из M)», six orders with a direction, pages of 50,
// 100 or 200 wallpapers and three tile sizes. The state is Wallpaper Engine's own object
// (`browser.filterinfo.installed` of the library), stored one second after the last change and
// before the window closes; the filtering and the orders are LibraryKit's `installedListing`.

/// What the tab «Установлено» is narrowed to and how it is ordered and paged.
public struct InstalledTabState: Sendable, Equatable {
    public var filter = InstalledFilter()
    /// The page that is shown, from 1.
    public var page = 1
    public var perPage = InstalledPageSize.standard
    public var tileSize = TileSize.medium
    /// «Фильтры»: the column is shown.
    public var panelShown = false
    /// N and M of «Фильтры (N из M)».
    public var filteredCount = 0
    public var totalCount = 0
    public var pageCount = 1
    /// How many wallpapers have a score: the order «Рейтинг» is offered only when one has.
    public var ratedCount = 0
    /// The filter column, the search field or «Избранные» hide something.
    public var isFiltering = false
    /// The Workshop's score of the wallpapers of the page that have one.
    public var starRatings: [String: Double] = [:]

    public init() {}

    mutating func take(_ info: InstalledPageInfo) {
        filteredCount = info.filteredCount
        totalCount = info.totalCount
        page = info.page
        pageCount = max(1, info.pageCount)
        ratedCount = info.ratedCount
        // The search field and «Избранные» count as filtering too: they are part of N.
        isFiltering = info.isFiltering || info.filteredCount != info.totalCount
        starRatings = info.starRatings
    }

    /// A reading of the kind the window had before round 2: one page that holds everything.
    mutating func takeLegacy(shown: Int, total: Int) {
        filteredCount = shown
        totalCount = total
        page = 1
        pageCount = 1
        isFiltering = shown != total
        starRatings = [:]
    }
}

/// The filter column of «Установлено» in Wallpaper Engine's order, with the boxes of each group.
public struct InstalledFilterPanel: Sendable, Equatable {
    public struct Box: Sendable, Equatable {
        public var tag: String
        public var title: String
        public var on: Bool
    }

    public struct Section: Sendable, Equatable {
        /// The group's name (`InstalledFilter.Group`), or `showonly` for «Показать только».
        public var group: String
        public var title: String
        /// The name of a part of «Разрешение»; nil for a whole group.
        public var subtitle: String?
        public var boxes: [Box]
        /// «Все» / «Ничего».
        public var hasAllNone: Bool
    }

    public static let showOnlyGroup = "showonly"
    /// «Избранные» of «Показать только»: not a tag of Wallpaper Engine's object, and not stored.
    public static let favouritesTag = "Favourites"

    public var sections: [Section]

    public init(_ filter: InstalledFilter, favouritesOnly: Bool) {
        func boxes(_ group: InstalledFilter.Group, _ names: [String]) -> [Box] {
            names.map { Box(tag: $0, title: Text.installedTag($0, group: group.rawValue), on: filter.isOn(group, $0)) }
        }
        func whole(_ group: InstalledFilter.Group, _ title: String, allNone: Bool = false) -> Section {
            Section(group: group.rawValue, title: title, subtitle: nil, boxes: boxes(group, group.names), hasAllNone: allNone)
        }
        var sections: [Section] = []
        // «Показать только»: Рекомендованные, Избранные, Реагирующие на звук, Настраиваемые.
        var only = [Box(tag: "Approved", title: Text.workshopTag("Approved"), on: filter.utilitytags["Approved"] == 1),
                    Box(tag: Self.favouritesTag, title: Text.filterMyFavourites, on: favouritesOnly)]
        for name in InstalledFilter.utilityNames where name != "Approved" {
            let title = name == "Audio responsive" ? Text.filterAudioResponsive : Text.workshopTag(name)
            only.append(Box(tag: name, title: title, on: filter.utilitytags[name] == 1))
        }
        sections.append(Section(group: Self.showOnlyGroup, title: Text.filterShowOnly, subtitle: nil, boxes: only, hasAllNone: false))
        sections.append(whole(.typetags, Text.filterType))
        sections.append(whole(.categorytags, Text.filterCategory))
        sections.append(whole(.ratingtags, Text.filterRating))
        let resolutions = InstalledFilter.Group.resolutiontags.names
        // 1.1.1 touch-up: wallpapers for a portrait display are hidden, so are their boxes.
        for part in WorkshopFilterPanel.resolutionParts where part.title != Text.resolutionPortrait {
            let tags = Array(resolutions[min(part.range.lowerBound, resolutions.count)..<min(part.range.upperBound, resolutions.count)])
            guard !tags.isEmpty else { continue }
            sections.append(Section(group: InstalledFilter.Group.resolutiontags.rawValue, title: Text.filterResolution, subtitle: part.title,
                                    boxes: boxes(.resolutiontags, tags), hasAllNone: true))
        }
        sections.append(whole(.sourcetags, Text.filterSource))
        sections.append(whole(.tags, Text.filterTags, allNone: true))
        // Our own group stays as its own: «Загруженные / Не загруженные».
        sections.append(whole(.presencetags, Text.filterPresence))
        self.sections = sections
    }
}

/// One entry of the order pop-up of «Установлено».
public struct InstalledSortChoice: Sendable, Equatable {
    public var name: String
    public var title: String
    /// False for «Рейтинг» while no wallpaper has a score.
    public var enabled: Bool
    public var tip: String?
}

extension AppModel {
    // MARK: - What the window shows

    /// True while a narrowing of before round 2 is set (a kind, the presence, a rating or
    /// another order of `LibraryFilter`): only older callers set one, and the grid is then read
    /// the way it was read before.
    var usesLegacyFilter: Bool {
        filter.kind != nil || filter.presence != .all || filter.rating != nil || filter.sort != .title
    }

    public var installedFilterPanel: InstalledFilterPanel {
        InstalledFilterPanel(installed.filter, favouritesOnly: filter.favouritesOnly)
    }

    /// «Фильтры», or «Фильтры (N из M)» while something is hidden.
    /// 1.1.1 touch-up: the button says «Фильтры» only; what is hidden is its tip.
    public var installedFilterButtonTitle: String { Text.filtersButton }
    public var installedFilterButtonTip: String {
        installed.isFiltering ? Text.installedFiltersCounted(shown: installed.filteredCount, total: installed.totalCount) : Text.filtersButton
    }

    /// The six orders. «Рейтинг» only where a score is known.
    public var installedSortChoices: [InstalledSortChoice] {
        InstalledFilter.Sort.allCases.map { sort in
            let rated = sort != .rating || installed.ratedCount > 0
            return InstalledSortChoice(name: sort.rawValue, title: Text.installedSortName(sort.rawValue), enabled: rated,
                                       tip: rated ? nil : Text.installedRatingUnknown)
        }
    }

    /// The stars of a tile, when the Workshop's score of the wallpaper is known.
    public func starRating(of key: String) -> Double? { installed.starRatings[key] }

    // MARK: - Actions

    /// Reads the stored state at the start. «Показать только» is forgotten, as Wallpaper Engine
    /// forgets it at every start.
    func loadInstalledState() async {
        guard !frozenForRemoval else { return }
        guard case .success(let state) = await library.run({ try $0.installedState(forgetShowOnly: true) }) else { return }
        installed.filter = state.filter
        installed.tileSize = state.tileSize
        installed.perPage = state.perPage
        installed.page = 1
    }

    func executeInstalled(_ action: Action) async {
        switch action {
        case .installedToggleFilterPanel:
            // 1.1.0: remembered in `window.panels`.
            setPanel(.installedLeft, shown: !installed.panelShown)
        case .installedFilterBox(let group, let tag, let on):
            guard let group = InstalledFilter.Group(rawValue: group), group.names.contains(tag) else { return }
            installed.filter[group][tag] = on
            await installedFilterChanged()
        case .installedFilterAll(let group, let tags, let on):
            guard let group = InstalledFilter.Group(rawValue: group) else { return }
            for tag in tags where group.names.contains(tag) { installed.filter[group][tag] = on }
            await installedFilterChanged()
        case .installedShowOnly(let tag, let on):
            if tag == InstalledFilterPanel.favouritesTag {
                // A filter of the moment, as in Wallpaper Engine: not part of the stored state.
                guard filter.favouritesOnly != on else { return }
                filter.favouritesOnly = on
                installed.page = 1
                changed()
                await reloadLibrary(report: false)
                return
            }
            guard InstalledFilter.utilityNames.contains(tag) else { return }
            installed.filter.utilitytags[tag] = on ? 1 : 0
            await installedFilterChanged()
        case .installedResetFilters:
            // Everything shown again and the order back to the name, as «Сбросить фильтры» does.
            var reset = installed.filter.resettingFilters().clearingUtilityTags()
            reset.sort = .name
            reset.descending = false
            installed.filter = reset
            filter.favouritesOnly = false
            await installedFilterChanged()
        case .installedSort(let name):
            guard let sort = InstalledFilter.Sort(rawValue: name), sort != .rating || installed.ratedCount > 0 else { return }
            installed.filter.sort = sort
            await installedFilterChanged()
        case .installedDescending(let on):
            installed.filter.descending = on
            await installedFilterChanged()
        case .installedPage(let page):
            let wanted = min(max(page, 1), max(1, installed.pageCount))
            guard wanted != installed.page else { return }
            installed.page = wanted
            changed()
            await reloadLibrary(report: false)
        case .installedTileSize(let name):
            guard let size = TileSize(rawValue: name), size != installed.tileSize else { return }
            installed.tileSize = size
            changed()
            if case .failure(let failure) = await library.run({ try $0.saveTileSize(size) }) { fail(Text.settingsNotSaved(Text.failure(failure))) }
        case .installedPerPage(let count):
            guard InstalledPageSize.choices.contains(count), count != installed.perPage else { return }
            installed.perPage = count
            installed.page = 1
            changed()
            if case .failure(let failure) = await library.run({ try $0.saveResultsPerPage(count) }) { fail(Text.settingsNotSaved(Text.failure(failure))) }
            await reloadLibrary(report: false)
        default:
            break
        }
    }

    /// After every change of a box or of the order: the list from its first page at once, and
    /// the state stored one second after the last change.
    private func installedFilterChanged() async {
        installed.page = 1
        installedFilterUnsaved = true
        changed()
        installedSaveGeneration += 1
        let generation = installedSaveGeneration
        let delay = workshopSaveDelay
        let save = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(0, delay) * 1_000_000_000))
            guard let self, generation == self.installedSaveGeneration else { return }
            await self.saveInstalledFilterNow()
        }
        pending.append(save)
        await reloadLibrary(report: false)
    }

    /// Stores the state when it changed since it was stored last. The window calls it before it
    /// closes, so a change of the last second is not lost.
    public func saveInstalledFilterNow() async {
        guard installedFilterUnsaved, !frozenForRemoval else { return }
        installedFilterUnsaved = false
        let stored = installed.filter
        if case .failure(let failure) = await library.run({ try $0.saveInstalledFilter(stored) }) {
            installedFilterUnsaved = true
            fail(Text.installedFilterNotSaved(Text.failure(failure)))
        }
    }
}
