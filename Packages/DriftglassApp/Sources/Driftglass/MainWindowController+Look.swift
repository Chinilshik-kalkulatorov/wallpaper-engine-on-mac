import AppKit
import DriftglassCore

// 1.1.0 (docs/02-architecture.md, "Increment 12 contract"): the window as Wallpaper Engine on
// Windows. The tab bar with «Установлено ▾» inside its tab; the side panels that hide and are
// remembered («Фильтры» on the left, the details on the right, the main menu's «Вид»); the
// skins «Обычная», «Зимняя», «Авто по сезону» with the falling snow; a symbol on every button;
// the header that keeps only the symbols of its right-hand buttons in a narrow window; what the
// tab «Мастерская» asks ahead while it is on screen.

extension MainWindowController {
    // MARK: - Wiring

    func wireLook() {
        tabBar.onChoose = { [weak self] pane in self?.tabChosen(pane) }
        tabBar.menuProvider = { [weak self] in self?.installedTabMenu() ?? NSMenu() }
        installedDetailsToggle.target = self
        installedDetailsToggle.action = #selector(toggleInstalledDetails(_:))
        workshopGrid.onHover = { [weak self] id in self?.model.perform(.workshopHover(id)) }
        workshopGrid.onSubscribe = { [weak self] id in self?.subscribeAsking(id) }
        workshopGrid.pictures.onPageLoaded = { [weak self] in
            guard let self, self.pane == .workshop else { return }
            self.model.perform(.workshopPrefetch)
        }
        // No animation off screen (the self-test) or under «Уменьшение движения».
        let animation: TimeInterval = live && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0.2 : 0
        workshopGrid.panelAnimation = animation
        settingsPanel.capped = true
        filterColumn.capped = true
        if live {
            let center = NotificationCenter.default
            let workspace = NSWorkspace.shared.notificationCenter
            func observe(_ center: NotificationCenter, _ name: Notification.Name, _ object: Any?, _ block: @escaping @MainActor (MainWindowController) -> Void) {
                lookObservers.append(center.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        block(self)
                    }
                })
            }
            // The snow holds still while the window is not seen.
            for name in [NSWindow.didChangeOcclusionStateNotification, NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification] {
                observe(center, name, window) { $0.updateSeen() }
            }
            for name in [NSApplication.didHideNotification, NSApplication.didUnhideNotification] {
                observe(center, name, nil) { $0.updateSeen() }
            }
            observe(workspace, NSWorkspace.screensDidSleepNotification, nil) { controller in
                controller.screensAsleep = true
                controller.updateSeen()
            }
            observe(workspace, NSWorkspace.willSleepNotification, nil) { controller in
                controller.screensAsleep = true
                controller.updateSeen()
            }
            for name in [NSWorkspace.screensDidWakeNotification, NSWorkspace.didWakeNotification] {
                observe(workspace, name, nil) { controller in
                    controller.screensAsleep = false
                    controller.updateSeen()
                }
            }
            // «Авто по сезону» follows the calendar: a new day may be the first of December.
            observe(center, Notification.Name.NSCalendarDayChanged, nil) { $0.applyLook() }
            observe(workspace, NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, nil) { $0.applyLook() }
        }
    }

    /// The displays sleep (the snow holds still).
    var screensAsleep: Bool {
        get { backdropScreensAsleep }
        set { backdropScreensAsleep = newValue }
    }

    func updateSeen() {
        let seen = window.occlusionState.contains(.visible) && !window.isMiniaturized && !NSApp.isHidden && !screensAsleep
        backdrop.setSeen(seen)
        // Review fix: the animated previews of the grid stop while the window is not seen (a
        // self-test window is never on the screen: it counts as seen).
        previewsSeen = seen || !live
        grid.setPreviewsSeen(pane == .library && previewsSeen)
        sendWorkshopVisibility()
    }

    // MARK: - The tabs

    func tabChosen(_ index: Int) {
        guard let chosen = Pane(rawValue: index) else { return }
        // A click on the active «Установлено» while the grid chooses the screensaver goes back to
        // the wallpapers (as on Windows).
        if chosen == .library, pane == .library, model.screensaverMode {
            model.perform(.installedScreensaverMode(false))
            return
        }
        tabs.selectedSegment = chosen.rawValue
        tabChanged(nil)
    }

    /// «Настроить обои» and «Настроить заставку», the one of the current mode ticked.
    func installedTabMenu() -> NSMenu {
        let menu = NSMenu(title: Text.tabLibrary)
        menu.autoenablesItems = false
        let wallpapers = menu.addItem(withTitle: Text.installedMenuWallpapers, action: #selector(installedWallpapersChosen(_:)), keyEquivalent: "")
        wallpapers.target = self
        wallpapers.state = model.screensaverMode ? .off : .on
        let screensaver = menu.addItem(withTitle: Text.installedMenuScreensaver, action: #selector(installedScreensaverChosen(_:)), keyEquivalent: "")
        screensaver.target = self
        screensaver.state = model.screensaverMode ? .on : .off
        return menu
    }

    // MARK: - Drawing

    /// «Подписаться» of one file: a preset whose base the library lacks asks «Подписаться на
    /// оба?» first (the one-click way subscribes only the id it is given).
    func subscribeAsking(_ id: String) {
        // Without the one-click way Steam's own page asks about required items.
        guard model.steamUGC != nil else {
            model.perform(.workshopSubscribe([id]))
            return
        }
        pendingQuestion = Task { [weak self] in
            guard let self else { return }
            guard let question = await self.model.presetBaseQuestion(for: id) else {
                self.model.perform(.workshopSubscribe([id]))
                return
            }
            self.ask(Confirmation(title: question.title, text: question.text, button: question.button)) { [weak self] both in
                guard both else { return }
                self?.model.perform(.workshopSubscribePreset(preset: id, base: question.base))
            }
        }
    }

    func renderLook(pane: Pane) {
        // One click: «Отписаться…» of the installed details asks and acts here as well.
        // 1.1.1 touch-up: the button says «✓ Вы подписаны» as in Wallpaper Engine; a click unsubscribes.
        if model.steamUGC != nil, settingsPanel.onUnsubscribe == nil {
            settingsPanel.onUnsubscribe = { [weak self] id in self?.askUnsubscribe(id) }
            settingsPanel.unsubscribeButton.toolTip = Text.buttonUnsubscribeOneClick
        } else if model.steamUGC == nil, settingsPanel.onUnsubscribe != nil {
            settingsPanel.onUnsubscribe = nil
            settingsPanel.unsubscribeButton.toolTip = Text.unsubscribeTip
        }
        tabBar.selected = pane.rawValue
        tabBar.screensaverMode = model.screensaverMode
        // No counts on «Фильтры» (1.1.1 touch-up): a filter in force fills its picture and tints it.
        filtersButton.contentTintColor = (model.installed.panelShown || model.installed.isFiltering) ? Palette.accent : nil
        filtersButton.image = Look.filtersImage(filtering: model.installed.isFiltering)
        installedDetailsToggle.contentTintColor = model.panelShown(.installedRight) ? Palette.accent : nil
        sendWorkshopVisibility()
        Look.decorate(window.contentView ?? dropView)
        if let face = targetPopup.itemArray.first, face.image == nil {
            for item in targetPopup.itemArray { item.image = Look.symbol("display", item.title) }
        }
        // After the decoration (which may give a header button its symbol and position anew), and
        // at the first drawing, when no resize has been seen yet (the window opens at 1200 pt).
        updateHeaderCompaction()
    }

    /// Tells the model whether the tab «Мастерская» is on screen (only then is anything asked
    /// ahead). The self-test's window is never on screen and counts as seen.
    func sendWorkshopVisibility() {
        let seen = live ? (window.isVisible && window.occlusionState.contains(.visible) && !window.isMiniaturized) : true
        let visible = seen && pane == .workshop && !model.workshop.showsSteamPages
        guard workshopVisibilitySent != visible else { return }
        workshopVisibilitySent = visible
        model.perform(.workshopVisibility(visible))
    }

    // MARK: - The panels

    /// The duration of a panel's animation: none off screen or under «Уменьшение движения».
    var panelAnimationDuration: TimeInterval {
        live && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0.2 : 0
    }

    /// Shows or hides the filter column and the details of «Установлено» (stack views: a hidden
    /// view gives its room to the grid).
    func setInstalledPanels(left: Bool, right: Bool) {
        guard left != installedLeftShown || right != installedRightShown || filterColumn.isHidden == left || settingsPanel.isHidden == right else { return }
        installedLeftShown = left
        installedRightShown = right
        let apply = { [self] in
            filterColumn.isHidden = !left
            settingsPanel.isHidden = !right
            filterColumn.alphaValue = left ? 1 : 0
            settingsPanel.alphaValue = right ? 1 : 0
        }
        let duration = panelAnimationDuration
        guard duration > 0, window.isVisible else {
            apply()
            grid.collectionView.collectionViewLayout?.invalidateLayout()
            return
        }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = duration
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            context.allowsImplicitAnimation = true
            apply()
            self.dropView.layoutSubtreeIfNeeded()
        }, completionHandler: {
            MainActor.assumeIsolated { self.grid.collectionView.collectionViewLayout?.invalidateLayout() }
        })
    }

    @objc func toggleInstalledDetails(_ sender: Any?) { model.perform(.togglePanel(PanelKey.installedRight.rawValue)) }

    /// «Вид → Скрыть/Показать фильтры»: the left panel of the tab that shows.
    @objc func toggleFiltersFromMenu(_ sender: Any?) {
        switch pane {
        case .library: model.perform(.togglePanel(PanelKey.installedLeft.rawValue))
        case .workshop: model.perform(.togglePanel(PanelKey.workshopLeft.rawValue))
        default: break
        }
    }

    /// «Вид → Скрыть/Показать подробности»: the right panel of the tab that shows.
    @objc func toggleDetailsFromMenu(_ sender: Any?) {
        switch pane {
        case .library: model.perform(.togglePanel(PanelKey.installedRight.rawValue))
        case .workshop: model.perform(.togglePanel(PanelKey.workshopRight.rawValue))
        default: break
        }
    }

    @objc func skinChosenFromMenu(_ sender: NSMenuItem) {
        guard let choice = sender.representedObject as? String else { return }
        model.perform(.setWindowSkin(choice))
    }

    /// The panels of the tab that shows: (left, right), nil on «Рекомендации».
    var shownTabPanels: (left: PanelKey, right: PanelKey)? {
        switch pane {
        case .library: return (.installedLeft, .installedRight)
        case .workshop: return (.workshopLeft, .workshopRight)
        default: return nil
        }
    }

    /// Brings the items of «Вид» up to date (the main menu asks before it opens).
    func updateViewMenu(_ menu: NSMenu) {
        let panels = shownTabPanels
        for item in menu.items {
            switch item.identifier?.rawValue {
            case "view.filters":
                let shown = panels.map { model.panelShown($0.left) } ?? true
                item.title = shown ? Text.menuHideFilters : Text.menuShowFilters
                item.isEnabled = panels != nil
            case "view.details":
                let shown = panels.map { model.panelShown($0.right) } ?? true
                item.title = shown ? Text.menuHideDetails : Text.menuShowDetails
                item.isEnabled = panels != nil
            case "view.theme":
                for skin in item.submenu?.items ?? [] { skin.state = (skin.representedObject as? String) == model.windowState.skin ? .on : .off }
            default:
                break
            }
        }
    }

    /// The menu «Вид» of the main menu (between «Правка» and «Обои»).
    func makeViewMenu() -> NSMenu {
        let menu = NSMenu(title: Text.menuView)
        menu.autoenablesItems = false
        let filters = NSMenuItem(title: Text.menuHideFilters, action: #selector(toggleFiltersFromMenu(_:)), keyEquivalent: "s")
        filters.keyEquivalentModifierMask = [.control, .command]
        filters.identifier = NSUserInterfaceItemIdentifier("view.filters")
        filters.target = self
        filters.image = Look.symbol("sidebar.left", Text.menuHideFilters)
        menu.addItem(filters)
        let details = NSMenuItem(title: Text.menuHideDetails, action: #selector(toggleDetailsFromMenu(_:)), keyEquivalent: "i")
        details.keyEquivalentModifierMask = [.control, .command]
        details.identifier = NSUserInterfaceItemIdentifier("view.details")
        details.target = self
        details.image = Look.symbol("sidebar.right", Text.menuHideDetails)
        menu.addItem(details)
        menu.addItem(.separator())
        let theme = NSMenuItem(title: Text.menuTheme, action: nil, keyEquivalent: "")
        theme.identifier = NSUserInterfaceItemIdentifier("view.theme")
        theme.image = Look.symbol("snowflake", Text.menuTheme)
        let skins = NSMenu(title: Text.menuTheme)
        for choice in WindowSkin.choices {
            let item = NSMenuItem(title: Text.skinChoice(choice), action: #selector(skinChosenFromMenu(_:)), keyEquivalent: "")
            item.representedObject = choice
            item.target = self
            skins.addItem(item)
        }
        theme.submenu = skins
        menu.addItem(theme)
        updateViewMenu(menu)
        return menu
    }

    // MARK: - The skin

    /// Puts the skin in effect on the window, the settings window and the backdrop: winter is
    /// dark, with a transparent title bar of the gradient's top colour; plain gives back the
    /// appearance «Оформление окна» asks for.
    func applyLook() {
        let skin = model.effectiveSkin
        Look.skin = skin
        Look.reduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        let winter = skin == .winter
        backdrop.isHidden = !winter
        backdrop.snowfall = model.windowState.snowfall
        for target in [window, settingsSheet?.window].compactMap({ $0 }) {
            if winter {
                target.appearance = NSAppearance(named: .darkAqua)
                target.titlebarAppearsTransparent = true
                target.backgroundColor = Palette.winterTop
            } else {
                target.appearance = themeAppearance
                target.titlebarAppearsTransparent = false
                target.backgroundColor = .windowBackgroundColor
            }
        }
        Look.post()
        dropView.needsDisplay = true
        settingsSheet?.panel.needsDisplay = true
        tabBar.needsDisplay = true
        backdrop.refreshSnow()
        if live { updateSeen() }
    }

    // MARK: - The header in a narrow window

    /// Below 1240 pt the right-hand buttons of the tab row keep only their symbols.
    /// Runs at every drawing and resize: each button is set to what the width asks, whatever set
    /// it before (cheap: four buttons, and only those that differ are touched).
    func updateHeaderCompaction() {
        let compact = window.frame.width < 1240
        compactHeader = compact
        for button in [monitorsButton, settingsButton, addButton, reloadButton] {
            // A button without its symbol yet keeps its title.
            let wanted: NSControl.ImagePosition = compact && button.image != nil ? .imageOnly : .imageLeading
            if button.imagePosition != wanted { button.imagePosition = wanted }
            if compact, button.toolTip == nil || button.toolTip?.isEmpty == true { button.toolTip = button.title }
        }
    }
}
