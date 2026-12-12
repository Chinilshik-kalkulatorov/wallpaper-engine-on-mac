import Foundation

/// Every text of the menu-bar item, in Russian, in one table (docs/02-architecture.md: the
/// user-interface language is Russian, with strings kept in one table). Since increment 11 the
/// program is seen as «Wallpaper Engine» on this Mac, and the menu uses Wallpaper Engine's own
/// words in its own order ("Increment 11 contract", round 1).
public enum MenuText {
    /// The visible name of the program on this Mac.
    public static let appName = "Wallpaper Engine"
    /// The tooltip and the accessibility name of the menu-bar item.
    public static let accessibilityName = appName
    /// The title of the menu-bar item when the symbol picture cannot be made.
    public static let fallbackTitle = "WE"

    // The entries, in the order of the menu.
    public static let changeWallpaper = "Сменить обои"
    public static let changeScreensaver = "Изменить заставку"
    public static let openWorkshop = "Открыть Мастерскую"
    public static let settings = "Настройки"
    /// 1.1.1: a switch; with its tick the wallpaper covers the desktop icons (the rule `hideIcons`).
    public static let hideIcons = "Скрыть значки рабочего стола"
    public static let soundOff = "Выкл. звук"
    public static let soundOn = "Вкл. звук"
    public static let pause = "Пауза"
    public static let resume = "Возобновить"
    public static let next = "Следующие обои"
    // Round 2 of 1.0.0, capability `catalogue`.
    public static let recentWallpapers = "Недавние обои"
    public static let savedPlaylists = "Сохраненные списки воспроизведения"
    /// Round 3 of 1.0.0, capability `profiles`.
    public static let savedProfiles = "Сохраненные профили"
    /// The one grey entry of a submenu that has nothing to show.
    public static let emptyList = "Пусто"
    /// A recent entry that is a playlist: "Плейлист: Вечер".
    public static func recentPlaylist(_ title: String) -> String { "Плейлист: \(title)" }
    public static let quit = "Выход"
    /// The tooltip of an entry that opens the window while the program does not run from its
    /// application bundle (a development build): there is nothing to open.
    public static let noApplication = "Окно программы недоступно: запущено не из приложения"

    // The grey line of state and its tooltip.
    public static let noWallpaper = "Обои не выбраны: видны системные обои"
    public static let playing = "Играют"
    public static let pausedPrefix = "Пауза: "
    public static let notAdvancing = "Не играют"
    public static let lastError = "Ошибка: "
    /// The first line of a display whose playlist could not keep an item on screen.
    public static let playlistNothingShown = "Плейлист не смог показать обои: видны системные обои"
    /// A scene that loaded and draws one flat colour (`renderer.scene.picture` is `blank`).
    public static let blankPicture = "Сцена загрузилась, но рисует пустой кадр"
    /// The same while another engine is being started for it.
    public static let blankPictureTrying = "Сцена рисует пустой кадр: пробуем другой движок"

    /// The title of a wallpaper window and of a screensaver window (seen in window lists).
    public static func windowTitle(screensaver: Bool, display: String) -> String {
        screensaver ? "\(appName) — заставка (\(display))" : "\(appName) (\(display))"
    }

    /// The grey line for one wallpaper: "«Море» — играют".
    public static func stateLine(title: String, state: String) -> String { "\(MenuText.title(title)) — \(state)" }

    /// The grey line when the displays show different things: "Обои на 2 мониторах, играют на 1".
    public static func several(shown: Int, playing: Int) -> String {
        "Обои на \(shown) мониторах, играют на \(playing)"
    }

    /// Audio response in words (the tooltip of the grey line, and the control tool).
    public static func audio(_ summary: AudioStatus.Summary) -> String {
        switch summary {
        case .off: return "Звук: выключено"
        case .listening: return "Звук: слушаю"
        case .waitingForPermission: return "Звук: ждёт разрешения"
        case .noPermission: return "Звук: нет разрешения (Системные настройки → Конфиденциальность)"
        case .nobodyListens: return "Звук: никакие обои сейчас не слушают"
        case .noSource: return "Звук: этой копии программы звук компьютера недоступен"
        case .failed: return "Звук: не удалось начать захват"
        }
    }

    /// What went wrong, for the code of `display.error` (the English text of the agent goes to
    /// the entry's tooltip, not into the menu). An unknown code, or none, gets the general one.
    public static func error(code: String?) -> String {
        switch code.flatMap(ErrorCode.init(rawValue:)) {
        case .notFound?: return "файл обоев не найден"
        case .invalidItem?: return "папка обоев повреждена или неполна"
        case .unsupportedKind?: return "такой вид обоев не поддерживается"
        case .unsupportedMedia?: return "это видео не удаётся воспроизвести"
        case .assetsMissing?: return "нет базовых файлов Wallpaper Engine"
        case .sceneHostMissing?: return "не найдена программа, которая рисует сцены"
        case .sceneLoadFailed?, .sceneIncomplete?: return "сцену не удалось загрузить"
        case .sceneBlank?: return "сцена загрузилась, но рисует пустой кадр"
        case .rendererFailed?: return "обои не запустились или перестали работать"
        case .invalidProperty?: return "настройки обоев не подошли"
        case .busy?: return "программа завершает работу"
        case .screensaverBlocked?: return "заставку сейчас не показать"
        default: return "обои не удалось показать"
        }
    }

    /// A display's line when there are several.
    public static func display(_ name: String) -> String { "Дисплей «\(name)»" }

    /// The wallpaper's title in quotes.
    public static func title(_ title: String) -> String { "«\(title)»" }

    /// "Плейлист «Вечер»: 3 из 12".
    public static func playlist(name: String, index: Int, count: Int) -> String {
        "Плейлист «\(name)»: \(index + 1) из \(count)"
    }

    /// "Следующая смена через 4 мин" for the status line of a playlist, nil without one.
    public static func nextChange(_ seconds: Double?) -> String? {
        guard let seconds else { return nil }
        if seconds < 1 { return "Смена — когда обои снова будут видны" }
        let minutes = Int((seconds / 60).rounded(.up))
        if minutes < 60 { return "Следующая смена через \(minutes) мин" }
        let hours = minutes / 60, rest = minutes % 60
        return rest == 0 ? "Следующая смена через \(hours) ч" : "Следующая смена через \(hours) ч \(rest) мин"
    }

    public static func reason(_ reason: String) -> String {
        switch reason {
        case PauseReason.user.rawValue: return "вы поставили на паузу"
        case PauseReason.occluded.rawValue: return "рабочий стол закрыт окнами"
        case PauseReason.screenLocked.rawValue: return "экран заблокирован"
        case PauseReason.displayAsleep.rawValue: return "дисплей спит"
        case PauseReason.systemAsleep.rawValue: return "Mac спит"
        case PauseReason.sessionInactive.rawValue: return "активен другой пользователь"
        case PauseReason.battery.rawValue: return "питание от аккумулятора (правило)"
        case PauseReason.lowPower.rawValue: return "режим энергосбережения (правило)"
        case PauseReason.screensaver.rawValue: return "показывается заставка"
        case PauseReason.appFocused.rawValue: return "выбрано другое приложение (правило)"
        case PauseReason.fullscreen.rawValue: return "другое приложение в полный экран (правило)"
        case PauseReason.otherAudio.rawValue: return "другое приложение проигрывает аудио (правило)"
        case PauseReason.stopped.rawValue: return "воспроизведение остановлено"
        case PauseReason.appRule.rawValue: return "правило для приложения"
        default: return reason
        }
    }
}

/// What the menu shows, as data: built from the agent's state, so that it can be tested without
/// a menu bar. The agent turns the entries into `NSMenuItem`s one to one.
public struct MenuEntry: Codable, Equatable, Sendable {
    /// What a click does: `show-installed`, `show-screensaver`, `show-workshop`, `show-settings`
    /// (the window of the application at that place), `hide-icons`, `show-icons`, `sound-on`, `sound-off`, `pause`,
    /// `resume`, `next`, `quit`; absent for a line that only informs, and for a separator.
    public var action: String?
    public var title: String
    public var enabled: Bool
    /// A line between groups.
    public var separator: Bool
    /// More about the entry, shown as its tooltip (for the grey line: every display in words,
    /// with the agent's own English text of an error).
    public var detail: String?
    /// A switch: true shows a tick. Nil for an entry that is no switch («Скрыть значки рабочего
    /// стола» is the one switch, since 1.1.1).
    public var checked: Bool?
    /// Round 2 of 1.0.0 (capability `catalogue`): the entries of a submenu. An entry that has
    /// them opens the submenu and does nothing itself. Absent for every other entry.
    public var children: [MenuEntry]?

    public init(action: String? = nil, title: String, enabled: Bool = true, separator: Bool = false, detail: String? = nil,
                checked: Bool? = nil, children: [MenuEntry]? = nil) {
        self.children = children
        self.checked = checked
        self.action = action
        self.title = title
        self.enabled = enabled
        self.separator = separator
        self.detail = detail
    }

    public static let line = MenuEntry(title: "", enabled: false, separator: true)
}

/// What a click on an entry opens: the application bundle with arguments, or an address in the
/// default browser. The agent opens it on the click only; a test asks what would be opened
/// (the reply to the test hook `menu-click` carries it as `opens`) and nothing is opened.
public struct MenuOpening: Codable, Equatable, Sendable {
    /// The application bundle that is started.
    public var application: String?
    /// The arguments it is started with: `--show <place>`.
    public var arguments: [String]?
    /// The address handed to the default browser.
    public var url: String?

    public init(application: String? = nil, arguments: [String]? = nil, url: String? = nil) {
        self.application = application
        self.arguments = arguments
        self.url = url
    }
}

public enum StatusMenu {
    /// The places of the window an entry can open (`Driftglass --show <place>`), by menu action.
    /// `monitors` is a place the application takes too; no entry of the menu opens it.
    public static let places: [String: String] = [
        "show-installed": "installed", "show-screensaver": "screensaver",
        "show-workshop": "workshop", "show-settings": "settings",
    ]
    /// Every place the application takes after `--show`.
    public static let knownPlaces = ["installed", "workshop", "screensaver", "monitors", "settings"]

    /// What a click on `action` opens, or nil for an action that opens nothing.
    public static func opening(action: String, appBundle: URL?) -> MenuOpening? {
        guard let place = places[action], let appBundle else { return nil }
        return MenuOpening(application: appBundle.path, arguments: ["--show", place])
    }

    /// True while `next` has somewhere to go: a playlist of more than one item plays on a
    /// display, and not one whose item the clock names (the mode `daytime`).
    public static func canStep(_ state: AgentState) -> Bool {
        state.displays.contains { display in
            guard let playlist = display.playlist, playlist.count > 1 else { return false }
            return playlist.canStep ?? true
        }
    }

    /// The actions of the two submenus: `recent:<index>` and `saved-playlist:<index>`.
    public static let recentPrefix = "recent:"
    public static let savedPlaylistPrefix = "saved-playlist:"
    /// Round 3 of 1.0.0: `saved-profile:<index>` into `state.profiles`.
    public static let savedProfilePrefix = "saved-profile:"

    /// The index into `state.profiles` a menu action names, or nil.
    public static func profileIndex(action: String) -> Int? {
        guard action.hasPrefix(savedProfilePrefix) else { return nil }
        return Int(action.dropFirst(savedProfilePrefix.count))
    }

    /// The entry of the catalogue a menu action names, or nil.
    public static func choice(action: String, catalogue: AgentCatalogue) -> CatalogueEntry? {
        func entry(_ prefix: String, _ list: [CatalogueEntry]) -> CatalogueEntry? {
            guard action.hasPrefix(prefix), let index = Int(action.dropFirst(prefix.count)), list.indices.contains(index) else { return nil }
            return list[index]
        }
        return entry(recentPrefix, catalogue.recent) ?? entry(savedPlaylistPrefix, catalogue.playlists)
    }

    /// The two submenus of the capability `catalogue`. A list without entries has one grey line.
    static func catalogueEntries(_ catalogue: AgentCatalogue) -> [MenuEntry] {
        func submenu(_ title: String, _ prefix: String, _ list: [CatalogueEntry], playlistWord: Bool) -> MenuEntry {
            var children = list.enumerated().map { index, entry -> MenuEntry in
                var text = entry.title
                if playlistWord, case .playlist = entry.choice { text = MenuText.recentPlaylist(text) }
                return MenuEntry(action: prefix + String(index), title: text)
            }
            if children.isEmpty { children = [MenuEntry(title: MenuText.emptyList, enabled: false)] }
            return MenuEntry(title: title, children: children)
        }
        return [submenu(MenuText.recentWallpapers, recentPrefix, catalogue.recent, playlistWord: true),
                submenu(MenuText.savedPlaylists, savedPlaylistPrefix, catalogue.playlists, playlistWord: false)]
    }

    /// Round 3 of 1.0.0 (capability `profiles`): «Сохраненные профили ▸», the profiles of
    /// `state.profiles` in their order.
    static func profileEntries(_ profiles: [ProfileSummary]) -> MenuEntry {
        var children = profiles.enumerated().map { index, profile in
            MenuEntry(action: savedProfilePrefix + String(index), title: LogText.sanitized(profile.name, limit: 80))
        }
        if children.isEmpty { children = [MenuEntry(title: MenuText.emptyList, enabled: false)] }
        return MenuEntry(title: MenuText.savedProfiles, children: children)
    }

    /// The entries for this state, in Wallpaper Engine's order: our one grey line of state;
    /// «Сменить обои»; «Изменить заставку»; —; «Открыть Мастерскую»; «Настройки»; —; «Скрыть значки
    /// рабочего стола» (a switch, 1.1.1); —; «Выкл. звук» or «Вкл. звук»; «Пауза» or «Возобновить»; «Следующие обои» (only
    /// while a playlist that can step plays); —; «Выход».
    ///
    /// `appBundle` is the application the agent belongs to, when it runs from one: the entries
    /// that open its window are disabled without it (there is nothing to open).
    ///
    /// Round 2 of 1.0.0: with a `catalogue` (capability `catalogue`), «Недавние обои ▸» and
    /// «Сохраненные списки воспроизведения ▸» follow «Изменить заставку»; round 3: with
    /// `state.profiles` (capability `profiles`), «Сохраненные профили ▸» after them.
    public static func entries(state: AgentState, appBundle: URL?, catalogue: AgentCatalogue? = nil) -> [MenuEntry] {
        var entries: [MenuEntry] = []
        let details = Self.details(state)
        entries.append(MenuEntry(title: stateLine(state), enabled: false, detail: details.isEmpty ? nil : details.joined(separator: "\n")))
        func window(_ action: String, _ title: String) -> MenuEntry {
            MenuEntry(action: action, title: title, enabled: appBundle != nil, detail: appBundle == nil ? MenuText.noApplication : nil)
        }
        entries.append(window("show-installed", MenuText.changeWallpaper))
        entries.append(window("show-screensaver", MenuText.changeScreensaver))
        if let catalogue { entries.append(contentsOf: catalogueEntries(catalogue)) }
        if let profiles = state.profiles { entries.append(profileEntries(profiles)) }
        entries.append(.line)
        entries.append(window("show-workshop", MenuText.openWorkshop))
        entries.append(window("show-settings", MenuText.settings))
        entries.append(.line)
        // 1.1.1: in place of «Помощь и FAQ», the switch that shows the wallpaper whole.
        let hidden = state.rules?.hideIcons ?? false
        entries.append(MenuEntry(action: hidden ? "show-icons" : "hide-icons", title: MenuText.hideIcons, checked: hidden))
        entries.append(.line)
        let shown = state.displays.compactMap(\.wallpaper)
        if shown.isEmpty {
            // Nothing to mute and nothing to pause: the entries keep their place and are grey.
            entries.append(MenuEntry(action: "sound-off", title: MenuText.soundOff, enabled: false))
            entries.append(MenuEntry(action: "pause", title: MenuText.pause, enabled: false))
        } else {
            let allMuted = shown.allSatisfy(\.muted)
            entries.append(allMuted ? MenuEntry(action: "sound-on", title: MenuText.soundOn) : MenuEntry(action: "sound-off", title: MenuText.soundOff))
            // «Возобновить» also ends what `stop-playback` asked for.
            let userPaused = state.displays.filter { $0.wallpaper != nil }.allSatisfy {
                $0.pauseReasons.contains(PauseReason.user.rawValue) || $0.pauseReasons.contains(PauseReason.stopped.rawValue)
            }
            entries.append(userPaused ? MenuEntry(action: "resume", title: MenuText.resume) : MenuEntry(action: "pause", title: MenuText.pause))
        }
        if canStep(state) { entries.append(MenuEntry(action: "next", title: MenuText.next)) }
        entries.append(.line)
        entries.append(MenuEntry(action: "quit", title: MenuText.quit))
        return entries
    }

    /// What a display's wallpaper does, in a word or two: plays, why it is held, or that a scene
    /// draws a blank picture.
    static func stateWords(_ display: DisplayState) -> String {
        if let scene = display.wallpaper?.renderer?.scene, scene.picture == PictureVerdict.blank.rawValue {
            return MenuText.blankPicture.prefix(1).lowercased() + MenuText.blankPicture.dropFirst()
        }
        if display.playing { return MenuText.playing.lowercased() }
        if display.pauseReasons.isEmpty { return MenuText.notAdvancing.lowercased() }
        return MenuText.pausedPrefix.lowercased() + display.pauseReasons.map(MenuText.reason).joined(separator: ", ")
    }

    /// The one grey line at the top of the menu.
    public static func stateLine(_ state: AgentState) -> String {
        let shown = state.displays.filter { $0.wallpaper != nil }
        guard let first = shown.first, let wallpaper = first.wallpaper else {
            if let failed = state.displays.first(where: { $0.error != nil }) {
                return MenuText.lastError + MenuText.error(code: failed.errorCode)
            }
            return state.displays.contains { $0.playlist != nil } ? MenuText.playlistNothingShown : MenuText.noWallpaper
        }
        let words = stateWords(first)
        let same = shown.allSatisfy { $0.wallpaper?.title == wallpaper.title && stateWords($0) == words }
        guard same else { return MenuText.several(shown: shown.count, playing: shown.filter(\.playing).count) }
        return MenuText.stateLine(title: LogText.sanitized(wallpaper.title, limit: 60), state: words)
    }

    /// Everything the menu used to list line by line, for the tooltip of the grey line: per
    /// display (named when there are several) the wallpaper, whether it plays or why it is held,
    /// a blank picture, the playlist with its next change, the last failure with the agent's own
    /// text; then audio response in words.
    public static func details(_ state: AgentState) -> [String] {
        var lines: [String] = []
        let several = state.displays.count > 1
        for display in state.displays {
            if several { lines.append(MenuText.display(display.name)) }
            guard let wallpaper = display.wallpaper else {
                lines.append(display.playlist == nil ? MenuText.noWallpaper : MenuText.playlistNothingShown)
                if let error = display.error {
                    lines.append(MenuText.lastError + MenuText.error(code: display.errorCode) + " (" + LogText.sanitized(error, limit: 500) + ")")
                }
                if let playlist = display.playlist {
                    lines.append(MenuText.playlist(name: LogText.sanitized(playlist.name, limit: 80), index: playlist.index, count: playlist.count))
                }
                continue
            }
            lines.append(MenuText.title(LogText.sanitized(wallpaper.title, limit: 80)))
            if display.playing {
                lines.append(MenuText.playing)
            } else if display.pauseReasons.isEmpty {
                lines.append(MenuText.notAdvancing)
            } else {
                lines.append(MenuText.pausedPrefix + display.pauseReasons.map(MenuText.reason).joined(separator: ", "))
            }
            // A scene that claims to play and shows one flat colour: said in words, with the
            // agent's own text (which colour, which engines).
            if let scene = wallpaper.renderer?.scene, scene.picture == PictureVerdict.blank.rawValue {
                let note = wallpaper.renderer?.notes.first { $0.contains(PictureCheck.blankNoteMark) }
                let trying = note?.contains("another engine is being tried") == true
                lines.append((trying ? MenuText.blankPictureTrying : MenuText.blankPicture)
                    + (note.map { " (" + LogText.sanitized($0, limit: 500) + ")" } ?? ""))
            }
            if let playlist = display.playlist {
                lines.append(MenuText.playlist(name: LogText.sanitized(playlist.name, limit: 80), index: playlist.index, count: playlist.count))
                if let line = MenuText.nextChange(playlist.nextChangeSeconds) { lines.append(line) }
            }
        }
        if let audio = state.audio {
            lines.append(MenuText.audio(audio.summary) + (audio.lastError.map { " (" + LogText.sanitized($0, limit: 300) + ")" } ?? ""))
        }
        return lines
    }
}

/// Where the application bundle is that the agent belongs to.
public enum AppBundleLocator {
    /// The bundle the executable is a helper of: `<bundle>.app/Contents/Helpers/<executable>`,
    /// where the bundle has `Contents/Info.plist`. Nil when the agent does not run from a bundle
    /// (a development build).
    public static func bundle(forAgentExecutable executable: URL?) -> URL? {
        guard let executable else { return nil }
        let resolved = executable.resolvingSymlinksInPath()
        let helpers = resolved.deletingLastPathComponent()
        let contents = helpers.deletingLastPathComponent()
        let bundle = contents.deletingLastPathComponent()
        guard helpers.lastPathComponent == "Helpers", contents.lastPathComponent == "Contents",
              bundle.pathExtension.lowercased() == "app",
              FileManager.default.fileExists(atPath: contents.appendingPathComponent("Info.plist").path) else { return nil }
        return bundle
    }
}
