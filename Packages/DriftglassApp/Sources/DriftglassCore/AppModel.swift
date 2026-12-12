import Foundation
import LibraryKit

/// The launchd side as the model sees it; `AgentJobManager` is the real one, tests use a fake.
public protocol AgentJobControlling: Sendable {
    var agentProgram: String { get }
    var jobLabel: String { get }
    var jobLogPath: String { get }
    var loginItemEnabled: Bool { get }
    func loaded() -> LoadedJob?
    func pointsAtCurrentAgent(_ loaded: LoadedJob) -> Bool
    func ensureRunning() throws -> AgentJobManager.Outcome
    func stop() throws -> Bool
    func setLoginItem(_ enabled: Bool) throws
    /// Gives the loaded job the restart rule exactly when the agent says it is safe to restart.
    /// Returns true when the job was loaded again for that.
    func reconcileRestartRule(agentRestartSafe: Bool) throws -> Bool
    /// The "start at login" copy of the job description (it exists only while the switch is on).
    var loginFile: URL { get }
    /// «Удалить Driftglass…» (increment 8): unloads the job and removes its files; nothing is
    /// loaded again.
    func removeJob() throws -> AgentJobManager.Removal
}

extension AgentJobManager: AgentJobControlling {
    public var agentProgram: String { job.program }
    public var jobLabel: String { job.label }
    public var jobLogPath: String { job.logPath }
}

/// How one display reads in the window.
public enum DisplayPresentation {
    public static func name(_ display: DisplayInfo) -> String {
        let name = DisplayText.clean(display.name)
        let shown = name.isEmpty ? Text.displayNumber(display.id) : name
        if let width = display.pointWidth, let height = display.pointHeight {
            return Text.displayNameWithSize(shown, width, height)
        }
        return shown
    }

    public static func wallpaperLine(_ display: DisplayInfo) -> String {
        guard let wallpaper = display.wallpaper else { return Text.noWallpaper }
        let title = DisplayText.clean(wallpaper.title)
        let kind = Text.kindName(wallpaper.kind)
        return Text.wallpaperLine(title: title.isEmpty ? Text.untitled : title, kind: kind)
    }

    /// Playing, or paused and why, in the order the agent gives the reasons.
    public static func stateLine(_ display: DisplayInfo) -> String {
        var parts: [String] = []
        if display.wallpaper == nil {
            parts.append(Text.stateNothing)
        } else if display.playing {
            parts.append(Text.statePlaying)
        } else if display.pauseReasons.isEmpty {
            parts.append(Text.stateNotPlaying)
        } else {
            parts.append(Text.statePaused(display.pauseReasons.map(Text.pauseReason)))
        }
        if let wallpaper = display.wallpaper, let muted = wallpaper.muted {
            parts.append(muted ? Text.soundOff : Text.soundOn)
        }
        // A scene that plays and shows one flat colour is said here, where "playing" is said.
        if display.wallpaper?.scene?.isBlank == true { parts.append(Text.sceneBlankInLine) }
        if let error = display.error, !error.isEmpty {
            parts.append(Text.displayError(DisplayText.clean(error)))
        }
        return parts.joined(separator: " · ")
    }

    /// The line about the scene engine, when the display shows a scene and the agent reports the
    /// `renderer.scene` block; nil otherwise.
    public static func sceneLine(_ display: DisplayInfo) -> String? {
        display.wallpaper?.scene.map(Text.sceneLine)
    }

    /// The same with the engine's issues written out, for the tooltip.
    public static func sceneTip(_ display: DisplayInfo) -> String? {
        display.wallpaper?.scene.map(Text.sceneTip)
    }

    /// The line about the playlist a display plays: its name, the place of what is showing
    /// ("3 из 12"), the time to the next change and how many wallpapers the last round could not
    /// show. nil when the display plays none. `inLibrary` false marks a playlist the library does
    /// not hold (any more).
    public static func playlistLine(_ display: DisplayInfo, inLibrary: Bool = true) -> String? {
        display.playlist.map { Text.playlistLine($0, inLibrary: inLibrary) }
    }

    /// Why the next and previous buttons of a display row cannot act; nil when they can.
    /// `busy`: an action is under way.
    public static func playlistStepsBlocked(_ display: DisplayInfo, busy: Bool) -> String? {
        guard let playlist = display.playlist else { return Text.playlistButtonsNeedPlaylist }
        if playlist.count <= 1 { return Text.playlistStepsOneItem }
        return busy ? Text.playlistStepsBusy : nil
    }

    /// The failures of the last round, one line per wallpaper, for the tooltip of that line.
    /// `title` gives the title of an item key (the key itself stands when it is not known).
    public static func playlistTip(_ display: DisplayInfo, title: (String) -> String?) -> String? {
        guard let playlist = display.playlist else { return nil }
        return Text.playlistTip(playlist, title: title)
    }
}

/// Everything the window shows and every action its controls start. The window only draws this
/// and calls `perform`; the self-test drives the same calls.
@MainActor
public final class AppModel {
    public enum AgentStatus: Equatable, Sendable {
        case unknown
        case notRunning
        case running(AgentSnapshot)
    }

    public struct JobStatus: Equatable, Sendable {
        public var loaded: Bool
        public var running: Bool
        /// The loaded job runs the agent of this application.
        public var current: Bool
        public var program: String?
        /// The loaded job has the restart rule (launchd starts the agent again after a failure).
        public var restartsOnFailure = false
    }

    /// The item whose refusal (`Text.kindNotPlayable`) is the message on display, and that
    /// message's serial.
    var refusalShown: (item: String, serial: Int)?

    public struct Message: Equatable, Sendable {
        public let text: String
        public let isError: Bool
        /// Grows with every message, so the same text shown twice is still a new message.
        public let serial: Int
    }

    public enum Action: Equatable, Sendable {
        case refresh
        /// Reads the library, the wanted lists and the Steam folders again and says what was found.
        case reloadLibrary
        /// Reads the grid again without a message (a changed filter, pictures that arrived).
        case reloadLibraryQuietly
        /// `display` nil: every display.
        case apply(itemID: String, display: UInt32?)
        case pause(display: UInt32?)
        case resume(display: UInt32?)
        case stop(display: UInt32?)
        case sound(display: UInt32, on: Bool)
        case startAgent
        case stopAgent
        case setLoginItem(Bool)

        // The settings of one wallpaper (AppModel+Settings.swift).
        /// Shows the settings of this wallpaper in the panel; nil empties the panel.
        case showSettings(itemID: String?)
        /// Changes one user property: at once on every display that shows the wallpaper, and saved.
        case setProperty(itemID: String, name: String, value: PropertyValue)
        /// Back to the values the wallpaper declares; `options` are put back to their defaults
        /// with them (the «Сбросить» of «Свойства» gives `OptionName.propertySection`).
        case resetProperties(itemID: String, options: [OptionName] = [])
        /// The outside-network switch of a web wallpaper.
        case setNetwork(itemID: String, allowed: Bool)
        /// The sound of this wallpaper, wherever it shows, and saved for it.
        case setItemSound(itemID: String, on: Bool)

        // Playback options and the scene engine of one wallpaper (AppModel+Playback.swift).
        /// Changes one playback option: at once on every display that shows the wallpaper, and saved.
        case setOption(itemID: String, name: OptionName, value: PropertyValue)
        /// Back to the defaults of these playback options (every one unless named; the «Сбросить»
        /// of «Звук и воспроизведение» gives `OptionName.playbackSection`).
        case resetOptions(itemID: String, names: [OptionName] = OptionName.allCases)
        /// The scene engine of this wallpaper; nil lets the agent choose.
        case setEngine(itemID: String, engine: String?)
        /// Changes one rule of the agent (`AgentRules.Name`).
        case setRule(name: AgentRules.Name, value: PropertyValue)

        // Increment 6 (AppModel+Presets.swift).
        /// «Сохранить…»: the wallpaper's values under a name.
        case savePreset(itemID: String, name: String)
        /// «Загрузить» → one of its saved presets.
        case loadPreset(itemID: String, name: String)
        case deletePreset(itemID: String, name: String)
        /// «Загрузить» → a shared document read from a file or from the clipboard.
        case loadPresetText(itemID: String, text: String, source: PresetSource)
        /// «Поделиться JSON'ом».
        case sharePreset(itemID: String)
        /// «Применить ко всем обоям» (the window has asked first).
        case applyOptionsToAll(itemID: String)
        /// «Сбросить»: properties and options back to their defaults.
        case resetAll(itemID: String)
        case openInWorkshop(itemID: String)
        case copyWorkshopLink(itemID: String)
        /// «Отписаться в Steam…»: Steam shows the item's page; the application unsubscribes nothing.
        case unsubscribeInSteam(itemID: String)
        case showAuthorWorks(itemID: String)
        case showWorkshopPresets(itemID: String)
        /// The button of the rules sheet: the agent's helper asks macOS for the permission.
        case requestAudioPermission
        /// System Settings at Privacy & Security, Screen & System Audio Recording.
        case openAudioSettings
        // Increment 7: «Мониторы» (capability `layout`) and «Заставка» (capability `screensaver`).
        case setLayout(DisplayLayout)
        case setScreensaver(ScreensaverChange)
        /// «Показать сейчас».
        case showScreensaver
        /// Reads what the pop-ups of the two sheets offer (`wallpaperChoices`).
        case loadWallpaperChoices
        // Increment 8: «Удалить Driftglass…» (AppModel+Uninstall.swift).
        /// Measures what would go and what stays (the sheet asks when it opens).
        case surveyUninstall
        /// The switch «Удалить и библиотеку» (off by default).
        case setUninstallLibrary(Bool)
        /// Carries the removal out (the window has asked first); the application quits at the end.
        case uninstall

        // Playlists (AppModel+Playlists.swift).
        case createPlaylist(String, adding: [String])
        case createPlaylistFromCollection(String, collection: String)
        case renamePlaylist(String, to: String)
        case deletePlaylist(String)
        case addToPlaylist(String, keys: [String])
        case removeFromPlaylist(String, keys: [String])
        /// Moves one wallpaper of a playlist to a place counted from 0.
        case movePlaylistItem(String, key: String, to: Int)
        case setPlaylistOptions(String, PlaylistOptions)
        /// Hands the playlist to the agent for one display, or for all (`display` nil).
        case assignPlaylist(String, display: UInt32?)
        case playlistNext(display: UInt32?)
        case playlistPrevious(display: UInt32?)

        // The library (AppModel+Library.swift).
        /// Imports item folders, video files or folders of wallpapers into the library.
        case addPaths([String])
        /// Removes our copies (the window has asked first).
        case removeItems([String])
        case setFavourite(keys: [String], Bool)
        /// Creates a collection and puts these wallpapers into it.
        case createCollection(String, adding: [String])
        case renameCollection(String, to: String)
        case deleteCollection(String)
        case addToCollection(String, keys: [String])
        case removeFromCollection(String, keys: [String])

        // Steam, read-only.
        /// The button: imports every finished download now.
        case steamImport
        /// Imports these wallpapers from the Steam folder, also ones whose copy was deleted earlier.
        case steamImportItems([String])
        /// The regular look while the window is open: imports what is finished and stable, quietly.
        case steamWatch
        /// Opens the console of the Steam client. The only thing the application ever asks of Steam.
        case openSteamConsole
        case copyBaseCommand
        /// The download lines of these wallpapers (item keys), one per line.
        case copyItemCommands([String])
        /// The lines of the next wallpapers of the plan that fit above the free-space floor.
        case copyPlanCommands(limit: Int)
        case saveCommands(path: String)

        // Wanted lists and Workshop metadata.
        case importCollection(String)
        case importWantedFiles([String])
        case deleteWantedList(String)
        case refreshMetadata

        // The tab «Мастерская».
        /// The tab shows another page: its address and its title, the only two things the
        /// application reads of a page.
        case workshopVisited(address: String, title: String)
        /// «В список загрузки» for the item page that is open.
        case workshopAdd
        /// «Скопировать команду» for the item page that is open.
        case workshopCopyCommand
        /// «Загрузить коллекцию» for the collection page that is open.
        case workshopImportCollection

        // Increment 9 (AppModel+Windows.swift).
        /// «Перенести с Windows…»: the folders and files chosen in the open panel are looked at,
        /// read only; nothing is copied.
        case windowsScan([String])
        /// A switch of the sheet: one recognised part of what was chosen, left in or out.
        case windowsSetPart(path: String, on: Bool)
        /// «Перенести».
        case windowsTransfer
        /// «Остановить»: the transfer ends after the item it is copying.
        case windowsStop
        /// «Поставить, как было на Windows»: only on this click.
        case windowsApplySelection
        /// «Скопировать пачку»: the next line of the plan, as many commands as the console takes.
        case copyConsoleBatch
        /// «Сбросить»: what was found about the console is forgotten.
        case resetConsoleCalibration
        /// Reads the Steam log for the line copied last (the regular look does it too).
        case checkConsoleBatch
        /// «Подписки в Steam», «Избранное в Steam».
        case openSteamPage(SteamListPage)

        // Increment 11, round 1: the skeleton (AppModel+Skeleton.swift).
        /// «Отмена»: the agent puts back what every display showed when the window opened
        /// (`snapshot restore`). The window closes afterwards.
        case cancelChanges
        /// «ОК»: the snapshot is dropped. The window closes afterwards.
        case acceptChanges
        /// The display the grid acts on (nil: every display).
        case setTargetDisplay(UInt32?)
        /// «Перезапустить Steam» (the status bar, «Настройки»): quit the client, have the row
        /// helper write the launch entry again, start the client.
        case restartSteam
        /// «Открывать страницу в Steam при подписке».
        case setOpenSteamPageOnSubscribe(Bool)

        // 1.1.1: the row keeps itself (AppModel+RowKeeper.swift).
        /// `--steam-row-reset`: the keeper found the row reset while the client runs.
        /// `processForPanel`: the process was started only for the panel.
        case steamRowReset(processForPanel: Bool)
        /// «Перезапустить Steam» of the panel.
        case rowPanelRestart
        /// «Возвращать кнопку «ЗАПУСТИТЬ» в Steam»: the setting, then service install or remove.
        case setSteamRowKeep(Bool)
        /// «Когда Steam убирает кнопку «ЗАПУСТИТЬ»»: `ask`, `restart` or `nothing`.
        case setSteamRowOnReset(String)
        /// Asks the service for its state («Настройки → Общее»).
        case steamRowServiceStatus
        /// At the application's start: the service is installed when this is the installed
        /// bundle, the setting is on and the row is installed.
        case ensureSteamRowService

        // Increment 11, round 1: the tab «Мастерская» as a grid (AppModel+WorkshopGrid.swift).
        /// The first look at the tab: the stored filter, then page 1.
        case workshopOpen
        /// A key in the search box: the query goes 650 ms after the last one, from page 1.
        case workshopSearch(String)
        case workshopExactPhrase(Bool)
        /// An entry of the sort pop-up, by Wallpaper Engine's name (`top_rated`, `trend_year`, …).
        case workshopSort(String)
        /// One box of the filter panel; `group` is the raw value of `WorkshopFilter.Group`.
        case workshopFilterBox(group: String, tag: String, on: Bool)
        /// «Все» / «Ничего» for these boxes of a group.
        case workshopFilterAll(group: String, tags: [String], on: Bool)
        case workshopResetFilters
        /// The answer to the age question: a birth date, or nil for «Отмена».
        case workshopAgeAnswer(year: Int, month: Int, day: Int)
        case workshopAgeCancel
        case workshopPage(Int)
        /// «Перезагрузка»: the page is asked of Steam again, past the ten-minute memory.
        case workshopReload
        case workshopSelect([String])
        /// «Подписаться» for these files (one: its page opens in the Steam client).
        case workshopSubscribe([String])
        /// 1.1.0: «Подписаться на оба» — a preset and the wallpaper it needs, in one helper run. When
        /// the one-click way falls back, the preset's page opens (Steam asks about the base there).
        case workshopSubscribePreset(preset: String, base: String)
        /// «Отменить загрузку».
        case workshopCancelDownload(String)
        /// «Отписаться» (the window has asked first).
        case workshopUnsubscribe(String)
        /// The heart of these tiles: ours, kept in the library.
        case workshopFavourite([String], Bool)
        /// «Скопировать ссылку».
        case workshopCopyLink(String)
        /// «Комментировать», «Оценить в Steam…», «Открыть в Мастерской»: the file's page in the
        /// owner's Steam client.
        case workshopOpenInSteam(String)
        /// «Показать страницы Steam здесь» and back.
        case workshopShowSteamPages(Bool)
        case workshopToggleFilterPanel

        // Increment 11, round 2: the window and the settings as Wallpaper Engine.
        // «Установлено» (AppModel+Installed.swift).
        /// «Фильтры»: shows or hides the filter column.
        case installedToggleFilterPanel
        /// A box of a group of the filter column (`InstalledFilter.Group` by its name).
        case installedFilterBox(group: String, tag: String, on: Bool)
        /// «Все» / «Ничего» of a group.
        case installedFilterAll(group: String, tags: [String], on: Bool)
        /// A box of «Показать только» (`Approved`, `Audio responsive`, `Customizable`, or `Favourites`).
        case installedShowOnly(tag: String, on: Bool)
        case installedResetFilters
        /// The order, by Wallpaper Engine's name (`name`, `rating`, …), and its direction.
        case installedSort(String)
        case installedDescending(Bool)
        case installedPage(Int)
        /// «Вид ▸»: `small`, `medium`, `large`; and 50, 100 or 200 wallpapers a page.
        case installedTileSize(String)
        case installedPerPage(Int)
        // The playlist strip of the target display (AppModel+Strip.swift).
        /// «Добавить обои» / «Удалить обои» and the check box of a tile: the wallpapers go into
        /// the playlist of the target display, or out of it when all of them are in it.
        case stripToggle(keys: [String])
        /// The check box of a tile: `on` puts the wallpapers that are not in the playlist into it,
        /// off takes those that are out; the box's new state decides, not the mix of the keys
        /// (`stripCheckAction`).
        case stripCheck(keys: [String], on: Bool)
        /// «Добавить в плейлист» of the context menu: an entry each, also for one that is there.
        case stripAdd(keys: [String], at: Int?)
        case stripRemove(keys: [String])
        /// The × of a thumbnail.
        case stripRemoveEntry(Int64)
        /// A thumbnail dragged to another place (from 0).
        case stripMoveEntry(Int64, to: Int)
        case stripClear
        /// «Загрузить»: a saved playlist becomes the target display's.
        case stripLoad(String)
        /// «Сохранить»: the display's playlist under a name.
        case stripSave(String)
        /// «Настроить»; `truncate`: in the mode «День недели» only the first seven entries stay.
        case stripConfigure(PlaylistOptions, truncate: Bool)
        /// Deletes a saved playlist (the window asks first).
        case stripDeleteSaved(String)
        /// «Выбрать пресет» / «Удалить пресет» of a thumbnail.
        case stripEntryPreset(Int64, name: String?)
        /// The end of a thumbnail's part of the day in the mode «Время суток»; nil removes the marker.
        case stripEntryDayEnd(Int64, dayEnd: Double?)
        /// «Заменить подборкой»: the entry gets the wallpaper chosen in the grid.
        case stripReplaceEntry(Int64, key: String)
        /// A click on a thumbnail: the playlist plays from this entry.
        case stripPlayEntry(Int64)
        // «Настройки» (AppModel+AppSettings.swift).
        /// One rule of the agent behind a control of the window «Настройки».
        case setEngineSetting(EngineSetting, value: PropertyValue)
        /// «Низкое / Среднее / Высокое / Ультра».
        case applyQualityPreset(QualityPreset)
        /// The window «Настройки» opened: the values «Отмена» goes back to are taken.
        case settingsOpened
        /// «Отмена» of «Настройки»: every value back to what the window opened with.
        case settingsCancelled
        case settingsAccepted
        // «Мониторы», the bottom bar and the dialogs (AppModel+RoundTwo.swift).
        /// Windows «stop» and «play» for a display (capability `stop-play`).
        case stopPlayback(display: UInt32?)
        case play(display: UInt32?)
        /// «Удалить обои» of «Мониторы»: the wallpaper and the playlist leave the display.
        case removeWallpaper(display: UInt32?)
        /// «Безопасный запуск»: «ОК» shows the saved wallpapers again; the box is «Защита от сбоев».
        case safeStartAnswer(restore: Bool, protect: Bool)
        /// «Открыть оффлайн обои»: the files are imported and the first one is shown.
        case openOffline([String])
        /// «Применить ко всем обоям» with a box per option; `selection`: only these wallpapers.
        case applySharedToAll(itemID: String, options: [String], selection: [String]?)
        /// «Поделиться JSON'ом» → «Копировать»: Base64 of the text the dialog shows (`text`, as he
        /// may have edited it) on the clipboard; nil: of the values in force.
        case copySharedPreset(itemID: String, text: String? = nil)
        /// The text of «Поделиться пресетом» was changed and «ОК» pressed, or «Вставить».
        case applySharedPreset(itemID: String, text: String)

        // Increment 11, round 3 (AppModel+Explore.swift, AppModel+Related.swift,
        // AppModel+Updates.swift, AppModel+Automation.swift, AppModel+RoundThree.swift).
        // «Рекомендации».
        /// The first look at the tab: the rows, then the content of the first rows.
        case exploreOpen
        /// «Обновить»: the rows again, each asked of Steam again past the ten-minute memory.
        case exploreReload
        /// The content of one row (the window asks for the rows that come into view).
        case exploreLoadRow(String)
        /// ★ «Подписаться на список».
        case exploreFollow(String, Bool)
        /// 👍 / 👎 / back to neither: `like`, `dislike`, `none`.
        case exploreRate(String, String)
        /// «Подписки»: only the rows he follows and his own.
        case exploreFollowedOnly(Bool)
        /// «+»: `keyword`, `author` or `collection`, the value, and the order (a `WorkshopSort` name).
        case exploreAddRow(category: String, value: String, sort: String?)
        /// 🗑 of a row of his own.
        case exploreRemoveRow(String)
        /// «Больше»: the row as a query of the tab «Мастерская».
        case exploreMore(String)
        /// A tile of a row: its details on the right.
        case exploreSelect(rowID: String, id: String)
        // Related wallpapers, in the tab «Мастерская».
        /// «Просмотр (N) пресетов» of a Workshop wallpaper (a preset: of its base).
        case workshopShowPresets(id: String, title: String)
        /// «Просмотреть всё от {author} (N)».
        case workshopShowAuthor(steamID: String, name: String)
        /// The order of an author's files: `published_desc`, `published_votes`, `last_updated`.
        case workshopAuthorSort(String)
        /// A collection as a grid.
        case workshopShowCollection(id: String, title: String)
        /// The cross of the banner: back to the query of the filter panel.
        case workshopCloseRelated
        /// «Загрузить все» of a collection.
        case workshopDownloadAll
        /// The stub tile «Заблокированных обоев: N»: shows them (dimmed), or hides them again.
        case workshopShowBlocked(Bool)
        /// «Заблок. {author}» and «Разблок. {author}».
        case blockAuthor(steamID: String, name: String)
        case unblockAuthor(String)
        /// Reads the block list (the window «Заблокированные авторы»).
        case loadBlockedAuthors
        // Updates and the subscriptions.
        /// «Проверить обновления».
        case checkUpdates
        /// «Обновлять автоматически».
        case setAutomaticUpdates(Bool)
        /// «Обновить» of one wallpaper whose newer copy the client holds.
        case applyUpdate(String)
        /// «Сверить подписки со Steam».
        case checkSubscriptions
        // Application rules, hot keys, profiles (AppModel+Automation.swift).
        /// Reads the rules, the hot keys and the profiles of the library and hands what the agent
        /// takes to it.
        case loadAutomation
        /// «Добавить правило» (a new rule goes first), «Изменить», «Удалить», the order.
        case addAppRule(AppRule)
        case replaceAppRule(Int, AppRule)
        case removeAppRule(Int)
        case moveAppRule(from: Int, to: Int)
        /// A hot key of the dialog «Горячие клавиши» or of a wallpaper, playlist or profile.
        case setHotkey(Hotkey)
        case removeHotkey(action: String, value: String?, location: String?)
        /// «Сохранить профиль» (what every display shows now), «Загрузить профиль», and the rest.
        case saveProfile(String)
        case loadProfile(String)
        case deleteProfile(String)
        case renameProfile(String, to: String)
        // The first-run wizard and the small items (AppModel+RoundThree.swift).
        /// The wizard's «Готово» with what its pages chose.
        case wizardFinish(WizardChoices)
        /// «Пропустить»: the wizard is not shown again, nothing is changed.
        case wizardSkip
        /// «Установлено ▾ → Настроить заставку» (true) and back to the wallpapers.
        case installedScreensaverMode(Bool)
        /// «Совпадает с обоями» (true) / «Настраивается отдельно» (false).
        case screensaverMatchesWallpaper(Bool)
        /// A tile clicked while the grid chooses the screensaver.
        case screensaverChoose(String)
        /// «Открыть фоновое изображение»: a picture file is shown on the target display.
        case openPicture(String)
        /// A `file` or `directory` property of a web wallpaper: the file or folder he chose.
        case setFileProperty(itemID: String, name: String, path: String?)
        /// «Сбросить настройки»: every setting of «Настройки» back to Wallpaper Engine's default.
        case resetSettings
        /// «Выцветание» for changes made in the window.
        case setFadeTransition(Bool)
        /// The theme of the window: `system`, `light`, `dark`.
        case setTheme(String)
        // 1.1.0 (AppModel+Look.swift, AppModel+FastWorkshop.swift, AppModel+OneClick.swift).
        /// Shows or hides a side panel (`PanelKey`) and remembers it.
        case togglePanel(String)
        /// «Обычная», «Зимняя», «Авто по сезону» (`plain`, `winter`, `seasonal`).
        case setWindowSkin(String)
        /// «Падающий снег».
        case setSnowfall(Bool)
        /// The pointer rested 400 ms on a tile of «Мастерская»: its item page is asked ahead.
        case workshopHover(String)
        /// The thumbnails of the shown page have arrived: the next page may be asked ahead.
        case workshopPrefetch
        /// The tab «Мастерская» is on screen (true) or not: nothing is asked ahead while it is not.
        case workshopVisibility(Bool)
    }

    /// A long piece of work with a count, for the progress bar.
    public struct ProgressInfo: Equatable, Sendable {
        public var text: String
        public var done: Int
        public var total: Int
    }

    public let paths: AppPaths
    let transport: any AgentTransport
    let jobs: any AgentJobControlling
    /// Seconds between two tries while waiting for the agent to answer or to go.
    let pollInterval: TimeInterval
    let startTimeout: TimeInterval

    /// The library, the Steam bridge and the Workshop client behind one door.
    public let library: LibraryService

    public internal(set) var agent: AgentStatus = .unknown
    /// Review fix: why the last «Остановить» left the agent running, or nil (for launch.log).
    public internal(set) var lastStopFailure: String?
    public private(set) var jobStatus: JobStatus?
    public private(set) var message: Message?
    public private(set) var loginItemEnabled: Bool
    /// The item a `set` is under way for.
    public private(set) var applyingItemID: String?
    /// Actions that have not finished.
    public internal(set) var busyCount = 0
    /// An `audio-permission` request is out (the agent waits up to 300 s for the owner's answer
    /// to macOS): «Запросить разрешение» is not offered again until its reply is in.
    public internal(set) var askingAudioPermission = false

    // The library, as the window draws it.
    /// The wallpapers the filter lets through, in the chosen order.
    public internal(set) var items: [LibraryEntry] = []
    public internal(set) var filter = LibraryFilter()
    /// Every wallpaper the library knows, whatever the filter says.
    public internal(set) var totalCount = 0
    public internal(set) var presentCount = 0
    public internal(set) var missingCount = 0
    public internal(set) var collections: [CollectionInfo] = []
    /// Increment 7: every wallpaper of the library that is here and can play, by title, for the
    /// pop-ups of «Мониторы» and «Заставка» (`loadWallpaperChoices`; the grid's `items` follow
    /// its filter, these do not).
    public internal(set) var wallpaperChoices: [LibraryEntry] = []
    /// True while a sheet that offers them is open: every reading of the library reads them too.
    public var wantsWallpaperChoices = false
    /// The playlists of the library with their wallpapers in order.
    public internal(set) var playlists: [PlaylistInfo] = []
    /// Playlists whose content changed since the agent was last given them: every display that
    /// plays one of them gets it again when the action that changed it has ended.
    var playlistsToResend: Set<String> = []
    /// Playlists that were renamed (old name key to new name): displays still report the old name.
    /// Recorded after the library was read again, so that `playlists` knows the new name by the
    /// time a handover looks for it.
    var renamedPlaylists: [String: String] = [:]
    /// Playlists that one display alone is due to get again, by display id: the library took the
    /// sound of a wallpaper from another display, and this display's own copy of the playlist
    /// still holds the sound of before (AppModel+SoundFollow.swift). Handed over without a message.
    var soundHandovers: [UInt32: Set<String>] = [:]
    /// The reading of the library that `playlists` holds (a value of `reloadGeneration`). While it
    /// is not the newest reading asked for, `playlists` may be older than a change just made.
    var playlistsReading = 0

    // The sound of playlist items, which the agent's menu changes too (AppModel+SoundFollow.swift).
    /// The sound choices the window made, by item key, each until it is in force at the agent
    /// and from then on with the moment it settled.
    var windowSound: [String: WindowSoundChoice] = [:]
    /// Grows whenever a sound choice of the window settles. A status is ordered against those
    /// choices by the value this had when the status was asked for.
    var soundClock = 0
    /// Actions of the window that change a sound and have not ended.
    var soundActionsInFlight = 0
    /// Those of them that are still carrying their change out: the choice is not noted yet, so no
    /// status may decide a sound meanwhile. (Once it is noted, the open choice itself guards its
    /// wallpaper, and the look that goes before the handover of that action may follow the others.)
    var soundChoicesInTheMaking = 0
    /// Looks at the agent, counted as they are asked for, and the newest one the library followed:
    /// a status that was asked for before one that was already followed is not followed after it.
    var lookCount = 0
    var followedLook = 0
    /// The agent's `muted` the library was last compared with, by item key: the library is asked
    /// again only when the agent reports another value.
    var followedSound: [String: Bool] = [:]
    var soundFollowRunning = false
    /// Statuses that wait for the one that is being followed: one after the other.
    var soundFollowWaiters: [CheckedContinuation<Void, Never>] = []
    /// How many sound choices the library took from the agent since the application started.
    public internal(set) var soundFollowed = 0
    public internal(set) var base: BaseState = .missing
    /// False until the library was read for the first time.
    public internal(set) var libraryLoaded = false
    /// Why the library could not be opened, when it could not.
    public internal(set) var libraryFailure: String?
    public internal(set) var steam = SteamStatus()
    /// False until the Steam folders were looked at for the first time.
    public internal(set) var steamChecked = false
    /// What the last import from Steam took, for the live line of the panel.
    public internal(set) var lastSteamNote: String?
    public internal(set) var wanted = WantedSummary()
    public internal(set) var progress: ProgressInfo?
    public internal(set) var metadataRunning = false
    public internal(set) var importRunning = false
    /// Actions under way that copy or delete files of the library (an import, a removal, an
    /// import from Steam by the button). The application does not end in the middle of one.
    public internal(set) var fileWorkCount = 0
    var fileWorkWaiters: [CheckedContinuation<Void, Never>] = []
    /// A quit was held back until the library is done with its files; the next request goes through.
    public internal(set) var quitHeld = false
    /// Called on the main actor when the quit that was held back may go on.
    public var onQuitReady: (() -> Void)?

    // The settings panel.
    /// What the library says about the wallpaper the panel shows; nil when the panel is empty.
    public internal(set) var settingsSubject: SettingsSubject?
    /// 1.1.1 touch-up: the item pages of installed Workshop files the details have shown (author,
    /// avatar, stars), by Workshop id; and the ids asked of Steam in this run.
    public internal(set) var installedItemPages: [String: WorkshopItemDetails] = [:]
    var installedItemPagesAsked: Set<String> = []
    /// False in the tests and the self-test steps that count the Workshop's requests.
    public var fetchesInstalledItemPages = true
    /// The wallpaper the panel was asked to show (its subject may still be on its way).
    public internal(set) var settingsItemID: String?
    var settingsGeneration = 0

    // The tab «Мастерская».
    /// The site the tab shows. The self-test puts a stub of it behind a scheme of its own.
    public var workshopSite = WorkshopSite()
    /// The page the tab shows, with the bar of an item page; nil until the tab was opened.
    public internal(set) var workshopPage: WorkshopPage?
    var workshopGeneration = 0
    /// What the Web API said about the files of the pages that were visited, for this run.
    var workshopFacts: [String: WorkshopFacts] = [:]

    /// Called on the main actor after every change.
    public var onChange: (() -> Void)?
    /// Round 3: a related view (presets, an author's files, a collection, a row's «Больше») was
    /// asked for: the window shows the tab «Мастерская».
    public var onShowWorkshop: (@MainActor () -> Void)?
    /// Round 3: the theme of the window changed (the window sets its appearance).
    public var onThemeChange: (@MainActor () -> Void)?
    /// Puts text on the clipboard. The window sets it; without it a copy action fails and says so.
    public var copyText: (@MainActor (String) -> Bool)?
    /// Opens an address with the system. The window sets it. The model passes only these
    /// addresses, each on the owner's click alone: the Steam console (`openSteamConsole`), the
    /// page of a Workshop item in the Steam client (`unsubscribeInSteam`), the owner's
    /// subscriptions and favourites pages through `steam://openurl/` (`openSteamPage`, increment
    /// 9; `SteamAddresses` names all four steam:// addresses) and the pane of System Settings for
    /// the system-audio permission (`openAudioSettings`).
    public var openAddress: (@MainActor (URL) -> Bool)?
    /// Shows an address in the tab «Мастерская» (the window sets it): the item page, the
    /// author's files, the search for presets.
    public var showWorkshopAddress: (@MainActor (URL) -> Void)?
    /// 1.1.1 touch-up: brings the tab «Мастерская» forward (its grid shows a related view).
    public var showWorkshopPane: (@MainActor () -> Void)?
    /// Called after the quick look at the live level (`refreshAudioLevel`): only the levels are
    /// drawn again.
    public var onAudioLevel: (@MainActor () -> Void)?

    // «Удалить Driftglass…» (increment 8, AppModel+Uninstall.swift).
    /// What the removal works on: the application's own folder, job, agent and bundle, set by
    /// `main.swift`; the self-test puts a throw-away one in its place. nil: not offered.
    public var uninstallTarget: UninstallTarget?
    /// The sheet's state: the survey, the library switch, the work under way, the last report.
    public internal(set) var uninstall = UninstallState()
    /// Called on the main actor when the removal is complete: the application quits.
    public var onUninstalled: (@MainActor (UninstallReport) -> Void)?
    /// True while (and after) the application's own folder is being removed: no action and no
    /// regular look writes into it any more.
    public internal(set) var frozenForRemoval = false
    /// A quit was asked for while the removal ran: it goes on when the removal has ended.
    public internal(set) var quitHeldForRemoval = false
    var uninstallSurveyGeneration = 0

    // Increment 9 (AppModel+Windows.swift).
    /// The sheet «Перенести с Windows».
    public internal(set) var windows = WindowsTransferState()
    var windowsScanGeneration = 0
    /// Raised by «Остановить»; the transfer asks it between items.
    var windowsCancel: CancelFlag?
    /// What the library knows about the console of the Steam client.
    public internal(set) var calibration = ConsoleCalibration()
    /// The line copied last, while the log has not shown what the console did with it.
    public internal(set) var pendingBatch: PendingConsoleBatch?
    /// The plan per item, from the Steam log and the library.
    public internal(set) var downloadReport = DownloadProgressReport()

    // Increment 11, round 1: the skeleton (AppModel+Skeleton.swift).
    /// What the window remembers between runs besides the library.
    public internal(set) var windowState = WindowState()
    /// The display the owner chose for the grid; followed only while it is connected.
    var targetChoice: UInt32?
    /// Why the wallpapers are not running, when starting them failed (the banner says it).
    public internal(set) var engineFailure: String?
    /// The tile clicked last while a `set` is under way: only it is sent next.
    var pendingClick: String?
    var clickLoopRunning = false
    /// The loop that sends the clicks, while it runs: «ОК», «Отмена» and a double click wait for it.
    var clickTask: Task<Void, Never>?
    /// How the last `set` of a wallpaper ended (`apply`), and the message it left.
    var applyOutcome: ApplyOutcome?
    /// True from the first `snapshot take` that the agent accepted until the window let go of it.
    public internal(set) var snapshotTaken = false
    /// The window asked for the snapshot (it is open): while none is held, the first status that
    /// answers with the capability takes it, unless this window changed what a display shows.
    var snapshotWanted = false
    var snapshotTaking = false
    /// The window changed what a display shows since it opened (a `set`, a playlist, a stop): a
    /// snapshot taken from now on would no longer hold what the displays showed at the start.
    var changedSinceOpen = false
    /// The agent answered `no-snapshot` to «Отмена»: it started anew since the window opened.
    var snapshotLost = false
    /// «ОК» or «Отмена» is under way: a click on a tile is not sent any more.
    var sessionEnding = false
    /// What a wallpaper without a saved choice gets for its sound (rule 8 of increment 11): it
    /// plays at volume 50, as on Windows. Tests and the self-test, which must never be heard on
    /// this Mac, put `.silent` here.
    public var soundDefault = SoundDefault.wallpaperEngine
    /// What the last look at the Steam client found.
    public internal(set) var client: ClientLook?
    /// The rows of `downloads` that are not done and not cancelled, as last read.
    public internal(set) var downloadJobs: [DownloadJob] = []
    /// What the window's own last run of the row helper said.
    public internal(set) var ownRowReport: OwnRowReport?
    /// «Перезапустить Steam» while it runs.
    public internal(set) var steamRestart: SteamRestartPhase?
    /// The row helper next to the application; nil outside a bundle (and in the self-test until
    /// it puts a stand-in in).
    public var steamRowHelper: (any SteamRowHelping)?
    /// Starts the Steam client (the window: `NSWorkspace`); only at the end of «Перезапустить Steam».
    public var startSteam: (@MainActor () -> Bool)?
    /// How long «Перезапустить Steam» waits for the client to end, and between two looks.
    public var steamExitTimeout: TimeInterval = 60
    public var steamExitPoll: TimeInterval = 0.5

    // 1.1.1: the row keeps itself (AppModel+RowKeeper.swift).
    /// The keeper's service (`driftglass-steamrow service …`): set by `main.swift` only for the
    /// installed bundle with the real folders; the self-test and the tests put a scripted one in.
    /// nil: the service is not managed from this build.
    public var steamRowService: (any SteamRowServiceRunning)?
    /// What the service said last (status, install or remove).
    public internal(set) var steamRowServiceState: SteamRowServiceState?
    /// `<support>/steamrow-settings.json` as last read or written.
    public internal(set) var steamRowSettings = SteamRowSettings()
    /// The panel of a reset row, while it is open.
    public internal(set) var rowPanel: RowResetPanel?
    /// Asks the Steam client to close as ⌘Q in Steam does (`NSRunningApplication.terminate` of
    /// `com.valvesoftware.steam`): only from «Закрыть Steam» of the panel, on his click. The window
    /// sets it; the self-test and the tests put a recording stand-in in. Nothing ever kills Steam.
    public var terminateSteam: (@MainActor () -> Bool)?
    /// Which applications the tail of the client's `content_log.txt` says run or update. nil: the
    /// library's Steam root is read through LibraryKit (`SteamContentLog`).
    public var appsRunningInSteam: (@Sendable () throws -> [Int])?
    /// Called on the main actor when the panel has been closed (a process started only for the
    /// panel ends then).
    public var onRowPanelClosed: (@MainActor () -> Void)?
    /// False in a process started only for the panel: the restart does not look at the Steam
    /// folders afterwards (no Steam watch there).
    public var lookAfterRestart = true
    /// «Отмена» of the panel (offered with «Закрыть Steam» once the client has outlasted the wait).
    var rowRestartCancelled = false
    /// A request to end the application arrived while «Перезапустить Steam» ran (Steam's own
    /// «ЗАКРЫТЬ» of Wallpaper Engine, which `steam://exit` causes, ⌘Q, a signal): it is held until
    /// the restart has ended, because Steam was asked to quit on this click and is started again
    /// first (`answerQuit`, `.afterSteamRestart`).
    public internal(set) var quitHeldForRestart = false
    /// The held quit waits for the panel of the restart to close (its result is read first).
    public internal(set) var quitAfterRowPanel = false
    /// Seconds a panel of its own process shows a restart that went well before the process ends
    /// (tests shorten it).
    public var rowPanelLinger: TimeInterval = 4

    // Increment 11, round 1: the tab «Мастерская» as a grid (AppModel+WorkshopGrid.swift).
    public internal(set) var workshop = WorkshopTabState()
    var workshopBrowseGeneration = 0
    var workshopSearchGeneration = 0
    var workshopDetailsGeneration = 0
    var workshopSaveGeneration = 0
    /// A key was typed into the search box and its query has not gone yet.
    var workshopSearchWaiting = false
    /// The filter state changed and is not stored yet.
    public internal(set) var workshopFilterUnsaved = false
    /// Seconds after the last key before the search goes, and after the last change before the
    /// filter state is stored (650 ms and 1 s; tests shorten them).
    public var workshopSearchDelay: TimeInterval = 0.65
    public var workshopSaveDelay: TimeInterval = 1.0
    // 1.1.0: the fast Workshop (AppModel+FastWorkshop.swift).
    /// Seconds after the last click of a box, «Все», «Ничего» or the order before the query goes
    /// (300 ms; tests shorten it).
    public var workshopFilterDelay: TimeInterval = 0.3
    var workshopFilterGeneration = 0
    /// A box was clicked and its query has not gone yet.
    var workshopFilterWaiting = false
    /// The request of the page being loaded; a newer question cancels it.
    var workshopLoadTask: Task<WorkshopBrowsePage, any Error>?
    /// The next page asked ahead, and the query it was asked for.
    var workshopPrefetchTask: Task<Void, Never>?
    var workshopPrefetchedKey: String?
    /// How many item pages were asked ahead for a resting pointer in this page view (at most
    /// `workshopHoverLimit`), and the one in flight.
    var workshopHoverCount = 0
    var workshopHoverTask: Task<Void, Never>?
    /// The tab «Мастерская» is on screen: only then is anything asked ahead.
    public internal(set) var workshopVisible = false
    /// One-click «Подписаться» (AppModel+OneClick.swift): the helper of the Steam client's own
    /// Steamworks library; nil: today's Steam page. The window sets it in a bundle; tests give a
    /// scripted runner.
    public var steamUGC: SteamUGCClient?
    /// What the client says about the files it fetches for a one-click subscription, by id.
    public internal(set) var workshopProgress: [String: WorkshopDownloadProgress] = [:]
    var workshopFollowTasks: [String: Task<Void, Never>] = [:]
    /// Files whose subscription was ended in one click (the helper's UnsubscribeItem) while the
    /// library waits for the client to drop them: a «Подписаться» before that must ask Steam again,
    /// since Steam no longer holds the subscription. Kept for this run of the window only.
    var oneClickUnsubscribed: Set<String> = []
    /// Today, for the age question (tests set a fixed day).
    public var today: @Sendable () -> Date = { Date() }

    // Increment 11, round 2.
    /// The tab «Установлено»: the filter column, the order, the page, the tile size.
    public internal(set) var installed = InstalledTabState()
    var installedSaveGeneration = 0
    /// The state of the filter column changed and is not stored yet.
    public internal(set) var installedFilterUnsaved = false
    /// The playlist of the display the strip shows; nil until it was read.
    public internal(set) var strip: StripData?
    /// The saved playlists by name, for «Загрузить».
    public internal(set) var savedPlaylistNames: [String] = []
    /// The item keys of each display's playlist, by display key.
    var stripKeys: [String: [String]] = [:]
    /// Displays (by key) whose playlist changed in the library since the agent got it.
    var stripsToResend: Set<String> = []
    /// Displays whose playlist was changed while no wallpapers answered: it begins when they do.
    var stripsToStart: Set<String> = []
    var stripGeneration = 0
    /// The values the window «Настройки» opened with; nil while it is closed.
    public internal(set) var settingsBaseline: SettingsBaseline?
    /// «Безопасный запуск» was answered for this start of the agent (its pid).
    var safeStartAnsweredFor: Int32?
    /// What was written into `agent-catalog.json` last.
    var catalogueWritten: Data?
    /// What the catalogue written last was made from (`writeCatalogue`).
    var catalogueStampWritten: String?
    /// How many times the catalogue was resolved from the library (for the tests).
    var catalogueBuilds = 0
    var catalogueGeneration = 0
    /// The text «Поделиться пресетом» shows (`sharedPresetText`).
    public internal(set) var sharedPreset: SharedPresetView?

    // Increment 11, round 3.
    /// The tab «Рекомендации».
    public internal(set) var explore = ExploreTabState()
    var exploreGeneration = 0
    var exploreDetailsGeneration = 0
    /// The marks «Обновление» of the present Workshop items, by item key, and the state of the
    /// last check.
    public internal(set) var updates = UpdatesState()
    /// Starts the daily check of the Workshop (once a day, at a look at the Steam client). The
    /// window has it; the unit tests switch it off.
    public var dailyUpdateCheck = true
    /// The application rules, the hot keys and the profiles as the library keeps them.
    public internal(set) var automation = AutomationState()
    /// What was handed to the agent last, so that an unchanged list is not sent again.
    var appRulesSent: String?
    var hotkeysSent: String?
    /// The agent (by its pid) the rules and the hot keys were handed to after its start.
    var automationSentTo: Int32?
    /// Authors whose count of files was asked in this run (`learnAuthorCount`).
    var authorCountsAsked: Set<String> = []
    /// The authors he blocked (the window «Заблокированные авторы»), newest first.
    public internal(set) var blockedAuthors: [BlockedAuthor] = []
    /// The first-run wizard: shown on a library this build made new.
    public internal(set) var wizardWanted = false
    /// «Установлено ▾ → Настроить заставку»: the grid chooses the screensaver.
    public internal(set) var screensaverMode = false
    /// Lists the applications that run, for the editor of the application rules (the window: the
    /// running applications of `NSWorkspace`; tests give their own).
    public var runningApplications: (@MainActor () -> [RunningApplication])?
    /// Where «Открыть фоновое изображение» keeps its copies of pictures.
    public var picturesDirectory: URL { paths.supportDirectory.appendingPathComponent("pictures", isDirectory: true) }

    var restoreSkippedSaidFor: Int32?
    private var messageSerial = 0
    var pending: [Task<Void, Never>] = []
    /// The changes of the window «Настройки» run one after another, in the order they were
    /// made, and «Отмена» after every one made before it (`Action.queuesWithSettings`).
    var settingsQueue: Task<Void, Never>?
    var reloadGeneration = 0
    var progressToken = 0
    var steamLookRunning = false

    public init(paths: AppPaths, transport: any AgentTransport, jobs: any AgentJobControlling,
                library: LibraryService? = nil, pollInterval: TimeInterval = 0.25, startTimeout: TimeInterval = 20) {
        self.paths = paths
        self.transport = transport
        self.jobs = jobs
        self.library = library ?? LibraryService(environment: .standard(paths: paths))
        self.pollInterval = pollInterval
        self.startTimeout = startTimeout
        self.loginItemEnabled = jobs.loginItemEnabled
        self.windowState = WindowState.load(from: paths.windowState)
        seedPanels()
    }

    public var snapshot: AgentSnapshot? {
        if case .running(let snapshot) = agent { return snapshot }
        return nil
    }

    public var displays: [DisplayInfo] { snapshot?.displays ?? [] }
    public var isBusy: Bool { busyCount > 0 }

    /// One line about the agent for the top of the window.
    public var agentLine: String {
        switch agent {
        case .unknown:
            return Text.agentUnknown
        case .notRunning:
            if let job = jobStatus, job.loaded, !job.running { return Text.agentJobLoadedNotRunning }
            return Text.agentNotRunning
        case .running(let snapshot):
            var line = Text.agentRunning(pid: snapshot.pid, megabytes: snapshot.footprintBytes.map { Double($0) / 1_048_576 })
            if let job = jobStatus, !job.loaded { line += " · " + Text.agentOutsideLaunchd }
            if let job = jobStatus, job.loaded, job.restartsOnFailure { line += " · " + Text.agentRestartRule }
            return line
        }
    }

    // MARK: - Actions

    /// Starts an action and returns at once. Every control of the window ends here.
    @discardableResult
    public func perform(_ action: Action) -> Task<Void, Never> {
        // While the application's own folder is being removed nothing may write into it again.
        guard !frozenForRemoval else { return Task {} }
        // A change of «Настройки» waits for the ones made before it, so that «Отмена» compares
        // and restores only after everything it is to take back has been carried out.
        let queued = action.queuesWithSettings
        let before = queued ? settingsQueue : nil
        let task = Task { [weak self] in
            await before?.value
            guard let self else { return }
            await self.execute(action)
        }
        if queued { settingsQueue = task }
        pending.append(task)
        return task
    }

    /// Waits until every action started so far has finished.
    public func waitUntilIdle() async {
        while !pending.isEmpty {
            let task = pending.removeFirst()
            await task.value
        }
    }

    public func execute(_ action: Action) async {
        let serial = message?.serial
        // While the window changes a sound, no status decides the sound of a wallpaper.
        let sound = action.changesSound
        if sound {
            soundActionsInFlight += 1
            soundChoicesInTheMaking += 1
        }
        await carryOut(action)
        if sound { soundChoicesInTheMaking -= 1 }
        // A playlist that plays on a display and was changed by this action (its wallpapers, its
        // settings, or the saved settings of one of its wallpapers) is handed to the agent again.
        await flushPlaylistResends(since: serial)
        // Round 2: the same for the playlists of the displays (the strip).
        await flushStripResends()
        if sound { soundActionsInFlight -= 1 }
        // A sound choice of the window is in force at the agent now, or stays open until one answers.
        await settleWindowSound()
    }

    private func carryOut(_ action: Action) async {
        switch action {
        case .refresh:
            await look(includeJob: true)
        case .reloadLibrary:
            await reloadEverything()
        case .apply(let itemID, let display):
            await apply(itemID: itemID, display: display)
        case .pause(let display):
            await control(.pause(display: display), success: Text.donePaused)
        case .resume(let display):
            await control(.resume(display: display), success: Text.doneResumed)
        case .stop(let display):
            await control(.stop(display: display), success: Text.doneStopped)
        case .sound(let display, let on):
            await setSound(display: display, on: on)
        case .startAgent:
            await startAgent(quiet: false)
            // Started from the banner: what shows now is what «Отмена» goes back to.
            await takeSnapshot()
        case .stopAgent:
            await stopAgent()
        case .setLoginItem(let enabled):
            await setLoginItem(enabled)
        case .showSettings(let itemID):
            await showSettings(itemID: itemID)
        case .setProperty(let itemID, let name, let value):
            await setProperty(itemID: itemID, name: name, value: value)
        case .resetProperties(let itemID, let options):
            await resetProperties(itemID: itemID, options: options)
        case .setNetwork(let itemID, let allowed):
            await setNetwork(itemID: itemID, allowed: allowed)
        case .setItemSound(let itemID, let on):
            await setItemSound(itemID: itemID, on: on)
        case .setOption(let itemID, let name, let value):
            await setOption(itemID: itemID, name: name, value: value)
        case .resetOptions(let itemID, let names):
            await resetOptions(itemID: itemID, names: names)
        case .setEngine(let itemID, let engine):
            await setEngine(itemID: itemID, engine: engine)
        case .setRule(let name, let value):
            await setRule(name, value: value)
        case .savePreset(let itemID, let name):
            await savePreset(itemID: itemID, name: name)
        case .loadPreset(let itemID, let name):
            await loadPreset(itemID: itemID, name: name)
        case .deletePreset(let itemID, let name):
            await deletePreset(itemID: itemID, name: name)
        case .loadPresetText(let itemID, let text, let source):
            await loadPresetText(itemID: itemID, text: text, from: source)
        case .sharePreset(let itemID):
            // Round 2: the text for the dialog «Поделиться пресетом» (`sharedPreset`).
            await makeSharedPreset(itemID: itemID)
        case .applyOptionsToAll(let itemID):
            await applyOptionsToAll(itemID: itemID)
        case .resetAll(let itemID):
            await resetAll(itemID: itemID)
        case .openInWorkshop(let itemID):
            await openInWorkshop(itemID: itemID)
        case .copyWorkshopLink(let itemID):
            await copyWorkshopLink(itemID: itemID)
        case .unsubscribeInSteam(let itemID):
            await unsubscribeInSteam(itemID: itemID)
        case .showAuthorWorks(let itemID):
            await showAuthorWorks(itemID: itemID)
        case .showWorkshopPresets(let itemID):
            await showWorkshopPresets(itemID: itemID)
        case .requestAudioPermission:
            await requestAudioPermission()
        case .openAudioSettings:
            openAudioSettings()
        case .setLayout(let layout):
            await setLayout(layout)
        case .setScreensaver(let change):
            await setScreensaver(change)
        case .showScreensaver:
            await showScreensaver()
        case .loadWallpaperChoices:
            await loadWallpaperChoices()
        case .surveyUninstall:
            await surveyUninstall()
        case .setUninstallLibrary(let on):
            setUninstallLibrary(on)
        case .uninstall:
            await runUninstall()
        case .createPlaylist, .createPlaylistFromCollection, .renamePlaylist, .deletePlaylist, .addToPlaylist, .removeFromPlaylist,
             .movePlaylistItem, .setPlaylistOptions, .assignPlaylist, .playlistNext, .playlistPrevious:
            await executePlaylist(action)
        case .workshopVisited, .workshopAdd, .workshopCopyCommand, .workshopImportCollection:
            await executeWorkshop(action)
        case .windowsScan, .windowsSetPart, .windowsTransfer, .windowsStop, .windowsApplySelection, .copyConsoleBatch,
             .resetConsoleCalibration, .checkConsoleBatch, .openSteamPage:
            await executeWindows(action)
        case .cancelChanges, .acceptChanges, .setTargetDisplay, .restartSteam, .setOpenSteamPageOnSubscribe:
            await executeSkeleton(action)
        case .steamRowReset, .rowPanelRestart, .setSteamRowKeep, .setSteamRowOnReset, .steamRowServiceStatus, .ensureSteamRowService:
            await executeRowKeeper(action)
        case .workshopOpen, .workshopSearch, .workshopExactPhrase, .workshopSort, .workshopFilterBox, .workshopFilterAll, .workshopResetFilters,
             .workshopAgeAnswer, .workshopAgeCancel, .workshopPage, .workshopReload, .workshopSelect, .workshopSubscribe, .workshopSubscribePreset, .workshopCancelDownload,
             .workshopUnsubscribe, .workshopFavourite, .workshopCopyLink, .workshopOpenInSteam, .workshopShowSteamPages, .workshopToggleFilterPanel:
            await executeWorkshopGrid(action)
        case .installedToggleFilterPanel, .installedFilterBox, .installedFilterAll, .installedShowOnly, .installedResetFilters, .installedSort,
             .installedDescending, .installedPage, .installedTileSize, .installedPerPage:
            await executeInstalled(action)
        case .stripToggle, .stripCheck, .stripAdd, .stripRemove, .stripRemoveEntry, .stripMoveEntry, .stripClear, .stripLoad, .stripSave, .stripConfigure,
             .stripDeleteSaved, .stripEntryPreset, .stripEntryDayEnd, .stripReplaceEntry, .stripPlayEntry:
            await executeStrip(action)
        case .setEngineSetting, .applyQualityPreset, .settingsOpened, .settingsCancelled, .settingsAccepted:
            await executeAppSettings(action)
        case .stopPlayback, .play, .removeWallpaper, .safeStartAnswer, .openOffline, .applySharedToAll, .copySharedPreset, .applySharedPreset:
            await executeRoundTwo(action)
        case .exploreOpen, .exploreReload, .exploreLoadRow, .exploreFollow, .exploreRate, .exploreFollowedOnly, .exploreAddRow, .exploreRemoveRow,
             .exploreMore, .exploreSelect:
            await executeExplore(action)
        case .workshopShowPresets, .workshopShowAuthor, .workshopAuthorSort, .workshopShowCollection, .workshopCloseRelated, .workshopDownloadAll,
             .workshopShowBlocked, .blockAuthor, .unblockAuthor, .loadBlockedAuthors:
            await executeRelated(action)
        case .checkUpdates, .setAutomaticUpdates, .applyUpdate, .checkSubscriptions:
            await executeUpdates(action)
        case .loadAutomation, .addAppRule, .replaceAppRule, .removeAppRule, .moveAppRule, .setHotkey, .removeHotkey, .saveProfile, .loadProfile,
             .deleteProfile, .renameProfile:
            await executeAutomation(action)
        case .wizardFinish, .wizardSkip, .installedScreensaverMode, .screensaverMatchesWallpaper, .screensaverChoose, .openPicture, .setFileProperty,
             .resetSettings, .setFadeTransition, .setTheme:
            await executeRoundThree(action)
        case .togglePanel, .setWindowSkin, .setSnowfall:
            await executeLook(action)
        case .workshopHover, .workshopPrefetch, .workshopVisibility:
            await executeFastWorkshop(action)
        default:
            await executeLibrary(action)
        }
    }

    /// What the application does when it starts: read the library, look at the job, and make sure
    /// launchd runs the agent of this bundle. The Steam folders are looked at by the first
    /// `steamWatch` (the window starts those; the self-test does it by hand). Opening the library
    /// clears up what a run that was cut short left in its folder; that is said last, so that it
    /// is what the owner reads.
    public func start(startAgent startIt: Bool) async {
        await loadInstalledState()
        await reloadLibrary(report: false)
        await loadTargetDisplay()
        await reloadWanted()
        // Round 3: «Обновлять автоматически», the rules, the hot keys and the profiles, and
        // whether this is a library this build made new (the first-run wizard).
        await readUpdateSettings()
        await readAutomation()
        await readWizardState()
        // 1.1.1: the keeper's settings («Настройки → Общее»).
        loadSteamRowSettings()
        if startIt {
            await startAgent(quiet: true)
        } else {
            await refresh(includeJob: true)
        }
        if case .success(let found?) = await library.run({ try $0.takeRecovery() }), !found.isEmpty {
            say(Text.recovered(found))
        }
    }

    // MARK: - Ending without leaving half a copy

    public enum QuitAnswer: Equatable, Sendable {
        case now
        /// Held back: `onQuitReady` is called when the library is done with its files.
        case afterFileWork
        /// Held back while «Удалить Driftglass…» works: the application quits when it has ended
        /// (`onUninstalled` after a complete removal, `onQuitReady` after one that stopped).
        case afterRemoval
        /// Held back while «Перезапустить Steam» runs (1.1.1): Steam was asked to quit on his click
        /// and is started again before the application ends. `onQuitReady` is called when the
        /// restart has ended, or, when its panel is open, when the panel has been closed.
        case afterSteamRestart
    }

    /// True while files of the library are being copied or deleted, by an action of the window or
    /// by the regular look at the Steam folders.
    public var fileWorkRunning: Bool { fileWorkCount > 0 || library.fileWorkInProgress }

    func beginFileWork() { fileWorkCount += 1 }

    func endFileWork() {
        fileWorkCount -= 1
        guard fileWorkCount == 0 else { return }
        let waiting = fileWorkWaiters
        fileWorkWaiters = []
        for waiter in waiting { waiter.resume() }
    }

    /// Returns when no action that writes files is under way and the library has let go of its files.
    public func waitForFileWork() async {
        while true {
            if fileWorkCount > 0 {
                await withCheckedContinuation { fileWorkWaiters.append($0) }
            }
            guard library.fileWorkInProgress else { break }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
    }

    /// What a request to end the application (Quit, closing the window, a signal) is answered
    /// with. While files of the library are being copied or deleted the first request is held
    /// back and said so; `onQuitReady` is called when the work has ended. A second request while
    /// the first is held goes through: what it cuts short is cleared up at the next start.
    public func answerQuit() -> QuitAnswer {
        // A removal cut short would leave the job gone, the folder half emptied and the
        // application not in the Trash: every request is held while it runs (it ends by itself).
        if uninstall.working {
            if !quitHeldForRemoval {
                quitHeldForRemoval = true
                say(Text.quitWaitsForUninstall)
            }
            return .afterRemoval
        }
        // Steam was asked to quit on this click (`steam://exit` also makes Steam end Wallpaper
        // Engine, whose launcher then asks this window to close): the restart ends first, so that
        // Steam is started again. A second request goes through.
        if steamRestart != nil, !quitHeldForRestart {
            quitHeldForRestart = true
            say(Text.quitWaitsForSteamRestart)
            return .afterSteamRestart
        }
        guard fileWorkRunning, !quitHeld else { return .now }
        quitHeld = true
        say(Text.quitWaitsForFileWork)
        Task { [weak self] in
            await self?.waitForFileWork()
            guard let self, self.quitHeld else { return }
            self.quitHeld = false
            self.onQuitReady?()
        }
        return .afterFileWork
    }

    /// Asks the agent for its state. Silent: only the state changes, never the message. Returns
    /// the state this very status carried (nil when the agent did not answer with one); `snapshot`
    /// may hold a newer one by the time the caller looks.
    @discardableResult
    public func refresh(includeJob: Bool) async -> AgentSnapshot? {
        let result = await send(.status, timeout: 3)
        let before = agent
        var answered: AgentSnapshot?
        switch result {
        case .success(let reply):
            if let state = reply.state {
                agent = .running(state)
                answered = state
            }
        case .failure(let error):
            // A reply that came late does not mean the agent is gone.
            if error.meansNotRunning || before == .unknown { agent = .notRunning }
        }
        if includeJob || sameCase(before, agent) == false {
            await refreshJob()
        }
        if before != agent { changed() }
        // The wallpapers answered only now (they were still starting when the window opened):
        // what they show is what «Отмена» goes back to, as long as this window changed nothing.
        if answered != nil { await takeSnapshotIfDue() }
        // Round 2: the strip belongs to the target display, which is known only with a status.
        if answered != nil { await followStripDisplay() }
        // Round 3: a new start of the agent gets the application rules and the hot keys.
        if answered != nil { await syncAutomationAfterStatus() }
        return answered
    }

    private func sameCase(_ left: AgentStatus, _ right: AgentStatus) -> Bool {
        switch (left, right) {
        case (.unknown, .unknown), (.notRunning, .notRunning), (.running, .running): return true
        default: return false
        }
    }

    private func refreshJob() async {
        let jobs = self.jobs
        let status = await Task.detached { () -> JobStatus in
            guard let loaded = jobs.loaded() else {
                return JobStatus(loaded: false, running: false, current: false, program: nil)
            }
            return JobStatus(loaded: true, running: loaded.isRunning, current: jobs.pointsAtCurrentAgent(loaded),
                             program: loaded.arguments.first ?? loaded.program, restartsOnFailure: loaded.restartsOnFailure)
        }.value
        let login = jobs.loginItemEnabled
        if status != jobStatus || login != loginItemEnabled {
            jobStatus = status
            loginItemEnabled = login
            changed()
        }
    }

    private func apply(itemID: String, display: UInt32?) async {
        // The grid's list follows its filter; «Мониторы» offers every wallpaper (increment 7).
        applyOutcome = nil
        // 1.1.1 touch-up: a wallpaper on another page or in a playlist (not on «Главная») is read
        // from the library's whole list, as «Мастерская» does it.
        if !items.contains(where: { $0.id == itemID }), !wallpaperChoices.contains(where: { $0.id == itemID }) { await loadWallpaperChoices() }
        guard let item = items.first(where: { $0.id == itemID }) ?? wallpaperChoices.first(where: { $0.id == itemID }) else {
            fail(Text.itemGone)
            applyOutcome = ApplyOutcome(item: itemID, applied: false, serial: messageSerial)
            return
        }
        var appliedNow = false
        defer { applyOutcome = ApplyOutcome(item: itemID, applied: appliedNow, serial: messageSerial) }
        guard item.isPresent, let folder = item.folderPath else {
            fail(Text.itemNotDownloaded(item.title, command: item.downloadCommand))
            return
        }
        // A program for Windows is in the library as what it is; nothing on a Mac can run it,
        // and the agent is not asked to try.
        if let refusal = Text.kindNotPlayable(item.kind, title: item.title) {
            fail(refusal)
            refusalShown = (item.id, messageSerial)
            return
        }
        applyingItemID = item.id
        say(Text.applying(item.title))
        // What the owner saved for this wallpaper comes back with it: its property values, its
        // sound and, for a web wallpaper, the permission to reach the outside network.
        let key = item.id
        var subject: SettingsSubject?
        if case .success(let found) = await library.run({ try $0.settingsSubject(key: key) }) { subject = found }
        let plan = ApplyPlan(subject: subject, kind: item.kind, sound: soundDefault)
        // Options and the engine travel only to an agent that lists the capability.
        let engine = plan.engineName(for: snapshot)
        // Round 2: a wallpaper of the display's playlist plays as the entry of that playlist
        // (the playlist goes on from it); any other wallpaper is shown on its own.
        if let entry = stripEntry(showing: item.id, on: display), await playStrip(from: entry, display: display, title: item.title) {
            applyingItemID = nil
            appliedNow = true
            _ = await library.run { try $0.recordApplied(key: key, display: display) }
            scheduleCatalogue()
            return
        }
        // Round 3: a wallpaper changed in the window fades in («Выцветание», `set-transition`).
        let fade = windowFade
        func setRequest(properties: [String: PropertyValue], legacyOnly: Bool) throws -> AgentRequest {
            try AgentRequest.set(path: folder, display: display, muted: plan.muted, properties: properties, allowNetwork: plan.allowNetwork,
                                 options: plan.optionValues(for: snapshot, legacyOnly: legacyOnly), engine: engine, fade: fade)
        }
        let full: AgentRequest
        do {
            full = try setRequest(properties: plan.properties, legacyOnly: false)
        } catch {
            applyingItemID = nil
            fail("\(error)")
            return
        }
        var result = await request(full)
        var note: String?
        var legacyOnly = false
        // An agent that lists `audio` but refuses Wallpaper Engine's options: once more without them.
        if Self.refusedUnknownOption(result), let older = try? setRequest(properties: plan.properties, legacyOnly: true) {
            legacyOnly = true
            result = await request(older)
            if case .success(let second) = result, second.ok { note = Text.engineOptionsNotInAgent }
        }
        // A saved value the agent does not take must not keep the wallpaper off the display.
        if case .success(let reply) = result, !reply.ok, reply.code == "invalid-property", !plan.properties.isEmpty,
           let plain = try? setRequest(properties: [:], legacyOnly: legacyOnly) {
            let retried = await request(plain)
            if case .success(let second) = retried, second.ok {
                note = [note, Text.savedValuesNotApplied(DisplayText.clean(reply.error ?? "", limit: 300))].compactMap { $0 }.joined(separator: " ")
                result = retried
            }
        }
        applyingItemID = nil
        if !plan.dropped.isEmpty { note = [note, Text.settingsDropped(plan.dropped)].compactMap { $0 }.joined(separator: " ") }
        // A scene needs the Wallpaper Engine base files: when they are missing or only provisional,
        // that is said next to the agent's own words.
        var reason: String?
        if case .success(let reply) = result, !reply.ok, item.kind == .scene || reply.code == "assets-missing" {
            reason = Text.sceneBaseReason(base, code: reply.code)
        }
        let done = [Text.doneApplied(item.title, displayName(display)), note].compactMap { $0 }.joined(separator: " ")
        let applied = conclude(result, success: done, appending: reason, successIsWarning: note != nil)
        appliedNow = applied
        if applied {
            let recorded = await library.run { try $0.recordApplied(key: key, display: display) }
            if case .failure(let failure) = recorded {
                fail(Text.doneApplied(item.title, displayName(display)) + " " + Text.historyNotWritten(Text.failure(failure)))
            } else if filter.sort == .recent {
                await reloadLibrary(report: false)
            }
            // The agent's menu lists the wallpapers shown last (capability `catalogue`).
            scheduleCatalogue()
        }
    }

    /// True when the agent refused a request because it does not know an option name (an agent
    /// that lists `audio` without Wallpaper Engine's options answers `bad-request` "unknown
    /// option …").
    static func refusedUnknownOption(_ result: Result<AgentReply, AgentClientError>) -> Bool {
        guard case .success(let reply) = result, !reply.ok, reply.code == "bad-request" || reply.code == nil else { return false }
        return reply.error?.contains("unknown option") == true
    }

    /// What goes into the `set` of a wallpaper: decided from what is saved for it and what it declares.
    struct ApplyPlan: Equatable {
        /// The owner's saved choice for the sound of this wallpaper; without one, the default
        /// (`SoundDefault`: it plays, rule 8 of increment 11).
        var muted = true
        /// The loudness for a wallpaper without a saved one, when it is not the agent's own
        /// default (rule 8: volume 50); nil: nothing is named and the agent's default stands.
        var defaultVolume: Double?
        var properties: [String: PropertyValue] = [:]
        var allowNetwork = false
        /// Saved values the wallpaper no longer takes; they are left out and named.
        var dropped: [String] = []
        /// The playback options the owner changed for this wallpaper.
        var options = OptionValues()
        /// The scene engine he asked for (scenes only); nil is `auto`.
        var engine: String?

        /// What of the options goes into a request: nothing for an agent without `options`.
        /// `legacyOnly` keeps only the six of increment 4 (the second try after an agent refused
        /// a name it does not know).
        func optionValues(for snapshot: AgentSnapshot?, legacyOnly: Bool = false) -> [String: PropertyValue] {
            guard let snapshot, snapshot.can("options") else { return [:] }
            // Only the names this agent knows (increment 6 adds eight that an agent of before
            // would refuse).
            var values = options.requestValues.filter { key, _ in
                guard let name = OptionName(rawValue: key) else { return false }
                return legacyOnly ? name.isLegacy : snapshot.knows(name)
            }
            // The alignment «Свободный» only to an agent of round 2; one of before would refuse the `set`.
            if case .string(let scaling)? = values[OptionName.scaling.rawValue], !OptionValues.legacyScalings.contains(scaling),
               legacyOnly || !snapshot.knows(.zoom) {
                values[OptionName.scaling.rawValue] = nil
            }
            // A rate below 25 % only to an agent that takes it (increment 6); an agent of before
            // would refuse the whole `set`.
            if case .number(let rate)? = values[OptionName.rate.rawValue] {
                let range = legacyOnly ? OptionValues.legacyRateRange : snapshot.rateRange
                values[OptionName.rate.rawValue] = .number(min(max(rate, range.lowerBound), range.upperBound))
            }
            // Rule 8: without a saved loudness the wallpaper plays at the default one.
            if values[OptionName.volume.rawValue] == nil, let defaultVolume {
                values[OptionName.volume.rawValue] = .number(defaultVolume)
            }
            return values
        }

        /// The engine for a request: none for an agent without `scene-engines`.
        func engineName(for snapshot: AgentSnapshot?) -> String? {
            snapshot?.can("scene-engines") == true ? engine : nil
        }

        init(subject: SettingsSubject?, kind: ItemKind, sound: SoundDefault) {
            muted = !sound.on
            defaultVolume = sound.requestVolume
            guard let subject else { return }
            muted = !(subject.saved.soundOn ?? sound.on)
            let shown = subject.shownKind == .unknown ? kind : subject.shownKind
            // Round 2: the defaults of «Применить ко всем» stand in for what he did not choose.
            options = subject.effectiveOptions
            engine = shown == .scene ? subject.saved.engine : nil
            // The agent refuses the switch for anything but a web page.
            allowNetwork = shown == .web && subject.saved.networkAllowed
            guard !subject.saved.properties.isEmpty, shown != .video else { return }
            if let declaration = subject.declaration {
                let fitted = declaration.applying(subject.saved.properties)
                properties = fitted.accepted
                dropped = fitted.dropped
            } else {
                // The item could not be read here; the agent decides (and is asked again without
                // the values when it refuses them).
                properties = subject.saved.properties
            }
        }
    }

    func displayName(_ display: UInt32?) -> String {
        guard let display else { return Text.allDisplays }
        if let known = displays.first(where: { $0.id == display }) { return DisplayPresentation.name(known) }
        return Text.displayNumber(display)
    }

    private func control(_ agentRequest: AgentRequest, success: String) async {
        _ = conclude(await request(agentRequest), success: success)
    }

    /// The Sound switch of a display row: the sound of the wallpaper that display shows. The choice
    /// is saved for that wallpaper when it is one of the library, so it comes back with it.
    private func setSound(display: UInt32, on: Bool) async {
        // The state may have changed since the last poll (`driftglassctl set-properties`, for example).
        if case .success(let reply) = await send(.status, timeout: 3), let state = reply.state {
            agent = .running(state)
        }
        let source = displays.first(where: { $0.id == display })?.wallpaper?.source
        let result = await changeSound(display: display, on: on)
        guard conclude(result, success: on ? Text.doneSoundOn : Text.doneSoundOff) else { return }
        guard let source else { return }
        let saved = await library.run { service -> String? in
            guard let key = try service.key(forFolder: source) else { return nil }
            try service.changeSettings(key: key) { $0.soundOn = on }
            return key
        }
        switch saved {
        case .success(let key):
            if let key {
                noteWindowSound(key: key, on: on)
                markPlaylists(holding: key)
            }
            if let key, key == settingsItemID { await loadSettingsSubject(key) }
        case .failure(let failure):
            fail((on ? Text.doneSoundOn : Text.doneSoundOff) + " " + Text.settingsNotSaved(Text.failure(failure)))
        }
    }

    /// Changes the sound of the wallpaper one display shows. An agent that lists the capability
    /// `mute` changes it in place. An older one has no such request: the sound is part of `set`,
    /// so the same item is set again on that display with the other sound choice, carrying its
    /// current property values and network permission, which `set` would otherwise reset
    /// (playback starts over).
    func changeSound(display: UInt32, on: Bool) async -> Result<AgentReply, AgentClientError> {
        guard let current = displays.first(where: { $0.id == display }), let wallpaper = current.wallpaper else {
            return .success(AgentReply(ok: false, error: nil, state: nil, code: AppModel.soundNeedsWallpaperCode))
        }
        if snapshot?.can("mute") == true {
            return await request(.mute(display: display, muted: !on))
        }
        guard let source = wallpaper.source, source.hasPrefix("/") else {
            return .success(AgentReply(ok: false, error: nil, state: nil, code: AppModel.soundNeedsWallpaperCode))
        }
        do {
            return await request(try AgentRequest.setAgain(wallpaper, path: source, display: display, muted: !on))
        } catch {
            return .failure(.malformedReply("\(error)"))
        }
    }

    /// A reply the model makes up itself for "there is nothing on that display": never sent by an agent.
    static let soundNeedsWallpaperCode = "x-driftglass-no-wallpaper"

    public func startAgent(quiet: Bool) async {
        busyCount += 1
        defer { busyCount -= 1; changed() }
        changed()
        let jobs = self.jobs
        let answering = await send(.status, timeout: 3)
        let loadedBefore = await Task.detached { jobs.loaded() }.value
        if case .success(let reply) = answering, loadedBefore == nil {
            // An agent answers although launchd runs none: it was started by hand. A second one
            // would only exit again ("another agent is already running").
            if let state = reply.state { agent = .running(state) }
            await refreshJob()
            say(Text.agentRunsOutsideLaunchd(reply.state?.pid))
            return
        }
        let outcome = await Task.detached { () -> Result<AgentJobManager.Outcome, AgentJobError> in
            do {
                return .success(try jobs.ensureRunning())
            } catch let error as AgentJobError {
                return .failure(error)
            } catch {
                return .failure(.launchctl(command: "launchctl", status: -1, output: "\(error)"))
            }
        }.value
        engineFailure = nil
        switch outcome {
        case .failure(let error):
            await refresh(includeJob: true)
            engineFailure = error.description
            fail(error.description)
        case .success(let outcome):
            let answered = await waitForAgent(running: true)
            await refreshJob()
            guard answered else {
                agent = .notRunning
                engineFailure = Text.agentDidNotAnswer(jobs.jobLogPath, lastLine(ofFileAt: jobs.jobLogPath))
                fail(engineFailure ?? "")
                return
            }
            // The restart rule follows what this agent says about itself (`restart-safe`).
            let restartSafe = snapshot?.can("restart-safe") ?? false
            let reconciled = await Task.detached { () -> Result<Bool, AgentJobError> in
                do {
                    return .success(try jobs.reconcileRestartRule(agentRestartSafe: restartSafe))
                } catch let error as AgentJobError {
                    return .failure(error)
                } catch {
                    return .failure(.launchctl(command: "launchctl", status: -1, output: "\(error)"))
                }
            }.value
            switch reconciled {
            case .failure(let error):
                await refresh(includeJob: true)
                fail(error.description)
                return
            case .success(true):
                // The job was loaded again with the other rule: the agent starts anew.
                let back = await waitForAgent(running: true)
                await refreshJob()
                guard back else {
                    agent = .notRunning
                    fail(Text.agentDidNotAnswer(jobs.jobLogPath, lastLine(ofFileAt: jobs.jobLogPath)))
                    return
                }
                say(Text.agentReloadedForRestartRule(restartSafe))
                noteRestoreSkipped()
                return
            case .success(false):
                break
            }
            switch outcome {
            case .alreadyRunning:
                if !quiet { say(Text.agentAlreadyRunning) }
            case .restarted, .loaded:
                say(Text.agentStarted)
            case .reloaded(let previous):
                say(Text.agentReloaded(LaunchFactsCollector.mask(previous, identity: .current)))
            }
            noteRestoreSkipped()
        }
    }

    /// An agent that did not restore the saved wallpaper (it had ended abnormally twice in a row)
    /// says so in its state; the owner is told once per start of the agent.
    private func noteRestoreSkipped() {
        // An agent that takes `restore` is asked about in the dialog «Безопасный запуск» instead.
        guard safeStart == nil else { return }
        guard let snapshot, let reason = snapshot.restoreSkipped, !reason.isEmpty, snapshot.pid != restoreSkippedSaidFor else { return }
        restoreSkippedSaidFor = snapshot.pid
        fail(Text.agentRestoreSkipped(reason))
    }

    private func stopAgent() async {
        busyCount += 1
        defer { busyCount -= 1; changed() }
        lastStopFailure = nil
        changed()
        let jobs = self.jobs
        let result = await Task.detached { () -> Result<Bool, AgentJobError> in
            do {
                return .success(try jobs.stop())
            } catch let error as AgentJobError {
                return .failure(error)
            } catch {
                return .failure(.launchctl(command: "launchctl", status: -1, output: "\(error)"))
            }
        }.value
        switch result {
        case .failure(let error):
            await refresh(includeJob: true)
            lastStopFailure = error.description
            fail(error.description)
        case .success(let wasLoaded):
            let gone = wasLoaded ? await waitForAgent(running: false) : false
            await refresh(includeJob: true)
            if case .running(let snapshot) = agent {
                let why = wasLoaded && !gone ? Text.agentStillAnswers : Text.agentOutsideLaunchdCannotStop(snapshot.pid)
                lastStopFailure = why
                fail(why)
            } else {
                say(wasLoaded ? Text.agentStopped : Text.agentWasNotRunning)
            }
        }
    }

    private func setLoginItem(_ enabled: Bool) async {
        busyCount += 1
        defer { busyCount -= 1; changed() }
        let wasAnswering = snapshot != nil
        let jobs = self.jobs
        let error = await Task.detached { () -> String? in
            do {
                try jobs.setLoginItem(enabled)
                return nil
            } catch {
                return "\(error)"
            }
        }.value
        loginItemEnabled = jobs.loginItemEnabled
        if let error {
            fail(error)
        } else {
            say(enabled ? Text.loginItemOn
                : Text.loginItemOff(LaunchFactsCollector.mask(paths.loginAgentsDirectory.path, identity: .current)))
        }
        // Turning the switch off may load the job again from the application's folder: the agent
        // then starts anew and needs a moment before it answers.
        await refreshJob()
        if !enabled, wasAnswering, jobStatus?.loaded == true {
            _ = await waitForAgent(running: true)
        }
        await refresh(includeJob: true)
    }

    // MARK: - Plumbing

    /// Polls until the agent answers (`running` true) or stops answering (`running` false).
    private func waitForAgent(running: Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(startTimeout)
        while true {
            let result = await send(.status, timeout: 2)
            switch result {
            case .success(let reply):
                if running {
                    if let state = reply.state { agent = .running(state) }
                    return true
                }
            case .failure(let error):
                if !running, error.meansNotRunning {
                    agent = .notRunning
                    return true
                }
            }
            if Date() >= deadline { return false }
            try? await Task.sleep(nanoseconds: UInt64(pollInterval * 1_000_000_000))
        }
    }

    private func lastLine(ofFileAt path: String) -> String? {
        guard let data = FileManager.default.contents(atPath: path) else { return nil }
        let text = String(decoding: data.suffix(4096), as: UTF8.self)
        return text.split(whereSeparator: \.isNewline).last.map { DisplayText.clean(String($0)) }
    }

    /// A request the owner asked for: counted as busy.
    func request(_ agentRequest: AgentRequest) async -> Result<AgentReply, AgentClientError> {
        // From here on a snapshot would no longer hold what the displays showed when the window
        // opened (marked before the request goes: the regular look must not take one while a
        // `set` is under way). A request that never reached the wallpapers changed nothing.
        let changes = AppModel.displayChangingRequests.contains(agentRequest.name)
        let changedBefore = changedSinceOpen
        if changes { changedSinceOpen = true }
        busyCount += 1
        changed()
        let result = await send(agentRequest, timeout: agentRequest.defaultTimeout)
        busyCount -= 1
        if changes, !changedBefore, case .failure(let error) = result, error.meansNotRunning { changedSinceOpen = false }
        return result
    }

    func send(_ agentRequest: AgentRequest, timeout: TimeInterval) async -> Result<AgentReply, AgentClientError> {
        let transport = self.transport
        return await Task.detached(priority: .userInitiated) { () -> Result<AgentReply, AgentClientError> in
            do {
                return .success(try transport.send(agentRequest, timeout: timeout))
            } catch let error as AgentClientError {
                return .failure(error)
            } catch {
                return .failure(.malformedReply("\(error)"))
            }
        }.value
    }

    /// The requests after which a display may show something else than before.
    static let displayChangingRequests: Set<String> = ["set", "set-playlist", "next", "previous", "stop", "set-layout", "stop-playback", "play", "restore"]

    /// Takes the reply of an action into the state and says how it went. An agent that refuses is
    /// answered for in the owner's language when its failure code is known, with its own words as
    /// the detail; for a code this version does not know (or none) its own words stand alone.
    /// `appending` adds what the application knows about the reason. Returns true when the agent
    /// did what was asked.
    @discardableResult
    func conclude(_ result: Result<AgentReply, AgentClientError>, success: String, appending reason: String? = nil,
                  successIsWarning: Bool = false) -> Bool {
        switch result {
        case .success(let reply):
            if let state = reply.state { agent = .running(state) }
            if reply.ok {
                if successIsWarning { fail(success) } else { say(success) }
                return true
            }
            fail(refusalText(reply, appending: reason))
        case .failure(let error):
            if error.meansNotRunning { agent = .notRunning }
            fail(error.description)
        }
        return false
    }

    func refusalText(_ reply: AgentReply, appending reason: String? = nil) -> String {
        if reply.code == AppModel.soundNeedsWallpaperCode { return Text.soundNeedsWallpaper }
        return Text.agentRefusal(code: reply.code, words: reply.error, appending: reason)
    }

    /// A message from the window itself (something only it can do, such as opening a file).
    public func report(_ text: String, isError: Bool) {
        if isError { fail(text) } else { say(text) }
    }

    /// The refusal of a wallpaper that cannot be shown (a program for Windows) belongs to that
    /// wallpaper: when another one is chosen while it is still the message on display, it is
    /// taken away, instead of standing in red under a wallpaper it does not concern.
    func withdrawRefusal(unlessFor itemID: String?) {
        guard let shown = refusalShown else { return }
        if message?.serial != shown.serial {
            refusalShown = nil
        } else if itemID != shown.item {
            refusalShown = nil
            say("")
        }
    }

    func say(_ text: String) {
        messageSerial += 1
        message = Message(text: text, isError: false, serial: messageSerial)
        changed()
    }

    func fail(_ text: String) {
        messageSerial += 1
        message = Message(text: text, isError: true, serial: messageSerial)
        changed()
    }

    func changed() {
        onChange?()
    }
}
