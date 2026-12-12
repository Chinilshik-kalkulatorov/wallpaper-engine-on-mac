import Foundation
import LibraryKit

// Increment 11, round 3 of 1.0.0: the plain values the window draws for «Рекомендации», the
// related views of «Мастерская», the updates, the application rules, the hot keys, the profiles
// and the first-run wizard (docs/02-architecture.md, "Round 3: the rest of one to one", with the
// amendment of 2026-12-02). What they show comes from LibraryKit's schema 9 (its README, "Schema 9
// and round 3"); what the agent does with them, from the capabilities it lists.

// MARK: - «Рекомендации»

/// One row of «Рекомендации» as the window draws it.
public struct ExploreRowView: Sendable, Equatable, Identifiable {
    public var row: ExploreRow
    /// The tiles once Steam answered (at most 20), with where the library stands towards each.
    public var tiles: [WorkshopTile]
    public var loading: Bool
    public var failure: String?
    /// Nothing was asked yet (the row has not come into view).
    public var asked: Bool
    /// «Заблокированных обоев: N»: files of blocked authors left out of this row.
    public var hiddenByBlock: Int

    public var id: String { row.id }
    /// Wallpaper Engine leaves out a row that came back empty.
    public var isEmptyAfterAnswer: Bool { asked && !loading && failure == nil && tiles.isEmpty }
}

/// Everything the tab «Рекомендации» shows.
public struct ExploreTabState: Sendable, Equatable {
    public var opened = false
    /// «Подписки»: only the rows he follows and his own rows.
    public var followedOnly = false
    public var rows: [ExploreRow] = []
    public var contents: [String: ExploreRowContent] = [:]
    public var loading: Set<String> = []
    public var failures: [String: String] = [:]
    /// The marks of the tiles, by Workshop id.
    public var marks: [String: WorkshopMark] = [:]
    /// 1.1.0: what the client says about files subscribed in one click, and which ids those are
    /// (the same as on the tiles of «Мастерская»).
    public var progress: [String: WorkshopDownloadProgress] = [:]
    public var oneClick: Set<String> = []
    /// The selected tile and the row it is in; its details.
    public var selectionRow: String?
    public var selectionID: String?
    public var details: WorkshopDetailsState?
    public var failure: String?

    public init() {}

    /// The rows in the order shown, each with its tiles; a row that came back empty is left out.
    public var rowViews: [ExploreRowView] {
        rows.map { row in
            let content = contents[row.id]
            let tiles = (content?.items ?? []).map { tile($0) }
            return ExploreRowView(row: row, tiles: tiles, loading: loading.contains(row.id), failure: failures[row.id],
                                  asked: content != nil || failures[row.id] != nil || loading.contains(row.id),
                                  hiddenByBlock: content?.hiddenByBlock ?? 0)
        }.filter { !$0.isEmptyAfterAnswer }
    }

    /// Every file a row of the tab shows, for «Подписаться» and the heart.
    public var items: [WorkshopBrowseItem] { contents.values.flatMap(\.items) }

    public func tile(_ id: String) -> WorkshopTile? {
        guard let item = items.first(where: { $0.workshopID == id }) else { return nil }
        return tile(item)
    }

    private func tile(_ item: WorkshopBrowseItem) -> WorkshopTile {
        let id = item.workshopID
        var tile = WorkshopTile(item: item, mark: marks[id] ?? WorkshopMark())
        if !tile.mark.installed {
            tile.progress = progress[id]
            tile.oneClick = oneClick.contains(id)
        }
        return tile
    }
}

/// What «+» («Создать новый запрос») offers.
public struct ExploreNewRowChoices: Sendable, Equatable {
    public struct Category: Sendable, Equatable {
        public var name: String
        public var title: String
        /// The orders by `WorkshopSort` name and title; empty for a collection.
        public var sorts: [(name: String, title: String)]

        public static func == (left: Category, right: Category) -> Bool {
            left.name == right.name && left.title == right.title && left.sorts.map(\.name) == right.sorts.map(\.name)
        }
    }

    public var categories: [Category]

    public static var standard: ExploreNewRowChoices {
        ExploreNewRowChoices(categories: ExploreCustomRow.Category.allCases.map { category in
            Category(name: category.rawValue, title: category.title,
                     sorts: category.sorts.map { sort in (sort.rawValue, WorkshopSort.menu.first { $0.name == sort.rawValue }?.title ?? sort.rawValue) })
        })
    }
}

// MARK: - Related wallpapers in «Мастерская»

/// What the grid of «Мастерская» shows instead of the query of its filter panel, under a banner
/// with a close cross.
public enum WorkshopRelated: Sendable, Equatable {
    /// «Больше» of a row of «Рекомендации»: that row as a query.
    case query(WorkshopQuery, title: String)
    /// «Просмотр (N) пресетов» of a wallpaper.
    case presets(workshopID: String, title: String)
    /// «Просмотреть всё от {author} (N)».
    case author(steamID: String, name: String, sort: AuthorFilesSort)
    /// A collection as a grid, with «Загрузить все».
    case collection(id: String, title: String)

    /// The banner's words.
    public var banner: String {
        switch self {
        case .query(_, let title): return Text.exploreMoreBanner(title)
        case .presets(_, let title): return RelatedTexts.presetsBanner(title: DisplayText.clean(title, limit: 120))
        case .author(_, let name, _): return RelatedTexts.authorBanner(author: DisplayText.clean(name, limit: 80))
        case .collection(_, let title): return Text.collectionBanner(DisplayText.clean(title, limit: 120))
        }
    }

    public var isCollection: Bool {
        if case .collection = self { return true }
        return false
    }

    public var authorSort: AuthorFilesSort? {
        if case .author(_, _, let sort) = self { return sort }
        return nil
    }
}

/// The paging of a related view that is not a browse page (an author's files, a collection).
public struct RelatedPaging: Sendable, Equatable {
    public var page: Int
    public var totalPages: Int
    public var totalCount: Int
}

// MARK: - Updates

/// The marks «Обновление» and the last check (`checkUpdates`, «Сверить подписки со Steam»).
public struct UpdatesState: Sendable, Equatable {
    /// By item key.
    public var marks: [String: UpdateMark] = [:]
    public var checking = false
    public var lastCheck: UpdateCheckReport?
    /// Seconds since 1970 of the last check that reached the Workshop.
    public var checkedAt: Int64?
    /// «Обновлять автоматически» (default on).
    public var automatic = true
    public var subscriptionCheck: SubscriptionCheckReport?
    public var checkingSubscriptions = false
    /// The daily check was started in this run (at most one a run starts by itself).
    public var dailyCheckStarted = false

    public init() {}

    public var updateCount: Int { marks.values.filter { $0.state != .gone }.count }
}

// MARK: - Application rules, hot keys, profiles

/// An application that runs, for the editor of the application rules.
public struct RunningApplication: Sendable, Equatable, Identifiable {
    public var bundleIdentifier: String
    public var name: String

    public init(bundleIdentifier: String, name: String) {
        self.bundleIdentifier = bundleIdentifier
        self.name = name
    }

    public var id: String { bundleIdentifier }

    /// What the editor offers from the workspace's list of running applications (the window
    /// passes `NSWorkspace.shared.runningApplications`; reading it needs no permission): only
    /// ordinary applications (`regular`, with a Dock icon) that have a bundle identifier, each
    /// once, by name.
    public static func offered(_ listed: [(bundleIdentifier: String?, name: String?, regular: Bool)]) -> [RunningApplication] {
        var seen = Set<String>()
        var result: [RunningApplication] = []
        for entry in listed where entry.regular {
            guard let identifier = entry.bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines), !identifier.isEmpty,
                  seen.insert(identifier.lowercased()).inserted else { continue }
            let name = DisplayText.clean(entry.name ?? "", limit: 80)
            result.append(RunningApplication(bundleIdentifier: identifier, name: name.isEmpty ? identifier : name))
        }
        return result.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

/// What the library keeps of the application rules, the hot keys and the profiles.
public struct AutomationState: Sendable, Equatable {
    public var appRules: [AppRule] = []
    public var hotkeys: [Hotkey] = []
    public var profiles: [WallpaperProfile] = []
    public var loaded = false

    public init() {}
}

/// One row of the editor «Правила для приложений».
public struct AppRuleRow: Sendable, Equatable, Identifiable {
    public var index: Int
    public var rule: AppRule
    /// «Программа · Условие · Действие · Цель».
    public var appText: String
    public var conditionText: String
    public var actionText: String
    public var targetText: String?
    /// The agent says this rule holds now.
    public var active: Bool

    public var id: Int { index }
}

/// The editor of the application rules (capability `app-rules`).
public struct AppRulesView: Sendable, Equatable {
    public var offered: Bool
    /// Why the editor is not offered (no agent, no capability).
    public var reason: String?
    public var rows: [AppRuleRow]
    /// The applications that run now, by name, for «Добавить правило».
    public var running: [RunningApplication]
    /// «Приостановить все» needs several displays.
    public var severalDisplays: Bool
    /// What a load action can name: wallpapers by key and title, the saved playlists, the profiles.
    public var wallpapers: [(key: String, title: String)]
    public var playlists: [String]
    public var profiles: [String]
    /// The banner of the active rule; nil while none holds.
    public var banner: String?

    public static func == (left: AppRulesView, right: AppRulesView) -> Bool {
        left.offered == right.offered && left.reason == right.reason && left.rows == right.rows && left.running == right.running
            && left.severalDisplays == right.severalDisplays && left.wallpapers.map(\.key) == right.wallpapers.map(\.key)
            && left.wallpapers.map(\.title) == right.wallpapers.map(\.title) && left.playlists == right.playlists && left.profiles == right.profiles
            && left.banner == right.banner
    }
}

/// One line of the dialog «Горячие клавиши».
public struct HotkeyRow: Sendable, Equatable {
    public var action: Hotkey.Action
    public var title: String
    /// The combination as the dialog writes it («⌃⌥⌘P»), or nil while none is set.
    public var keys: String?
    /// What the agent said about it: registered, or why not.
    public var state: String?
    /// For a key of a wallpaper, playlist or profile: what it names, and the display.
    public var value: String? = nil
    public var location: String? = nil
}

/// The dialog «Горячие клавиши» (capability `hotkeys`) in Wallpaper Engine's groups.
public struct HotkeysView: Sendable, Equatable {
    public struct Group: Sendable, Equatable {
        public var title: String
        public var rows: [HotkeyRow]
    }

    public var offered: Bool
    public var reason: String?
    public var groups: [Group]
    /// The keys given to wallpapers, playlists and profiles (assigned in the browser).
    public var assigned: [HotkeyRow]
    public var note: String
    /// Who registers the keys, as the agent says (`system`, `test`).
    public var registrar: String?
    /// What «Назначить клавишу: Плейлисту… / Профилю…» offers: the saved playlists and the profiles.
    public var playlists: [String] = []
    public var profiles: [String] = []
}

/// What the profiles offer in «Мониторы», the tray, the rules and the hot keys.
public struct ProfilesView: Sendable, Equatable {
    public var offered: Bool
    public var reason: String?
    public var names: [String]
}

// MARK: - The first-run wizard

/// What the four pages of the wizard chose: the quality; the start at login, the sound response
/// and the theme.
public struct WizardChoices: Sendable, Equatable {
    public var quality: QualityPreset?
    public var startAtLogin: Bool
    public var audioResponse: Bool
    public var theme: String

    public init(quality: QualityPreset? = .high, startAtLogin: Bool = true, audioResponse: Bool = true, theme: String = "system") {
        self.quality = quality
        self.startAtLogin = startAtLogin
        self.audioResponse = audioResponse
        self.theme = theme
    }
}

/// The wizard's four pages.
public enum WizardPage: Int, Sendable, CaseIterable {
    case welcome, quality, options, done
}
