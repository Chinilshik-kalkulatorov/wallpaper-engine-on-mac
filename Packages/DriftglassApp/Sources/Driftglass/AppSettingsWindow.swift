import AppKit
import DriftglassCore

// Increment 11, round 2: «Настройки» as Wallpaper Engine has it: its own window (⌘,) with the
// tabs «Производительность», «Общее» and «О приложении». Every control is drawn from
// `SettingsWindowView`, so a control exists only when the agent lists its capability; a change
// is carried out at once; «Отмена» puts back the values the window opened with, «ОК» keeps them.

/// One tab: sections of rows, built again only when the rows themselves change.
@MainActor
final class SettingsTabView: NSView {
    private let scrollView = ThinScrollView()
    private let document = FlippedView()
    let stack = NSStackView()
    private(set) var rows: [String: PropertyRow] = [:]
    private(set) var noteLabels: [String: NSTextField] = [:]
    private(set) var presetButtons: [QualityPreset: NSButton] = [:]
    private(set) var lineLabels: [String: NSTextField] = [:]
    private var signature: [String] = ["?"]
    /// Views a section gets after its rows and lines (buttons that open something), by section.
    var extras: [String: [NSView]] = [:]
    var onRow: ((SettingsWindowView.Row, PropertyValue) -> Void)?
    var onPreset: ((QualityPreset) -> Void)?
    private var shown: [SettingsWindowView.Section] = []

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        document.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = document
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 7
        stack.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(stack)
        addSubview(scrollView)
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            document.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
            document.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            document.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor),
            stack.topAnchor.constraint(equalTo: document.topAnchor, constant: 12),
            stack.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -20),
            stack.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -14),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { return nil }

    private func add(_ view: NSView, wide: Bool = true) {
        stack.addArrangedSubview(view)
        if wide { view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
    }

    /// The titles of the sections and the labels of the rows, in the order they stand (for the self-test).
    var outline: [String] { shown.flatMap { [$0.title] + $0.rows.map(\.label) } }

    func update(_ sections: [SettingsWindowView.Section], busy: Bool) {
        shown = sections
        let wanted = sections.flatMap { section in
            [section.id, section.offersPresets ? "presets" : "", "\(section.lines.count)"] + section.rows.map { $0.id + "|" + $0.description.shape }
        }
        if wanted != signature {
            signature = wanted
            rows = [:]
            noteLabels = [:]
            presetButtons = [:]
            lineLabels = [:]
            for view in stack.arrangedSubviews {
                stack.removeArrangedSubview(view)
                view.removeFromSuperview()
            }
            for section in sections {
                let heading = NSTextField(labelWithString: section.title)
                heading.font = NSFont.systemFont(ofSize: 13, weight: .bold)
                if let last = stack.arrangedSubviews.last { stack.setCustomSpacing(16, after: last) }
                add(heading)
                if section.offersPresets {
                    let buttons = QualityPreset.allCases.map { preset -> NSButton in
                        let button = NSButton(title: Text.qualityPresetName(preset), target: self, action: #selector(presetPressed(_:)))
                        button.tag = QualityPreset.allCases.firstIndex(of: preset) ?? 0
                        presetButtons[preset] = button
                        return button
                    }
                    let row = NSStackView(views: buttons)
                    row.spacing = 8
                    add(row, wide: false)
                }
                for row in section.rows {
                    let formatter: ((PropertyValue) -> String)? = row.setting.map { setting in { Text.settingValue(setting, $0) } }
                    let control = PropertyRow(row.description, valueFormatter: formatter)
                    let id = row.id
                    control.onChange = { [weak self] _, value in
                        guard let self, let current = self.shown.flatMap(\.rows).first(where: { $0.id == id }) else { return }
                        self.onRow?(current, value)
                    }
                    rows[row.id] = control
                    add(control)
                    let note = NSTextField(wrappingLabelWithString: "")
                    note.font = NSFont.systemFont(ofSize: 11)
                    note.isHidden = true
                    noteLabels[row.id] = note
                    add(note)
                }
                for index in section.lines.indices {
                    let label = NSTextField(wrappingLabelWithString: "")
                    label.font = NSFont.systemFont(ofSize: 11)
                    label.textColor = .secondaryLabelColor
                    label.isSelectable = true
                    lineLabels["\(section.id)|\(index)"] = label
                    add(label)
                }
                for view in extras[section.id] ?? [] { add(view, wide: false) }
            }
        }
        for section in sections {
            for row in section.rows {
                guard let control = rows[row.id] else { continue }
                control.update(row.description, busy: busy)
                control.setEnabled(row.enabled, reason: row.reason)
                if let note = noteLabels[row.id] {
                    note.stringValue = row.note ?? ""
                    note.textColor = row.noteIsWarning ? .systemOrange : .secondaryLabelColor
                    note.isHidden = row.note == nil
                }
            }
            for (index, line) in section.lines.enumerated() { lineLabels["\(section.id)|\(index)"]?.stringValue = line }
            for button in presetButtons.values where section.offersPresets { button.isEnabled = !busy }
        }
    }

    @objc func presetPressed(_ sender: NSButton) {
        guard sender.tag < QualityPreset.allCases.count else { return }
        onPreset?(QualityPreset.allCases[sender.tag])
    }
}

/// The content of the window «Настройки».
@MainActor
final class AppSettingsPanel: BackgroundView {
    static let size = NSSize(width: 640, height: 620)

    let tabs = NSSegmentedControl(labels: [Text.settingsPerformance, Text.settingsGeneral, Text.settingsAbout], trackingMode: .selectOne, target: nil, action: nil)
    let performance = SettingsTabView(frame: .zero)
    let general = SettingsTabView(frame: .zero)
    private let about = NSStackView()
    let okButton = NSButton(title: Text.buttonOK, target: nil, action: nil)
    let cancelButton = NSButton(title: Text.buttonCancelChanges, target: nil, action: nil)
    // «Общее»: what is no plain row.
    let audioStateLabel = NSTextField(wrappingLabelWithString: "")
    let askPermissionButton = NSButton(title: Text.buttonAskPermission, target: nil, action: nil)
    let openPrivacyButton = NSButton(title: Text.buttonOpenPrivacy, target: nil, action: nil)
    let screensaverButton = NSButton(title: Text.settingsScreensaverButton, target: nil, action: nil)
    let restartSteamButton = NSButton(title: Text.buttonRestartSteam, target: nil, action: nil)
    // Round 3: «Обновления Мастерской» and «Ещё».
    let checkUpdatesButton = NSButton(title: Text.buttonCheckUpdates, target: nil, action: nil)
    let checkSubscriptionsButton = NSButton(title: Text.buttonCheckSubscriptions, target: nil, action: nil)
    let appRulesButton = NSButton(title: Text.buttonAppRules, target: nil, action: nil)
    let hotkeysButton = NSButton(title: Text.buttonHotkeys, target: nil, action: nil)
    let blockListButton = NSButton(title: Text.blockListButton, target: nil, action: nil)
    let resetSettingsButton = NSButton(title: Text.buttonResetSettings, target: nil, action: nil)
    var onAppRules: (() -> Void)?
    var onHotkeys: (() -> Void)?
    var onBlockList: (() -> Void)?
    var onResetSettings: (() -> Void)?
    // «О приложении».
    let versionLabel = NSTextField(labelWithString: "")
    let engineLabel = NSTextField(wrappingLabelWithString: "")
    let stopEngineButton = NSButton(title: Text.settingsStopEngine, target: nil, action: nil)
    let diagnosticsButton = NSButton(title: Text.settingsDiagnostics, target: nil, action: nil)
    let uninstallButton = NSButton(title: Text.settingsUninstall, target: nil, action: nil)

    var onAction: ((AppModel.Action) -> Void)?
    var onOK: (() -> Void)?
    var onCancel: (() -> Void)?
    var onScreensaver: (() -> Void)?
    var onDiagnostics: (() -> Void)?
    var onUninstall: (() -> Void)?
    private(set) var shown = SettingsWindowView()

    init(version: String) {
        super.init(frame: NSRect(origin: .zero, size: Self.size))
        versionLabel.stringValue = Text.settingsVersion(version)
        build()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { return nil }

    private func build() {
        tabs.selectedSegment = 0
        tabs.target = self
        tabs.action = #selector(tabChanged(_:))
        for (button, action) in [(okButton, #selector(okPressed(_:))), (cancelButton, #selector(cancelPressed(_:))),
                                 (askPermissionButton, #selector(askPermission(_:))), (openPrivacyButton, #selector(openPrivacy(_:))),
                                 (screensaverButton, #selector(screensaverPressed(_:))), (restartSteamButton, #selector(restartSteam(_:))),
                                 (stopEngineButton, #selector(stopEngine(_:))), (diagnosticsButton, #selector(diagnostics(_:))),
                                 (uninstallButton, #selector(uninstall(_:))), (checkUpdatesButton, #selector(checkUpdates(_:))),
                                 (checkSubscriptionsButton, #selector(checkSubscriptions(_:))), (appRulesButton, #selector(appRulesPressed(_:))),
                                 (hotkeysButton, #selector(hotkeysPressed(_:))), (blockListButton, #selector(blockListPressed(_:))),
                                 (resetSettingsButton, #selector(resetSettingsPressed(_:)))] {
            button.target = self
            button.action = action
        }
        okButton.keyEquivalent = "\r"
        // Escape is «Отмена» here, as in every settings window: it takes back only what this
        // window changed, and nothing it puts back needs a question.
        cancelButton.keyEquivalent = "\u{1b}"
        cancelButton.toolTip = Text.settingsCancelTip
        audioStateLabel.font = NSFont.systemFont(ofSize: 11)
        audioStateLabel.textColor = .secondaryLabelColor
        audioStateLabel.isSelectable = true
        audioStateLabel.preferredMaxLayoutWidth = Self.size.width - 60
        let audioButtons = NSStackView(views: [askPermissionButton, openPrivacyButton])
        audioButtons.spacing = 8
        checkUpdatesButton.toolTip = Text.automaticUpdatesTip
        checkSubscriptionsButton.toolTip = Text.checkSubscriptionsTip
        let updateButtons = NSStackView(views: [checkUpdatesButton, checkSubscriptionsButton])
        updateButtons.spacing = 8
        let moreButtons = NSStackView(views: [appRulesButton, hotkeysButton, blockListButton])
        moreButtons.spacing = 8
        general.extras = ["sound": [audioStateLabel, audioButtons], "screensaver": [screensaverButton], "steam": [restartSteamButton],
                          "updates": [updateButtons], "more": [moreButtons, resetSettingsButton]]
        for tab in [performance, general] {
            tab.onRow = { [weak self] row, value in self?.changed(row, value) }
            tab.onPreset = { [weak self] preset in self?.onAction?(.applyQualityPreset(preset)) }
        }
        // «О приложении».
        func paragraph(_ text: String) -> NSTextField {
            let label = NSTextField(wrappingLabelWithString: text)
            label.font = NSFont.systemFont(ofSize: 11)
            label.textColor = .secondaryLabelColor
            label.preferredMaxLayoutWidth = Self.size.width - 60
            label.isSelectable = true
            return label
        }
        let name = NSTextField(labelWithString: Text.appName)
        name.font = NSFont.systemFont(ofSize: 15, weight: .bold)
        engineLabel.font = NSFont.systemFont(ofSize: 12)
        engineLabel.preferredMaxLayoutWidth = Self.size.width - 60
        engineLabel.isSelectable = true
        let engineHeading = NSTextField(labelWithString: Text.settingsEngineHeading)
        engineHeading.font = NSFont.systemFont(ofSize: 13, weight: .bold)
        let aboutButtons = NSStackView(views: [diagnosticsButton, uninstallButton])
        aboutButtons.spacing = 8
        for view in [name, versionLabel, paragraph(Text.settingsAboutText), paragraph(Text.settingsLicences), engineHeading, engineLabel, stopEngineButton,
                     aboutButtons] as [NSView] {
            about.addArrangedSubview(view)
        }
        about.orientation = .vertical
        about.alignment = .leading
        about.spacing = 9
        about.setCustomSpacing(16, after: about.arrangedSubviews[3])
        about.setCustomSpacing(16, after: stopEngineButton)

        let spacer = NSView()
        spacer.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        let buttons = NSStackView(views: [spacer, okButton, cancelButton])
        buttons.orientation = .horizontal
        buttons.spacing = 10
        for view in [tabs, performance, general, about, buttons] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        var constraints = [
            tabs.topAnchor.constraint(equalTo: topAnchor, constant: 14),
            tabs.centerXAnchor.constraint(equalTo: centerXAnchor),
            buttons.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            buttons.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
            buttons.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -14),
            widthAnchor.constraint(equalToConstant: Self.size.width),
            heightAnchor.constraint(equalToConstant: Self.size.height),
            about.topAnchor.constraint(equalTo: tabs.bottomAnchor, constant: 18),
            about.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 24),
            about.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -24),
        ]
        for tab in [performance, general] {
            constraints += [
                tab.topAnchor.constraint(equalTo: tabs.bottomAnchor, constant: 8),
                tab.leadingAnchor.constraint(equalTo: leadingAnchor),
                tab.trailingAnchor.constraint(equalTo: trailingAnchor),
                tab.bottomAnchor.constraint(equalTo: buttons.topAnchor, constant: -10),
            ]
        }
        NSLayoutConstraint.activate(constraints)
        showTab(0)
    }

    /// 0 «Производительность», 1 «Общее», 2 «О приложении».
    func showTab(_ index: Int) {
        tabs.selectedSegment = index
        performance.isHidden = index != 0
        general.isHidden = index != 1
        about.isHidden = index != 2
    }

    func row(_ id: String) -> PropertyRow? { performance.rows[id] ?? general.rows[id] }

    func update(_ view: SettingsWindowView, busy: Bool) {
        shown = view
        performance.update(view.performance, busy: busy)
        general.update(view.general, busy: busy)
        // «Реакция на звук»: its state and the two buttons about the permission.
        let audio = view.audio
        audioStateLabel.stringValue = audio.available ? [Text.audioStateLine(audio.state), audio.detail].compactMap { $0 }.joined(separator: "\n") : (audio.reason ?? "")
        audioStateLabel.isHidden = audioStateLabel.stringValue.isEmpty
        askPermissionButton.isHidden = !audio.available
        askPermissionButton.isEnabled = audio.available && audio.canAskPermission && !busy
        askPermissionButton.toolTip = audio.permissionDenied ? Text.askPermissionDeniedTip : audio.asking ? Text.askPermissionWaitingTip : Text.askPermissionTip
        openPrivacyButton.isHidden = !audio.available || !audio.offersSettings
        screensaverButton.isHidden = view.screensaverLine == nil
        restartSteamButton.isHidden = !view.offersRestartSteam
        restartSteamButton.isEnabled = view.restartSteamEnabled
        restartSteamButton.toolTip = Text.steamBarButtonOffTip
        engineLabel.stringValue = view.aboutLines.joined(separator: "\n")
        stopEngineButton.isEnabled = view.canStopEngine
        uninstallButton.isEnabled = view.canUninstall
        uninstallButton.toolTip = view.canUninstall ? nil : Text.uninstallUnavailable
        cancelButton.toolTip = Text.settingsCancelTip
        // Round 3.
        checkUpdatesButton.isEnabled = !(view.updates?.checking ?? false) && !busy
        checkSubscriptionsButton.isEnabled = !(view.updates?.checkingSubscriptions ?? false) && !busy
        appRulesButton.isHidden = !view.offersAppRules
        hotkeysButton.isHidden = !view.offersHotkeys
        resetSettingsButton.isEnabled = !busy
    }

    /// A control was changed: the action its row stands for.
    private func changed(_ row: SettingsWindowView.Row, _ value: PropertyValue) {
        if let setting = row.setting {
            onAction?(.setEngineSetting(setting, value: value))
            return
        }
        // 1.1.0: «Внешний вид».
        if case .string(let word) = value {
            switch row.id {
            case SettingsWindowView.windowSkinID: onAction?(.setWindowSkin(word))
            case SettingsWindowView.windowThemeID: onAction?(.setTheme(word))
            // 1.1.1: «Когда Steam убирает кнопку «ЗАПУСТИТЬ»».
            case SettingsWindowView.steamRowOnResetID: onAction?(.setSteamRowOnReset(word))
            default: break
            }
            return
        }
        guard case .bool(let on) = value else { return }
        switch row.id {
        case SettingsWindowView.snowfallID: onAction?(.setSnowfall(on))
        case SettingsWindowView.loginItemID: onAction?(.setLoginItem(on))
        case SettingsWindowView.audioRuleID: onAction?(.setRule(name: .audio, value: .string(on ? "on" : "off")))
        case SettingsWindowView.openSteamPageID: onAction?(.setOpenSteamPageOnSubscribe(on))
        case SettingsWindowView.automaticUpdatesID: onAction?(.setAutomaticUpdates(on))
        case SettingsWindowView.fadeID: onAction?(.setFadeTransition(on))
        // 1.1.1: «Возвращать кнопку «ЗАПУСТИТЬ» в Steam».
        case SettingsWindowView.steamRowKeepID: onAction?(.setSteamRowKeep(on))
        default: break
        }
    }

    @objc func tabChanged(_ sender: Any?) { showTab(tabs.selectedSegment) }
    @objc func okPressed(_ sender: Any?) { onOK?() }
    @objc func cancelPressed(_ sender: Any?) { onCancel?() }
    @objc func askPermission(_ sender: Any?) { onAction?(.requestAudioPermission) }
    @objc func openPrivacy(_ sender: Any?) { onAction?(.openAudioSettings) }
    @objc func screensaverPressed(_ sender: Any?) { onScreensaver?() }
    @objc func restartSteam(_ sender: Any?) { onAction?(.restartSteam) }
    @objc func stopEngine(_ sender: Any?) { onAction?(.stopAgent) }
    @objc func diagnostics(_ sender: Any?) { onDiagnostics?() }
    @objc func uninstall(_ sender: Any?) { onUninstall?() }
    @objc func checkUpdates(_ sender: Any?) { onAction?(.checkUpdates) }
    @objc func checkSubscriptions(_ sender: Any?) { onAction?(.checkSubscriptions) }
    @objc func appRulesPressed(_ sender: Any?) { onAppRules?() }
    @objc func hotkeysPressed(_ sender: Any?) { onHotkeys?() }
    @objc func blockListPressed(_ sender: Any?) { onBlockList?() }
    @objc func resetSettingsPressed(_ sender: Any?) { onResetSettings?() }
}

/// The window «Настройки»: its own window, not a sheet. Its red button is «ОК».
@MainActor
final class AppSettingsWindowController: NSObject, NSWindowDelegate {
    let window: NSWindow
    let panel: AppSettingsPanel
    var isOpen = false
    /// The red button was pressed.
    var onClose: (() -> Void)?

    init(panel: AppSettingsPanel) {
        self.panel = panel
        window = NSWindow(contentRect: NSRect(origin: .zero, size: AppSettingsPanel.size), styleMask: [.titled, .closable], backing: .buffered, defer: true)
        super.init()
        window.title = Text.settingsSheetTitle
        window.isReleasedWhenClosed = false
        window.contentView = panel
        window.delegate = self
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        onClose?()
        return false
    }
}
