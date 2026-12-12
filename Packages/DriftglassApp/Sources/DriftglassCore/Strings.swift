import Foundation
import LibraryKit

/// Every string the application shows or writes into its launch log. The interface language is
/// Russian; this file is the one table. Words of the agent (its error texts) are shown as they
/// come and are not translated.
public enum Text {
    public static let appName = "Wallpaper Engine"

    // MARK: Sections and controls

    public static let sectionDisplays = "Дисплеи"
    public static let sectionLibrary = "Библиотека"
    public static let buttonStartAgent = "Запустить"
    public static let buttonStopAgent = "Остановить обои"
    public static let checkboxLogin = "Запускать при входе в систему"
    public static let buttonPause = "Пауза"
    public static let buttonResume = "Продолжить"
    public static let buttonStop = "Убрать обои"
    public static let checkboxSound = "Звук"
    public static let buttonAdd = "Добавить…"
    public static let buttonReload = "Обновить"
    public static let buttonApply = "Применить"
    public static let buttonReveal = "Показать в Finder"
    public static let buttonRemove = "Удалить…"
    public static let buttonDropRecord = "Убрать из списка"
    /// The same when the record carries something of the owner's and a question comes first.
    public static let buttonDropRecordAsks = "Убрать из списка…"
    /// The title of the remove control for a selection.
    public static func removeTitle(dropsOnlyRecords: Bool, asks: Bool) -> String {
        dropsOnlyRecords ? (asks ? buttonDropRecordAsks : buttonDropRecord) : buttonRemove
    }
    public static let confirmCancel = "Отмена"
    public static let applyTargetLabel = "Применить на:"
    public static let allDisplays = "Все дисплеи"
    /// 1.1.1 touch-up: just «Поиск», as Wallpaper Engine (what it looks in is the tip).
    public static let searchPlaceholder = "Поиск"
    // 1.1.1 touch-up (the owner's word, 11 Dec): playlists are places; ticked wallpapers go into them.
    public static let placeMain = "Главная"
    public static let placeAll = "Все обои"
    public static func placePlaylist(_ name: String, _ count: Int) -> String { "\(name) (\(count))" }
    public static let placeTip = "Главная — обои, которых нет ни в одном плейлисте; «Все обои» — вся библиотека; плейлист — его обои"
    public static let placeNewPlaylist = "Новый плейлист…"
    public static func placePlay(_ name: String) -> String { "Включить «\(name)» на мониторе" }
    public static func placeRename(_ name: String) -> String { "Переименовать «\(name)»…" }
    public static func placeDelete(_ name: String) -> String { "Удалить плейлист «\(name)»…" }
    public static func ticksCount(_ count: Int) -> String { "Отмечено: \(count)" }
    public static let ticksToPlaylist = "В плейлист"
    public static let ticksNewPlaylist = "Новый плейлист…"
    public static func ticksIntoPlaylist(_ name: String) -> String { "«\(name)»" }
    public static let ticksIntoMonitor = "Плейлист монитора"
    public static func ticksRemoveFrom(_ name: String) -> String { "Убрать из «\(name)»" }
    public static let ticksClear = "Снять отметки"
    /// Review fix: Steam's «ЗАПУСТИТЬ» reached the open window while the wallpapers were stopped.
    public static let logSteamLaunchStartsWallpapers = "«ЗАПУСТИТЬ» в Steam при открытом окне: обои были остановлены и запускаются"
    public static let searchTip = "Поиск по названию, описанию и тегам: каждое слово должно встретиться, можно набирать начало слова."
    public static let addPanelMessage = "Выберите папку обоев (с файлом project.json), папку с несколькими обоями или видеофайл. Всё выбранное будет скопировано в библиотеку \(appName); исходные файлы не изменятся."
    public static let addPanelPrompt = "Добавить в библиотеку"
    public static let tabLibrary = "Установлено"
    public static let tabContent = "Получение обоев"
    public static let buttonSteamImport = "Импортировать из Steam"
    public static let checkboxFavouritesOnly = "Только избранное"
    public static let checkboxFavourite = "Избранное"
    public static let buttonCopyDownloadCommand = "Скопировать команду"
    public static func buttonCopyDownloadCommands(_ count: Int) -> String {
        count > 1 ? "Скопировать команды (\(count))" : buttonCopyDownloadCommand
    }
    public static let copyCommandTip = "Команда для консоли Steam, которая загрузит выбранные обои: workshop_download_item 431960 <номер>, по одной строке на обои."
    public static let menuFavouriteOn = "Отметить как избранное"
    public static let menuFavouriteOff = "Снять отметку «избранное»"

    // MARK: Filters

    public static let filterAllKinds = "Все типы"
    public static let filterAllCollections = "Все коллекции"
    public static func filterCollection(_ name: String, _ count: Int) -> String { "\(name) (\(count))" }
    public static func presenceName(_ presence: LibraryFilter.Presence) -> String {
        switch presence {
        case .all: return "Все"
        case .present: return "Загруженные"
        case .missing: return "Не загруженные"
        }
    }
    public static func sortName(_ sort: LibraryFilter.Sort) -> String {
        switch sort {
        case .title: return "По названию"
        case .added: return "Сначала новые"
        case .recent: return "Недавние"
        case .size: return sortSize
        case .updated: return sortUpdated
        }
    }
    /// The plural a filter shows for a kind.
    public static func kindFilterName(_ kind: ItemKind) -> String {
        switch kind {
        case .scene: return "Сцены"
        case .video: return "Видео"
        case .web: return "Веб-страницы"
        case .application: return "Программы Windows"
        case .preset: return "Пресеты"
        case .unknown: return "Тип не определён"
        }
    }

    // MARK: Collections

    public static let collectionsMenu = "Коллекции"
    public static let collectionNew = "Новая коллекция…"
    public static let collectionNewWithSelection = "Новая коллекция с выбранными обоями…"
    public static func collectionRename(_ name: String) -> String { "Переименовать «\(name)»…" }
    public static func collectionDelete(_ name: String) -> String { "Удалить коллекцию «\(name)»…" }
    public static let collectionRenameNone = "Переименовать коллекцию… (выберите её в фильтре)"
    public static let collectionDeleteNone = "Удалить коллекцию… (выберите её в фильтре)"
    public static func collectionAddSelection(_ name: String) -> String { "Добавить выбранные в «\(name)»" }
    public static func collectionRemoveSelection(_ name: String) -> String { "Убрать выбранные из «\(name)»" }
    public static let collectionNamePrompt = "Название новой коллекции"
    public static func collectionRenamePrompt(_ name: String) -> String { "Новое название коллекции «\(name)»" }
    public static let collectionNameButton = "Готово"
    public static func confirmDeleteCollectionTitle(_ name: String) -> String { "Удалить коллекцию «\(name)»?" }
    public static func confirmDeleteCollectionText(_ count: Int) -> String {
        "Удаляется только сама коллекция (обоев в ней: \(count)). Обои остаются в библиотеке."
    }
    public static let confirmDeleteCollectionButton = "Удалить коллекцию"
    public static func collectionCreated(_ name: String, added: Int) -> String {
        added > 0 ? "Коллекция «\(name)» создана, обоев в ней: \(added)." : "Коллекция «\(name)» создана."
    }
    public static func collectionRenamed(_ old: String, _ new: String) -> String { "Коллекция «\(old)» теперь называется «\(new)»." }
    public static func collectionDeleted(_ name: String) -> String { "Коллекция «\(name)» удалена. Обои остались в библиотеке." }
    public static func collectionAdded(_ name: String, added: Int, asked: Int) -> String {
        added == asked ? "Добавлено в коллекцию «\(name)»: \(added)." : "Добавлено в коллекцию «\(name)»: \(added); уже были в ней: \(asked - added)."
    }
    public static func collectionRemoved(_ name: String, removed: Int) -> String { "Убрано из коллекции «\(name)»: \(removed)." }
    public static func collectionFailed(_ reason: String) -> String { "Коллекция не изменена: \(reason)" }
    public static func favouriteAdded(_ changed: Int, asked: Int) -> String {
        changed == asked ? "Отмечено как избранное: \(changed)." : "Отмечено как избранное: \(changed); уже были отмечены: \(asked - changed)."
    }
    public static func favouriteRemoved(_ changed: Int, asked: Int) -> String { "Отметка «избранное» снята: \(changed)." }

    // MARK: Menu

    public static let menuAbout = "О программе \(appName)"
    public static let menuDiagnostics = "Диагностика запуска"
    public static let menuHide = "Скрыть \(appName)"
    public static let menuQuit = "Завершить \(appName)"
    public static let menuFile = "Файл"
    public static let menuAdd = "Добавить…"
    public static let menuReload = "Обновить библиотеку"
    public static let menuSteamImport = "Импортировать из Steam"
    public static let menuCloseWindow = "Закрыть окно"
    public static let menuEdit = "Правка"
    public static let menuCut = "Вырезать"
    public static let menuCopy = "Скопировать"
    public static let menuPaste = "Вставить"
    public static let menuSelectAll = "Выбрать все"
    public static let menuFind = "Перейти к поиску"
    public static let menuWallpaper = "Обои"
    public static let menuPauseAll = "Пауза на всех дисплеях"
    public static let menuResumeAll = "Продолжить на всех дисплеях"
    public static let menuStopAll = "Убрать обои со всех дисплеев"
    public static let menuWindow = "Окно"
    public static let menuMinimize = "Свернуть"
    public static let menuMainWindow = "Главное окно"
    public static let menuShowLibrary = "Вкладка «Установлено»"
    public static let menuShowContent = "Получение обоев…"
    public static let menuApplyAll = "Применить на всех дисплеях"
    public static func menuApplyOn(_ display: String) -> String { "Применить на: \(display)" }

    // MARK: Agent line

    public static let agentUnknown = "Обои: проверяю…"
    public static let agentNotRunning = "Обои не запущены"
    public static let agentJobLoadedNotRunning = "Обои не запущены (задание launchd загружено, но процесс завершился)"
    public static let agentOutsideLaunchd = "запущены вручную, не через launchd"
    public static func agentRunning(pid: Int32?, megabytes: Double?) -> String {
        var parts: [String] = []
        if let pid { parts.append("процесс \(pid)") }
        if let megabytes { parts.append(String(format: "память %.0f МБ", megabytes)) }
        return parts.isEmpty ? "Обои работают" : "Обои работают (\(parts.joined(separator: ", ")))"
    }

    // MARK: Displays

    public static let displaysNeedAgent = "Дисплеи станут видны, когда обои запущены."
    public static let displaysNone = "Дисплеи не найдены."
    public static func displayNumber(_ id: UInt32) -> String { "Дисплей \(id)" }
    public static func displayNameWithSize(_ name: String, _ width: Int, _ height: Int) -> String {
        "\(name) (\(width)×\(height))"
    }
    public static let noWallpaper = "Обои не заданы"
    public static let untitled = "Без названия"
    public static func wallpaperLine(title: String, kind: String) -> String { "\(title) — \(kind)" }
    public static let stateNothing = "ничего не показывается"
    public static let statePlaying = "воспроизводится"
    public static let stateNotPlaying = "не воспроизводится"
    public static func statePaused(_ reasons: [String]) -> String { "на паузе: " + reasons.joined(separator: ", ") }
    public static let soundOn = "звук включён"
    public static let soundOff = "без звука"
    public static func displayError(_ text: String) -> String { "ошибка: \(text)" }

    /// The agent's reasons for holding playback, in the owner's language. A reason this version
    /// does not know is shown as the agent spells it.
    public static func pauseReason(_ reason: String) -> String {
        switch reason {
        case "user": return "по вашей команде"
        case "occluded": return "рабочий стол не виден (закрыт окнами или открыто полноэкранное приложение)"
        case "locked": return "экран заблокирован"
        case "display-asleep": return "дисплей спит"
        case "system-asleep": return "компьютер спит"
        case "session-inactive": return "активен другой пользователь"
        case "battery": return "Mac работает от аккумулятора (правило)"
        case "low-power": return "включён режим энергосбережения (правило)"
        // Increment 7: the screensaver shows another wallpaper meanwhile; this one waits.
        case "screensaver": return "показывается заставка"
        default: return reason
        }
    }

    /// The kind of an item. A kind this version does not know is shown as it is spelled.
    public static func kindName(_ kind: String) -> String {
        switch kind.lowercased() {
        case "scene": return "сцена"
        case "video": return "видео"
        case "web": return "веб-страница"
        case "application": return "программа Windows"
        case "preset": return "пресет"
        case "unknown", "": return "тип не определён"
        default: return kind
        }
    }

    // MARK: Library

    /// Sizes in binary units (1 ГБ = 1024 МБ), as the library counts them.
    public static func bytes(_ bytes: Int64) -> String {
        let magnitude = Double(bytes.magnitude)
        let sign = bytes < 0 ? "−" : ""
        func number(_ value: Double, _ digits: Int) -> String {
            String(format: "%.\(digits)f", value).replacingOccurrences(of: ".", with: ",")
        }
        if magnitude >= 1_073_741_824 { return sign + number(magnitude / 1_073_741_824, 2) + " ГБ" }
        if magnitude >= 1_048_576 { return sign + number(magnitude / 1_048_576, magnitude >= 104_857_600 ? 0 : 1) + " МБ" }
        if magnitude >= 1024 { return sign + number(magnitude / 1024, 0) + " КБ" }
        return "\(bytes) Б"
    }

    /// At most three titles in guillemets, then "и ещё N".
    public static func titles(_ titles: [String]) -> String {
        let shown = titles.prefix(3).map { "«\($0)»" }.joined(separator: ", ")
        return titles.count > 3 ? shown + " " + andMore(titles.count - 3) : shown
    }
    public static func andMore(_ count: Int) -> String { "и ещё \(count)" }

    public static let libraryLoading = "Читаю библиотеку…"
    public static let libraryEmpty = "Библиотека пуста.\nОткройте вкладку «Мастерская» и подпишитесь на обои: Steam загрузит их сам, и они появятся здесь.\nПрежний путь через консоль Steam: «Файл» → «Получение обоев…». Свои обои и видеофайлы добавляются через «Файл» → «Добавить…» или перетаскиванием в это окно."
    public static let filterFoundNothing = "Под эти условия поиска и фильтров не подходят никакие обои."
    public static func itemCount(shown: Int, present: Int, missing: Int) -> String {
        var text = "обоев в библиотеке: \(present)"
        if missing > 0 { text += ", не загружено: \(missing)" }
        if shown != present + missing { text += " · показано: \(shown)" }
        return text
    }
    public static func untitledWorkshopItem(_ id: String) -> String { "Обои Мастерской \(id)" }
    public static let cellApplying = "применяется…"
    public static let cellHasProblem = "есть замечание"
    public static let cellNotDownloaded = "не загружено"
    public static let cellNotPublic = "не загружено · недоступно"
    /// The band over the tile of a Windows program: it is in the library and cannot be played.
    public static let cellWindowsOnly = "только для Windows"
    /// Why a wallpaper of this kind cannot be applied on this Mac; nil for a kind that can.
    /// A program for Windows (`application`: an .exe that Wallpaper Engine starts as a process)
    /// has nothing a Mac could run. `file` is what its project names.
    public static func kindNotPlayable(_ kind: ItemKind, title: String, file: String? = nil) -> String? {
        guard kind == .application else { return nil }
        let named = file.map { " (\($0))" } ?? ""
        return "«\(title)» — программа для Windows\(named). На Mac она не запускается, поэтому применить её как обои нельзя."
    }
    /// The same for the tooltip of a tile and the note of the settings panel, without the title.
    public static let windowsProgramNote = "Это программа для Windows. На Mac она не запускается, поэтому применить её как обои нельзя; остальные обои от этого не зависят."
    public static func cellProblem(_ note: String) -> String { "Замечание: \(note)" }
    /// A remark of the formats library that is no defect of the item: a `project.json` without
    /// a `type` is a scene, a web page or a video by the extension of its `file`. That is the
    /// rule of the format (two stock scenes of Wallpaper Engine are written so), and a tile
    /// does not carry «есть замечание» for it.
    public static func isOrdinaryItemRemark(_ remark: String) -> Bool {
        remark.hasPrefix("no usable \"type\"; ") && remark.hasSuffix(" assumed from the extension of \"file\"")
    }
    public static func cellTags(_ tags: [String]) -> String { "Теги: " + tags.prefix(12).joined(separator: ", ") }
    public static func cellDownloadHint(_ command: String) -> String {
        "Не загружено. Команда для консоли Steam: \(command)"
    }
    public static let cellNotPublicHint = "Мастерская не показывает эти обои без входа: они удалены, скрыты или доступны только друзьям. Ваш Steam, возможно, всё же загрузит их."
    public static func libraryReloaded(present: Int, missing: Int) -> String {
        missing > 0 ? "Библиотека прочитана: обоев \(present), не загружено \(missing)." : "Библиотека прочитана: обоев \(present)."
    }
    public static func libraryCannotOpen(_ reason: String) -> String { "Библиотека не открылась: \(reason)" }
    /// What was cleared up after a run that was cut short in the middle of an import or a removal.
    public static func recovered(_ report: RecoveryReport) -> String {
        var parts: [String] = []
        if !report.adopted.isEmpty {
            parts.append("Прошлый импорт был прерван; его готовые копии найдены в папке библиотеки и возвращены в сетку (\(report.adopted.count)): \(titles(report.adopted)).")
        }
        if report.removedLeftovers > 0 {
            parts.append("Из папки библиотеки убраны остатки прерванного копирования или удаления (\(report.removedLeftovers)).")
        }
        return parts.joined(separator: " ")
    }
    public static let itemGone = "Этих обоев больше нет в библиотеке. Нажмите «Обновить»."
    public static func itemNotDownloaded(_ title: String, command: String?) -> String {
        var text = "«\(title)» ещё не загружены: показывать нечего."
        if let command { text += " Команда для консоли Steam: \(command) («Скопировать команду» в меню плитки или в «≡» справа)." }
        return text
    }
    public static func historyNotWritten(_ reason: String) -> String { "В историю не записано: \(reason)" }

    // MARK: Adding and removing

    public static let importStarting = "Готовлю импорт…"
    public static let importFinishing = "Заканчиваю импорт…"
    public static func importProgress(_ name: String) -> String { "Копирую в библиотеку: \(name)" }
    public static func importedItems(_ names: [String]) -> String { "Добавлено в библиотеку (\(names.count)): \(titles(names))." }
    public static func replacedItems(_ names: [String]) -> String { "Обновлено в библиотеке (\(names.count)): \(titles(names))." }
    public static func unchangedItems(_ names: [String]) -> String { "Уже в библиотеке без изменений (\(names.count)): \(titles(names))." }
    public static func importedBase(stockItems: Int, bytes: Int64, provisional: Bool = false) -> String {
        var text = "Базовые файлы Wallpaper Engine добавлены в библиотеку (\(Text.bytes(bytes)), стандартных обоев: \(stockItems))."
        if provisional { text += " Они взяты предварительно: Steam не отметил окончание загрузки. Если файлы ещё изменятся, копия обновится сама." }
        return text
    }
    public static let nothingToImport = "Добавлять нечего."
    public static func importFailedLine(_ path: String, _ reason: String) -> String { "Не добавлено: \(path) — \(reason)" }

    public static func confirmRemoveTitle(_ entries: [String]) -> String {
        entries.count == 1 ? "Удалить «\(entries[0])» из библиотеки?" : "Удалить обои из библиотеки (\(entries.count))?"
    }
    /// What goes with the records of wallpapers that are dropped: what the owner made for them.
    /// `favourites`, `collections` and `settings` count the records that carry each; nil when
    /// none carries anything.
    public static func recordMarks(favourites: Int, collections: Int, settings: Int, playlists: Int = 0) -> String? {
        var parts: [String] = []
        if favourites > 0 { parts.append("отметка «избранное» (\(favourites))") }
        if collections > 0 { parts.append("места в коллекциях (\(collections))") }
        if playlists > 0 { parts.append("места в плейлистах (\(playlists))") }
        if settings > 0 { parts.append("сохранённые настройки (\(settings))") }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }
    public static let cannotBeUndone = "Вернуть это будет нельзя."
    /// `local`: copies of the owner's own wallpapers, whose records go with them. `recordMarks`:
    /// what the dropped records carry (`recordMarks(favourites:collections:settings:)`).
    public static func confirmRemoveText(copies: Int, bytes: Int64, workshop: Int, records: Int, folder: String,
                                         local: Int = 0, recordMarks: String? = nil) -> String {
        var text = "Будет удалена только копия \(appName) в \(folder) (обоев: \(copies), \(Text.bytes(bytes))). Исходные файлы и папка Steam не затрагиваются."
        if workshop > 0 { text += " Обои Мастерской (\(workshop)) останутся в сетке как «не загружено»: отметки, коллекции и настройки сохранятся." }
        if local > 0 { text += " Свои обои (\(local)) уходят из библиотеки целиком, вместе с отметками, местами в коллекциях и настройками." }
        if records > 0 {
            text += " Записи о незагруженных обоях (\(records)) будут убраны из сетки и из списков желаемого."
            if let recordMarks { text += " С ними пропадут: \(recordMarks). \(cannotBeUndone)" }
        }
        return text
    }
    public static let confirmRemoveButton = "Удалить копию"
    /// The question before records that carry something of the owner's are dropped.
    public static func confirmDropTitle(_ entries: [String]) -> String {
        entries.count == 1 ? "Убрать «\(entries[0])» из списка?" : "Убрать незагруженные обои из списка (\(entries.count))?"
    }
    public static func confirmDropText(records: Int, recordMarks: String) -> String {
        "Записи о незагруженных обоях (\(records)) будут убраны из сетки и из списков желаемого. С ними пропадут: \(recordMarks), а также история показов. \(cannotBeUndone) Файлов при этом не удаляется."
    }
    public static let confirmDropButton = "Убрать из списка"
    public static func removedCopies(_ names: [String], keptAsMissing: Int) -> String {
        var text = "Удалено из библиотеки (\(names.count)): \(titles(names)). Исходные файлы и папка Steam не тронуты."
        if keptAsMissing > 0 { text += " Обои Мастерской остались в сетке как «не загружено»." }
        return text
    }
    /// `withMarks`: how many of them carried a favourite mark, a place in a collection or settings.
    public static func removedRecords(_ count: Int, withMarks: Int = 0) -> String {
        var text = "Убрано из списков незагруженных: \(count)."
        if withMarks > 0 { text += " Вместе с ними убраны их отметки, места в коллекциях и настройки (записей: \(withMarks))." }
        return text
    }
    public static let removedWasShowing = "Эти обои показывались на дисплее и были с него сняты."
    public static func removeFailedLine(_ title: String, _ reason: String) -> String { "Не удалено «\(title)»: \(reason)" }

    /// Why something was not done, in the owner's language. Details that come from the library
    /// itself are in its own words.
    public static func failure(_ failure: LibraryFailure) -> String {
        switch failure {
        case .noSpace(let needed, let free, let floor, let missing):
            return "Не хватает места на диске: для копии нужно \(bytes(needed)), свободно \(bytes(free)), а свободными должны остаться \(bytes(floor)). Не хватает \(bytes(missing))."
        case .sourceChanged:
            return "Файлы менялись, пока копировались; в библиотеку ничего не попало. Повторите, когда запись закончится."
        case .steamRefused(let detail):
            return "Из папки Steam читаются только загруженные обои и базовые файлы Wallpaper Engine. (\(detail))"
        case .steamUnfinished(let detail, let reasons):
            // The reasons in the owner's language; LibraryKit's own line only when it gave no parts.
            let why = reasons.isEmpty ? "(\(detail))" : steamWaitReasons(reasons)
            return "Steam ещё не закончил загрузку этой папки, поэтому она не взята: неполные файлы в библиотеке не нужны. \(appName) импортирует её сам, когда загрузка закончится. \(why)"
        case .steamNotADownload:
            return "в папках Steam это не загрузка Wallpaper Engine (не обои и не базовые файлы)."
        case .busy:
            return "Библиотека занята другим импортом. Повторите чуть позже."
        case .newerDatabase(let found, let supported):
            return "Базу библиотеки создала более новая версия \(appName) (схема \(found), эта версия понимает до \(supported))."
        case .network(let detail):
            return "Серверы Steam не ответили (\(detail))."
        case .verificationFailed(let detail):
            return "Копия не совпала с источником и не была принята (\(detail))."
        case .notFound(let detail):
            return "Не найдено (\(detail))."
        case .other(let detail):
            return detail.hasSuffix(".") ? detail : detail + "."
        case .notAWallpaper:
            return "это не видеофайл и не папка обоев (в папке обоев лежит файл project.json)."
        case .emptyFolder:
            return "в этой папке нет обоев: ни папок с файлом project.json, ни видеофайлов."
        case .missingOnDisk:
            return "на диске этого нет."
        case .stockItem:
            return "Стандартные обои входят в базовые файлы Wallpaper Engine и по отдельности не удаляются."
        case .stillShowing:
            return "эти обои сейчас на дисплее, и снять их не удалось, поэтому копия не удалена. Уберите обои с дисплея («Убрать обои») и повторите."
        case .notWorkshopAddress:
            return "Это не адрес и не номер коллекции Мастерской. Пример: https://steamcommunity.com/sharedfiles/filedetails/?id=123456789 или просто 123456789."
        case .noItemsInSource:
            return "В источнике не нашлось ни одних обоев Мастерской."
        case .mixedSources:
            return "Сохранённые страницы и текстовые списки импортируются по отдельности."
        case .cannotWrite(let path, let reason):
            return cannotWriteFile(path, reason)
        }
    }

    // MARK: Steam (read-only)

    public static let steamChecking = "Steam: смотрю папки…"
    public static let steamNotFound = "Steam на этом Mac не найден (нет его папки в ~/Library/Application Support)."
    public static func baseStateName(_ base: BaseState) -> String {
        switch base {
        case .present: return "в библиотеке"
        case .missing: return "нет"
        case .provisional: return "взяты предварительно"
        }
    }
    /// The one status line about Steam.
    public static func steamStatusLine(_ status: SteamStatus, checked: Bool) -> String {
        guard checked else { return steamChecking }
        var parts = [status.steamFound ? "Steam найден" : "Steam не найден",
                     "базовые файлы Wallpaper Engine: \(baseStateName(status.base))"]
        var waiting = "ждут импорта: \(status.waitingCount)"
        if status.baseReady { waiting += status.readyItems > 0 ? " (обоев \(status.readyItems) и базовые файлы)" : " (базовые файлы)" }
        parts.append(waiting)
        // A download that stopped and needs the console command again is not "arriving".
        let stopped = status.arriving.filter { $0.reasons.contains { $0.command != nil } }.count
        if status.arriving.count > stopped { parts.append("загружаются: \(status.arriving.count - stopped)") }
        if stopped > 0 { parts.append("остановились: \(stopped) (см. «Файл → Получение обоев…»)") }
        if status.removedEarlier > 0 { parts.append("удалены вами из библиотеки: \(status.removedEarlier)") }
        if status.failing > 0 { parts.append("не удалось импортировать: \(status.failing)") }
        return parts.joined(separator: " · ")
    }
    public static func steamStatusTip(_ status: SteamStatus) -> String {
        var lines = ["\(appName) только читает папки Steam и копирует загруженное в свою библиотеку; в Steam ничего не меняется."]
        if case .provisional(let why) = status.base {
            lines.append("Базовые файлы взяты предварительно: Steam не отметил окончание их загрузки. Подробности библиотеки: \(why)")
        }
        if status.removedEarlier > 0 {
            lines.append("Обои, копию которых вы удалили, сами заново не импортируются: в меню плитки есть «Импортировать из папки Steam».")
        }
        if let refusal = status.spaceRefusal {
            lines.append("Не импортировано из Steam. \(failure(refusal)) Импорт повторится сам, когда места станет больше.")
        }
        return lines.joined(separator: "\n")
    }
    public static func duration(_ seconds: Double) -> String {
        let whole = Int(max(0, seconds))
        if whole < 90 { return "\(whole) с" }
        if whole < 5400 { return "\(whole / 60) мин" }
        return "\(whole / 3600) ч \((whole % 3600) / 60) мин"
    }
    /// What the bridge sees arriving, for the panel.
    /// `baseReasonsShownAbove`: the step about the base files already says why they are not
    /// taken (`baseWaitLine`), so this line does not print the same long reason a second time.
    public static func steamLiveLine(_ status: SteamStatus, checked: Bool, lastNote: String?, depotQuietMinutes: Int,
                                     baseReasonsShownAbove: Bool = false) -> String {
        guard checked else { return steamChecking }
        guard status.steamFound else { return steamNotFound }
        var lines: [String] = []
        if status.arriving.isEmpty {
            lines.append("Сейчас в папках Steam нет незавершённых загрузок Wallpaper Engine.")
        } else {
            let described = status.arriving.prefix(6).map { arrival -> String in
                let what = arrival.isBase ? "базовые файлы" : "обои \(arrival.workshopID ?? "?")"
                var text = "\(what) — \(bytes(arrival.bytes)), файлов: \(arrival.fileCount), без изменений \(duration(arrival.quietSeconds))"
                if arrival.isBase, !arrival.reasons.isEmpty, baseReasonsShownAbove {
                    text += " (почему не взяты, сказано выше, в шаге 2)"
                } else if !arrival.reasons.isEmpty {
                    // Why it is not taken yet, in words, with the console command where one helps.
                    text += ". " + steamWaitReasons(arrival.reasons)
                } else if arrival.isBase {
                    text += " (без отметки Steam об окончании берутся после \(depotQuietMinutes) мин тишины)"
                }
                return text
            }
            // With reasons the line says what waits and why; without them (an agent of LibraryKit
            // that gave none) it says what it always said.
            let explained = status.arriving.prefix(6).contains { !$0.reasons.isEmpty }
            var line = (explained ? "Ещё не взято из папок Steam: " : "Steam загружает: ") + described.joined(separator: "; ")
            if status.arriving.count > 6 { line += "; " + andMore(status.arriving.count - 6) }
            if let last = line.last, !".!?".contains(last) { line += "." }
            lines.append(line)
        }
        if status.waitingCount > 0 { lines.append("Готово к импорту: \(status.waitingCount). \(appName) возьмёт это сам при следующем просмотре папок или по кнопке «Импортировать из Steam».") }
        if let lastNote, !lastNote.isEmpty { lines.append("Последний импорт: \(lastNote)") }
        return lines.joined(separator: "\n")
    }
    /// Why a download in the Steam folders is not taken yet (`SteamWaitReason` of LibraryKit),
    /// in the owner's language. The reasons about `console_log.txt` name the console command
    /// when typing it again is what helps.
    public static func steamWaitReason(_ reason: SteamWaitReason) -> String {
        var text: String
        switch reason.code {
        case .noProject:
            text = "в папке ещё нет файла project.json"
        case .noShaders:
            text = "в папке ещё нет assets/shaders: базовые файлы загружены не полностью"
        case .changedRecently:
            text = "файлы менялись \(duration(Double(reason.seconds ?? 0))) назад; нужно \(duration(Double(reason.waitSeconds ?? 60))) без изменений"
        case .partialFiles:
            text = "в папке есть временные или недописанные файлы (\(reason.count ?? 0))"
            if let names = reason.detail, !names.isEmpty { text += ": \(names)" }
        case .workshopResult:
            text = "журнал Steam (workshop_log.txt): последняя загрузка закончилась с результатом «\(reason.detail ?? "?")»"
        case .workshopStarted:
            text = "журнал Steam (workshop_log.txt): загрузка началась, её результат ещё не записан"
        case .notInManifest:
            text = "Steam не числит эти обои установленными (appworkshop_431960.acf)"
        case .appUpdateRunning:
            text = "журнал Steam (content_log.txt): обновление Wallpaper Engine началось, его окончание ещё не записано"
        case .depotFailed:
            text = "консоль Steam (console_log.txt) записала, что загрузка базовых файлов не удалась"
            if let words = reason.detail, !words.isEmpty { text += " (\(words))" }
        case .depotRunning:
            text = "консоль Steam (console_log.txt): загрузка базовых файлов началась, её окончание ещё не записано — Steam, видимо, ещё загружает"
        case .depotStalled:
            text = "консоль Steam (console_log.txt): загрузка базовых файлов началась давно, а её окончание так и не записано — Steam был закрыт или загрузка остановилась"
        case .noEndLogged:
            text = "Steam нигде не записал окончание загрузки; без такой отметки папка берётся после \(duration(Double(reason.waitSeconds ?? 3600))) без изменений (прошло \(duration(Double(reason.seconds ?? 0))))"
        case .newerCopy:
            text = "в папках Steam есть более новая копия этих обоев; берётся она"
        case .unreadable:
            text = "папку не удалось прочитать: она меняется прямо сейчас"
        case .firstSeen:
            text = "в таком виде папка замечена впервые; она берётся, когда следующий просмотр найдёт её без изменений"
        case .changedWhileCopying:
            text = "файлы менялись, пока копировались"
        }
        if let seconds = reason.acceptedAfterSeconds {
            text += " (через \(duration(Double(seconds))) без изменений папка берётся и так)"
        }
        if let command = reason.command, !command.isEmpty {
            text += ". Введите в консоли Steam ещё раз: \(command) — Steam продолжит с того места, где остановился"
        }
        return text
    }
    /// Several reasons as one sentence: «Причина: …» or «Причины: …; …».
    public static func steamWaitReasons(_ reasons: [SteamWaitReason]) -> String {
        guard !reasons.isEmpty else { return "" }
        let body = reasons.map(steamWaitReason).joined(separator: "; ")
        return (reasons.count == 1 ? "Причина: " : "Причины: ") + body + "."
    }
    /// For the step about the base files: why the files that lie in the Steam folder are not
    /// in the library yet. nil when nothing of the base waits in the Steam folder.
    ///
    /// `base`: what the library holds. With base files already in the library nothing has to
    /// be done: the line says so first, and then why the other copy is not taken.
    public static func baseWaitLine(_ status: SteamStatus, base: BaseState = .missing) -> String? {
        guard let arrival = status.arriving.first(where: \.isBase), !arrival.reasons.isEmpty else { return nil }
        if base == .present {
            return "Сценам хватает файлов, которые уже в библиотеке, так что делать ничего не обязательно. В папке Steam лежит ещё одна их копия (\(bytes(arrival.bytes))), и она не взята. "
                + steamWaitReasons(arrival.reasons)
        }
        return "В папке Steam лежат базовые файлы (\(bytes(arrival.bytes))), но в библиотеку они ещё не взяты. " + steamWaitReasons(arrival.reasons)
    }
    /// True when the owner has something to do: the reasons name a console command (the button
    /// «Скопировать команду» of the step copies exactly that line) and the library has no
    /// complete base files of its own.
    public static func baseWaitNeedsCommand(_ status: SteamStatus, base: BaseState = .missing) -> Bool {
        guard base != .present else { return false }
        return status.arriving.first(where: \.isBase)?.reasons.contains { $0.command != nil } ?? false
    }

    public static let steamBusy = "Папки Steam как раз просматриваются; повторите через несколько секунд."
    public static func steamTookItems(_ names: [String]) -> String { "Импортировано из Steam (\(names.count)): \(titles(names))." }
    public static func steamTookBase(provisional: Bool, stockItems: Int) -> String {
        var text = "Базовые файлы Wallpaper Engine импортированы из Steam (стандартных обоев: \(stockItems))."
        if provisional { text += " Они взяты предварительно: Steam не отметил окончание загрузки. Если файлы ещё изменятся, копия обновится сама." }
        return text
    }
    public static let steamBaseConfirmed = "Steam отметил окончание загрузки базовых файлов: они больше не считаются предварительными."
    public static func steamImportFailed(_ reason: String) -> String { "Не импортировано из Steam: \(reason)" }
    public static let steamNothingNew = "В папках Steam нет ничего нового для импорта."
    public static func steamArrivingCount(_ count: Int) -> String { "Ещё загружаются: \(count)." }
    public static func steamRemovedEarlier(_ count: Int) -> String {
        "Пропущено обоев, копию которых вы удалили: \(count) (вернуть: меню плитки, «Импортировать из папки Steam»)."
    }
    public static func steamHasNotDownloaded(_ ids: [String]) -> String { "Steam этого ещё не загрузил: \(ids.prefix(5).joined(separator: ", "))." }
    public static func steamStillArriving(_ ids: [String]) -> String { "Загрузка ещё не закончена: \(ids.prefix(5).joined(separator: ", "))." }
    public static let menuImportFromSteam = "Импортировать из папки Steam"
    public static let steamConsoleOpened = "Клиенту Steam отправлена просьба открыть консоль. Вставьте в неё скопированную команду и нажмите Enter."
    public static let steamConsoleNotOpened = "Консоль Steam не открылась: система не нашла программу для адреса steam://open/console. Запустите Steam и повторите."

    /// What the state of the base files has to do with a scene the agent refused: said after the
    /// agent's own words. `code` is the agent's code of the failure, when it sent one.
    ///
    /// When the agent says itself that the base files are missing (`assets-missing`), the meaning
    /// of that code is the message and nothing is added. With another code, or an agent that sends
    /// none, the refusal may have another cause, and the missing base is added as a fact of its
    /// own. A provisional base is only ever a possible reason, and only for failures of loading or
    /// drawing.
    public static func sceneBaseReason(_ base: BaseState, code: String? = nil) -> String? {
        switch base {
        case .present:
            return nil
        case .missing:
            // The meaning of the agent's own code already says it (`agentCodeMeaning`).
            if code == "assets-missing" { return nil }
            return "Кроме того, в библиотеке нет базовых файлов Wallpaper Engine, а сцены без них не воспроизводятся: «Файл → Получение обоев…», шаг 2."
        case .provisional:
            if let code, !["assets-missing", "scene-load-failed", "renderer-failed"].contains(code) { return nil }
            return "Возможная причина: базовые файлы Wallpaper Engine взяты предварительно (Steam не отметил окончание их загрузки) и могут быть неполными."
        }
    }

    /// The same for the tooltip of a scene tile, before anything was tried.
    public static func sceneTileNote(_ base: BaseState) -> String? {
        switch base {
        case .present: return nil
        case .missing: return "Сцена не воспроизведётся, пока в библиотеке нет базовых файлов Wallpaper Engine («Файл → Получение обоев…», шаг 2)."
        case .provisional: return "Базовые файлы Wallpaper Engine взяты предварительно: если они неполные, сцена может не воспроизвестись."
        }
    }

    // MARK: Getting content (the panel)

    public static let contentIntro = "Ваши обои хранятся на серверах Valve. На этот Mac их загружает ваш собственный клиент Steam по командам, которые вы вводите в его консоли. \(appName) в Steam ничего не меняет: он читает загруженное и копирует в свою библиотеку."
    /// Until 2026-11-28 this said that the commands had never been run here. That day the owner
    /// typed both and Steam delivered the base files and a Workshop item.
    public static let contentUntested = "Обе команды проверены на этом Mac 28 ноября 2026 г.: Steam загрузил и базовые файлы, и обои Мастерской. Если Steam откажет, смотрите инструкцию docs/03-library-recovery.md (шаги 5 и 6, раздел 7.3 про SteamCMD)."
    public static let buttonOpenGuide = "Открыть инструкцию"
    public static let guideNotFound = "Файл инструкции не найден рядом с приложением: он лежит в папке проекта, docs/03-library-recovery.md."
    public static let guideOpened = "Инструкция открыта."
    public static let stepConsoleTitle = "Шаг 1. Откройте консоль Steam"
    public static let stepConsoleText = "Кнопка просит клиент Steam открыть вкладку «Консоль» (адрес steam://open/console). Кроме неё приложение обращается к Steam только по вашим кнопкам «Подписки в Steam», «Избранное в Steam» и «Отписаться в Steam…»: они просят его показать страницу. В файлах Steam приложение ничего не меняет."
    public static let buttonOpenConsole = "Открыть консоль Steam"
    public static let stepBaseTitle = "Шаг 2. Базовые файлы Wallpaper Engine (нужны сценам, около 800 МБ)"
    public static let stepBaseText = "Вставьте команду в консоль Steam и нажмите Enter. Конец загрузки Steam пишет в самой консоли: Depot download complete."
    public static let buttonCopyCommand = "Скопировать команду"
    public static func baseStateLine(_ base: BaseState) -> String {
        switch base {
        case .present: return "Сейчас: базовые файлы в библиотеке."
        case .missing: return "Сейчас: базовых файлов в библиотеке нет. Сцены без них не воспроизводятся; видео и веб-обои работают и так."
        case .provisional: return "Сейчас: базовые файлы взяты предварительно. Steam не отметил окончание их загрузки; если файлы ещё изменятся, копия обновится сама."
        }
    }
    public static let stepItemsTitle = "Шаг 3. Обои"
    public static let stepItemsText = "На каждые обои одна строка workshop_download_item 431960 <номер>. Набирать их не нужно: на вкладке «Установлено» выберите плитки «не загружено» и в меню плитки (правый щелчок) выберите «Скопировать команду», или скопируйте ниже следующие по плану. Загруженное \(appName) заберёт сам."
    public static let stepLiveTitle = "Что видно в папках Steam"
    public static let wantedTitle = "Списки желаемого: подписки, избранное, коллекции"
    public static let wantedIntro = "Список говорит приложению, какие обои у вас есть в Steam, но ещё не загружены сюда. Они появятся в сетке плитками «не загружено» с картинками и названиями из Мастерской."
    public static let collectionFieldPlaceholder = "Адрес или номер коллекции Мастерской"
    public static let buttonImportCollection = "Загрузить коллекцию"
    public static let buttonImportWantedFiles = "Импортировать сохранённые страницы или текстовый файл…"
    public static let wantedFilesPanelMessage = "Выберите сохранённые в Safari страницы подписок или избранного (исходный код страницы или веб-архив) либо текстовый файл с номерами и адресами обоев"
    public static let wantedFilesPanelPrompt = "Импортировать"
    public static let buttonRefreshMetadata = "Обновить сведения и картинки"
    public static let wantedDeleteMenu = "Удалить список"
    public static func wantedDeleteItem(_ name: String) -> String { "Удалить «\(name)»…" }
    public static func confirmDeleteWantedTitle(_ name: String) -> String { "Удалить список «\(name)»?" }
    public static let confirmDeleteWantedText = "Вместе со списком из сетки уйдут его незагруженные обои, которых нет в других списках, в избранном и в коллекциях и для которых не сохранено настроек. Загруженные обои остаются."
    public static let confirmDeleteWantedButton = "Удалить список"
    public static let planTitle = "План загрузки"
    public static let buttonCopyPlanCommands = "Скопировать команды"
    public static func planBatchName(_ count: Int) -> String { count == 1 ? "следующую 1" : "следующие \(count)" }
    public static let buttonSaveCommands = "Сохранить список команд…"
    public static let saveCommandsFileName = "steam-console-commands.txt"
    public static let planNote = "Порядок: сначала избранное, затем сцены, веб-обои и видео, от малых к большим. «Скопировать пачку» кладёт одну строку из нескольких команд через «; »: выполняет ли консоль Steam их все, \(appName) узнаёт по её журналу после первой вставки. «Скопировать команды» кладёт по команде в строку; принимает ли консоль несколько строк за одну вставку, не проверено."

    public static func wantedListName(_ name: String, kind: String) -> String {
        // Increment 9: the subscriptions of a Windows PC (`windows`).
        if name == "windows" { return "подписки с Windows" }
        switch kind {
        case "subscriptions": return "подписки"
        case "favourites": return "избранное"
        case "own": return "свои работы"
        case "collection": return name.hasPrefix("collection-") ? "коллекция \(name.dropFirst(11))" : "коллекция «\(name)»"
        default:
            if name == WorkshopBar.listName { return "из Мастерской" }
            return name == "manual" ? "свой список" : "список «\(name)»"
        }
    }
    public static func wantedListsText(_ summary: WantedSummary) -> String {
        guard !summary.lists.isEmpty else { return "Списков пока нет." }
        return summary.lists.map { "• \(wantedListName($0.name, kind: $0.kind)): обоев \($0.itemCount), из них загружено \($0.presentCount)" }.joined(separator: "\n")
    }
    public static func wantedSummaryText(_ summary: WantedSummary) -> String {
        guard !summary.lists.isEmpty else { return "Плана нет: сначала импортируйте список." }
        var lines: [String] = []
        var first = "Не загружено: \(summary.wantedCount), всего \(bytes(summary.wantedBytes))"
        if summary.unknownSizeCount > 0 { first += " (размер ещё неизвестен у \(summary.unknownSizeCount): обновите сведения)" }
        lines.append(first + ".")
        if let free = summary.freeBytes, let available = summary.availableBytes {
            var space = "Свободно \(bytes(free)); свободными должны остаться \(bytes(summary.floorBytes))"
            if summary.baseReserveBytes > 0 { space += ", под базовые файлы отложено \(bytes(summary.baseReserveBytes))" }
            space += ": под обои остаётся \(bytes(available))."
            lines.append(space)
            lines.append("Помещается сейчас: \(summary.fitCount) из \(summary.wantedCount - summary.unknownSizeCount) с известным размером, \(bytes(summary.fitBytes)).")
        } else {
            lines.append("Свободное место на диске определить не удалось.")
        }
        if summary.notPublicCount > 0 {
            lines.append("Нет в открытом доступе: \(summary.notPublicCount). Это ваши скрытые обои или удалённые из Мастерской; в список команд они входят, размер их неизвестен.")
        }
        if summary.unavailableCount > 0 { lines.append("Мастерская их не показывает (удалены или скрыты автором), в команды не входят: \(summary.unavailableCount).") }
        return lines.joined(separator: "\n")
    }
    public static func metadataNeeded(_ summary: WantedSummary) -> String {
        if summary.needingMetadata == 0, summary.needingPreviews == 0 { return "Сведения и картинки получены." }
        return "Не хватает сведений: \(summary.needingMetadata), картинок: \(summary.needingPreviews)."
    }
    public static func wantedImported(list: String, total: Int, added: Int, present: Int) -> String {
        "Список импортирован (\(list)): обоев \(total), новых \(added), уже загружено \(present)."
    }
    public static func wantedFavouritesMarked(_ count: Int) -> String { "Отмечено как избранное: \(count)." }
    public static func wantedIncomplete(declared: Int, found: Int, missingPages: [Int]) -> String {
        var text = "Список неполный: страницы говорят о \(declared), найдено \(found)."
        if !missingPages.isEmpty { text += " Не хватает страниц: \(missingPages.prefix(20).map(String.init).joined(separator: ", "))." }
        return text
    }
    public static func wantedRejectedLines(_ count: Int) -> String { "Строк без номера обоев: \(count)." }
    public static let wantedKindGuessed = "Страницы не говорят, какой это список Steam; сохранено как «свой список»."
    public static func wantedImportFailed(_ reason: String) -> String { "Список не импортирован: \(reason)" }
    public static func wantedListDeleted(_ name: String, droppedTiles: Int) -> String {
        "Список «\(name)» удалён; незагруженных обоев ушло из сетки: \(droppedTiles)."
    }

    public static let copyFailed = "Не удалось записать в буфер обмена."
    public static let copiedBaseCommand = "Команда для базовых файлов скопирована: download_depot 431960 431961. Вставьте её в консоль Steam."
    public static func copiedItemCommands(_ count: Int, skipped: Int) -> String {
        var text = "Скопировано команд загрузки: \(count), по одной в строке. Вставьте их в консоль Steam."
        if skipped > 0 { text += " Пропущено (уже загружены или не из Мастерской): \(skipped)." }
        return text
    }
    public static func copiedPlanCommands(_ count: Int, bytes: Int64) -> String {
        "Скопировано команд загрузки: \(count) (\(Text.bytes(bytes))), по одной в строке. Вставьте их в консоль Steam."
    }
    public static let nothingToDownloadInSelection = "Среди выбранных нет незагруженных обоев Мастерской: копировать нечего."
    public static func noCommandsFit(_ summary: WantedSummary) -> String {
        if summary.lists.isEmpty { return "Плана нет: сначала импортируйте список желаемого." }
        if summary.wantedCount == 0 { return "Всё из списков уже загружено: копировать нечего." }
        if summary.unknownSizeCount == summary.wantedCount { return "Размеры обоев ещё неизвестны: нажмите «Обновить сведения и картинки»." }
        guard let free = summary.freeBytes else { return "Свободное место определить не удалось; команды не скопированы." }
        return "Сейчас не помещаются никакие обои из плана: свободно \(bytes(free)), свободными должны остаться \(bytes(summary.floorBytes))\(summary.baseReserveBytes > 0 ? ", под базовые файлы отложено \(bytes(summary.baseReserveBytes))" : "")."
    }
    public static func commandsSaved(_ path: String, count: Int, notPublic: Int) -> String {
        var text = "Список команд сохранён: \(path) (строк: \(count), порядок плана, без проверки на свободное место)."
        if notPublic > 0 { text += " В том числе обоев не в открытом доступе: \(notPublic)." }
        return text
    }
    public static func commandsSavedEmpty(_ path: String) -> String { "Сохранён пустой файл \(path): загружать по спискам нечего." }

    public static let metadataStarting = "Спрашиваю Мастерскую…"
    public static let metadataAlreadyRunning = "Сведения уже обновляются."
    public static func metadataProgress(_ done: Int, _ total: Int) -> String { "Сведения из Мастерской: \(done) из \(total)" }
    public static func previewProgress(_ done: Int, _ total: Int) -> String { "Картинки из Мастерской: \(done) из \(total)" }
    public static let metadataNothingToDo = "Сведения и картинки уже получены: спрашивать нечего."
    public static func metadataDone(asked: Int, answered: Int, notPublic: Int, unanswered: Int) -> String {
        var text = "Сведения из Мастерской: получено \(answered) из \(asked)"
        if notPublic > 0 { text += ", нет в открытом доступе \(notPublic)" }
        if unanswered > 0 { text += ", без ясного ответа \(unanswered) (спросим в следующий раз)" }
        return text + "."
    }
    public static func previewsDone(fetched: Int, failed: Int, wanted: Int) -> String {
        var text = "Картинки: получено \(fetched) из \(wanted)"
        if failed > 0 { text += ", не получено \(failed)" }
        return text + "."
    }
    /// The Web API could not be asked. Without a network this is the whole message.
    public static func metadataOffline(_ failure: LibraryFailure) -> String {
        if case .network(let detail) = failure {
            return "Нет связи с Мастерской Steam (\(detail)). Проверьте подключение к интернету. Уже полученное сохранено; всё остальное работает без сети."
        }
        return "Сведения из Мастерской не получены: \(Text.failure(failure)) Уже полученное сохранено."
    }

    // MARK: Browsing the Workshop (the tab «Мастерская»)

    public static let tabWorkshop = "Мастерская"
    public static let menuShowWorkshop = "Вкладка «Мастерская»"
    public static let workshopBack = "Назад"
    public static let workshopForward = "Вперёд"
    public static let workshopReload = "Обновить страницу"
    public static let workshopHome = "В начало"
    public static let workshopBackTip = "Предыдущая страница."
    public static let workshopForwardTip = "Следующая страница."
    public static let workshopReloadTip = "Загрузить открытую страницу заново."
    public static let workshopHomeTip = "Первая страница Мастерской Wallpaper Engine: популярные обои, разделы и поиск."
    public static let workshopAddressTip = "Адрес открытой страницы. Изменить его здесь нельзя: вкладка показывает только страницы Мастерской Wallpaper Engine."
    public static let workshopIntro = "Открытые страницы Мастерской Wallpaper Engine на steamcommunity.com. Вход в Steam здесь не предлагается; страницы ничего не сохраняют на этом Mac."
    public static let workshopLoading = "Страница загружается…"
    public static func workshopLoadFailed(_ reason: String) -> String { "Страница не загрузилась: \(reason)" }
    public static let workshopProcessEnded = "Процесс, показывающий страницу, завершился. Нажмите «Обновить страницу»."
    public static func workshopRulesFailed(_ reason: String) -> String {
        "Правила блокировки установить не удалось, поэтому страницы не загружаются: \(reason)"
    }

    /// Said when a click leads to a sign-in page.
    public static let workshopNoSignIn = "Вход в Steam здесь не предлагается, так задумано: \(appName) не просит и не хранит ни пароль, ни код Steam Guard. Откройте страницу обоев и нажмите «Подписаться» над ней: страница откроется в вашем клиенте Steam, где вы уже вошли."
    public static let workshopNoSteamLinks = "Ссылки steam:// из этой вкладки не открываются. Чтобы получить обои, нажмите «Подписаться» над страницей: её откроет ваш клиент Steam."
    public static let workshopNoNewWindow = "Новые окна здесь не открываются: эта ссылка ведёт за пределы Мастерской Wallpaper Engine."
    /// A page of the Workshop itself that asked for a window of its own and could not be shown in the tab.
    public static let workshopNoNewWindowHere = "Новые окна здесь не открываются; откройте эту страницу Мастерской ссылкой в этой вкладке."
    public static let workshopNoDownload = "Файлы из этой вкладки не скачиваются: обои загружает клиент Steam по команде из консоли."
    public static func workshopOutside(_ reason: WorkshopAddress.Outside) -> String {
        let only = "Вкладка показывает только страницы Мастерской Wallpaper Engine"
        switch reason {
        case .notSecure: return "\(only), и только по защищённому соединению (https)."
        case .otherScheme(let scheme): return "\(only); ссылки вида \(DisplayText.clean(scheme, limit: 20)): здесь не открываются."
        case .otherHost(let host): return "\(only); страница \(DisplayText.clean(host, limit: 80)) здесь не открывается."
        case .otherPage: return "\(only): главную, разделы, поиск, работы автора, страницы обоев и коллекций. Эта страница к ним не относится."
        case .otherApplication: return "\(only); это Мастерская другого приложения."
        }
    }

    // The bar of an item page.
    public static let workshopBarNote = "\(appName) сам ничего не скачивает: обои загружает ваш клиент Steam, когда вы подпишетесь на них на их странице в Steam."
    public static let buttonWorkshopAdd = "В список загрузки"
    public static let workshopAddTip = "Добавляет обои в список загрузки «из Мастерской»: в сетке появится плитка «не загружено» с названием и картинкой, а команда попадёт в план загрузки."
    public static let workshopCopyTip = "Команда для консоли Steam, которая загрузит эти обои: workshop_download_item 431960 <номер>."
    public static let workshopCollectionTip = "Читает состав коллекции через открытый Web API Steam и сохраняет его списком загрузки."
    public static let workshopBarChecking = "узнаю в Мастерской, что это за страница…"
    public static let workshopBarOtherApplication = "Это файл другого приложения, не обои Wallpaper Engine."
    public static let workshopBarIsCollection = "Это коллекция: её обои добавляет кнопка «Загрузить коллекцию»."
    public static let workshopAddAlreadyDownloaded = "Эти обои уже в библиотеке."
    public static let workshopAddAlreadyListed = "Эти обои уже в списке загрузки «из Мастерской»."
    public static func workshopPresence(_ presence: WorkshopPresence) -> String {
        if presence.downloaded { return "уже в библиотеке" }
        if !presence.lists.isEmpty {
            return "в списке загрузки (\(presence.lists.map { wantedListName($0.name, kind: $0.kind) }.joined(separator: ", "))), ещё не загружены"
        }
        if presence.known { return "есть в сетке без файлов, в списке загрузки нет" }
        return "нет ни в библиотеке, ни в списке загрузки"
    }
    public static func workshopBarStatus(_ bar: WorkshopBar) -> String {
        let place = workshopPresence(bar.presence)
        switch bar.subject {
        case .checking:
            return "Файл Мастерской \(bar.id): \(workshopBarChecking) Сейчас: \(place)."
        case .unknown(let reason):
            return "Файл Мастерской \(bar.id): сведения получить не удалось (\(reason)). Сейчас: \(place)."
        case .known(let facts):
            let title = DisplayText.clean(facts.title ?? bar.presence.title ?? "")
            let name = title.isEmpty ? "\(bar.id)" : "«\(title)»"
            switch facts.kind {
            case .wallpaper:
                var details: [String] = []
                if let kind = facts.itemKind { details.append(kindName(kind)) }
                if let size = facts.sizeBytes, size > 0 { details.append(bytes(size)) }
                return "Обои \(name)\(details.isEmpty ? "" : " (" + details.joined(separator: ", ") + ")"): \(place)."
            case .collection:
                if let list = bar.presence.collectionList {
                    return "Коллекция \(name): уже загружена списком, обоев \(list.itemCount), из них в библиотеке \(list.presentCount)."
                }
                return "Коллекция \(name): её обои можно добавить в список загрузки целиком."
            case .otherApplication:
                return workshopBarOtherApplication
            case .unavailable:
                return "Файл Мастерской \(bar.id): Web API Steam сведений о нём не отдаёт (скрыт, только для друзей или удалён). Сейчас: \(place)."
            }
        }
    }
    public static func workshopAdded(_ title: String?, id: String) -> String {
        let name = title.map { DisplayText.clean($0) }.flatMap { $0.isEmpty ? nil : "«\($0)»" } ?? "файл \(id)"
        return "В список загрузки добавлено: \(name). Команда для консоли Steam: \(SteamCommands.item(id))."
    }
    public static func workshopCommandCopied(_ id: String) -> String {
        "Команда скопирована: \(SteamCommands.item(id)). Вставьте её в консоль Steam."
    }
    public static func workshopFactsFailed(_ failure: LibraryFailure) -> String {
        if case .network = failure { return "нет связи с Web API Steam" }
        return Text.failure(failure)
    }
    public static let workshopNothingToAdd = "Сейчас открыта не страница обоев: добавлять в список загрузки нечего."
    public static func workshopAddRefused(_ reason: String) -> String { "В список загрузки не добавлено. \(reason)" }

    /// The diagnostic line of the tab: what was stopped.
    public static func workshopBlockedLine(_ log: WorkshopBlockLog) -> String {
        // The hosts are named from the allow-list itself, so the line follows a change of it.
        let names = WorkshopSite.resourceHosts.map { rule -> String in
            switch rule {
            case .exact(let name): return name
            case .below(let domain): return "*." + domain
            }
        }
        let listed = names.count > 1 ? names.dropLast().joined(separator: ", ") + " и " + (names.last ?? "") : (names.first ?? "")
        let allowed = "Страницам разрешены только \(listed); запросы к другим хостам блокирует правило WebKit, и их оно не считает."
        guard log.total > 0 else { return "Остановлено: ничего. \(allowed)" }
        func count(_ kind: WorkshopBlockLog.Kind) -> Int { log.counts[kind] ?? 0 }
        var parts: [String] = []
        if count(.signIn) > 0 { parts.append("переходов ко входу в Steam: \(count(.signIn))") }
        if count(.steamLink) > 0 { parts.append("ссылок steam://: \(count(.steamLink))") }
        if count(.outsidePage) > 0 { parts.append("переходов за пределы Мастерской: \(count(.outsidePage))") }
        if count(.frame) > 0 { parts.append("вложенных страниц: \(count(.frame))") }
        if count(.newWindow) > 0 { parts.append("новых окон: \(count(.newWindow))") }
        if count(.download) > 0 { parts.append("загрузок файлов: \(count(.download))") }
        var text = "Остановлено: " + parts.joined(separator: ", ")
        let hosts = log.hostList.prefix(6).map { "\($0.host) \($0.count)" }
        if !hosts.isEmpty { text += " (\(hosts.joined(separator: ", "))\(log.hostList.count > 6 ? ", …" : ""))" }
        return text + ". " + allowed
    }

    // MARK: Results of actions

    public static func applying(_ title: String) -> String { "Применяю «\(title)»…" }
    public static func doneApplied(_ title: String, _ target: String) -> String { "«\(title)» показывается: \(target)." }
    public static let donePaused = "Пауза."
    public static let doneResumed = "Воспроизведение продолжено."
    public static let doneStopped = "Обои убраны; виден системный фон."
    public static let doneSoundOn = "Звук включён."
    public static let doneSoundOff = "Звук выключен."
    public static let soundNeedsWallpaper = "Звук переключается только у показанных обоев."
    public static func agentSaid(_ words: String) -> String { "Отказ: \(words)" }
    public static let agentGaveNoReason = "(без объяснения)"

    // MARK: Settings of one wallpaper

    public static let settingsTitle = "Настройки обоев"
    public static let settingsNoSelection = "Выберите обои в сетке: здесь появятся их настройки."
    public static let settingsSeveralSelected = "Выбрано несколько обоев. Настройки показываются, когда выбраны одни."
    public static let settingsLoading = "Читаю настройки…"
    public static let settingsNotDownloaded = "Эти обои ещё не загружены: их свойства станут видны после загрузки."
    public static func settingsShowing(_ displays: [String]) -> String {
        "Показываются: \(displays.joined(separator: ", ")). Изменения применяются сразу и сохраняются."
    }
    public static let settingsNotShowing = "Сейчас не показываются. Изменения сохраняются и применятся при показе."
    public static let checkboxItemSound = "Звук"
    public static let itemSoundTip = "Звук этих обоев. Запоминается для них и включается вместе с ними."
    public static let checkboxNetwork = "Доступ во внешнюю сеть"
    public static let networkTip = "По умолчанию веб-обои работают без сети: запросы наружу останавливаются и считаются. Переключатель запоминается для этих обоев; страница при переключении загружается заново."
    public static let networkHostsUnknown = "Куда обои обращаются, видно, пока они показываются."
    public static let networkNoAttempts = "Обои не пытались выйти в сеть."
    public static let networkAllowedNote = "Сеть разрешена: запросы этих обоев не останавливаются и не считаются."
    public static func networkHosts(_ hosts: [WebNetworkInfo.HostCount], attempts: Int) -> String {
        let shown = hosts.prefix(8).map { "\($0.host) (\($0.count))" }.joined(separator: ", ")
        var text = "Обои пытались обратиться (остановлено попыток: \(attempts)): \(shown)"
        if hosts.count > 8 { text += " " + andMore(hosts.count - 8) }
        return text + "."
    }
    /// The line below the network switch.
    public static func networkLine(_ info: WebNetworkInfo?, showing: Bool) -> String {
        guard showing, let info else { return networkHostsUnknown }
        if info.allowed { return networkAllowedNote }
        let hosts = info.triedHosts
        if hosts.isEmpty { return info.attempts > 0 ? "Остановлено попыток выйти в сеть: \(info.attempts)." : networkNoAttempts }
        return networkHosts(hosts, attempts: info.attempts)
    }
    // MARK: Labels of user properties

    /// Wallpaper Engine names the labels of its stock properties by keys of its own interface
    /// (`ui_browse_properties_scheme_color`); the words behind them are in its language files,
    /// which this application does not have. The table gives the Russian words for the keys
    /// that occur, by what follows the prefix. The hosts' English wording of such a key
    /// ("Scheme Color") is the same entry with spaces.
    static let propertyKeyLabels: [String: String] = [
        "scheme_color": "Цвет схемы",
        "accent_color": "Акцентный цвет",
        "background_color": "Цвет фона",
        "car_body_color": "Цвет кузова",
        "car_stripes_color": "Цвет полос",
        "rims_color": "Цвет дисков",
        "shading": "Затенение",
        "noise_fx": "Шум",
        "mountain_scale": "Высота гор",
        "sun_top": "Солнце: верх",
        "sun_bottom": "Солнце: низ",
        "clouds": "Облака",
        "horizon": "Горизонт",
        "grid_near": "Сетка вблизи",
        "grid_far": "Сетка вдали",
        "grid_background": "Фон сетки",
        "style": "Стиль",
        "large": "Крупные",
        "small": "Мелкие",
        "count": "Количество",
        "glow": "Свечение",
        "brightness": "Яркость",
        "speed": "Скорость",
        "mode": "Режим",
        "length": "Длина",
        "color": "Цвет",
        "opacity": "Непрозрачность",
        "size": "Размер",
        "scale": "Масштаб",
        "volume": "Громкость",
        "position": "Положение",
        "direction": "Направление",
        "intensity": "Интенсивность",
    ]

    /// The part of an interface key of Wallpaper Engine that says what it is about:
    /// `ui_browse_properties_scheme_color` gives `scheme_color`. nil for a text that is no such
    /// key (an author's own label).
    static func propertyKeyToken(_ text: String) -> String? {
        let lower = text.lowercased()
        guard lower.hasPrefix("ui_"), lower.count > 3,
              lower.unicodeScalars.allSatisfy({ ($0.value >= 97 && $0.value <= 122) || ($0.value >= 48 && $0.value <= 57) || $0 == "_" }) else { return nil }
        var token = String(lower.dropFirst(3))
        if let range = token.range(of: "properties_") {
            token = String(token[range.upperBound...])
        } else if let underscore = token.firstIndex(of: "_") {
            // `ui_<section>_<what>`: the section says where in the editor, not what.
            token = String(token[token.index(after: underscore)...])
        }
        token = token.trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        return token.isEmpty ? nil : token
    }

    /// The label of a user property (or of one of its choices) as the settings panel shows it:
    /// never a raw key. A key of Wallpaper Engine's interface, and the hosts' English wording
    /// of one, is shown in Russian when the table knows it; a key it does not know is shown
    /// without its `ui_…` prefix, as words. An author's own text stays as he wrote it.
    /// `fallback` (the property's name) stands for an empty label.
    public static func propertyLabel(_ text: String, fallback: String = "") -> String {
        var label = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if label.isEmpty { label = fallback.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard !label.isEmpty else { return label }
        if let token = propertyKeyToken(label) {
            if let known = propertyKeyLabels[token] { return known }
            let words = token.split(separator: "_").joined(separator: " ")
            return words.prefix(1).uppercased() + words.dropFirst()
        }
        // The English wording a scene host gives such a key: "Scheme Color", "Scheme color".
        let wording = label.lowercased().split(whereSeparator: { $0 == " " || $0 == "_" }).joined(separator: "_")
        if wording.contains("_"), let known = propertyKeyLabels[wording] { return known }
        return label
    }

    /// A colour value ("0.984313725490196 1 0") as the panel writes it next to the colour well:
    /// each part with at most two decimals ("0.98 1 0"). A text that is no colour stays as it is.
    public static func colourValue(_ text: String) -> String {
        let parts = text.split(separator: " ").map { Double($0) }
        guard parts.count >= 3, parts.count <= 4, parts.allSatisfy({ $0 != nil && $0!.isFinite }) else { return text }
        return parts.map { part -> String in
            var short = String(format: "%.2f", part ?? 0)
            while short.hasSuffix("0") { short.removeLast() }
            if short.hasSuffix(".") { short.removeLast() }
            return short == "-0" ? "0" : short
        }.joined(separator: " ")
    }

    public static let propertiesHeading = "Свойства"
    public static let propertiesNone = "У этих обоев нет настраиваемых свойств."
    public static let buttonReset = "Сбросить"
    public static let resetTip = "Вернуть все свойства к значениям, объявленным в самих обоях, а параметры этого раздела (скорость, выравнивание, цвет полей, отражение, фильтр, настройки цвета, параллакс) к значениям по умолчанию. Если обои показываются, они будут показаны заново."
    /// A kind of property that is shown and cannot be changed yet.
    public static func propertyNotEditable(type: String) -> String {
        switch type {
        case "file": return "файл: выбрать пока нельзя"
        case "directory": return "папка: выбрать пока нельзя"
        case "scenetexture": return "текстура сцены: изменить пока нельзя"
        case "usershortcut": return "сочетание клавиш: изменить пока нельзя"
        case "combo": return "список без вариантов: выбирать не из чего"
        default: return "тип «\(type)»: изменить пока нельзя"
        }
    }
    public static func propertyCurrentValue(_ value: String) -> String { "сейчас: \(value)" }
    /// Why the properties of an item could not be read. Only what WEKit says about a file it
    /// cannot read is in its own words.
    public static func declarationFailed(_ error: WallpaperDeclaration.ReadError) -> String {
        let reason: String
        switch error {
        case .unreadable(let words):
            reason = words
        case .presetWithoutBase:
            reason = "это пресет, но в его project.json не названы обои Мастерской, на которых он построен."
        case .presetBaseMissing(let id):
            reason = "это пресет обоев Мастерской \(id), а их в библиотеке нет. Загрузите их (команда для консоли Steam: \(SteamCommands.item(id))), и свойства появятся."
        case .presetOfPreset(let id):
            reason = "это пресет обоев Мастерской \(id), а они сами являются пресетом."
        }
        return "Свойства этих обоев не прочитаны: \(reason)"
    }
    public static func presetValuesSkipped(_ names: [String]) -> String {
        "Значения пресета не подходят обоям, на которых он построен, и пропущены: \(names.prefix(8).joined(separator: ", "))."
    }
    public static func settingsDropped(_ names: [String]) -> String {
        "Сохранённые значения больше не подходят этим обоям и не применяются: \(names.prefix(8).joined(separator: ", "))."
    }
    public static func settingsIssues(_ issues: [String]) -> String { "Замечания: " + issues.prefix(4).joined(separator: "; ") }
    public static func propertyApplied(_ label: String, _ value: String, displays: Int) -> String {
        displays > 0 ? "«\(label)»: \(value). Применено (дисплеев: \(displays)) и сохранено."
            : "«\(label)»: \(value). Сохранено; применится, когда обои будут показаны."
    }
    public static let valueYes = "да"
    public static let valueNo = "нет"
    public static func propertyValueRefused(_ label: String) -> String { "Значение для «\(label)» не подходит этим обоям; ничего не изменено." }
    public static func propertyUnknown(_ name: String) -> String { "У этих обоев нет свойства «\(name)», которое можно изменить." }
    public static func propertiesReset(displays: Int) -> String {
        displays > 0 ? "Свойства возвращены к объявленным значениям; обои показаны заново (дисплеев: \(displays))."
            : "Свойства возвращены к объявленным значениям."
    }
    public static let propertiesResetNothing = "Свойства и так имеют объявленные значения."
    public static func networkChanged(_ allowed: Bool, displays: Int) -> String {
        var text = allowed ? "Доступ во внешнюю сеть разрешён этим обоям." : "Доступ во внешнюю сеть закрыт для этих обоев."
        if displays > 0 { text += " Страница загружена заново (дисплеев: \(displays))." }
        return text
    }
    public static let networkOnlyForWeb = "Доступ в сеть есть только у веб-обоев."
    public static func itemSoundChanged(_ on: Bool, displays: Int) -> String {
        var text = on ? "Звук этих обоев включён." : "Звук этих обоев выключен."
        if displays == 0 { text += " Сохранено; применится при показе." }
        return text
    }
    public static func settingsNotSaved(_ reason: String) -> String { "Настройка не сохранена: \(reason)" }
    /// The sound of a playlist item was changed from the agent's menu and the library could not keep it.
    public static func soundFollowFailed(_ titles: [String], _ reason: String) -> String {
        "Звук обоев \(titles.map { "«\($0)»" }.joined(separator: ", ")) изменён в меню в строке меню, но запомнить это в библиотеке не удалось: \(reason)"
    }
    public static func savedValuesNotApplied(_ words: String) -> String {
        "Сохранённые значения свойств не приняты (\(words)); обои показаны с объявленными значениями."
    }
    public static let propertiesNeededReload = "Эта версия не меняет свойства на ходу: обои показаны заново."

    // MARK: Playback options of one wallpaper

    public static let optionsHeading = "Воспроизведение"
    public static func optionLabel(_ name: OptionName) -> String {
        switch name {
        case .volume: return "Громкость"
        // Not just «Скорость»: scenes have a property of that name, and both rows stand in one panel.
        case .rate: return "Скорость воспроизведения"
        // The words of Wallpaper Engine's Russian panel (the owner's pictures of 2026-11-28).
        case .scaling: return "Выравнивание"
        case .background: return "Цвет полей"
        case .flip: return "Отразить"
        case .fps: return "Ограничение кадров"
        case .color: return "Показать настройки цвета"
        case .brightness: return "Яркость"
        case .contrast: return "Контраст"
        case .saturation: return "Насыщенность"
        case .hue: return "Оттенок"
        case .filter: return "Фильтр изображений"
        case .filterStrength: return "Интенсивность фильтра"
        case .parallax: return "Смещение мыши"
        // Round 2 of increment 11, in the words of Wallpaper Engine's panel.
        case .audio: return "Запись звука"
        case .position: return "Позиция"
        case .panX: return "Горизонтально"
        case .panY: return "Вертикально"
        case .zoom: return "Увеличить"
        }
    }
    /// How the picture meets the display. A word this version does not know is shown as it is spelled.
    public static func scalingName(_ scaling: String) -> String {
        switch scaling {
        // Wallpaper Engine's five: Заполнить / Заполнение / Центр / Растянуть / Свободный.
        case "fill": return "Заполнить"
        case "fit": return "Заполнение"
        case "stretch": return "Растянуть"
        case "center": return "Центр"
        case "free": return "Свободный"
        default: return scaling
        }
    }
    public static let scalingTip = "Заполнить: картинка закрывает весь экран, лишние края обрезаются. Заполнение: картинка видна целиком, по краям поля. Центр: в исходном размере, без масштабирования. Растянуть: на весь экран с искажением пропорций. Свободный: размер и место задаются ползунками «Горизонтально», «Вертикально» и «Увеличить»."
    static func decimal(_ number: Double, digits: Int) -> String {
        var text = String(format: "%.\(digits)f", number)
        if text.contains(".") {
            while text.hasSuffix("0") { text.removeLast() }
            if text.hasSuffix(".") { text.removeLast() }
        }
        return text.replacingOccurrences(of: ".", with: ",")
    }
    /// The value of an option as the panel words it: «70 %», «150 %» (the rate, as Wallpaper
    /// Engine shows it), «30 кадр/с», the scaling by name, a colour slider as its number.
    public static func optionValue(_ name: OptionName, _ value: PropertyValue) -> String {
        switch (name, value) {
        case (.volume, .number(let number)): return "\(Int((number * 100).rounded())) %"
        case (.rate, .number(let number)): return "\(Int((number * 100).rounded())) %"
        case (.fps, .number(let number)): return "\(Int(number.rounded())) кадр/с"
        case (.scaling, .string(let text)): return scalingName(text)
        case (.flip, .bool(let flag)), (.color, .bool(let flag)), (.parallax, .bool(let flag)), (.audio, .bool(let flag)): return flag ? valueYes : valueNo
        case (.position, .number(let number)), (.panX, .number(let number)), (.panY, .number(let number)): return "\(Int(number.rounded()))"
        case (.zoom, .number(let number)): return "\(Int(number.rounded())) %"
        case (.brightness, .number(let number)), (.contrast, .number(let number)), (.saturation, .number(let number)), (.hue, .number(let number)):
            return "\(Int(number.rounded()))"
        case (.filterStrength, .number(let number)): return "\(Int(number.rounded())) %"
        case (.filter, .string(let stem)): return stem.isEmpty ? filterNone : ColourTables.readableName(stem)
        default: return value.plainText
        }
    }
    /// «Фильтр изображений»: no table.
    public static let filterNone = "Нет"
    /// A table that is saved for the wallpaper and no longer in the base files.
    public static func filterMissing(_ stem: String) -> String { "\(ColourTables.readableName(stem)) (нет в базовых файлах)" }
    public static let filterTip = "Таблица цветов из базовых файлов Wallpaper Engine (assets/materials/lut). Сила фильтра задаётся ниже."
    public static let colourTip = "Яркость, контраст, насыщенность и оттенок: 50 — без изменений."
    public static let parallaxTip = "Камера сцены следует за указателем мыши. Предлагается только для сцен, которые сами это включают."
    /// Options that do nothing for this kind of wallpaper: they are not shown.
    public static func optionsNotOffered(_ names: [OptionName], kind: ItemKind) -> String {
        "Для таких обоев (\(kindName(kind.rawValue))) не предлагаются: " + names.map { "«\(optionLabel($0))»" }.joined(separator: ", ") + "."
    }
    /// An option of increment 6 that the running agent does not know.
    public static func optionNotInAgent(_ name: OptionName) -> String {
        "Эта версия не знает параметра «\(optionLabel(name))»; ничего не изменено."
    }
    public static let parallaxNotOffered = "Эта сцена не предлагает параллакс мыши: её камера не следует за указателем. Ничего не изменено."
    public static let optionsNeedAgent = "Параметры воспроизведения меняются, когда обои запущены."
    public static let optionsNotInAgent = "Эта версия не принимает параметры воспроизведения: громкость, скорость, выравнивание, отражение и ограничение кадров."
    /// An option the renderer of this kind of wallpaper does not take.
    public static func optionNotTaken(_ name: OptionName, kind: ItemKind) -> String {
        "«\(optionLabel(name))»: такие обои (\(kindName(kind.rawValue))) этот параметр не принимают."
    }
    public static let backgroundNeedsBars = "«Цвет полей» действует только при выравнивании «Заполнение» и «Центр»."
    public static func optionsReload(_ names: [OptionName]) -> String {
        let listed = names.map { "«\(optionLabel($0))»" }.joined(separator: ", ")
        return names.count == 1 ? "Смена параметра \(listed) начинает эти обои заново." : "Смена параметров \(listed) начинает эти обои заново."
    }
    public static func optionApplied(_ name: OptionName, _ value: String, displays: Int, reloaded: Bool) -> String {
        var text = displays > 0 ? "«\(optionLabel(name))»: \(value). Применено (дисплеев: \(displays)) и сохранено."
            : "«\(optionLabel(name))»: \(value). Сохранено; применится, когда обои будут показаны."
        if reloaded { text += " Обои начались заново: на ходу этот параметр не меняется." }
        return text
    }
    public static func optionRefused(_ name: OptionName) -> String { "Значение параметра «\(optionLabel(name))» не подходит; ничего не изменено." }
    public static let buttonResetOptions = "Сбросить"
    public static let resetOptionsTip = "Вернуть громкость и ограничение кадров этих обоев к значениям по умолчанию. Новые версии меняют их на ходу; прежняя версия показывает обои заново."
    /// `displays`: shown again with `set`; `live`: put back while they run (`set-options` with `null`).
    public static func optionsReset(displays: Int, live: Int = 0) -> String {
        var text = "Параметры воспроизведения возвращены к значениям по умолчанию"
        if live > 0 { text += "; на ходу, без перезапуска (дисплеев: \(live))" }
        if displays > 0 { text += "; обои показаны заново (дисплеев: \(displays))" }
        return text + "."
    }
    /// The engine of a scene plays only part of the contract's rates.
    public static func rateLimited(_ limits: ClosedRange<Double>, engine: String?) -> String {
        let range = "от \(optionValue(.rate, .number(limits.lowerBound))) до \(optionValue(.rate, .number(limits.upperBound)))"
        let name = optionLabel(.rate)
        return engine.map { "«\(name)»: движок \($0) играет сцены \(range)." } ?? "«\(name)»: эти обои играются \(range)."
    }
    public static func rateOutsideEngine(_ limits: ClosedRange<Double>, engine: String?) -> String {
        rateLimited(limits, engine: engine) + " Ничего не изменено."
    }
    /// The agent's own notes about the wallpaper it shows (its words, not translated).
    /// The notes of the agent that have Russian words here; nil for any other.
    public static func agentNoteInRussian(_ note: String) -> String? {
        // Increment 7: SpanWebRenderer's note (the layout `span` does not stretch a page).
        if note.contains("web pages are not stretched") { return spanWebNote }
        return nil
    }
    public static let spanWebNote = "веб-страницы не растягиваются на все мониторы: каждый монитор показывает страницу в своём размере"
    public static func rendererNotes(_ notes: [String]) -> String {
        let shown = notes.prefix(3).map { agentNoteInRussian($0) ?? DisplayText.clean($0, limit: 300) }
        return "Замечания: " + shown.joined(separator: "; ") + (notes.count > 3 ? "; …" : "")
    }
    /// The agent's note that a scene loaded and its engine draws one flat colour ("the scene
    /// loaded, but the engine wm draws nothing: ..."). The window says that in Russian with the
    /// colour and a hint (`sceneBlankHint`), so the note is left out of «Замечания».
    public static func isBlankPictureNote(_ note: String) -> Bool {
        note.hasPrefix("the scene loaded, but the engine ") && note.contains(" draws nothing")
    }
    public static let optionsResetNothing = "Параметры воспроизведения и так имеют значения по умолчанию."

    // MARK: The scene engine

    public static let engineLabel = "Движок сцены"
    public static let engineAuto = "Автоматически"
    public static func engineChoice(_ name: String, available: Bool) -> String { available ? name : "\(name) (не установлен)" }
    public static func engineUnknownChoice(_ name: String) -> String { "\(name) (такого движка нет)" }
    public static let engineTip = "«Автоматически»: движки пробуются по порядку, и берётся тот, что показал сцену с меньшим числом замечаний. Названный движок используется один, без замены."
    public static let enginesNeedAgent = "Движок сцены выбирается, когда обои запущены."
    public static let enginesNotInAgent = "Эта версия выбирает движок сцены сама: выбора нет."
    public static let engineOnlyForScenes = "Движок выбирается только для сцен."
    public static func engineUnknown(_ name: String) -> String { "Нет движка «\(name)»; ничего не изменено." }
    public static func engineNotInstalled(_ name: String) -> String { "Движок «\(name)» не установлен; ничего не изменено." }
    /// What one engine that was tried before the one that draws the scene reported.
    public static func engineAttempt(_ attempt: EngineAttempt) -> String {
        let own = attempt.error
        // Two codes that appear only in `tried`: an engine whose host is not installed (it was
        // not started), and one whose load was compared with the one that shows the scene.
        switch attempt.code {
        case "scene-host-missing":
            return "\(attempt.engine): не установлен"
        case "scene-incomplete":
            return "\(attempt.engine): тоже загрузил сцену, но с бо́льшими недочётами" + (own.isEmpty ? "" : ". Ответ движка: \(own)")
        case "scene-blank":
            return "\(attempt.engine): загрузил сцену, но рисовал пустой кадр (один цвет)"
        default:
            break
        }
        if let code = attempt.code, let meaning = agentCodeMeaning(code) {
            return own.isEmpty ? "\(attempt.engine): \(meaning)" : "\(attempt.engine): \(meaning) Ответ движка: \(own)"
        }
        return "\(attempt.engine): \(own.isEmpty ? agentGaveNoReason : own)"
    }
    /// Which engine draws the scene, and what the engines that were tried before it reported.
    public static func engineStatus(_ scene: SceneInfo) -> String {
        var text = "Сейчас сцену рисует движок \(scene.engine)."
        guard !scene.tried.isEmpty else { return text }
        text += " " + enginesTriedHeading(scene.tried) + " " + scene.tried.map(engineAttempt).joined(separator: "; ")
        if let last = text.last, !".!?…".contains(last) { text += "." }
        return text
    }
    /// «До него пробовался» while every entry is a failure before it; «Другие движки:» when an
    /// entry is an engine that is not installed or one that was compared with it.
    static func enginesTriedHeading(_ tried: [EngineAttempt]) -> String {
        if tried.contains(where: { $0.code == "scene-host-missing" || $0.code == "scene-incomplete" || $0.code == "scene-blank" }) { return "Другие движки:" }
        return tried.count == 1 ? "До него пробовался" : "До него пробовались"
    }
    // MARK: A scene that draws nothing (the agent's capability `picture-check`)

    /// The agent looked at the frames of the scene and every point was one colour.
    public static let sceneBlank = "Сцена загрузилась, но рисует пустой кадр"
    /// The same inside a status line (after «воспроизводится · …»).
    public static let sceneBlankInLine = "сцена загрузилась, но рисует пустой кадр"
    /// What to do about it, for the settings panel. `requested`: the engine the owner named,
    /// nil for «Автоматически». `others`: the installed engines other than the one that draws.
    public static func sceneBlankHint(_ scene: SceneInfo, requested: String?, others: [String], trying: Bool = false) -> String {
        var text = sceneBlank
        if let colour = scene.pictureColour, !colour.isEmpty { text += " (весь кадр одного цвета: \(colour) из 255)" }
        text += ". Движок \(scene.engine) эту сцену загрузил, но нарисовать не смог."
        if trying { return text + " Сейчас пробуется другой движок." }
        let blankToo = scene.tried.filter { $0.code == "scene-blank" }.map(\.engine)
        let failed = scene.tried.filter { $0.code != "scene-blank" && $0.code != "scene-host-missing" && $0.code != "scene-incomplete" }.map(\.engine)
        let untried = others.filter { !blankToo.contains($0) && !failed.contains($0) }
        if requested != nil {
            // An engine named by the owner is never replaced by the agent.
            if untried.isEmpty { return text + " Другого установленного движка нет." }
            return text + " Этот движок выбран вами, поэтому он не заменяется. Выберите в списке «Движок сцены» другой движок"
                + " (\(untried.joined(separator: ", "))) или «Автоматически»."
        }
        if !blankToo.isEmpty || !failed.isEmpty {
            var parts: [String] = []
            if !blankToo.isEmpty { parts.append("\(blankToo.joined(separator: ", ")) тоже рисует пустой кадр") }
            if !failed.isEmpty { parts.append("\(failed.joined(separator: ", ")) эту сцену не загрузил") }
            text += " Проверен и другой движок: " + parts.joined(separator: "; ") + "."
            if untried.isEmpty { return text + " Сейчас эту сцену не рисует ни один движок; выбирать другой движок бессмысленно." }
        }
        if untried.isEmpty { return text + " Другого установленного движка нет." }
        return text + " Выберите в списке «Движок сцены» другой движок (\(untried.joined(separator: ", ")))."
    }

    public static func engineChanged(_ engine: String?, displays: Int) -> String {
        var text = engine.map { "Движок этой сцены: \($0)." } ?? "Движок этой сцены выбирается автоматически."
        text += displays > 0 ? " Сцена показана заново (дисплеев: \(displays))." : " Сохранено."
        return text
    }

    // MARK: Rules of the agent

    public static let buttonRules = "Правила…"
    public static let menuRules = "Правила…"
    public static let rulesTitle = "Правила"
    public static let rulesIntro = "Правила действуют на все обои сразу и работают и при закрытом окне \(appName)."
    public static let buttonDone = "Готово"
    public static func ruleLabel(_ name: AgentRules.Name) -> String {
        switch name {
        case .onBattery: return "Обои при работе от аккумулятора"
        case .lowPowerMode: return "Обои в режиме энергосбережения"
        case .fps: return "Ограничение кадров по умолчанию"
        case .sceneScale: return "Качество сцен"
        case .pauseWhenCovered: return "Пауза, когда рабочий стол не виден"
        case .clicks: return "Передавать обоям щелчки по рабочему столу"
        case .audio: return audioRuleLabel
        }
    }
    public static let ruleKeep = "как обычно"
    public static let rulePause = "пауза"
    public static let ruleFpsNote = "Для сцен и веб-страниц, у которых своё ограничение не задано."
    public static let ruleSceneScaleNote = "Сцена рисуется в этой доле пикселей дисплея и растягивается на весь экран: меньше — легче для процессора и памяти."
    public static let rulePauseWhenCoveredNote = "Выключите, чтобы обои продолжали играть под полноэкранными окнами."
    public static let ruleClicksNote = "Щелчок левой кнопкой по рабочему столу получают и обои: веб-страница или сцена, которая принимает щелчки. Щелчок по значку на рабочем столе тоже доходит до обоев; Finder получает его как обычно."
    /// Why the switch for clicks cannot be used: the agent does not list the capability `clicks`.
    public static let clicksNotInAgent = "Эта версия не передаёт обоям щелчки по рабочему столу."
    /// The value of a rule in words: «ставить обои на паузу», «30 кадр/с», «75 %», «да».
    public static func ruleValue(_ name: AgentRules.Name, _ value: PropertyValue) -> String {
        switch (name, value) {
        case (.onBattery, .string(let text)), (.lowPowerMode, .string(let text)):
            return text == "pause" ? rulePause : (text == "keep" ? ruleKeep : text)
        case (.fps, .number(let number)): return "\(Int(number.rounded())) кадр/с"
        case (.sceneScale, .number(let number)): return "\(Int((number * 100).rounded())) %"
        case (.pauseWhenCovered, .bool(let flag)), (.clicks, .bool(let flag)): return flag ? valueYes : valueNo
        case (.audio, .string(let text)): return text == "on" ? "включена" : (text == "off" ? "выключена" : text)
        default: return value.plainText
        }
    }
    public static let rulesNeedAgent = "Правила меняются, когда обои запущены."
    public static let rulesNotInAgent = "В этой версии нет настраиваемых правил."
    public static let ruleNotReported = "Значение этого правила неизвестно."
    /// Why one rule cannot be changed while the others can: the agent lacks its capability.
    public static func ruleNotInAgent(_ name: AgentRules.Name) -> String {
        switch name {
        case .clicks: return clicksNotInAgent
        case .audio: return audioNotInAgent
        default: return rulesNotInAgent
        }
    }
    public static func ruleChanged(_ name: AgentRules.Name, _ value: PropertyValue) -> String {
        "Правило «\(ruleLabel(name))»: \(ruleValue(name, value))."
    }
    public static func ruleRefused(_ name: AgentRules.Name) -> String { "Значение правила «\(ruleLabel(name))» не подходит; ничего не изменено." }

    // MARK: Playlists

    public static let tabPlaylists = "Плейлисты"
    public static let playlistsMenu = "Плейлисты"
    public static let menuShowPlaylists = "Вкладка «Плейлисты»"
    public static let playlistNew = "Новый плейлист…"
    public static let playlistNewWithSelection = "Новый плейлист с выбранными обоями…"
    public static let playlistFromCollectionMenu = "Из коллекции"
    public static func playlistFromCollection(_ name: String, _ count: Int) -> String { "Новый плейлист из коллекции «\(name)» (\(count))…" }
    public static let playlistNoCollections = "Коллекций пока нет"
    public static let buttonRenamePlaylist = "Переименовать…"
    public static let buttonDeletePlaylist = "Удалить…"
    public static func playlistAddSelection(_ name: String) -> String { "Добавить выбранные в «\(name)»" }
    public static func playlistRemoveSelection(_ name: String) -> String { "Убрать выбранные из «\(name)»" }
    public static let playlistNamePrompt = "Название нового плейлиста"
    public static func playlistRenamePrompt(_ name: String) -> String { "Новое название плейлиста «\(name)»" }
    public static func confirmDeletePlaylistTitle(_ name: String) -> String { "Удалить плейлист «\(name)»?" }
    public static func confirmDeletePlaylistText(_ count: Int, playingOn: [String]) -> String {
        var text = "Удаляется только сам плейлист (обоев в нём: \(count)). Обои остаются в библиотеке."
        if !playingOn.isEmpty {
            text += " Сейчас он играет: \(playingOn.joined(separator: ", ")). Там он продолжит играть по своей копии, пока вы не поставите другие обои или другой плейлист."
        }
        return text
    }
    public static let confirmDeletePlaylistButton = "Удалить плейлист"
    public static func playlistCreated(_ name: String, added: Int) -> String {
        added > 0 ? "Плейлист «\(name)» создан, обоев в нём: \(added)." : "Плейлист «\(name)» создан."
    }
    public static func playlistRenamed(_ old: String, _ new: String) -> String { "Плейлист «\(old)» теперь называется «\(new)»." }
    public static func playlistDeleted(_ name: String, stillPlaying: Int) -> String {
        var text = "Плейлист «\(name)» удалён. Обои остались в библиотеке."
        if stillPlaying > 0 { text += " На дисплее он продолжает играть по своей копии, пока вы не поставите что-то другое." }
        return text
    }
    public static func playlistAdded(_ name: String, added: Int, asked: Int) -> String {
        added == asked ? "Добавлено в плейлист «\(name)»: \(added)." : "Добавлено в плейлист «\(name)»: \(added); уже были в нём: \(asked - added)."
    }
    public static func playlistRemoved(_ name: String, removed: Int) -> String { "Убрано из плейлиста «\(name)»: \(removed)." }
    public static func playlistMoved(_ title: String, place: Int) -> String { "«\(title)» теперь на месте \(place)." }
    public static func playlistOptionsSaved(_ name: String) -> String { "Настройки плейлиста «\(name)» сохранены." }
    public static func playlistFailed(_ reason: String) -> String { "Плейлист не изменён: \(reason)" }
    public static let playlistBadInterval = "Интервал смены — от 10 секунд до 24 часов."
    public static let playlistBadTransitionSeconds = "Длительность перехода — от 0,2 до 5 секунд."
    public static let playlistBadTimes = "Время записывается как ЧЧ:ММ через запятую, например: 08:00, 20:30."
    public static let playlistDailyNeedsTimes = "Для смены в заданное время нужно хотя бы одно время (ЧЧ:ММ)."
    /// Shown when "at given times" was chosen and no time is entered yet.
    public static let playlistEnterTimes = "Введите время смены (ЧЧ:ММ, несколько через запятую) и нажмите Return. Пока времени нет, плейлист меняется как раньше."

    public static func playlistRowTitle(_ playlist: PlaylistInfo) -> String {
        playlist.missingCount > 0 ? "\(playlist.name) — \(playlist.items.count) (не загружено: \(playlist.missingCount))" : "\(playlist.name) — \(playlist.items.count)"
    }
    public static let playlistsEmpty = "Плейлистов пока нет. На вкладке «Установлено» выберите обои и создайте плейлист в меню «Плейлисты», или создайте его здесь из коллекции."
    public static let playlistNoneChosen = "Выберите плейлист слева."
    public static let playlistItemsEmpty = "В этом плейлисте пока нет обоев. Добавьте их на вкладке «Установлено»: меню «Плейлисты» или меню плитки."
    public static let playlistColumnNumber = "№"
    public static let playlistColumnTitle = "Обои"
    public static let playlistColumnKind = "Тип"
    public static let playlistItemMissing = "не загружено — пропускается"
    public static let playlistItemWindowsOnly = "программа Windows — пропускается"
    public static let buttonMoveUp = "Вверх"
    public static let buttonMoveDown = "Вниз"
    public static let buttonRemoveFromPlaylist = "Убрать из плейлиста"
    public static let playlistDragTip = "Порядок меняется перетаскиванием строк или кнопками «Вверх» и «Вниз»."
    public static let playlistOrderLabel = "Порядок:"
    public static func playlistOrderName(_ order: PlaylistOptions.Order) -> String {
        switch order {
        case .sequence: return "По порядку"
        case .shuffle: return "Вперемешку"
        }
    }
    public static let playlistModeLabel = "Смена:"
    public static func playlistModeName(_ mode: PlaylistOptions.Mode) -> String {
        switch mode {
        case .timer: return "По таймеру"
        case .daily: return "В заданное время"
        case .manual: return "Только вручную"
        case .logon, .daytime, .weekday: return stripModeName(mode)
        }
    }
    public static let playlistIntervalLabel = "каждые"
    public static let playlistIntervalUnits = ["секунд", "минут", "часов"]
    public static let playlistTimesLabel = "ежедневно в"
    public static let playlistTimesPlaceholder = "08:00, 20:30"
    public static let playlistTransitionLabel = "Переход:"
    public static func playlistTransitionName(_ transition: PlaylistOptions.Transition) -> String {
        switch transition {
        case .none: return "Без перехода"
        case .fade: return "Плавное появление"
        }
    }
    public static let playlistTransitionSecondsLabel = "длительность, с"
    public static let playlistAssignLabel = "Назначить на:"
    public static let buttonAssignPlaylist = "Назначить"
    public static let playlistNeedsAgent = "Плейлист назначается, когда обои запущены."
    public static let playlistNotInAgent = "Эта версия не играет плейлисты: назначить нельзя."
    public static let playlistNoneOnDisplay = "На дисплее не играет плейлист."
    /// `windowsPrograms`: downloaded items of the playlist that are programs for Windows. A
    /// playlist that holds nothing else is not "without downloaded wallpapers": what it has is
    /// downloaded and cannot play on a Mac.
    public static func playlistNothingToPlay(_ name: String, notDownloaded: Int, windowsPrograms: Int = 0) -> String {
        var text: String
        if windowsPrograms > 0, notDownloaded == 0 {
            text = "В плейлисте «\(name)» только программы для Windows (\(windowsPrograms)): на Mac они не играют, играть нечего."
        } else {
            text = "В плейлисте «\(name)» нет загруженных обоев: играть нечего."
            if notDownloaded > 0 { text += " Не загружено: \(notDownloaded)." }
            if windowsPrograms > 0 { text += " Программ для Windows: \(windowsPrograms) (на Mac они не играют)." }
        }
        return text
    }
    /// Added to the message of a handover that left programs for Windows out.
    public static func playlistSkippedWindows(_ count: Int) -> String { "Программы для Windows пропущены: \(count)." }
    public static func playlistAssigned(_ name: String, _ target: String, count: Int, notDownloaded: Int, overLimit: Int) -> String {
        var text = "Плейлист «\(name)» играет: \(target). Обоев в нём: \(count)."
        if notDownloaded > 0 { text += " Не загруженные обои пропущены: \(notDownloaded)." }
        if overLimit > 0 { text += " Играет не больше \(PlaylistOptions.maximumItems) обоев плейлиста; остальные (\(overLimit)) не переданы." }
        return text
    }
    /// What is shown under the settings of a playlist: where it plays now.
    public static func playlistPlaying(_ displays: [String]) -> String {
        displays.isEmpty ? "Сейчас не играет ни на одном дисплее." : "Сейчас играет: \(displays.joined(separator: ", ")). Изменения применяются сразу."
    }
    /// A wallpaper of a playlist that the agent could not show in the last round.
    public static func playlistItemFailed(_ title: String, _ reason: String) -> String { "Не удалось показать «\(title)»: \(reason)" }
    public static func playlistResent(displays: Int) -> String { "Плейлист обновлён и на дисплеях (дисплеев: \(displays))." }
    public static func playlistResendFailed(_ name: String, _ display: String, _ reason: String) -> String {
        "Плейлист «\(name)» не обновлён на дисплее (\(display)): \(reason)"
    }
    public static func playlistResendNothing(_ name: String, _ display: String) -> String {
        "В плейлисте «\(name)» не осталось загруженных обоев; на дисплее (\(display)) играет прежний список."
    }
    /// For a display that plays a playlist: a single `set` would end the playlist, so the change
    /// travels with the playlist and is in force when the wallpaper comes round again.
    public static func playlistTakesLater(displays: Int) -> String {
        "На дисплее с плейлистом (дисплеев: \(displays)) обои не перезапускались: изменение передано вместе с плейлистом и вступит в силу при следующем показе этих обоев."
    }
    public static let buttonPrevious = "Предыдущие"
    public static let buttonNext = "Следующие"
    public static let previousTip = "Показать предыдущие обои плейлиста."
    public static let nextTip = "Показать следующие обои плейлиста."
    public static let playlistButtonsNeedPlaylist = "На этом дисплее не играет плейлист."
    public static let playlistStepsOneItem = "В плейлисте одни обои: переключать не на что."
    public static let playlistStepsBusy = "Подождите: действие ещё выполняется."
    /// The place of what shows in a playlist: «3 из 12» (`index` counts from 0).
    public static func playlistPosition(index: Int, count: Int) -> String {
        "\(min(max(index, 0) + 1, count)) из \(count)"
    }
    public static let donePlaylistNext = "Показаны следующие обои плейлиста."
    public static let donePlaylistPrevious = "Показаны предыдущие обои плейлиста."
    /// The line of a display row about its playlist.
    public static func playlistLine(_ playlist: PlaylistStatus, inLibrary: Bool) -> String {
        var parts = ["плейлист «\(playlist.name)»" + (inLibrary ? "" : " (в библиотеке такого нет)")]
        if playlist.count > 0 { parts.append(playlistPosition(index: playlist.index, count: playlist.count)) }
        if let next = playlist.nextChangeSeconds {
            parts.append("до смены \(duration(next))")
        } else if playlist.mode == "manual" {
            parts.append("смена вручную")
        }
        if !playlist.failures.isEmpty { parts.append("не показано: \(playlist.failures.count)") }
        return parts.joined(separator: " · ")
    }
    /// The same with the settings in words and every failure of the last round, one per wallpaper.
    public static func playlistTip(_ playlist: PlaylistStatus, title: (String) -> String?) -> String {
        var lines = [playlistLine(playlist, inLibrary: true)]
        var how: [String] = []
        if let order = playlist.order.flatMap(PlaylistOptions.Order.init(rawValue:)) { how.append(playlistOrderName(order).lowercased()) }
        switch playlist.mode {
        case "timer": if let interval = playlist.interval { how.append("смена каждые \(duration(Double(interval)))") }
        case "daily": if !playlist.times.isEmpty { how.append("смена ежедневно в \(playlist.times.joined(separator: ", "))") }
        case "manual": how.append("смена только вручную")
        default: break
        }
        if let transition = playlist.transition.flatMap(PlaylistOptions.Transition.init(rawValue:)) { how.append(playlistTransitionName(transition).lowercased()) }
        if !how.isEmpty { lines.append(how.joined(separator: ", ")) }
        if !playlist.failures.isEmpty {
            lines.append("Не удалось показать в последнем круге:")
            lines += playlist.failures.prefix(20).map { failure in
                "• «\(title(failure.key) ?? failure.key)»: \(agentRefusal(code: failure.code, words: failure.error))"
            }
            if playlist.failures.count > 20 { lines.append(andMore(playlist.failures.count - 20)) }
        }
        return lines.joined(separator: "\n")
    }

    // MARK: Scene line of a display

    /// What the agent reports about a scene: the engine, how it runs, and how much is missing.
    public static func sceneLine(_ scene: SceneInfo) -> String {
        var engine = "сцена: движок \(scene.engine)"
        if !scene.engineVersion.isEmpty { engine += " \(scene.engineVersion)" }
        var parts = [engine]
        if scene.host == "ended" || (scene.host == nil && scene.hostPid == 0) {
            parts.append("процесс движка остановлен, пока обои не видны")
        } else {
            if scene.fps > 0 { parts.append(String(format: "%.0f кадр/с", scene.fps)) }
            if scene.footprintBytes > 0 { parts.append("память \(bytes(scene.footprintBytes))") }
        }
        if scene.isBlank { parts.append("рисует пустой кадр") }
        if scene.issues.isEmpty && scene.unresolved.isEmpty {
            // "No remarks" would be a strange thing to say about a scene that shows nothing.
            if !scene.isBlank { parts.append("замечаний нет") }
        } else {
            if !scene.issues.isEmpty { parts.append("замечаний: \(scene.issues.count)") }
            if !scene.unresolved.isEmpty { parts.append("не найдено файлов: \(scene.unresolved.count)") }
        }
        return parts.joined(separator: " · ")
    }
    /// The same with every issue written out (the agent's and the engine's own words).
    public static func sceneTip(_ scene: SceneInfo) -> String {
        var lines = [sceneLine(scene)]
        if scene.hostPid > 0 { lines.append("процесс движка: \(scene.hostPid), кадров показано: \(scene.frames)") }
        if scene.isBlank {
            lines.append(sceneBlank + (scene.pictureColour.map { " (весь кадр одного цвета: \($0) из 255)" } ?? "") + ". Выберите обои и посмотрите «Движок сцены» в настройках.")
        }
        if !scene.tried.isEmpty {
            lines.append(enginesTriedHeading(scene.tried) == "Другие движки:" ? "Другие движки:" : "До этого движка пробовались:")
            lines += scene.tried.map { "• " + engineAttempt($0) }
        }
        if !scene.issues.isEmpty { lines.append("Замечания движка:") }
        lines += scene.issues.prefix(20).map { "• " + $0 }
        if scene.issues.count > 20 { lines.append(andMore(scene.issues.count - 20)) }
        if !scene.unresolved.isEmpty { lines.append("Не найдены файлы:") }
        lines += scene.unresolved.prefix(20).map { "• " + $0 }
        if scene.unresolved.count > 20 { lines.append(andMore(scene.unresolved.count - 20)) }
        return lines.joined(separator: "\n")
    }

    // MARK: Refusals of the agent

    /// What a stable failure code of the agent means, in the owner's language; nil for a code this
    /// version does not know (the agent's own text is shown alone then).
    public static func agentCodeMeaning(_ code: String) -> String? {
        switch code {
        case "bad-request": return "Запрос приложения не принят."
        case "not-found": return "Файлы этих обоев не найдены."
        case "invalid-item": return "Папка обоев повреждена: её project.json не читается или ничего не называет."
        case "unsupported-kind": return "Обои этого типа не показываются."
        case "unsupported-media": return "Этот видеофайл не удаётся воспроизвести."
        case "assets-missing": return "В библиотеке нет базовых файлов Wallpaper Engine, а сцены без них не воспроизводятся: «Файл → Получение обоев…», шаг 2."
        case "scene-host-missing": return "Не найдена программа, которая рисует сцены (движок сцен)."
        case "scene-load-failed": return "Сцена не загрузилась."
        case "renderer-failed": return "Обои не запустились или перестали работать."
        case "invalid-property": return "Обои не принимают такое значение свойства."
        case "no-wallpaper": return "На дисплее нет обоев, к которым это относится."
        case "no-display": return "Такого дисплея сейчас нет."
        case "cancelled": return "Запрос отменён: его вытеснил более новый."
        case "busy": return "Обои завершают работу, запросы не принимаются."
        case "internal": return "Внутренняя ошибка."
        case "audio-unavailable": return "Нет доступа к системному звуку: программа для звука не найдена, не запустилась или закончилась без ответа."
        // Increment 7 (capability `screensaver`).
        case "screensaver-blocked": return "Заставку сейчас не показать: экран заблокирован, дисплей спит, идёт заставка macOS или показывать нечего."
        default: return nil
        }
    }
    /// A refusal of the agent: the meaning of its code with the agent's text as the detail, or, for
    /// a code this version does not know and for an agent that sends none, the agent's text alone.
    /// `reason` is what the application itself knows about the cause; it follows as a sentence of
    /// its own (the agent's words often end without a full stop).
    public static func agentRefusal(code: String?, words: String?, appending reason: String? = nil) -> String {
        let own = words.map { DisplayText.clean($0, limit: 400) } ?? ""
        var text: String
        if let code, let meaning = agentCodeMeaning(code) {
            text = own.isEmpty ? meaning : "\(meaning) Подробности: \(own)"
        } else {
            text = agentSaid(own.isEmpty ? agentGaveNoReason : own)
        }
        guard let reason, !reason.isEmpty else { return text }
        if let last = text.last, !".!?…)".contains(last) || last == ")" { text += "." }
        return text + " " + reason
    }

    // MARK: Agent and launchd

    public static let agentStarted = "Обои запущены."
    public static let agentAlreadyRunning = "Обои уже работают."
    public static func agentReloaded(_ previous: String) -> String {
        "Задание launchd указывало на другую программу (\(previous)); загружено заново с программой обоев из этого приложения."
    }
    public static let agentStopped = "Обои остановлены, задание launchd выгружено."
    public static let agentWasNotRunning = "Обои и так не были запущены."
    public static let agentStillAnswers = "Задание launchd выгружено, но программа обоев всё ещё отвечает."
    public static func agentRunsOutsideLaunchd(_ pid: Int32?) -> String {
        "Программа обоев уже работает (процесс \(pid.map(String.init) ?? "?")), но запущена вручную, не через launchd. Она оставлена как есть."
    }
    public static func agentOutsideLaunchdCannotStop(_ pid: Int32?) -> String {
        "Программа обоев (процесс \(pid.map(String.init) ?? "?")) запущена вручную, не через launchd: остановите её там, где запускали (driftglassctl quit)."
    }
    public static func agentDidNotAnswer(_ logPath: String, _ lastLine: String?) -> String {
        var text = "Задание launchd загружено, но программа обоев не отвечает. Журнал: \(logPath)."
        if let lastLine, !lastLine.isEmpty { text += " Последняя строка: \(lastLine)" }
        return text
    }
    public static func agentExecutableMissing(_ path: String) -> String {
        "Не найдена программа обоев: \(path). Соберите приложение целиком (tools/build-app.sh)."
    }
    public static func launchctlFailed(_ command: String, _ status: Int32, _ output: String) -> String {
        "launchctl \(command) завершился с кодом \(status): \(output)"
    }
    public static func jobStillLoaded(_ label: String) -> String {
        "Задание launchd \(label) не выгрузилось за 10 секунд."
    }
    public static let agentRestartRule = "launchd перезапустит их при сбое"
    public static func agentRestoreSkipped(_ reason: String) -> String {
        "Программа обоев дважды подряд аварийно завершилась сразу после запуска и не стала восстанавливать сохранённые обои. Выберите обои заново. Подробности: \(reason)"
    }
    public static func agentReloadedForRestartRule(_ on: Bool) -> String {
        on ? "Программу обоев безопасно перезапускать: задание launchd загружено заново с правилом перезапуска при сбое."
            : "Эта версия не сообщает, что её безопасно перезапускать: задание launchd загружено заново без правила перезапуска."
    }
    public static let loginItemOn = "Обои будут запускаться при входе в систему."
    public static func loginItemOff(_ folder: String) -> String {
        "Запуск при входе выключен; файл задания из \(folder) удалён."
    }

    // MARK: Errors of the control socket

    public static let agentNotRunningError = "Обои не запущены. Нажмите «Запустить»."
    public static func agentTimedOut(_ seconds: Double) -> String {
        String(format: "Обои не ответили за %.0f с.", seconds)
    }
    public static let agentClosedWithoutReply = "Соединение закрыто без ответа."
    public static let agentReplyTooLarge = "Ответ слишком велик."
    public static func agentMalformedReply(_ reason: String) -> String { "Ответ не разобран: \(reason)." }
    public static let replyNotJSON = "это не объект JSON"
    public static let replyWithoutOK = "в ответе нет поля ok"
    public static func requestNotEncodable(_ name: String) -> String { "Запрос «\(name)» нельзя записать как JSON." }
    public static func socketPathTooLong(_ path: String) -> String { "Слишком длинный путь сокета: \(path)." }
    public static func socketSystemError(_ operation: String, _ reason: String) -> String {
        "Ошибка сокета (\(operation)): \(reason)."
    }

    // MARK: Files

    public static func cannotCreateFolder(_ path: String, _ reason: String) -> String {
        "Не удалось создать папку \(path): \(reason)."
    }
    public static func cannotWriteFile(_ path: String, _ reason: String) -> String {
        "Не удалось записать \(path): \(reason)."
    }

    // MARK: Launch diagnostics window

    public static let diagnosticsTitle = "Диагностика запуска"
    public static let diagnosticsCopy = "Скопировать всё"
    public static let diagnosticsEmpty = "Журнал запуска пуст."
    public static func diagnosticsPath(_ path: String) -> String { "Журнал: \(path)" }

    // MARK: Launch log

    /// Starts the record of every start; the self-test and the diagnostics look for it.
    public static let logLaunchMarker = "=== запуск ==="
    public static func logLaunchHeader(version: String, system: String) -> String {
        "\(logLaunchMarker) Driftglass \(version), macOS \(system)"
    }
    public static func factFromSteam(_ yes: Bool) -> String {
        "запущено из Steam (по окружению, родителю или библиотекам): \(yes ? "ДА" : "нет")"
    }
    public static func factExecutable(_ path: String) -> String { "исполняемый файл: \(path)" }
    public static func factArguments(_ arguments: [String]) -> String {
        arguments.isEmpty ? "аргументы: (нет)" : "аргументы (\(arguments.count)): " + arguments.joined(separator: " | ")
    }
    public static func factWorkingDirectory(_ path: String) -> String { "рабочая папка: \(path)" }
    public static let factParentUnknown = "родительский процесс: неизвестен"
    public static func factAncestor(level: Int, pid: Int32, path: String) -> String {
        let who = level == 0 ? "родительский процесс" : "предок \(level)"
        return "\(who): pid \(pid) \(path.isEmpty ? "(путь недоступен)" : path)"
    }
    public static func factParentArguments(_ arguments: [String]) -> String {
        "аргументы родителя: " + arguments.joined(separator: " | ")
    }
    public static func factEnvironmentHeader(_ count: Int) -> String {
        count == 0 ? "переменные окружения Steam, загрузчика и LaunchServices: (нет)"
            : "переменные окружения Steam, загрузчика и LaunchServices (\(count)):"
    }
    public static func factLibrariesHeader(_ count: Int) -> String {
        count == 0 ? "внедрённые библиотеки Steam или оверлея: нет" : "внедрённые библиотеки Steam или оверлея (\(count)):"
    }
    public static func maskedValue(_ length: Int) -> String { "<задано, \(length) символов, скрыто>" }
    public static let hiddenValue = "<скрыто>"
    public static let logReopen = "событие reopen: приложение попросили открыться, когда оно уже работало"
    public static func logOpenURLs(_ urls: [String]) -> String { "событие open: " + urls.joined(separator: " | ") }
    public static func logSecondStart(_ pid: Int?) -> String {
        "второй запуск (pid \(pid.map(String.init) ?? "?")) передал управление этому окну"
    }
    public static func logHandOver(_ holder: Int32?) -> String {
        "приложение уже работает (pid \(holder.map(String.init) ?? "?")): показываю его окно и завершаюсь"
    }
    public static func logSignal(_ name: String, sender: Int32, path: String?) -> String {
        let from = sender > 0 ? "pid \(sender) \(path ?? "(путь недоступен)")" : "отправитель неизвестен"
        return "получен сигнал \(name) от \(from): завершаюсь штатно"
    }
    public static let logQuitInternal = "изнутри приложения: меню, закрытие окна или сигнал"
    public static func logQuitAppleEvent(sender: Int32, path: String?) -> String {
        let from = sender > 0 ? "pid \(sender) \(path ?? "(путь недоступен)")" : "отправитель неизвестен"
        return "событие Apple «quit» от \(from)"
    }
    public static func logTerminateRequested(_ source: String) -> String { "запрошено завершение: \(source)" }
    public static let logQuitHeldForRemoval = "завершение отложено: идёт удаление Driftglass"
    public static let logQuitHeld = "завершение отложено: в библиотеку копируются или из неё удаляются файлы"
    public static let logQuitResumed = "работа с файлами библиотеки закончена: отложенное завершение продолжается"
    /// Shown when a quit (or closing the window) is held back until the library is done with files.
    public static let quitWaitsForUninstall = "\(appName) закроется сам, как только закончит удаление: прерванное на середине, оно оставило бы обои без задания и половину файлов."
    public static let quitWaitsForFileWork = "\(appName) закроется сам, как только закончит копировать или удалять файлы библиотеки: прерванная копия осталась бы на диске. Чтобы закрыть сразу, повторите команду; незаконченное будет убрано при следующем запуске."
    public static let logWindowClosed = "окно закрыто: приложение завершается, агент и обои остаются"
    public static let logExit = "выход"
}

// MARK: - Increment 6: the panel of the Windows version, presets, the Workshop details, sound

extension Text {
    // The panel.
    public static let schemeColourLabel = "Цветовая схема"
    public static let readsAudioLine = "Реагирует на звук"
    public static let readsAudioTip = "Эти обои читают звук, который играет на компьютере (спектр), и меняются под музыку. Звук слушается, только пока включено правило «Реакция на звук» в «Правилах» и есть разрешение macOS."
    public static let soundAndPlaybackHeading = "Звук и воспроизведение"

    // «Ваши пресеты».
    public static let presetsHeading = "Ваши пресеты"
    public static let buttonPresetLoad = "Загрузить"
    public static let buttonPresetSave = "Сохранить…"
    public static let buttonApplyToAll = "Применить ко всем обоям"
    public static let buttonShareJSON = "Поделиться JSON’ом"
    public static let buttonResetAll = "Сбросить"
    public static let presetLoadFromFile = "Из файла…"
    public static let presetLoadFromClipboard = "Из буфера обмена"
    public static let presetDeleteMenu = "Удалить пресет"
    public static let presetsNone = "Сохранённых пресетов нет."
    public static let presetSaveTip = "Сохранить значения свойств этих обоев и их параметры воспроизведения под именем."
    public static let presetLoadTip = "Загрузить сохранённый пресет этих обоев, файл пресета или пресет из буфера обмена. Значения, которых эти обои не объявляют, пропускаются и называются."
    public static let applyToAllTip = "Скопировать скорость, настройки цвета, фильтр, параллакс, выравнивание и отражение этих обоев всем обоям библиотеки. Свойства обоев не копируются."
    public static let shareJSONTip = "Положить пресет этих обоев (свойства и параметры) в буфер обмена как текст JSON; «Загрузить» читает его обратно."
    public static let resetAllTip = "Вернуть свойства и параметры воспроизведения этих обоев к значениям по умолчанию."
    public static let presetNameQuestion = "Имя пресета"
    public static let presetNameInfo = "Сохраняются значения свойств этих обоев и их параметры воспроизведения. Пресет с тем же именем будет заменён."
    public static let presetFilePanelMessage = "Выберите файл пресета \(appName) (текст JSON)."
    public static func presetSaved(_ name: String, replaced: Bool) -> String {
        replaced ? "Пресет «\(name)» заменён." : "Пресет «\(name)» сохранён."
    }
    public static func presetNotSaved(_ detail: String) -> String { "Пресет не сохранён: \(detail)" }
    public static func presetDeleted(_ name: String) -> String { "Пресет «\(name)» удалён." }
    public static func presetGone(_ name: String) -> String { "Пресета «\(name)» больше нет." }
    public static func presetLabel(_ name: String) -> String { "Пресет «\(name)»" }
    public static func presetDocumentLabel(_ source: PresetSource, name: String?) -> String {
        let whence: String
        switch source {
        case .file(let file): whence = "из файла «\(file)»"
        case .clipboard: whence = "из буфера обмена"
        }
        return name.map { "Пресет «\(DisplayText.clean($0, limit: 80))» \(whence)" } ?? "Пресет \(whence)"
    }
    public static func presetDocumentNotLoaded(_ source: PresetSource, _ reason: String) -> String {
        switch source {
        case .file(let file): return "Файл «\(file)» не загружен: \(reason)"
        case .clipboard: return "Пресет из буфера обмена не загружен: \(reason)"
        }
    }
    public static func presetLoaded(_ label: String, displays: Int) -> String {
        displays > 0 ? "\(label) загружен; обои показаны заново (дисплеев: \(displays))." : "\(label) загружен и сохранён для этих обоев."
    }
    public static func presetMadeForAnother(_ title: String) -> String { "Он сделан для других обоев («\(DisplayText.clean(title, limit: 80))»)." }
    public static func presetValuesNotDeclared(_ names: [String]) -> String {
        "Пропущены значения, которых эти обои не объявляют или не принимают: " + names.prefix(12).map { "«\(DisplayText.clean($0, limit: 60))»" }.joined(separator: ", ")
            + (names.count > 12 ? " и ещё \(names.count - 12)." : ".")
    }
    public static func presetOptionsUnknown(_ names: [String]) -> String {
        "Пропущены параметры, которых эта версия не знает: " + names.prefix(12).joined(separator: ", ") + "."
    }
    public static let resetAllNothing = "Свойства и параметры воспроизведения и так имеют значения по умолчанию."
    public static func resetAllDone(displays: Int) -> String {
        displays > 0 ? "Свойства и параметры воспроизведения возвращены к значениям по умолчанию; обои показаны заново (дисплеев: \(displays))."
            : "Свойства и параметры воспроизведения возвращены к значениям по умолчанию."
    }
    public static func presetShared(properties: Int, options: Int) -> String {
        "Пресет скопирован в буфер обмена как JSON (свойств: \(properties), параметров: \(options)). «Загрузить» → «Из буфера обмена» читает его обратно."
    }
    public static func presetDocumentRefused(_ error: PresetDocument.ReadError) -> String {
        switch error {
        case .tooLarge(let bytes): return "текст слишком большой (\(Text.bytes(Int64(bytes))), можно не больше \(Text.bytes(Int64(PresetDocument.maximumBytes))))."
        case .tooDeep: return "в тексте слишком глубокая вложенность (больше \(PresetDocument.maximumDepth) уровней)."
        case .notJSON: return "это не текст JSON."
        case .notAnObject: return "в JSON нет объекта пресета."
        case .otherFormat: return "это не пресет \(appName) (нет \"format\": \"\(PresetDocument.format)\")."
        case .unknownVersion(let version): return "версия пресета \(DisplayText.clean(version, limit: 20)) этой версии \(appName) не известна (известна \(PresetDocument.version))."
        case .wrongType(let field): return "поле «\(field)» неверного типа."
        case .tooManyProperties(let count): return "слишком много значений (\(count), можно не больше \(PresetDocument.maximumProperties))."
        case .textTooLong(let field): return "текст в поле «\(field)» слишком длинный."
        case .notFinite(let field): return "в поле «\(field)» не число."
        case .optionRefused(let name): return "значение параметра «\(OptionName(rawValue: name).map(optionLabel) ?? name)» не подходит."
        }
    }

    // «Применить ко всем обоям».
    public static func applyToAllQuestion(title: String, options: OptionValues, count: Int) -> String {
        let shown = OptionName.shared.map { name -> String in
            let value = options[name].map { optionValue(name, $0) } ?? "по умолчанию (\(optionValue(name, OptionValues.defaults()[name] ?? .bool(false))))"
            return "\(optionLabel(name)): \(value)"
        }
        return "Всем обоям библиотеки (\(count)) будут записаны эти параметры обоев «\(title)»:\n" + shown.joined(separator: "\n")
            + "\n\nСвойства обоев, громкость, звук, цвет полей, ограничение кадров, движок и доступ в сеть не копируются. Отменить это нельзя: прежние значения других обоев будут заменены."
    }
    public static let applyToAllConfirm = "Применить ко всем"
    public static func appliedToAll(changed: Int, total: Int, displays: Int) -> String {
        var text = "Параметры записаны всем обоям библиотеки (изменено: \(changed) из \(total))."
        if displays > 0 { text += " Применено на ходу (дисплеев: \(displays))." }
        return text
    }

    // The Workshop details.
    public static func contentRatingName(_ rating: String) -> String {
        switch rating.lowercased() {
        case "everyone": return "0+ (для всех возрастов)"
        case "questionable": return "Сомнительное содержание"
        case "mature": return "18+ (для взрослых)"
        default: return rating
        }
    }
    public static func workshopKindSize(_ kind: ItemKind, size: Int64?) -> String {
        let name = kindName(kind.rawValue)
        let capital = name.prefix(1).uppercased() + name.dropFirst()
        return size.map { "\(capital) · \(bytes($0))" } ?? capital
    }
    public static func authorLine(_ author: String?) -> String {
        author.map { "Автор: профиль Steam \($0)" } ?? "Автор неизвестен (Мастерская ещё не ответила о нём)"
    }
    public static let authorTip = "Мастерская называет автора только номером его профиля Steam; имя видно на его странице («Другие работы автора»)."
    public static func workshopUpdated(_ seconds: Int64) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return "Обновлено в Мастерской: " + formatter.string(from: Date(timeIntervalSince1970: TimeInterval(seconds)))
    }
    public static let favouriteMark = "★ в избранном"
    public static let buttonOpenInWorkshop = "Открыть в Мастерской"
    public static let buttonCopyLink = "Скопировать ссылку"
    public static let buttonUnsubscribe = "Отписаться в Steam…"
    public static let unsubscribeTip = "Steam покажет страницу этих обоев, и отписаться можно там. \(appName) сам ни от чего не отписывается и в Steam не входит."
    public static let buttonAuthorWorks = "Другие работы автора"
    public static let workshopPresetsHeading = "Пресеты Мастерской"
    public static let buttonWorkshopPresets = "Найти пресеты в Мастерской"
    // 1.1.1 touch-up: the details of «Установлено» in the look of Wallpaper Engine.
    public static let subscribedButton = "Вы подписаны"
    public static let detailsMoreTip = "Ещё: ссылка, автор, Finder, коллекции, плейлист, удаление"
    public static let authorWorksTip = "Другие работы автора в Мастерской"
    public static let authorUnknownShort = "Автор неизвестен"
    public static func authorSteamProfile(_ id: String) -> String { "Профиль Steam \(id)" }
    public static func starsTip(_ stars: Int?, count: Int64?) -> String {
        guard let stars else { return "Оценок в Мастерской пока мало (или они ещё не прочитаны)" }
        return "Оценка в Мастерской: \(stars) из 5" + (count.map { " (\($0) оценок)" } ?? "")
    }
    public static let heartOnTip = "В избранном. Нажмите, чтобы убрать"
    public static let heartOffTip = "Добавить в избранное"
    public static let presetsBlockHeading = "Пресеты"
    public static let workshopPresetsBrowse = "Обзор"
    public static let presetsMoreTip = "Применить ко всем обоям, поделиться JSON’ом, сбросить"
    public static let presetsHelpTip = "Что такое пресеты"
    public static let presetsHelp = "Пресет — сохранённый набор настроек этих обоев (свойства, громкость, скорость и другое).\n\n"
        + "«Обзор» ищет пресеты других людей к этим обоям в Мастерской Steam (вкладка «Мастерская»).\n"
        + "«Загрузить» и «Сохранить» — ваши пресеты на этом Mac: из списка, из файла или из буфера обмена.\n"
        + "«▾» — применить настройки ко всем обоям, поделиться ими JSON’ом или сбросить их.\n\n"
        + "Публиковать пресеты в Мастерскую отсюда нельзя: для этого нужен вход в Steam."
    public static let workshopPresetsTip = "Поиск пресетов этих обоев в Мастерской (вкладка «Мастерская»). Публиковать пресеты нельзя: для этого нужен вход в Steam."
    public static let notAWorkshopFile = "Это не обои из Мастерской."
    public static func workshopLinkCopied(_ link: String) -> String { "Ссылка скопирована: \(link)" }
    public static let steamPageOpened = "Steam показывает страницу обоев; отписаться можно там. \(appName) ни от чего не отписывался."
    public static let steamPageNotOpened = "Не удалось попросить Steam показать страницу обоев."
    public static let authorUnknown = "Автор этих обоев неизвестен: нажмите «Обновить сведения и картинки» в окне «Файл → Получение обоев…»."
    public static let presetSearchImpossible = "У этих обоев нет названия, по которому можно искать пресеты."
    public static let workshopTabUnavailable = "Вкладка «Мастерская» недоступна."

    // Sound.
    public static let audioRuleLabel = "Реакция на звук"
    public static let audioRuleNote = "Обои, которые читают звук (спектр музыки), меняются под то, что играет на компьютере. Звук слушает отдельная программа \(appName) с разрешения macOS «Запись экрана и системного звука» → «Только запись системного звука». Обоям передаются лишь последние доли секунды звука; ничего не сохраняется и никуда не отправляется. Микрофон не используется."
    public static let audioNeedsAgent = "Реакция на звук настраивается, когда обои запущены."
    public static let audioNotInAgent = "Эта версия не слушает звук."
    public static let buttonAskPermission = "Запросить разрешение"
    public static let askPermissionTip = "macOS спросит, можно ли \(appName) слушать системный звук. Окно с вопросом появится только после этого нажатия."
    public static let askPermissionDeniedTip = "Разрешение уже отклонено, и macOS больше не спрашивает: включите \(appName) кнопкой «Открыть Системные настройки»."
    public static let askPermissionWaitingTip = "Запрос отправлен; ждём, что ответят в окне macOS."
    public static let buttonOpenPrivacy = "Открыть Системные настройки"
    public static let openPrivacyTip = "Системные настройки → Конфиденциальность и безопасность → Запись экрана и системного звука. Там можно включить \(appName)."
    public static func audioState(_ status: AudioStatus?, rule: String?) -> String {
        if rule == "off" { return "выключено" }
        guard let status else { return "о звуке ничего не сообщается" }
        if status.permission == "denied" { return "нет разрешения" }
        if status.capturing { return status.isTestSource ? "слушаю (тестовый сигнал)" : "слушаю" }
        if status.demand.isEmpty { return "никакие обои сейчас не слушают" }
        if status.permission == "not-determined" { return "ждёт разрешения" }
        if status.source == "none" { return "нет источника звука" }
        switch status.helper {
        case "starting": return "запускается"
        case "failed": return "не удалось" + (status.lastError.map { ": \($0)" } ?? "")
        default: return status.permission == "unknown" ? "ждёт разрешения" : "не слушаю"
        }
    }
    public static func audioDetail(_ status: AudioStatus) -> String {
        var parts: [String] = []
        let source: String
        switch status.source {
        case "system": source = "системный звук"
        case "test-tone": source = "тестовый тон"
        case "test-sweep": source = "тестовая развёртка"
        case "test-file": source = "тестовый файл"
        default: source = "нет"
        }
        parts.append("источник: \(source)")
        let permission: String
        switch status.permission {
        case "granted": permission = "есть"
        case "denied": permission = "нет"
        case "not-determined": permission = "ещё не спрашивали"
        default: permission = "неизвестно"
        }
        parts.append("разрешение: \(permission)")
        if let rate = status.sampleRate { parts.append("\(Int(rate.rounded())) Гц" + (status.channels.map { ", каналов: \($0)" } ?? "")) }
        if !status.demand.isEmpty { parts.append("слушают дисплеев: \(status.demand.count)") }
        if status.rebuilds > 0 { parts.append("перезапусков записи: \(status.rebuilds)") }
        if let error = status.lastError { parts.append("последняя ошибка: \(error)") }
        return parts.joined(separator: " · ")
    }
    public static func audioPermissionOutcome(_ permission: String?) -> String {
        switch permission {
        case "granted": return "Разрешение на системный звук есть."
        case "denied": return "macOS не дала разрешения на системный звук. Его можно включить кнопкой «Открыть Системные настройки» в «Правилах»."
        case "not-determined": return "macOS пока не спросила о системном звуке."
        default: return "Запрос отправлен; macOS не сообщает, чем он закончился."
        }
    }
    public static let audioSettingsOpened = "Открыты Системные настройки: «Запись экрана и системного звука»."
    public static let audioSettingsNotOpened = "Не удалось открыть Системные настройки."
    public static func audioLevelTip(_ level: Double) -> String { "Уровень звука, который слышат обои: \(Int((min(level, 1) * 100).rounded())) %" }

    // The grid.
    public static let sortSize = "По размеру"
    public static let sortUpdated = "По дате обновления"
    public static let ratingAll = "Возраст: все"
}

extension Text {
    public static let workshopAddressRefused = "Этот адрес вкладка «Мастерская» не показывает."
    public static let clipboardHasNoText = "в буфере обмена нет текста."
    public static let presetFileUnreadable = "файл не открывается."
    public static let presetFileNotText = "это не текст в UTF-8."
    public static func presetDeleteQuestion(_ name: String) -> String { "Удалить пресет «\(name)»?" }
    public static let presetDeleteText = "Сохранённые в нём значения пропадут; сами обои и их текущие настройки не изменятся."
    public static let presetDeleteButton = "Удалить"
}

extension Text {
    public static let favouriteCheckbox = "В избранном"
    public static func presetsSaved(_ names: [String]) -> String {
        "Сохранено пресетов: \(names.count) (" + names.prefix(6).map { "«\($0)»" }.joined(separator: ", ") + (names.count > 6 ? ", …" : "") + ")."
    }
}

extension Text {
    /// The line of the rules sheet: «Сейчас: слушаю».
    public static func audioStateLine(_ state: String) -> String { "Сейчас: \(state)" }
}

extension Text {
    // Review of increment 6.
    /// The agent refused Wallpaper Engine's options by name and took the wallpaper without them.
    public static let engineOptionsNotInAgent = "Эта версия не знает параметров Wallpaper Engine (настройки цвета, фильтр, параллакс): обои показаны без них."
    /// A rate the running agent does not take (an agent of before increment 6 takes 25 to 400 %).
    public static func rateOutsideAgent(_ range: ClosedRange<Double>) -> String {
        "«\(optionLabel(.rate))»: эта версия принимает \(optionValue(.rate, .number(range.lowerBound))) – \(optionValue(.rate, .number(range.upperBound))). Ничего не изменено."
    }
    /// The «Сбросить» of «Свойства»: properties and the options of that heading.
    public static func propertiesAndOptionsReset(displays: Int, live: Int = 0) -> String {
        var text = "Свойства и параметры раздела «Свойства» возвращены к значениям по умолчанию"
        if live > 0 { text += "; на ходу, без перезапуска (дисплеев: \(live))" }
        if displays > 0 { text += "; обои показаны заново (дисплеев: \(displays))" }
        return text + "."
    }
    /// The «Сбросить» of «Звук и воспроизведение».
    public static func playbackOptionsReset(displays: Int, live: Int = 0) -> String {
        var text = "Громкость и ограничение кадров возвращены к значениям по умолчанию"
        if live > 0 { text += "; на ходу, без перезапуска (дисплеев: \(live))" }
        if displays > 0 { text += "; обои показаны заново (дисплеев: \(displays))" }
        return text + "."
    }
    public static let playbackOptionsResetNothing = "Громкость и ограничение кадров и так имеют значения по умолчанию."
    public static let propertiesAndOptionsResetNothing = "Свойства и параметры раздела «Свойства» и так имеют значения по умолчанию."
    /// The question before «Сбросить» of «Ваши пресеты».
    public static func resetAllQuestion(title: String) -> String { "Сбросить все настройки обоев «\(DisplayText.clean(title, limit: 80))»?" }
    public static func resetAllText(properties: Int, options: [OptionName]) -> String {
        var lost: [String] = []
        if properties > 0 { lost.append("сохранённые значения свойств (\(properties))") }
        if !options.isEmpty { lost.append("параметры: " + options.map(optionLabel).joined(separator: ", ")) }
        let what = lost.isEmpty ? "Сохранённых значений нет; обои будут показаны с объявленными значениями." : "Пропадут " + lost.joined(separator: "; ") + "."
        return what + " Звук, доступ в сеть, движок и пресеты останутся. Отменить это нельзя."
    }
    public static let resetAllConfirm = "Сбросить"
    /// A preset for a wallpaper whose project.json cannot be read here: its property values are
    /// not loaded (nothing says which of them the wallpaper declares).
    public static func presetPropertiesUnchecked(_ names: [String]) -> String {
        "Значения свойств не загружены: описание этих обоев (project.json) не читается, и нельзя проверить, какие свойства они объявляют ("
            + names.prefix(12).map { "«\(DisplayText.clean($0, limit: 60))»" }.joined(separator: ", ") + (names.count > 12 ? " и ещё \(names.count - 12))." : ").")
    }
    /// «Применить ко всем обоям»: displays whose agent refused the live change.
    public static func appliedToAllRefused(_ refusals: [String]) -> String {
        "На ходу не применено (дисплеев: \(refusals.count)): " + refusals.prefix(4).joined(separator: "; ") + (refusals.count > 4 ? "; …" : "")
            + ". Записанное начнёт действовать, когда обои будут показаны заново."
    }
    /// One refusal of «Применить ко всем обоям»: the display and the agent's words.
    public static func appliedToAllRefusal(display: String, words: String) -> String { "\(display): \(words)" }
}

// MARK: - Increment 7: «Мониторы» and «Заставка»

extension Text {
    // The buttons of the top row (the window's toolbar) and the menu «Обои».
    public static let buttonMonitors = "Мониторы"
    public static let buttonScreensaver = "Заставка"
    public static let menuMonitors = "Мониторы…"
    public static let menuScreensaver = "Заставка…"
    public static let monitorsButtonTip = "Что показывает каждый монитор и как мониторы делят обои."
    public static let screensaverButtonTip = "Заставка \(appName): обои поверх всех окон, когда Mac не используют."

    // «Мониторы».
    public static let monitorsTitle = "Мониторы"
    public static let monitorsIntro = "Нажмите на монитор, чтобы выбрать его, и задайте ему обои или плейлист. Мониторы нарисованы так, как они расположены, в масштабе."
    public static let monitorsNeedAgent = "Мониторы и их обои видны, когда обои запущены."
    public static let monitorsPositionsUnknown = "Эта версия не сообщает, как расположены мониторы: они показаны в ряд, каждый в своём размере."
    /// Below the drawing of two or more displays: «1 — Встроенный дисплей · 2 — DELL U2720Q».
    public static func monitorsLegend(_ names: [String]) -> String {
        names.enumerated().map { "\($0.offset + 1) — \($0.element)" }.joined(separator: " · ")
    }
    /// A display's name as the drawing and the legend show it.
    public static func monitorShortName(_ display: DisplayInfo) -> String {
        let name = DisplayText.clean(display.name, limit: 60)
        return name.isEmpty ? displayNumber(display.id) : name
    }
    public static let monitorsSingleDisplay = "Подключён один монитор. Расположение имеет значение, когда мониторов два или больше; с одним монитором все три варианта показывают одно и то же."
    public static let layoutNotInAgent = "Эта версия не умеет показывать одни обои на всех мониторах или растягивать их на все мониторы: каждый монитор показывает свои обои."
    public static let layoutHeading = "Расположение"
    public static func layoutTitle(_ layout: DisplayLayout) -> String {
        switch layout {
        case .separate: return "Отдельно для каждого монитора"
        case .clone: return "Одинаково на всех"
        case .span: return "Растянуть на все мониторы"
        }
    }
    public static func layoutNote(_ layout: DisplayLayout) -> String {
        switch layout {
        case .separate: return "Каждый монитор показывает свои обои или свой плейлист."
        case .clone: return "Одни обои или один плейлист на всех мониторах; каждый монитор рисует свою копию. Монитор, подключённый позже, получает их тоже."
        case .span: return "Одни обои растянуты на все мониторы, и каждый показывает свою часть. Веб-страницы не растягиваются: каждый монитор показывает страницу целиком, в своём размере. Плейлист меняет эти одни обои."
        }
    }
    public static func layoutChanged(_ layout: DisplayLayout) -> String { "Расположение: «\(layoutTitle(layout))»." }
    /// What the chosen display is: its name, its sizes, main and built-in.
    public static func monitorChosen(_ name: String) -> String { "Выбран: \(name)" }
    public static let monitorNoneChosen = "Нажмите на монитор, чтобы выбрать его."
    public static let monitorMain = "основной"
    public static let monitorBuiltin = "встроенный"
    public static func monitorPixels(_ width: Int, _ height: Int) -> String { "\(width)×\(height) пикс." }
    public static func monitorPoints(_ width: Int, _ height: Int) -> String { "\(width)×\(height) точек" }
    public static func monitorShows(_ line: String) -> String { "Сейчас: \(line)" }
    public static let monitorChoiceLabel = "Обои или плейлист:"
    public static let monitorChoiceNothing = "Выберите обои или плейлист"
    public static let monitorChoiceNoLibrary = "В библиотеке нет обоев, которые можно показать"
    public static func monitorChoicePlaylist(_ name: String, count: Int) -> String {
        "Плейлист «\(DisplayText.clean(name, limit: 80))» (обоев: \(count))"
    }
    public static func monitorChoiceWallpaper(_ title: String, kind: ItemKind) -> String {
        "\(DisplayText.clean(title, limit: 80)) — \(kindName(kind.rawValue))"
    }
    public static let monitorChoicePlaylistsHeading = "Плейлисты"
    public static let monitorChoiceWallpapersHeading = "Обои"
    /// Under «Применить» while one wallpaper is shared by every display.
    public static func monitorApplyAllNote(_ layout: DisplayLayout) -> String? {
        switch layout {
        case .separate: return nil
        case .clone: return "Расположение «\(layoutTitle(.clone))»: выбранное покажут все мониторы."
        case .span: return "Расположение «\(layoutTitle(.span))»: выбранное растянется на все мониторы."
        }
    }
    public static let monitorApplyNeedsChoice = "Сначала выберите монитор и обои или плейлист."

    // «Заставка».
    public static let screensaverTitle = "Заставка"
    public static let screensaverIntro = "Заставка \(appName) показывает обои поверх всех окон, когда Mac долго не используют, и исчезает от первого движения мыши или нажатия клавиши. Это не заставка macOS из Системных настроек: она здесь."
    public static let screensaverNeedsAgent = "Настройки заставки доступны, когда обои запущены."
    public static let screensaverNotInAgent = "Эта версия не показывает заставку."
    public static let screensaverEnable = "Включать заставку"
    public static let screensaverAfter = "Через"
    public static let screensaverMinutesUnit = "мин без действий"
    public static let screensaverWhat = "Что показывать:"
    public static let screensaverCurrent = "Текущие обои"
    public static func screensaverElsewhere(_ folder: String) -> String { "«\(DisplayText.clean(folder, limit: 60))» (нет в библиотеке)" }
    public static let screensaverWhatNote = "«Текущие обои»: каждый монитор показывает свои. Выбранные обои показываются на всех мониторах, а обои мониторов на это время замирают и потом продолжаются с того же места. Программы для Windows выбрать нельзя."
    public static let screensaverRespectMedia = "Не включать, пока воспроизводится видео"
    public static let screensaverRespectMediaNote = "Фильм в браузере или в плеере не даёт дисплею уснуть; по этому признаку видно, что идёт видео."
    public static let buttonShowScreensaver = "Показать сейчас"
    public static let screensaverShowNote = "Заставка появится сразу и исчезнет от первого движения мыши или нажатия клавиши."
    public static let screensaverTurnedOff = "Заставка выключена."
    public static func screensaverTurnedOn(minutes: Int) -> String { "Заставка включена: она появится через \(minutes) мин без действий." }
    public static let screensaverMinutesRefused = "Через сколько минут включать заставку: целое число от 1 до 120."
    public static func screensaverMinutesChanged(_ minutes: Int) -> String { "Заставка появится через \(minutes) мин без действий." }
    public static let screensaverRespectsMedia = "Пока воспроизводится видео, заставка не включится."
    public static let screensaverIgnoresMedia = "Заставка включится и во время видео."
    public static let screensaverShowsCurrent = "Заставка покажет текущие обои каждого монитора."
    public static func screensaverShowsItem(_ title: String) -> String { "Заставка покажет «\(DisplayText.clean(title, limit: 80))» на всех мониторах." }
    public static func screensaverItemNotHere(_ title: String) -> String {
        "Файлов «\(DisplayText.clean(title, limit: 80))» нет в библиотеке: заставка показывает только обои, которые здесь есть."
    }
    public static let screensaverStarted = "Заставка показана. Она исчезнет от первого движения мыши или нажатия клавиши."
    public static let screensaverAlreadyShown = "Заставка уже показывается."

    /// The state in words, as the agent reports it.
    public static func screensaverState(_ status: ScreensaverStatus, context: ScreensaverContext = ScreensaverContext()) -> String {
        if status.active { return "Заставка показывается." }
        if status.enabled == false || status.blockedBy == "disabled" { return "Заставка выключена." }
        if let block = status.blockedBy { return "Не включится: \(screensaverBlock(block, status: status, context: context))." }
        if let seconds = status.startsIn { return "Заставка включится через \(countdown(seconds))." }
        // An agent that lists the capability and does not say whether it is on: unknown, not «включена».
        guard status.enabled == true else { return screensaverStateUnknown }
        if status.waitsForInput == true {
            return "Заставка включена и ждёт: она появится после следующего движения мыши или нажатия клавиши и \(status.idleMinutes ?? ScreensaverStatus.defaultMinutes) мин без действий."
        }
        return "Заставка включена."
    }
    public static let screensaverStateUnknown = "Неизвестно, включена ли заставка."
    /// Why it would not start, after «Не включится:». `status` and `context` make the words
    /// exact where one word of the agent stands for two things (`battery`: either power rule;
    /// `no-wallpaper`: nothing shows, or the chosen wallpaper's files are gone).
    public static func screensaverBlock(_ word: String, status: ScreensaverStatus? = nil, context: ScreensaverContext = ScreensaverContext()) -> String {
        switch word {
        case "media":
            let holders = status?.mediaHeldBy ?? []
            return holders.isEmpty ? "идёт видео" : "идёт видео (дисплею не даёт уснуть: \(holders.prefix(3).joined(separator: ", ")))"
        case "locked": return "экран заблокирован"
        case "display-asleep": return "дисплей спит"
        case "system-screen-saver": return "показывается заставка macOS"
        case "battery":
            switch (context.pauseReasons.contains("battery"), context.pauseReasons.contains("low-power")) {
            case (true, false): return "Mac работает от аккумулятора, а правило «\(ruleLabel(.onBattery))» ставит обои на паузу"
            case (false, true): return "включён режим энергосбережения, а правило «\(ruleLabel(.lowPowerMode))» ставит обои на паузу"
            case (true, true): return "Mac работает от аккумулятора в режиме энергосбережения, а правила «\(ruleLabel(.onBattery))» и «\(ruleLabel(.lowPowerMode))» ставят обои на паузу"
            case (false, false): return "правило питания ставит обои на паузу (работа от аккумулятора или режим энергосбережения)"
            }
        case "no-wallpaper":
            if case .item? = status?.source { return "файлов обоев, выбранных для заставки, больше нет" }
            return "на мониторах нет обоев, а показывать выбрано «\(screensaverCurrent)»"
        case "disabled": return "заставка выключена"
        default: return "причина «\(DisplayText.clean(word, limit: 40))»"
        }
    }
    /// The tooltip of «Показать сейчас» while the agent would refuse a start.
    public static func screensaverCannotShow(_ why: String) -> String { "Сейчас заставку не показать: \(why)." }
    public static func screensaverIdle(_ seconds: Double) -> String { "Без действий: \(countdown(seconds))." }
    /// `7 мин 30 с`, `45 с`, `2 ч 5 мин`: whole seconds, rounded up (a start in 0.4 s is «1 с»).
    public static func countdown(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded(.up)))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let rest = total % 60
        if hours > 0 { return minutes > 0 ? "\(hours) ч \(minutes) мин" : "\(hours) ч" }
        if minutes > 0 { return rest > 0 ? "\(minutes) мин \(rest) с" : "\(minutes) мин" }
        return "\(rest) с"
    }
}

// MARK: - Increment 8: «Удалить Driftglass…»

extension Text {
    public static let menuUninstall = "Удалить \(appName)…"
    public static let uninstallTitle = "Удалить \(appName)"
    public static let uninstallIntro = "\(appName) удалит с этого Mac своё приложение, агент и свои файлы. Ниже точно сказано, что будет удалено и что останется. Удаление идёт в два шага: «Удалить…», затем подтверждение."
    public static let uninstallMeasuring = "Считаю, что будет удалено и сколько это занимает…"
    public static let uninstallGoesHeader = "Будет удалено"
    public static let uninstallStaysHeader = "Останется"
    public static let buttonUninstall = "Удалить…"
    public static let uninstallUnavailable = "В этом запуске \(appName) удаление недоступно."
    public static let uninstallWorking = "Удаляю…"
    public static let uninstallBusyFiles = "Сейчас идёт работа с файлами библиотеки (импорт или удаление обоев). Удалить \(appName) можно, когда она закончится."

    // What goes.
    public static func uninstallAgentLine(_ label: String) -> String {
        "Агент и его задание launchd \(label): задание будет выгружено, агент завершится, обои уйдут с рабочего стола."
    }
    public static func uninstallAgentNotLoaded(_ label: String) -> String {
        "Задание launchd \(label) сейчас не загружено: агент не запущен."
    }
    public static func uninstallJobFilesLine(_ folder: String, _ size: String) -> String { "Файлы задания: папка \(folder) — \(size)." }
    public static func uninstallLoginCopyLine(_ path: String, _ size: String) -> String {
        "Копия задания для «Запускать при входе в систему»: \(path) — \(size)."
    }
    public static func uninstallRuntimeLine(_ folder: String, _ size: String) -> String { "Рабочие файлы в папке \(folder) — \(size):" }
    public static let uninstallRuntimeNothing = "их сейчас нет."
    public static func uninstallCategoryName(_ category: UninstallCategory) -> String {
        switch category {
        case .jobFiles: return "файлы задания launchd"
        case .socketsAndLocks: return "сокеты и блокировки"
        case .logs: return "журналы"
        case .state: return "состояние агента (обои дисплеев, правила, заставка)"
        case .caches: return "кэши (видео, сцены, служебные файлы веб-обоев)"
        case .sceneStorage: return "то, что сохраняют скрипты сцен"
        case .audio: return "звуковое кольцо и файлы помощника звука"
        case .sceneHosts: return "программы сцен, положенные для агента (hosts)"
        case .steam: return "резервные копии записи Steam (steam-backup) и SteamCMD с вашим сохранённым входом в него (steamcmd)"
        case .foreign: return "не файлы \(appName)"
        case .library: return "библиотека"
        }
    }
    public static func uninstallCategoryPart(_ category: UninstallCategory, _ size: String, _ names: [String]) -> String {
        let shown = names.prefix(6).joined(separator: ", ") + (names.count > 6 ? " " + andMore(names.count - 6) : "")
        return "• \(uninstallCategoryName(category)) — \(size): \(shown)"
    }
    public static func uninstallWebStoresLine(_ count: Int) -> String {
        "Хранилище веб-обоев (\(count) шт.): оно лежит в папке WebKit вне папки поддержки, и его удалит сам агент (driftglass-agent --remove-web-data)."
    }
    public static func uninstallApplicationLine(_ path: String, _ size: String) -> String {
        "Приложение \(path) — \(size): будет перенесено в Корзину. Корзина не очищается."
    }
    public static func uninstallNoApplicationLine(_ reason: String) -> String { "В Корзину ничего не переносится: \(reason)" }
    public static func uninstallLibrarySwitch(_ size: String) -> String { "Удалить и библиотеку: копии обоев и их базу данных (\(size))" }
    public static let uninstallLibraryNote = "Выключено — библиотека останется. Включайте, только если обои больше не нужны: потом их пришлось бы снова получать через Steam."
    public static func uninstallLibraryGoes(_ folder: String, _ size: String, folderGoes: Bool = true) -> String {
        "Библиотека: копии обоев и их база данных в папке \(folder) — \(size)." + (folderGoes ? " Затем и сама папка поддержки." : "")
    }

    // What stays.
    public static func uninstallLibraryStays(_ folder: String, _ size: String) -> String {
        "Библиотека: копии обоев и их база данных в папке \(folder) — \(size)."
    }
    public static let uninstallStaysSteam = "Файлы Steam: ваши подписки и загруженные клиентом обои остаются; кроме кнопки «ЗАПУСТИТЬ» (см. выше), удаление в папке Steam ничего не трогает."
    public static let uninstallStaysPermission = "Разрешение «Только запись системного звука» в Системных настройках («Конфиденциальность и безопасность» → «Запись экрана и системного звука»). \(appName) не меняет настройки конфиденциальности: снимите разрешение там, если хотите."
    public static let uninstallStaysShortcut = "Установленная запись Wallpaper Engine в библиотеке Steam (её папка в steamapps/common и манифест): её убирает «Удалить» самого Steam."
    public static func uninstallRowLine(steamRunning: Bool) -> String {
        "Кнопка «ЗАПУСТИТЬ» в записи Wallpaper Engine в Steam: запись вернётся к виду Valve, файл запуска будет удалён."
            + (steamRunning ? " Steam сейчас запущен: закройте его перед удалением, иначе оно остановится на первом шаге." : "")
    }
    public static let uninstallRowSteamRunning = "Steam запущен. Запись Wallpaper Engine в Steam можно вернуть к виду Valve только при закрытом Steam: закройте Steam и нажмите «Удалить…» ещё раз. Ничего не удалено."
    public static let uninstallRowUnpatched = "Кнопка «ЗАПУСТИТЬ» в Steam выключена: запись Wallpaper Engine как у Valve, файл запуска удалён."
    /// The helper took the launch entry back but says in its detail that something of the patch
    /// stayed (no record and no backup of the patch: `common/oslist` keeps macOS until Steam's
    /// next record of the application replaces the entry).
    public static func uninstallRowUnpatchedPartly(_ detail: String) -> String {
        "Кнопка «ЗАПУСТИТЬ» в Steam выключена, файл запуска удалён, но запись Wallpaper Engine возвращена не целиком: строка поддерживаемых систем осталась с macOS до следующего обновления записи самим Steam. Помощник: \(DisplayText.clean(detail, limit: 240))"
    }
    public static let uninstallRowNothing = "В записи Wallpaper Engine в Steam нашего ничего не было."
    public static func uninstallRowKept(_ why: String) -> String { "Запись Wallpaper Engine в Steam не изменена (\(why)): кнопка «ЗАПУСТИТЬ» в Steam может остаться, она ничего не запустит. Steam сам заменит запись при её обновлении." }
    public static func uninstallForeignStays(_ folder: String, _ count: Int) -> String {
        "В папке \(folder) есть то, что не принадлежит \(appName) (\(count) шт.): это остаётся на месте, а с ним и сама папка."
    }
    public static func uninstallNames(_ names: [String]) -> String {
        names.prefix(6).joined(separator: ", ") + (names.count > 6 ? " " + andMore(names.count - 6) : "")
    }
    public static let uninstallOutsideStays = "Файлы, которые macOS и WebKit сами завели для \(appName) вне папки поддержки (размер окна, кэши, данные веб-страниц). Удаление их не трогает — из папки WebKit агента уходят только хранилища из его списка; эти файлы можно удалить вручную:"
    public static func uninstallOutsideLine(_ path: String, _ size: String) -> String { "\(path) — \(size)" }

    // The question.
    public static let confirmUninstallTitle = "Удалить \(appName)?"
    public static func confirmUninstallText(_ parts: [String]) -> String {
        "Будет удалено: " + parts.joined(separator: "; ") + ". Затем \(appName) завершится. Приложение можно будет достать из Корзины, остальное — нет."
    }
    public static let confirmUninstallButton = "Удалить"
    public static func uninstallPartAgent(_ label: String) -> String { "агент и задание launchd \(label)" }
    public static func uninstallPartJob(_ label: String) -> String { "файлы задания launchd \(label)" }
    public static let uninstallPartLoginCopy = "копия задания для запуска при входе"
    public static func uninstallPartRuntime(_ size: String) -> String { "файлы задания и рабочие файлы папки поддержки (\(size))" }
    public static func uninstallPartWebStores(_ count: Int) -> String { "хранилище веб-обоев (\(count) шт.)" }
    public static func uninstallPartLibrary(_ size: String) -> String { "библиотека: копии обоев и их база данных (\(size))" }
    public static func uninstallPartApplication(_ path: String) -> String { "приложение \(path) — в Корзину" }

    // What happened.
    public static func uninstallJobUnloaded(_ label: String) -> String { "Задание launchd \(label) выгружено, агент завершён." }
    public static func uninstallJobNotLoaded(_ label: String) -> String { "Задание launchd \(label) не было загружено." }
    public static func uninstallJobFilesRemoved(_ paths: [String]) -> String { "Удалены файлы задания: \(paths.joined(separator: ", "))." }
    public static func uninstallJobFailed(_ reason: String) -> String {
        "Не удалось выгрузить задание launchd или удалить его файлы: \(reason). Больше ничего не удалено."
    }
    public static let uninstallAgentQuit = "Агент, запущенный вручную, завершён по запросу."
    public static func uninstallAgentHoldsLock(_ pid: Int32?) -> String {
        "Агент \(appName)\(pid.map { " (процесс \($0))" } ?? "") всё ещё работает с этой папкой (держит agent.lock), хотя задание выгружено. Завершите его (driftglassctl quit) и повторите удаление. Файлы не удалены."
    }
    public static let uninstallAgentStillAnswers = "Задание выгружено, но агент всё ещё отвечает (его запустили вручную?). Завершите его (driftglassctl quit) и повторите удаление. Файлы не удалены."
    public static func uninstallHelperStillRuns(_ pid: Int32) -> String {
        "Помощник звука (процесс \(pid)) ещё работает; он завершится сам вслед за агентом."
    }
    public static func uninstallWebStorageRemoved(_ count: Int) -> String {
        count > 0 ? "Агент удалил хранилище веб-обоев (\(count) шт.)." : "Хранилищ веб-обоев не было; агент убрал свои папки WebKit, если они были пустыми."
    }
    public static func uninstallWebStorageFailed(_ status: Int32, _ output: String) -> String {
        "Агент не смог удалить хранилище веб-обоев (код \(status)): \(output). Остальные файлы не удалены; повторите удаление."
    }
    public static func uninstallWebStorageTimedOut(_ output: String) -> String {
        "Агент не успел удалить хранилище веб-обоев и был остановлен по времени\(output.isEmpty ? "" : ": " + output). Остальные файлы не удалены; повторите удаление."
    }
    public static func uninstallWebStorageUnconfirmed(_ output: String) -> String {
        "Агент не подтвердил, что удалил каждое хранилище веб-обоев (нет строки «… of … web data store(s) removed» с равными числами)\(output.isEmpty ? "" : ": " + output). Остальные файлы не удалены; повторите удаление."
    }
    public static func uninstallWebStorageNoAgent(_ path: String, _ count: Int) -> String {
        "Не найдена программа агента \(path), а хранилищ веб-обоев \(count): удалить их некому. Файлы не удалены."
    }
    public static let uninstallWebStorageNoProgram = "Программы агента рядом нет, но и хранилищ веб-обоев нет."
    public static func uninstallFilesRemoved(_ count: Int, _ folder: String) -> String { "Из папки \(folder) удалено файлов и папок: \(count)." }
    public static let uninstallFolderRemoved = "Папка поддержки удалена целиком."
    public static func uninstallLibraryKept(_ folder: String) -> String { "Библиотека оставлена: \(folder)." }
    public static func uninstallForeignKept(_ folder: String, _ names: [String]) -> String {
        "В папке \(folder) оставлено то, что не принадлежит \(appName): \(uninstallNames(names)). Папка остаётся."
    }
    public static func uninstallFilesFailed(_ failures: [String]) -> String {
        "Не удалось удалить: \(failures.prefix(5).joined(separator: "; "))\(failures.count > 5 ? " " + andMore(failures.count - 5) : ""). Приложение не перенесено в Корзину; повторите удаление."
    }
    public static func uninstallFolderNotEmpty(_ names: [String]) -> String {
        "В папке поддержки снова появилось: \(names.prefix(5).joined(separator: ", ")). Приложение не перенесено в Корзину; повторите удаление."
    }
    public static func uninstallFolderUnreadable(_ folder: String) -> String { "Папку \(folder) не удалось прочитать как обычную папку." }
    public static func uninstallFolderIsLink(_ folder: String, _ destination: String) -> String {
        "Папка поддержки \(folder) — символическая ссылка на \(destination) (например, папку перенесли на другой диск). Удаление не ходит по ссылкам, поэтому ничего не удаляю. Чтобы удалить \(appName), верните папку на место вместо ссылки и повторите."
    }
    public static func uninstallFolderNotAFolder(_ folder: String) -> String { "\(folder) — не папка: удалять ничего не буду." }
    public static func uninstallNoMarker(_ folder: String, _ markers: [String]) -> String {
        "Папка \(folder) задана через DRIFTGLASS_RUNTIME_DIR, и в ней нет следов агента \(appName) (\(markers.joined(separator: ", "))): удалять в ней ничего не буду."
    }
    public static func uninstallTranslocated(_ path: String) -> String {
        "\(appName) запущен macOS из временного места только для чтения (\(path); macOS называет это App Translocation): так бывает, когда его открыли прямо из образа диска или из «Загрузок». Оттуда его нельзя перенести в Корзину, поэтому ничего не удаляю. Перетащите \(appName) в «Программы», откройте его оттуда и удалите там."
    }
    public static func uninstallReadOnlyVolume(_ path: String) -> String {
        "\(appName) запущен с тома только для чтения (\(path)), например со смонтированного образа «Driftglass»: оттуда его нельзя перенести в Корзину, поэтому ничего не удаляю. Если \(appName) установлен в «Программы», закройте этот и удалите тот, открыв его из «Программ»: это отдельная копия, и удаление отсюда её бы не тронуло."
    }
    public static func uninstallTrashed(_ path: String) -> String { "Приложение перенесено в Корзину: \(path)." }
    public static func uninstallTrashFailed(_ reason: String) -> String {
        "Файлы удалены, но приложение не удалось перенести в Корзину: \(reason). Перетащите его в Корзину сами."
    }
    public static let uninstallNoBundle = "программа запущена не из пакета .app."
    public static let uninstallDone = "\(appName) удалён; приложение завершается."

    // Refusals.
    public static func uninstallUnsafeFolder(_ path: String) -> String {
        "Папка \(path) не похожа на папку поддержки \(appName): удалять в ней ничего не буду."
    }
    public static func uninstallOutside(_ path: String) -> String { "Путь \(path) лежит не прямо в папке поддержки: удалять ничего не буду." }
    public static func uninstallNotABundle(_ path: String) -> String { "\(path) — не пакет приложения .app: в Корзину его не переношу, удаление отменено." }
    public static func uninstallForeignBundle(_ path: String, _ identifier: String) -> String {
        "\(path) — пакет с идентификатором «\(identifier)», это не \(appName): удаление отменено."
    }
    public static let uninstallBadName = "недопустимое имя"
    public static let uninstallOtherVolume = "это другой том, туда удаление не заходит"
    public static let uninstallTooDeep = "слишком глубокая вложенность"
    public static let uninstallChanged = "папка подменилась во время удаления"
    public static let jobFileNotAFile = "это не файл"
}

// MARK: - Increment 9: «Перенести с Windows…», the plan in batches, the progress per item

extension Text {
    // Version-independent helpers.

    /// A time of today or another day, as the clock of this Mac shows it.
    public static func clock(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.dateFormat = Calendar.current.isDateInToday(date) ? "HH:mm" : "d MMMM, HH:mm"
        return formatter.string(from: date)
    }

    static func capitalisedFirst(_ text: String) -> String {
        guard let first = text.first else { return text }
        return first.uppercased() + text.dropFirst()
    }

    static func listed(_ items: [String], limit: Int = 3) -> String {
        let shown = items.prefix(limit).joined(separator: ", ")
        return items.count > limit ? shown + " " + andMore(items.count - limit) : shown
    }

    // MARK: The tab «Получение обоев» and the menu

    public static let menuWindowsTransfer = "Перенести с Windows…"
    public static let buttonWindowsTransfer = "Перенести с Windows…"
    public static let windowsSectionTitle = "Перенос с компьютера с Windows"
    public static let windowsSectionText = "Если вы скопировали на этот Mac файлы с компьютера с Windows (папку steamapps\\workshop с файлом appworkshop_431960.acf, папку steamapps\\common\\wallpaper_engine с config.json и projects), \(appName) перенесёт из них обои, список подписок, плейлисты и настройки. Сначала он покажет, что нашёл; без вашего «Перенести» ничего не копируется, а скопированные папки не меняются."
    public static let windowsPanelMessage = "Выберите папки и файлы, скопированные с компьютера с Windows: папку Steam (steamapps), её папку workshop, папку wallpaper_engine, config.json или appworkshop_431960.acf. Можно выбрать несколько. \(appName) их только читает."
    public static let windowsPanelPrompt = "Посмотреть"

    // MARK: The sheet

    public static let windowsSheetTitle = "Перенести с Windows"
    public static let windowsSheetIntro = "\(appName) читает выбранное и показывает, что перенесёт. Копирует он только после «Перенести», и выбранные папки при этом не меняются. Обои, которых нет в выбранных папках, но которые есть в подписках, попадут в план загрузки. Что стояло на мониторах, ставится только кнопкой «Поставить, как было на Windows»."
    public static let windowsSwitchesTitle = "Что переносить"
    public static let buttonWindowsChoose = "Выбрать другие…"
    public static let buttonWindowsTransferNow = "Перенести"
    public static let buttonWindowsStop = "Остановить"
    public static let buttonWindowsApply = "Поставить, как было на Windows"
    public static let buttonClose = "Закрыть"
    public static let windowsNothingChosen = "Ничего не выбрано: нажмите «Выбрать другие…»."
    public static func windowsChosen(_ paths: [String]) -> String { "Выбрано: " + listed(paths.map { DisplayText.clean($0, limit: 160) }) }
    public static let windowsScanning = "Смотрю выбранное (только читаю)…"
    public static let windowsStarting = "Перенос начат…"
    public static let windowsStopping = "Останавливаю: перенос закончится после обоев, которые копируются сейчас."
    public static let windowsAllSwitchedOff = "Все части выключены: переносить нечего."
    public static let windowsNothingFound = "В выбранном нет ничего от Steam или Wallpaper Engine: ни папок обоев, ни config.json, ни appworkshop_431960.acf."
    public static func windowsScanFailed(_ reason: String) -> String { "Выбранное не удалось просмотреть: \(reason)" }
    public static func windowsTransferFailed(_ reason: String) -> String { "Перенос не выполнен: \(reason)" }
    public static func windowsScanned(_ scan: WindowsScan) -> String {
        "Просмотрено, ничего не скопировано: обоев Мастерской \(scan.workshopItemCount), своих проектов \(scan.ownProjectCount), подписок \(scan.subscriptions.count), плейлистов \(scan.playlists.count). Проверьте, что будет перенесено, и нажмите «Перенести»."
    }

    public static func windowsPartTitle(_ kind: WindowsScan.Place.Kind, path: String) -> String {
        let shown = DisplayText.clean(path, limit: 160)
        switch kind {
        case .wallpaperEngine: return "Папка Wallpaper Engine — \(shown)"
        case .itemFolders: return "Папка обоев Мастерской — \(shown)"
        case .itemFolder: return "Папка одних обоев — \(shown)"
        case .workshopManifest: return "Подписки Steam (appworkshop_431960.acf) — \(shown)"
        case .config: return "config.json Wallpaper Engine — \(shown)"
        case .steamLibrary, .workshopFolder: return shown
        }
    }

    public static func windowsPartDetail(_ part: WindowsPart, scan: WindowsScan) -> String {
        let items = part.items(in: scan).filter { $0.plan != .duplicate }
        let bytes = items.reduce(Int64(0)) { $0 + $1.sizeBytes }
        func count(_ origin: WindowsScan.Item.Origin) -> Int { items.filter { $0.origin == origin }.count }
        switch part.kind {
        case .wallpaperEngine:
            var parts: [String] = []
            if count(.own) > 0 { parts.append("своих проектов \(count(.own))") }
            if count(.workshop) > 0 { parts.append("обоев из projects\\backup \(count(.workshop))") }
            if scan.base?.path == part.path { parts.append("базовые файлы (\(Text.bytes(scan.base?.sizeBytes ?? 0)))") }
            if let config = scan.config, WindowsPart.isInside(config.path, part.path) {
                parts.append("config.json: плейлисты, настройки обоев, что стояло на мониторах")
            }
            return parts.isEmpty ? "ничего, что можно перенести" : parts.joined(separator: "; ")
        case .itemFolders, .itemFolder:
            return "обоев \(items.count), \(Text.bytes(bytes))"
        case .workshopManifest:
            return "список подписок: становится списком «подписки с Windows» для плана загрузки"
        case .config:
            return "плейлисты, настройки обоев, что стояло на мониторах"
        case .steamLibrary, .workshopFolder:
            return ""
        }
    }

    public static func windowsProgress(_ step: WindowsTransferProgress) -> String {
        let count = step.total > 0 ? " (\(min(step.done + 1, step.total)) из \(step.total))" : ""
        let size = step.bytesTotal > 0 ? ", \(bytes(step.bytesDone)) из \(bytes(step.bytesTotal))" : ""
        switch step.phase {
        case .scanning: return "Смотрю выбранное ещё раз…"
        case .base: return "Копирую базовые файлы Wallpaper Engine\(count)\(size)…"
        case .items: return "Копирую «\(DisplayText.clean(step.current ?? "", limit: 80))»\(count)\(size)…"
        case .wantedList: return "Записываю список подписок…"
        case .playlists: return "Переношу плейлисты…"
        case .settings: return "Переношу настройки обоев…"
        case .finished: return "Готово."
        }
    }

    // MARK: The lines of a scan

    public static let windowsItemsTitle = "Папки обоев"
    public static let windowsNoItems = "Папок обоев в выбранном нет."
    public static func windowsItemsLine(_ origin: WindowsScan.Item.Origin, count: Int, bytes size: Int64, inLibrary: Int) -> String {
        switch origin {
        case .workshop: return "Обои Мастерской: \(count), \(bytes(size)); уже в библиотеке: \(inLibrary)."
        case .own: return "Свои проекты: \(count), \(bytes(size)); уже в библиотеке: \(inLibrary). Они есть только на Windows."
        case .loose: return "Отдельные папки обоев: \(count), \(bytes(size)); уже в библиотеке: \(inLibrary)."
        case .stock: return "Стандартные обои Wallpaper Engine: \(count); приходят вместе с базовыми файлами."
        }
    }
    public static func windowsItemPlanName(_ plan: WindowsScan.Item.Plan) -> String {
        switch plan {
        case .copy: return "будут скопированы"
        case .inLibrary: return "уже в библиотеке"
        case .withBase: return "придут с базовыми файлами"
        case .duplicate: return "повтор, берётся другая копия"
        case .doesNotFit: return "не помещаются над запасом свободного места"
        case .unusable: return "перенести нельзя: нет базовых файлов, с которыми они приходят"
        }
    }
    public static func windowsItemLine(_ title: String, bytes size: Int64, plan: WindowsScan.Item.Plan) -> String {
        "«\(title)» — \(bytes(size)), \(windowsItemPlanName(plan))"
    }
    public static func windowsItemsWithPlan(_ plan: WindowsScan.Item.Plan, count: Int) -> String {
        switch plan {
        case .doesNotFit: return "Не помещаются над запасом свободного места: \(count). Обои Мастерской из них останутся в плане загрузки."
        case .unusable: return "Перенести нельзя: \(count) (стандартные обои, а базовых файлов нет ни здесь, ни в библиотеке)."
        case .duplicate: return "Повторов: \(count); берётся одна копия."
        default: return "\(capitalisedFirst(windowsItemPlanName(plan))): \(count)."
        }
    }

    public static let windowsBaseTitle = "Базовые файлы Wallpaper Engine"
    public static func windowsBaseLine(_ base: WindowsScan.Base) -> String {
        switch base.plan {
        case .copy:
            return "Найдены: \(bytes(base.sizeBytes)), файлов \(base.fileCount), стандартных обоев \(base.stockCount). В библиотеке их нет: будут скопированы (займут около \(bytes(base.estimatedBytes)))."
        case .inLibrary:
            return "Найдены (\(bytes(base.sizeBytes))), но в библиотеке они уже есть: не копируются."
        case .doesNotFit:
            return "Найдены (\(bytes(base.sizeBytes))), но не помещаются: после копии свободного места осталось бы меньше запаса."
        }
    }
    public static let windowsNoBase = "В выбранном их нет, и в библиотеке тоже. Сцены без них не воспроизводятся: «Файл → Получение обоев…», шаг 2."
    public static let windowsBaseInLibrary = "В выбранном их нет; в библиотеке они уже есть."

    public static let windowsSubscriptionsTitle = "Подписки (appworkshop_431960.acf)"
    public static let windowsNoManifest = "Файла appworkshop_431960.acf в выбранном нет: список подписок не переносится. Он лежит в папке steamapps\\workshop на Windows."
    public static func windowsSubscriptionsLine(_ subscriptions: WindowsScan.Subscriptions) -> String {
        "Подписок: \(subscriptions.count); уже в библиотеке \(subscriptions.inLibrary), есть в выбранных папках \(subscriptions.inChosenFolders), нужно загрузить \(subscriptions.toDownload). Все они станут списком «подписки с Windows», и план загрузки покажет недостающие."
    }
    public static func windowsInstalledNotSubscribed(_ count: Int) -> String {
        "Папок обоев, на которые подписки уже нет (Steam оставил их на Windows): \(count). Если они есть в выбранных папках, они переносятся как остальные."
    }

    public static let windowsConfigTitle = "Настройки Wallpaper Engine (config.json)"
    public static func windowsConfigLine(_ config: WindowsScan.Config, path: String) -> String {
        var text = "\(DisplayText.clean(path, limit: 160)): настройки пользователя Windows «\(DisplayText.clean(config.user, limit: 60))»"
        if let version = config.version { text += ", версия файла \(DisplayText.clean(version, limit: 12))" }
        let others = config.users.filter { $0 != config.user }.map { DisplayText.clean($0, limit: 60) }
        if !others.isEmpty { text += "; в файле есть и другие пользователи (\(listed(others))), их настройки не переносятся" }
        return text + "."
    }

    public static let windowsPlaylistsTitle = "Плейлисты"
    static func windowsPlaylistMode(_ mode: String?) -> String? {
        switch mode {
        case "timer"?: return "смена по таймеру"
        case "never"?: return "без смены"
        case "daytime"?: return "по времени суток: станет сменой в те же часы, приблизительно"
        case "dayofweek"?: return "по дням недели: станет сменой раз в сутки, приблизительно"
        case "logon"?: return "смена при входе: станет сменой вручную, приблизительно"
        case nil: return nil
        case let other?: return DisplayText.clean(other, limit: 30)
        }
    }
    public static func windowsPlaylistLine(_ playlist: WindowsScan.PlaylistSummary) -> String {
        var text = "«\(DisplayText.clean(playlist.name, limit: 80))»: обоев \(playlist.itemCount); после переноса будут здесь \(playlist.availableAfter), ждут загрузки \(playlist.wantedAfter), не перенесутся \(playlist.leftOut)"
        if let mode = windowsPlaylistMode(playlist.mode) { text += " (\(mode))" }
        text += "."
        if playlist.fromMonitor { text += " Это копия плейлиста, загруженного на мониторе." }
        if playlist.existsInLibrary { text += " Плейлист с таким именем уже есть: его настройки останутся, недостающие обои добавятся." }
        return text
    }

    public static let windowsSettingsTitle = "Настройки обоев"
    public static func windowsSettingsLine(_ settings: WindowsScan.SettingsSummary) -> String {
        var text = "Обоев с настройками: \(settings.wallpapers); перенесутся сразу: \(settings.availableAfter)"
        if settings.waitForDownload > 0 {
            text += "; ждут загрузки: \(settings.waitForDownload) (их настройки перенесутся, если запустить перенос ещё раз после загрузки)"
        }
        if settings.presets > 0 { text += "; пресетов: \(settings.presets)" }
        return text + ". Перенесутся только свойства, которые обои объявляют; у обоев, настроенных уже здесь, ничего не меняется."
    }

    public static let windowsSelectionTitle = "Что стояло на мониторах Windows"
    public static func windowsMonitorName(monitor: String, location: Int?) -> String {
        if let location { return "монитор \(location + 1) Windows" }
        let key = DisplayText.clean(monitor, limit: 40)
        return key.hasPrefix("Monitor") ? "монитор Windows \(key)" : "монитор Windows «\(key)»"
    }
    public static func windowsMonitorName(_ entry: WindowsImportResult.SelectionEntry) -> String {
        windowsMonitorName(monitor: entry.monitor, location: entry.location)
    }
    public static func windowsMonitorLine(_ entry: WindowsScan.MonitorEntry, recommended: Bool) -> String {
        var shown: String
        if let playlist = entry.playlist {
            shown = "плейлист «\(DisplayText.clean(playlist, limit: 80))»"
        } else if let title = entry.title.map({ DisplayText.clean($0, limit: 80) }), !title.isEmpty {
            shown = "«\(title)»"
        } else {
            shown = entry.reference == nil ? "обои, которых нет среди выбранного" : "обои \(DisplayText.clean(entry.reference ?? "", limit: 60))"
        }
        shown += entry.availableAfter ? " — после переноса: в библиотеке" : " — после переноса: нет в библиотеке"
        return capitalisedFirst(windowsMonitorName(monitor: entry.monitor, location: entry.location)) + ": " + shown
            + (recommended ? " · для дисплея этого Mac" : "") + "."
    }
    public static func windowsLayoutLine(_ layout: Int) -> String? {
        switch layout {
        case 0: return "На Windows у каждого монитора были свои обои."
        case 1: return "На Windows одни обои растягивались на все мониторы (значение настройки подтверждено не до конца)."
        case 2: return "На Windows одни и те же обои стояли на всех мониторах (значение настройки подтверждено не до конца)."
        default: return nil
        }
    }
    public static let windowsSelectionNotApplied = "Само ничего не ставится: после переноса это сделает кнопка «Поставить, как было на Windows»."

    public static let windowsSpaceTitle = "Место на диске"
    public static func windowsSpaceLine(_ space: WindowsScan.Space) -> String {
        guard let free = space.freeBytes else { return "Свободное место определить не удалось; каждая копия будет пробоваться, а библиотека сама оставит свой запас." }
        var text = "Свободно \(bytes(free)); после переноса свободными должны остаться \(bytes(space.floorBytes)). Будет скопировано: \(space.copyCount), около \(bytes(space.copyBytes))"
        if space.notFittingCount > 0 {
            text += "; не помещается: \(space.notFittingCount), \(bytes(space.notFittingBytes)) — обои Мастерской из них останутся в плане загрузки"
        }
        return text + "."
    }

    public static let windowsNotesTitle = "Что не понято или не используется"
    public static func windowsNoteReason(_ code: WindowsNote.Code) -> String {
        switch code {
        case .notFound: return "не найдено"
        case .insideSteam: return "это папка Steam этого Mac или папка внутри неё; загруженное Steam приходит через «Импортировать из Steam»"
        case .insideLibrary: return "это библиотека \(appName) или папка внутри неё"
        case .overlapping: return "лежит внутри другой выбранной папки и просмотрено один раз"
        case .nothingRecognised: return "ничего от Steam или Wallpaper Engine здесь не найдено"
        case .symbolicLink: return "это символическая ссылка; по ссылкам перенос не ходит"
        case .privateFolder: return "здесь личные файлы учётной записи Steam; эта папка не открывается"
        case .noProject: return "в папке нет project.json"
        case .notAnID: return "имя папки — не номер обоев Мастерской"
        case .tooLarge: return "файл больше допустимого и не читался"
        case .unexpectedType: return "здесь ожидался обычный файл или папка"
        case .unreadable: return "не читается"
        case .notWallpaperEngine: return "это config.json не от Wallpaper Engine"
        case .notParsed: return "файл не удалось разобрать"
        case .otherUser: return "в config.json есть настройки и другого пользователя Windows; взяты одни"
        case .anotherConfig: return "это ещё один, другой config.json; используется только один"
        case .notRead: return "узнано и намеренно не читается"
        case .duplicate: return "повтор; используется одна копия"
        case .walkLimit: return "просмотр остановился на пределе глубины или числа папок; выберите папку поменьше"
        case .unknownReference: return "путь в config.json не указывает ни на одни обои"
        case .unsupported: return "в \(appName) этому нет соответствия, не переносится"
        case .notDeclared: return "обои не объявляют такого свойства, значение не переносится"
        case .valueRefused: return "значение не подходит свойству и не переносится"
        case .approximated: return "перенесено приблизительно"
        case .alreadyInLibrary: return "уже в библиотеке, не копировалось"
        case .doesNotFit: return "не помещается: после копии свободного места осталось бы меньше запаса"
        case .failed: return "скопировать не удалось"
        case .cancelled: return "не скопировано: перенос остановлен"
        case .missingAfterTransfer: return "этих обоев нет в библиотеке и после переноса; в плейлисте или на мониторе они пропущены"
        case .waitsForDownload: return "этих обоев ещё нет в библиотеке; их настройки перенесутся, если запустить перенос ещё раз после загрузки"
        case .keptExisting: return "в \(appName) уже есть своё под этим именем; оставлено как было"
        }
    }
    /// The two uses of `unsupported` that need words of their own: a wallpaper lying where the
    /// walk does not look for items (its path ends in the subject, a folder name), and a playlist
    /// cut at LibraryKit's limit of items (the subject is the name of a playlist of the scan).
    enum UnsupportedCase { case wallpaperOutOfPlace, playlistCut }
    static func unsupportedCase(_ note: WindowsNote, playlists: Set<String>) -> UnsupportedCase? {
        guard note.code == .unsupported, let path = note.path, let subject = note.subject, !subject.isEmpty else { return nil }
        if playlists.contains(subject) { return .playlistCut }
        let last = (path as NSString).lastPathComponent
        if last == subject, last.lowercased() != "config.json" { return .wallpaperOutOfPlace }
        return nil
    }
    public static let windowsWallpaperOutOfPlace = "обои лежат там, где перенос не ищет обои; чтобы перенести их, выберите саму эту папку"
    public static let windowsPlaylistCut = "в плейлисте больше 5000 обоев; остальные не прочитаны и не переносятся"
    /// The reason of one note: the code's words, or those of a case the code has in common.
    public static func windowsNoteReason(_ note: WindowsNote, playlists: Set<String> = []) -> String {
        switch unsupportedCase(note, playlists: playlists) {
        case .wallpaperOutOfPlace?: return windowsWallpaperOutOfPlace
        case .playlistCut?: return windowsPlaylistCut
        case nil: return windowsNoteReason(note.code)
        }
    }
    /// Who a note is about. `titles` holds the item titles by scan reference, by library key and by
    /// Workshop id, so that a bare key, "<key>:<preset>" and "<key>.<property>" read as the
    /// wallpaper's title.
    static func windowsNoteSubject(_ note: WindowsNote, titles: [String: String], playlists: Set<String> = [], mask: (String) -> String) -> String? {
        if unsupportedCase(note, playlists: playlists) == .wallpaperOutOfPlace, let path = note.path {
            return DisplayText.clean(mask(path), limit: 160)
        }
        if let subject = note.subject, !subject.isEmpty {
            if let title = titles[subject] { return "«\(title)»" }
            if subject == "base" { return "Базовые файлы" }
            for (prefix, words) in [("workshop:", "Обои Мастерской "), ("own:", "Свой проект "), ("stock:", "Стандартные обои "), ("loose:", "Папка ")] where subject.hasPrefix(prefix) {
                let rest = String(subject.dropFirst(prefix.count))
                if prefix == "workshop:" { return words + DisplayText.clean(rest, limit: 24) }
                let name = prefix == "loose:" ? (rest as NSString).lastPathComponent : rest
                return words + "«\(DisplayText.clean(name, limit: 80))»"
            }
            if playlists.contains(subject) { return "Плейлист «\(DisplayText.clean(subject, limit: 80))»" }
            // "<key>:<preset>": a preset of a wallpaper.
            if let colon = subject.firstIndex(of: ":"), let title = titles[String(subject[..<colon])] {
                let preset = DisplayText.clean(String(subject[subject.index(after: colon)...]), limit: 80)
                return preset.isEmpty ? "«\(title)»" : "Пресет «\(preset)» обоев «\(title)»"
            }
            // "<key>.<property>": one property of a wallpaper.
            if let dot = subject.firstIndex(of: "."), let title = titles[String(subject[..<dot])] {
                let property = DisplayText.clean(String(subject[subject.index(after: dot)...]), limit: 60)
                return property.isEmpty ? "«\(title)»" : "«\(title)», свойство «\(property)»"
            }
            return "«\(DisplayText.clean(subject, limit: 80))»"
        }
        if let path = note.path { return DisplayText.clean(mask(path), limit: 160) }
        return nil
    }
    public static func windowsNoteLine(_ note: WindowsNote, titles: [String: String], playlists: Set<String> = [], mask: (String) -> String) -> String {
        let reason = windowsNoteReason(note, playlists: playlists)
        guard let subject = windowsNoteSubject(note, titles: titles, playlists: playlists, mask: mask) else { return capitalisedFirst(reason) + "." }
        return "\(subject): \(reason)."
    }
    /// The line of the notes past the first ones that share one reason; their names are its detail.
    public static func windowsNotesMore(_ count: Int, reason: String) -> String { "Ещё \(count): \(reason)." }

    // MARK: The lines of a result

    public static let windowsCopiedTitleSection = "Скопировано"
    public static func windowsBaseCopied(_ stockItems: Int, bytes size: Int64) -> String {
        "Базовые файлы Wallpaper Engine: \(bytes(size)), стандартных обоев \(stockItems)."
    }
    public static func windowsCopiedLine(_ count: Int, bytes size: Int64) -> String { "Обоев скопировано: \(count), \(bytes(size))." }
    public static func windowsCopiedTitle(_ title: String, bytes size: Int64) -> String { "«\(title)» — \(bytes(size))" }
    public static func windowsUnchangedLine(_ count: Int) -> String { "Уже были в библиотеке такими же: \(count); ничего не копировалось." }
    public static let windowsNothingCopied = "Ничего не скопировано."
    public static let windowsWantedTitle = "Список «подписки с Windows»"
    public static func windowsWantedLine(_ summary: LibraryStore.WantedImportSummary) -> String {
        "В списке: \(summary.total), новых: \(summary.added), уже в библиотеке: \(summary.present). Недостающие — в плане загрузки в окне «Файл → Получение обоев…»."
    }
    public static func windowsPlaylistOutcome(_ outcome: WindowsImportResult.PlaylistOutcome) -> String {
        let name = DisplayText.clean(outcome.name, limit: 80)
        var text = outcome.created ? "«\(name)» создан: обоев \(outcome.added)" : "«\(name)» уже был: добавлено \(outcome.added)"
        if outcome.wantedRows > 0 { text += ", из них ждут загрузки \(outcome.wantedRows)" }
        if outcome.leftOut > 0 { text += "; не перенесено \(outcome.leftOut)" }
        return text + "."
    }
    public static func windowsSettingsSaved(_ count: Int, presets: Int) -> String {
        "Настройки перенесены для обоев: \(count); пресетов сохранено: \(presets)."
    }
    public static let windowsSkippedTitle = "Пропущено и почему"
    public static func windowsDone(_ result: WindowsImportResult, failed: Int, notFitting: Int) -> String {
        var parts = [result.cancelled ? "Перенос остановлен." : "Перенос закончен."]
        let made = result.copied.filter { $0.action != .unchanged }
        parts.append("Скопировано обоев: \(made.count) (\(bytes(made.reduce(Int64(0)) { $0 + $1.sizeBytes })))\(result.base != nil ? ", и базовые файлы" : "").")
        if let wanted = result.wantedList {
            parts.append("В списке «подписки с Windows» \(wanted.total), из них загрузить через Steam: \(max(0, wanted.total - wanted.present)).")
        }
        let created = result.playlists.filter(\.created).count
        if !result.playlists.isEmpty { parts.append("Плейлистов: создано \(created), дополнено \(result.playlists.count - created).") }
        if !result.settingsSaved.isEmpty { parts.append("Настройки перенесены для обоев: \(result.settingsSaved.count).") }
        if notFitting > 0 { parts.append("Не поместилось: \(notFitting).") }
        if failed > 0 { parts.append("Не удалось скопировать: \(failed).") }
        if !result.skipped.isEmpty { parts.append("Пропущенное и причины — в окне переноса.") }
        return parts.joined(separator: " ")
    }

    // «Поставить, как было на Windows».
    public static let windowsApplyNote = "Кнопка ставит на дисплеи этого Mac то, что стояло на мониторах Windows. Сама по себе ничего не ставится."
    public static let windowsApplyNeedsAgent = "Обои не запущены: поставить их некому. Нажмите «Запустить»."
    public static let windowsApplying = "Ставлю обои, как было на Windows…"
    public static let windowsApplyNothing = "Ничего из того, что стояло на мониторах Windows, нет в библиотеке: ставить нечего."
    public static func windowsMonitorNotHere(_ name: String) -> String { "\(capitalisedFirst(name)): этих обоев нет в библиотеке, не поставлено." }
    public static func windowsMonitorNoDisplay(_ name: String, displays: Int) -> String {
        "\(capitalisedFirst(name)): у этого Mac \(displays == 1 ? "один дисплей" : "дисплеев \(displays)"), для этого монитора дисплея нет."
    }
    public static func windowsLayoutNotInAgent(_ layout: DisplayLayout) -> String {
        "Эта версия не умеет менять расположение дисплеев (на Windows было «\(layout == .span ? "растянуть на все" : "одинаково на всех")»): обои поставлены на каждый дисплей."
    }

    // MARK: The plan in batches

    public static let buttonCopyBatch = "Скопировать пачку"
    public static let buttonResetCalibration = "Сбросить"
    public static let resetCalibrationTip = "Забыть, что выяснено о консоли Steam: следующая пачка снова будет пробной."
    public static let consoleTakesBatches = "Консоль Steam принимает пачки"
    public static let consoleTakesOne = "Консоль Steam берёт по одной команде"
    /// Russian agreement of a word with a number: `one` for 1, 21, 31…, `few` for 2 to 4, 22 to 24…,
    /// `many` for 0, 5 to 20, 25 to 30….
    public static func plural(_ count: Int, _ one: String, _ few: String, _ many: String) -> String {
        let n = abs(count) % 100
        if (11...14).contains(n) { return many }
        switch n % 10 {
        case 1: return one
        case 2...4: return few
        default: return many
        }
    }
    /// "команд" after «из» or «до»: из 1 команды, из 21 команды, из 3 команд, из 50 команд.
    static func commandsAfterPreposition(_ count: Int) -> String { "\(count) \(plural(count, "команды", "команд", "команд"))" }

    public static func calibrationLine(_ calibration: ConsoleCalibration, pending: PendingConsoleBatch?) -> String {
        var text: String
        switch calibration.mode {
        case .unknown:
            text = "Консоль Steam: ещё не выяснено, выполняет ли она несколько команд из одной строки. Следующая пачка — пробная, из \(commandsAfterPreposition(ConsoleCalibration.trialBatch)) через «; »: вставьте её в консоль, и \(appName) узнает ответ из журнала Steam."
        case .batches:
            text = consoleTakesBatches + ": в одной строке до \(commandsAfterPreposition(calibration.commandsPerLine))."
            if calibration.lineLimit != nil { text += " Строку длиннее консоль выполнила не до конца." }
        case .single:
            text = consoleTakesOne + ": копируется по одной команде."
        }
        if calibration.mode != .unknown, let decided = calibration.decidedAt {
            text += " Выяснено \(clock(Date(timeIntervalSince1970: TimeInterval(decided)))) по журналу Steam."
        }
        if let pending {
            text += "\nЖду, что покажет журнал Steam о пачке из \(commandsAfterPreposition(pending.workshopIDs.count)), скопированной в \(clock(pending.copiedAt)): вставьте её в консоль Steam и нажмите Enter."
        }
        return text
    }
    public static func copiedBatch(_ batch: ConsoleBatch) -> String {
        var text: String
        if batch.workshopIDs.count == 1 {
            text = "Скопирована команда загрузки (\(bytes(batch.bytes))). Вставьте её в консоль Steam и нажмите Enter."
        } else {
            text = "Скопирована пачка из \(commandsAfterPreposition(batch.workshopIDs.count)) через «; » (\(bytes(batch.bytes))). Вставьте её в консоль Steam одной строкой и нажмите Enter."
        }
        if batch.calibration.mode == .unknown, batch.workshopIDs.count > 1 {
            text += " Это проба: по журналу Steam \(appName) узнает, выполнила ли консоль все команды."
        }
        if batch.inProgress > 0 { text += " Уже запрошенные и загружающиеся (\(batch.inProgress)) в неё не вошли." }
        return text
    }
    public static func noBatchToCopy(_ summary: WantedSummary, inProgress: Int, notFitting: Int) -> String {
        if inProgress > 0, summary.wantedCount > 0 {
            return "Всё, что помещается, уже запрошено у Steam (\(inProgress)): дождитесь загрузки, \(appName) заберёт её сам."
        }
        return noCommandsFit(summary)
    }
    /// What one decisive look at the log found, from the check itself: how many of the line's
    /// commands arrived and how long the next lines are (`ConsoleCalibration.commandsPerLine`).
    public static func batchFound(_ check: ConsoleBatchCheck) -> String {
        let total = check.workshopIDs.count
        let seen = check.seen.count
        let next = check.calibration.commandsPerLine
        let minutes = Int(ConsoleCalibration.trialPatienceSeconds / 60)
        switch check.outcome {
        case .batches where seen >= total:
            return consoleTakesBatches + ": до Steam дошли все команды строки (\(seen) из \(total)). Следующие пачки — до \(commandsAfterPreposition(next))."
        case .batches:
            return consoleTakesBatches + ", но не длинные: из строки в \(total) \(plural(total, "команду", "команды", "команд")) до Steam дошли только первые \(seen). Следующие пачки — до \(commandsAfterPreposition(next)); остальные команды той строки войдут в них."
        case .single where seen == 0:
            return consoleTakesOne + ": ни одна команда пробных строк не дошла до Steam за \(minutes) \(plural(minutes, "минуту", "минуты", "минут")) после копирования. Дальше копируется по одной команде. Если пробные строки просто не вставлялись в консоль, нажмите «\(buttonResetCalibration)»."
        case .single:
            return consoleTakesOne + ": из строки в \(total) \(plural(total, "команду", "команды", "команд")) до Steam дошла только первая. Дальше копируется по одной; остальные команды той строки войдут в следующие."
        case .nothingYet, .inconclusive, .noLog:
            return ""
        }
    }
    public static let calibrationReset = "Сведения о консоли Steam сброшены: следующая пачка снова пробная."

    // MARK: The progress per item

    public static let progressTitle = "Ход загрузки по обоям"
    public static func progressStateName(_ state: DownloadProgress.State) -> String {
        switch state {
        case .notRequested: return "не запрошено"
        case .requested: return "запрошено"
        case .downloading: return "загружается"
        case .downloaded: return "скачано, ждёт импорта"
        case .imported: return "в библиотеке"
        case .failed: return "ошибка загрузки"
        }
    }
    public static func downloadProgressLine(_ report: DownloadProgressReport) -> String {
        guard report.logFound else { return "Журнала загрузок Steam (logs/workshop_log.txt) нет: ход загрузки по обоям пока не виден." }
        let active = report.active
        guard !active.isEmpty else { return "За сутки Steam не получал команд загрузки для обоев из плана." }
        func count(_ state: DownloadProgress.State) -> Int { active.filter { $0.progress.state == state }.count }
        return "За сутки по журналу Steam: запрошено \(count(.requested)), загружается \(count(.downloading)), скачано и ждёт импорта \(count(.downloaded)), в библиотеке \(count(.imported)), ошибок \(count(.failed))."
    }
    public static func downloadProgressRow(_ row: DownloadProgressReport.Row) -> String {
        let progress = row.progress
        var state = progressStateName(progress.state)
        switch progress.state {
        case .requested:
            if let at = progress.requestedAt { state += " в \(clock(Date(timeIntervalSince1970: TimeInterval(at))))" }
        case .downloading:
            if let at = progress.eventAt { state += " с \(clock(Date(timeIntervalSince1970: TimeInterval(at))))" }
        case .downloaded:
            state += "; \(appName) заберёт его сам"
        case .failed:
            if let result = progress.result, !result.isEmpty { state += ": \(DisplayText.clean(result, limit: 120))" }
        case .notRequested, .imported:
            break
        }
        return "«\(DisplayText.clean(row.title, limit: 80))» (\(row.workshopID)): \(state)"
    }
    public static func downloadProgressDetail(_ report: DownloadProgressReport) -> String {
        let active = report.active
        // Failures first: they need the owner; then what is under way; then what has arrived.
        let order: [DownloadProgress.State] = [.failed, .downloading, .requested, .downloaded, .imported]
        let sorted = order.flatMap { state in active.filter { $0.progress.state == state } }
        var lines = sorted.prefix(30).map(downloadProgressRow)
        if sorted.count > 30 { lines.append(andMore(sorted.count - 30)) }
        return lines.joined(separator: "\n")
    }

    // MARK: «Подписки в Steam», «Избранное в Steam»

    public static let buttonSteamSubscriptions = "Подписки в Steam"
    public static let buttonSteamFavourites = "Избранное в Steam"
    public static let steamPagesText = "Кнопки просят клиент Steam показать ваши подписки или избранное Wallpaper Engine. Там кнопкой «Сохранить в коллекцию» список становится коллекцией; если она видна всем или по ссылке, вставьте её адрес в поле ниже и нажмите «Загрузить коллекцию»."
    public static func steamListPageOpened(_ page: SteamListPage) -> String {
        "Клиенту Steam отправлена просьба показать \(page == .subscriptions ? "ваши подписки" : "ваше избранное") Wallpaper Engine. Сохраните список в коллекцию (видимость «Все» или «По ссылке») и вставьте её адрес в поле «Адрес или номер коллекции»."
    }
    public static let steamListNotOpened = "Steam не показал страницу: система не нашла программу для адресов steam://. Запустите Steam и повторите."
}

// MARK: - Increment 11, round 1: Wallpaper Engine on this Mac (the skeleton, the Workshop grid, the Steam client)

extension Text {
    // The window.
    public static let buttonOK = "ОК"
    public static let buttonCancelChanges = "Отмена"
    public static let okTip = "Закрыть окно. Обои продолжают играть."
    public static let cancelTip = "Вернуть на дисплеи то, что было на них, когда окно открылось, и закрыть окно."
    public static let cancelNeedsEngine = "Обои не запущены: возвращать нечего. «Отмена» только закроет окно."
    public static let cancelNotSupported = "Эта версия не умеет возвращать прежние обои: «Отмена» только закроет окно."
    public static let cancelNothingTaken = "Обои запустились заново после открытия окна: на дисплеях то, что было сохранено последним. «Отмена» только закроет окно."
    public static let cancelNotYetTaken = "Что было на дисплеях при открытии окна, ещё не запомнено: обои пока не ответили. «Отмена» только закроет окно."
    public static let cancelNotTaken = "Обои ответили уже после того, как здесь что-то выбрали: что было на дисплеях при открытии окна, не запомнено. «Отмена» только закроет окно."
    public static let changesCancelled = "На дисплеи возвращено то, что было при открытии окна."
    public static func engineBanner(_ reason: String) -> String { "Обои не запущены: \(reason)" }
    public static let engineNoAnswer = "программа обоев не отвечает"
    public static let engineJobNotRunning = "задание launchd загружено, но процесс завершился"
    public static let buttonStartEngine = "Запустить"
    public static func targetHeader(number: Int, name: String) -> String { "Монитор \(number) · \(name)" }
    public static let targetHeaderAll = "Все мониторы"
    /// The header of the grid as the contract words it; `number` nil: every display.
    public static func targetHeaderWords(number: Int?) -> String { "\(number.map { "Монитор \($0)" } ?? targetHeaderAll) · \(chooseMonitor)" }
    public static let chooseMonitor = "Выбрать монитор"
    public static let chooseMonitorTip = "На этот монитор ставятся обои по щелчку в сетке."
    public static let allMonitors = "Все мониторы"
    public static let targetDisplayGone = "Этот монитор больше не подключён."
    public static let menuContentSheet = "Получение обоев…"
    public static let menuSettings = "Настройки…"
    public static let menuShowInstalled = "Вкладка «Установлено»"
    public static let contentSheetTitle = "Получение обоев"
    public static let contentSheetNote = "Обычно обои загружает сам клиент Steam: подпишитесь на них на вкладке «Мастерская». Здесь прежний путь через консоль Steam, на случай, когда в Steam нет установленной записи Wallpaper Engine."
    public static let menuSubscribe = "Подписаться"
    public static let menuUnsubscribe = "Отписаться…"
    public static let menuFavouriteAdd = "Добавить в избранное"
    public static let menuFavouriteRemove = "Удалить из избранного"
    public static let menuOpenInWorkshop = "Открыть в Мастерской"
    public static let menuOpenInFinder = "Открыть в Finder"
    public static let menuRemoveCopy = "Удалить копию…"
    public static let aboutCredits = "Личная программа для этого Mac. Не продукт авторов Wallpaper Engine.\nОна показывает обои Wallpaper Engine на рабочем столе и не распространяется."
    public static let aboutCopyright = "Личная программа для этого Mac. Не продукт авторов Wallpaper Engine."
    public static func logShowPlace(_ place: String) -> String { "просьба показать: \(place)" }
    public static let logQuitWindow = "просьба закрыть окно (--quit-window): окно закрывается, обои продолжают играть"
    public static let logQuitWindowNobody = "--quit-window: окно не открыто, закрывать нечего"
    // 1.1.1 touch-up: Steam's «ЗАКРЫТЬ» stops the wallpapers too.
    public static let logSteamClose = "«ЗАКРЫТЬ» в Steam (--steam-close): окно закрывается, обои останавливаются"
    public static let logSteamCloseDuringRestart = "«ЗАКРЫТЬ» в Steam пришло во время перезапуска Steam самой программой: обои продолжают играть"
    public static let logSteamCloseNoWindow = "«ЗАКРЫТЬ» в Steam (--steam-close), окна нет: обои останавливаются"
    public static func logSteamCloseStopFailed(_ why: String) -> String { "«ЗАКРЫТЬ» в Steam: обои остановить не удалось (\(DisplayText.clean(why, limit: 200)))" }
    public static func logUnknownPlace(_ place: String) -> String { "--show \(place): такого места нет, окно открыто как обычно" }

    // «Настройки».
    public static let settingsSheetTitle = "Настройки"
    public static let settingsGeneral = "Общее"
    public static let settingsAbout = "О приложении"
    public static let settingsEngineHeading = "Обои на рабочем столе"
    public static let settingsSteamHeading = "Steam"
    public static let settingsOpenSteamPage = "Открывать страницу в Steam при подписке"
    public static let settingsOpenSteamPageTip = "После «Подписаться» клиент Steam показывает страницу обоев, где подписку подтверждает ваша кнопка «Подписаться». Без этой галочки страница не открывается: подписаться можно в Steam позже."
    public static let settingsRules = "Правила…"
    public static let settingsScreensaver = "Заставка…"
    public static let settingsMonitors = "Мониторы…"
    public static let settingsDiagnostics = "Диагностика запуска"
    public static let settingsUninstall = "Удалить…"
    public static func settingsVersion(_ version: String) -> String { "Версия \(version)" }
    public static let settingsAboutText = "Wallpaper Engine на этом Mac — личная программа: она показывает ваши обои из Мастерской Steam на рабочем столе. Это не продукт авторов Wallpaper Engine, и она никому не передаётся. Обои загружает ваш клиент Steam; программа читает загруженное и хранит свою копию."
    public static let settingsLicences = "Сцены рисуют открытые движки: WallpaperMachine (GPL-3.0, отдельной программой) и mirage (MIT). Их тексты лицензий лежат в приложении, в папке Contents/Resources."
    public static let buttonRestartSteam = "Перезапустить Steam"
    public static let buttonStopEngine = "Остановить обои"

    // The Steam client and the row.
    public static let steamRowHelperMissing = "Помощник записи Steam (driftglass-steamrow) не найден рядом с приложением: кнопку «ЗАПУСТИТЬ» в Steam включает только установленное приложение."
    public static let steamRowHelperTimedOut = "помощник записи Steam не ответил за минуту"
    public static func steamRowHelperUnreadable(_ why: String) -> String { why.isEmpty ? "помощник записи Steam ничего не сообщил" : "помощник записи Steam ответил непонятно: \(why)" }
    public static func steamRestartPhase(_ phase: SteamRestartPhase) -> String {
        switch phase {
        case .quitting: return "Steam закрывается…"
        case .patching: return "Включаю кнопку «ЗАПУСТИТЬ» в записи Wallpaper Engine…"
        case .starting: return "Запускаю Steam…"
        }
    }
    public static let steamBarChecking = "Steam: проверяю…"
    public static let steamBarNoSteam = "Steam на этом Mac не найден"
    public static let steamBarRowNotInstalled = "Запись Wallpaper Engine в Steam не установлена"
    public static let steamBarRowNotInstalledTip = "Пока запись Wallpaper Engine в библиотеке Steam не установлена, клиент Steam не загружает подписки сам. Обои можно получить через «Файл» → «Получение обоев…»."
    public static let steamBarButtonOff = "Кнопка «ЗАПУСТИТЬ» в Steam выключена: Steam обновил запись Wallpaper Engine"
    public static let steamBarButtonOffTip = "«Перезапустить Steam» закроет клиент Steam, вернёт кнопку «ЗАПУСТИТЬ» и запустит Steam снова. Загрузки Steam продолжит сам."
    public static func steamBarNotRunning(waiting: Int) -> String {
        waiting > 0 ? "Steam не запущен · ждут загрузки: \(waiting)" : "Steam не запущен"
    }
    public static let steamBarNotRunningTip = "Подписка запустит Steam: страница обоев открывается в клиенте. Загрузки идут, пока Steam запущен."
    public static func steamBarDownloading(_ count: Int, pending: Int) -> String {
        "Steam скачивает \(count)" + (pending > 0 ? " · ждут подписки в Steam: \(pending)" : "")
    }
    public static func steamBarImporting(_ count: Int) -> String { "Импорт: \(count)" }
    public static func steamBarPending(_ count: Int) -> String { "Ждут подписки в Steam: \(count)" }
    public static let steamBarPendingTip = "Нажмите «Подписаться» на странице обоев в клиенте Steam: после этого Steam загрузит их сам."
    public static func steamBarIdle(listed: Int, noAccess: Int) -> String {
        "Steam: подписок \(listed)" + (noAccess > 0 ? " · нет доступа в Steam: \(noAccess)" : "")
    }
    public static func steamRowLines(row: SteamRowStatus?, client: ClientWorkshopState?) -> [String] {
        var lines: [String] = []
        if let client {
            lines.append(client.steamRootExists ? (client.steamRunning ? "Клиент Steam запущен." : "Клиент Steam не запущен.") : "Папка Steam на этом Mac не найдена.")
            lines.append(client.row.installed ? "Запись Wallpaper Engine в библиотеке Steam установлена\(client.row.buildID.map { " (сборка \($0))" } ?? "")."
                : "Запись Wallpaper Engine в библиотеке Steam не установлена: клиент Steam не загружает подписки сам.")
            if client.manifestRead { lines.append("Подписок в клиенте: \(client.listedCount), загружено клиентом: \(client.installedCount).") }
        } else {
            lines.append("Папки Steam ещё не просмотрены.")
        }
        guard let row else {
            lines.append("Состояние кнопки «ЗАПУСТИТЬ» неизвестно: эта версия обоев о ней не сообщает.")
            return lines
        }
        if row.isKnown {
            if row.installed {
                lines.append(row.patched ? "Кнопка «ЗАПУСТИТЬ» в Steam включена." : "Кнопка «ЗАПУСТИТЬ» в Steam выключена: Steam обновил запись Wallpaper Engine.")
            }
        } else {
            lines.append("Кнопка «ЗАПУСТИТЬ»: \(steamRowResult(row.lastResult ?? "not-run", detail: row.lastDetail)).")
        }
        if let ran = row.lastRunAt, ran > 0 {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "ru_RU")
            formatter.dateStyle = .short
            formatter.timeStyle = .short
            lines.append("Последняя проверка: \(formatter.string(from: Date(timeIntervalSince1970: ran)))\(row.isKnown ? ", результат: \(steamRowResult(row.lastResult ?? "", detail: row.lastDetail))" : "").")
        }
        return lines
    }
    /// A result word of the row helper (or of the agent about the helper) in Russian.
    public static func steamRowResult(_ result: String, detail: String?) -> String {
        let words: String
        switch result {
        case "ok": words = "запись прочитана"
        case "already": words = "кнопка уже включена"
        case "patched": words = "кнопка включена"
        case "unpatched": words = "кнопка выключена, запись как у Valve"
        case "steam-running": words = "Steam запущен, запись можно менять только при закрытом Steam"
        case "not-installed": words = "запись Wallpaper Engine в Steam не установлена"
        case "format-changed": words = "Steam изменил формат своего файла, запись не тронута"
        case "failed": words = "не удалось"
        case "not-run": words = "ещё не проверялась"
        case "disabled": words = "проверка выключена (это не установленное приложение)"
        case "helper-missing": words = "помощник записи Steam не найден"
        case "helper-failed": words = "помощник записи Steam не сработал"
        default: words = DisplayText.clean(result, limit: 40)
        }
        // `unpatched` with a detail: the helper left part of the patch in place and says which.
        guard let detail, !detail.isEmpty, !["ok", "already", "patched"].contains(result) else { return words }
        return "\(words) (\(DisplayText.clean(detail, limit: 200)))"
    }
    public static let steamExitNotOpened = "Не удалось попросить Steam закрыться: система не нашла программу для адресов steam://."
    public static func steamDidNotQuit(seconds: Int) -> String { "Steam не закрылся за \(seconds) с: запись не тронута. Закройте Steam сами и нажмите «Перезапустить Steam» ещё раз." }
    public static func steamRestartPatchFailed(_ why: String) -> String { "Кнопку «ЗАПУСТИТЬ» включить не удалось: \(why)." }
    public static let steamRestartDone = "Кнопка «ЗАПУСТИТЬ» в Steam включена."
    public static let steamStarted = "Steam запущен снова."
    public static let steamNotStarted = "Steam запустить не удалось: откройте его сами."
    public static func unsubscribedInSteamNote(_ titles: [String]) -> String {
        "Отписано в Steam: \(titles.prefix(3).map { "«\($0)»" }.joined(separator: ", "))\(titles.count > 3 ? " и ещё \(titles.count - 3)" : ""). Копии остались в библиотеке с пометкой «отписано в Steam»; удалить их можно командой «Удалить копию…»."
    }
    public static func unsubscribedCopiesRemoved(_ count: Int) -> String { "Steam подтвердил отписку: удалено копий: \(count)." }
    public static func unsubscribedCopyKeptOnDisplay(_ titles: [String]) -> String {
        "Steam подтвердил отписку от \(titles.prefix(3).map { "«\($0)»" }.joined(separator: ", "))\(titles.count > 3 ? " и ещё \(titles.count - 3)" : ""), но эти обои сейчас на дисплее, и снять их не удалось: копия оставлена с пометкой «отписано в Steam». Уберите обои с дисплея и удалите её командой «Удалить копию…»."
    }

    /// What the library waits for, in the words of the tile.
    public static func downloadState(_ job: DownloadJob) -> String {
        switch job.state {
        case .pendingSubscribe: return "ждёт подписки в Steam"
        case .waiting: return job.reasonCode == DownloadJob.reasonRow ? "запись Wallpaper Engine в Steam не установлена" : "ждёт Steam"
        case .downloading: return "Steam скачивает"
        case .importing: return "Импорт"
        case .done: return "загружено"
        case .cancelled: return "загрузка отменена"
        case .failed:
            if job.reasonCode == DownloadJob.reasonAccessDenied { return DownloadJob.accessDeniedText }
            let text = DisplayText.clean(job.reasonText ?? job.reasonCode ?? "", limit: 80)
            return text.isEmpty ? "Steam не загрузил" : "Steam: \(text)"
        }
    }

    // The tab «Мастерская».
    public static let workshopSearchPlaceholder = "Поиск в Мастерской"
    public static let workshopExactPhrase = "Точная фраза"
    /// 1.1.1 touch-up: no counts on the button (the owner's word); a filter in force tints it and
    /// is said in its tip.
    public static func workshopFiltersButton(filtered: Bool) -> String { "Фильтры" }
    public static func filtersButtonTip(filtering: Bool) -> String { filtering ? "Фильтры: часть обоев скрыта" : "Фильтры" }
    public static let workshopResetFilters = "Сбросить фильтры"
    public static let filterShowOnly = "Показать только"
    public static let filterType = "Тип"
    public static let filterCategory = "Обои / Пресет"
    public static let filterRating = "Возрастной рейтинг"
    // 1.1.1 touch-up: the words of Wallpaper Engine's Russian filter panel.
    public static let filterResolution = "Разрешение экрана"
    public static let filterTags = "Жанр"
    /// «Реагирующие на звук» of «Показать только» (the tag itself is «Реагирует на звук»).
    public static let filterAudioResponsive = "Реагирующие на звук"
    public static let filterSectionOpenTip = "Свернуть"
    public static let filterSectionClosedTip = "Развернуть"
    public static let workshopFilterAll = "Все"
    public static let workshopFilterNone = "Ничего"
    public static let resolutionWide = "Широкий экран"
    public static let resolutionUltrawide = "Широкий экран «Ультра»"
    public static let resolutionDual = "Два монитора"
    public static let resolutionTriple = "Три монитора"
    public static let resolutionPortrait = "Портретная ориентация экрана"
    public static let resolutionOther = "Другое"
    /// A tag of the Workshop in the words of Wallpaper Engine's Russian interface; a tag it has
    /// no word for is shown as it is.
    public static func workshopTag(_ tag: String) -> String {
        switch tag {
        case "Approved": return "Рекомендованные"
        case "Audio responsive": return "Реагирует на звук"
        case "Customizable": return "Настраиваемые"
        case "Scene": return "Сцена"
        case "Video": return "Видео"
        case "Web": return "Веб"
        case "Application": return "Приложение"
        case "Wallpaper": return "Обои"
        case "Preset": return "Пресет"
        case "Everyone": return "Для всех"
        case "Questionable": return "12+ (сомнительное содержание)"
        case "Mature": return "18+ (для взрослых)"
        case "Abstract": return "Абстракция"
        case "Animal": return "Животные"
        case "Anime": return "Аниме"
        case "CGI": return "Комп. графика"
        case "Cartoon": return "Мультфильм"
        case "Cyberpunk": return "Киберпанк"
        case "Fantasy": return "Фантастика"
        case "Game": return "Игра"
        case "Girls": return "Девушки"
        case "Guys": return "Парни"
        case "Landscape": return "Пейзаж"
        case "MMD": return "MikuMikuDance (анимация)"
        case "Medieval": return "Средневековье"
        case "Memes": return "Мемы"
        case "Music": return "Музыка"
        case "Nature": return "Природа"
        case "Pixel art": return "Пиксель-арт"
        case "Relaxing": return "Расслабляющий"
        case "Retro": return "Ретро"
        case "Sci-Fi": return "Научная фантастика"
        case "Sports": return "Спорт"
        case "Technology": return "Технологии"
        case "Television": return "Телевидение"
        case "Vehicle": return "Транспорт"
        case "Unspecified": return "Неопределенный жанр"
        case "Standard Definition": return "Стандартное разрешение"
        case "1920 x 1080": return "1920 x 1080 - Full HD"
        case "3840 x 2160": return "3840 x 2160 - 4K"
        case "Ultrawide Standard Definition": return "Ультраширокий стандарт"
        case "Dual Standard Definition": return "Двойной стандарт"
        case "Triple Standard Definition": return "Тройной стандарт"
        case "Portrait Standard Definition": return "Портретный стандарт"
        case "Dynamic resolution": return "Динамическое разрешение"
        case "Other resolution": return "Другое разрешение"
        default:
            for prefix in ["Ultrawide ", "Dual ", "Triple ", "Portrait "] where tag.hasPrefix(prefix) { return String(tag.dropFirst(prefix.count)) }
            return tag
        }
    }
    public static func workshopSortEntry(_ entry: WorkshopSort.MenuEntry) -> String {
        entry.sort == nil ? "\(entry.title) — \(WorkshopSort.steamOnlyText)" : entry.title
    }
    public static func workshopSortSteamOnly(_ title: String) -> String { "Порядок «\(title)» есть \(WorkshopSort.steamOnlyText): общедоступные страницы Мастерской его не отдают." }
    public static let workshopGridLoading = "Загружаю страницу Мастерской…"
    public static func workshopGridFailed(_ why: String) -> String { "Страницу Мастерской показать не удалось: \(why)" }
    public static func workshopFailure(_ text: String, detail: String) -> String {
        let shown = DisplayText.clean(detail, limit: 200)
        return shown.isEmpty ? text : "\(text) (\(shown))"
    }
    public static let buttonWorkshopReload = "Перезагрузка"
    public static let buttonShowSteamPages = "Показать страницы Steam здесь"
    public static let buttonBackToGrid = "Вернуться к сетке"
    public static func workshopCount(_ count: Int, page: Int, pages: Int) -> String { "Найдено: \(count) · страница \(page) из \(pages)" }
    public static let pagerGap = "…"
    public static let pagerPrompt = "Номер страницы"
    public static let pagerPrevious = "Предыдущая страница"
    public static let pagerNext = "Следующая страница"
    public static func pagerBad(_ typed: String) -> String { "«\(DisplayText.clean(typed, limit: 20))» — не номер страницы." }
    public static let workshopNothingSelected = "Не выбрано ни одной плитки Мастерской."
    public static let workshopDetailsLoading = "Загружаю страницу обоев…"
    public static let workshopDetailsFromAPI = "Страница обоев не прочитана; показано то, что отдал открытый API Steam (без описания страницы, картинок и требуемых обоев)."
    public static let workshopInstalled = "установлено"
    public static let workshopSubscribeTip = "Обои встают в ожидание подписки, и клиент Steam показывает их страницу: нажмите там «Подписаться», Steam загрузит их сам."
    public static let workshopMarkFavourite = "в избранном"
    public static let workshopNoSelection = "Выберите плитку, чтобы увидеть описание."
    public static func workshopSelectionCount(_ count: Int) -> String { "Выбрано: \(count)" }
    public static func workshopStars(_ stars: Int?, count: Int64?) -> String {
        guard let stars else { return "Оценок пока мало" }
        let filled = min(max(stars, 0), 5)
        let text = String(repeating: "★", count: filled) + String(repeating: "☆", count: 5 - filled)
        return count.map { "\(text) (\(number($0)))" } ?? text
    }
    public static func number(_ value: Int64) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.groupingSeparator = " "
        formatter.usesGroupingSeparator = true
        return formatter.string(from: NSNumber(value: value)) ?? "\(value)"
    }
    public static func workshopSubscribers(_ count: Int64) -> String { "Подписчиков: \(number(count))" }
    public static func workshopDates(created: Int64?, updated: Int64?) -> String? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        var parts: [String] = []
        if let created { parts.append("Добавлено: " + formatter.string(from: Date(timeIntervalSince1970: TimeInterval(created)))) }
        if let updated, updated != created { parts.append("обновлено: " + formatter.string(from: Date(timeIntervalSince1970: TimeInterval(updated)))) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
    public static func workshopAuthor(_ name: String) -> String { "Автор: \(name)" }
    public static func workshopRequires(_ title: String, id: String) -> String { "Нужны обои: «\(title.isEmpty ? id : title)» (Steam предложит подписаться и на них)" }
    public static func workshopStepTitle(_ step: WorkshopTile.Step) -> String {
        switch step {
        case .subscribe: return "Подписаться"
        case .cancelDownload: return "Отменить загрузку"
        case .unsubscribe: return "Отписаться…"
        }
    }
    public static let buttonComment = "Комментировать"
    public static let buttonRateInSteam = "Оценить в Steam…"
    /// 1.1.0: the heart is a symbol (heart / heart.fill), not a character of the label.
    public static func buttonHeart(_ on: Bool) -> String { heartLabel(on) }
    public static let heartTip = "Избранное этой программы: хранится в её библиотеке, в Steam ничего не меняется."
    public static let steamOnlyTip = "Комментарии и оценки ставятся на странице обоев в клиенте Steam."
    public static let steamItemPageOpened = "Клиент Steam показывает страницу обоев."
    public static let waitingHeading = "Ждут подписки в Steam"
    public static let buttonOpenInSteam = "Открыть в Steam"
    public static let buttonCancelDownload = "Отменить"
    public static func subscribeFailed(_ why: String) -> String { "Подписку записать не удалось: \(why)" }
    public static func subscribeAlreadyHere(count: Int) -> String { count == 1 ? "Эти обои уже в библиотеке." : "Эти обои уже в библиотеке (\(count))." }
    /// «Подписаться» after «Отписаться», before the Steam client dropped the file.
    public static func subscriptionKept(count: Int) -> String {
        count == 1 ? "Подписка остаётся: отписка отменена, копия из библиотеки не уйдёт. В Steam ничего нажимать не нужно."
            : "Подписки остаются (\(count)): отписка отменена, копии из библиотеки не уйдут. В Steam ничего нажимать не нужно."
    }
    public static func subscribeAsked(_ title: String, opened: Bool, pageWanted: Bool) -> String {
        if !pageWanted { return "«\(title)» ждёт подписки в Steam: подпишитесь на эти обои в клиенте Steam, и он загрузит их сам." }
        return opened ? "Клиент Steam показывает страницу «\(title)»: нажмите там «Подписаться». Steam загрузит обои сам, и они появятся в библиотеке."
            : "«\(title)» ждёт подписки, но страницу в Steam открыть не удалось: система не нашла программу для адресов steam://. Запустите Steam и откройте страницу из списка «Ждут подписки в Steam»."
    }
    public static func subscribeQueued(_ count: Int, here: Int) -> String {
        "Ждут подписки в Steam: \(count)\(here > 0 ? " (уже в библиотеке: \(here))" : ""). Откройте страницу каждой из списка «Ждут подписки в Steam» и нажмите там «Подписаться»."
    }
    public static let downloadCancelled = "Загрузку больше не ждём. То, что клиент Steam уже качает, он докачает сам."
    public static func unsubscribeTitle(_ title: String) -> String { "Отписаться от «\(title)»?" }
    public static let unsubscribeButton = "Отписаться"
    public static func unsubscribeText(dependents: [String], hasCopy: Bool, gone: Bool, rowInstalled: Bool) -> String {
        var text = "Клиент Steam покажет страницу этих обоев: подписку снимает ваша кнопка «Отписаться» там."
        if hasCopy {
            text += rowInstalled ? " Копия в библиотеке этой программы будет удалена, когда Steam уберёт обои из списка подписок."
                : " Копия в библиотеке этой программы будет удалена сразу."
        }
        text += " Обои уйдут с дисплеев и из плейлистов; ваши настройки и отметка «избранное» сохранятся."
        if !dependents.isEmpty {
            text += " От них зависят пресеты: \(dependents.prefix(5).map { "«\($0)»" }.joined(separator: ", "))\(dependents.count > 5 ? " и ещё \(dependents.count - 5)" : ""); без этих обоев они не покажутся."
        }
        if gone { text += " Эти обои удалены из Мастерской или скрыты: загрузить их снова будет нельзя." }
        return text
    }
    public static func unsubscribeFailed(_ why: String) -> String { "Отписку записать не удалось: \(why)" }
    /// What «Отписаться» did, or will do, to the copy in the library.
    public enum UnsubscribedCopy: Sendable, Equatable {
        /// The library holds no copy: nothing is said about one.
        case none
        case removed
        /// It goes when the Steam client drops the file from the subscriptions.
        case goesWithSteam
        /// A display still shows the wallpaper and the agent did not take it off: the copy stays.
        /// `goesWithSteam`: the row is installed, so the copy goes when the client drops the file
        /// (once no display shows it); otherwise only «Удалить копию…» removes it.
        case keptOnDisplay(goesWithSteam: Bool)
    }

    public static func unsubscribed(_ title: String, copy: UnsubscribedCopy, playlists: Int, displays: Int, opened: Bool, oneClick: Bool = false) -> String {
        var text = oneClick ? "Подписка на «\(title)» отменена в Steam."
            : opened ? "Клиент Steam показывает страницу «\(title)»: нажмите там «Отписаться»."
            : "«\(title)» отмечены как отписываемые, но страницу в Steam открыть не удалось: откройте её в Steam сами и нажмите «Отписаться»."
        switch copy {
        case .none: break
        case .removed: text += " Копия удалена."
        case .goesWithSteam: text += " Копия уйдёт, когда Steam уберёт обои из подписок."
        case .keptOnDisplay(let goesWithSteam):
            text += " Эти обои сейчас на дисплее, и снять их не удалось, поэтому копия не удалена: уберите обои с дисплея («Убрать обои»)"
            text += goesWithSteam ? ", и копия уйдёт, когда Steam уберёт обои из подписок." : " и удалите копию командой «Удалить копию…»."
        }
        if displays > 0 { text += " Обои сняты с дисплеев: \(displays)." }
        if playlists > 0 { text += " Убраны из плейлистов: \(playlists)." }
        return text
    }
    public static func workshopFilterNotSaved(_ why: String) -> String { "Фильтры Мастерской не сохранены: \(why)" }
    public static let ageQuestionTitle = "Сколько вам лет?"
    public static let ageQuestionText = "Обои с рейтингом 12+ и 18+ показываются только взрослым. Укажите дату рождения: сама дата не сохраняется, запоминается только ответ."
    public static let ageQuestionButton = "Продолжить"
    public static let ageDateInvalid = "Такой даты рождения нет."
    public static let ageTooYoung = "Обои с рейтингом 12+ и 18+ показываются только с 18 лет: фильтр не изменён."
    // MARK: - Increment 11, round 2: the window and the settings as Wallpaper Engine

    // «Установлено»: the filter column, the orders, pages and tile sizes.
    public static let filtersButton = "Фильтры"
    public static func installedFiltersCounted(shown: Int, total: Int) -> String { "Фильтры (\(shown) из \(total))" }
    public static let filterMyFavourites = "Избранные"
    public static let filterSource = "Источник"
    public static let filterPresence = "Загруженные / Не загруженные"
    public static let filterResetButton = "Сбросить фильтры"
    /// A box of the filter column of «Установлено», in Wallpaper Engine's words.
    public static func installedTag(_ tag: String, group: String) -> String {
        switch (group, tag) {
        case ("sourcetags", "Official"): return "Официальный"
        case ("sourcetags", "Workshop"): return "Мастерская"
        case ("sourcetags", "Local"): return "Мои обои"
        case ("presencetags", "Downloaded"): return "Загруженные"
        case ("presencetags", "Missing"): return "Не загруженные"
        case ("ratingtags", "Everyone"): return "0+ (для всех возрастов)"
        case ("ratingtags", "Questionable"): return "12+ (с ограничениями)"
        case ("ratingtags", "Mature"): return "18+ (для взрослых)"
        default: return workshopTag(tag)
        }
    }
    /// The six orders of «Установлено».
    public static func installedSortName(_ sort: String) -> String {
        switch sort {
        case "name": return "Имя"
        case "rating": return "Рейтинг"
        case "favorite": return "Избранное"
        case "filesize": return "Размер файла"
        case "subscriptiondate": return "Дата подписки"
        case "updatedate": return "Последнее обновление"
        default: return sort
        }
    }
    public static let installedRatingUnknown = "Рейтинг Мастерской пока не известен ни для одних обоев: порядок появится, когда сведения будут получены."
    public static let installedDirectionTip = "Направление сортировки: ▲ — по возрастанию (для имени от А до Я, для остальных сначала большие и новые), ▼ — наоборот."
    public static func installedFilterNotSaved(_ why: String) -> String { "Фильтры вкладки «Установлено» не сохранены: \(why)" }
    public static let viewMenu = "Вид"
    public static func tileSizeName(_ size: String) -> String {
        switch size {
        case "small": return "Маленькие значки"
        case "large": return "Большие значки"
        default: return "Средние значки"
        }
    }
    public static func perPageName(_ count: Int) -> String { "\(count) на страницу" }
    public static func installedPageLine(shown: Int, filtered: Int, page: Int, pages: Int) -> String {
        pages > 1 ? "Показано: \(shown) из \(filtered) · страница \(page) из \(pages)" : "Показано: \(shown)"
    }
    public static let tileInPlaylistTip = "Отметить: отмеченные обои кладутся в плейлист кнопкой «В плейлист»"
    public static let markApproved = "Рекомендованные"
    /// 1.1.1 touch-up: the red mark of a wallpaper its author removed from the Workshop.
    public static let markGone = "Автор удалил эти обои из Мастерской: они остались только здесь, на этом Mac"
    public static let detailsGone = "Удалено автором из Мастерской — копия только на этом Mac"
    public static let markPortrait = "Портретная ориентация"
    public static let markFavourite = "Избранное"
    public static let addToPlaylistMenu = "Добавить в плейлист"
    public static let removeFromPlaylistMenu = "Удалить из плейлиста"

    // The playlist strip of the bottom bar.
    public static let stripWord = "Плейлист"
    public static func stripTitle(count: Int, name: String) -> String {
        var text = name.isEmpty ? "Плейлист" : "Плейлист «\(name)»"
        if count > 0 { text += " — (\(count))" }
        return text
    }
    public static let stripLoad = "Загрузить"
    public static let stripSave = "Сохранить"
    public static let stripConfigure = "Настроить"
    public static let stripAddWallpaper = "Добавить обои"
    public static let stripRemoveWallpaper = "Удалить обои"
    public static let stripClear = "Очистить"
    public static let stripLoadTitle = "Открыть плейлист"
    public static let stripLoadNone = "Сохранённых плейлистов нет"
    public static let stripDeleteMenu = "Удалить"
    public static let stripSaveTitle = "Сохранить плейлист"
    public static let stripSaveNote = "Если плейлист с тем же именем уже существует, он будет перезаписан."
    public static let stripSaveNeedsTwo = "Сохранить можно плейлист из двух и более обоев."
    public static let stripTooMany = "Слишком много обоев в плейлисте для отображения."
    public static let stripEmptyHint = "Отметьте обои квадратиком и выберите «В плейлист» → «Плейлист монитора» или нажмите «Добавить обои», чтобы собрать плейлист этого монитора."
    public static let stripNotPlaying = "Сейчас на мониторе обои вне плейлиста; плейлист продолжится после щелчка по его миниатюре или любого изменения."
    public static let stripNeedsPlaylistModes = "Эта версия программы обоев не знает режимов «При входе в систему», «Время суток», «День недели» и переключателей плейлиста: выберите «По таймеру» или «Никогда»."
    public static let stripNeedsDisplay = "Плейлист принадлежит монитору, а ни один монитор сейчас не известен: запустите обои."
    public static let stripNothingChosen = "Выберите в сетке загруженные обои."
    public static let stripSentLater = "Обои сейчас не запущены: плейлист сохранён и начнётся, когда они запустятся."
    public static let stripNothingToPlay = "В плейлисте нет загруженных обоев, которые можно показать: монитору ничего не передано."
    public static func stripSkippedMissing(_ count: Int) -> String { "Не загружено и пропущено: \(count)." }
    public static func stripOverLimit(_ count: Int) -> String { "Сверх предела программы обоев и пропущено: \(count)." }
    public static func stripPlaysFrom(_ title: String, _ display: String) -> String { "Плейлист идёт с обоев «\(title)» (\(display))." }
    public static func stripAdded(_ added: Int, alreadyThere: Int, overLimit: Int, weekday: Bool) -> String {
        var parts = [added > 0 ? "В плейлист добавлено: \(added)." : "В плейлист ничего не добавлено."]
        if alreadyThere > 0 { parts.append("Уже в плейлисте: \(alreadyThere).") }
        if overLimit > 0 {
            parts.append(weekday ? "В режиме «День недели» в плейлисте не больше 7 обоев; не добавлено: \(overLimit)."
                : "В плейлисте не больше 1000 обоев; не добавлено: \(overLimit).")
        }
        return parts.joined(separator: " ")
    }
    public static func stripRemoved(_ count: Int) -> String { count > 0 ? "Из плейлиста убрано: \(count)." : "Этих обоев в плейлисте нет." }
    public static let stripEntryRemoved = "Обои убраны из плейлиста."
    public static func stripEntryMoved(place: Int) -> String { "Обои переставлены на место \(place)." }
    public static func stripCleared(_ count: Int) -> String { count > 0 ? "Плейлист монитора очищен (\(count)). Сохранённые плейлисты не тронуты." : "Плейлист монитора и так пуст." }
    public static func stripLoaded(_ name: String, count: Int) -> String { "Плейлист «\(name)» загружен: \(count)." }
    public static func stripSaved(_ name: String, replaced: Bool) -> String {
        replaced ? "Плейлист «\(name)» перезаписан." : "Плейлист сохранён под именем «\(name)»."
    }
    public static let stripConfigured = "Настройки плейлиста сохранены."
    public static func stripSavedDeleted(_ name: String) -> String { "Сохранённый плейлист «\(name)» удалён. Плейлисты мониторов не тронуты." }
    public static func stripDeleteQuestion(_ name: String) -> String { "Удалить сохранённый плейлист «\(name)»?" }
    public static let stripDeleteText = "Удаляется только сохранённая копия. Плейлист монитора, загруженный из неё, остаётся."
    public static func stripPresetChosen(_ name: String) -> String { "Для этого места в плейлисте выбран пресет «\(name)»." }
    public static let stripPresetRemoved = "Пресет с этого места в плейлисте снят: обои идут с сохранёнными настройками."
    public static let stripDayEndSet = "Граница времени суток задана."
    public static let stripDayEndRemoved = "Граница времени суток убрана."
    public static let stripEntryReplaced = "Обои на этом месте плейлиста заменены выбранными."
    public static let stripMenuReplace = "Заменить подборкой"
    public static let stripMenuChoosePreset = "Выбрать пресет"
    public static let stripMenuRemovePreset = "Удалить пресет"
    public static let stripMenuNoPresets = "У этих обоев нет сохранённых пресетов"
    public static let stripMenuDayEnd = "Задать конец отрезка…"
    public static let stripMenuRemoveDayEnd = "Удалить границу"
    public static let stripDayEndQuestion = "До какого времени идут эти обои (ЧЧ:ММ)"
    public static let stripDayEndInvalid = "Время записывается как ЧЧ:ММ, от 00:05 до 23:55."
    public static let stripMenuMoveLeft = "Сдвинуть влево"
    public static let stripMenuMoveRight = "Сдвинуть вправо"
    public static let stripRemoveTip = "Убрать из плейлиста"
    public static func stripThumbTip(_ title: String, preset: String?, caption: String?, present: Bool) -> String {
        var lines = [title]
        if let caption { lines.append(caption) }
        if let preset { lines.append("Пресет: \(preset)") }
        if !present { lines.append("Не загружено: в плейлисте пропускается.") }
        return lines.joined(separator: "\n")
    }
    /// «08:00–12:00».
    public static func dayTimeSpan(startMinute: Int, endMinute: Int) -> String {
        func clock(_ minute: Int) -> String { String(format: "%02d:%02d", (minute / 60) % 24, minute % 60) }
        return clock(startMinute) + "–" + (endMinute >= 1440 ? "24:00" : clock(endMinute))
    }
    /// Under a thumbnail in «Время суток» and «День недели»: the entry is not played.
    public static let stripCaptionSkipped = "пропускается"
    public static let weekdayShort = ["Пн", "Вт", "Ср", "Чт", "Пт", "Сб", "Вс"]
    /// «Пн–Ср», or «Чт» for one day.
    public static func weekdaySpan(_ days: ClosedRange<Int>) -> String {
        func name(_ day: Int) -> String { weekdayShort[min(max(day, 0), 6)] }
        return days.lowerBound == days.upperBound ? name(days.lowerBound) : name(days.lowerBound) + "–" + name(days.upperBound)
    }
    /// Wallpaper Engine's five ways of «Сменить обои».
    public static func stripModeName(_ mode: PlaylistOptions.Mode) -> String {
        switch mode {
        case .logon: return "При входе в систему"
        case .timer: return "По таймеру"
        case .daytime: return "Время суток"
        case .weekday: return "День недели"
        case .manual: return "Никогда"
        case .daily: return "В заданное время"
        }
    }
    public static func stripOrderName(_ order: PlaylistOptions.Order) -> String { order == .shuffle ? "Случайно" : "По порядку" }
    /// «По таймеру: 1 ч · случайно».
    public static func stripModeLine(_ options: PlaylistOptions) -> String {
        var text = stripModeName(options.mode)
        if options.mode == .timer {
            let minutes = max(1, options.intervalSeconds / 60)
            let hours = minutes / 60, rest = minutes % 60
            text += ": " + (hours > 0 ? "\(hours) ч" + (rest > 0 ? " \(rest) мин" : "") : (options.intervalSeconds < 60 ? "\(options.intervalSeconds) с" : "\(rest) мин"))
        }
        if options.mode == .daily, !options.times.isEmpty { text += ": " + options.times.joined(separator: ", ") }
        if [.timer, .logon, .manual, .daily].contains(options.mode) { text += " · " + stripOrderName(options.order).lowercased() }
        return text
    }
    public static let stripSettingsTitle = "Настройка плейлиста"
    public static let stripSettingsMode = "Сменить обои"
    public static let stripSettingsHours = "Часы"
    public static let stripSettingsMinutes = "Минуты"
    public static let stripSettingsOrder = "Порядок"
    public static let stripSettingsTransition = "Отображать переход обоев"
    public static let stripSettingsTransitionTime = "Время перехода, мс"
    public static let stripSettingsVideoEnd = "Смена обоев по окончании видео"
    public static let stripSettingsWhilePaused = "Разрешить смену обоев во время паузы"
    public static let stripSettingsBeginFirst = "Всегда начинать с первых обоев"
    public static let stripSettingsIntro = "Первые обои в списке воспроизводятся только при запуске"
    public static let stripSettingsDaytimeNote = "Сутки делятся между обоями поровну; границу отрезка задаёт меню миниатюры."
    public static let stripSettingsWeekdayNote = "Неделя делится между обоями по порядку, начиная с понедельника; обоев не больше семи."
    public static func stripWeekdayQuestion(_ count: Int) -> String { "В режиме «День недели» в плейлисте не больше 7 обоев, а сейчас их \(count)." }
    public static let stripWeekdayText = "Оставить первые семь и убрать остальные из плейлиста монитора?"
    public static let stripWeekdayButton = "Оставить семь"
    public static let stripSettingsTimerRange = "Интервал таймера: от 1 минуты до 24 часов."

    // «Настройки»: the window with its three tabs.
    public static let settingsPerformance = "Производительность"
    public static let settingsPlaybackHeading = "Воспроизведение"
    public static let settingsQualityHeading = "Качество"
    public static let settingsStartupHeading = "Автоматический запуск"
    public static let settingsSoundHeading = "Звук"
    public static let settingsMouseHeading = "Мышь"
    public static let settingsAudioResponse = "Реакция на звук"
    public static let settingsStopWhileOpen = "Пока открыто это окно, «Остановить (освободить память)» действует как пауза: обои не выгружаются."
    public static let settingsQualityReloads = "Смена качества загружает сцену заново. Сглаживание, тени, лучи и отражения действуют в сценах, где они есть."
    public static let settingsScreensaverButton = "Настроить заставку…"
    public static let settingsRulesButton = "Все правила…"
    public static func settingsScreensaverLine(_ status: ScreensaverStatus?) -> String {
        guard let status, let enabled = status.enabled else { return "Заставка: состояние не известно." }
        guard enabled else { return "Заставка выключена." }
        return "Заставка включена: через \(status.idleMinutes ?? 10) мин бездействия."
    }
    public static func qualityPresetName(_ preset: QualityPreset) -> String {
        switch preset {
        case .low: return "Низкое"
        case .medium: return "Среднее"
        case .high: return "Высокое"
        case .ultra: return "Ультра"
        }
    }
    public static func qualityPresetApplied(_ preset: QualityPreset) -> String { "Качество «\(qualityPresetName(preset))» применено." }
    public static func settingLabel(_ setting: EngineSetting) -> String {
        switch setting {
        case .whenFocused: return "Другое приложение выбрано:"
        case .whenCovered: return "Другое приложение развёрнуто:"
        case .whenFullscreen: return "Другое приложение в полный экран:"
        case .whenOtherAudio: return "Другое приложение проигрывает аудио:"
        case .whenDisplayAsleep: return "Монитор в спящем режиме:"
        case .onBattery: return "Ноутбук от батареи:"
        case .lowPowerMode: return "Режим энергосбережения:"
        case .fps: return "Кадров/сек.:"
        case .msaa: return "Полноэкранное сглаживание:"
        case .postprocessing: return "Пост-обработка:"
        case .textureResolution: return "Разрешение текстуры:"
        case .shadows: return "Тени:"
        case .volumetrics: return "Объемные лучи:"
        case .reflection: return "Отражения:"
        case .sceneScale: return "Масштаб сцен:"
        case .safeMode: return "Защита от сбоев:"
        case .audioOutput: return "Вывод звука:"
        case .audioGain: return "Громкость записи:"
        case .audioThreshold: return "Порог записи:"
        case .clicks: return "Клики по рабочему столу:"
        }
    }
    /// One word of a list of «Настройки», as Wallpaper Engine writes it.
    public static func settingChoice(_ setting: EngineSetting, _ value: String) -> String {
        switch (setting, value) {
        case (_, "run"), (_, "keep"): return "Продолжать работу"
        case (_, "mute"): return "Заглушить"
        case (_, "pause"): return "Пауза"
        case (_, "pause-picture"): return "Пауза изображения (звук продолжается)"
        case (_, "stop"): return "Остановить (освободить память)"
        case (.msaa, "none"): return "Нет"
        case (.msaa, _): return "MSAA " + value
        case (.textureResolution, "full"): return "Высокое качество"
        case (.textureResolution, "half"): return "Высокая производительность"
        case (_, "disabled"): return "Выключено"
        case (_, "enabled"): return "Включено"
        case (_, "low"): return "Низкое"
        case (_, "medium"): return "Среднее"
        case (_, "high"): return "Высокое"
        case (_, "ultra"): return "Ультра"
        default: return value
        }
    }
    public static func settingValue(_ setting: EngineSetting, _ value: PropertyValue) -> String {
        switch value {
        case .string(let text): return settingChoice(setting, text)
        case .bool(let flag): return flag ? valueYes : valueNo
        case .number(let number):
            switch setting {
            case .fps: return "\(Int(number.rounded()))"
            case .sceneScale: return "\(Int((number * 100).rounded())) %"
            case .audioThreshold: return decimal(number, digits: 1)
            default: return "\(Int(number.rounded()))"
            }
        }
    }
    /// What a value means on this Mac, or Wallpaper Engine's warning about it.
    public static func settingNote(_ setting: EngineSetting, _ value: PropertyValue) -> (text: String, isWarning: Bool)? {
        switch (setting, value) {
        case (.fps, .number(let number)) where number > 60: return ("Очень высокое значение кадров/сек. заметно нагружает этот Mac!", true)
        case (.fps, .number(let number)) where number > 30: return ("Высокое значение кадров/сек. может замедлить этот Mac!", true)
        case (.msaa, .string("x8")): return ("MSAA x8 рекомендуется только для мощных видеокарт.", true)
        case (.postprocessing, .string("ultra")): return ("Режим «Ультра» добавляет HDR-эффект Bloom и нагружает видеокарту сильнее.", true)
        case (.textureResolution, _): return ("На Mac это доля пикселей, с которой рисуются сцены: «Высокая производительность» — половина. Сами текстуры не уменьшаются.", false)
        case (.whenCovered, _): return ("На Mac: рабочий стол закрыт окнами или показан другой Space.", false)
        case (.lowPowerMode, _): return ("Режим энергосбережения macOS.", false)
        case (.audioGain, _): return ("50 — без изменений, 100 — вдвое громче, 0 — тишина.", false)
        default: return nil
        }
    }
    public static func settingChanged(_ setting: EngineSetting, _ value: PropertyValue) -> String {
        let label = settingLabel(setting)
        return "«\(label.hasSuffix(":") ? String(label.dropLast()) : label)»: \(settingValue(setting, value))."
    }
    public static func settingRefused(_ setting: EngineSetting) -> String {
        let label = settingLabel(setting)
        return "Значение настройки «\(label.hasSuffix(":") ? String(label.dropLast()) : label)» не подходит; ничего не изменено."
    }
    public static func settingNotInAgent(_ setting: EngineSetting) -> String {
        let label = settingLabel(setting)
        return "Эта версия программы обоев не знает настройки «\(label.hasSuffix(":") ? String(label.dropLast()) : label)»; ничего не изменено."
    }
    public static func settingsRestored(_ count: Int) -> String { "Настройки возвращены к значениям, с которыми окно открылось (\(count))." }
    public static let settingsNothingToRestore = "Настройки не менялись."
    public static let settingsCancelTip = "Вернуть значения, с которыми окно «Настройки» открылось, и закрыть его."
    public static let settingsStopEngine = "Остановить обои"

    // «Мониторы» as an overlay; Windows' «stop» and «play».
    public static let monitorsOverlayClose = "▲ Мониторы"
    public static let monitorsChangeWallpaper = "Сменить обои"
    public static let monitorsRemoveWallpaper = "Удалить обои"
    public static let monitorsRemoveTip = "Снимает обои и плейлист с выбранного монитора. Сохранённые плейлисты и сами обои не удаляются."
    public static let buttonStopPlayback = "Стоп"
    public static let buttonPlay = "Играть"
    public static let donePlaybackStopped = "Воспроизведение остановлено: обои выгружены и остаются выбранными."
    public static let donePlaybackStarted = "Воспроизведение продолжено."
    public static let stopPlayNotInAgent = "Эта версия программы обоев не умеет останавливать воспроизведение без снятия обоев."
    public static let stoppedState = "остановлено (обои выгружены)"

    // The dialog «Безопасный запуск».
    public static let safeStartTitle = "Безопасный запуск"
    public static func safeStartText(_ reason: String) -> String {
        "В прошлый раз обои завершились аварийно, поэтому сейчас они не показаны. Нажмите «ОК», чтобы вернуть последние обои, или «Отмена», чтобы остаться без обоев. Подробности: \(reason)"
    }
    public static let safeStartProtect = "Защита от сбоев"
    public static let safeStartRestored = "Последние обои возвращены."
    public static let safeStartDeclined = "Обои не возвращены: выберите обои в сетке."
    public static let safeModeOn = "Защита от сбоев включена."
    public static let safeModeOff = "Защита от сбоев выключена: после сбоя обои будут показаны сразу."
    public static func safeModeNotChanged(_ why: String) -> String { "«Защита от сбоев» не изменена: \(why)" }

    // «Открыть обои ▾».
    public static let openWallpaperButton = "Открыть обои"
    public static let openOfflineWallpaper = "Открыть оффлайн обои (анимированные)"
    public static let openOfflinePanelMessage = "Выберите файлы видео или папки обоев: они будут добавлены в «Мои обои», и первые показаны на выбранном мониторе."

    // Details and properties.
    public static let ownRowsGroup = "Дополнительно (Mac)"
    public static let volumeOffInSettings = "Звук отключен в общих настройках"
    public static func filterNumbered(_ number: Int, _ name: String) -> String { "\(number) \(name)" }
    public static let groupCollapsedTip = "Щелчок раскрывает или сворачивает группу."

    // «Ваши пресеты»: «Применить ко всем» with a box per option, «Поделиться пресетом».
    public static let applyToAllTitle = "Применить ко всем обоям и установить значения по умолчанию"
    public static func applyToAllRow(_ label: String, _ value: String) -> String { "\(label) (\(value))" }
    public static let applyToAllScopeAll = "Обновить все обои и значения по умолчанию"
    public static func applyToAllScopeSelection(_ count: Int) -> String { "Обновить выбранные обои: (\(count))" }
    public static let applyToAllNothingTicked = "Не отмечено ни одной настройки: ничего не изменено."
    public static func sharedAppliedToAll(options: Int, changed: Int, total: Int, displays: Int, defaults: Bool) -> String {
        var text = "Настроек скопировано: \(options). Изменено обоев: \(changed) из \(total)."
        if defaults { text += " Они же стали значениями по умолчанию для новых обоев." }
        if displays > 0 { text += " На дисплеях применено сразу: \(displays)." }
        return text
    }
    public static let sharePresetTitle = "Поделиться пресетом"
    public static let sharePresetCopy = "Копировать"
    public static let sharePresetPaste = "Вставить"
    public static let sharePresetBase64 = "Base64"
    public static func sharePresetNotWritten(_ names: [String]) -> String {
        "В формате Wallpaper Engine нет строк для: " + names.map { "«\($0)»" }.joined(separator: ", ") + "; в текст они не попали."
    }
    public static let presetCopiedBase64 = "Пресет скопирован в буфер обмена (Base64, как в Wallpaper Engine)."
    public static func sharedPresetNotRead(_ why: String) -> String { "Текст пресета не прочитан: \(why)" }
    public static let sharedPresetEmpty = "В тексте нет ни одного значения, которое можно применить."
    public static func sharedPresetLabel(base64: Bool) -> String { base64 ? "Пресет из Base64" : "Пресет из JSON" }
    /// Why a pasted text is not a preset (LibraryKit's `WEPresetJSON.ReadError`), in Russian.
    public static func presetReadError(_ error: WEPresetJSON.ReadError) -> String {
        switch error {
        case .tooLarge(let size): return "текст слишком большой (\(size) байт; можно не больше \(WEPresetJSON.maximumBytes))"
        case .tooDeep: return "вложенность глубже \(WEPresetJSON.maximumDepth) уровней"
        case .notJSON: return "это не JSON и не Base64 с JSON"
        case .notAnObject: return "JSON не является объектом из имён и значений"
        case .tooManyValues(let count): return "слишком много значений (\(count); можно не больше \(WEPresetJSON.maximumProperties))"
        case .unknownVersion(let version): return "версия пресета \(DisplayText.clean(version, limit: 40)) неизвестна этой версии программы"
        case .wrongType(let field): return "у поля «\(DisplayText.clean(field, limit: 80))» неверный тип"
        case .optionRefused(let name): return "параметр «\(DisplayText.clean(name, limit: 80))» не принимает такое значение"
        }
    }

    /// Why one value of a pasted text was skipped. LibraryKit names the reasons in English; the
    /// ones it writes are said in Russian, and any other one as «значение не принято».
    public static func presetSkipReason(_ reason: String) -> String {
        let known: [(String, String)] = [
            ("a name must be 1 to 200 bytes", "имя должно занимать от 1 до 200 байт"),
            ("the value is not true, false, a number or a text", "значение не является переключателем, числом или текстом"),
            ("the options together are not valid", "параметры вместе недопустимы"),
            ("this version does not know the option", "эта версия программы не знает такого параметра"),
            ("rate must be 10 to 400 percent", "скорость должна быть от 10 до 400 %"),
            ("alignment is not one of 0, 2, 3, 4", "выравнивание должно быть одним из 0, 2, 3, 4"),
            ("wcc_v (image filter) is not the name of a colour table", "нет такого фильтра изображений"),
            ("wcc_amt (filter strength) must be 0 to 100", "интенсивность фильтра должна быть от 0 до 100"),
            ("alignmentz (zoom) must be 1 to 1000 percent", "масштаб должен быть от 1 до 1000 %"),
            ("the wallpaper declares no colour scheme (schemecolor)", "обои не объявляют цветовую схему"),
        ]
        if let found = known.first(where: { $0.0 == reason }) { return found.1 }
        if reason.hasPrefix("the text is longer than") { return "текст длиннее \(WEPresetJSON.maximumTextBytes) байт" }
        if reason.hasPrefix("alignment 4") || reason.hasPrefix("alignment 1") {
            return "это выравнивание пока не переносится: его значение на Windows ещё не проверено"
        }
        if reason.hasSuffix("is not a switch value") { return "значение не является переключателем" }
        if reason.hasSuffix("must be 0 to 100") { return "значение должно быть от 0 до 100" }
        if reason.hasPrefix("the wallpaper declares no property") { return "обои не объявляют такого свойства" }
        return "значение не принято"
    }

    public static func sharedPresetSkipped(_ skipped: [String]) -> String {
        "Пропущено: " + skipped.prefix(8).joined(separator: "; ") + (skipped.count > 8 ? " и ещё \(skipped.count - 8)." : ".")
    }
    public static func catalogueNotWritten(_ why: String) -> String { "Список для меню обоев (недавние обои, сохранённые плейлисты) не записан: \(why)" }
}

// MARK: - Increment 11, round 3: the rest of one to one (Рекомендации, related, updates, rules, hot keys, profiles, the wizard, the command line)

extension Text {
    // MARK: «Рекомендации»

    public static let tabExplore = "Рекомендации"
    public static let exploreAll = "Все"
    public static let exploreFollowedOnly = "Подписки"
    public static let exploreMore = "Больше"
    public static let exploreAddButton = "+"
    public static let exploreAddTip = "Создать новый запрос: ключевое слово, автор или коллекция"
    public static let exploreReloadTip = "Спросить ряды у Steam ещё раз"
    public static let exploreFollowTip = "Подписаться на список"
    public static let exploreUnfollowTip = "Отписаться от списка"
    public static let exploreLikeTip = "Нравится"
    public static let exploreDislikeTip = "Не нравится"
    public static let exploreRemoveTip = "Удалить"
    public static let exploreRowLoading = "Загрузка…"
    public static let exploreRowWaiting = "Ряд загрузится, когда появится на экране."
    public static let exploreEmpty = "Нет рядов. В «Подписках» показываются ряды, на которые вы подписались, и ваши собственные."
    public static let exploreNewRowTitle = "Создать новый запрос"
    public static let exploreCategoryLabel = "Категория:"
    public static let exploreSortLabel = "Сортировка:"
    public static let exploreValueLabel = "Ключевое слово, ID автора или коллекции:"
    public static let exploreNewRowCreate = "Создать"
    public static func exploreFollowed(_ on: Bool) -> String { on ? "Вы подписались на список." : "Вы отписались от списка." }
    public static func exploreRated(_ rating: ExploreState.Rating) -> String {
        switch rating {
        case .like: return "Ряд отмечен «Нравится»: он показывается раньше других."
        case .dislike: return "Ряд отмечен «Не нравится»: он показывается последним и затемнён."
        case .none: return "Оценка ряда снята."
        }
    }
    public static func exploreNotSaved(_ why: String) -> String { "Рекомендации не сохранены: \(why)" }
    public static func exploreNotRead(_ why: String) -> String { "Ряды рекомендаций не прочитаны: \(why)" }
    public static func exploreRowRemoved(_ title: String) -> String { "Ряд «\(DisplayText.clean(title, limit: 120))» удалён." }
    public static func exploreRowAdded(_ title: String) -> String { "Ряд «\(DisplayText.clean(title, limit: 120))» добавлен." }
    public static func exploreRowRefused(_ why: String) -> String { "Ряд не создан: \(why)" }
    /// Why LibraryKit refused a row of his own, in Russian (its words are English).
    public static func exploreRefusal(_ failure: LibraryFailure) -> String {
        let text = Text.failure(failure)
        let known: [(String, String)] = [
            ("an author is named by a public Steam id", "автор задаётся публичным Steam ID из 17 цифр"),
            ("a keyword", "ключевое слово должно содержать букву или цифру"),
            ("a collection", "коллекция задаётся её ID или адресом"),
            ("exists already", "такой ряд уже есть"),
            ("the same", "такой ряд уже есть"),
            ("at most", "своих рядов может быть не больше \(ExploreState.maximumCustomRows)"),
            ("order of a row", "эта сортировка не подходит для категории"),
            ("sort", "эта сортировка не подходит для категории"),
            ("larger than 64 KiB", "слишком много своих рядов и отметок"),
            ("no row of his own", "такого ряда нет"),
        ]
        return known.first { text.contains($0.0) }?.1 ?? text
    }
    public static func exploreMoreBanner(_ title: String) -> String { "Смотрим: \(DisplayText.clean(title, limit: 120))" }

    // MARK: Related wallpapers

    public static func collectionBanner(_ title: String) -> String { title.isEmpty ? "Смотрим коллекцию" : "Смотрим коллекцию «\(title)»" }
    public static let relatedCloseTip = "Закрыть и вернуться к Мастерской"
    public static let relatedSortLabel = "Сортировка:"
    public static let relatedOpenCollection = "Открыть коллекцию"
    public static func relatedHiddenByAge(_ count: Int) -> String { "Скрыто обоев 12+ и 18+: \(count) (возрастной рейтинг ещё не подтверждён)." }
    public static func relatedSortLimited(_ limit: Int) -> String { "У автора больше \(limit) работ: отсортированы первые \(limit)." }
    public static func collectionUnavailable(_ count: Int) -> String { "Недоступны в Мастерской (удалены или скрыты): \(count)." }
    public static func collectionNested(_ count: Int) -> String { "Вложенных коллекций: \(count); они здесь не открываются." }
    public static func collectionNotRead(_ count: Int) -> String { "Не прочитано файлов сверх \(WorkshopCollection.maximumItems): \(count)." }
    public static let collectionNotLoaded = "Коллекция ещё не загружена."
    public static let collectionEmpty = "В коллекции нет обоев, которые можно загрузить."
    public static func downloadAllAsked(title: String, count: Int, here: Int, opened: Bool, skippedBlocked: Int = 0) -> String {
        var text = "Коллекция «\(title)»: ждут подписки в Steam: \(count - here)"
        if here > 0 { text += ", уже в библиотеке: \(here)" }
        if skippedBlocked > 0 { text += ", не запрошены обои заблокированных авторов: \(skippedBlocked) (кнопка Steam «Подписаться на все» подпишет и их)" }
        text += opened ? ". Страница коллекции открыта в Steam: нажмите там «Подписаться на все», Steam скачает их сам."
            : ". Страницу коллекции в Steam открыть не удалось."
        return text
    }
    public static func blockFailed(_ why: String) -> String { "Список блокировки не изменён: \(why)" }
    public static func authorBlocked(_ name: String) -> String { "Автор «\(DisplayText.clean(name, limit: 80))» заблокирован: его обои скрыты за плиткой «Заблокированных обоев»." }
    public static func authorUnblocked(_ name: String) -> String { "Автор «\(DisplayText.clean(name, limit: 80))» разблокирован." }
    public static func authorWasNotBlocked(_ name: String) -> String { "Автор «\(DisplayText.clean(name, limit: 80))» не был заблокирован." }
    public static let blockListButton = "Заблокированные авторы…"
    public static let unblockButton = "Разблокировать"
    public static let showBlockedHide = "Скрыть заблокированные"
    /// The stub under the grid of «Мастерская» (a button: a click shows them dimmed).
    public static func blockedStub(count: Int) -> String { "Заблокированных обоев: \(count). Нажмите, чтобы увидеть их." }
    /// The count on a row of «Рекомендации» (a label: the row's «Больше» opens it in «Мастерская»,
    /// where the stub shows them).
    public static func exploreBlockedNote(count: Int) -> String { "Заблокированных обоев: \(count) (видны через «Больше»)" }

    // MARK: Updates and the subscriptions

    public static let updatesHeading = "Обновления Мастерской"
    public static let buttonCheckUpdates = "Проверить обновления"
    public static let checkboxAutomaticUpdates = "Обновлять автоматически"
    public static let automaticUpdatesTip = "Steam скачивает обновления сам; включено — новая копия сразу заменяет старую, выключено — ждёт кнопки «Обновить»."
    public static let buttonCheckSubscriptions = "Сверить подписки со Steam"
    public static let checkSubscriptionsTip = "Сравнить библиотеку со списком подписок Steam на этом Mac. Новые подписки ждут загрузки клиентом, отписанные помечаются, копии не удаляются без вашего решения."
    public static let buttonApplyUpdate = "Обновить"
    public static let automaticUpdatesOn = "Обновления Мастерской будут ставиться сами, как только Steam их скачает."
    public static let automaticUpdatesOff = "Обновления Мастерской ждут кнопки «Обновить» на плитке."
    public static let updatesAlreadyChecking = "Проверка обновлений уже идёт."
    public static func updatesCheckFailed(_ why: String) -> String { "Обновления не проверены: \(why)" }
    public static func updatesChecked(_ report: UpdateCheckReport) -> String {
        var parts: [String] = []
        parts.append(report.updateCount == 0 ? "Обновлений нет" : "Обоев с обновлением: \(report.updateCount)")
        parts.append("проверено обоев: \(report.present)")
        if report.clientHeld > 0 { parts.append("из них Steam хранит сам: \(report.clientHeld)") }
        if !report.gone.isEmpty { parts.append("удалены из Мастерской (копии сохранены): \(report.gone.count)") }
        var text = parts.joined(separator: ", ") + "."
        if let failure = report.failure { text += " Мастерская не ответила: \(DisplayText.clean(failure, limit: 300))" }
        return text
    }
    public static func updatesLastCheck(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return "Последняя проверка: \(formatter.string(from: date))"
    }
    public static let updatesNeverChecked = "Обновления ещё не проверялись."
    public static func updateNothingToApply(_ title: String) -> String { "У «\(DisplayText.clean(title, limit: 120))» нет обновления." }
    public static func updateFailed(_ title: String, _ why: String) -> String { "«\(title)» не обновлены: \(why)" }
    public static func updateApplied(_ title: String) -> String { "«\(title)» обновлены: новая копия Steam заменила старую, настройки сохранены." }
    public static func updateNotYetThere(_ title: String) -> String { "У Steam ещё нет новой копии «\(title)»: он скачает её сам." }
    public static func subscriptionsCheckFailed(_ why: String) -> String { "Подписки не сверены: \(why)" }
    public static func subscriptionsChecked(_ report: SubscriptionCheckReport) -> String {
        if let problem = report.problem { return "Подписки не сверены: \(DisplayText.clean(problem, limit: 300))" }
        var parts = ["Подписок в Steam: \(report.listed)"]
        if !report.added.isEmpty { parts.append("новых: \(report.added.count) (Steam скачает их сам)") }
        if !report.left.isEmpty { parts.append("отписано в Steam: \(report.left.count), копии сохранены") }
        if !report.awaitingConfirmation.isEmpty { parts.append("ждут второй проверки: \(report.awaitingConfirmation.count)") }
        if !report.noAccess.isEmpty { parts.append("нет доступа в Steam: \(report.noAccess.count)") }
        if !report.missing.isEmpty { parts.append("ещё не скачаны: \(report.missing.count)") }
        if !report.removedCopies.isEmpty { parts.append("удалено копий после вашего «Отписаться»: \(report.removedCopies.count)") }
        var text = parts.joined(separator: ", ") + "."
        if !report.unsubscribedWithCopy.isEmpty { text += " Копии отписанных обоев можно удалить через «Удалить копию…» на плитке." }
        return text
    }

    // MARK: Application rules

    public static let appRulesTitle = "Правила для приложений"
    public static let buttonAppRules = "Правила для приложений…"
    public static let appRuleAddButton = "Добавить правило"
    public static let appRuleEditButton = "Изменить"
    public static let appRuleRemoveButton = "Удалить"
    public static let appRuleUpButton = "Выше"
    public static let appRuleDownButton = "Ниже"
    public static let appRuleAppLabel = "Приложение:"
    public static let appRuleConditionLabel = "Условие:"
    public static let appRuleActionLabel = "Воспроизведение обоев:"
    public static let appRuleTargetLabel = "Что загрузить:"
    public static let appRuleOtherApp = "Другое приложение (bundle identifier)…"
    public static let appRulesNote = "Правила проверяются по порядку; первое подходящее перекрывает настройки «Производительности»."
    public static let appRulesEmpty = "Правил нет."
    public static let appRulesNeedAgent = "Правила для приложений работают, когда обои запущены."
    public static let appRulesNotInAgent = "Программа обоев этой версии не поддерживает правила для приложений."
    public static func appRuleAdded(_ name: String) -> String { "Правило для «\(DisplayText.clean(name, limit: 80))» добавлено первым в списке." }
    public static func appRuleChanged(_ name: String) -> String { "Правило для «\(DisplayText.clean(name, limit: 80))» изменено." }
    public static func appRuleRemoved(_ name: String) -> String { "Правило для «\(DisplayText.clean(name, limit: 80))» удалено." }
    public static let appRuleMoved = "Порядок правил изменён."
    public static func appRuleNotSaved(_ why: String) -> String { "Правило не сохранено: \(why)" }
    public static func appRulesSkipped(_ names: [String]) -> String {
        "Правила для " + names.prefix(5).map { "«\(DisplayText.clean($0, limit: 60))»" }.joined(separator: ", ")
            + " не переданы обоям: то, что они загружают, не найдено или не скачано."
    }
    public static func appRulesRefused(_ why: String) -> String { "Обои не приняли правила для приложений. Подробности: \(why)" }
    public static func appRuleRefusal(_ failure: LibraryFailure) -> String {
        let text = Text.failure(failure)
        let known: [(String, String)] = [
            ("bundle identifier", "приложение задаётся его bundle identifier"),
            ("is not offered for the condition", "это действие недоступно для выбранного условия"),
            ("needs a target", "для этого действия нужно выбрать, что загрузить"),
            ("takes no target", "это действие ничего не загружает"),
            ("at most", "правил может быть не больше \(AppRuleList.maximumCount)"),
        ]
        return known.first { text.contains($0.0) }?.1 ?? text
    }

    // MARK: Hot keys

    public static let hotkeysTitle = "Горячие клавиши"
    public static let buttonHotkeys = "Горячие клавиши…"
    public static let hotkeyRecordButton = "Задать"
    public static let hotkeyClearButton = "Убрать"
    public static let hotkeyRecordPrompt = "Нажмите сочетание клавиш (с ⌃, ⌥, ⇧ или ⌘); Esc — отмена."
    public static let hotkeyNone = "не задано"
    public static let hotkeyAssignedHeading = "Назначенные обоям, плейлистам и профилям"
    public static let hotkeysNeedAgent = "Горячие клавиши работают, когда обои запущены."
    public static let hotkeysNotInAgent = "Программа обоев этой версии не поддерживает горячие клавиши."
    /// The agent registered the combination; whether a press reaches it is not proven by that.
    public static let hotkeyRegistered = "зарегистрирована"
    public static func hotkeyNotRegistered(_ why: String) -> String { why.isEmpty ? "не зарегистрирована" : "не зарегистрирована: \(DisplayText.clean(why, limit: 200))" }
    public static func hotkeyTestRegistrar(_ who: String) -> String { who == "test" ? "Проверочный запуск: горячие клавиши не регистрируются в системе." : "" }
    public static func hotkeySet(_ keys: String, title: String, displaced: [String]) -> String {
        var text = "Сочетание \(keys) назначено: «\(DisplayText.clean(title, limit: 80))»."
        if !displaced.isEmpty { text += " Оно снято с: " + displaced.map { "«\(DisplayText.clean($0, limit: 60))»" }.joined(separator: ", ") + "." }
        return text
    }
    public static func hotkeyRemoved(_ title: String) -> String { "Горячая клавиша «\(title)» убрана." }
    public static func hotkeyNotSaved(_ why: String) -> String { "Горячая клавиша не сохранена: \(why)" }
    public static func hotkeysRefused(_ why: String) -> String { "Обои не приняли горячие клавиши. Подробности: \(why)" }
    /// The note under the dialog's list: where a key for a wallpaper, a playlist or a profile is given.
    public static let hotkeysAssignedNote = "Обоям горячую клавишу назначают в меню их плитки в «Установлено»; плейлистам и профилям — кнопками ниже."
    public static let hotkeyAssignLabel = "Назначить клавишу:"
    public static let hotkeyAssignPlaylist = "Плейлисту…"
    public static let hotkeyAssignProfile = "Профилю…"
    public static let hotkeyAssignNone = "Сохранённых нет"
    public static func hotkeyRefusal(_ failure: LibraryFailure) -> String {
        let text = Text.failure(failure)
        let known: [(String, String)] = [
            ("modifier", "нужна клавиша-модификатор ⌃, ⌥, ⇧ или ⌘ (F1–F20 можно и без неё)"),
            ("key code", "такую клавишу назначить нельзя"),
            ("needs a value", "для этого действия нужно выбрать обои, плейлист или профиль"),
            ("at most", "горячих клавиш может быть не больше \(HotkeyList.maximumCount)"),
        ]
        return known.first { text.contains($0.0) }?.1 ?? text
    }
    public static func hotkeyMenuTitle(_ keys: String?) -> String { keys.map { "Горячая клавиша: \($0)…" } ?? "Назначить горячую клавишу…" }

    // MARK: Profiles

    public static let buttonSaveProfile = "Сохранить профиль…"
    public static let buttonLoadProfile = "Загрузить профиль"
    public static let buttonDeleteProfile = "Удалить профиль"
    public static let profileNamePrompt = "Название профиля (если профиль с таким именем уже существует, он будет перезаписан):"
    public static let profilesNone = "Профилей нет."
    public static let profileNothingShows = "ни на одном мониторе не показываются обои из библиотеки"
    public static func profileSaved(_ name: String, replaced: Bool, displays: Int) -> String {
        "Профиль «\(DisplayText.clean(name, limit: 100))» \(replaced ? "перезаписан" : "сохранён"): мониторов \(displays)."
    }
    /// `kept`: displays whose wallpaper or playlist could not be shown and that were left as they
    /// were; `notConnected`: displays of the profile that are not connected now.
    public static func profileLoaded(_ name: String, missing: [String], kept: Int = 0, notConnected: Int = 0) -> String {
        var text = "Профиль «\(DisplayText.clean(name, limit: 100))» загружен."
        if !missing.isEmpty { text += " Не найдено или не скачано: " + missing.prefix(6).map { DisplayText.clean($0, limit: 60) }.joined(separator: ", ") + "." }
        if kept > 0 { text += " Мониторов оставлено как было: \(kept)." }
        if notConnected > 0 { text += " Мониторов профиля сейчас не подключено: \(notConnected)." }
        return text
    }
    public static func profileNotLoaded(_ name: String, _ why: String) -> String { "Профиль «\(DisplayText.clean(name, limit: 100))» не загружен: \(why)" }
    public static func profileNotSaved(_ why: String) -> String { "Профиль не сохранён: \(why)" }
    public static func profileDeleted(_ name: String) -> String { "Профиль «\(DisplayText.clean(name, limit: 100))» удалён." }
    public static func profileRenamed(_ old: String, _ new: String) -> String { "Профиль «\(DisplayText.clean(old, limit: 100))» переименован в «\(DisplayText.clean(new, limit: 100))»." }
    public static func profileRefusal(_ failure: LibraryFailure) -> String {
        let text = Text.failure(failure)
        if text.contains("no profile named") { return "такого профиля нет" }
        if text.contains("needs a name") || text.contains("a profile") && text.contains("name") { return "у профиля должно быть название" }
        return text
    }

    // MARK: The first-run wizard

    public static let wizardTitle = "Добро пожаловать в \(appName)"
    public static let wizardWelcome = "Это \(appName) на этом Mac: ваша библиотека обоев, Мастерская Steam и настройки, как на Windows. Несколько шагов — и всё готово."
    public static let wizardQualityHeading = "Качество"
    public static let wizardQualityText = "Чем выше качество, тем больше нагрузка. Его можно поменять позже в «Настройки → Производительность»."
    public static let wizardOptionsHeading = "Запуск, звук и оформление"
    public static let wizardLoginBox = "Запускать при входе в систему"
    public static let wizardAudioBox = "Реакция на звук (обои могут слышать системный звук; macOS спросит разрешение отдельно)"
    public static let wizardThemeLabel = "Оформление окна:"
    public static let wizardDoneHeading = "Готово"
    public static let wizardDoneText = "Выберите обои на вкладке «Установлено» или найдите новые в «Рекомендациях» и «Мастерской»."
    public static let wizardBack = "Назад"
    public static let wizardNext = "Далее"
    public static let wizardFinish = "Готово"
    public static let wizardSkip = "Пропустить"
    public static func themeName(_ theme: String) -> String {
        switch theme {
        case "light": return "Светлое"
        case "dark": return "Тёмное"
        default: return "Как в системе"
        }
    }
    public static func wizardPageTitle(_ page: WizardPage) -> String {
        switch page {
        case .welcome: return "1 из 4 · Добро пожаловать"
        case .quality: return "2 из 4 · Качество"
        case .options: return "3 из 4 · Запуск, звук и оформление"
        case .done: return "4 из 4 · Готово"
        }
    }
    public static let wizardSkipped = "Мастер первого запуска пропущен; настройки можно поменять в «Настройках»."
    public static func wizardQualityDone(_ preset: QualityPreset) -> String { "качество «\(qualityPresetName(preset))»" }
    public static let wizardLoginOn = "запуск при входе включён"
    public static let wizardLoginOff = "запуск при входе выключен"
    public static let wizardAudioOn = "реакция на звук включена"
    public static let wizardAudioOff = "реакция на звук выключена"
    public static func wizardFinished(_ done: [String]) -> String { "Готово: " + done.joined(separator: ", ") + "." }

    // MARK: «Установлено ▾ → Настроить заставку»

    /// 1.1.0: Wallpaper Engine's own wording of the tab's menu.
    public static let installedMenuWallpapers = "Настроить обои"
    public static let installedMenuScreensaver = "Настроить заставку"
    public static let screensaverModeMatches = "Совпадает с обоями"
    public static let screensaverModeSeparate = "Настраивается отдельно"
    public static let screensaverModeDone = "Готово"
    public static let screensaverMatchesHint = "Заставка показывает те же обои, что и рабочий стол. Чтобы выбрать для заставки другие, включите «Настраивается отдельно»."
    public static func screensaverSeparateHint(display: String?) -> String {
        display.map { "Выберите плитку: она станет заставкой монитора «\($0)»." } ?? "Выберите плитку: она станет заставкой."
    }
    public static let screensaverDisplaysNotInAgent = "Программа обоев этой версии не умеет задавать заставку для отдельного монитора."
    public static func screensaverDisplayFollows(_ name: String) -> String { "Монитор «\(name)» показывает общую заставку." }
    public static func screensaverDisplayShows(_ name: String, title: String) -> String { "Заставка монитора «\(name)»: «\(DisplayText.clean(title, limit: 120))»." }
    public static func screensaverDisplayShowsOwn(_ name: String) -> String { "Заставка монитора «\(name)» — его текущие обои." }
    public static let screensaverChosenMark = "заставка"

    // MARK: «Открыть фоновое изображение»

    public static let openPictureItem = "Открыть фоновое изображение (без анимации)"
    public static let openPicturePanel = "Выберите изображение (PNG, JPEG, HEIC или GIF): оно станет обоями."
    public static let pictureNotInAgent = "Программа обоев этой версии не показывает изображения как обои."
    public static func pictureNotAPicture(_ name: String) -> String { "«\(DisplayText.clean(name, limit: 120))» не изображение PNG, JPEG, HEIC или GIF." }
    public static func pictureNotCopied(_ name: String, _ why: String) -> String { "Изображение «\(DisplayText.clean(name, limit: 120))» не скопировано: \(why)" }
    public static func pictureShown(_ name: String, _ display: String) -> String { "Изображение «\(DisplayText.clean(name, limit: 120))» — обои (\(display))." }

    // MARK: File and folder properties

    public static let fileChooseButton = "Выбрать…"
    public static let fileClearButton = "Очистить"
    public static let filePropertiesNotInAgent = "Программа обоев этой версии не передаёт веб-обоям файлы и папки этого Mac."
    public static let filePropertiesOnlyWeb = "Файл или папку можно выбрать только для веб-обоев."
    public static func filePropertyWrongKind(_ label: String, folder: Bool) -> String { "«\(label)»: нужно выбрать \(folder ? "папку" : "файл"), который можно прочитать." }
    public static func filePropertyRefused(_ label: String, _ why: String) -> String { "«\(label)» сохранено, но обои не приняли его. Подробности: \(why)" }
    public static func filePropertyCleared(_ label: String) -> String { "«\(label)»: выбор снят." }
    public static func filePropertyChosen(_ label: String, _ name: String) -> String { "«\(label)»: выбрано «\(DisplayText.clean(name, limit: 120))» (только для чтения)." }
    public static func filePropertyValue(_ path: String?) -> String { path.map { "выбрано: \(DisplayText.clean(URL(fileURLWithPath: $0).lastPathComponent, limit: 60))" } ?? "ничего не выбрано" }

    // MARK: «Сбросить», «Сбросить настройки», «Выцветание»

    public static let webStorageCleared = "Хранилище страницы (её сохранённые данные) очищено."
    public static func webStorageNotCleared(_ why: String) -> String { "Хранилище страницы не очищено: \(why)" }
    public static let buttonResetSettings = "Сбросить настройки"
    public static let resetSettingsQuestion = "Вернуть все настройки к значениям по умолчанию? Библиотека, плейлисты, профили, правила для приложений и горячие клавиши останутся."
    public static func settingsReset(_ count: Int) -> String { count == 0 ? "Настройки и так по умолчанию." : "Настройки возвращены к значениям по умолчанию (\(count))." }
    public static let checkboxFade = "Выцветание при смене обоев"
    public static let fadeTip = "Обои, выбранные в окне, сменяются плавным переходом (1 с)."
    public static let fadeOn = "Обои, выбранные в окне, будут сменяться выцветанием."
    public static let fadeOff = "Обои, выбранные в окне, будут сменяться сразу."

    // MARK: The command line (-control)

    public static func controlUsage(_ why: String) -> String {
        why + "\nИспользование: Driftglass -control pause|play|stop|mute|unmute|nextWallpaper|closeWallpaper|getWallpaper"
            + " | openWallpaper -file <путь> [-preset <имя>] | openPlaylist -playlist <имя> | openProfile -profile <имя>"
            + " | applyProperties -properties RAW~({…})~END, с -monitor N (0 — главный, затем слева направо) или -location <ID>."
    }
    public static let controlNoVerb = "После -control нужна команда."
    public static func controlUnknownVerb(_ word: String) -> String { "Неизвестная команда «\(word)»." }
    public static let controlIconsRefused = "Не удалось передать обоям команду скрыть или показать значки рабочего стола."
    public static func controlWindowFlag(_ flag: String) -> String { "\(DisplayText.clean(flag, limit: 30)): воспроизведение в окне эта программа не поддерживает." }
    public static func controlUnknownFlag(_ flag: String) -> String { "Неизвестный параметр «\(flag)»." }
    public static func controlFlagNeedsValue(_ flag: String) -> String { "После \(flag) нужно значение." }
    public static func controlBadMonitor(_ value: String) -> String { "-monitor ждёт номер монитора (0, 1, …), а не «\(value)»." }
    public static let controlMonitorAndLocation = "Нужно указать либо -monitor, либо -location, но не оба."
    public static func controlNeeds(_ flag: String) -> String { "Этой команде нужен \(flag)." }
    public static let controlStartsNothing = "Командная строка ничего не запускает и не меняет запуск обоев."
    public static let controlNotRunning = "Обои не запущены: откройте \(appName), чтобы запустить их."
    public static let controlStopNotInAgent = "Программа обоев этой версии не умеет останавливать воспроизведение (stop)."
    public static func controlNoMonitor(_ number: Int, count: Int) -> String { "Монитора \(number) нет: мониторов \(count) (номера с 0)." }
    public static func controlNoLocation(_ location: String) -> String { "Монитор «\(location)» не найден (-location ждёт UUID монитора, его номер или MonitorN)." }
    public static func controlFileMissing(_ path: String) -> String { "Нет такого файла или папки: \(path)" }
    public static func controlNoPreset(_ name: String) -> String { "У этих обоев нет пресета «\(name)»." }
    public static func controlFileNotPlayable(_ path: String) -> String { "Эти обои нельзя показать на Mac (не скачаны или это программа для Windows): \(path)" }
    public static let controlPresetNeedsLibrary = "-preset работает только для обоев из библиотеки."
    public static func controlNoPlaylist(_ name: String) -> String { "Нет сохранённого плейлиста «\(name)»." }
    public static func controlPlaylistEmpty(_ name: String) -> String { "В плейлисте «\(DisplayText.clean(name, limit: 120))» нет скачанных обоев." }
    public static let controlPropertiesNotJSON = "-properties ждёт объект JSON в RAW~( и )~END."
    public static let controlNothingShows = "На этом мониторе нет обоев."
    public static let controlPropertiesNothing = "Ни одно значение не подошло этим обоям."
}

extension Text {
    public static let settingsMoreHeading = "Ещё"
    public static func updatesMarked(_ count: Int, gone: Int) -> String {
        var parts: [String] = []
        if count > 0 { parts.append("с обновлением: \(count)") }
        if gone > 0 { parts.append("удалены из Мастерской, копии сохранены: \(gone)") }
        return "Обоев " + parts.joined(separator: "; ") + "."
    }
}

extension Text {
    public static func profileDeleteQuestion(_ name: String) -> String { "Удалить профиль «\(DisplayText.clean(name, limit: 100))»? Его горячие клавиши и правила для приложений удалятся вместе с ним." }
}

// MARK: - 1.1.0: the window as Wallpaper Engine on Windows, one-click subscriptions, the fast Workshop

extension Text {
    // «Настройки → Общее → Внешний вид».
    public static let appearanceHeading = "Внешний вид"
    public static let skinLabel = "Тема:"
    public static func skinChoice(_ choice: String) -> String {
        switch choice {
        case "plain": return "Обычная"
        case "winter": return "Зимняя"
        default: return "Авто по сезону"
        }
    }
    public static func skinNow(_ skin: WindowSkin) -> String {
        skin == .winter ? "Сейчас: зимняя (1 декабря – 28/29 февраля)" : "Сейчас: обычная"
    }
    public static func skinChanged(_ choice: String, effective: WindowSkin) -> String {
        "Тема окна: «\(skinChoice(choice))»" + (choice == "seasonal" ? " (сейчас \(effective == .winter ? "зимняя" : "обычная"))." : ".")
    }
    public static let themeLabel = "Оформление окна:"
    public static func themeChoice(_ theme: String) -> String { themeName(theme) }
    public static let themeWinterReason = "Зимняя тема всегда тёмная"
    public static let snowfallLabel = "Падающий снег"
    public static let snowfallNote = "Без движения, если в Универсальном доступе включено «Уменьшение движения» или включён режим энергосбережения"
    public static let snowfallPlainReason = "Снег идёт только в зимней теме"
    public static let snowfallOn = "Падающий снег включён."
    public static let snowfallOff = "Падающий снег выключен: снежинки стоят на месте."
    // «Вид».
    public static let menuView = "Вид"
    public static let menuHideFilters = "Скрыть фильтры"
    public static let menuShowFilters = "Показать фильтры"
    public static let menuHideDetails = "Скрыть подробности"
    public static let menuShowDetails = "Показать подробности"
    public static let menuTheme = "Тема"
    public static let detailsToggleTip = "Показать или скрыть подробности"
    public static let filtersToggleTip = "Показать или скрыть фильтры"
    // The tab bar.
    public static let installedMenuWallpapersWE = "Настроить обои"
    public static let installedTabMenuTip = "Настроить обои или заставку"
    // Icon-only buttons.
    public static let closeTip = "Закрыть"
    public static let removeFromPlaylistTip = "Убрать из плейлиста"
    public static let exploreRemoveRowTip = "Убрать ряд"
    public static let exploreAddRowTitle = "Добавить ряд"
    public static func heartLabel(_ on: Bool) -> String { on ? "В избранном" : "В избранное" }
    public static let buttonUnsubscribeOneClick = "Отписаться…"
    public static let placeholderTip = "Страница Мастерской загружается"

    // «Производительность».
    public static let settingsPausePictureLine = "«Пауза изображения»: обои со звуком продолжают звучать, а картинка стоит, пока их не видно. Обои без звука ставятся на паузу целиком."

    // One-click «Подписаться» / «Отписаться» (the helper of the Steam client).
    public static let oneClickNotOffered = "подписка в один клик доступна только в установленной программе"
    public static let oneClickSubscribed = "Подписка оформлена: Steam скачивает"
    public static let oneClickQueued = "Steam: в очереди загрузки"
    public static let oneClickDownloadingNoShare = "Steam скачивает"
    public static func oneClickDownloading(percent: Int) -> String { "Steam скачивает: \(min(max(percent, 0), 100)) %" }
    public static let oneClickDownloaded = "Steam скачал файлы: импорт…"
    public static func oneClickSubscribedMessage(_ titles: [String]) -> String {
        let shown = titles.prefix(3).map { "«\($0)»" }.joined(separator: ", ") + (titles.count > 3 ? " и ещё \(titles.count - 3)" : "")
        return "Подписка оформлена в Steam: \(shown). Steam скачает обои сам, и они появятся в «Установлено»."
    }
    public static func oneClickLate(_ titles: [String]) -> String {
        "Steam не ответил вовремя на подписку: \(titles.map { "«\($0)»" }.joined(separator: ", ")). Если подписка всё же прошла, Steam скачает обои сам; иначе нажмите «Подписаться» ещё раз."
    }
    public static func oneClickRefused(_ title: String, why: String) -> String { "Подписка на «\(title)» не оформлена: \(why)." }
    public static func oneClickFallback(_ why: String) -> String { "(Подписка в один клик сейчас недоступна: \(why).)" }
    public static func oneClickUnsubscribeRefused(_ why: String) -> String { "Отписка не выполнена: \(why). Ничего не изменено." }
    public static let oneClickCancelled = "Загрузка отменена: подписка в Steam снята, Steam эти обои не скачает."
    public static func oneClickCancelRefused(_ why: String) -> String { "Загрузку отменить не удалось: \(why). Подписка в Steam осталась, ничего не изменено." }
    public static func oneClickCancelKeptInSteam(why: String, opened: Bool) -> String {
        "Загрузку больше не ждём, но подписка в Steam осталась (\(why)): " + (opened ? "клиент Steam показывает страницу обоев, нажмите там «Отписаться»."
            : "откройте страницу обоев в Steam и нажмите там «Отписаться».")
    }
    public static let presetBothTitle = "Подписаться на оба?"
    public static func presetBothText(_ base: String, size: Int64?) -> String {
        "Этому пресету нужны обои «\(base)»\(size.map { " (\(bytes($0)))" } ?? ""). Без них пресет не покажется. Подписаться на пресет и на эти обои?"
    }
    public static let presetBothButton = "Подписаться на оба"
}

// MARK: - 1.1.1: the row keeps itself (the keeper's panel, its settings, its service)

extension Text {
    // The panel of a reset row (rule 3 of the increment 13 contract; the question in its words).
    public static let rowResetTitle = "Кнопка «ЗАПУСТИТЬ» в Steam"
    public static let rowResetText = "Steam обновил данные Wallpaper Engine и убрал кнопку «ЗАПУСТИТЬ». Чтобы вернуть её, нужно перезапустить Steam."
    public static let rowResetNotNow = "Не сейчас"
    public static let rowResetDontAsk = "Больше не спрашивать: перезапускать Steam сразу"
    public static let rowResetStepQuitting = "Steam закрывается…"
    public static let rowResetStepPatched = "Кнопка возвращена"
    public static let rowResetStepStarting = "Steam запускается…"
    public static let rowResetCloseSteam = "Закрыть Steam"
    public static let rowResetCloseSteamTip = "Попросить Steam закрыться, как ⌘Q в Steam. Steam сам закрывает свои окна и загрузки; ничего не убивается."
    public static let rowResetCancel = "Отмена"
    public static let rowResetClose = "Закрыть"
    public static let rowResetCancelled = "Перезапуск отменён. Steam получил просьбу закрыться, но так и не закрылся; запись Wallpaper Engine не тронута. "
        + "Если Steam закроется позже, запустите его сами: кнопку «ЗАПУСТИТЬ» тогда вернёт служба, если она включена."
    public static func rowResetNotQuit(seconds: Int) -> String {
        "Steam не закрылся за \(seconds) с. Его можно закрыть кнопкой «Закрыть Steam» (как ⌘Q в Steam) или нажать «Отмена»: "
            + "тогда окно подождёт Steam ещё немного и, если он так и не закроется, ничего не тронет."
    }
    public static func rowResetCancelWatching(seconds: Int) -> String {
        "Отменено. Steam уже получил просьбу закрыться и может ещё закрыться: окно подождёт его ещё \(seconds) с. "
            + "Если он закроется, кнопка «ЗАПУСТИТЬ» будет возвращена и Steam запущен снова; если нет, ничего не изменится."
    }
    public static let rowResetCloseSteamAsked = "Steam попросили закрыться. Жду, пока он закроется…"
    public static let rowResetCloseSteamFailed = "Steam не удалось попросить закрыться: его программа не найдена или не приняла просьбу. Закройте Steam сами (⌘Q в Steam) или нажмите «Отмена»."
    public static let rowResetCloseSteamUnavailable = "Закрыть Steam отсюда нельзя: закройте его сами (⌘Q в Steam) или нажмите «Отмена»."
    public static func rowResetStatusDisagrees(_ report: SteamRowReport) -> String {
        "проверка после записи показывает, что кнопки нет (запись установлена: \(report.installed ? "да" : "нет"), кнопка: \(report.patched ? "есть" : "нет"), "
            + "ответ помощника: \(steamRowResult(report.result.rawValue, detail: report.detail)))"
    }
    public static func rowResetStatusUnreadable(_ why: String) -> String { "проверка после записи не удалась: \(why)" }
    public static func rowResetDone(change: Int?, keeperFirst: Bool) -> String {
        "Кнопка «ЗАПУСТИТЬ» возвращена" + (change.map { " (изменение \($0))" } ?? "") + (keeperFirst ? ": служба успела раньше окна." : ".")
    }
    public static let rowResetSteamStarting = "Steam запускается."
    /// An application the content log says runs or updates: Wallpaper Engine by name, others by number.
    public static func steamAppName(_ app: Int) -> String { app == 431960 ? "Wallpaper Engine" : "AppID \(app)" }
    public static func rowResetBusy(_ apps: [Int]) -> String {
        "Сейчас в Steam запущено или обновляется: \(apps.map(steamAppName).joined(separator: ", ")). Перезапуск Steam это прервёт, поэтому окно спрашивает."
    }
    public static func rowResetBusyUnknown(_ why: String) -> String {
        "Журнал Steam (content_log.txt) прочитать не удалось (\(DisplayText.clean(why, limit: 160))), поэтому окно спрашивает."
    }

    // «Настройки → Общее».
    public static let settingsSteamRowHeading = "Кнопка «ЗАПУСТИТЬ» в Steam"
    public static let checkboxSteamRowKeep = "Возвращать кнопку «ЗАПУСТИТЬ» в Steam"
    public static let settingsSteamRowOnReset = "Когда Steam убирает кнопку «ЗАПУСТИТЬ»"
    public static func steamRowOnResetTitle(_ choice: SteamRowSettings.OnReset) -> String {
        switch choice {
        case .ask: return "Спросить"
        case .restart: return "Перезапускать Steam сразу"
        case .nothing: return "Ничего не делать"
        }
    }
    public static let settingsSteamRowNote = "Служба следит за записью Wallpaper Engine в Steam и возвращает кнопку «ЗАПУСТИТЬ», когда Steam закрыт. Ни окно, ни обои ей не нужны."
    public static func steamRowSettingsNotSaved(_ why: String) -> String { "Настройку кнопки «ЗАПУСТИТЬ» сохранить не удалось: \(why). Ничего не изменено." }
    public static func steamRowOnResetUnknown(_ word: String) -> String { "Такого выбора нет: \(DisplayText.clean(word, limit: 40)). Ничего не изменено." }
    public static func steamRowOnResetChanged(_ choice: SteamRowSettings.OnReset) -> String { "Когда Steam убирает кнопку «ЗАПУСТИТЬ»: «\(steamRowOnResetTitle(choice))»." }
    public static let steamRowKeepOnNoService = "Настройка сохранена. Службу ставит только приложение из папки «Программы»: эта сборка её не трогает."
    public static let steamRowKeepOffNoService = "Настройка сохранена: служба вернуть кнопку не попытается. Удаляет службу только приложение из папки «Программы»."
    public static let steamRowServiceTimedOut = "служба кнопки «ЗАПУСТИТЬ» не ответила за 40 с"
    public static let steamRowServiceNotManaged = "Служба кнопки «ЗАПУСТИТЬ»: ею управляет только приложение из папки «Программы»."
    public static let steamRowServiceChecking = "Служба кнопки «ЗАПУСТИТЬ»: проверяю…"
    public static func steamRowServiceUnknown(_ why: String) -> String {
        "Служба кнопки «ЗАПУСТИТЬ»: состояние узнать не удалось" + (why.isEmpty ? "." : " (\(DisplayText.clean(why, limit: 200))).")
    }
    public static func steamRowServiceState(_ report: SteamRowServiceReport) -> String {
        var line: String
        if report.loaded, let pid = report.pid {
            line = "Служба кнопки «ЗАПУСТИТЬ» работает (процесс \(pid))."
        } else if report.loaded {
            line = "Служба кнопки «ЗАПУСТИТЬ» загружена, но сейчас не работает."
        } else if report.descriptionPresent || report.loginCopy {
            line = "Служба кнопки «ЗАПУСТИТЬ» не запущена (её файлы есть)."
        } else {
            line = "Служба кнопки «ЗАПУСТИТЬ» не установлена."
        }
        if report.result == .failed || report.result == .refused { line += " Ошибка: \(steamRowServiceDetail(report))." }
        return line
    }
    /// The helper's own words about a service answer (its detail, or its result word).
    public static func steamRowServiceDetail(_ report: SteamRowServiceReport) -> String {
        if let detail = report.detail, !detail.isEmpty { return DisplayText.clean(detail, limit: 300) }
        return report.result.rawValue
    }
    public static func steamRowServiceDone(_ action: SteamRowServiceAction, _ report: SteamRowServiceReport) -> String {
        switch report.result {
        case .installed, .reloaded: return "Служба кнопки «ЗАПУСТИТЬ» запущена: она вернёт кнопку, когда Steam будет закрыт."
        case .already: return "Служба кнопки «ЗАПУСТИТЬ» уже работает."
        case .removed: return "Служба кнопки «ЗАПУСТИТЬ» остановлена и удалена."
        case .absent: return "Службы кнопки «ЗАПУСТИТЬ» не было: удалять нечего."
        default: return steamRowServiceState(report)
        }
    }
    public static func steamRowServiceFailed(_ action: SteamRowServiceAction, _ why: String) -> String {
        let verb: String
        switch action {
        case .install: verb = "запустить"
        case .remove: verb = "остановить"
        case .status: verb = "проверить"
        }
        return "Службу кнопки «ЗАПУСТИТЬ» \(verb) не удалось: \(DisplayText.clean(why, limit: 300))."
    }

    // «Удалить…»: the service goes first.
    public static func uninstallServiceLine(_ label: String, loaded: Bool?) -> String {
        "Сначала — служба, которая возвращает кнопку «ЗАПУСТИТЬ» в Steam (\(label))"
            + (loaded == false
                ? ", сейчас не загружена: её описание в папке launchd и копия для входа в систему будут удалены."
                : ": она будет остановлена, её описание в папке launchd и копия для входа в систему будут удалены.")
            + " Иначе она вернула бы кнопку после удаления."
    }
    public static func uninstallServiceRemoved(_ label: String) -> String { "Служба кнопки «ЗАПУСТИТЬ» (\(label)) остановлена, её файлы удалены." }
    public static func uninstallServiceAbsent(_ label: String) -> String { "Службы кнопки «ЗАПУСТИТЬ» (\(label)) не было." }
    public static func uninstallServiceFailed(_ why: String) -> String {
        "Службу кнопки «ЗАПУСТИТЬ» удалить не удалось (\(DisplayText.clean(why, limit: 300))). Больше ничего не удалено: иначе служба вернула бы кнопку в Steam."
    }

    // The launch log.
    public static let logSteamRowReset = "--steam-row-reset: Steam убрал кнопку «ЗАПУСТИТЬ»"
    public static let logSteamRowResetPanelOnly = "--steam-row-reset без открытого окна: только панель, обои и окно не запускаются"
    public static func logSteamRowResetChoice(_ choice: SteamRowSettings.OnReset) -> String { "кнопка «ЗАПУСТИТЬ»: выбор «\(steamRowOnResetTitle(choice))»" }
    public static let logRowPanelClosed = "панель кнопки «ЗАПУСТИТЬ» закрыта"
    public static let logSteamRowResetAlreadyAsking = "--steam-row-reset: панель уже спрашивает, она выведена вперёд"
    public static let logSteamRowResetReplacesResult = "--steam-row-reset: панель показывала итог прошлого перезапуска, она спрашивает заново"
    public static let logSteamRowResetDuringRestart = "--steam-row-reset пропущен: перезапуск Steam уже идёт и вернёт кнопку"
    public static let logQuitHeldForSteamRestart = "завершение отложено: идёт перезапуск Steam (Steam уже попросили закрыться, его нужно запустить снова); окно скрыто"
    public static let quitWaitsForSteamRestart = "\(appName) закроется сам, как только закончит перезапуск Steam: Steam уже попросили закрыться, и окно запустит его снова. "
        + "Чтобы закрыть сразу, повторите команду; тогда Steam останется закрытым."
    public static func logSteamRowService(_ line: String) -> String { "служба кнопки «ЗАПУСТИТЬ»: \(line)" }
}
