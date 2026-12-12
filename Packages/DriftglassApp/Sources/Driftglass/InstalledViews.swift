import AppKit
import DriftglassCore
import LibraryKit

// Increment 11, round 2: what the tab «Установлено» gained. The filter column in Wallpaper
// Engine's order (built again only when its boxes change, never for a change of values), the
// pager under the grid, and the menu «Вид ▸» with the tile sizes and the page sizes.

extension NSColor {
    /// The green of Wallpaper Engine's trophy («Рекомендованные»), on tiles and in the details.
    static let weApproved = NSColor(srgbRed: 0.33, green: 0.74, blue: 0.36, alpha: 1)
    /// The violet of Wallpaper Engine's favourite heart (1.1.1 touch-up: not red).
    static let weFavourite = NSColor(srgbRed: 0.72, green: 0.38, blue: 0.95, alpha: 1)
}

/// What the pills of the details leave out (1.1.1 touch-up): the kinds, Wallpaper / Preset and the
/// marks have places of their own; the resolutions stand in the line of the kind.
enum DetailsTags {
    static let notPills = Set((InstalledFilter.Group.typetags.names + InstalledFilter.Group.categorytags.names + InstalledFilter.utilityNames)
        .map { $0.lowercased() })
    static let resolutions = Set(InstalledFilter.Group.resolutiontags.names.map { $0.lowercased() })
}

/// The header of a group that folds (1.1.1 touch-up): Wallpaper Engine's triangle and the words;
/// open «▾», closed «▸». The window's symbols leave it alone (it has its own).
@MainActor
final class DisclosureButton: NSButton {
    private(set) var label = ""
    private(set) var isOpen = false

    func render(_ label: String, open: Bool, font: NSFont = NSFont.systemFont(ofSize: 12, weight: .bold)) {
        self.label = label
        isOpen = open
        isBordered = false
        bezelStyle = .inline
        alignment = .left
        let configuration = NSImage.SymbolConfiguration(pointSize: 8, weight: .regular)
        image = NSImage(systemSymbolName: open ? "arrowtriangle.down.fill" : "arrowtriangle.right.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(configuration)
        imagePosition = .imageLeading
        imageHugsTitle = true
        attributedTitle = NSAttributedString(string: " " + label, attributes: [.font: font, .foregroundColor: NSColor.labelColor])
        toolTip = open ? Text.filterSectionOpenTip : Text.filterSectionClosedTip
        setAccessibilityLabel(label)
    }
}

/// The filter column of «Установлено».
@MainActor
final class InstalledFilterColumn: NSView {
    static let width: CGFloat = 214

    private let scrollView = ThinScrollView()
    private let document = FlippedView()
    private let stack = NSStackView()
    /// 1.1.0: a side panel; the winter skin gives its top edge a snow cap.
    var capped: Bool {
        get { scrollView.capped }
        set { scrollView.capped = newValue }
    }
    let resetButton = NSButton(title: Text.filterResetButton, target: nil, action: nil)
    private(set) var boxes: [String: NSButton] = [:]
    private var allNoneTags: [Int: (group: String, tags: [String])] = [:]
    private var signature: [String] = ["?"]
    var onAction: ((AppModel.Action) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .bezelBorder
        scrollView.drawsBackground = true
        scrollView.backgroundColor = .textBackgroundColor
        document.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = document
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 3
        stack.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(stack)
        addSubview(scrollView)
        resetButton.controlSize = .small
        resetButton.bezelStyle = .rounded
        resetButton.target = self
        resetButton.action = #selector(resetPressed(_:))
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: Self.width),
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            document.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
            document.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            document.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor),
            stack.topAnchor.constraint(equalTo: document.topAnchor, constant: 8),
            stack.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 10),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: document.trailingAnchor, constant: -8),
            stack.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -10),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { return nil }

    /// The headings of the groups, in the order they stand (for the self-test).
    private(set) var headings: [String] = []

    func box(group: String, tag: String) -> NSButton? { boxes["\(group)|\(tag)"] }

    /// 1.1.1 touch-up: whether a group is open, and the call when its arrow is clicked (the window
    /// asks the model and remembers it).
    var isSectionOpen: (String) -> Bool = { AppModel.filterSectionsOpenByDefault.contains($0) }
    var onSectionToggle: ((String, Bool) -> Void)?
    /// The arrow of each group and what it folds.
    private(set) var sectionButtons: [String: DisclosureButton] = [:]
    private var sectionBodies: [String: NSStackView] = [:]
    /// The text of each box without its icon (for the self-test).
    private(set) var boxTitles: [String: String] = [:]
    /// 1.1.1 touch-up: the marks of «Показать только», left of their boxes (the owner's word).
    private(set) var boxIcons: [String: NSImageView] = [:]

    func boxTitle(group: String, tag: String) -> String? { boxTitles["\(group)|\(tag)"] }

    /// A box of «Показать только» with Wallpaper Engine's mark in front of its words.
    static func iconTitle(_ text: String, symbol: String?, colour: NSColor) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        if let symbol {
            let configuration = NSImage.SymbolConfiguration(pointSize: 10, weight: .semibold).applying(NSImage.SymbolConfiguration(paletteColors: [colour]))
            if let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(configuration) {
                let attachment = NSTextAttachment()
                attachment.image = image
                attachment.bounds = NSRect(x: 0, y: -1.5, width: image.size.width, height: image.size.height)
                result.append(NSAttributedString(attachment: attachment))
                result.append(NSAttributedString(string: " ", attributes: [.font: font]))
            }
        }
        result.append(NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.labelColor]))
        return result
    }

    /// The marks of «Показать только», as Wallpaper Engine has them.
    static func showOnlyMark(_ tag: String) -> (symbol: String, colour: NSColor)? {
        switch tag {
        case "Approved": return ("trophy.fill", .weApproved)
        case InstalledFilterPanel.favouritesTag: return ("heart.fill", .weFavourite)
        case "Audio responsive": return ("waveform", .systemTeal)
        case "Customizable": return ("slider.horizontal.3", .secondaryLabelColor)
        default: return nil
        }
    }

    func update(_ panel: InstalledFilterPanel) {
        let wanted = panel.sections.flatMap { [$0.group, $0.subtitle ?? ""] + $0.boxes.map(\.tag) }
        if wanted != signature {
            signature = wanted
            boxes = [:]
            boxTitles = [:]
            boxIcons = [:]
            allNoneTags = [:]
            headings = []
            sectionButtons = [:]
            sectionBodies = [:]
            for view in stack.arrangedSubviews {
                stack.removeArrangedSubview(view)
                view.removeFromSuperview()
            }
            stack.addArrangedSubview(resetButton)
            stack.setCustomSpacing(10, after: resetButton)
            // «Показать только:» is a block of its own, always open, its boxes with their marks;
            // a line; then the groups, each folded under its arrow (1.1.1 touch-up, the Windows look).
            var lastTitle = ""
            var body: NSStackView?
            for (index, section) in panel.sections.enumerated() {
                let showOnly = section.group == InstalledFilterPanel.showOnlyGroup
                if section.title != lastTitle {
                    lastTitle = section.title
                    headings.append(section.title)
                    if showOnly {
                        let heading = NSTextField(labelWithString: section.title + ":")
                        heading.font = NSFont.systemFont(ofSize: 12, weight: .bold)
                        stack.addArrangedSubview(heading)
                        body = stack
                    } else {
                        if body === stack {
                            let line = NSBox()
                            line.boxType = .separator
                            stack.setCustomSpacing(8, after: stack.arrangedSubviews.last ?? resetButton)
                            stack.addArrangedSubview(line)
                            line.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
                            stack.setCustomSpacing(6, after: line)
                        }
                        let open = isSectionOpen(section.group)
                        let arrow = DisclosureButton(title: "", target: self, action: #selector(sectionPressed(_:)))
                        arrow.identifier = NSUserInterfaceItemIdentifier(section.group)
                        sectionButtons[section.group] = arrow
                        stack.addArrangedSubview(arrow)
                        let folded = NSStackView()
                        folded.orientation = .vertical
                        folded.alignment = .leading
                        folded.spacing = 3
                        folded.edgeInsets = NSEdgeInsets(top: 0, left: 12, bottom: 2, right: 0)
                        folded.isHidden = !open
                        sectionBodies[section.group] = folded
                        stack.addArrangedSubview(folded)
                        body = folded
                        renderArrow(section.group, title: section.title)
                    }
                }
                guard let target = body else { continue }
                if let subtitle = section.subtitle {
                    let label = NSTextField(labelWithString: subtitle)
                    label.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
                    label.textColor = .secondaryLabelColor
                    target.addArrangedSubview(label)
                }
                if section.hasAllNone {
                    let all = NSButton(title: Text.workshopFilterAll, target: self, action: #selector(allPressed(_:)))
                    let none = NSButton(title: Text.workshopFilterNone, target: self, action: #selector(nonePressed(_:)))
                    for button in [all, none] {
                        // Links, as in Wallpaper Engine: «Все  Ничего».
                        button.isBordered = false
                        button.bezelStyle = .inline
                        button.attributedTitle = NSAttributedString(string: button.title, attributes: [
                            .font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.linkColor,
                        ])
                        button.tag = index
                    }
                    let row = NSStackView(views: [all, none])
                    row.spacing = 8
                    target.addArrangedSubview(row)
                    allNoneTags[index] = (section.group, section.boxes.map(\.tag))
                }
                for box in section.boxes {
                    let key = "\(section.group)|\(box.tag)"
                    let button = NSButton(checkboxWithTitle: box.title, target: self, action: #selector(boxChanged(_:)))
                    button.controlSize = .small
                    button.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
                    button.identifier = NSUserInterfaceItemIdentifier(key)
                    button.lineBreakMode = .byTruncatingTail
                    boxes[key] = button
                    boxTitles[key] = box.title
                    if showOnly, let mark = Self.showOnlyMark(box.tag) {
                        // The mark stands left of its box, as the owner asked.
                        let configuration = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
                            .applying(NSImage.SymbolConfiguration(paletteColors: [mark.colour]))
                        let icon = NSImageView(image: NSImage(systemSymbolName: mark.symbol, accessibilityDescription: box.title)?
                            .withSymbolConfiguration(configuration) ?? NSImage())
                        icon.translatesAutoresizingMaskIntoConstraints = false
                        icon.widthAnchor.constraint(equalToConstant: 16).isActive = true
                        boxIcons[key] = icon
                        let line = NSStackView(views: [icon, button])
                        line.orientation = .horizontal
                        line.alignment = .centerY
                        line.spacing = 4
                        target.addArrangedSubview(line)
                    } else {
                        target.addArrangedSubview(button)
                    }
                }
            }
        }
        for section in panel.sections {
            for box in section.boxes { boxes["\(section.group)|\(box.tag)"]?.state = box.on ? .on : .off }
        }
    }

    /// The arrow and the words of a group: «⌄ Тип» open, «› Тип» closed.
    private func renderArrow(_ group: String, title: String) {
        sectionButtons[group]?.render(title, open: !(sectionBodies[group]?.isHidden ?? true))
    }

    /// Whether a group is open now (for the self-test).
    func isOpen(_ group: String) -> Bool { !(sectionBodies[group]?.isHidden ?? true) }

    @objc func sectionPressed(_ sender: NSButton) {
        guard let group = sender.identifier?.rawValue, let body = sectionBodies[group] else { return }
        body.isHidden.toggle()
        renderArrow(group, title: sectionButtons[group]?.label ?? group)
        onSectionToggle?(group, !body.isHidden)
    }

    @objc func resetPressed(_ sender: Any?) { onAction?(.installedResetFilters) }

    @objc func boxChanged(_ sender: NSButton) {
        guard let key = sender.identifier?.rawValue, let split = key.firstIndex(of: "|") else { return }
        let group = String(key[..<split]), tag = String(key[key.index(after: split)...])
        if group == InstalledFilterPanel.showOnlyGroup {
            onAction?(.installedShowOnly(tag: tag, on: sender.state == .on))
        } else {
            onAction?(.installedFilterBox(group: group, tag: tag, on: sender.state == .on))
        }
    }

    @objc func allPressed(_ sender: NSButton) {
        guard let entry = allNoneTags[sender.tag] else { return }
        onAction?(.installedFilterAll(group: entry.group, tags: entry.tags, on: true))
    }

    @objc func nonePressed(_ sender: NSButton) {
        guard let entry = allNoneTags[sender.tag] else { return }
        onAction?(.installedFilterAll(group: entry.group, tags: entry.tags, on: false))
    }
}

/// One button of the pager: a page number, the «…» gap, or an arrow. Drawn by itself, as the
/// pager of Wallpaper Engine (1.1.1 touch-up): square buttons with barely rounded corners, the
/// arrows on a filled square, the current page on a lighter one, the other numbers plain and lit
/// under the pointer; the arrows go grey at either end.
@MainActor
final class PageButton: NSButton {
    enum Kind { case page, current, gap, previous, next }
    let kind: Kind
    private var hovering = false { didSet { if hovering != oldValue { needsDisplay = true } } }
    private var tracking: NSTrackingArea?

    init(kind: Kind, title: String, target: AnyObject?, action: Selector?) {
        self.kind = kind
        super.init(frame: .zero)
        self.title = title
        self.target = target
        self.action = action
        isBordered = false
        setButtonType(.momentaryChange)
        translatesAutoresizingMaskIntoConstraints = false
        let width: CGFloat = kind == .previous || kind == .next ? 26 : max(24, CGFloat(title.count) * 8 + 10)
        NSLayoutConstraint.activate([widthAnchor.constraint(equalToConstant: width), heightAnchor.constraint(equalToConstant: 24)])
        if kind == .previous || kind == .next {
            setAccessibilityLabel(kind == .previous ? Text.pagerPrevious : Text.pagerNext)
            toolTip = kind == .previous ? Text.pagerPrevious : Text.pagerNext
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { return nil }

    var isArrow: Bool { kind == .previous || kind == .next }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func resetCursorRects() { if isEnabled { addCursorRect(bounds, cursor: .pointingHand) } }

    override var isEnabled: Bool { didSet { needsDisplay = true; window?.invalidateCursorRects(for: self) } }

    override func draw(_ dirtyRect: NSRect) {
        let box = bounds.insetBy(dx: 1, dy: 1)
        let square = NSBezierPath(roundedRect: box, xRadius: 3, yRadius: 3)
        let pressed = isHighlighted && isEnabled
        switch kind {
        case .current:
            NSColor.controlAccentColor.withAlphaComponent(0.85).setFill()
            square.fill()
        case .previous, .next:
            NSColor.labelColor.withAlphaComponent(!isEnabled ? 0.05 : (pressed ? 0.24 : (hovering ? 0.18 : 0.11))).setFill()
            square.fill()
        default:
            if isEnabled && (hovering || pressed) {
                NSColor.labelColor.withAlphaComponent(pressed ? 0.18 : 0.10).setFill()
                square.fill()
            }
        }
        if isArrow {
            let name = kind == .previous ? "chevron.left" : "chevron.right"
            let configuration = NSImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
            let tint: NSColor = isEnabled ? .labelColor : .tertiaryLabelColor
            if let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(configuration),
               let tinted = symbol.tinted(tint) {
                let size = tinted.size
                tinted.draw(in: NSRect(x: box.midX - size.width / 2, y: box.midY - size.height / 2, width: size.width, height: size.height))
            }
            return
        }
        let color: NSColor
        switch kind {
        case .current: color = .white
        default: color = hovering ? .labelColor : .secondaryLabelColor
        }
        let font = kind == .current ? NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .bold)
                                    : NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        let text = NSAttributedString(string: title, attributes: [.font: font, .foregroundColor: color])
        let size = text.size()
        text.draw(at: NSPoint(x: box.midX - size.width / 2, y: box.midY - size.height / 2 - 0.5))
    }
}

private extension NSImage {
    /// The symbol in one colour.
    func tinted(_ color: NSColor) -> NSImage? {
        let image = NSImage(size: size, flipped: false) { rect in
            self.draw(in: rect)
            color.set()
            rect.fill(using: .sourceAtop)
            return true
        }
        image.isTemplate = false
        return image
    }
}

/// The row of page buttons under a grid: ‹ 1 2 … N ›, the current page ±4, the first and the
/// last; the arrows step one page and go grey at either end.
@MainActor
final class PagerRow: NSView {
    private let stack = NSStackView()
    private var signature: [Int] = []
    private(set) var current = 1
    private(set) var total = 0
    var onPage: ((Int) -> Void)?
    /// «…»: asks for a number.
    var onGap: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        stack.orientation = .horizontal
        stack.spacing = 2
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { return nil }

    private var buttons: [PageButton] { stack.arrangedSubviews.compactMap { $0 as? PageButton } }

    /// The numbers and the gap, as they show (the arrows are not in it).
    var titles: [String] { buttons.filter { !$0.isArrow }.map(\.title) }

    func button(page: Int) -> NSButton? { buttons.first { !$0.isArrow && $0.tag == page && $0.title == "\(page)" } }

    var previousButton: NSButton? { buttons.first { $0.kind == .previous } }
    var nextButton: NSButton? { buttons.first { $0.kind == .next } }

    func update(current: Int, total: Int) {
        guard [current, total] != signature else { return }
        signature = [current, total]
        self.current = current
        self.total = total
        for view in stack.arrangedSubviews {
            stack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        // One page needs no pager.
        guard total > 1 else { return }
        let previous = PageButton(kind: .previous, title: "", target: self, action: #selector(stepPressed(_:)))
        previous.isEnabled = current > 1
        stack.addArrangedSubview(previous)
        stack.setCustomSpacing(4, after: previous)
        for entry in WorkshopPager.entries(current: current, total: total) {
            let button: PageButton
            switch entry {
            case .page(let page):
                button = PageButton(kind: page == current ? .current : .page, title: "\(page)", target: self, action: #selector(pagePressed(_:)))
                button.tag = page
                // The page on screen is no button to press; it is drawn as the selected pill.
                if page == current { button.isEnabled = false }
            case .gap:
                button = PageButton(kind: .gap, title: Text.pagerGap, target: self, action: #selector(gapPressed(_:)))
                button.toolTip = Text.pagerPrompt
            }
            stack.addArrangedSubview(button)
        }
        if let last = stack.arrangedSubviews.last { stack.setCustomSpacing(4, after: last) }
        let next = PageButton(kind: .next, title: "", target: self, action: #selector(stepPressed(_:)))
        next.isEnabled = current < total
        stack.addArrangedSubview(next)
    }

    @objc func pagePressed(_ sender: NSButton) { onPage?(sender.tag) }
    @objc func gapPressed(_ sender: Any?) { onGap?() }
    @objc func stepPressed(_ sender: PageButton) {
        let target = sender.kind == .previous ? current - 1 : current + 1
        guard target >= 1, target <= total else { return }
        onPage?(target)
    }
}

extension WallpaperCell {
    /// The size of a tile for each of Wallpaper Engine's three views.
    /// 1.1.1 touch-up: square, as Wallpaper Engine's tiles (about seven in a row of the window
    /// at its size); `FillingGrid` stretches them to fill the row.
    static func size(_ tile: TileSize) -> NSSize {
        switch tile {
        case .small: return NSSize(width: 110, height: 110)
        case .medium: return cellSize
        case .large: return NSSize(width: 190, height: 190)
        }
    }
}
