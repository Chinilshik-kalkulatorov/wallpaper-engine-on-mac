import Foundation

// What the Workshop tab asks for: the sort, the filter boxes and the browse address
// (increment 11 contract, round 1, "LibraryKit"). The sort names and the filter state are
// Wallpaper Engine's own (`general.browser.filterinfo.workshop` of its config.json), so a state
// carried over from Windows means the same here.

/// The sort orders of the Workshop tab that Steam's public browse page can serve.
public enum WorkshopSort: String, Codable, Sendable, CaseIterable {
    case topRated = "top_rated"
    case trendYear = "trend_year"
    case trendMonth = "trend_month"
    case trendWeek = "trend_week"
    case trendToday = "trend_today"
    case mostRecent = "most_recent"
    case subscriptions = "subscriptions"
    /// Ours: «Недавно обновлено». Wallpaper Engine has no such entry.
    case lastUpdated = "last_updated"

    /// The value of `browsesort` in the address.
    public var browseSort: String {
        switch self {
        case .topRated: return "toprated"
        case .trendYear, .trendMonth, .trendWeek, .trendToday: return "trend"
        case .mostRecent: return "mostrecent"
        case .subscriptions: return "totaluniquesubscribers"
        case .lastUpdated: return "lastupdated"
        }
    }

    /// The value of `days` in the address; only the trend sorts have one.
    public var days: Int? {
        switch self {
        case .trendYear: return 365
        case .trendMonth: return 30
        case .trendWeek: return 7
        case .trendToday: return 1
        default: return nil
        }
    }

    /// The label of the Russian interface of Wallpaper Engine 2.8.42.
    public var title: String {
        switch self {
        case .topRated: return "Лидеры рейтинга"
        case .trendYear: return "Популярные (Год)"
        case .trendMonth: return "Популярные (Месяц)"
        case .trendWeek: return "Популярные (Неделя)"
        case .trendToday: return "Популярные (Сегодня)"
        case .mostRecent: return "Недавно добавленные"
        case .subscriptions: return "Больше всего подписчиков"
        case .lastUpdated: return "Недавно обновлено"
        }
    }

    /// One entry of the sort pop-up. `sort` is nil for an order only Steam itself can serve
    /// (it needs the account or has no public sort); the window shows it disabled, «только в Steam».
    public struct MenuEntry: Sendable, Equatable {
        public var name: String
        public var title: String
        public var sort: WorkshopSort?
    }

    /// The pop-up in Wallpaper Engine's order, with «Недавно обновлено» after «Недавно добавленные».
    public static let menu: [MenuEntry] = [
        MenuEntry(name: "top_rated", title: WorkshopSort.topRated.title, sort: .topRated),
        MenuEntry(name: "trend_year", title: WorkshopSort.trendYear.title, sort: .trendYear),
        MenuEntry(name: "trend_month", title: WorkshopSort.trendMonth.title, sort: .trendMonth),
        MenuEntry(name: "trend_week", title: WorkshopSort.trendWeek.title, sort: .trendWeek),
        MenuEntry(name: "trend_today", title: WorkshopSort.trendToday.title, sort: .trendToday),
        MenuEntry(name: "most_recent", title: WorkshopSort.mostRecent.title, sort: .mostRecent),
        MenuEntry(name: "last_updated", title: WorkshopSort.lastUpdated.title, sort: .lastUpdated),
        MenuEntry(name: "most_up_votes", title: "Больше всего оценок", sort: nil),
        MenuEntry(name: "subscriptions", title: WorkshopSort.subscriptions.title, sort: .subscriptions),
        MenuEntry(name: "my_favorites", title: "Избранные", sort: nil),
        MenuEntry(name: "voted_up", title: "Оценённые", sort: nil),
        MenuEntry(name: "friends_favorites", title: "Избранное друзей", sort: nil),
        MenuEntry(name: "friends_created", title: "Создано друзьями", sort: nil),
        MenuEntry(name: "followers_created", title: "Создано теми, на кого вы подписаны", sort: nil),
    ]

    public static let steamOnlyText = "только в Steam"
}

/// One query of the browse page.
public struct WorkshopQuery: Codable, Sendable, Equatable, Hashable {
    public enum Section: String, Codable, Sendable {
        case items = "readytouseitems"
        case collections
    }

    public static let pageSize = 30
    /// Steam serves 1000 pages of a query and no more.
    public static let maximumPage = 1000
    public static let maximumSearchCharacters = 40

    public var sort: WorkshopSort
    /// 1 to 1000; anything else is brought into that range by `address`.
    public var page: Int
    public var searchText: String
    public var requiredTags: [String]
    public var excludedTags: [String]
    public var section: Section
    /// Only the presets (and other children) of this Workshop file.
    public var childOf: String?
    /// Only files created from this moment on (seconds since 1970).
    public var createdFrom: Int64?
    /// Only files created up to this moment.
    public var createdUntil: Int64?
    /// For a trend sort only: the days of the trend instead of the sort's own (1, 7, 30, 90 or
    /// 365; round 3, «Популярные обои в жанре X» asks for 90). Nil: the sort's own days.
    public var trendDays: Int?

    /// The values of `days` Steam takes (confirmed on 2026-12-02, 90 again on 2026-12-08).
    public static let trendDayChoices = [1, 7, 30, 90, 365]

    public init(sort: WorkshopSort = .trendYear, page: Int = 1, searchText: String = "", requiredTags: [String] = [], excludedTags: [String] = [],
                section: Section = .items, childOf: String? = nil, createdFrom: Int64? = nil, createdUntil: Int64? = nil, trendDays: Int? = nil) {
        self.trendDays = trendDays
        self.sort = sort
        self.page = page
        self.searchText = searchText
        self.requiredTags = requiredTags
        self.excludedTags = excludedTags
        self.section = section
        self.childOf = childOf
        self.createdFrom = createdFrom
        self.createdUntil = createdUntil
    }

    /// The text of the search box as it goes into a query: trimmed, at most 40 characters, and
    /// with «Точная фраза» wrapped in quotes when it has a space.
    public static func searchText(_ typed: String, exactPhrase: Bool = false) -> String {
        var text = typed.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ").trimmingCharacters(in: .whitespaces)
        text = String(text.prefix(maximumSearchCharacters)).trimmingCharacters(in: .whitespaces)
        guard exactPhrase, text.contains(" ") else { return text }
        return "\"" + text.replacingOccurrences(of: "\"", with: "") + "\""
    }

    /// Never shown, whoever builds the query (the contract's filter map): Windows programs and
    /// the Asset category. The same two names as `WorkshopFilter.alwaysExcluded`.
    public static let alwaysExcludedTags = ["Application", "Asset"]

    /// The same query with the page inside 1...1000, the text trimmed, the child id normal and no
    /// tag named twice. For wallpapers (every section but collections) `Application` and `Asset`
    /// are excluded, first and once, and are never required: this holds for a query built by
    /// hand as much as for one made from the filter state, because every address and every
    /// request is made from the normalized query.
    public var normalized: WorkshopQuery {
        var copy = self
        copy.page = min(max(page, 1), WorkshopQuery.maximumPage)
        copy.searchText = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.childOf = childOf.flatMap { WorkshopID.normalize($0) }
        // Only a trend sort has days; an override Steam does not take is dropped.
        copy.trendDays = (sort.days != nil && trendDays.map { WorkshopQuery.trendDayChoices.contains($0) } == true && trendDays != sort.days) ? trendDays : nil
        copy.requiredTags = WorkshopQuery.unique(requiredTags)
        copy.excludedTags = WorkshopQuery.unique(excludedTags)
        if section != .collections {
            let fixed = WorkshopQuery.alwaysExcludedTags
            copy.requiredTags.removeAll { fixed.contains($0) }
            copy.excludedTags = fixed + copy.excludedTags.filter { !fixed.contains($0) }
        }
        return copy
    }

    /// The excluded tags the address sends (and Steam echoes): the query's own, then, for files
    /// (every query but one of collections), the portrait resolutions (1.1.1 touch-up, the owner's
    /// word: no wallpaper for a portrait display is ever asked for). Of a normalized query.
    public var sentExcludedTags: [String] {
        let query = normalized
        guard query.section == .items else { return query.excludedTags }
        return query.excludedTags + WorkshopFilterDefaults.portraitResolutions.filter { !query.excludedTags.contains($0) }
    }

    static func unique(_ tags: [String]) -> [String] {
        var seen: Set<String> = []
        return tags.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && $0.utf8.count <= 96 && seen.insert($0).inserted }
    }

    static func encode(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
    }

    /// The pairs of the address, in the contract's order: appid, section, browsesort, days (a trend
    /// sort only), p, searchtext (when there is text), requiredtags[], excludedtags[], then the
    /// two optional limits, then the language.
    public func parameters(language: String = "english") -> [(name: String, value: String)] {
        let query = normalized
        var pairs: [(name: String, value: String)] = [
            ("appid", SteamGate.appID),
            ("section", query.section.rawValue),
            ("browsesort", query.sort.browseSort),
        ]
        if let days = query.days { pairs.append(("days", String(days))) }
        pairs.append(("p", String(query.page)))
        if !query.searchText.isEmpty { pairs.append(("searchtext", query.searchText)) }
        for tag in query.requiredTags { pairs.append(("requiredtags[]", tag)) }
        for tag in query.sentExcludedTags { pairs.append(("excludedtags[]", tag)) }
        if let child = query.childOf { pairs.append(("childpublishedfileid", child)) }
        if let from = query.createdFrom { pairs.append(("created_date_range_filter_start", String(from))) }
        if let until = query.createdUntil { pairs.append(("created_date_range_filter_end", String(until))) }
        pairs.append(("l", language))
        return pairs
    }

    /// The value of `days` in the address: the override for a trend sort, else the sort's own;
    /// nil for every other sort.
    public var days: Int? {
        guard let own = sort.days else { return nil }
        if let trendDays, WorkshopQuery.trendDayChoices.contains(trendDays) { return trendDays }
        return own
    }

    /// `https://steamcommunity.com/workshop/browse/?appid=431960&section=…&browsesort=…&days=…&p=…
    /// &searchtext=…&requiredtags[]=…&excludedtags[]=…&l=english`, with the brackets and the values
    /// percent-encoded.
    public func address(base: String = "https://steamcommunity.com", language: String = "english") -> String {
        base + "/workshop/browse/?" + parameters(language: language).map { WorkshopQuery.encode($0.name) + "=" + WorkshopQuery.encode($0.value) }.joined(separator: "&")
    }
}

/// The filter state of the Workshop tab in Wallpaper Engine's shape (`WorkshopFilterDefaults.json`
/// is a fresh one). Keys this type does not know stay in the text untouched.
public struct WorkshopFilter: Sendable, Equatable {
    public enum Group: String, Sendable, CaseIterable {
        /// «Тип».
        case type = "typetags"
        /// «Обои» / «Пресет».
        case category = "categorytags"
        /// «Возрастной рейтинг».
        case rating = "ratingtags"
        /// «Метки».
        case genre = "tags"
        /// «Разрешение».
        case resolution = "resolutiontags"
        /// «Показать только».
        case utility = "utilitytags"

        /// The tags of the group in the order of Wallpaper Engine's panel.
        public var knownTags: [String] {
            switch self {
            case .type: return ["Scene", "Video", "Web", "Application"]
            case .category: return ["Wallpaper", "Preset"]
            case .rating: return ["Everyone", "Questionable", "Mature"]
            case .genre: return WorkshopFilterDefaults.genres
            case .resolution: return WorkshopFilterDefaults.resolutions
            case .utility: return ["Approved", "Audio responsive", "Customizable"]
            }
        }
    }

    /// Never shown in the Workshop tab, whatever the boxes say: Windows programs, and the Asset
    /// category.
    public static let alwaysExcluded = WorkshopQuery.alwaysExcludedTags
    /// The ratings that need the age question answered.
    public static let gatedRatings = ["Questionable", "Mature"]

    /// The value of `sort` as stored (it may be one only Steam can serve).
    public var sortName: String
    public private(set) var boxes: [Group: [String: Bool]]
    /// The JSON this state was read from; `json` writes the boxes and the sort back into it.
    private var original: String

    public static let defaults: WorkshopFilter = {
        // The defaults are written by this package; they always read.
        (try? WorkshopFilter(json: WorkshopFilterDefaults.json)) ?? WorkshopFilter(sortName: WorkshopSort.trendYear.rawValue, boxes: [:], original: "{}")
    }()

    private init(sortName: String, boxes: [Group: [String: Bool]], original: String) {
        self.sortName = sortName
        self.boxes = boxes
        self.original = original
    }

    static func truth(_ value: Any?) -> Bool? {
        if let number = value as? NSNumber { return number.doubleValue != 0 }
        if let text = value as? String { return ["true", "1", "yes"].contains(text.lowercased()) }
        return nil
    }

    /// Reads a state. A text that is not a JSON object is refused; a missing group is empty.
    public init(json: String) throws {
        guard let data = json.data(using: .utf8), let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw LibraryError.invalid("the filter state must be a JSON object")
        }
        var boxes: [Group: [String: Bool]] = [:]
        for group in Group.allCases {
            var values: [String: Bool] = [:]
            for (tag, value) in (object[group.rawValue] as? [String: Any]) ?? [:] {
                if let on = WorkshopFilter.truth(value) { values[tag] = on }
            }
            boxes[group] = values
        }
        self.init(sortName: (object["sort"] as? String) ?? WorkshopSort.trendYear.rawValue, boxes: boxes, original: json)
    }

    /// The state as JSON in Wallpaper Engine's shape, keys sorted, on one line.
    public var json: String {
        var object = ((try? JSONSerialization.jsonObject(with: Data(original.utf8))) as? [String: Any]) ?? [:]
        object["sort"] = sortName
        for group in Group.allCases {
            var values: [String: Any] = [:]
            for (tag, on) in boxes[group] ?? [:] { values[tag] = on }
            object[group.rawValue] = values
        }
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]) else { return original }
        return String(decoding: data, as: UTF8.self)
    }

    public static func == (left: WorkshopFilter, right: WorkshopFilter) -> Bool {
        left.sortName == right.sortName && left.boxes == right.boxes
    }

    /// The sort to ask Steam for: the stored one when the public page can serve it, else «Популярные (Год)».
    public var sort: WorkshopSort {
        get { WorkshopSort(rawValue: sortName) ?? .trendYear }
        set { sortName = newValue.rawValue }
    }

    /// The tags of a group in the panel's order: the known ones first, then any other the state holds.
    public func tags(of group: Group) -> [String] {
        let held = boxes[group] ?? [:]
        let known = group.knownTags
        return known + held.keys.filter { !known.contains($0) }.sorted()
    }

    /// Whether a box is checked. A tag the state does not hold counts as checked, except in
    /// «Показать только», where it counts as unchecked.
    public func isOn(_ tag: String, in group: Group) -> Bool {
        boxes[group]?[tag] ?? (group != .utility)
    }

    public mutating func set(_ tag: String, in group: Group, on: Bool) {
        boxes[group, default: [:]][tag] = on
    }

    /// «Все» / «Ничего» of a group.
    public mutating func setAll(in group: Group, on: Bool) {
        for tag in tags(of: group) { boxes[group, default: [:]][tag] = on }
    }

    /// «Сбросить фильтры»: the boxes of a fresh installation. The sort stays.
    public mutating func resetBoxes() {
        boxes = WorkshopFilter.defaults.boxes
    }

    /// The boxes differ from a fresh installation's: «(Отфильтровано)».
    public var isFiltered: Bool {
        for group in Group.allCases {
            // 1.1.1 touch-up (review fix): the hidden Portrait boxes make no filter.
            for tag in Set(tags(of: group)).union(WorkshopFilter.defaults.tags(of: group))
            where isOn(tag, in: group) != WorkshopFilter.defaults.isOn(tag, in: group) && !(group == .resolution && WorkshopFilterDefaults.isPortrait(tag)) {
                return true
            }
        }
        return false
    }

    /// «Показать только»: every checked box of Approved, Audio responsive, Customizable is a required tag.
    public func requiredTags() -> [String] {
        Group.utility.knownTags.filter { isOn($0, in: .utility) }
    }

    /// The excluded tags, by the contract's map: `Application` and `Asset` always; then every
    /// unchecked box of «Тип», the category, «Возрастной рейтинг», «Метки» and «Разрешение». A
    /// group with every box off adds nothing.
    ///
    /// `ageGateConfirmed` false additionally excludes Questionable and Mature whatever the boxes
    /// say, so that a state without the answered age question never lists them (with every rating
    /// box off the map alone would exclude none).
    public func excludedTags(ageGateConfirmed: Bool) -> [String] {
        var excluded = WorkshopFilter.alwaysExcluded
        for group in [Group.type, .category, .rating, .genre, .resolution] {
            let all = tags(of: group)
            // For «Тип» the box Application decides nothing: it is always excluded. The hidden
            // Portrait boxes decide nothing either (1.1.1 touch-up: those are never asked for).
            let deciding = all.filter { !WorkshopFilter.alwaysExcluded.contains($0) && !(group == .resolution && WorkshopFilterDefaults.isPortrait($0)) }
            guard deciding.contains(where: { isOn($0, in: group) }) else { continue }
            for tag in deciding where !isOn(tag, in: group) && !excluded.contains(tag) { excluded.append(tag) }
        }
        if !ageGateConfirmed {
            for tag in WorkshopFilter.gatedRatings where !excluded.contains(tag) { excluded.append(tag) }
        }
        return excluded
    }

    /// The query this state stands for.
    public func query(page: Int = 1, searchText: String = "", ageGateConfirmed: Bool) -> WorkshopQuery {
        WorkshopQuery(sort: sort, page: page, searchText: searchText, requiredTags: requiredTags(), excludedTags: excludedTags(ageGateConfirmed: ageGateConfirmed))
    }
}

extension LibraryStore {
    /// The stored filter state of the Workshop tab. A stored text that cannot be read gives the
    /// defaults (the text itself is left alone until something is saved).
    public func workshopFilter() throws -> WorkshopFilter {
        (try? WorkshopFilter(json: try workshopFilterInfo())) ?? WorkshopFilter.defaults
    }

    public func setWorkshopFilter(_ filter: WorkshopFilter) throws {
        try setWorkshopFilterInfo(filter.json)
    }

    /// The query of the Workshop tab as stored: the filter state plus the answered age question.
    public func workshopQuery(page: Int = 1, searchText: String = "") throws -> WorkshopQuery {
        try workshopFilter().query(page: page, searchText: searchText, ageGateConfirmed: try ageGateConfirmed())
    }
}
