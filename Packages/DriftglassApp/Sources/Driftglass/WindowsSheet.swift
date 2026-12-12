import AppKit
import DriftglassCore

/// The sheet «Перенести с Windows» (increment 9): what was chosen; the switches for what to bring;
/// what the scan found, before anything is copied; «Перенести» with its progress and «Остановить»;
/// the result with what was skipped and why; afterwards «Поставить, как было на Windows». It only
/// draws `WindowsTransferView` and reports clicks; the window controller turns them into model
/// actions, so the self-test presses the same controls.
@MainActor
final class WindowsTransferPanel: BackgroundView {
    private let titleLabel = NSTextField(labelWithString: Text.windowsSheetTitle)
    private let introLabel = NSTextField(wrappingLabelWithString: Text.windowsSheetIntro)
    let chosenLabel = NSTextField(wrappingLabelWithString: "")
    private let switchesHeader = NSTextField(labelWithString: Text.windowsSwitchesTitle)
    let switchesStack = NSStackView()
    let sectionsStack = NSStackView()
    let progressBar = NSProgressIndicator()
    let progressLabel = NSTextField(wrappingLabelWithString: "")
    let stateLabel = NSTextField(wrappingLabelWithString: "")
    let applyNoteLabel = NSTextField(wrappingLabelWithString: "")

    let chooseButton = NSButton(title: Text.buttonWindowsChoose, target: nil, action: nil)
    let applyButton = NSButton(title: Text.buttonWindowsApply, target: nil, action: nil)
    let stopButton = NSButton(title: Text.buttonWindowsStop, target: nil, action: nil)
    let transferButton = NSButton(title: Text.buttonWindowsTransferNow, target: nil, action: nil)
    let closeButton = NSButton(title: Text.buttonClose, target: nil, action: nil)

    var onAction: ((AppModel.Action) -> Void)?
    var onChoose: (() -> Void)?
    var onClose: (() -> Void)?

    private let stack = NSStackView()
    let scrollView = ThinScrollView()
    private let document = FlippedView()
    private let buttons = NSStackView()
    private var shown: WindowsTransferView?
    /// The switch boxes by the path of their part.
    private(set) var switchBoxes: [String: NSButton] = [:]

    static let size = NSSize(width: 720, height: 640)
    private static let textWidth = size.width - 48
    static var maximumHeight: CGFloat {
        let visible = NSScreen.main?.visibleFrame.height ?? 900
        return max(320, min(900, visible - 120))
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        build()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { return nil }

    /// Every line of the sections, then their details, for the self-test.
    var sectionTexts: [String] {
        sectionsStack.arrangedSubviews.compactMap { ($0 as? NSTextField)?.stringValue }
    }

    var switchTitles: [String] { switchBoxes.values.map(\.title).sorted() }

    private func label(_ text: String, size: CGFloat = 12, secondary: Bool = false, bold: Bool = false) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = bold ? NSFont.systemFont(ofSize: size, weight: .semibold) : NSFont.systemFont(ofSize: size)
        if secondary { label.textColor = .secondaryLabelColor }
        label.preferredMaxLayoutWidth = Self.textWidth - 14
        label.isSelectable = true
        return label
    }

    private func build() {
        titleLabel.font = NSFont.systemFont(ofSize: 14, weight: .bold)
        for text in [introLabel, chosenLabel, progressLabel, stateLabel, applyNoteLabel] {
            text.preferredMaxLayoutWidth = Self.textWidth
            text.isSelectable = true
        }
        introLabel.font = NSFont.systemFont(ofSize: 11)
        introLabel.textColor = .secondaryLabelColor
        chosenLabel.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        switchesHeader.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        stateLabel.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        applyNoteLabel.font = NSFont.systemFont(ofSize: 11)
        progressLabel.font = NSFont.systemFont(ofSize: 11)
        progressLabel.textColor = .secondaryLabelColor
        progressBar.style = .bar
        progressBar.minValue = 0
        progressBar.isIndeterminate = false
        for list in [switchesStack, sectionsStack] {
            list.orientation = .vertical
            list.alignment = .leading
            list.spacing = 4
        }
        switchesStack.edgeInsets = NSEdgeInsets(top: 0, left: 8, bottom: 0, right: 0)

        for (button, selector) in [(chooseButton, #selector(choosePressed(_:))), (applyButton, #selector(applyPressed(_:))),
                                   (stopButton, #selector(stopPressed(_:))), (transferButton, #selector(transferPressed(_:))),
                                   (closeButton, #selector(closePressed(_:)))] {
            button.target = self
            button.action = selector
        }
        closeButton.keyEquivalent = "\u{1b}"
        let spacer = NSView()
        spacer.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        for view in [chooseButton, spacer, applyButton, stopButton, transferButton, closeButton] { buttons.addArrangedSubview(view) }
        buttons.orientation = .horizontal
        buttons.translatesAutoresizingMaskIntoConstraints = false

        let views: [NSView] = [titleLabel, introLabel, chosenLabel, switchesHeader, switchesStack, progressBar, progressLabel,
                               stateLabel, applyNoteLabel, sectionsStack]
        views.forEach(stack.addArrangedSubview)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        document.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(stack)
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = false
        scrollView.documentView = document
        addSubview(scrollView)
        addSubview(buttons)
        for view in views { view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        stack.setCustomSpacing(12, after: introLabel)
        stack.setCustomSpacing(12, after: switchesStack)
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: buttons.topAnchor, constant: -12),
            document.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
            document.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            document.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor),
            stack.topAnchor.constraint(equalTo: document.topAnchor, constant: 18),
            stack.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -24),
            stack.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -2),
            buttons.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 24),
            buttons.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -24),
            buttons.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -16),
            widthAnchor.constraint(equalToConstant: Self.size.width),
        ])
    }

    var fittedSize: NSSize {
        layoutSubtreeIfNeeded()
        let content = ceil(stack.fittingSize.height)
        let row = ceil(buttons.fittingSize.height)
        return NSSize(width: Self.size.width, height: min(Self.maximumHeight, max(260, content + row + 48)))
    }

    func update(_ view: WindowsTransferView) {
        defer { shown = view }
        chosenLabel.stringValue = view.chosen
        if shown?.switches != view.switches { fillSwitches(view.switches) }
        for box in switchBoxes.values { box.isEnabled = view.switchesEnabled }
        switchesHeader.isHidden = view.switches.isEmpty
        switchesStack.isHidden = view.switches.isEmpty
        if shown?.sections != view.sections { fillSections(view.sections) }
        progressBar.isHidden = !view.showsProgress
        progressLabel.isHidden = !view.showsProgress
        progressLabel.stringValue = view.progressText
        progressBar.maxValue = max(1, view.progressTotal)
        progressBar.doubleValue = min(view.progressDone, max(1, view.progressTotal))
        stateLabel.stringValue = view.state ?? ""
        stateLabel.isHidden = view.state == nil
        stateLabel.textColor = view.stateIsError ? .systemRed : .labelColor
        applyNoteLabel.stringValue = view.applyNote ?? ""
        applyNoteLabel.isHidden = view.applyNote == nil
        applyNoteLabel.textColor = view.applyNoteIsError ? .systemRed : .secondaryLabelColor
        chooseButton.isEnabled = view.canChoose
        transferButton.isEnabled = view.canTransfer
        transferButton.isHidden = view.showsApply
        stopButton.isHidden = !view.showsProgress
        stopButton.isEnabled = view.canStop
        applyButton.isHidden = !view.showsApply
        applyButton.isEnabled = view.canApply
        closeButton.isEnabled = view.canClose
        transferButton.keyEquivalent = view.canTransfer ? "\r" : ""
    }

    private func fillSwitches(_ switches: [WindowsTransferView.Switch]) {
        for old in switchesStack.arrangedSubviews {
            switchesStack.removeArrangedSubview(old)
            old.removeFromSuperview()
        }
        switchBoxes = [:]
        for item in switches {
            let box = NSButton(checkboxWithTitle: item.title, target: self, action: #selector(switchToggled(_:)))
            box.state = item.isOn ? .on : .off
            box.identifier = NSUserInterfaceItemIdentifier(item.path)
            box.lineBreakMode = .byTruncatingMiddle
            box.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            switchesStack.addArrangedSubview(box)
            box.widthAnchor.constraint(lessThanOrEqualToConstant: Self.textWidth - 8).isActive = true
            switchBoxes[item.path] = box
            if !item.detail.isEmpty {
                let detail = label(item.detail, size: 11, secondary: true)
                detail.preferredMaxLayoutWidth = Self.textWidth - 40
                let indented = NSStackView(views: [detail])
                indented.edgeInsets = NSEdgeInsets(top: 0, left: 20, bottom: 0, right: 0)
                switchesStack.addArrangedSubview(indented)
                switchesStack.setCustomSpacing(7, after: indented)
            }
        }
    }

    private func fillSections(_ sections: [WindowsTransferView.Section]) {
        for old in sectionsStack.arrangedSubviews {
            sectionsStack.removeArrangedSubview(old)
            old.removeFromSuperview()
        }
        for section in sections {
            let title = label(section.title, bold: true)
            sectionsStack.addArrangedSubview(title)
            if let previous = sectionsStack.arrangedSubviews.dropLast().last { sectionsStack.setCustomSpacing(12, after: previous) }
            for line in section.lines {
                let text = label("• " + line.text)
                if line.isWarning { text.textColor = .systemOrange }
                sectionsStack.addArrangedSubview(text)
                if let detail = line.detail, !detail.isEmpty {
                    let small = label(detail, size: 11, secondary: true)
                    sectionsStack.addArrangedSubview(small)
                }
            }
        }
    }

    @objc func switchToggled(_ sender: NSButton) {
        guard let path = sender.identifier?.rawValue else { return }
        onAction?(.windowsSetPart(path: path, on: sender.state == .on))
    }
    @objc func choosePressed(_ sender: Any?) { onChoose?() }
    @objc func transferPressed(_ sender: Any?) { onAction?(.windowsTransfer) }
    @objc func stopPressed(_ sender: Any?) { onAction?(.windowsStop) }
    @objc func applyPressed(_ sender: Any?) { onAction?(.windowsApplySelection) }
    @objc func closePressed(_ sender: Any?) { onClose?() }
}

@MainActor
final class WindowsSheetController: NSObject {
    let window: NSWindow
    let panel = WindowsTransferPanel(frame: NSRect(origin: .zero, size: WindowsTransferPanel.size))
    var isOpen = false

    override init() {
        window = NSWindow(contentRect: NSRect(origin: .zero, size: WindowsTransferPanel.size), styleMask: [.titled], backing: .buffered, defer: true)
        super.init()
        window.title = Text.windowsSheetTitle
        window.isReleasedWhenClosed = false
        window.contentView = panel
    }

    func fit() {
        let size = panel.fittedSize
        guard abs(window.contentRect(forFrameRect: window.frame).height - size.height) > 0.5 else { return }
        window.setContentSize(size)
    }
}
