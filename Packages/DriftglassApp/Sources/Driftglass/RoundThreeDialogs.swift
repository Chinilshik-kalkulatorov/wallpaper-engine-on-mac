import AppKit
import DriftglassCore
import LibraryKit

// Increment 11, round 3: the dialogs of the window. «Правила для приложений» (the editor offers the
// applications that run), «Горячие клавиши» in Wallpaper Engine's groups (the combination is taken
// from a key pressed in this dialog itself: no global monitor, no event tap, no permission),
// «Заблокированные авторы», «Создать новый запрос» (ExplorePanel.swift) and the first-run wizard.
// Every one is drawn from a value of the model; the self-test drives the same methods a click does.

/// A plain list row: words on the left, buttons on the right.
@MainActor
private func listRow(_ words: [NSView], buttons: [NSButton]) -> NSStackView {
    let spacer = NSView()
    spacer.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
    for button in buttons {
        button.controlSize = .small
        button.bezelStyle = .rounded
        button.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
    }
    let row = NSStackView(views: words + [spacer] + buttons)
    row.orientation = .horizontal
    row.spacing = 8
    return row
}

@MainActor
private func label(_ text: String, size: CGFloat = 12, weight: NSFont.Weight = .regular, secondary: Bool = false) -> NSTextField {
    let field = NSTextField(labelWithString: text)
    field.font = NSFont.systemFont(ofSize: size, weight: weight)
    field.lineBreakMode = .byTruncatingTail
    field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    if secondary { field.textColor = .secondaryLabelColor }
    return field
}

// MARK: - «Правила для приложений»

@MainActor
final class AppRulesPanel: NSView {
    static let size = NSSize(width: 720, height: 520)

    let bannerLabel = NSTextField(wrappingLabelWithString: "")
    let listStack = NSStackView()
    let appPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    let otherAppField = NSTextField()
    let conditionPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    let actionPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    let targetPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    let addButton = NSButton(title: Text.appRuleAddButton, target: nil, action: nil)
    let doneButton = NSButton(title: Text.buttonOK, target: nil, action: nil)
    let reasonLabel = NSTextField(wrappingLabelWithString: "")
    private(set) var shown: AppRulesView?
    /// The rule that «Изменить» put into the form; nil adds a new one.
    private(set) var editing: Int?
    var onAction: ((AppModel.Action) -> Void)?
    var onDone: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        let heading = label(Text.appRulesTitle, size: 15, weight: .bold)
        bannerLabel.textColor = .systemOrange
        bannerLabel.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        reasonLabel.textColor = .secondaryLabelColor
        listStack.orientation = .vertical
        listStack.alignment = .leading
        listStack.spacing = 4
        let scroll = ThinScrollView()
        let document = FlippedView()
        document.translatesAutoresizingMaskIntoConstraints = false
        listStack.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(listStack)
        scroll.documentView = document
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false
        for (popup, action) in [(appPopup, #selector(appChanged(_:))), (conditionPopup, #selector(conditionChanged(_:))),
                                (actionPopup, #selector(actionChanged(_:)))] {
            popup.target = self
            popup.action = action
        }
        otherAppField.placeholderString = "com.example.app"
        otherAppField.isHidden = true
        addButton.target = self
        addButton.action = #selector(addPressed(_:))
        doneButton.target = self
        doneButton.action = #selector(donePressed(_:))
        doneButton.keyEquivalent = "\r"
        let form = NSGridView(views: [[label(Text.appRuleAppLabel), appPopup, otherAppField],
                                      [label(Text.appRuleConditionLabel), conditionPopup, NSView()],
                                      [label(Text.appRuleActionLabel), actionPopup, NSView()],
                                      [label(Text.appRuleTargetLabel), targetPopup, NSView()]])
        form.column(at: 1).width = 260
        let note = label(Text.appRulesNote, size: 11, secondary: true)
        let buttons = NSStackView(views: [addButton, doneButton])
        buttons.spacing = 8
        let column = NSStackView(views: [heading, bannerLabel, reasonLabel, scroll, note, form, buttons])
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = 10
        column.translatesAutoresizingMaskIntoConstraints = false
        addSubview(column)
        NSLayoutConstraint.activate([
            column.topAnchor.constraint(equalTo: topAnchor, constant: 16),
            column.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18),
            column.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -18),
            column.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -14),
            scroll.widthAnchor.constraint(equalTo: column.widthAnchor),
            scroll.heightAnchor.constraint(equalToConstant: 200),
            document.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            document.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            listStack.topAnchor.constraint(equalTo: document.topAnchor, constant: 6),
            listStack.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 6),
            listStack.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -6),
            listStack.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -6),
            bannerLabel.widthAnchor.constraint(equalTo: column.widthAnchor),
            reasonLabel.widthAnchor.constraint(equalTo: column.widthAnchor),
        ])
        for condition in AppRule.Condition.allCases {
            conditionPopup.addItem(withTitle: condition.title)
            conditionPopup.lastItem?.representedObject = condition.rawValue
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { return nil }

    func update(_ view: AppRulesView, busy: Bool) {
        let before = shown
        shown = view
        bannerLabel.stringValue = view.banner ?? ""
        bannerLabel.isHidden = view.banner == nil
        reasonLabel.stringValue = view.reason ?? ""
        reasonLabel.isHidden = view.reason == nil
        if before?.rows != view.rows {
            for old in listStack.arrangedSubviews {
                listStack.removeArrangedSubview(old)
                old.removeFromSuperview()
            }
            if view.rows.isEmpty { listStack.addArrangedSubview(label(Text.appRulesEmpty, secondary: true)) }
            for row in view.rows {
                let words = [label(row.appText, weight: row.active ? .bold : .regular), label("· " + row.conditionText, secondary: true),
                             label("· " + row.actionText + (row.targetText.map { ": \($0)" } ?? ""), secondary: true)]
                let edit = NSButton(title: Text.appRuleEditButton, target: self, action: #selector(editPressed(_:)))
                let remove = NSButton(title: Text.appRuleRemoveButton, target: self, action: #selector(removePressed(_:)))
                let up = NSButton(title: Text.appRuleUpButton, target: self, action: #selector(upPressed(_:)))
                let down = NSButton(title: Text.appRuleDownButton, target: self, action: #selector(downPressed(_:)))
                for button in [edit, remove, up, down] { button.tag = row.index }
                up.isEnabled = row.index > 0
                down.isEnabled = row.index < view.rows.count - 1
                let line = listRow(words, buttons: [edit, remove, up, down])
                listStack.addArrangedSubview(line)
                line.widthAnchor.constraint(equalTo: listStack.widthAnchor).isActive = true
            }
        }
        if before?.running != view.running {
            let chosen = appPopup.selectedItem?.representedObject as? String
            appPopup.removeAllItems()
            for app in view.running {
                appPopup.addItem(withTitle: app.name)
                appPopup.lastItem?.representedObject = app.bundleIdentifier
                appPopup.lastItem?.toolTip = app.bundleIdentifier
            }
            appPopup.addItem(withTitle: Text.appRuleOtherApp)
            appPopup.lastItem?.representedObject = ""
            if let chosen, let index = appPopup.itemArray.firstIndex(where: { $0.representedObject as? String == chosen }) { appPopup.selectItem(at: index) }
            appChanged(nil)
        }
        if before?.severalDisplays != view.severalDisplays || before == nil { conditionChanged(nil) }
        if before?.wallpapers.map(\.key) != view.wallpapers.map(\.key) || before?.playlists != view.playlists || before?.profiles != view.profiles {
            actionChanged(nil)
        }
        for control in [appPopup, conditionPopup, actionPopup, targetPopup, addButton] as [NSControl] { control.isEnabled = view.offered && !busy }
    }

    @objc func appChanged(_ sender: Any?) {
        otherAppField.isHidden = (appPopup.selectedItem?.representedObject as? String) != ""
    }

    @objc func conditionChanged(_ sender: Any?) {
        guard let raw = conditionPopup.selectedItem?.representedObject as? String, let condition = AppRule.Condition(rawValue: raw) else { return }
        let chosen = actionPopup.selectedItem?.representedObject as? String
        actionPopup.removeAllItems()
        for action in condition.actions where action != .pauseall || shown?.severalDisplays == true {
            actionPopup.addItem(withTitle: action.title)
            actionPopup.lastItem?.representedObject = action.rawValue
        }
        if let chosen, let index = actionPopup.itemArray.firstIndex(where: { $0.representedObject as? String == chosen }) { actionPopup.selectItem(at: index) }
        actionChanged(nil)
    }

    @objc func actionChanged(_ sender: Any?) {
        let action = (actionPopup.selectedItem?.representedObject as? String).flatMap(AppRule.Action.init(rawValue:))
        targetPopup.removeAllItems()
        switch action {
        case .loadwallpaper?:
            for wallpaper in shown?.wallpapers ?? [] {
                targetPopup.addItem(withTitle: wallpaper.title)
                targetPopup.lastItem?.representedObject = wallpaper.key
            }
        case .loadplaylist?:
            for name in shown?.playlists ?? [] {
                targetPopup.addItem(withTitle: name)
                targetPopup.lastItem?.representedObject = name
            }
        case .loadprofile?:
            for name in shown?.profiles ?? [] {
                targetPopup.addItem(withTitle: name)
                targetPopup.lastItem?.representedObject = name
            }
        default:
            break
        }
        targetPopup.isHidden = !(action?.needsTarget ?? false)
    }

    /// The rule the form describes now; nil while it is not complete.
    var formRule: AppRule? {
        guard let condition = (conditionPopup.selectedItem?.representedObject as? String).flatMap(AppRule.Condition.init(rawValue:)),
              let action = (actionPopup.selectedItem?.representedObject as? String).flatMap(AppRule.Action.init(rawValue:)) else { return nil }
        var app = appPopup.selectedItem?.representedObject as? String ?? ""
        var name = appPopup.selectedItem?.title ?? ""
        if app.isEmpty {
            app = otherAppField.stringValue.trimmingCharacters(in: .whitespaces)
            name = app
        }
        guard !app.isEmpty else { return nil }
        let target = action.needsTarget ? targetPopup.selectedItem?.representedObject as? String : nil
        if action.needsTarget, target == nil { return nil }
        return AppRule(app: app, name: name, condition: condition, action: action, target: target)
    }

    /// Puts the values into the form as the owner would choose them (the self-test).
    func fill(app: String, condition: AppRule.Condition, action: AppRule.Action, target: String? = nil) {
        if let index = appPopup.itemArray.firstIndex(where: { $0.representedObject as? String == app }) {
            appPopup.selectItem(at: index)
        } else {
            appPopup.selectItem(at: appPopup.numberOfItems - 1)
            otherAppField.stringValue = app
        }
        appChanged(nil)
        if let index = conditionPopup.itemArray.firstIndex(where: { $0.representedObject as? String == condition.rawValue }) { conditionPopup.selectItem(at: index) }
        conditionChanged(nil)
        if let index = actionPopup.itemArray.firstIndex(where: { $0.representedObject as? String == action.rawValue }) { actionPopup.selectItem(at: index) }
        actionChanged(nil)
        if let target, let index = targetPopup.itemArray.firstIndex(where: { $0.representedObject as? String == target }) { targetPopup.selectItem(at: index) }
    }

    @objc func addPressed(_ sender: Any?) {
        guard let rule = formRule else { return }
        if let editing {
            onAction?(.replaceAppRule(editing, rule))
            self.editing = nil
            addButton.title = Text.appRuleAddButton
        } else {
            onAction?(.addAppRule(rule))
        }
    }

    @objc func editPressed(_ sender: NSButton) {
        guard let row = shown?.rows.first(where: { $0.index == sender.tag }) else { return }
        fill(app: row.rule.app, condition: row.rule.condition, action: row.rule.action, target: row.rule.target)
        editing = row.index
        addButton.title = Text.appRuleEditButton
    }

    @objc func removePressed(_ sender: NSButton) { onAction?(.removeAppRule(sender.tag)) }
    @objc func upPressed(_ sender: NSButton) { onAction?(.moveAppRule(from: sender.tag, to: sender.tag - 1)) }
    @objc func downPressed(_ sender: NSButton) { onAction?(.moveAppRule(from: sender.tag, to: sender.tag + 1)) }
    @objc func donePressed(_ sender: Any?) { onDone?() }
}

// MARK: - «Горячие клавиши»

/// The field that takes a combination: it is the first responder of this dialog while it records,
/// and reads the key pressed in the dialog itself (no global monitor, no event tap).
@MainActor
final class HotkeyRecorderField: NSTextField {
    var onKey: ((Int, [Hotkey.Modifier]) -> Void)?
    var onCancel: (() -> Void)?

    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53, event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty {
            onCancel?()
            return
        }
        let flags = event.modifierFlags
        onKey?(Int(event.keyCode), HotkeyText.modifiers(command: flags.contains(.command), option: flags.contains(.option),
                                                         control: flags.contains(.control), shift: flags.contains(.shift)))
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // ⌘-combinations come here first; while recording they are a hot key, not a menu command.
        guard window?.firstResponder === self || window?.firstResponder === currentEditor() else { return super.performKeyEquivalent(with: event) }
        keyDown(with: event)
        return true
    }
}

@MainActor
final class HotkeysPanel: NSView {
    static let size = NSSize(width: 560, height: 560)

    let reasonLabel = NSTextField(wrappingLabelWithString: "")
    let groupsStack = NSStackView()
    let recorder = HotkeyRecorderField(labelWithString: "")
    let doneButton = NSButton(title: Text.buttonOK, target: nil, action: nil)
    /// «Назначить клавишу: Плейлисту… / Профилю…»: a saved playlist or a profile gets a key.
    let assignPlaylistButton = NSPopUpButton(frame: .zero, pullsDown: true)
    let assignProfileButton = NSPopUpButton(frame: .zero, pullsDown: true)
    private(set) var shown: HotkeysView?
    /// The action whose combination is being recorded; nil while none is.
    private(set) var recording: Hotkey.Action?
    var onAction: ((AppModel.Action) -> Void)?
    var onDone: (() -> Void)?
    private(set) var keyLabels: [String: NSTextField] = [:]
    /// A hot key of a wallpaper, playlist or profile being recorded (from a tile's menu): the
    /// combination pressed goes to it.
    var recordAssigned: Hotkey?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        let heading = label(Text.hotkeysTitle, size: 15, weight: .bold)
        reasonLabel.textColor = .secondaryLabelColor
        groupsStack.orientation = .vertical
        groupsStack.alignment = .leading
        groupsStack.spacing = 6
        recorder.isHidden = true
        recorder.textColor = .systemBlue
        recorder.stringValue = Text.hotkeyRecordPrompt
        recorder.onKey = { [weak self] code, modifiers in self?.recorded(keyCode: code, modifiers: modifiers) }
        recorder.onCancel = { [weak self] in self?.stopRecording() }
        doneButton.target = self
        doneButton.action = #selector(donePressed(_:))
        let assignRow = NSStackView(views: [label(Text.hotkeyAssignLabel), assignPlaylistButton, assignProfileButton])
        assignRow.orientation = .horizontal
        assignRow.spacing = 8
        let column = NSStackView(views: [heading, reasonLabel, groupsStack, assignRow, recorder, doneButton])
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = 10
        column.translatesAutoresizingMaskIntoConstraints = false
        addSubview(column)
        NSLayoutConstraint.activate([
            column.topAnchor.constraint(equalTo: topAnchor, constant: 16),
            column.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18),
            column.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -18),
            groupsStack.widthAnchor.constraint(equalTo: column.widthAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { return nil }

    func update(_ view: HotkeysView, busy: Bool) {
        let before = shown
        shown = view
        reasonLabel.stringValue = [view.reason, view.registrar.map(Text.hotkeyTestRegistrar)].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n")
        reasonLabel.isHidden = reasonLabel.stringValue.isEmpty
        fillAssignMenu(assignPlaylistButton, title: Text.hotkeyAssignPlaylist, names: view.playlists, action: .playlist, offered: view.offered && !busy)
        fillAssignMenu(assignProfileButton, title: Text.hotkeyAssignProfile, names: view.profiles, action: .profile, offered: view.offered && !busy)
        guard before != view else { return }
        for old in groupsStack.arrangedSubviews {
            groupsStack.removeArrangedSubview(old)
            old.removeFromSuperview()
        }
        keyLabels = [:]
        func add(_ row: HotkeyRow, removable: Bool, value: String?) {
            let keys = label(row.keys ?? Text.hotkeyNone, weight: .semibold)
            keys.textColor = row.keys == nil ? .tertiaryLabelColor : .labelColor
            keyLabels[row.title] = keys
            var words: [NSView] = [label(row.title), keys]
            if let state = row.state { words.append(label("· " + state, size: 11, secondary: true)) }
            var buttons: [NSButton] = []
            if !row.action.needsValue {
                let record = NSButton(title: Text.hotkeyRecordButton, target: self, action: #selector(recordPressed(_:)))
                record.identifier = NSUserInterfaceItemIdentifier(row.action.rawValue)
                record.isEnabled = view.offered
                buttons.append(record)
            }
            if row.keys != nil {
                let clear = NSButton(title: Text.hotkeyClearButton, target: self, action: #selector(clearPressed(_:)))
                clear.identifier = NSUserInterfaceItemIdentifier(row.action.rawValue + "|" + (row.value ?? value ?? "") + "|" + (row.location ?? ""))
                clear.isEnabled = view.offered
                buttons.append(clear)
            }
            let line = listRow(words, buttons: buttons)
            groupsStack.addArrangedSubview(line)
            line.widthAnchor.constraint(equalTo: groupsStack.widthAnchor).isActive = true
        }
        for group in view.groups {
            groupsStack.addArrangedSubview(label(group.title, size: 13, weight: .bold))
            for row in group.rows { add(row, removable: true, value: nil) }
        }
        groupsStack.addArrangedSubview(label(Text.hotkeyAssignedHeading, size: 13, weight: .bold))
        for row in view.assigned { add(row, removable: true, value: nil) }
        let note = label(view.note, size: 11, secondary: true)
        groupsStack.addArrangedSubview(note)
    }

    @objc func recordPressed(_ sender: NSButton) {
        guard let raw = sender.identifier?.rawValue, let action = Hotkey.Action(rawValue: raw) else { return }
        startRecording(action)
    }

    private func fillAssignMenu(_ button: NSPopUpButton, title: String, names: [String], action: Hotkey.Action, offered: Bool) {
        let wanted = [title] + (names.isEmpty ? [Text.hotkeyAssignNone] : names)
        if button.itemTitles != wanted {
            button.removeAllItems()
            button.addItem(withTitle: title)
            if names.isEmpty {
                button.addItem(withTitle: Text.hotkeyAssignNone)
                button.lastItem?.isEnabled = false
            }
            for name in names {
                button.addItem(withTitle: name)
                button.lastItem?.target = self
                button.lastItem?.action = #selector(assignChosen(_:))
                button.lastItem?.representedObject = [action.rawValue, name]
            }
            button.autoenablesItems = false
        }
        button.isEnabled = offered
    }

    @objc func assignChosen(_ sender: NSMenuItem) {
        guard let parts = sender.representedObject as? [String], parts.count == 2, let action = Hotkey.Action(rawValue: parts[0]) else { return }
        assign(action, name: parts[1])
    }

    /// A key for a saved playlist or a profile: the next combination pressed goes to it.
    func assign(_ action: Hotkey.Action, name: String) {
        recordAssigned = Hotkey(action: action, keyCode: 0, modifiers: [], value: name, location: nil, title: name)
        startRecording(action)
    }

    func startRecording(_ action: Hotkey.Action) {
        recording = action
        recorder.isHidden = false
        recorder.stringValue = action.title + ": " + Text.hotkeyRecordPrompt
        window?.makeFirstResponder(recorder)
    }

    func stopRecording() {
        recording = nil
        recorder.isHidden = true
    }

    /// The key pressed while recording (also what the self-test calls; no event is posted).
    func recorded(keyCode: Int, modifiers: [Hotkey.Modifier]) {
        guard let action = recording else { return }
        stopRecording()
        if var assigned = recordAssigned, assigned.action == action {
            recordAssigned = nil
            assigned.keyCode = keyCode
            assigned.modifiers = modifiers
            onAction?(.setHotkey(assigned))
            return
        }
        onAction?(.setHotkey(Hotkey(action: action, keyCode: keyCode, modifiers: modifiers)))
    }

    @objc func clearPressed(_ sender: NSButton) {
        guard let parts = sender.identifier?.rawValue.components(separatedBy: "|"), parts.count == 3 else { return }
        onAction?(.removeHotkey(action: parts[0], value: parts[1].isEmpty ? nil : parts[1], location: parts[2].isEmpty ? nil : parts[2]))
    }

    @objc func donePressed(_ sender: Any?) { onDone?() }
}

// MARK: - «Заблокированные авторы»

@MainActor
final class BlockListPanel: NSView {
    static let size = NSSize(width: 460, height: 360)
    let listStack = NSStackView()
    let doneButton = NSButton(title: Text.buttonOK, target: nil, action: nil)
    /// nil until the list was drawn once.
    private var shown: [BlockedAuthor]?
    var onAction: ((AppModel.Action) -> Void)?
    var onDone: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        listStack.orientation = .vertical
        listStack.alignment = .leading
        listStack.spacing = 6
        doneButton.target = self
        doneButton.action = #selector(donePressed(_:))
        doneButton.keyEquivalent = "\r"
        let column = NSStackView(views: [label(RelatedTexts.blockListTitle, size: 15, weight: .bold), listStack, doneButton])
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = 12
        column.translatesAutoresizingMaskIntoConstraints = false
        addSubview(column)
        NSLayoutConstraint.activate([
            column.topAnchor.constraint(equalTo: topAnchor, constant: 16),
            column.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18),
            column.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -18),
            listStack.widthAnchor.constraint(equalTo: column.widthAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { return nil }

    func update(_ authors: [BlockedAuthor]) {
        guard authors != shown else { return }
        shown = authors
        for old in listStack.arrangedSubviews {
            listStack.removeArrangedSubview(old)
            old.removeFromSuperview()
        }
        if authors.isEmpty { listStack.addArrangedSubview(label(RelatedTexts.blockListEmpty, secondary: true)) }
        for author in authors {
            let unblock = NSButton(title: Text.unblockButton, target: self, action: #selector(unblockPressed(_:)))
            unblock.identifier = NSUserInterfaceItemIdentifier(author.steamID)
            let line = listRow([label(DisplayText.clean(author.name, limit: 80))], buttons: [unblock])
            listStack.addArrangedSubview(line)
            line.widthAnchor.constraint(equalTo: listStack.widthAnchor).isActive = true
        }
    }

    var names: [String] { (shown ?? []).map(\.name) }

    @objc func unblockPressed(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue else { return }
        onAction?(.unblockAuthor(id))
    }

    @objc func donePressed(_ sender: Any?) { onDone?() }
}

// MARK: - The first-run wizard

@MainActor
final class WizardPanel: NSView {
    static let size = NSSize(width: 560, height: 360)
    let pageLabel = NSTextField(labelWithString: "")
    let headingLabel = NSTextField(labelWithString: "")
    let textLabel = NSTextField(wrappingLabelWithString: "")
    let qualityControl = NSSegmentedControl(labels: QualityPreset.allCases.map(Text.qualityPresetName), trackingMode: .selectOne, target: nil, action: nil)
    let loginBox = NSButton(checkboxWithTitle: Text.wizardLoginBox, target: nil, action: nil)
    let audioBox = NSButton(checkboxWithTitle: Text.wizardAudioBox, target: nil, action: nil)
    let themePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    let themeRow = NSStackView()
    let backButton = NSButton(title: Text.wizardBack, target: nil, action: nil)
    let nextButton = NSButton(title: Text.wizardNext, target: nil, action: nil)
    let skipButton = NSButton(title: Text.wizardSkip, target: nil, action: nil)
    private(set) var page: WizardPage = .welcome
    var onAction: ((AppModel.Action) -> Void)?
    var onClose: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        pageLabel.textColor = .secondaryLabelColor
        pageLabel.font = NSFont.systemFont(ofSize: 11)
        headingLabel.font = NSFont.systemFont(ofSize: 18, weight: .bold)
        textLabel.preferredMaxLayoutWidth = Self.size.width - 60
        qualityControl.selectedSegment = QualityPreset.allCases.firstIndex(of: .high) ?? 2
        loginBox.state = .on
        audioBox.state = .on
        for theme in WindowState.themes {
            themePopup.addItem(withTitle: Text.themeName(theme))
            themePopup.lastItem?.representedObject = theme
        }
        themeRow.addArrangedSubview(NSTextField(labelWithString: Text.wizardThemeLabel))
        themeRow.addArrangedSubview(themePopup)
        themeRow.spacing = 8
        for (button, action) in [(backButton, #selector(backPressed(_:))), (nextButton, #selector(nextPressed(_:))), (skipButton, #selector(skipPressed(_:)))] {
            button.target = self
            button.action = action
        }
        nextButton.keyEquivalent = "\r"
        let spacer = NSView()
        spacer.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        let buttons = NSStackView(views: [skipButton, spacer, backButton, nextButton])
        buttons.spacing = 8
        let column = NSStackView(views: [pageLabel, headingLabel, textLabel, qualityControl, loginBox, audioBox, themeRow])
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = 12
        column.translatesAutoresizingMaskIntoConstraints = false
        buttons.translatesAutoresizingMaskIntoConstraints = false
        addSubview(column)
        addSubview(buttons)
        NSLayoutConstraint.activate([
            column.topAnchor.constraint(equalTo: topAnchor, constant: 22),
            column.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 26),
            column.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -26),
            buttons.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 22),
            buttons.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -22),
            buttons.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -16),
        ])
        show(.welcome)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { return nil }

    func show(_ page: WizardPage) {
        self.page = page
        pageLabel.stringValue = Text.wizardPageTitle(page)
        qualityControl.isHidden = page != .quality
        loginBox.isHidden = page != .options
        audioBox.isHidden = page != .options
        themeRow.isHidden = page != .options
        backButton.isHidden = page == .welcome
        nextButton.title = page == .done ? Text.wizardFinish : Text.wizardNext
        switch page {
        case .welcome:
            headingLabel.stringValue = Text.wizardTitle
            textLabel.stringValue = Text.wizardWelcome
        case .quality:
            headingLabel.stringValue = Text.wizardQualityHeading
            textLabel.stringValue = Text.wizardQualityText
        case .options:
            headingLabel.stringValue = Text.wizardOptionsHeading
            textLabel.stringValue = ""
        case .done:
            headingLabel.stringValue = Text.wizardDoneHeading
            textLabel.stringValue = Text.wizardDoneText
        }
    }

    /// What the pages chose.
    var choices: WizardChoices {
        let index = qualityControl.selectedSegment
        return WizardChoices(quality: index >= 0 && index < QualityPreset.allCases.count ? QualityPreset.allCases[index] : nil,
                             startAtLogin: loginBox.state == .on, audioResponse: audioBox.state == .on,
                             theme: themePopup.selectedItem?.representedObject as? String ?? "system")
    }

    @objc func backPressed(_ sender: Any?) {
        if let previous = WizardPage(rawValue: page.rawValue - 1) { show(previous) }
    }

    @objc func nextPressed(_ sender: Any?) {
        if let next = WizardPage(rawValue: page.rawValue + 1) {
            show(next)
        } else {
            onAction?(.wizardFinish(choices))
            onClose?()
        }
    }

    @objc func skipPressed(_ sender: Any?) {
        onAction?(.wizardSkip)
        onClose?()
    }
}
