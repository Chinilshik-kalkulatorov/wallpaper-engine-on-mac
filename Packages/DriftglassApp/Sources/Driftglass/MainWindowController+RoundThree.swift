import AppKit
import DriftglassCore
import LibraryKit
import UniformTypeIdentifiers

// Increment 11, round 3: what the main window gains. The tab «Рекомендации»; «Установлено ▾ →
// Настроить заставку» with its bar; the banner of the active application rule; the profiles under
// «Мониторы»; «Открыть фоновое изображение»; the dialogs «Правила для приложений», «Горячие
// клавиши», «Заблокированные авторы», «Создать новый запрос» and the first-run wizard; the file
// chooser of a file or folder property. A sheet is put on screen only in a live run; the self-test
// drives the panels.

extension MainWindowController {
    // MARK: - Layout

    func buildRoundThreeLayout() {
        installedMenuButton.addItem(withTitle: "▾")
        installedMenuButton.addItem(withTitle: Text.installedMenuWallpapers)
        installedMenuButton.lastItem?.target = self
        installedMenuButton.lastItem?.action = #selector(installedWallpapersChosen(_:))
        installedMenuButton.addItem(withTitle: Text.installedMenuScreensaver)
        installedMenuButton.lastItem?.target = self
        installedMenuButton.lastItem?.action = #selector(installedScreensaverChosen(_:))
        installedMenuButton.bezelStyle = .rounded
        installedMenuButton.setContentHuggingPriority(.required, for: .horizontal)
        installedMenuButton.toolTip = Text.installedMenuScreensaver

        screensaverHint.lineBreakMode = .byTruncatingTail
        screensaverHint.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        screensaverHint.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        screensaverModeControl.target = self
        screensaverModeControl.action = #selector(screensaverModeChanged(_:))
        screensaverDoneButton.target = self
        screensaverDoneButton.action = #selector(screensaverDone(_:))
        let spacer = NSView()
        spacer.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        for view in [NSTextField(labelWithString: Text.installedMenuScreensaver + ":"), screensaverModeControl, screensaverHint, spacer,
                     screensaverDoneButton] as [NSView] {
            screensaverBar.addArrangedSubview(view)
        }
        screensaverBar.orientation = .horizontal
        screensaverBar.spacing = 10
        screensaverBar.isHidden = true

        appRuleBannerLabel.textColor = .systemOrange
        appRuleBannerLabel.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        appRuleBannerLabel.lineBreakMode = .byTruncatingTail
        appRuleBannerLabel.isHidden = true

        saveProfileButton.target = self
        saveProfileButton.action = #selector(saveProfilePressed(_:))
        loadProfileButton.addItem(withTitle: Text.buttonLoadProfile)
        deleteProfileButton.addItem(withTitle: Text.buttonDeleteProfile)
        for view in [saveProfileButton, loadProfileButton, deleteProfileButton] as [NSView] { profilesRow.addArrangedSubview(view) }
        profilesRow.orientation = .horizontal
        profilesRow.spacing = 8
    }

    func wireRoundThree() {
        explorePanel.onAction = { [weak self] action in self?.model.perform(action) }
        explorePanel.onAddRow = { [weak self] in self?.showExploreNewRow() }
        explorePanel.onUnsubscribe = { [weak self] id in self?.askUnsubscribe(id) }
        explorePanel.menuProvider = { [weak self] rowID, id in self?.exploreMenu(rowID: rowID, id: id) }
        model.onShowWorkshop = { [weak self] in self?.showPane(.workshop) }
        model.onThemeChange = { [weak self] in self?.applyTheme() }
        settingsPanel.onChooseFile = { [weak self] itemID, name, folder in self?.chooseFile(itemID: itemID, name: name, folder: folder) }
        // The editor of the application rules offers what runs now (no permission: the
        // workspace's list of running applications).
        model.runningApplications = MainWindowController.workspaceApplications
        applyTheme()
    }

    /// The ordinary applications that run now, as the editor of the application rules offers them.
    static func workspaceApplications() -> [RunningApplication] {
        RunningApplication.offered(NSWorkspace.shared.runningApplications.map { app in
            (bundleIdentifier: app.bundleIdentifier, name: app.localizedName, regular: app.activationPolicy == .regular)
        })
    }

    /// The window's appearance from «Оформление окна» of the wizard, and since 1.1.0 the skin
    /// (MainWindowController+Look.swift).
    func applyTheme() {
        applyLook()
    }

    /// The appearance «Оформление окна» asks for (a live run only: the self-test keeps the system's).
    var themeAppearance: NSAppearance? {
        guard live else { return nil }
        switch model.windowState.theme {
        case "light": return NSAppearance(named: .aqua)
        case "dark": return NSAppearance(named: .darkAqua)
        default: return nil
        }
    }

    // MARK: - Drawing

    func renderRoundThree(pane: Pane) {
        explorePanel.isHidden = pane != .explore
        if pane == .explore, !model.explore.opened { model.perform(.exploreOpen) }
        explorePanel.update(model: model, pictures: workshopGrid.pictures)
        // The banner of the application rule that holds now.
        let banner = model.appRuleBanner
        appRuleBannerLabel.stringValue = banner ?? ""
        appRuleBannerLabel.toolTip = banner
        appRuleBannerLabel.isHidden = banner == nil
        // «Установлено ▾ → Настроить заставку».
        let screensaver = model.screensaverGridView
        screensaverBar.isHidden = !screensaver.active || pane != .library
        screensaverModeControl.selectedSegment = screensaver.matchesWallpaper ? 0 : 1
        screensaverHint.stringValue = screensaver.hint
        screensaverHint.toolTip = screensaver.hint
        grid.screensaverKeys = screensaver.active ? screensaver.chosenKeys : []
        // «Открыть фоновое изображение» exists with the agent's still-picture kind.
        openWallpaperButton.item(withTitle: Text.openPictureItem)?.isEnabled = model.offersPicture
        openWallpaperButton.item(withTitle: Text.openPictureItem)?.isHidden = !model.offersPicture
        openWallpaperButton.autoenablesItems = false
        // The profiles under «Мониторы».
        let profiles = model.profilesView
        if profiles.names != profilesSignature {
            profilesSignature = profiles.names
            rebuildProfileMenus(profiles.names)
        }
        saveProfileButton.isEnabled = profiles.offered && !model.isBusy
        loadProfileButton.isEnabled = profiles.offered && !profiles.names.isEmpty && !model.isBusy
        deleteProfileButton.isEnabled = !profiles.names.isEmpty && !model.isBusy
        // The open dialogs.
        if let sheet = appRulesSheet, sheet.isOpen { sheet.panel.update(model.appRulesView, busy: model.isBusy) }
        if let sheet = hotkeysSheet, sheet.isOpen { sheet.panel.update(model.hotkeysView, busy: model.isBusy) }
        if let sheet = blockListSheet, sheet.isOpen { sheet.panel.update(model.blockedAuthors) }
        if model.wizardWanted, !model.isBusy, wizardSheet == nil, live, model.libraryLoaded { showWizard() }
    }

    private func rebuildProfileMenus(_ names: [String]) {
        while loadProfileButton.numberOfItems > 1 { loadProfileButton.removeItem(at: 1) }
        while deleteProfileButton.numberOfItems > 1 { deleteProfileButton.removeItem(at: 1) }
        for name in names {
            loadProfileButton.addItem(withTitle: name)
            loadProfileButton.lastItem?.target = self
            loadProfileButton.lastItem?.action = #selector(loadProfileChosen(_:))
            loadProfileButton.lastItem?.representedObject = name
            deleteProfileButton.addItem(withTitle: name)
            deleteProfileButton.lastItem?.target = self
            deleteProfileButton.lastItem?.action = #selector(deleteProfileChosen(_:))
            deleteProfileButton.lastItem?.representedObject = name
        }
    }

    // MARK: - «Установлено ▾»

    @objc func installedWallpapersChosen(_ sender: Any?) {
        showPane(.library)
        model.perform(.installedScreensaverMode(false))
    }

    @objc func installedScreensaverChosen(_ sender: Any?) {
        showPane(.library)
        model.perform(.installedScreensaverMode(true))
    }

    @objc func screensaverModeChanged(_ sender: Any?) {
        model.perform(.screensaverMatchesWallpaper(screensaverModeControl.selectedSegment == 0))
    }

    @objc func screensaverDone(_ sender: Any?) { model.perform(.installedScreensaverMode(false)) }

    // MARK: - Profiles

    @objc func saveProfilePressed(_ sender: Any?) {
        ask(TextQuestion(title: Text.profileNamePrompt, initial: "")) { [weak self] name in
            guard let self, let name, !name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
            self.model.perform(.saveProfile(name))
        }
    }

    @objc func loadProfileChosen(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String else { return }
        model.perform(.loadProfile(name))
    }

    @objc func deleteProfileChosen(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String else { return }
        ask(Confirmation(title: Text.buttonDeleteProfile, text: Text.profileDeleteQuestion(name), button: Text.buttonDeleteProfile)) { [weak self] yes in
            if yes { self?.model.perform(.deleteProfile(name)) }
        }
    }

    // MARK: - «Открыть фоновое изображение», file and folder properties

    @objc func openPictureWithPanel(_ sender: Any?) {
        let take: @MainActor (URL?) -> Void = { [weak self] url in
            guard let self, let url else { return }
            self.model.perform(.openPicture(url.path))
        }
        if let choosePicture {
            choosePicture(take)
            return
        }
        guard live else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.png, .jpeg, .heic, .heif, .gif]
        panel.message = Text.openPicturePanel
        panel.beginSheetModal(for: window) { response in
            MainActor.assumeIsolated { take(response == .OK ? panel.url : nil) }
        }
    }

    func chooseFile(itemID: String, name: String, folder: Bool) {
        let take: @MainActor (URL?) -> Void = { [weak self] url in
            guard let self, let url else { return }
            self.model.perform(.setFileProperty(itemID: itemID, name: name, path: url.path))
        }
        if let chooseFileForProperty {
            chooseFileForProperty(folder, take)
            return
        }
        guard live else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = !folder
        panel.canChooseDirectories = folder
        panel.allowsMultipleSelection = false
        panel.beginSheetModal(for: window) { response in
            MainActor.assumeIsolated { take(response == .OK ? panel.url : nil) }
        }
    }

    // MARK: - Dialogs

    private func present<Panel: NSView>(_ controller: PanelSheetController<Panel>) {
        controller.isOpen = true
        guard live, controller.window.sheetParent == nil else { return }
        window.beginSheet(controller.window)
    }

    private func dismiss<Panel: NSView>(_ controller: PanelSheetController<Panel>?) {
        controller?.isOpen = false
        guard let sheet = controller?.window, sheet.sheetParent != nil else { return }
        window.endSheet(sheet)
    }

    /// «Правила для приложений…».
    func showAppRules() {
        let controller = appRulesSheet ?? PanelSheetController(panel: AppRulesPanel(frame: NSRect(origin: .zero, size: AppRulesPanel.size)),
                                                               size: AppRulesPanel.size, title: Text.appRulesTitle)
        appRulesSheet = controller
        controller.panel.onAction = { [weak self] action in self?.model.perform(action) }
        controller.panel.onDone = { [weak self] in self?.dismiss(self?.appRulesSheet) }
        // The editor offers wallpapers by title; the list is read for it.
        model.wantsWallpaperChoices = true
        model.perform(.loadWallpaperChoices)
        model.perform(.loadAutomation)
        controller.panel.update(model.appRulesView, busy: model.isBusy)
        present(controller)
    }

    /// «Горячие клавиши…».
    func showHotkeys() {
        let controller = hotkeysSheet ?? PanelSheetController(panel: HotkeysPanel(frame: NSRect(origin: .zero, size: HotkeysPanel.size)),
                                                              size: HotkeysPanel.size, title: Text.hotkeysTitle)
        hotkeysSheet = controller
        controller.panel.onAction = { [weak self] action in self?.model.perform(action) }
        controller.panel.onDone = { [weak self] in self?.dismiss(self?.hotkeysSheet) }
        model.perform(.loadAutomation)
        controller.panel.update(model.hotkeysView, busy: model.isBusy)
        present(controller)
    }

    /// «Заблокированные авторы…».
    func showBlockList() {
        let controller = blockListSheet ?? PanelSheetController(panel: BlockListPanel(frame: NSRect(origin: .zero, size: BlockListPanel.size)),
                                                                size: BlockListPanel.size, title: RelatedTexts.blockListTitle)
        blockListSheet = controller
        controller.panel.onAction = { [weak self] action in self?.model.perform(action) }
        controller.panel.onDone = { [weak self] in self?.dismiss(self?.blockListSheet) }
        model.perform(.loadBlockedAuthors)
        controller.panel.update(model.blockedAuthors)
        present(controller)
    }

    /// «+» of «Рекомендации».
    func showExploreNewRow() {
        let panel = ExploreNewRowPanel()
        let controller = PanelSheetController(panel: panel, size: panel.frame.size, title: Text.exploreNewRowTitle)
        exploreRowSheet = controller
        panel.onCancel = { [weak self] in self?.dismiss(self?.exploreRowSheet) }
        panel.onCreate = { [weak self] category, value, sort in
            self?.dismiss(self?.exploreRowSheet)
            self?.model.perform(.exploreAddRow(category: category, value: value, sort: sort))
        }
        present(controller)
    }

    /// The first-run wizard: once, on a library this build made new.
    func showWizard() {
        let controller = wizardSheet ?? PanelSheetController(panel: WizardPanel(frame: NSRect(origin: .zero, size: WizardPanel.size)),
                                                             size: WizardPanel.size, title: Text.wizardTitle)
        wizardSheet = controller
        controller.panel.onAction = { [weak self] action in self?.model.perform(action) }
        controller.panel.onClose = { [weak self] in self?.dismiss(self?.wizardSheet) }
        present(controller)
    }

    /// «Сбросить настройки» asks first.
    func askResetSettings() {
        ask(Confirmation(title: Text.buttonResetSettings, text: Text.resetSettingsQuestion, button: Text.buttonResetSettings)) { [weak self] yes in
            if yes { self?.model.perform(.resetSettings) }
        }
    }

    // MARK: - Menus

    /// The context menu of a tile of «Рекомендации».
    func exploreMenu(rowID: String, id: String) -> NSMenu? {
        guard let tile = model.explore.tile(id) else { return nil }
        model.perform(.exploreSelect(rowID: rowID, id: id))
        return menu(for: tile, selection: [tile])
    }

    /// Round 3 entries of the context menu of a Workshop tile: the related wallpapers and the block.
    func addRelatedEntries(to menu: NSMenu, tile: WorkshopTile) {
        var view = model.workshopDetailsView(for: tile)
        if model.workshop.selectedTile?.id == tile.id, let shown = model.workshopDetailsView { view = shown }
        if model.explore.selectionID == tile.id, let shown = model.exploreDetailsView { view = shown }
        menu.addItem(.separator())
        if let title = view.presetsButton, let base = view.presetsOf {
            let item = NSMenuItem(title: title, action: #selector(relatedFromMenu(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = RelatedChoice.presets(base, view.title)
            menu.addItem(item)
        }
        if let title = view.authorButton, let author = view.authorID {
            let item = NSMenuItem(title: title, action: #selector(relatedFromMenu(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = RelatedChoice.author(author, view.authorName ?? author)
            menu.addItem(item)
        }
        if let title = view.blockButton, let author = view.authorID {
            let item = NSMenuItem(title: title, action: #selector(relatedFromMenu(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = view.authorBlocked ? RelatedChoice.unblock(author) : RelatedChoice.block(author, view.authorName ?? author)
            menu.addItem(item)
        }
        if tile.item.isCollection {
            let item = NSMenuItem(title: Text.relatedOpenCollection, action: #selector(relatedFromMenu(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = RelatedChoice.collection(tile.id, tile.item.title)
            menu.addItem(item)
        }
    }

    @objc func relatedFromMenu(_ sender: NSMenuItem) {
        guard let choice = sender.representedObject as? RelatedChoice else { return }
        switch choice {
        case .presets(let id, let title): model.perform(.workshopShowPresets(id: id, title: title))
        case .author(let id, let name): model.perform(.workshopShowAuthor(steamID: id, name: name))
        case .block(let id, let name): model.perform(.blockAuthor(steamID: id, name: name))
        case .unblock(let id): model.perform(.unblockAuthor(id))
        case .collection(let id, let title): model.perform(.workshopShowCollection(id: id, title: title))
        }
    }

    /// Round 3 entries of the context menu of an installed tile: «Обновить» for a held update, and
    /// a hot key for the wallpaper (with the agent's `hotkeys`).
    func addRoundThreeEntries(to menu: NSMenu, item: LibraryEntry) {
        if let mark = model.updates.marks[item.id], mark.state != .gone {
            let update = NSMenuItem(title: Text.buttonApplyUpdate, action: #selector(applyUpdateFromMenu(_:)), keyEquivalent: "")
            update.target = self
            update.representedObject = item.id
            update.isEnabled = mark.clientHolds
            update.toolTip = mark.text
            menu.addItem(update)
        }
        if model.snapshot?.can(RoundThreeCapability.hotkeys) == true, item.isPresent {
            let existing = model.automation.hotkeys.first { $0.action == .wallpaper && $0.value == item.id }
            let hotkey = NSMenuItem(title: Text.hotkeyMenuTitle(existing.map(HotkeyText.keys)), action: #selector(wallpaperHotkeyFromMenu(_:)), keyEquivalent: "")
            hotkey.target = self
            hotkey.representedObject = item.id
            menu.addItem(hotkey)
        }
    }

    @objc func applyUpdateFromMenu(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        model.perform(.applyUpdate(key))
    }

    /// A hot key for one wallpaper: the combination is typed as «⌃⌥W» or recorded in the dialog.
    @objc func wallpaperHotkeyFromMenu(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String, let item = model.items.first(where: { $0.id == key }) else { return }
        showHotkeys()
        hotkeysSheet?.panel.recordAssigned = Hotkey(action: .wallpaper, keyCode: 0, modifiers: [], value: key, location: nil, title: item.title)
        hotkeysSheet?.panel.startRecording(.wallpaper)
    }
}

/// What a related entry of a context menu stands for.
enum RelatedChoice {
    case presets(String, String)
    case author(String, String)
    case block(String, String)
    case unblock(String)
    case collection(String, String)
}
