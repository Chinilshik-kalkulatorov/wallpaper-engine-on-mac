import AppKit
import DriftglassCore

// 1.1.0: the tab bar as Wallpaper Engine has it: «Установлено ▾», «Рекомендации», «Мастерская».
// The «▾» of «Установлено» is inside its tab (it replaces the separate pull-down of 1.0.0): a
// click on the chevron, a right click or a press held 0.4 s opens the menu «Настроить обои /
// Настроить заставку» under the tab. No menu opens on hover: on the Mac that would take the
// pointer over. The selected tab has the accent's underline; the winter skin puts snow on the
// tabs.

/// One tab: its symbol and title; the first one ends with a chevron that opens its menu.
@MainActor
final class TabButton: NSButton {
    let pane: Int
    let symbolName: String
    let hasMenu: Bool
    var isSelectedTab = false { didSet { needsDisplay = true } }
    /// The symbol shown instead of the own one (the screensaver mode of «Установлено»).
    var shownSymbol: String? { didSet { needsDisplay = true } }
    weak var bar: TabBarView?

    static let menuZone: CGFloat = 20
    static let padding: CGFloat = 14

    init(pane: Int, title: String, symbol: String, hasMenu: Bool) {
        self.pane = pane
        self.symbolName = symbol
        self.hasMenu = hasMenu
        super.init(frame: .zero)
        self.title = title
        isBordered = false
        setButtonType(.momentaryChange)
        focusRingType = .none
        image = Look.symbol(symbol, title)
        imagePosition = .imageLeading
        setAccessibilityRole(.radioButton)
        setAccessibilityLabel(title)
        if hasMenu { toolTip = Text.installedTabMenuTip }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { return nil }

    private var titleFont: NSFont { NSFont.systemFont(ofSize: 13, weight: isSelectedTab ? .semibold : .regular) }

    override var intrinsicContentSize: NSSize {
        let text = (title as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13, weight: .semibold)])
        return NSSize(width: ceil(Self.padding * 2 + 16 + 6 + text.width + (hasMenu ? Self.menuZone : 0)), height: 34)
    }

    override func draw(_ dirtyRect: NSRect) {
        let colour: NSColor = isSelectedTab ? .labelColor : .secondaryLabelColor
        let configuration = NSImage.SymbolConfiguration(pointSize: 13, weight: isSelectedTab ? .semibold : .regular)
            .applying(NSImage.SymbolConfiguration(paletteColors: [colour]))
        var x = Self.padding
        if let symbol = NSImage(systemSymbolName: shownSymbol ?? symbolName, accessibilityDescription: title)?.withSymbolConfiguration(configuration) {
            let size = symbol.size
            symbol.draw(in: NSRect(x: x + (16 - size.width) / 2, y: (bounds.height - size.height) / 2 + 1, width: size.width, height: size.height))
        }
        x += 22
        let attributes: [NSAttributedString.Key: Any] = [.font: titleFont, .foregroundColor: colour]
        let text = (title as NSString).size(withAttributes: attributes)
        (title as NSString).draw(at: NSPoint(x: x, y: (bounds.height - text.height) / 2 + 1), withAttributes: attributes)
        if hasMenu {
            let chevron = NSImage.SymbolConfiguration(pointSize: 9, weight: .semibold).applying(NSImage.SymbolConfiguration(paletteColors: [colour]))
            if let image = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: Text.installedTabMenuTip)?.withSymbolConfiguration(chevron) {
                let size = image.size
                image.draw(in: NSRect(x: bounds.maxX - Self.menuZone + (Self.menuZone - size.width) / 2 - 4, y: (bounds.height - size.height) / 2 + 1,
                                      width: size.width, height: size.height))
            }
        }
    }

    /// The point is in the chevron's zone.
    func inMenuZone(_ point: NSPoint) -> Bool { hasMenu && point.x >= bounds.maxX - Self.menuZone }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if inMenuZone(point) {
            bar?.showMenu(under: self)
            return
        }
        guard hasMenu else {
            bar?.choose(pane)
            return
        }
        // A press held 0.4 s opens the menu; a click selects.
        let up = window?.nextEvent(matching: [.leftMouseUp], until: Date().addingTimeInterval(0.4), inMode: .eventTracking, dequeue: true)
        if up == nil {
            bar?.showMenu(under: self)
        } else {
            bar?.choose(pane)
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        if hasMenu { bar?.showMenu(under: self) } else { super.rightMouseDown(with: event) }
    }

    override func accessibilityPerformPress() -> Bool {
        bar?.choose(pane)
        return true
    }
}

/// The three tabs, with the underline of the selected one and the snow of the winter skin.
@MainActor
final class TabBarView: NSView {
    let tabs: [TabButton]
    /// The selected pane (0 «Установлено», 1 «Рекомендации», 2 «Мастерская»).
    var selected = 0 {
        didSet {
            for tab in tabs { tab.isSelectedTab = tab.pane == selected }
            needsDisplay = true
        }
    }
    /// «Установлено ▾ → Настроить заставку» is on: the tab's symbol is moon.stars.
    var screensaverMode = false {
        didSet { tabs.first?.shownSymbol = screensaverMode ? "moon.stars" : nil }
    }
    /// A tab was chosen (also the active one again).
    var onChoose: ((Int) -> Void)?
    /// The menu of «Установлено»; the window builds it.
    var menuProvider: (() -> NSMenu)?
    /// The menu was asked to open (the self-test records it instead).
    var showMenuHandler: ((NSMenu, TabButton) -> Void)?

    static let capHeight: CGFloat = 9
    static let barHeight: CGFloat = 34

    override init(frame frameRect: NSRect) {
        tabs = [TabButton(pane: 0, title: Text.tabLibrary, symbol: "internaldrive", hasMenu: true),
                TabButton(pane: 1, title: Text.tabExplore, symbol: "location.north.circle", hasMenu: false),
                TabButton(pane: 2, title: Text.tabWorkshop, symbol: "wrench.and.screwdriver", hasMenu: false)]
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        var previous: NSView?
        for tab in tabs {
            tab.bar = self
            tab.translatesAutoresizingMaskIntoConstraints = false
            addSubview(tab)
            tab.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -1).isActive = true
            tab.heightAnchor.constraint(equalToConstant: Self.barHeight).isActive = true
            tab.leadingAnchor.constraint(equalTo: previous?.trailingAnchor ?? leadingAnchor).isActive = true
            tab.setContentHuggingPriority(.required, for: .horizontal)
            tab.setContentCompressionResistancePriority(.required, for: .horizontal)
            previous = tab
        }
        previous?.trailingAnchor.constraint(equalTo: trailingAnchor).isActive = true
        heightAnchor.constraint(equalToConstant: Self.barHeight + Self.capHeight + 1).isActive = true
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
        selected = 0
        setAccessibilityRole(.tabGroup)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { return nil }

    override var isOpaque: Bool { false }

    /// As wide as its tabs: the spare room of the row goes elsewhere.
    override var intrinsicContentSize: NSSize {
        NSSize(width: tabs.reduce(0) { $0 + $1.intrinsicContentSize.width }, height: Self.barHeight + Self.capHeight + 1)
    }

    func choose(_ pane: Int) {
        onChoose?(pane)
    }

    /// The menu of «Установлено», under its tab.
    func menu() -> NSMenu {
        let menu = menuProvider?() ?? NSMenu()
        Look.decorate(menu: menu)
        return menu
    }

    func showMenu(under tab: TabButton) {
        let shown = menu()
        if let showMenuHandler {
            showMenuHandler(shown, tab)
            return
        }
        shown.popUp(positioning: nil, at: NSPoint(x: 0, y: -2), in: tab)
    }

    override func draw(_ dirtyRect: NSRect) {
        // The separator under the whole bar.
        (Look.skin == .winter ? Palette.winterStroke : NSColor.separatorColor).setFill()
        NSRect(x: 0, y: 0, width: bounds.width, height: 1).fill()
        guard let tab = tabs.first(where: { $0.pane == selected }) else { return }
        // The underline of the selected tab: 3 pt of the accent across its width.
        Palette.accent.setFill()
        NSRect(x: tab.frame.minX, y: 1, width: tab.frame.width, height: 3).fill()
        // The winter skin: snow on every tab, icicles on the selected one.
        if Look.skin == .winter {
            for each in tabs {
                let height: CGFloat = each.pane == selected ? 9 : CGFloat(5 + (SnowCap.seed(each.title) % 4))
                SnowCap.draw(over: NSRect(x: each.frame.minX, y: each.frame.minY, width: each.frame.width, height: each.frame.height),
                             height: height, seed: SnowCap.seed(each.title), icicles: each.pane == selected ? 2 + Int(SnowCap.seed(each.title) % 2) : 0)
            }
        }
    }

    /// The place of the snow cap above the selected tab, in this view (the self-test reads its pixels).
    var selectedCapRect: NSRect? {
        guard let tab = tabs.first(where: { $0.pane == selected }) else { return nil }
        return NSRect(x: tab.frame.minX + 6, y: tab.frame.maxY, width: tab.frame.width - 12, height: Self.capHeight)
    }
}
