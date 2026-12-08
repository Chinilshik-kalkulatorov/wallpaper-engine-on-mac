import AppKit
import DriftglassCore
import LibraryKit

// Increment 11, round 2: what the tab «Установлено» gained. The filter column in Wallpaper
// Engine's order (built again only when its boxes change, never for a change of values), the
// pager under the grid, and the menu «Вид ▸» with the tile sizes and the page sizes.

/// The filter column of «Установлено».
@MainActor
final class InstalledFilterColumn: NSView {
    static let width: CGFloat = 214

    private let scrollView = NSScrollView()
    private let document = FlippedView()
    private let stack = NSStackView()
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

    func update(_ panel: InstalledFilterPanel) {
        let wanted = panel.sections.flatMap { [$0.group, $0.subtitle ?? ""] + $0.boxes.map(\.tag) }
        if wanted != signature {
            signature = wanted
            boxes = [:]
            allNoneTags = [:]
            headings = []
            for view in stack.arrangedSubviews {
                stack.removeArrangedSubview(view)
                view.removeFromSuperview()
            }
            stack.addArrangedSubview(resetButton)
            var lastTitle = ""
            for (index, section) in panel.sections.enumerated() {
                if section.title != lastTitle {
                    lastTitle = section.title
                    headings.append(section.title)
                    let heading = NSTextField(labelWithString: section.title)
                    heading.font = NSFont.systemFont(ofSize: 12, weight: .bold)
                    if let last = stack.arrangedSubviews.last { stack.setCustomSpacing(9, after: last) }
                    stack.addArrangedSubview(heading)
                }
                if let subtitle = section.subtitle {
                    let label = NSTextField(labelWithString: subtitle)
                    label.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
                    label.textColor = .secondaryLabelColor
                    stack.addArrangedSubview(label)
                }
                if section.hasAllNone {
                    let all = NSButton(title: Text.workshopFilterAll, target: self, action: #selector(allPressed(_:)))
                    let none = NSButton(title: Text.workshopFilterNone, target: self, action: #selector(nonePressed(_:)))
                    for button in [all, none] {
                        button.controlSize = .mini
                        button.font = NSFont.systemFont(ofSize: NSFont.systemFontSize(for: .mini))
                        button.tag = index
                    }
                    let row = NSStackView(views: [all, none])
                    row.spacing = 4
                    stack.addArrangedSubview(row)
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
                    stack.addArrangedSubview(button)
                }
            }
        }
        for section in panel.sections {
            for box in section.boxes { boxes["\(section.group)|\(box.tag)"]?.state = box.on ? .on : .off }
        }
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

/// The row of page buttons under a grid: « 1 2 … N », the current page ±4, the first and the last.
@MainActor
final class PagerRow: NSView {
    private let stack = NSStackView()
    private var signature: [Int] = []
    var onPage: ((Int) -> Void)?
    /// «…»: asks for a number.
    var onGap: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        stack.orientation = .horizontal
        stack.spacing = 4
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

    var titles: [String] { stack.arrangedSubviews.compactMap { ($0 as? NSButton)?.title } }

    func button(page: Int) -> NSButton? { stack.arrangedSubviews.compactMap { $0 as? NSButton }.first { $0.tag == page && $0.title == "\(page)" } }

    func update(current: Int, total: Int) {
        guard [current, total] != signature else { return }
        signature = [current, total]
        for view in stack.arrangedSubviews {
            stack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        // One page needs no pager.
        guard total > 1 else { return }
        for entry in WorkshopPager.entries(current: current, total: total) {
            let button: NSButton
            switch entry {
            case .page(let page):
                button = NSButton(title: "\(page)", target: self, action: #selector(pagePressed(_:)))
                button.tag = page
                if page == current {
                    button.isEnabled = false
                    button.font = NSFont.boldSystemFont(ofSize: NSFont.smallSystemFontSize)
                }
            case .gap:
                button = NSButton(title: Text.pagerGap, target: self, action: #selector(gapPressed(_:)))
                button.toolTip = Text.pagerPrompt
            }
            button.controlSize = .small
            button.bezelStyle = .inline
            stack.addArrangedSubview(button)
        }
    }

    @objc func pagePressed(_ sender: NSButton) { onPage?(sender.tag) }
    @objc func gapPressed(_ sender: Any?) { onGap?() }
}

extension WallpaperCell {
    /// The size of a tile for each of Wallpaper Engine's three views.
    static func size(_ tile: TileSize) -> NSSize {
        switch tile {
        case .small: return NSSize(width: 148, height: 128)
        case .medium: return cellSize
        case .large: return NSSize(width: 250, height: 200)
        }
    }
}
