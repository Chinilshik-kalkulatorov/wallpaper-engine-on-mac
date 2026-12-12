import Foundation
import LibraryKit

// The tab «Мастерская» as a native grid (increment 11, round 1, stage B): plain values the window
// draws. What it shows comes from Steam's public pages through LibraryKit's `WorkshopCatalog`
// (signed out, one request per page of tiles and one per selected file); nothing is downloaded
// here, the Steam client does that.

/// Why the grid shows no tiles.
public enum WorkshopFailure: Sendable, Equatable {
    /// «Серверы Мастерской Steam недоступны» with «Перезагрузка».
    case unavailable(String)
    /// «Steam изменил формат страницы Мастерской» with «Показать страницы Steam здесь».
    case formatChanged(String)
    /// Anything else (a refused request, a sign-in redirect), in the catalogue's words.
    case other(String)

    public var text: String {
        switch self {
        case .unavailable(let text), .formatChanged(let text), .other(let text): return text
        }
    }

    public init(_ error: any Error) {
        guard let error = error as? WorkshopCatalogError else {
            self = .other(Text.workshopGridFailed(DisplayText.clean("\(error)", limit: 300)))
            return
        }
        switch error {
        case .formatChanged(let detail): self = .formatChanged(Text.workshopFailure(error.russianText, detail: detail))
        case .unavailable(let detail): self = .unavailable(Text.workshopFailure(error.russianText, detail: detail))
        default: self = .other(Text.workshopFailure(error.russianText, detail: error.detail))
        }
    }
}

/// One tile of the grid: what Steam says about the file and where the library stands towards it.
public struct WorkshopTile: Sendable, Equatable, Identifiable {
    public var item: WorkshopBrowseItem
    public var mark: WorkshopMark
    /// Round 3: a file of an author he blocked, shown (dimmed) after a click on the stub tile.
    public var blockedAuthor = false

    public init(item: WorkshopBrowseItem, mark: WorkshopMark = WorkshopMark(), blockedAuthor: Bool = false) {
        self.item = item
        self.mark = mark
        self.blockedAuthor = blockedAuthor
    }

    public var id: String { item.workshopID }

    /// 1.1.0: what the client says while it fetches the file after a one-click subscription
    /// (`AppModel.workshopProgress`); nil otherwise.
    public var progress: WorkshopDownloadProgress?
    /// 1.1.0: subscribed here in one click, and the library still waits for the file: the
    /// subscription is made, so the tile never asks for a click in Steam.
    public var oneClick = false

    /// 1.1.0: a tile that stands in while the page is on its way (no file behind it).
    public var isPlaceholder: Bool { item.workshopID.hasPrefix(WorkshopTile.placeholderPrefix) }
    public static let placeholderPrefix = "placeholder-"
    /// A page of Steam has 30 files.
    public static let placeholderCount = 30

    public static func placeholder(_ index: Int) -> WorkshopTile {
        WorkshopTile(item: WorkshopBrowseItem(workshopID: placeholderPrefix + String(index), title: ""))
    }

    /// The words on the tile while the library waits for the file (with the ring), or nil.
    /// 1.1.0: with the share the client states for a one-click subscription.
    public var jobText: String? {
        guard let job = mark.job else { return nil }
        if let progress, job.state != .failed, job.state != .done, let words = progress.text { return words }
        if oneClick, job.state == .pendingSubscribe { return Text.oneClickSubscribed }
        return Text.downloadState(job)
    }
    /// The ring turns while Steam is expected to do something by itself.
    public var showsRing: Bool {
        guard let job = mark.job else { return false }
        return job.state != .failed
    }
    /// The reason across the tile when the job failed or Steam refuses the file.
    public var errorText: String? {
        if let job = mark.job, job.state == .failed { return Text.downloadState(job) }
        if mark.noAccess { return DownloadJob.accessDeniedText }
        return nil
    }

    /// What the first button of the details does for this tile.
    public enum Step: Sendable, Equatable {
        case subscribe
        case cancelDownload
        case unsubscribe
    }

    public var step: Step {
        // After his own «Отписаться» he may change his mind until the client drops the file.
        if mark.subscription == .pendingUnsubscribe { return .subscribe }
        // The library waits for a file that is not here: the wait can be ended.
        if mark.job != nil, !mark.installed { return .cancelDownload }
        switch mark.subscription {
        case .subscribed?, .pendingSubscribe?: return .unsubscribe
        default: return .subscribe
        }
    }
}

/// The details of the selected tile.
public enum WorkshopDetailsState: Sendable, Equatable {
    /// The item page is on its way; the tile's own values are shown meanwhile.
    case loading
    case loaded(WorkshopItemDetails)
    case failed(String)

    public var details: WorkshopItemDetails? {
        if case .loaded(let details) = self { return details }
        return nil
    }
}

/// The age question («Возрастной рейтинг»): asked before the first box of 12+ or 18+ is switched
/// on. Only the answer's outcome is stored (`browser.agegateconfirmed`), never the date.
public struct AgeQuestion: Sendable, Equatable {
    public var tag: String

    /// Whole years between a birth date and a day, as a calendar counts them.
    public static func age(birthYear: Int, month: Int, day: Int, on date: Date, calendar: Calendar = Calendar(identifier: .gregorian)) -> Int? {
        var components = DateComponents()
        components.year = birthYear
        components.month = month
        components.day = day
        guard (1...12).contains(month), (1...31).contains(day), birthYear > 1850, let birth = calendar.date(from: components), birth <= date else { return nil }
        return calendar.dateComponents([.year], from: birth, to: date).year
    }

    public static let minimumAge = 18
}

/// Everything the tab shows.
public struct WorkshopTabState: Sendable, Equatable {
    /// False until the stored filter was read (the first look at the tab).
    public var opened = false
    public var filter = WorkshopFilter.defaults
    public var ageGateConfirmed = false
    /// The search box as typed, at most 40 characters.
    public var searchText = ""
    public var exactPhrase = false
    /// The sort that was chosen before typing switched it to «Лидеры рейтинга»; restored when the
    /// box is cleared.
    public var sortBeforeSearch: String?
    public var page = 1
    public var loading = false
    public var result: WorkshopBrowsePage?
    public var failure: WorkshopFailure?
    public var tiles: [WorkshopTile] = []
    /// The selected tiles, by Workshop id, in the order they were selected.
    public var selection: [String] = []
    public var details: WorkshopDetailsState?
    /// The id `details` belongs to.
    public var detailsID: String?
    public var filterPanelShown = true
    /// «Показать страницы Steam здесь»: the web view of before stands in for the grid.
    public var showsSteamPages = false
    /// The box that waits for the birth date.
    public var ageQuestion: AgeQuestion?
    // Round 3 (AppModel+Related.swift).
    /// What the grid shows instead of the query of the filter panel, under a banner.
    public var related: WorkshopRelated?
    /// The paging of an author's files or of a collection (a browse page carries its own).
    public var relatedPaging: RelatedPaging?
    /// The collection the grid shows, for «Загрузить все».
    public var collection: WorkshopCollection?
    /// «Просмотреть всё от {author} (N)» for the selected file, once its author's count is known.
    public var authorCounts: [String: Int] = [:]
    /// «Просмотр (N) пресетов» for the selected file, once Steam said N.
    public var presetCounts: [String: Int] = [:]
    /// The authors he blocked.
    public var blocked: Set<String> = []
    /// The files of blocked authors among those Steam returned for the page.
    public var blockedTiles: [WorkshopTile] = []
    /// The stub tile was clicked: those files show, dimmed, after the others.
    public var showBlocked = false
    /// What a related view adds under the grid (files hidden by the age question, an author past
    /// 300 files, the files of a collection that could not be read).
    public var relatedNotes: [String] = []
    // 1.1.0: the fast Workshop.
    /// The page shown was held and is being asked of Steam again.
    public var revalidating = false
    /// Nothing of the asked page is held: placeholder tiles stand in until Steam answers.
    public var placeholders = false

    public init() {}

    /// «Точная фраза» is offered when the text has a space.
    public var offersExactPhrase: Bool { searchText.trimmingCharacters(in: .whitespaces).contains(" ") }

    /// The text that goes into the query.
    public var queryText: String { WorkshopQuery.searchText(searchText, exactPhrase: exactPhrase && offersExactPhrase) }

    public var query: WorkshopQuery { filter.query(page: page, searchText: queryText, ageGateConfirmed: ageGateConfirmed) }

    public func tile(_ id: String) -> WorkshopTile? { tiles.first { $0.id == id } ?? blockedTiles.first { $0.id == id } }

    public var selectedTile: WorkshopTile? { selection.count == 1 ? tile(selection[0]) : nil }

    /// What the centre of the tab says instead of tiles; nil while tiles show.
    public var emptyText: String? {
        if placeholders { return nil }
        if let failure { return failure.text }
        if result == nil, relatedPaging == nil { return loading ? Text.workshopGridLoading : nil }
        if tiles.isEmpty, blockedTiles.isEmpty { return WorkshopBrowsePage.emptyText }
        return nil
    }

    /// The page, the number of pages and the number of files the header and the pager show.
    public var shownPaging: RelatedPaging? {
        if let relatedPaging { return relatedPaging }
        return result.map { RelatedPaging(page: $0.currentPage, totalPages: max(1, $0.totalPages), totalCount: $0.totalCount) }
    }

    /// «Заблокированных обоев: N. Нажмите чтобы увидеть их.» while files of blocked authors are
    /// hidden; nil otherwise.
    public var blockedStub: String? {
        blockedTiles.isEmpty || showBlocked ? nil : Text.blockedStub(count: blockedTiles.count)
    }

    /// The tiles the grid draws: the shown ones, and after them those of blocked authors once the
    /// stub was clicked. 1.1.0: while nothing of the asked page is held, 30 placeholders.
    public var drawnTiles: [WorkshopTile] {
        if placeholders { return (0..<WorkshopTile.placeholderCount).map(WorkshopTile.placeholder) }
        return showBlocked ? tiles + blockedTiles : tiles
    }

    /// The line under the grid: the parameters Steam ignored, and on the last page that Steam
    /// serves 1000 pages of a query.
    public var notes: [String] {
        guard let result else { return relatedPaging == nil ? [] : relatedNotes }
        var notes = result.ignoredParameters.map(\.russianText) + (related == nil ? [] : relatedNotes)
        if result.reachesSteamLimit, result.currentPage >= result.totalPages { notes.append(WorkshopBrowsePage.steamLimitText) }
        return notes
    }
}

/// The pager under the grid: « 1 2 … N » with the current page ±4, the first and the last; a gap
/// is the «…» that asks for a number.
public enum WorkshopPager {
    public enum Entry: Sendable, Equatable {
        case page(Int)
        case gap
    }

    public static let reach = 4

    public static func entries(current: Int, total: Int) -> [Entry] {
        guard total > 1 else { return total == 1 ? [.page(1)] : [] }
        let current = min(max(current, 1), total)
        var pages = Set([1, total])
        for page in max(1, current - reach)...min(total, current + reach) { pages.insert(page) }
        var entries: [Entry] = []
        var last = 0
        for page in pages.sorted() {
            if page - last > 1 { entries.append(.gap) }
            entries.append(.page(page))
            last = page
        }
        return entries
    }

    /// What was typed into «…»: a page number brought into the range, or nil for anything else.
    public static func page(typed: String, total: Int) -> Int? {
        guard let number = Int(typed.trimmingCharacters(in: .whitespaces)), total >= 1 else { return nil }
        return min(max(number, 1), total)
    }
}

/// The groups of the filter panel in Wallpaper Engine's order, with the boxes of each.
public struct WorkshopFilterPanel: Sendable, Equatable {
    public struct Box: Sendable, Equatable {
        public var tag: String
        public var title: String
        public var on: Bool
    }

    public struct Section: Sendable, Equatable {
        public var group: WorkshopFilter.Group
        public var title: String
        /// Nil for the whole group; the name of a part of «Разрешение» otherwise.
        public var subtitle: String?
        public var boxes: [Box]
        /// «Все» / «Ничего».
        public var hasAllNone: Bool
    }

    public var sections: [Section]
    /// «(Отфильтровано)».
    public var isFiltered: Bool

    /// The parts of «Разрешение» by their places in Wallpaper Engine's list: wide, ultrawide, two
    /// displays, three, portrait, and the two that stand alone.
    static let resolutionParts: [(title: String, range: Range<Int>)] = [
        (Text.resolutionWide, 0..<6), (Text.resolutionUltrawide, 6..<9), (Text.resolutionDual, 9..<13), (Text.resolutionTriple, 13..<18),
        (Text.resolutionPortrait, 18..<23), (Text.resolutionOther, 23..<25),
    ]

    /// «Неопределенный жанр»: off by default in this tab, and left off by «Все».
    public static let unspecifiedGenre = "Unspecified"

    /// `ageGateConfirmed`: whether the age question was answered. Until it is, the query leaves
    /// 12+ and 18+ out whatever the stored boxes say (a state the Windows transfer can bring), so
    /// those two boxes show off: a ticked box must mean that such wallpapers are asked for.
    public init(_ filter: WorkshopFilter, ageGateConfirmed: Bool = true) {
        func boxes(_ group: WorkshopFilter.Group, _ tags: [String]) -> [Box] {
            tags.map { tag in
                let gated = group == .rating && WorkshopFilter.gatedRatings.contains(tag) && !ageGateConfirmed
                return Box(tag: tag, title: Text.workshopTag(tag), on: filter.isOn(tag, in: group) && !gated)
            }
        }
        var sections: [Section] = []
        sections.append(Section(group: .utility, title: Text.filterShowOnly, subtitle: nil, boxes: boxes(.utility, filter.tags(of: .utility)), hasAllNone: false))
        // Windows programs are never asked for, so their box decides nothing and is not shown.
        sections.append(Section(group: .type, title: Text.filterType, subtitle: nil,
                                boxes: boxes(.type, filter.tags(of: .type).filter { !WorkshopFilter.alwaysExcluded.contains($0) }), hasAllNone: false))
        sections.append(Section(group: .category, title: Text.filterCategory, subtitle: nil,
                                boxes: boxes(.category, filter.tags(of: .category).filter { !WorkshopFilter.alwaysExcluded.contains($0) }), hasAllNone: false))
        sections.append(Section(group: .rating, title: Text.filterRating, subtitle: nil, boxes: boxes(.rating, filter.tags(of: .rating)), hasAllNone: false))
        let resolutions = filter.tags(of: .resolution)
        // 1.1.1 touch-up: the Workshop is never asked for portrait wallpapers; no boxes for them.
        for part in WorkshopFilterPanel.resolutionParts where part.title != Text.resolutionPortrait {
            let tags = Array(resolutions[min(part.range.lowerBound, resolutions.count)..<min(part.range.upperBound, resolutions.count)])
            guard !tags.isEmpty else { continue }
            sections.append(Section(group: .resolution, title: Text.filterResolution, subtitle: part.title, boxes: boxes(.resolution, tags), hasAllNone: true))
        }
        if resolutions.count > 25 {
            sections.append(Section(group: .resolution, title: Text.filterResolution, subtitle: Text.resolutionOther,
                                    boxes: boxes(.resolution, Array(resolutions[25...])), hasAllNone: true))
        }
        sections.append(Section(group: .genre, title: Text.filterTags, subtitle: nil, boxes: boxes(.genre, filter.tags(of: .genre)), hasAllNone: true))
        self.sections = sections
        isFiltered = filter.isFiltered
    }
}

/// The lines of the details of a Workshop file that is not in the library.
public struct WorkshopDetailsView: Sendable, Equatable {
    public var id: String
    public var title: String
    public var author: String?
    /// «Сцена · 12,3 МБ».
    public var kindAndSize: String
    public var tags: [String]
    /// «★★★★☆ (1 234)», or that it is not rated yet.
    public var rating: String
    public var subscribers: String?
    public var dates: String?
    public var description: String
    /// For a preset: the wallpaper it needs.
    public var required: String?
    public var note: String?
    /// The full picture (shown on selection); the tile's small one until it arrives.
    public var previewAddress: String?
    public var thumbnailAddress: String?
    public var step: WorkshopTile.Step
    public var stepTitle: String
    public var isFavourite: Bool
    public var statusText: String?
    // Round 3: related wallpapers (AppModel+Related.swift).
    /// «Просмотр (N) пресетов» and the wallpaper whose presets it shows; nil for a file that has none to offer.
    public var presetsButton: String?
    public var presetsOf: String?
    /// «Просмотреть всё от {author} (N)» and the author's public Steam id.
    public var authorButton: String?
    public var authorID: String?
    public var authorName: String?
    /// «Заблок. {author}» or «Разблок. {author}».
    public var blockButton: String?
    public var authorBlocked = false

    public init(tile: WorkshopTile, state: WorkshopDetailsState?) {
        let details = state?.details
        id = tile.id
        let shownTitle = DisplayText.clean(details?.title ?? tile.item.title)
        title = shownTitle.isEmpty ? Text.untitledWorkshopItem(tile.id) : shownTitle
        author = (details?.authorName ?? tile.item.authorName).map { DisplayText.clean($0, limit: 80) }.flatMap { $0.isEmpty ? nil : $0 }
        let kind = ItemKind(name: details?.kind ?? tile.item.kind ?? "")
        kindAndSize = Text.workshopKindSize(kind, size: details?.fileSize ?? tile.item.fileSize)
        let hidden: Set<String> = ["Wallpaper", "Approved", "Scene", "Video", "Web", "Application", "Everyone", "Questionable", "Mature"]
        var shownTags: [String] = []
        if (details?.isApproved ?? tile.item.isApproved) { shownTags.append(Text.workshopTag("Approved")) }
        if let rating = details?.contentRating ?? tile.item.contentRating { shownTags.append(Text.workshopTag(rating)) }
        shownTags += (details?.tags ?? tile.item.tags).filter { !hidden.contains($0) }.map { Text.workshopTag(DisplayText.clean($0, limit: 40)) }
        tags = shownTags
        rating = Text.workshopStars(details?.ratingStars ?? tile.item.stars, count: details?.ratingCount ?? tile.item.totalVotes)
        subscribers = (details?.subscriptions ?? tile.item.subscriptions).map(Text.workshopSubscribers)
        dates = Text.workshopDates(created: details?.timeCreated ?? tile.item.timeCreated, updated: details?.timeUpdated ?? tile.item.timeUpdated)
        description = DisplayText.multiline(details?.descriptionText ?? tile.item.shortDescription, limit: 4000)
        required = details?.requiredItems.first.map { Text.workshopRequires(DisplayText.clean($0.title), id: $0.workshopID) }
        switch state {
        case .failed(let why)?: note = why
        case .loading?: note = Text.workshopDetailsLoading
        case .loaded(let loaded)?: note = loaded.pageProblem == nil ? nil : Text.workshopDetailsFromAPI
        case nil: note = nil
        }
        previewAddress = details?.previewURL ?? tile.item.previewURL
        thumbnailAddress = tile.item.thumbnailURL
        step = tile.step
        stepTitle = Text.workshopStepTitle(tile.step)
        isFavourite = tile.mark.favourite
        statusText = tile.errorText ?? tile.jobText ?? (tile.mark.installed ? Text.workshopInstalled : (tile.mark.subscription == .unsubscribed ? SubscriptionRecord.unsubscribedInSteamText : nil))
    }
}

extension DisplayText {
    /// A text of several lines made safe to show: every line cleaned, empty runs collapsed, the
    /// whole cut at `limit` characters.
    public static func multiline(_ text: String, limit: Int) -> String {
        var lines: [String] = []
        var lastEmpty = true
        for raw in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let line = clean(String(raw), limit: 600)
            if line.isEmpty {
                if !lastEmpty { lines.append("") }
                lastEmpty = true
            } else {
                lines.append(line)
                lastEmpty = false
            }
        }
        while lines.last == "" { lines.removeLast() }
        var joined = lines.joined(separator: "\n")
        if joined.count > limit { joined = String(joined.prefix(max(1, limit) - 1)) + "…" }
        return joined
    }
}
