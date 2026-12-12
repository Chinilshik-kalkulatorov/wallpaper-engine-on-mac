import Foundation

// 1.1.0 (docs/02-architecture.md, "Increment 12 contract"): the window as Wallpaper Engine on
// Windows. What the model keeps of it: the skin («Обычная», «Зимняя», «Авто по сезону») and the
// falling snow, the four side panels that can be hidden and are remembered, «Внешний вид» in
// «Настройки → Общее», and the new value of the sound rule in «Производительность». The drawing
// itself is the window's (Look.swift, Winter.swift); nothing here needs AppKit.

/// The skin of the window.
public enum WindowSkin: String, Sendable, CaseIterable, Equatable {
    case plain
    case winter

    /// What `window.skin` may hold: the two skins and «Авто по сезону».
    public static let seasonalChoice = "seasonal"
    public static let choices = ["plain", "winter", seasonalChoice]
    /// Wallpaper Engine's own default is seasonal theming: in December he sees winter without
    /// touching anything.
    public static let defaultChoice = seasonalChoice

    /// The skin in effect for a choice on a day: «Авто по сезону» is winter from 1 December 00:00
    /// to the end of February (29 February included), by the local calendar.
    public static func effective(choice: String, date: Date, calendar: Calendar = .current) -> WindowSkin {
        switch choice {
        case "plain": return .plain
        case "winter": return .winter
        default:
            let month = calendar.component(.month, from: date)
            return [12, 1, 2].contains(month) ? .winter : .plain
        }
    }
}

/// One side panel of the window that can be hidden («Фильтры» on the left, the details on the
/// right), with its key in `window.panels` and its default.
public enum PanelKey: String, Sendable, CaseIterable, Equatable {
    case installedLeft = "installed.left"
    case installedRight = "installed.right"
    case workshopLeft = "workshop.left"
    case workshopRight = "workshop.right"

    /// The filter column of «Установлено» starts hidden (as in 1.0.0); the others show.
    public var shownByDefault: Bool { self != .installedLeft }

    /// The width the panel has while it shows.
    public var width: Double {
        switch self {
        case .installedLeft: return 214
        case .installedRight: return 330
        case .workshopLeft: return 216
        case .workshopRight: return 300
        }
    }

    public var isLeft: Bool { self == .installedLeft || self == .workshopLeft }
}

extension AppModel {
    // MARK: - The skin

    /// The skin in effect now (`WindowSkin.effective` of the stored choice and today).
    public var effectiveSkin: WindowSkin { WindowSkin.effective(choice: windowState.skin, date: today()) }

    /// The falling snow is wanted (the window still holds it still under «Уменьшение движения»,
    /// in the energy-saving mode and while it is not seen).
    public var wantsSnowfall: Bool { effectiveSkin == .winter && windowState.snowfall }

    /// The agent lists the value `pause-picture` of the cover and full-screen rules (1.1.0).
    public var offersPausePicture: Bool { snapshot?.can(EngineSetting.pausePictureValue) == true }

    // MARK: - The panels

    public func panelShown(_ panel: PanelKey) -> Bool {
        switch panel {
        case .installedLeft: return installed.panelShown
        case .workshopLeft: return workshop.filterPanelShown
        case .installedRight, .workshopRight: return windowState.panels[panel.rawValue] ?? panel.shownByDefault
        }
    }

    /// Reads the panels the file remembers into the tabs' own states (at the start of the model).
    func seedPanels() {
        installed.panelShown = windowState.panels[PanelKey.installedLeft.rawValue] ?? PanelKey.installedLeft.shownByDefault
        workshop.filterPanelShown = windowState.panels[PanelKey.workshopLeft.rawValue] ?? PanelKey.workshopLeft.shownByDefault
    }

    /// 1.1.1 touch-up: whether a group of the filter column of «Установлено» is open (its arrow
    /// «▾»), as the window file remembers it; Wallpaper Engine's start: «Возрастной рейтинг»,
    /// «Источник» and «Жанр» open, the others closed.
    public func filterSectionOpen(_ group: String) -> Bool {
        windowState.panels[Self.filterSectionKey(group)] ?? Self.filterSectionsOpenByDefault.contains(group)
    }

    public static let filterSectionsOpenByDefault: Set<String> = ["ratingtags", "sourcetags", "tags"]
    static func filterSectionKey(_ group: String) -> String { WindowState.filterSectionPrefix + group }

    /// Opens or closes a group of the filter column and remembers it.
    public func setFilterSectionOpen(_ group: String, _ open: Bool) {
        guard filterSectionOpen(group) != open else { return }
        windowState.panels[Self.filterSectionKey(group)] = open
        saveWindowState()
    }

    /// Shows or hides one panel and remembers it.
    func setPanel(_ panel: PanelKey, shown: Bool) {
        switch panel {
        case .installedLeft: installed.panelShown = shown
        case .workshopLeft: workshop.filterPanelShown = shown
        case .installedRight, .workshopRight: break
        }
        windowState.panels[panel.rawValue] = shown
        saveWindowState()
        changed()
    }

    // MARK: - Actions

    func executeLook(_ action: Action) async {
        switch action {
        case .togglePanel(let name):
            guard let panel = PanelKey(rawValue: name) else { return }
            setPanel(panel, shown: !panelShown(panel))
        case .setWindowSkin(let choice):
            guard WindowSkin.choices.contains(choice) else { return }
            guard windowState.skin != choice else { return }
            windowState.skin = choice
            saveWindowState()
            changed()
            onThemeChange?()
            say(Text.skinChanged(choice, effective: effectiveSkin))
        case .setSnowfall(let on):
            guard windowState.snowfall != on else { return }
            windowState.snowfall = on
            saveWindowState()
            changed()
            onThemeChange?()
            say(on ? Text.snowfallOn : Text.snowfallOff)
        default:
            break
        }
    }

    // MARK: - «Настройки → Общее → Внешний вид»

    /// The section «Внешний вид»: the skin, the appearance of the window (disabled while winter,
    /// which is always dark, is in effect), the falling snow (disabled under the plain skin).
    var appearanceSection: SettingsWindowView.Section {
        var section = SettingsWindowView.Section(id: SettingsWindowView.appearanceSectionID, title: Text.appearanceHeading)
        let skin = effectiveSkin
        var skinRow = SettingsWindowView.Row(id: SettingsWindowView.windowSkinID, setting: nil, label: Text.skinLabel,
                                             control: .choice(WindowSkin.choices.map { SettingsWindowView.Choice(value: $0, title: Text.skinChoice($0)) }),
                                             value: .string(windowState.skin), enabled: true, reason: nil)
        skinRow.note = Text.skinNow(skin)
        section.rows.append(skinRow)
        let winter = skin == .winter
        section.rows.append(SettingsWindowView.Row(id: SettingsWindowView.windowThemeID, setting: nil, label: Text.themeLabel,
                                                   control: .choice(WindowState.themes.map { SettingsWindowView.Choice(value: $0, title: Text.themeChoice($0)) }),
                                                   value: .string(windowState.theme), enabled: !winter, reason: winter ? Text.themeWinterReason : nil))
        var snow = SettingsWindowView.Row(id: SettingsWindowView.snowfallID, setting: nil, label: Text.snowfallLabel, control: .toggle,
                                          value: .bool(windowState.snowfall), enabled: winter, reason: winter ? nil : Text.snowfallPlainReason)
        snow.note = Text.snowfallNote
        section.rows.append(snow)
        return section
    }
}

extension SettingsWindowView {
    /// 1.1.0: «Внешний вид».
    public static let appearanceSectionID = "appearance"
    public static let windowSkinID = "windowSkin"
    public static let windowThemeID = "windowTheme"
    public static let snowfallID = "winterSnowfall"
}
