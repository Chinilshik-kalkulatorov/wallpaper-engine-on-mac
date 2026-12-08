import AppKit
import DriftglassCore

/// The arrangement of the displays drawn to scale from the frames the agent reports: one
/// rectangle per display with its number, name and resolution, the main one marked. A click on a
/// rectangle chooses that display.
@MainActor
final class ArrangementView: NSView {
    private(set) var displays: [DisplayInfo] = []
    private(set) var placed: [DisplayArrangement.Placed] = []
    private(set) var positionsKnown = false
    var chosen: UInt32? { didSet { if chosen != oldValue { needsDisplay = true } } }
    var onChoose: ((UInt32) -> Void)?

    static let margin: CGFloat = 18

    override var isFlipped: Bool { false }
    override var isOpaque: Bool { true }

    func show(_ displays: [DisplayInfo]) {
        guard displays != self.displays else { return }
        self.displays = displays
        relayout()
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        relayout()
    }

    private func relayout() {
        let result = DisplayArrangement.place(displays, in: bounds.size, margin: Self.margin)
        placed = result.placed
        positionsKnown = result.positionsKnown
    }

    /// Where a display is drawn (for the self-test, which clicks its middle).
    func rect(of id: UInt32) -> CGRect? {
        relayout()
        return placed.first { $0.id == id }?.rect
    }

    /// What a click at this point of the view does: the display under it is chosen.
    func click(at point: CGPoint) {
        relayout()
        guard let id = DisplayArrangement.display(at: point, in: placed) else { return }
        chosen = id
        onChoose?(id)
    }

    override func mouseDown(with event: NSEvent) {
        click(at: convert(event.locationInWindow, from: nil))
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        dirtyRect.intersection(bounds).fill()
        let well = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 8, yRadius: 8)
        NSColor.controlBackgroundColor.setFill()
        well.fill()
        NSColor.separatorColor.setStroke()
        well.lineWidth = 1
        well.stroke()
        for (index, entry) in placed.enumerated() {
            guard let display = displays.first(where: { $0.id == entry.id }) else { continue }
            drawDisplay(display, number: index + 1, in: entry.rect.insetBy(dx: 1.5, dy: 1.5), chosen: entry.id == chosen)
        }
    }

    private func drawDisplay(_ display: DisplayInfo, number: Int, in rect: CGRect, chosen: Bool) {
        let shape = NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4)
        (chosen ? NSColor.controlAccentColor.withAlphaComponent(0.28) : NSColor.secondaryLabelColor.withAlphaComponent(0.14)).setFill()
        shape.fill()
        (chosen ? NSColor.controlAccentColor : NSColor.secondaryLabelColor.withAlphaComponent(0.6)).setStroke()
        shape.lineWidth = chosen ? 2.5 : 1
        shape.stroke()
        // A bar along the top edge marks the main display, as the arrangement of macOS does.
        if display.isMain == true, rect.height > 24 {
            let bar = NSBezierPath(rect: CGRect(x: rect.minX + 3, y: rect.maxY - 7, width: rect.width - 6, height: 4))
            NSColor.labelColor.withAlphaComponent(0.55).setFill()
            bar.fill()
        }
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byTruncatingTail
        let numberSize = min(34, max(11, rect.height * 0.3))
        var lines: [(String, NSFont, NSColor)] = [("\(number)", NSFont.systemFont(ofSize: numberSize, weight: .bold), .labelColor)]
        // The name shows in a rectangle that is narrow but tall too (an upright display); the
        // legend under the drawing names every number.
        if rect.height > 52, rect.width > 54 {
            lines.append((MonitorsPanel.shortName(display), NSFont.systemFont(ofSize: 11, weight: .semibold), .labelColor))
            if let size = MonitorsPanel.resolution(display) { lines.append((size, NSFont.systemFont(ofSize: 10), .secondaryLabelColor)) }
            if display.isMain == true, rect.height > 90 { lines.append((Text.monitorMain, NSFont.systemFont(ofSize: 10), .secondaryLabelColor)) }
        }
        let texts = lines.map { NSAttributedString(string: $0.0, attributes: [.font: $0.1, .foregroundColor: $0.2, .paragraphStyle: paragraph]) }
        let heights = texts.map { ceil($0.size().height) }
        var y = rect.midY + heights.reduce(0, +) / 2
        for (text, height) in zip(texts, heights) {
            y -= height
            text.draw(with: CGRect(x: rect.minX + 4, y: y, width: max(1, rect.width - 8), height: height), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        }
    }
}

/// The sheet «Мониторы» (increment 7, as the button of the Windows version): the arrangement, a
/// display chosen by a click, its wallpaper or playlist and «Применить», and the layout as three
/// choices (capability `layout`; absent, with the reason written in their place, for an agent
/// that lacks it).
@MainActor
final class MonitorsPanel: BackgroundView {
    private let titleLabel = NSTextField(labelWithString: Text.monitorsTitle)
    private let introLabel = NSTextField(wrappingLabelWithString: Text.monitorsIntro)
    let reasonLabel = NSTextField(wrappingLabelWithString: "")
    let arrangement = ArrangementView(frame: NSRect(x: 0, y: 0, width: 572, height: 230))
    let arrangementNoteLabel = NSTextField(wrappingLabelWithString: "")
    /// «1 — …, 2 — …» under a drawing of two or more displays.
    let legendLabel = NSTextField(wrappingLabelWithString: "")
    private let stack = NSStackView()
    private var arrangementHeight: NSLayoutConstraint?
    let chosenLabel = NSTextField(labelWithString: "")
    let chosenDetailLabel = NSTextField(labelWithString: "")
    let chosenShowsLabel = NSTextField(labelWithString: "")
    let choicePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    let applyButton = NSButton(title: Text.buttonApply, target: nil, action: nil)
    let applyNoteLabel = NSTextField(wrappingLabelWithString: "")
    private let layoutHeading = NSTextField(labelWithString: Text.layoutHeading)
    private(set) var layoutButtons: [DisplayLayout: NSButton] = [:]
    private(set) var layoutNotes: [DisplayLayout: NSTextField] = [:]
    let singleDisplayLabel = NSTextField(wrappingLabelWithString: "")
    let layoutReasonLabel = NSTextField(wrappingLabelWithString: "")
    let doneButton = NSButton(title: Text.buttonDone, target: nil, action: nil)
    var onAction: ((AppModel.Action) -> Void)?
    var onDone: (() -> Void)?
    /// «Удалить обои» for the chosen display.
    var onRemove: ((UInt32?) -> Void)?
    let changeButton = NSButton(title: Text.monitorsChangeWallpaper, target: nil, action: nil)
    let removeButton = NSButton(title: Text.monitorsRemoveWallpaper, target: nil, action: nil)
    /// Increment 11: a display was chosen by a click on its rectangle; the window makes it the
    /// display the grid acts on.
    var onChoose: ((UInt32) -> Void)?
    /// The rows of the displays (what each shows, pause, sound, the playlist steps), which lived
    /// at the top of the main window until increment 11.
    private let displaysHeading = NSTextField(labelWithString: Text.sectionDisplays)
    /// Asked for what a display shows now, as a choice of the pop-up.
    var currentChoice: ((UInt32) -> MonitorChoice?)?

    /// The display the owner chose by a click; the main one (else the first) until then.
    private(set) var chosenDisplay: UInt32?
    private var view = MonitorsView()
    private var popupSignature: [MonitorChoiceItem] = []
    /// The display the pop-up was last set for: a redraw does not take back what the owner picked.
    private var popupDisplay: UInt32?
    private var busy = false

    static let size = NSSize(width: 620, height: 720)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        build()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { return nil }

    static func shortName(_ display: DisplayInfo) -> String { Text.monitorShortName(display) }

    /// `2560×1664 пикс.`, or the points of an agent that does not report pixels.
    static func resolution(_ display: DisplayInfo) -> String? {
        if let pixels = display.pixels { return Text.monitorPixels(pixels.width, pixels.height) }
        if let width = display.pointWidth, let height = display.pointHeight { return Text.monitorPoints(width, height) }
        return nil
    }

    private func note(_ text: String = "") -> NSTextField {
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
        for label in [reasonLabel, layoutReasonLabel] {
            label.font = NSFont.systemFont(ofSize: 12)
            label.textColor = .systemOrange
            label.preferredMaxLayoutWidth = Self.size.width - 48
            label.isHidden = true
        }
        for label in [arrangementNoteLabel, legendLabel, applyNoteLabel, singleDisplayLabel] {
            label.font = NSFont.systemFont(ofSize: 11)
            label.textColor = .secondaryLabelColor
            label.preferredMaxLayoutWidth = Self.size.width - 48
            label.isHidden = true
        }
        arrangement.translatesAutoresizingMaskIntoConstraints = false
        let height = arrangement.heightAnchor.constraint(equalToConstant: 230)
        height.isActive = true
        arrangementHeight = height
        arrangement.onChoose = { [weak self] id in
            self?.choose(id)
            self?.onChoose?(id)
        }
        chosenLabel.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        for label in [chosenLabel, chosenDetailLabel, chosenShowsLabel] {
            label.lineBreakMode = .byTruncatingTail
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        chosenDetailLabel.font = NSFont.systemFont(ofSize: 11)
        chosenDetailLabel.textColor = .secondaryLabelColor
        chosenShowsLabel.font = NSFont.systemFont(ofSize: 11)
        chosenShowsLabel.textColor = .secondaryLabelColor
        choicePopup.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        choicePopup.target = self
        choicePopup.action = #selector(choicePicked(_:))
        applyButton.target = self
        applyButton.action = #selector(applyPressed(_:))
        applyButton.setContentHuggingPriority(.required, for: .horizontal)
        let choiceLabel = NSTextField(labelWithString: Text.monitorChoiceLabel)
        choiceLabel.setContentHuggingPriority(.required, for: .horizontal)
        let choiceRow = NSStackView(views: [choiceLabel, choicePopup, applyButton])
        choiceRow.orientation = .horizontal
        choiceRow.spacing = 8
        // Round 2: Wallpaper Engine's two buttons of the overlay. «Сменить обои» closes it (the
        // chosen display stays the target); «Удалить обои» takes the wallpaper and the playlist
        // off the chosen display at once.
        for (button, action) in [(changeButton, #selector(donePressed(_:))), (removeButton, #selector(removePressed(_:)))] {
            button.target = self
            button.action = action
        }
        removeButton.toolTip = Text.monitorsRemoveTip
        let targetRow = NSStackView(views: [changeButton, removeButton])
        targetRow.orientation = .horizontal
        targetRow.spacing = 8

        let separator = NSBox()
        separator.boxType = .separator
        layoutHeading.font = NSFont.systemFont(ofSize: 13, weight: .bold)
        var views: [NSView] = [titleLabel, introLabel, reasonLabel, arrangement, legendLabel, arrangementNoteLabel, chosenLabel, chosenDetailLabel, chosenShowsLabel,
                               targetRow, choiceRow, applyNoteLabel, separator, layoutHeading]
        for layout in DisplayLayout.allCases {
            let button = NSButton(radioButtonWithTitle: Text.layoutTitle(layout), target: self, action: #selector(layoutPicked(_:)))
            button.tag = DisplayLayout.allCases.firstIndex(of: layout) ?? 0
            layoutButtons[layout] = button
            let text = note(Text.layoutNote(layout))
            layoutNotes[layout] = text
            views += [button, text]
        }
        views += [singleDisplayLabel, layoutReasonLabel]

        doneButton.keyEquivalent = "\r"
        doneButton.target = self
        doneButton.action = #selector(donePressed(_:))
        let spacer = NSView()
        spacer.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        let buttons = NSStackView(views: [spacer, doneButton])
        buttons.orientation = .horizontal
        let gap = NSView()
        gap.heightAnchor.constraint(equalToConstant: 0).isActive = true
        views += [gap, buttons]

        views.forEach(stack.addArrangedSubview)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        for view in views { view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        stack.setCustomSpacing(12, after: arrangementNoteLabel)
        stack.setCustomSpacing(6, after: legendLabel)
        stack.setCustomSpacing(2, after: chosenLabel)
        stack.setCustomSpacing(2, after: chosenDetailLabel)
        stack.setCustomSpacing(14, after: applyNoteLabel)
        for layout in DisplayLayout.allCases {
            if let button = layoutButtons[layout] { stack.setCustomSpacing(2, after: button) }
        }
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 18),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -24),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -16),
            widthAnchor.constraint(equalToConstant: Self.size.width),
        ])
    }

    /// Puts the display rows of the window under the choice of a wallpaper (once).
    func hostDisplays(_ rows: NSView) {
        guard rows.superview == nil, let index = stack.arrangedSubviews.firstIndex(of: applyNoteLabel) else { return }
        displaysHeading.font = NSFont.systemFont(ofSize: 13, weight: .bold)
        stack.insertArrangedSubview(displaysHeading, at: index + 1)
        stack.insertArrangedSubview(rows, at: index + 2)
        rows.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        stack.setCustomSpacing(14, after: rows)
    }

    /// The layout the radio buttons show (nil when none is on).
    var shownLayout: DisplayLayout? {
        layoutButtons.first { $0.value.state == .on }?.key
    }

    /// The choice the pop-up shows; nil for its prompt.
    var pickedChoice: MonitorChoice? {
        (choicePopup.selectedItem?.representedObject as? MonitorChoiceBox)?.choice
    }

    /// Chooses a display, as a click on its rectangle does.
    func choose(_ id: UInt32) {
        chosenDisplay = id
        arrangement.chosen = id
        popupDisplay = nil
        redraw()
    }

    /// The height the content needs at the sheet's width (the sheet is sized to it).
    var fittedSize: NSSize {
        layoutSubtreeIfNeeded()
        return NSSize(width: Self.size.width, height: min(900, max(300, ceil(stack.fittingSize.height) + 34)))
    }

    /// The width of the drawing (the sheet's less its margins).
    static let arrangementWidth = size.width - 48

    func update(_ view: MonitorsView, busy: Bool) {
        self.view = view
        self.busy = busy
        redraw()
    }

    private func redraw() {
        reasonLabel.stringValue = view.reason ?? ""
        reasonLabel.isHidden = view.reason == nil
        arrangement.show(view.displays)
        // The drawing is as tall as the arrangement needs at its width, within limits.
        let wanted = DisplayArrangement.drawingHeight(view.displays, width: Self.arrangementWidth, margin: ArrangementView.margin)
        if let arrangementHeight, abs(arrangementHeight.constant - wanted) > 0.5 { arrangementHeight.constant = wanted }
        legendLabel.stringValue = view.legend ?? ""
        legendLabel.isHidden = view.legend == nil
        // The chosen display stays chosen while it exists; else the main one, else the first.
        if chosenDisplay.map({ id in !view.displays.contains { $0.id == id } }) ?? true {
            chosenDisplay = (view.displays.first { $0.isMain == true } ?? view.displays.first)?.id
            popupDisplay = nil
        }
        arrangement.chosen = chosenDisplay
        arrangementNoteLabel.stringValue = view.arrangementNote ?? ""
        arrangementNoteLabel.isHidden = view.arrangementNote == nil
        let display = view.displays.first { $0.id == chosenDisplay }
        if let display {
            chosenLabel.stringValue = Text.monitorChosen(Self.shortName(display))
            var details: [String] = []
            if let pixels = display.pixels { details.append(Text.monitorPixels(pixels.width, pixels.height)) }
            if let width = display.pointWidth, let height = display.pointHeight { details.append(Text.monitorPoints(width, height)) }
            if display.isMain == true { details.append(Text.monitorMain) }
            if display.isBuiltin == true { details.append(Text.monitorBuiltin) }
            chosenDetailLabel.stringValue = details.joined(separator: " · ")
            var shows = DisplayPresentation.wallpaperLine(display)
            if let line = DisplayPresentation.playlistLine(display) { shows += " · " + line }
            chosenShowsLabel.stringValue = Text.monitorShows(shows)
        } else {
            chosenLabel.stringValue = view.reason == nil ? Text.monitorNoneChosen : ""
            chosenDetailLabel.stringValue = ""
            chosenShowsLabel.stringValue = ""
        }
        chosenDetailLabel.isHidden = display == nil
        chosenShowsLabel.isHidden = display == nil
        rebuildPopup()
        if let id = chosenDisplay, popupDisplay != id {
            popupDisplay = id
            select(currentChoice?(id))
        }
        choicePopup.isEnabled = view.reason == nil && display != nil && !view.choices.isEmpty
        applyButton.isEnabled = choicePopup.isEnabled && pickedChoice != nil && !busy
        let shared = view.layout.flatMap(Text.monitorApplyAllNote)
        applyNoteLabel.stringValue = shared ?? ""
        applyNoteLabel.isHidden = shared == nil || view.reason != nil

        // The layout: three choices for an agent that lists `layout`, absent otherwise.
        layoutHeading.isHidden = view.reason != nil
        for layout in DisplayLayout.allCases {
            layoutButtons[layout]?.isHidden = !view.layoutOffered
            layoutNotes[layout]?.isHidden = !view.layoutOffered
            layoutButtons[layout]?.state = view.layout == layout ? .on : .off
            layoutButtons[layout]?.isEnabled = !busy
        }
        singleDisplayLabel.stringValue = view.singleDisplayNote ?? ""
        singleDisplayLabel.isHidden = view.singleDisplayNote == nil || !view.layoutOffered
        layoutReasonLabel.stringValue = view.layoutReason ?? ""
        layoutReasonLabel.isHidden = view.layoutReason == nil || view.reason != nil
    }

    /// The pop-up is rebuilt only when what it offers changes, never while it is open for nothing.
    private func rebuildPopup() {
        guard view.choices != popupSignature || choicePopup.numberOfItems == 0 else { return }
        let kept = pickedChoice
        popupSignature = view.choices
        let menu = NSMenu()
        menu.autoenablesItems = false
        let prompt = NSMenuItem(title: view.choices.isEmpty ? Text.monitorChoiceNoLibrary : Text.monitorChoiceNothing, action: nil, keyEquivalent: "")
        menu.addItem(prompt)
        var heading: String?
        for item in view.choices {
            let wanted: String
            if case .playlist = item.choice { wanted = Text.monitorChoicePlaylistsHeading } else { wanted = Text.monitorChoiceWallpapersHeading }
            if wanted != heading {
                heading = wanted
                menu.addItem(.separator())
                let title = NSMenuItem(title: wanted, action: nil, keyEquivalent: "")
                title.isEnabled = false
                menu.addItem(title)
            }
            let entry = NSMenuItem(title: item.title, action: nil, keyEquivalent: "")
            entry.representedObject = MonitorChoiceBox(item.choice)
            entry.indentationLevel = 1
            menu.addItem(entry)
        }
        choicePopup.menu = menu
        // What the owner picked stays; with nothing picked yet (the list arrives after the sheet
        // opened), what the chosen display shows now.
        select(kept ?? chosenDisplay.flatMap { currentChoice?($0) })
    }

    private func select(_ choice: MonitorChoice?) {
        let index = choice.flatMap { wanted in
            choicePopup.itemArray.firstIndex { ($0.representedObject as? MonitorChoiceBox)?.choice == wanted }
        } ?? 0
        choicePopup.selectItem(at: index)
        applyButton.isEnabled = choicePopup.isEnabled && pickedChoice != nil && !busy
    }

    /// Selects a choice in the pop-up as the owner does with the mouse (for the self-test).
    @discardableResult
    func pick(_ choice: MonitorChoice) -> Bool {
        guard let index = choicePopup.itemArray.firstIndex(where: { ($0.representedObject as? MonitorChoiceBox)?.choice == choice }) else { return false }
        choicePopup.selectItem(at: index)
        choicePicked(choicePopup)
        return true
    }

    @objc private func choicePicked(_ sender: Any?) {
        applyButton.isEnabled = choicePopup.isEnabled && pickedChoice != nil && !busy
    }

    @objc func applyPressed(_ sender: Any?) {
        guard let display = chosenDisplay, let choice = pickedChoice else { return }
        onAction?(AppModel.applyAction(choice, display: display))
    }

    @objc private func layoutPicked(_ sender: NSButton) {
        let layout = DisplayLayout.allCases[max(0, min(sender.tag, DisplayLayout.allCases.count - 1))]
        // The buttons show what the agent reports; the next redraw puts back a refused change.
        onAction?(.setLayout(layout))
    }

    @objc private func donePressed(_ sender: Any?) { onDone?() }

    @objc func removePressed(_ sender: Any?) { onRemove?(chosenDisplay) }

    /// Round 2: what depends on the agent's `stop-play` is in the display rows; here only the
    /// two buttons follow what is chosen.
    func updateRoundTwo(offersStopPlay: Bool, busy: Bool) {
        let shows = view.displays.first { $0.id == chosenDisplay }.map { $0.wallpaper != nil || $0.playlist != nil } ?? false
        removeButton.isEnabled = shows && !busy && view.reason == nil
    }
}

/// A choice carried by a menu item.
final class MonitorChoiceBox: NSObject {
    let choice: MonitorChoice
    init(_ choice: MonitorChoice) { self.choice = choice }
}

/// The window «Мониторы» is shown in: a sheet on the main window.
@MainActor
final class MonitorsSheetController: NSObject {
    let window: NSWindow
    let panel = MonitorsPanel(frame: NSRect(origin: .zero, size: MonitorsPanel.size))
    /// True from «show» to «Готово»: only an open sheet is drawn again with every change.
    var isOpen = false

    override init() {
        window = NSWindow(contentRect: NSRect(origin: .zero, size: MonitorsPanel.size), styleMask: [.titled], backing: .buffered, defer: true)
        super.init()
        window.title = Text.monitorsTitle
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
