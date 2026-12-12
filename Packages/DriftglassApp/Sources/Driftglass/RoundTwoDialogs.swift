import AppKit
import DriftglassCore

// Increment 11, round 2: the dialogs of «Ваши пресеты» as Wallpaper Engine has them («Применить
// ко всем обоям» with a box per option, «Поделиться пресетом» with its JSON text), the overlay
// «Мониторы», and what the window asks through them (the main window's extension at the end).

/// «Применить ко всем обоям и установить значения по умолчанию».
@MainActor
final class ApplyToAllPanel: BackgroundView {
    static let size = NSSize(width: 480, height: 520)

    private let stack = NSStackView()
    private let boxesStack = NSStackView()
    private(set) var boxes: [String: NSButton] = [:]
    let allButton = NSButton(radioButtonWithTitle: Text.applyToAllScopeAll, target: nil, action: nil)
    let selectionButton = NSButton(radioButtonWithTitle: "", target: nil, action: nil)
    let okButton = NSButton(title: Text.buttonOK, target: nil, action: nil)
    let cancelButton = NSButton(title: Text.buttonCancelChanges, target: nil, action: nil)
    private(set) var shown: ApplyToAllView?
    /// «ОК»: the ticked options, and the chosen wallpapers when only they are meant.
    var onDone: ((_ options: [String], _ selection: [String]?) -> Void)?
    var onCancel: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        let title = NSTextField(wrappingLabelWithString: Text.applyToAllTitle)
        title.font = NSFont.systemFont(ofSize: 14, weight: .bold)
        title.preferredMaxLayoutWidth = Self.size.width - 48
        boxesStack.orientation = .vertical
        boxesStack.alignment = .leading
        boxesStack.spacing = 5
        for button in [allButton, selectionButton] {
            button.target = self
            button.action = #selector(scopeChanged(_:))
        }
        okButton.keyEquivalent = "\r"
        okButton.target = self
        okButton.action = #selector(okPressed(_:))
        cancelButton.keyEquivalent = "\u{1b}"
        cancelButton.target = self
        cancelButton.action = #selector(cancelPressed(_:))
        let separator = NSBox()
        separator.boxType = .separator
        let spacer = NSView()
        spacer.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        let buttons = NSStackView(views: [spacer, okButton, cancelButton])
        buttons.orientation = .horizontal
        for view in [title, boxesStack, separator, allButton, selectionButton, buttons] as [NSView] { stack.addArrangedSubview(view) }
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        for view in [separator, buttons] as [NSView] { view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 18),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -24),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -16),
            widthAnchor.constraint(equalToConstant: Self.size.width),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { return nil }

    var fittedSize: NSSize {
        layoutSubtreeIfNeeded()
        return NSSize(width: Self.size.width, height: min(760, max(240, ceil(stack.fittingSize.height) + 34)))
    }

    func show(_ view: ApplyToAllView) {
        shown = view
        boxes = [:]
        for old in boxesStack.arrangedSubviews {
            boxesStack.removeArrangedSubview(old)
            old.removeFromSuperview()
        }
        for row in view.rows {
            let box = NSButton(checkboxWithTitle: Text.applyToAllRow(row.label, row.value), target: self, action: #selector(boxChanged(_:)))
            box.state = row.checked ? .on : .off
            boxes[row.id] = box
            boxesStack.addArrangedSubview(box)
        }
        allButton.state = .on
        selectionButton.state = .off
        selectionButton.title = Text.applyToAllScopeSelection(view.selection.count)
        boxChanged(nil)
    }

    /// The options that are ticked, in the order of the rows.
    var tickedOptions: [String] { (shown?.rows ?? []).map(\.id).filter { boxes[$0]?.state == .on } }

    @objc func boxChanged(_ sender: Any?) { okButton.isEnabled = !tickedOptions.isEmpty }

    @objc func scopeChanged(_ sender: NSButton) {
        allButton.state = sender === allButton ? .on : .off
        selectionButton.state = sender === selectionButton ? .on : .off
    }

    @objc func okPressed(_ sender: Any?) { onDone?(tickedOptions, selectionButton.state == .on ? shown?.selection : nil) }
    @objc func cancelPressed(_ sender: Any?) { onCancel?() }
}

/// «Поделиться пресетом»: the JSON of every current value, «Копировать» (Base64, as Wallpaper
/// Engine), «Вставить», «ОК» (a changed text is applied as a preset) and «Отмена».
@MainActor
final class SharePresetPanel: BackgroundView, NSTextViewDelegate {
    static let size = NSSize(width: 560, height: 480)

    let textView = NSTextView()
    private let scrollView = ThinScrollView()
    let errorLabel = NSTextField(wrappingLabelWithString: "")
    let noteLabel = NSTextField(wrappingLabelWithString: "")
    let copyButton = NSButton(title: Text.sharePresetCopy, target: nil, action: nil)
    let pasteButton = NSButton(title: Text.sharePresetPaste, target: nil, action: nil)
    let okButton = NSButton(title: Text.buttonOK, target: nil, action: nil)
    let cancelButton = NSButton(title: Text.buttonCancelChanges, target: nil, action: nil)
    private(set) var shown: SharedPresetView?
    /// «Копировать», with the text the field holds.
    var onCopy: ((String) -> Void)?
    /// Reads the clipboard («Вставить»).
    var readClipboard: (() -> String?)?
    /// «ОК» with a text that differs from the one shown: it is applied as a preset.
    var onApply: ((String) -> Void)?
    var onClose: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        let title = NSTextField(labelWithString: Text.sharePresetTitle)
        title.font = NSFont.systemFont(ofSize: 14, weight: .bold)
        textView.isRichText = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        textView.autoresizingMask = [.width]
        textView.delegate = self
        scrollView.documentView = textView
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .bezelBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.heightAnchor.constraint(equalToConstant: 280).isActive = true
        for label in [errorLabel, noteLabel] {
            label.font = NSFont.systemFont(ofSize: 11)
            label.preferredMaxLayoutWidth = Self.size.width - 48
            label.isSelectable = true
        }
        errorLabel.textColor = .systemRed
        noteLabel.textColor = .secondaryLabelColor
        for (button, action) in [(copyButton, #selector(copyPressed(_:))), (pasteButton, #selector(pastePressed(_:))),
                                 (okButton, #selector(okPressed(_:))), (cancelButton, #selector(cancelPressed(_:)))] {
            button.target = self
            button.action = action
        }
        okButton.keyEquivalent = "\r"
        cancelButton.keyEquivalent = "\u{1b}"
        let base64 = NSTextField(labelWithString: Text.sharePresetBase64)
        base64.textColor = .secondaryLabelColor
        let spacer = NSView()
        spacer.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        let buttons = NSStackView(views: [base64, copyButton, pasteButton, spacer, okButton, cancelButton])
        buttons.orientation = .horizontal
        buttons.spacing = 8
        let stack = NSStackView(views: [title, scrollView, errorLabel, noteLabel, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 9
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        for view in [scrollView, buttons] as [NSView] { view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 18),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -24),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -16),
            widthAnchor.constraint(equalToConstant: Self.size.width),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { return nil }

    func show(_ view: SharedPresetView) {
        shown = view
        textView.string = view.json
        noteLabel.stringValue = view.notWritten.isEmpty ? "" : Text.sharePresetNotWritten(view.notWritten)
        noteLabel.isHidden = view.notWritten.isEmpty
        validate()
    }

    /// The text is checked while it is typed: «ОК» only for a text that can be read (JSON, or
    /// Base64 of it).
    func validate() {
        let text = textView.string
        var problem: String?
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            problem = Text.sharedPresetEmpty
        } else if case .failure(let failure) = LibraryService.readPreset(text, declared: nil) {
            problem = Text.sharedPresetNotRead(Text.failure(failure))
        }
        errorLabel.stringValue = problem ?? ""
        errorLabel.isHidden = problem == nil
        okButton.isEnabled = problem == nil
    }

    func textDidChange(_ notification: Notification) { validate() }

    /// «Вставить»: the field is emptied and takes what the clipboard holds.
    func paste(_ text: String) {
        textView.string = text
        validate()
    }

    @objc func copyPressed(_ sender: Any?) { onCopy?(textView.string) }

    @objc func pastePressed(_ sender: Any?) {
        guard let text = readClipboard?() else { return }
        paste(text)
    }

    @objc func okPressed(_ sender: Any?) {
        let text = textView.string
        if text != shown?.json { onApply?(text) }
        onClose?()
    }

    @objc func cancelPressed(_ sender: Any?) { onClose?() }
}

/// A sheet that shows one of the panels above.
@MainActor
final class PanelSheetController<Panel: NSView>: NSObject {
    let window: NSWindow
    let panel: Panel
    var isOpen = false

    init(panel: Panel, size: NSSize, title: String) {
        self.panel = panel
        window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: true)
        super.init()
        window.title = title
        window.isReleasedWhenClosed = false
        window.contentView = panel
    }
}

/// The overlay «Мониторы»: it lies over the tabs of the main window. A click beside the panel
/// closes it, as a click on the background does in Wallpaper Engine.
@MainActor
final class MonitorsOverlayView: NSView {
    var onBackgroundClick: (() -> Void)?

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.35).setFill()
        bounds.fill()
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if !subviews.contains(where: { $0.frame.contains(point) }) { onBackgroundClick?() }
    }
}

/// What «Безопасный запуск» was answered with.
struct SafeStartAnswer: Equatable {
    var restore: Bool
    var protect: Bool
}
