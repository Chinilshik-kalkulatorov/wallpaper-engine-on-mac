import AppKit
import DriftglassCore

/// The sheet «Удалить Driftglass» (increment 8, "Removing it"): what goes, measured, and what
/// stays; the switch for the library (off by default); «Отмена» and «Удалить…». «Удалить…» is the
/// first of two steps: the window then asks a question that names what will be deleted, and only
/// its «Удалить» starts the removal (`AppModel.Action.uninstall`).
@MainActor
final class UninstallPanel: BackgroundView {
    private let titleLabel = NSTextField(labelWithString: Text.uninstallTitle)
    private let introLabel = NSTextField(wrappingLabelWithString: Text.uninstallIntro)
    private let goesHeader = NSTextField(labelWithString: Text.uninstallGoesHeader)
    private let goesStack = NSStackView()
    let libraryCheckbox = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let libraryNote = NSTextField(wrappingLabelWithString: Text.uninstallLibraryNote)
    private let staysHeader = NSTextField(labelWithString: Text.uninstallStaysHeader)
    private let staysStack = NSStackView()
    let stateLabel = NSTextField(wrappingLabelWithString: "")
    let cancelButton = NSButton(title: Text.confirmCancel, target: nil, action: nil)
    let removeButton = NSButton(title: Text.buttonUninstall, target: nil, action: nil)
    var onAction: ((AppModel.Action) -> Void)?
    var onCancel: (() -> Void)?
    /// «Удалить…»: the window asks its question.
    var onRemove: (() -> Void)?

    private let stack = NSStackView()
    /// The lists scroll when they are taller than the screen allows; the buttons stay below them.
    let scrollView = ThinScrollView()
    private let document = FlippedView()
    private let buttons = NSStackView()
    private var shown: UninstallView?

    static let size = NSSize(width: 600, height: 560)
    private static let textWidth = size.width - 48
    /// The tallest the sheet gets: the visible height of the screen less room for the window's
    /// title bar and the main window's own, never more than 900 points.
    static var maximumHeight: CGFloat {
        let visible = NSScreen.main?.visibleFrame.height ?? 900
        return max(300, min(900, visible - 120))
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        build()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { return nil }

    /// The text of every line that goes, then of every line that stays (for the self-test).
    var goesTexts: [String] { texts(goesStack) }
    /// The note under the library switch is hidden (it is while the switch is on).
    var isLibraryNoteHidden: Bool { libraryNote.isHidden }
    var staysTexts: [String] { texts(staysStack) }

    private func texts(_ stack: NSStackView) -> [String] {
        stack.arrangedSubviews.compactMap { ($0 as? NSTextField)?.stringValue }
    }

    private func label(_ text: String, size: CGFloat = 12, secondary: Bool = false) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = NSFont.systemFont(ofSize: size)
        if secondary { label.textColor = .secondaryLabelColor }
        label.preferredMaxLayoutWidth = Self.textWidth - 14
        return label
    }

    private func build() {
        titleLabel.font = NSFont.systemFont(ofSize: 14, weight: .bold)
        introLabel.font = NSFont.systemFont(ofSize: 11)
        introLabel.textColor = .secondaryLabelColor
        introLabel.preferredMaxLayoutWidth = Self.textWidth
        for header in [goesHeader, staysHeader] { header.font = NSFont.systemFont(ofSize: 12, weight: .semibold) }
        for list in [goesStack, staysStack] {
            list.orientation = .vertical
            list.alignment = .leading
            list.spacing = 5
            list.edgeInsets = NSEdgeInsets(top: 0, left: 14, bottom: 0, right: 0)
        }
        libraryCheckbox.target = self
        libraryCheckbox.action = #selector(libraryToggled(_:))
        libraryNote.font = NSFont.systemFont(ofSize: 11)
        libraryNote.textColor = .secondaryLabelColor
        libraryNote.preferredMaxLayoutWidth = Self.textWidth
        stateLabel.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        stateLabel.preferredMaxLayoutWidth = Self.textWidth

        cancelButton.keyEquivalent = "\u{1b}"
        cancelButton.target = self
        cancelButton.action = #selector(cancelPressed(_:))
        removeButton.target = self
        removeButton.action = #selector(removePressed(_:))
        let spacer = NSView()
        spacer.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        for view in [spacer, cancelButton, removeButton] { buttons.addArrangedSubview(view) }
        buttons.orientation = .horizontal
        buttons.translatesAutoresizingMaskIntoConstraints = false

        let views: [NSView] = [titleLabel, introLabel, goesHeader, goesStack, libraryCheckbox, libraryNote, staysHeader, staysStack, stateLabel]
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
        stack.setCustomSpacing(14, after: introLabel)
        stack.setCustomSpacing(12, after: goesStack)
        stack.setCustomSpacing(3, after: libraryCheckbox)
        stack.setCustomSpacing(14, after: libraryNote)
        stack.setCustomSpacing(14, after: staysStack)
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

    /// The height the content needs at the sheet's width, at most `maximumHeight`: beyond it the
    /// lists scroll and «Отмена» and «Удалить…» stay in view.
    var fittedSize: NSSize {
        layoutSubtreeIfNeeded()
        let lists: CGFloat = ceil(stack.fittingSize.height)
        let row: CGFloat = ceil(buttons.fittingSize.height)
        // 18 above the lists, 2 below them, 12 to the buttons, 16 below the buttons.
        let needed: CGFloat = lists + row + 48
        return NSSize(width: Self.size.width, height: min(Self.maximumHeight, max(200, needed)))
    }

    /// The lists are taller than the sheet: they scroll.
    var scrolls: Bool {
        layoutSubtreeIfNeeded()
        return document.frame.height > scrollView.contentView.bounds.height + 0.5
    }

    func update(_ view: UninstallView) {
        defer { shown = view }
        if shown?.goes != view.goes { fill(goesStack, view.goes) }
        if shown?.stays != view.stays { fill(staysStack, view.stays) }
        goesHeader.isHidden = view.goes.isEmpty
        staysHeader.isHidden = view.stays.isEmpty
        libraryCheckbox.isHidden = view.librarySwitch == nil
        libraryNote.isHidden = view.librarySwitch == nil || view.includeLibrary
        stack.setCustomSpacing(libraryNote.isHidden ? 14 : 3, after: libraryCheckbox)
        libraryCheckbox.title = view.librarySwitch ?? ""
        libraryCheckbox.state = view.includeLibrary ? .on : .off
        libraryCheckbox.isEnabled = view.canRemove
        stateLabel.stringValue = view.state ?? ""
        stateLabel.isHidden = view.state == nil
        stateLabel.textColor = view.stateIsError ? .systemRed : .labelColor
        removeButton.isEnabled = view.canRemove
    }

    private func fill(_ list: NSStackView, _ lines: [UninstallView.Line]) {
        for old in list.arrangedSubviews {
            list.removeArrangedSubview(old)
            old.removeFromSuperview()
        }
        for line in lines {
            list.addArrangedSubview(label("• " + line.text))
            if let detail = line.detail {
                let small = label(detail, size: 11, secondary: true)
                list.addArrangedSubview(small)
                list.setCustomSpacing(7, after: small)
            }
        }
    }

    @objc func libraryToggled(_ sender: Any?) { onAction?(.setUninstallLibrary(libraryCheckbox.state == .on)) }
    @objc func cancelPressed(_ sender: Any?) { onCancel?() }
    @objc func removePressed(_ sender: Any?) { onRemove?() }
}

@MainActor
final class UninstallSheetController: NSObject {
    let window: NSWindow
    let panel = UninstallPanel(frame: NSRect(origin: .zero, size: UninstallPanel.size))
    /// True from «show» to «Отмена» (or the end of the removal).
    var isOpen = false

    override init() {
        window = NSWindow(contentRect: NSRect(origin: .zero, size: UninstallPanel.size), styleMask: [.titled], backing: .buffered, defer: true)
        super.init()
        window.title = Text.uninstallTitle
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
