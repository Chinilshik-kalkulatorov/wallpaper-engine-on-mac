import AppKit
import DriftglassCore

/// The sheet «Заставка» (increment 7, capability `screensaver`): the switch, «Через» N minutes,
/// «Что показывать» («Текущие обои» or a wallpaper of the library; a program for Windows is not
/// offered), «Не включать, пока воспроизводится видео», «Показать сейчас», and the state in words
/// that follows the agent. Without an agent, or with one that does not list the capability, the
/// controls are absent and the reason stands in their place.
@MainActor
final class ScreensaverPanel: BackgroundView, NSTextFieldDelegate {
    private let titleLabel = NSTextField(labelWithString: Text.screensaverTitle)
    private let introLabel = NSTextField(wrappingLabelWithString: Text.screensaverIntro)
    let reasonLabel = NSTextField(wrappingLabelWithString: "")
    let enabledCheckbox = NSButton(checkboxWithTitle: Text.screensaverEnable, target: nil, action: nil)
    let minutesField = NSTextField(string: "")
    let minutesStepper = NSStepper()
    let sourcePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    let mediaCheckbox = NSButton(checkboxWithTitle: Text.screensaverRespectMedia, target: nil, action: nil)
    let stateLabel = NSTextField(wrappingLabelWithString: "")
    let detailLabel = NSTextField(labelWithString: "")
    let showNowButton = NSButton(title: Text.buttonShowScreensaver, target: nil, action: nil)
    let doneButton = NSButton(title: Text.buttonDone, target: nil, action: nil)
    var onAction: ((AppModel.Action) -> Void)?
    var onDone: (() -> Void)?

    /// Every view that is shown only while the controls are available.
    private var controls: [NSView] = []
    private var popupSignature: [String] = ["?"]
    private let stack = NSStackView()
    /// The minutes the agent reported last, and the text of «Через» sent since (ending the
    /// editing twice, by Return and then by «Готово», sends once).
    private var shownMinutes = ScreensaverStatus.defaultMinutes
    private var sentMinutes: String?

    static let size = NSSize(width: 540, height: 520)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        build()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { return nil }

    private func note(_ text: String) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = NSFont.systemFont(ofSize: 11)
        label.textColor = .secondaryLabelColor
        label.preferredMaxLayoutWidth = Self.size.width - 48
        return label
    }

    private func build() {
        titleLabel.font = NSFont.systemFont(ofSize: 14, weight: .bold)
        introLabel.font = NSFont.systemFont(ofSize: 11)
        introLabel.textColor = .secondaryLabelColor
        introLabel.preferredMaxLayoutWidth = Self.size.width - 48
        reasonLabel.font = NSFont.systemFont(ofSize: 12)
        reasonLabel.textColor = .systemOrange
        reasonLabel.preferredMaxLayoutWidth = Self.size.width - 48
        reasonLabel.isHidden = true

        enabledCheckbox.target = self
        enabledCheckbox.action = #selector(enabledToggled(_:))

        let after = NSTextField(labelWithString: Text.screensaverAfter)
        // Whatever is typed goes to the model, which refuses with words what is out of range.
        minutesField.alignment = .right
        minutesField.widthAnchor.constraint(equalToConstant: 52).isActive = true
        minutesField.target = self
        minutesField.action = #selector(minutesTyped(_:))
        minutesField.delegate = self
        // Ending the editing in any way (another control, «Готово», closing) sends the value.
        minutesField.cell?.sendsActionOnEndEditing = true
        minutesStepper.minValue = Double(ScreensaverStatus.minutesRange.lowerBound)
        minutesStepper.maxValue = Double(ScreensaverStatus.minutesRange.upperBound)
        minutesStepper.increment = 1
        minutesStepper.valueWraps = false
        minutesStepper.target = self
        minutesStepper.action = #selector(minutesStepped(_:))
        let unit = NSTextField(labelWithString: Text.screensaverMinutesUnit)
        let minutesRow = NSStackView(views: [after, minutesField, minutesStepper, unit])
        minutesRow.orientation = .horizontal
        minutesRow.spacing = 6

        let what = NSTextField(labelWithString: Text.screensaverWhat)
        what.setContentHuggingPriority(.required, for: .horizontal)
        sourcePopup.target = self
        sourcePopup.action = #selector(sourcePicked(_:))
        sourcePopup.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let whatRow = NSStackView(views: [what, sourcePopup])
        whatRow.orientation = .horizontal
        whatRow.spacing = 8
        let whatNote = note(Text.screensaverWhatNote)

        mediaCheckbox.target = self
        mediaCheckbox.action = #selector(mediaToggled(_:))
        let mediaNote = note(Text.screensaverRespectMediaNote)

        let separator = NSBox()
        separator.boxType = .separator
        stateLabel.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        stateLabel.preferredMaxLayoutWidth = Self.size.width - 48
        detailLabel.font = NSFont.systemFont(ofSize: 11)
        detailLabel.textColor = .secondaryLabelColor
        showNowButton.target = self
        showNowButton.action = #selector(showNowPressed(_:))
        let showRow = NSStackView(views: [showNowButton])
        showRow.orientation = .horizontal
        let showNote = note(Text.screensaverShowNote)

        controls = [enabledCheckbox, minutesRow, whatRow, whatNote, mediaCheckbox, mediaNote, separator, stateLabel, detailLabel, showRow, showNote]

        doneButton.keyEquivalent = "\r"
        doneButton.target = self
        doneButton.action = #selector(donePressed(_:))
        let spacer = NSView()
        spacer.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        let buttons = NSStackView(views: [spacer, doneButton])
        buttons.orientation = .horizontal
        let gap = NSView()
        gap.heightAnchor.constraint(equalToConstant: 0).isActive = true
        let views: [NSView] = [titleLabel, introLabel, reasonLabel] + controls + [gap, buttons]

        views.forEach(stack.addArrangedSubview)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 9
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        for view in views { view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        stack.setCustomSpacing(16, after: introLabel)
        stack.setCustomSpacing(16, after: reasonLabel)
        stack.setCustomSpacing(14, after: enabledCheckbox)
        stack.setCustomSpacing(4, after: whatRow)
        stack.setCustomSpacing(14, after: whatNote)
        stack.setCustomSpacing(4, after: mediaCheckbox)
        stack.setCustomSpacing(14, after: separator)
        stack.setCustomSpacing(4, after: stateLabel)
        stack.setCustomSpacing(14, after: detailLabel)
        stack.setCustomSpacing(4, after: showRow)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 18),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -24),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -16),
            widthAnchor.constraint(equalToConstant: Self.size.width),
        ])
    }

    /// The titles of «Что показывать» (for the self-test).
    var sourceTitles: [String] { sourcePopup.itemArray.filter { !$0.isSeparatorItem }.map(\.title) }

    /// The height the content needs at the sheet's width (the sheet is sized to it).
    var fittedSize: NSSize {
        layoutSubtreeIfNeeded()
        return NSSize(width: Self.size.width, height: min(900, max(140, ceil(stack.fittingSize.height) + 34)))
    }

    /// Ends the editing of «Через» so that what was typed is sent (by the field's action) before
    /// the sheet closes; Return is taken by «Готово» before the field sees it, and a click on a
    /// button does not take the focus from the field.
    func commitEditing() {
        guard minutesField.currentEditor() != nil else { return }
        if let window = minutesField.window, window.makeFirstResponder(nil), minutesField.currentEditor() == nil { return }
        // The field would not give up the focus: send what it holds and drop the editing.
        minutesTyped(nil)
        minutesField.abortEditing()
    }

    /// Before the sheet is shown again: an editing left behind is dropped, so that the field
    /// shows what the agent has.
    func prepareToShow() {
        if minutesField.currentEditor() != nil { minutesField.abortEditing() }
        sentMinutes = nil
    }

    func controlTextDidChange(_ notification: Notification) {
        // A new text may be sent again.
        sentMinutes = nil
    }

    /// Draws what the agent reports. A field the owner is typing into is left alone.
    func update(_ view: ScreensaverView, busy: Bool) {
        reasonLabel.stringValue = view.reason ?? ""
        reasonLabel.isHidden = view.reason == nil
        for control in controls { control.isHidden = !view.available }
        guard view.available else { return }
        enabledCheckbox.state = view.enabled ? .on : .off
        enabledCheckbox.isEnabled = !busy
        if view.minutes != shownMinutes {
            shownMinutes = view.minutes
            sentMinutes = nil
        }
        if minutesField.currentEditor() == nil { minutesField.stringValue = "\(view.minutes)" }
        minutesStepper.integerValue = view.minutes
        mediaCheckbox.state = view.respectMedia ? .on : .off
        rebuildPopup(view)
        stateLabel.stringValue = view.state
        stateLabel.textColor = view.state.hasPrefix("Не включится") ? .systemOrange : .labelColor
        detailLabel.stringValue = view.detail ?? ""
        detailLabel.isHidden = view.detail == nil
        showNowButton.isEnabled = view.canShowNow && !busy
        showNowButton.toolTip = view.showNowReason
    }

    private func rebuildPopup(_ view: ScreensaverView) {
        let signature = view.choices.map { $0.id + "\u{1}" + $0.title } + ["|", view.sourceElsewhere ?? ""]
        if signature != popupSignature {
            popupSignature = signature
            let menu = NSMenu()
            menu.autoenablesItems = false
            let current = NSMenuItem(title: Text.screensaverCurrent, action: nil, keyEquivalent: "")
            current.representedObject = nil
            menu.addItem(current)
            if let elsewhere = view.sourceElsewhere {
                let item = NSMenuItem(title: Text.screensaverElsewhere(elsewhere), action: nil, keyEquivalent: "")
                item.representedObject = ScreensaverPanel.elsewhereMarker
                menu.addItem(item)
            }
            if !view.choices.isEmpty { menu.addItem(.separator()) }
            for entry in view.choices {
                let item = NSMenuItem(title: Text.monitorChoiceWallpaper(entry.title, kind: entry.kind), action: nil, keyEquivalent: "")
                item.representedObject = entry.id
                menu.addItem(item)
            }
            sourcePopup.menu = menu
        }
        let wanted: String? = view.sourceItemID ?? (view.sourceElsewhere == nil ? nil : ScreensaverPanel.elsewhereMarker)
        let index = sourcePopup.itemArray.firstIndex { ($0.representedObject as? String) == wanted && !$0.isSeparatorItem } ?? 0
        if sourcePopup.indexOfSelectedItem != index { sourcePopup.selectItem(at: index) }
    }

    /// The entry of a wallpaper the library does not hold: chosen by the agent, not by the owner.
    static let elsewhereMarker = "\u{1}elsewhere"

    /// Selects a wallpaper of «Что показывать» (nil: «Текущие обои») and sends it, as a choice
    /// with the mouse does (for the self-test). False when it is not offered.
    @discardableResult
    func pickSource(_ itemID: String?) -> Bool {
        guard let index = sourcePopup.itemArray.firstIndex(where: { !$0.isSeparatorItem && ($0.representedObject as? String) == itemID }) else { return false }
        sourcePopup.selectItem(at: index)
        sourcePicked(sourcePopup)
        return true
    }

    @objc private func enabledToggled(_ sender: NSButton) { onAction?(.setScreensaver(.enabled(sender.state == .on))) }
    @objc private func mediaToggled(_ sender: NSButton) { onAction?(.setScreensaver(.respectMedia(sender.state == .on))) }

    @objc func minutesTyped(_ sender: Any?) {
        let text = minutesField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        // A number that is not whole, or not a number, goes to the model as 0, which it refuses with words.
        guard let minutes = ScreensaverView.minutesToSend(typed: text, shown: shownMinutes, alreadySent: sentMinutes) else { return }
        sentMinutes = text
        onAction?(.setScreensaver(.idleMinutes(minutes)))
    }

    @objc private func minutesStepped(_ sender: NSStepper) {
        // The stepper's value wins over a text being typed.
        if minutesField.currentEditor() != nil { minutesField.abortEditing() }
        sentMinutes = "\(sender.integerValue)"
        minutesField.stringValue = "\(sender.integerValue)"
        onAction?(.setScreensaver(.idleMinutes(sender.integerValue)))
    }

    @objc private func sourcePicked(_ sender: Any?) {
        let picked = sourcePopup.selectedItem?.representedObject as? String
        // The wallpaper the agent named and the library does not hold stays as it is.
        guard picked != ScreensaverPanel.elsewhereMarker else { return }
        onAction?(.setScreensaver(.source(itemID: picked)))
    }

    @objc func showNowPressed(_ sender: Any?) { onAction?(.showScreensaver) }
    @objc private func donePressed(_ sender: Any?) { onDone?() }
}

/// The window «Заставка» is shown in: a sheet on the main window.
@MainActor
final class ScreensaverSheetController: NSObject {
    let window: NSWindow
    let panel = ScreensaverPanel(frame: NSRect(origin: .zero, size: ScreensaverPanel.size))
    /// True from «show» to «Готово»: only an open sheet is drawn again with every change.
    var isOpen = false

    override init() {
        window = NSWindow(contentRect: NSRect(origin: .zero, size: ScreensaverPanel.size), styleMask: [.titled], backing: .buffered, defer: true)
        super.init()
        window.title = Text.screensaverTitle
        window.isReleasedWhenClosed = false
        window.contentView = panel
    }

    /// The sheet as tall as its content.
    func fit() {
        let size = panel.fittedSize
        guard abs(window.contentRect(forFrameRect: window.frame).height - size.height) > 0.5 else { return }
        window.setContentSize(size)
    }
}
