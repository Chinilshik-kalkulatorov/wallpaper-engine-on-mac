import AppKit
import DriftglassCore

/// The sheet «Правила»: the rules of the agent (increment 4 contract, capability `rules`), read
/// from `state.rules` and changed with `set-rules`. Every control is disabled, with the reason
/// written out, when the agent does not run or does not list `rules`; a rule the agent does not
/// report is disabled on its own, and so is a rule whose own capability the agent does not list
/// (the switch for clicks on the desktop, capability `clicks`): its reason is written below it.
@MainActor
final class RulesPanel: BackgroundView {
    private let titleLabel = NSTextField(labelWithString: Text.rulesTitle)
    private let introLabel = NSTextField(wrappingLabelWithString: Text.rulesIntro)
    /// Why nothing can be changed, when nothing can.
    let reasonLabel = NSTextField(wrappingLabelWithString: "")
    private(set) var rows: [AgentRules.Name: PropertyRow] = [:]
    /// Below a rule: why this one rule cannot be changed while the others can. Hidden otherwise.
    private(set) var ownReasonLabels: [AgentRules.Name: NSTextField] = [:]
    let doneButton = NSButton(title: Text.buttonDone, target: nil, action: nil)
    var onAction: ((AppModel.Action) -> Void)?
    var onDone: (() -> Void)?

    // «Реакция на звук» (increment 6, capability `audio`): the switch of the rule, the state in
    // words, the button that asks for the permission (the owner's click only) and, when it is
    // denied, the one that opens System Settings at the right pane.
    let audioCheckbox = NSButton(checkboxWithTitle: Text.audioRuleLabel, target: nil, action: nil)
    let audioStateLabel = NSTextField(wrappingLabelWithString: "")
    let audioDetailLabel = NSTextField(wrappingLabelWithString: "")
    let audioReasonLabel = NSTextField(wrappingLabelWithString: "")
    let askPermissionButton = NSButton(title: Text.buttonAskPermission, target: nil, action: nil)
    let openPrivacyButton = NSButton(title: Text.buttonOpenPrivacy, target: nil, action: nil)

    static let size = NSSize(width: 500, height: 720)

    static func description(_ name: AgentRules.Name) -> PropertyDescription {
        let label = Text.ruleLabel(name)
        switch name {
        case .onBattery, .lowPowerMode:
            return PropertyDescription(name: name.rawValue, type: "combo", label: label, settable: true, value: .string("keep"),
                                       options: [.init(label: Text.ruleKeep, value: .string("keep")), .init(label: Text.rulePause, value: .string("pause"))])
        case .fps:
            return PropertyDescription(name: name.rawValue, type: "slider", label: label, settable: true, value: .number(Double(OptionValues.defaultFrameRate)),
                                       min: Double(OptionValues.fpsRange.lowerBound), max: Double(OptionValues.fpsRange.upperBound), fraction: false)
        case .sceneScale:
            return PropertyDescription(name: name.rawValue, type: "slider", label: label, settable: true, value: .number(1),
                                       min: AgentRules.scaleRange.lowerBound, max: AgentRules.scaleRange.upperBound, step: 0.05, fraction: true)
        case .pauseWhenCovered:
            return PropertyDescription(name: name.rawValue, type: "bool", label: label, settable: true, value: .bool(true))
        case .clicks:
            // Off until the agent reports the rule: an agent that does not pass clicks on must
            // not be shown with the switch on.
            return PropertyDescription(name: name.rawValue, type: "bool", label: label, settable: true, value: .bool(false))
        case .audio:
            // Drawn by its own section (`updateAudio`); a menu of the two words, should it be built.
            return PropertyDescription(name: name.rawValue, type: "combo", label: label, settable: true, value: .string("on"),
                                       options: [.init(label: Text.ruleValue(.audio, .string("on")), value: .string("on")),
                                                 .init(label: Text.ruleValue(.audio, .string("off")), value: .string("off"))])
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        build()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { return nil }

    func row(_ name: AgentRules.Name) -> PropertyRow? { rows[name] }

    /// The reason written below a rule, when one is: nil while the label is hidden.
    func ownReason(_ name: AgentRules.Name) -> String? {
        guard let label = ownReasonLabels[name], !label.isHidden else { return nil }
        return label.stringValue
    }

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

        var views: [NSView] = [titleLabel, introLabel, reasonLabel]
        let notes: [AgentRules.Name: String] = [.fps: Text.ruleFpsNote, .sceneScale: Text.ruleSceneScaleNote, .pauseWhenCovered: Text.rulePauseWhenCoveredNote,
                                                .clicks: Text.ruleClicksNote]
        for name in AgentRules.Name.allCases where name != .audio {
            let formatter: ((PropertyValue) -> String)? = name == .fps || name == .sceneScale ? { Text.ruleValue(name, $0) } : nil
            let row = PropertyRow(Self.description(name), valueFormatter: formatter)
            row.onChange = { [weak self] _, value in self?.onAction?(.setRule(name: name, value: value)) }
            rows[name] = row
            views.append(row)
            if let text = notes[name] { views.append(note(text)) }
            if name.capability != nil {
                // Written out, not only a tooltip: why this rule alone cannot be changed.
                let own = note("")
                own.textColor = .systemOrange
                own.isHidden = true
                ownReasonLabels[name] = own
                views.append(own)
            }
        }
        // «Реакция на звук».
        let audioSeparator = NSBox()
        audioSeparator.boxType = .separator
        audioCheckbox.target = self
        audioCheckbox.action = #selector(audioToggled(_:))
        audioStateLabel.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        audioStateLabel.preferredMaxLayoutWidth = Self.size.width - 48
        for label in [audioDetailLabel, audioReasonLabel] {
            label.font = NSFont.systemFont(ofSize: 11)
            label.textColor = .secondaryLabelColor
            label.preferredMaxLayoutWidth = Self.size.width - 48
        }
        audioReasonLabel.textColor = .systemOrange
        askPermissionButton.target = self
        askPermissionButton.action = #selector(askPermission(_:))
        askPermissionButton.toolTip = Text.askPermissionTip
        openPrivacyButton.target = self
        openPrivacyButton.action = #selector(openPrivacy(_:))
        openPrivacyButton.toolTip = Text.openPrivacyTip
        for button in [askPermissionButton, openPrivacyButton] { button.setContentCompressionResistancePriority(.required, for: .horizontal) }
        let audioButtons = NSStackView(views: [askPermissionButton, openPrivacyButton])
        audioButtons.orientation = .horizontal
        audioButtons.spacing = 8
        let audioSpacer = NSView()
        audioSpacer.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        audioButtons.addArrangedSubview(audioSpacer)
        views += [audioSeparator, audioCheckbox, audioStateLabel, audioDetailLabel, note(Text.audioRuleNote), audioReasonLabel, audioButtons]

        doneButton.keyEquivalent = "\r"
        doneButton.target = self
        doneButton.action = #selector(donePressed(_:))
        let spacer = NSView()
        spacer.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        let buttons = NSStackView(views: [spacer, doneButton])
        buttons.orientation = .horizontal
        // The same room above the button whether the line before it is shown or hidden (a
        // hidden view takes its spacing with it).
        let gap = NSView()
        gap.heightAnchor.constraint(equalToConstant: 0).isActive = true
        views.append(gap)
        views.append(buttons)

        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 9
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        for view in views { view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        // More room before every rule than between a rule and its note.
        for name in AgentRules.Name.allCases {
            if let row = rows[name], let index = views.firstIndex(of: row), index > 0 { stack.setCustomSpacing(16, after: views[index - 1]) }
        }
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 18),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -24),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -16),
            widthAnchor.constraint(equalToConstant: Self.size.width),
        ])
    }

    /// Draws what the agent reports. A value the owner has just chosen stays on screen until the
    /// model has answered for it.
    func update(_ view: RulesView, busy: Bool) {
        reasonLabel.stringValue = view.reason ?? ""
        reasonLabel.isHidden = view.reason == nil
        for name in AgentRules.Name.allCases {
            guard let row = rows[name] else { continue }
            var description = Self.description(name)
            // A rule that is blocked on its own keeps the default of `description`, whatever is reported.
            if let reported = view.rules[name], view.blocked[name] == nil { description.value = reported }
            row.update(description, busy: busy)
            let reason = view.reason(for: name)
            row.setEnabled(reason == nil, reason: reason)
            // The reason of the whole sheet stands at its top; the reason of one rule below it.
            if let own = ownReasonLabels[name] {
                let text = view.enabled ? view.blocked[name] : nil
                own.stringValue = text ?? ""
                own.isHidden = text == nil
            }
        }
    }

    /// Draws «Реакция на звук».
    func updateAudio(_ view: AudioView, rules: RulesView, busy: Bool) {
        let reason = view.available ? rules.reason(for: .audio) : view.reason
        audioCheckbox.isEnabled = reason == nil && view.ruleOn != nil && !busy
        audioCheckbox.state = view.ruleOn == true ? .on : .off
        audioCheckbox.toolTip = reason
        audioStateLabel.stringValue = view.available ? Text.audioStateLine(view.state) : ""
        audioStateLabel.isHidden = !view.available
        audioDetailLabel.stringValue = view.detail ?? ""
        audioDetailLabel.isHidden = view.detail == nil
        audioReasonLabel.stringValue = reason ?? ""
        audioReasonLabel.isHidden = reason == nil
        askPermissionButton.isEnabled = view.available && view.canAskPermission && !busy
        askPermissionButton.toolTip = view.permissionDenied ? Text.askPermissionDeniedTip : view.asking ? Text.askPermissionWaitingTip : Text.askPermissionTip
        askPermissionButton.isHidden = !view.available
        openPrivacyButton.isHidden = !view.available || !view.offersSettings
    }

    @objc private func audioToggled(_ sender: NSButton) {
        onAction?(.setRule(name: .audio, value: .string(sender.state == .on ? "on" : "off")))
    }

    @objc func askPermission(_ sender: Any?) { onAction?(.requestAudioPermission) }
    @objc func openPrivacy(_ sender: Any?) { onAction?(.openAudioSettings) }

    @objc private func donePressed(_ sender: Any?) { onDone?() }
}

/// The window the rules are shown in: a sheet on the main window.
@MainActor
final class RulesSheetController: NSObject {
    let window: NSWindow
    let panel = RulesPanel(frame: NSRect(origin: .zero, size: RulesPanel.size))

    override init() {
        window = NSWindow(contentRect: NSRect(origin: .zero, size: RulesPanel.size), styleMask: [.titled], backing: .buffered, defer: true)
        super.init()
        window.title = Text.rulesTitle
        window.isReleasedWhenClosed = false
        window.contentView = panel
    }
}
