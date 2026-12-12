import AppKit
import DriftglassCore

// 1.1.1 (docs/02-architecture.md, "Increment 13 contract", rule 3): the panel a reset Steam row
// brings up. The text and the buttons are the contract's; while the restart runs it shows its
// steps («Steam закрывается…», «Кнопка возвращена», «Steam запускается…»), «Закрыть Steam» when the
// client has not ended 60 s after `steam://exit`, and the result. Everything it does goes through
// the model (`AppModel+RowKeeper.swift`); the presenter puts it on the main window as a sheet, or
// shows it as a panel of its own when no window is open. The self-test draws it off screen only.

/// The content of the panel.
@MainActor
final class RowResetPanelView: BackgroundView {
    static let width: CGFloat = 480

    let titleLabel = NSTextField(labelWithString: Text.rowResetTitle)
    let textLabel = NSTextField(wrappingLabelWithString: Text.rowResetText)
    let busyLabel = NSTextField(wrappingLabelWithString: "")
    let dontAskBox = NSButton(checkboxWithTitle: Text.rowResetDontAsk, target: nil, action: nil)
    private(set) var stepIcons: [NSImageView] = []
    private(set) var stepLabels: [NSTextField] = []
    private let stepsStack = NSStackView()
    let noteLabel = NSTextField(wrappingLabelWithString: "")
    let resultLabel = NSTextField(wrappingLabelWithString: "")
    let restartButton = NSButton(title: Text.buttonRestartSteam, target: nil, action: nil)
    let notNowButton = NSButton(title: Text.rowResetNotNow, target: nil, action: nil)
    let closeSteamButton = NSButton(title: Text.rowResetCloseSteam, target: nil, action: nil)
    let cancelButton = NSButton(title: Text.rowResetCancel, target: nil, action: nil)
    let closeButton = NSButton(title: Text.rowResetClose, target: nil, action: nil)

    var onRestart: (() -> Void)?
    var onNotNow: (() -> Void)?
    var onDontAsk: ((Bool) -> Void)?
    var onCloseSteam: (() -> Void)?
    var onCancel: (() -> Void)?
    var onClose: (() -> Void)?

    /// The panel it shows now.
    private(set) var shown: RowResetPanel?

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: Self.width, height: 240))
        build()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { return nil }

    private func build() {
        titleLabel.font = NSFont.systemFont(ofSize: 14, weight: .bold)
        for label in [textLabel, busyLabel, noteLabel, resultLabel] {
            label.preferredMaxLayoutWidth = Self.width - 48
            label.isSelectable = true
        }
        textLabel.font = NSFont.systemFont(ofSize: 13)
        busyLabel.font = NSFont.systemFont(ofSize: 11)
        busyLabel.textColor = .systemOrange
        noteLabel.font = NSFont.systemFont(ofSize: 11)
        noteLabel.textColor = .secondaryLabelColor
        resultLabel.font = NSFont.systemFont(ofSize: 12)
        stepsStack.orientation = .vertical
        stepsStack.alignment = .leading
        stepsStack.spacing = 6
        for title in [Text.rowResetStepQuitting, Text.rowResetStepPatched, Text.rowResetStepStarting] {
            let icon = NSImageView()
            icon.translatesAutoresizingMaskIntoConstraints = false
            icon.widthAnchor.constraint(equalToConstant: 16).isActive = true
            icon.heightAnchor.constraint(equalToConstant: 16).isActive = true
            let label = NSTextField(labelWithString: title)
            label.font = NSFont.systemFont(ofSize: 12)
            let row = NSStackView(views: [icon, label])
            row.spacing = 8
            stepIcons.append(icon)
            stepLabels.append(label)
            stepsStack.addArrangedSubview(row)
        }
        for (button, action) in [(restartButton, #selector(restartPressed(_:))), (notNowButton, #selector(notNowPressed(_:))),
                                 (dontAskBox, #selector(dontAskPressed(_:))), (closeSteamButton, #selector(closeSteamPressed(_:))),
                                 (cancelButton, #selector(cancelPressed(_:))), (closeButton, #selector(closePressed(_:)))] {
            button.target = self
            button.action = action
        }
        closeSteamButton.toolTip = Text.rowResetCloseSteamTip
        restartButton.toolTip = Text.steamBarButtonOffTip
        let spacer = NSView()
        spacer.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        let buttons = NSStackView(views: [spacer, closeSteamButton, cancelButton, notNowButton, restartButton, closeButton])
        buttons.orientation = .horizontal
        buttons.spacing = 10
        let stack = NSStackView(views: [titleLabel, textLabel, busyLabel, dontAskBox, stepsStack, noteLabel, resultLabel, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: Self.width),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 20),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -24),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -18),
            buttons.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
    }

    private static func symbol(_ state: RowResetPanel.StepState) -> (String, NSColor) {
        switch state {
        case .waiting: return ("circle", .tertiaryLabelColor)
        case .active: return ("arrow.triangle.2.circlepath", .controlAccentColor)
        case .done: return ("checkmark.circle.fill", .systemGreen)
        case .failed: return ("xmark.octagon.fill", .systemRed)
        }
    }

    /// The symbol a step shows now (for the self-test).
    func stepSymbol(_ index: Int) -> String? { shown.map { Self.symbol($0.steps[index].state).0 } }

    func update(_ panel: RowResetPanel, busy: Bool) {
        shown = panel
        let question = panel.stage == .question
        let running = panel.stage == .running
        let finished = panel.stage == .finished
        textLabel.isHidden = !question
        busyLabel.stringValue = panel.busyNote ?? ""
        busyLabel.isHidden = !question || panel.busyNote == nil
        dontAskBox.isHidden = !question
        dontAskBox.state = panel.dontAskAgain ? .on : .off
        restartButton.isHidden = !question
        notNowButton.isHidden = !question
        restartButton.keyEquivalent = question ? "\r" : ""
        notNowButton.keyEquivalent = question ? "\u{1b}" : ""
        stepsStack.isHidden = question
        for (index, step) in panel.steps.enumerated() where index < stepLabels.count {
            stepLabels[index].stringValue = step.title
            stepLabels[index].textColor = step.state == .waiting ? .secondaryLabelColor : .labelColor
            let (name, colour) = Self.symbol(step.state)
            stepIcons[index].image = NSImage(systemSymbolName: name, accessibilityDescription: step.title)
            stepIcons[index].contentTintColor = colour
        }
        noteLabel.stringValue = panel.note ?? ""
        noteLabel.isHidden = !running || panel.note == nil
        closeSteamButton.isHidden = !(running && panel.offersCloseSteam)
        // «Отмена» only together with «Закрыть Steam»: before that, Steam was just asked to quit and
        // the restart is not left half way.
        cancelButton.isHidden = !(running && panel.offersCloseSteam)
        resultLabel.stringValue = panel.result ?? ""
        resultLabel.textColor = panel.resultIsError ? .systemRed : .labelColor
        resultLabel.isHidden = !finished || panel.result == nil
        closeButton.isHidden = !finished
        closeButton.keyEquivalent = finished ? "\r" : ""
        Look.decorate(self)
        // As tall as what shows (the panel's window takes this size too).
        setFrameSize(NSSize(width: Self.width, height: fittingSize.height))
        layoutSubtreeIfNeeded()
    }

    @objc func restartPressed(_ sender: Any?) { onRestart?() }
    @objc func notNowPressed(_ sender: Any?) { onNotNow?() }
    @objc func dontAskPressed(_ sender: Any?) { onDontAsk?(dontAskBox.state == .on) }
    @objc func closeSteamPressed(_ sender: Any?) { onCloseSteam?() }
    @objc func cancelPressed(_ sender: Any?) { onCancel?() }
    @objc func closePressed(_ sender: Any?) { onClose?() }
}

/// Puts the panel where the contract says: a sheet on the main window when that window is open on
/// the screen, a panel of its own otherwise (a process started only for the panel, a window that
/// is miniaturized or hidden). The self-test (`live` false) never puts anything on the screen.
@MainActor
final class RowResetPresenter: NSObject, NSWindowDelegate {
    enum Presentation: Equatable {
        case none, sheet, standalone
    }

    weak var model: AppModel?
    weak var host: MainWindowController?
    /// False in the self-test: the panel is built and drawn, never shown.
    var live = true
    private(set) var view: RowResetPanelView?
    private(set) var panelWindow: NSPanel?
    /// Where it is now (always `none` when not live).
    private(set) var presentation = Presentation.none

    /// Where it goes: a sheet when a window is open on the screen and carries no other sheet
    /// («Настройки», a question). AppKit queues a second sheet behind the first, where the panel
    /// would wait unseen; then it is a panel of its own.
    static func place(panelOpen: Bool, windowOnScreen: Bool, otherSheet: Bool = false) -> Presentation {
        guard panelOpen else { return .none }
        return windowOnScreen && !otherSheet ? .sheet : .standalone
    }

    /// Where the panel would go now.
    var wanted: Presentation {
        let window = host?.window
        let onScreen = window.map { $0.isVisible && !$0.isMiniaturized } ?? false
        let attached = window?.attachedSheet
        let otherSheet = attached != nil && attached !== panelWindow
        return Self.place(panelOpen: model?.rowPanel != nil, windowOnScreen: onScreen && !NSApp.isHidden, otherSheet: otherSheet)
    }

    /// A second `--steam-row-reset` while the panel asks: the panel comes in front again (a panel
    /// of its own may have gone behind other windows).
    func bringForward() {
        guard live, let window = panelWindow else { return }
        switch presentation {
        case .standalone:
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        case .sheet:
            window.sheetParent?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        case .none:
            return
        }
    }

    /// Builds the view once (the self-test reads it).
    @discardableResult
    func makeView() -> RowResetPanelView {
        if let view { return view }
        let made = RowResetPanelView()
        made.onRestart = { [weak self] in self?.model?.perform(.rowPanelRestart) }
        made.onNotNow = { [weak self] in self?.model?.closeRowPanel() }
        made.onDontAsk = { [weak self] on in self?.model?.setRowPanelDontAsk(on) }
        made.onCloseSteam = { [weak self] in self?.model?.rowPanelCloseSteam() }
        made.onCancel = { [weak self] in self?.model?.cancelRowPanelRestart() }
        made.onClose = { [weak self] in self?.model?.closeRowPanel() }
        view = made
        return made
    }

    func render() {
        guard let model else { return }
        guard let panel = model.rowPanel else {
            dismiss()
            return
        }
        let view = makeView()
        view.update(panel, busy: model.isBusy)
        guard live else { return }
        let target = wanted
        guard target != presentation else {
            panelWindow?.setContentSize(view.fittingSize)
            return
        }
        dismiss()
        present(target, view: view)
    }

    private func makeWindow(_ view: RowResetPanelView) -> NSPanel {
        let window = NSPanel(contentRect: NSRect(origin: .zero, size: view.fittingSize), styleMask: [.titled, .closable], backing: .buffered, defer: true)
        window.title = Text.rowResetTitle
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.delegate = self
        window.contentView = view
        return window
    }

    private func present(_ target: Presentation, view: RowResetPanelView) {
        let window = makeWindow(view)
        panelWindow = window
        switch target {
        case .none:
            return
        case .sheet:
            guard let host = host?.window else { return }
            host.beginSheet(window)
        case .standalone:
            window.center()
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
        presentation = target
    }

    private func dismiss() {
        guard let window = panelWindow else {
            presentation = .none
            return
        }
        if let parent = window.sheetParent { parent.endSheet(window) } else { window.orderOut(nil) }
        window.contentView = nil
        panelWindow = nil
        presentation = .none
    }

    /// The close button of a panel of its own: «Не сейчас» or «Закрыть»; while the restart runs it
    /// does nothing (`AppModel.closeRowPanel`).
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        model?.closeRowPanel()
        return false
    }
}
