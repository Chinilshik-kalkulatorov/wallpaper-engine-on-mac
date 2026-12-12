import AppKit
import DriftglassCore
import LibraryKit

// The self-test steps of increment 11, round 2: the window and the settings as Wallpaper Engine.
// They run against the contract stand-in of the agent with the capabilities of the round
// (`playlist-modes`, `playback-rules`, `quality`, `stop-play`, `catalogue`), press the real
// controls of the window and look at what the stand-in was sent and how the window draws its
// replies. No agent process is needed, nothing is put on screen, no synthetic event is posted.
//
//   DRIFTGLASS_SELFTEST_ONLY=round-2 Driftglass --selftest <folder>

extension SelfTest {
    private static let roundTwo = "round 2: "

    private func press(_ control: NSControl) async {
        _ = control.sendAction(control.action, to: control.target)
        await settle()
    }

    /// Chooses an entry of a menu as a click on it would.
    private func pick(_ menu: NSMenu?, _ title: String) async -> Bool {
        guard let item = menu?.items.first(where: { $0.title == title }), item.isEnabled, let action = item.action else { return false }
        _ = NSApp.sendAction(action, to: item.target, from: item)
        await settle()
        return true
    }

    private func choose(_ popup: NSPopUpButton?, title: String) async -> Bool {
        guard let popup, let index = popup.itemTitles.firstIndex(of: title), popup.item(at: index)?.isEnabled == true else { return false }
        popup.selectItem(at: index)
        await press(popup)
        return true
    }

    private func playlistSent(_ agent: SelfTestAgent) -> [String: Any]? { agent.lastRequest(named: "set-playlist")?["playlist"] as? [String: Any] }

    private func sentKeys(_ agent: SelfTestAgent) -> [String] {
        (playlistSent(agent)?["items"] as? [[String: Any]] ?? []).compactMap { ($0["key"] as? String).map(PlaylistKey.item(of:)) }
    }

    /// The whole of round 2 as its own run: the library gets the test clips, the stand-in answers
    /// for the agent.
    func roundTwoOnly(copied: () -> [String], answer: (Bool) -> Void, type: (String?) -> Void) async {
        check("only the steps of increment 11, round 2 were asked for", true, "\(Self.onlyVariable)=round-2: no agent is started, no launchd job is made")
        await model.start(startAgent: false)
        window.render()
        guard let content = findContent(), let agent = selfTestAgent else {
            check("test content for round 2", false, "content/test-clips was not found, or the run has no stand-in")
            return
        }
        window.addURLs([content])
        await settle()
        agent.setStandIn(true)
        await model.refresh(includeJob: false)
        await settle()
        guard let clip = entry(titled: "drift-2560x1664-30fps-h264") else {
            check("test items for round 2", false, "\(model.items.count) items: \(model.items.map(\.title).joined(separator: ", "))")
            return
        }
        await roundTwoFlows(agent: agent, clip: clip, copied: copied, answer: answer, type: type)
        agent.setStandIn(false)
    }

    /// The steps. `agent`: the stand-in, switched on. `clip`: a video wallpaper of the library.
    func roundTwoFlows(agent: SelfTestAgent, clip: LibraryEntry, copied: () -> [String], answer: (Bool) -> Void, type: (String?) -> Void) async {
        let label = Self.roundTwo
        for capability in SelfTestAgent.roundTwoCapabilities.union(["snapshot"]) { agent.setCapability(capability, listed: true) }
        agent.setArrangement(SelfTestAgent.oneDisplay)
        model.workshopSaveDelay = 0.05
        // The questions of these steps are answered here: in the whole self-test earlier steps
        // (the wanted lists, the removal) put answers of their own in place of the run's.
        var reply = false
        let runConfirm = window.confirm
        window.confirm = { _, decide in decide(reply) }
        defer {
            window.confirm = runConfirm
            for capability in SelfTestAgent.roundTwoCapabilities.union(["snapshot"]) { agent.setCapability(capability, listed: false) }
            agent.setRestoreSkipped(nil)
            window.askSafeStart = nil
            window.chooseOfflineFiles = nil
        }
        _ = await model.perform(.stop(display: nil)).value
        // Whatever an earlier step narrowed the grid to is taken back first, and the group of our
        // own rows that the option steps of the whole self-test opened is closed again.
        if window.settingsPanel.ownGroupOpen { window.settingsPanel.ownGroupPressed(nil) }
        model.setFilter(SelfTest.everything)
        await settle()
        await model.perform(.installedResetFilters).value
        await model.refresh(includeJob: false)
        await showPane(.library)
        await settle()
        guard let other = model.items.first(where: { $0.isPresent && $0.id != clip.id && $0.kind == .video && Text.kindNotPlayable($0.kind, title: $0.title) == nil }),
              let clipFolder = clip.folderPath else {
            check(label + "a second wallpaper for the playlist", false, "\(model.items.map(\.title))")
            return
        }

        // MARK: «Установлено»

        let total = model.installed.totalCount
        // Round 3 added «Рекомендации».
        check(label + "the tabs: «Плейлисты» is gone, the strip of the bottom bar took its place",
              (0..<window.tabs.segmentCount).map { window.tabs.label(forSegment: $0) ?? "" } == ["Установлено", "Рекомендации", "Мастерская"]
                && window.stripView.superview != nil && window.playlistsPanel.superview == nil, "\(window.tabs.segmentCount) tabs")
        check(label + "the filter column is closed until «Фильтры» is pressed", window.filterColumn.isHidden && window.filtersButton.title == "Фильтры"
            && !model.installed.panelShown, window.filtersButton.title)
        _ = await click(window.filtersButton, label + "«Фильтры»")
        check(label + "the filter column has Wallpaper Engine's groups in its order, and ours last", !window.filterColumn.isHidden
            && window.filterColumn.headings == ["Показать только", "Тип", "Обои / Пресет", "Возрастной рейтинг", "Разрешение экрана", "Источник", "Жанр",
                                                 "Загруженные / Не загруженные"]
            && window.filterColumn.box(group: "sourcetags", tag: "Local")?.title == "Мои обои"
            && window.filterColumn.boxTitle(group: InstalledFilterPanel.showOnlyGroup, tag: InstalledFilterPanel.favouritesTag) == "Избранные",
              window.filterColumn.headings.joined(separator: " | "))
        // 1.1.1 touch-up: «Показать только» is a block of its own with Wallpaper Engine's marks; the
        // groups fold under arrows («Тип» closed, «Источник» open at first), and a click is kept.
        let showOnly = InstalledFilterPanel.showOnlyGroup
        check(label + "«Показать только» has the marks (trophy, heart) and the words of Wallpaper Engine; the groups fold",
              window.filterColumn.boxIcons["\(showOnly)|Approved"] != nil
                && window.filterColumn.boxIcons["\(showOnly)|\(InstalledFilterPanel.favouritesTag)"] != nil
                && window.filterColumn.boxIcons["\(showOnly)|Approved"].map { icon in (icon.superview as? NSStackView)?.arrangedSubviews.first === icon } == true
                && window.filterColumn.boxTitle(group: showOnly, tag: "Approved") == "Рекомендованные"
                && window.filterColumn.boxTitle(group: showOnly, tag: "Audio responsive") == "Реагирующие на звук"
                && !window.filterColumn.isOpen("typetags") && window.filterColumn.isOpen("sourcetags") && window.filterColumn.isOpen("tags"),
              "type open \(window.filterColumn.isOpen("typetags")), source open \(window.filterColumn.isOpen("sourcetags"))")
        if let arrow = window.filterColumn.sectionButtons["typetags"] {
            await press(arrow)
            let opened = window.filterColumn.isOpen("typetags") && model.filterSectionOpen("typetags")
                && WindowState.load(from: model.paths.windowState).panels["installed.filter.typetags"] == true
            await press(arrow)
            check(label + "a click on «▸ Тип» opens the group and is remembered; a second click closes it", opened && !window.filterColumn.isOpen("typetags")
                && !model.filterSectionOpen("typetags"), "")
        } else {
            check(label + "the arrow of «Тип»", false, "missing")
        }
        if let box = window.filterColumn.box(group: "typetags", tag: "Video") {
            box.state = .off
            await press(box)
            let shown = model.items.count
            check(label + "a box that is off hides its wallpapers, and the button counts «Фильтры (N из M)»", shown < total && !model.items.contains { $0.kind == .video }
                && window.filtersButton.title == "Фильтры" && window.filtersButton.toolTip == "Фильтры (\(shown) из \(total))" && model.installed.isFiltering,
                  window.filtersButton.toolTip ?? "")
            picture("round2-filters")
            _ = await waitUntil { !self.model.installedFilterUnsaved }
            let stored = (try? model.library.store().installedFilter())?.typetags["Video"]
            check(label + "the state of the column is stored in the library a moment later", stored == false && !model.installedFilterUnsaved, "typetags.Video \(String(describing: stored))")
            _ = await click(window.filterColumn.resetButton, label + "«Сбросить фильтры»")
            check(label + "«Сбросить фильтры» shows everything again", model.items.count == min(total, model.installed.perPage) && window.filtersButton.title == "Фильтры"
                && window.filterColumn.box(group: "typetags", tag: "Video")?.state == .on, window.filtersButton.title)
        } else {
            check(label + "a box that is off hides its wallpapers, and the button counts «Фильтры (N из M)»", false, "the column has no box «Видео»")
        }
        // The six orders and the direction.
        let orders = window.installedSortPopup.itemTitles
        let rating = window.installedSortPopup.item(withTitle: "Рейтинг")
        check(label + "six orders; «Рейтинг» only where a score is known", orders == ["Имя", "Рейтинг", "Избранное", "Размер файла", "Дата подписки", "Последнее обновление"]
            && rating?.isEnabled == (model.installed.ratedCount > 0) && window.directionButton.title == "▲", orders.joined(separator: ", "))
        if await choose(window.installedSortPopup, title: "Размер файла") {
            let sizes = model.items.compactMap(\.sizeBytes)
            check(label + "«Размер файла» puts the largest first, and the arrow turns the order round", model.installed.filter.sort == .filesize && sizes == sizes.sorted(by: >),
                  sizes.prefix(4).map(String.init).joined(separator: ", "))
            _ = await click(window.directionButton, label + "the direction")
            let turned = model.items.compactMap(\.sizeBytes)
            check(label + "the direction arrow turns the order round", window.directionButton.title == "▼" && turned == turned.sorted(by: <) && model.installed.filter.descending, "")
            _ = await click(window.directionButton, label + "the direction back")
            _ = await choose(window.installedSortPopup, title: "Имя")
        } else {
            check(label + "«Размер файла» puts the largest first, and the arrow turns the order round", false, "the order is not offered")
        }
        // «Вид ▸»: three tile sizes, three page sizes.
        let view = window.viewMenu()
        check(label + "«Вид ▸» offers three tile sizes and three page sizes, the current ones ticked", view.items.map(\.title).filter { !$0.isEmpty }
            == ["Маленькие значки", "Средние значки", "Большие значки", "50 на страницу", "100 на страницу", "200 на страницу"]
            && view.items.filter { $0.state == .on }.map(\.title) == ["Средние значки", "100 на страницу"], view.items.map(\.title).joined(separator: ", "))
        _ = await pick(window.viewMenu(), "Большие значки")
        let large = (window.grid.collectionView.collectionViewLayout as? NSCollectionViewFlowLayout)?.itemSize
        check(label + "«Большие значки» makes the tiles larger and is kept", model.installed.tileSize == .large && window.grid.tileSize == .large
            && large == WallpaperCell.size(.large) && (try? model.library.store().tileSize()) == .large, "\(String(describing: large))")
        picture("round2-large-tiles")
        _ = await pick(window.viewMenu(), "50 на страницу")
        check(label + "«50 на страницу» is kept as the page size", model.installed.perPage == 50 && (try? model.library.store().resultsPerPage()) == 50
            && window.pager.isHidden == (model.installed.pageCount <= 1), "\(model.installed.perPage) a page, \(model.installed.pageCount) page(s)")
        _ = await pick(window.viewMenu(), "Средние значки")
        _ = await pick(window.viewMenu(), "100 на страницу")

        // MARK: The playlist strip

        let strip = window.stripView
        window.grid.select(itemID: clip.id)
        await settle()
        check(label + "an empty strip: «Плейлист», «Добавить обои», nothing to save, configure or clear", strip.titleLabel.stringValue == "Плейлист"
            && strip.toggleButton.title == "Добавить обои" && strip.toggleButton.isEnabled && !strip.saveButton.isEnabled && !strip.configureButton.isEnabled
            && strip.clearButton.isHidden && strip.view.thumbs.isEmpty, strip.titleLabel.stringValue)
        // The box of a tile ticks it, and «В плейлист» → «Плейлист монитора» puts the ticked one
        // into the display's playlist (1.1.1 touch-up); «Добавить обои» for the selection.
        window.grid.togglePlaylist(itemID: clip.id)
        await settle()
        check(label + "the box of a tile ticks it: the row «Отмечено: 1» shows", window.tickedKeys == [clip.id] && !window.tickBar.isHidden, window.tickCountLabel.stringValue)
        runTickCommand(Text.ticksIntoMonitor)
        await settle()
        window.grid.select(itemID: other.id)
        await settle()
        _ = await click(strip.toggleButton, label + "«Добавить обои»")
        let sent = playlistSent(agent)
        check(label + "the playlist belongs to the display and starts with Windows' defaults: timer, 60 minutes, random, a fade of 1.5 s",
              strip.view.thumbs.map(\.key) == [clip.id, other.id] && sent?["mode"] as? String == "timer" && sent?["interval"] as? Int == 3600
                && sent?["order"] as? String == "shuffle" && sent?["transition"] as? String == "fade" && sent?["transitionSeconds"] as? Double == 1.5
                && sentKeys(agent) == [clip.id, other.id] && model.displays.first?.playsStrip == true,
              "sent \(sent?["mode"] ?? "nothing") \(sent?["interval"] ?? "") \(sent?["order"] ?? ""); \(messageText)")
        // In the whole self-test the library holds more wallpapers than the grid shows at once: the
        // tile is scrolled into view (the selection stays) before its check box is looked at.
        if let index = window.grid.items.firstIndex(where: { $0.id == clip.id }) {
            window.grid.collectionView.scrollToItems(at: [IndexPath(item: index, section: 0)], scrollPosition: .centeredVertically)
            window.grid.collectionView.layoutSubtreeIfNeeded()
        }
        check(label + "the strip shows the thumbnails, the ticks are gone, the button turns into «Удалить обои»", strip.titleLabel.stringValue == "Плейлист — (2)"
            && window.tickedKeys.isEmpty && window.grid.cell(itemID: clip.id)?.playlistBox.state == .off && strip.toggleButton.title == "Удалить обои" && strip.saveButton.isEnabled
            && strip.configureButton.isEnabled && !strip.clearButton.isHidden && strip.modeLabel.stringValue == "По таймеру: 1 ч · случайно",
              "\(strip.titleLabel.stringValue); \(strip.modeLabel.stringValue)")
        picture("round2-strip")
        // Drag to reorder is the same action as this call; the × of a thumbnail.
        if let last = strip.view.thumbs.last {
            strip.move(entryID: last.entryID, to: 0)
            await settle()
            check(label + "a thumbnail moved to the front is the first one the agent gets", strip.view.thumbs.map(\.key) == [other.id, clip.id] && sentKeys(agent) == [other.id, clip.id],
                  sentKeys(agent).joined(separator: ", "))
            strip.remove(entryID: last.entryID)
            await settle()
            check(label + "the × takes one thumbnail out, and «Сохранить» needs two", strip.view.thumbs.map(\.key) == [clip.id] && sentKeys(agent) == [clip.id]
                && !strip.saveButton.isEnabled, "\(strip.view.thumbs.count) left")
        }
        window.grid.togglePlaylist(itemID: other.id)
        runTickCommand(Text.ticksIntoMonitor)
        await settle()
        // «Сохранить», «Загрузить», deleting a saved playlist asks.
        // The whole self-test reaches this with the saved playlists of its earlier steps.
        let savedBefore = Set(model.savedPlaylistNames.filter { $0 != "Вечер" })
        type("Вечер")
        _ = await click(strip.saveButton, label + "«Сохранить»")
        check(label + "«Сохранить» keeps the playlist under a name, and «Загрузить» and the places list it", Set(model.savedPlaylistNames) == savedBefore.union(["Вечер"]) && strip.loadMenuTitles.contains("Вечер")
            && window.collectionPopup.item(at: window.placeIndex(.playlist("Вечер")))?.title.hasPrefix("Вечер") == true
            && strip.titleLabel.stringValue == "Плейлист «Вечер» — (2)" && messageText == Text.stripSaved("Вечер", replaced: false), messageText)
        _ = await click(strip.clearButton, label + "«Очистить»")
        check(label + "«Очистить» empties the display's playlist at once and leaves the saved one", strip.view.thumbs.isEmpty && Set(model.savedPlaylistNames) == savedBefore.union(["Вечер"])
            && model.displays.first?.playlist == nil && model.displays.first?.wallpaper != nil, messageText)
        _ = await pick(strip.loadButton.menu, "Вечер")
        check(label + "«Загрузить» puts a copy of the saved playlist on the display", strip.view.thumbs.count == 2 && sentKeys(agent).count == 2
            && model.displays.first?.playsStrip == true, messageText)
        // «Настроить»: Wallpaper Engine's dialog.
        _ = await click(strip.configureButton, label + "«Настроить»")
        if let settings = window.stripSettings?.panel {
            check(label + "«Настройка плейлиста» offers Wallpaper Engine's five ways to change, the timer and its switches",
                  settings.modeTitles == ["При входе в систему", "По таймеру", "Время суток", "День недели", "Никогда"] && settings.modePopup.titleOfSelectedItem == "По таймеру"
                    && settings.hoursField.stringValue == "1" && settings.minutesField.stringValue == "0" && settings.orderPopup.titleOfSelectedItem == "Случайно"
                    && settings.transitionField.stringValue == "1500" && !settings.videoEndCheckbox.isHidden && settings.introCheckbox.isHidden,
                  settings.modeTitles.joined(separator: ", "))
            picture("round2-playlist-settings", view: settings)
            settings.modePopup.selectItem(withTitle: "Время суток")
            await press(settings.modePopup)
            let hidden = settings.videoEndCheckbox.isHidden && settings.hoursField.superview?.isHidden == true
            _ = await click(settings.okButton, label + "«ОК» of «Настройка плейлиста»")
            check(label + "«Время суток»: the agent gets the mode, and each thumbnail says its part of the day", hidden && playlistSent(agent)?["mode"] as? String == "daytime"
                && strip.view.thumbs.map(\.caption) == ["00:00–12:00", "12:00–24:00"] && strip.modeLabel.stringValue == "Время суток",
                  "\(strip.view.thumbs.map { $0.caption ?? "-" }); \(messageText)")
            if let first = strip.view.thumbs.first {
                type("08:00")
                window.askDayEnd(first.entryID)
                await settle()
                let items = playlistSent(agent)?["items"] as? [[String: Any]] ?? []
                check(label + "the end of a part of the day is typed, and travels to the agent as a share of the day",
                      strip.view.thumbs.map(\.caption) == ["00:00–08:00", "08:00–24:00"] && items.first?["dayEnd"] as? Double == 8.0 / 24 && items.last?["dayEnd"] == nil,
                      "\(strip.view.thumbs.map { $0.caption ?? "-" })")
                let menu = strip.menu(for: first, at: 0).items.map(\.title).filter { !$0.isEmpty }
                check(label + "the menu of a thumbnail has Wallpaper Engine's entries", menu.starts(with: ["Заменить подборкой", "Выбрать пресет", "Удалить пресет", "Задать конец отрезка…", "Удалить границу"]),
                      menu.joined(separator: ", "))
            }
            picture("round2-strip-daytime")
        } else {
            check(label + "«Настройка плейлиста» offers Wallpaper Engine's five ways to change, the timer and its switches", false, "no dialog")
        }
        // A saved playlist is deleted only after a question.
        reply = false
        _ = await pick(strip.loadButton.menu?.items.first { $0.submenu != nil }?.submenu, "Вечер")
        let kept = Set(model.savedPlaylistNames) == savedBefore.union(["Вечер"])
        reply = true
        _ = await pick(strip.loadButton.menu?.items.first { $0.submenu != nil }?.submenu, "Вечер")
        check(label + "deleting a saved playlist asks first", kept && Set(model.savedPlaylistNames) == savedBefore && strip.view.thumbs.count == 2, messageText)

        // MARK: «Настройки»

        window.showSettings(nil)
        await settle()
        if let sheet = window.settingsSheet {
            let panel = sheet.panel
            panel.update(model.settingsWindowView, busy: model.isBusy)
            check(label + "«Настройки» is a window of its own with three tabs, open on «Производительность»", sheet.isOpen && sheet.window.sheetParent == nil
                && (0..<panel.tabs.segmentCount).map { panel.tabs.label(forSegment: $0) ?? "" } == ["Производительность", "Общее", "О приложении"]
                && !panel.performance.isHidden && panel.general.isHidden && model.settingsBaseline != nil, "\(panel.tabs.segmentCount) tabs")
            check(label + "«Производительность»: the playback lists with Windows' labels, then «Качество» with its controls",
                  panel.performance.outline == ["Воспроизведение", "Другое приложение выбрано:", "Другое приложение развёрнуто:", "Другое приложение в полный экран:",
                                                "Монитор в спящем режиме:", "Ноутбук от батареи:", "Режим энергосбережения:", "Качество", "Кадров/сек.:",
                                                "Полноэкранное сглаживание:", "Пост-обработка:", "Разрешение текстуры:", "Тени:", "Объемные лучи:", "Отражения:",
                                                "Масштаб сцен:"]
                    && QualityPreset.allCases.map { panel.performance.presetButtons[$0]?.title ?? "" } == ["Низкое", "Среднее", "Высокое", "Ультра"],
                  panel.performance.outline.joined(separator: " | "))
            picture("round2-settings-performance", view: panel)
            if let popup = panel.row("whenFullscreen")?.popup, await choose(popup, title: "Остановить (освободить память)") {
                check(label + "a change of a list is a rule of the agent at once", agent.currentRules["whenFullscreen"] as? String == "stop"
                    && agent.lastRequest(named: "set-rules")?["rules"] as? [String: String] == ["whenFullscreen": "stop"], messageText)
            } else {
                check(label + "a change of a list is a rule of the agent at once", false, "no list «Другое приложение в полный экран»")
            }
            if let low = panel.performance.presetButtons[.low] {
                _ = await click(low, label + "«Низкое»")
                let rules = agent.currentRules
                check(label + "«Низкое» writes Wallpaper Engine's seven values in one request", rules["fps"] as? Int == 10 && rules["msaa"] as? String == "none"
                    && rules["postprocessing"] as? String == "disabled" && rules["shadows"] as? String == "low" && rules["reflection"] as? Bool == false
                    && (agent.lastRequest(named: "set-rules")?["rules"] as? [String: Any])?.count == 7, messageText)
            }
            panel.showTab(1)
            panel.update(model.settingsWindowView, busy: model.isBusy)
            check(label + "«Общее»: the start at login, «Защита от сбоев», the sound with its state and buttons, the screensaver, the Steam row",
                  // 1.1.0: «Внешний вид» stands first.
                  panel.general.outline.starts(with: ["Внешний вид", "Тема:", "Оформление окна:", "Падающий снег", "Автоматический запуск", "Запускать при входе в систему", "Защита от сбоев:", "Звук", "Вывод звука:", "Реакция на звук",
                                                      "Громкость записи:", "Порог записи:", "Заставка", "Steam"])
                    && !panel.audioStateLabel.stringValue.isEmpty && !panel.askPermissionButton.isHidden && !panel.screensaverButton.isHidden
                    && panel.shown.steamLines == model.steamRowLines, panel.general.outline.joined(separator: " | "))
            picture("round2-settings-general", view: panel)
            panel.showTab(2)
            check(label + "«О приложении»: the version, what this program is, the state of the wallpapers, «Диагностика запуска», «Удалить…»",
                  panel.versionLabel.stringValue == Text.settingsVersion(appVersionText) && !panel.engineLabel.stringValue.isEmpty
                    && panel.diagnosticsButton.title == "Диагностика запуска" && panel.uninstallButton.title == "Удалить…", panel.versionLabel.stringValue)
            picture("round2-settings-about", view: panel)
            // «Отмена» puts back what the window opened with.
            _ = await click(panel.cancelButton, label + "«Отмена» of «Настройки»")
            let rules = agent.currentRules
            check(label + "«Отмена» puts every value back to what the window opened with", !sheet.isOpen && rules["whenFullscreen"] as? String == "pause"
                && rules["fps"] as? Int == 30 && rules["shadows"] as? String == "medium" && rules["reflection"] as? Bool == true && model.settingsBaseline == nil,
                  "whenFullscreen \(rules["whenFullscreen"] ?? "?"), fps \(rules["fps"] ?? "?"); \(messageText)")
            // A control exists only when the agent lists its capability.
            agent.setCapability("quality", listed: false)
            agent.setCapability("playback-rules", listed: false)
            await model.refresh(includeJob: false)
            window.showSettings(nil)
            await settle()
            panel.update(model.settingsWindowView, busy: model.isBusy)
            check(label + "without the capabilities the lists, the quality buttons and «Защита от сбоев» are not there",
                  panel.row("msaa") == nil && panel.row("whenFocused") == nil && panel.row("safeMode") == nil && panel.performance.presetButtons.isEmpty
                    && panel.row("fps") != nil && panel.row("onBattery") != nil, panel.performance.outline.joined(separator: " | "))
            window.closeSettings()
            agent.setCapability("quality", listed: true)
            agent.setCapability("playback-rules", listed: true)
            await model.refresh(includeJob: false)
            await settle()
        } else {
            check(label + "«Настройки» is a window of its own with three tabs, open on «Производительность»", false, "no window")
        }

        // MARK: «Мониторы» as an overlay

        window.showMonitors(nil)
        await settle()
        if let monitors = window.monitorsSheet {
            check(label + "«Мониторы» is an overlay of the window, not a sheet", monitors.isOpen && !window.monitorsOverlay.isHidden && monitors.window.sheetParent == nil
                && monitors.panel.window === window.window && monitors.panel.removeButton.title == "Удалить обои" && monitors.panel.changeButton.title == "Сменить обои",
                  "overlay hidden: \(window.monitorsOverlay.isHidden)")
            let row = window.displayRows.first
            check(label + "a display's row has pause, sound, the playlist steps, and «Стоп» with an agent that takes it", row?.stopPlaybackButton.isHidden == false
                && row?.playButton.isHidden == true && row?.previousButton.isEnabled == false, "stop hidden: \(row?.stopPlaybackButton.isHidden ?? true)")
            picture("round2-monitors")
            if let stop = row?.stopPlaybackButton {
                _ = await click(stop, label + "«Стоп»")
                check(label + "«Стоп» stops playback and keeps the wallpaper chosen; «Играть» goes on", model.displays.first?.isStopped == true
                    && model.displays.first?.wallpaper != nil && row?.playButton.isHidden == false, messageText)
                if let play = row?.playButton { _ = await click(play, label + "«Играть»") }
            }
            _ = await click(monitors.panel.removeButton, label + "«Удалить обои»")
            check(label + "«Удалить обои» takes the wallpaper off at once and keeps the display's playlist in the library", model.displays.first?.wallpaper == nil
                && model.displays.first?.playlist == nil && model.strip?.exists == true && strip.view.thumbs.count == 2, messageText)
            window.monitorsOverlay.onBackgroundClick?()
            await settle()
            check(label + "a click beside the overlay closes it", !monitors.isOpen && window.monitorsOverlay.isHidden, "")
        } else {
            check(label + "«Мониторы» is an overlay of the window, not a sheet", false, "no panel")
        }

        // MARK: Details and properties

        window.grid.click(itemID: clip.id)
        await settle()
        _ = await waitUntil { self.model.settingsView?.itemID == clip.id }
        await settle()
        let details = window.settingsPanel
        let volume = details.optionRow(.volume), scaling = details.optionRow(.scaling)
        check(label + "the preview stands at the top of the details, «Громкость» inside «Свойства» at 100 % of the stand-in's default",
              !details.previewView.isHidden == (clip.previewPath != nil || clip.videoPath != nil) && volume?.isHidden == false && volume?.superview === scaling?.superview,
              "preview hidden: \(details.previewView.isHidden)")
        check(label + "«Выравнивание» has Windows' five labels", scaling?.popup?.itemTitles == ["Заполнить", "Заполнение", "Центр", "Растянуть", "Свободный"]
            && details.optionRow(.position)?.isHidden == false && details.optionRow(.zoom)?.isHidden == true, scaling?.popup?.itemTitles.joined(separator: ", ") ?? "none")
        if await choose(scaling?.popup, title: "Свободный") {
            check(label + "«Свободный» brings «Горизонтально», «Вертикально» and «Увеличить», and takes «Позиция» away", details.optionRow(.panX)?.isHidden == false
                && details.optionRow(.panY)?.isHidden == false && details.optionRow(.zoom)?.isHidden == false && details.optionRow(.position)?.isHidden == true
                && (agent.lastRequest(named: "set-options")?["options"] as? [String: Any])?["scaling"] as? String == "free", messageText)
            picture("round2-details-free")
            _ = await choose(scaling?.popup, title: "Заполнить")
        } else {
            check(label + "«Свободный» brings «Горизонтально», «Вертикально» and «Увеличить», and takes «Позиция» away", false, "the alignment is not offered")
        }
        // Our own rows are in one closed group at the end.
        let fps = details.optionRow(.fps)
        let closed = !details.ownGroupOpen && details.ownGroupButton.label == "Дополнительно (Mac)" && !details.ownGroupButton.isOpen && fps?.superview?.isHidden == true
        await press(details.ownGroupButton)
        check(label + "our own rows (network, frame limit, engine) are in one group that is closed until it is clicked", closed && details.ownGroupOpen
            && details.ownGroupButton.isOpen && details.ownGroupButton.image != nil && fps?.superview?.isHidden == false && details.enginePopup.superview?.superview === fps?.superview,
              details.ownGroupButton.title)
        await press(details.ownGroupButton)
        // A wallpaper whose properties come in groups: each group folds under its header.
        let source = delegate.paths.supportDirectory.appendingPathComponent("selftest-round2/grouped", isDirectory: true)
        try? FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        let project = #"{"type":"web","file":"index.html","title":"Группы свойств","general":{"supportsaudioprocessing":true,"properties":{"light":{"order":1,"text":"Свет","type":"group"},"glow":{"order":2,"text":"Glow","type":"bool","value":true},"paint":{"order":3,"text":"Цвет","type":"group"},"tint":{"order":4,"text":"Tint","type":"slider","min":0,"max":10,"value":3}}}}"#
        try? Data(project.utf8).write(to: source.appendingPathComponent("project.json"))
        try? Data("<html><body></body></html>".utf8).write(to: source.appendingPathComponent("index.html"))
        window.addURLs([source])
        await settle()
        if let grouped = entry(titled: "Группы свойств") {
            window.grid.select(itemID: grouped.id)
            await settle()
            _ = await waitUntil { self.model.settingsView?.itemID == grouped.id }
            await settle()
            let headers = details.groupButtons
            let glow = details.row(named: "glow"), tint = details.row(named: "tint")
            let folded = headers.count == 2 && headers["light"]?.label == "Свет" && headers["light"]?.isOpen == false && glow?.isHidden == true && tint?.isHidden == true
            if let header = headers["light"] { await press(header) }
            check(label + "a group of properties is closed until its header is clicked", folded && details.groupButtons["light"]?.isOpen == true && glow?.isHidden == false
                && tint?.isHidden == true && details.openGroupNames == ["light"], headers.values.map(\.title).sorted().joined(separator: ", "))
            check(label + "«Запись звука» is offered for a wallpaper that declares that it reads the sound", details.optionRow(.audio)?.isHidden == false
                && window.grid.selectedItem?.id == grouped.id && model.settingsSubject?.declaresAudio == true, "")
            picture("round2-details-groups")
        } else {
            check(label + "a group of properties is closed until its header is clicked", false, "the item was not imported: \(messageText)")
        }

        // MARK: «Ваши пресеты»

        window.grid.click(itemID: clip.id)
        await settle()
        _ = await waitUntil { self.model.settingsView?.itemID == clip.id }
        await settle()
        await model.perform(.setOption(itemID: clip.id, name: .flip, value: .bool(true))).value
        await settle()
        window.presetRequest(.applyToAll(itemID: clip.id))
        await settle()
        if let sheet = window.applyToAllSheet {
            let rows = sheet.panel.shown?.rows ?? []
            check(label + "«Применить ко всем обоям» has a box per shared option with its value; the rate is not ticked",
                  sheet.isOpen && rows.contains { $0.id == "volume" } && rows.contains { $0.id == "scaling" } && sheet.panel.boxes["rate"]?.state == .off
                    && sheet.panel.boxes["volume"]?.state == .on && sheet.panel.allButton.title == "Обновить все обои и значения по умолчанию"
                    && sheet.panel.selectionButton.title == "Обновить выбранные обои: (1)" && sheet.panel.okButton.isEnabled,
                  rows.map { Text.applyToAllRow($0.label, $0.value) }.joined(separator: ", "))
            picture("round2-apply-to-all", view: sheet.panel)
            for (id, box) in sheet.panel.boxes { box.state = id == "flip" ? .on : .off }
            await press(sheet.panel.boxes["flip"] ?? sheet.panel.okButton)
            _ = await click(sheet.panel.okButton, label + "«ОК» of «Применить ко всем обоям»")
            let defaults = try? model.library.store().defaultOptions()
            check(label + "the ticked option becomes every wallpaper's and the default for new ones", defaults?.names == [.flip] && !sheet.isOpen
                && messageText.hasPrefix("Настроек скопировано: 1."), messageText)
        } else {
            check(label + "«Применить ко всем обоям» has a box per shared option with its value; the rate is not ticked", false, "no dialog")
        }
        let copiedBefore = copied().count
        _ = await click(details.shareButton, label + "«Поделиться JSON'ом»")
        if let sheet = window.sharePresetSheet, sheet.isOpen {
            let text = sheet.panel.textView.string
            let object = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any]
            check(label + "«Поделиться пресетом» shows Wallpaper Engine's flat JSON of the current values", object != nil && object?["volume"] != nil
                && object?["alignment"] != nil && sheet.panel.okButton.isEnabled && sheet.panel.errorLabel.isHidden, String(text.prefix(160)))
            picture("round2-share-preset", view: sheet.panel)
            _ = await click(sheet.panel.copyButton, label + "«Копировать»")
            let base64 = copied().count == copiedBefore + 1 ? copied().last : nil
            check(label + "«Копировать» puts Base64 of the text on the clipboard, as Wallpaper Engine does",
                  base64.flatMap { Data(base64Encoded: $0) }.map { String(decoding: $0, as: UTF8.self) } == text, messageText)
            sheet.panel.paste("{ not json")
            let refused = !sheet.panel.okButton.isEnabled && !sheet.panel.errorLabel.isHidden
            sheet.panel.paste(#"{"volume": 25}"#)
            _ = await click(sheet.panel.okButton, label + "«ОК» of «Поделиться пресетом»")
            let saved = try? model.library.savedSettings(key: clip.id).options.volume
            check(label + "a pasted text is checked while it stands in the field, and «ОК» applies it as a preset", refused && saved == 0.25 && !sheet.isOpen
                && model.sharedPreset == nil, "volume \(String(describing: saved)); \(messageText)")
        } else {
            check(label + "«Поделиться пресетом» shows Wallpaper Engine's flat JSON of the current values", false, "no dialog: \(messageText)")
        }

        // MARK: «Безопасный запуск», «Открыть обои ▾», the agent's menu

        var asked: [SafeStartQuestion] = []
        window.askSafeStart = { question, decide in
            asked.append(question)
            decide(SafeStartAnswer(restore: true, protect: question.protect))
        }
        agent.setRestoreSkipped("the agent ended abnormally twice in a row (stand-in)")
        await model.refresh(includeJob: false)
        await settle()
        _ = await waitUntil { agent.restoreCount == 1 }
        await settle()
        check(label + "«Безопасный запуск» is asked once when the wallpapers were not restored, and «ОК» sends restore", asked.count == 1 && asked.first?.protect == true
            && asked.first?.offersProtection == true && agent.restoreCount == 1 && model.safeStart == nil && messageText == Text.safeStartRestored, messageText)
        check(label + "the bottom bar has «Открыть обои ▾» with «Открыть оффлайн обои»", window.openWallpaperButton.itemTitles.prefix(2) == ["Открыть обои", "Открыть оффлайн обои (анимированные)"]
            // Round 3 adds «Открыть фоновое изображение», hidden without the agent's `image`.
            && window.openWallpaperButton.item(withTitle: Text.openPictureItem)?.isHidden == true
            && window.openWallpaperButton.superview === window.okButton.superview, window.openWallpaperButton.itemTitles.joined(separator: ", ")
                + "; picture entry hidden \(window.openWallpaperButton.item(withTitle: Text.openPictureItem)?.isHidden == true), image listed \(model.offersPicture)")
        let offline = delegate.paths.supportDirectory.appendingPathComponent("selftest-round2/offline", isDirectory: true)
        try? FileManager.default.createDirectory(at: offline, withIntermediateDirectories: true)
        try? Data(#"{"type":"web","file":"index.html","title":"Оффлайн обои"}"#.utf8).write(to: offline.appendingPathComponent("project.json"))
        try? Data("<html><body></body></html>".utf8).write(to: offline.appendingPathComponent("index.html"))
        window.chooseOfflineFiles = { take in take([offline]) }
        _ = await pick(window.openWallpaperButton.menu, "Открыть оффлайн обои (анимированные)")
        let opened = entry(titled: "Оффлайн обои")
        check(label + "«Открыть оффлайн обои» imports the wallpaper into «Мои обои» and shows it on the display", opened?.origin == .local
            && opened?.folderPath != nil && model.displays.first?.wallpaper?.source == opened?.folderPath, messageText)
        await model.writeCatalogue()
        let catalogue = delegate.paths.agentCatalogue
        let mode = (try? FileManager.default.attributesOfItem(atPath: catalogue.path))?[.posixPermissions] as? NSNumber
        let written = (try? Data(contentsOf: catalogue)).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
        let recent = (written?["recent"] as? [[String: Any]] ?? []).compactMap { $0["title"] as? String }
        check(label + "the agent's menu is told about the wallpapers shown last in agent-catalog.json, readable by the owner alone", mode?.intValue == 0o600
            && recent.first == "Оффлайн обои" && written?["playlists"] is [Any], "mode \(String(mode?.intValue ?? 0, radix: 8)); recent \(recent.prefix(3))")
        picture("round2-window")
        // Left as it was found for the steps that follow.
        _ = await model.perform(.stop(display: nil)).value
        _ = clipFolder
        if let grouped = entry(titled: "Группы свойств"), let offlineItem = opened {
            reply = true
            await model.perform(.removeItems([grouped.id, offlineItem.id])).value
        }
        try? FileManager.default.removeItem(at: delegate.paths.supportDirectory.appendingPathComponent("selftest-round2", isDirectory: true))
        await settle()
    }
}
