import AppKit
import DriftglassCore
import LibraryKit

// 1.1.0 (docs/02-architecture.md, "Increment 12 contract"; the UI research of v110-ui): the
// common pieces of the window's look. The colours (the blue accent is the system's own, never a
// hard-coded value), an SF Symbol on every button, the blue «Подписаться», the thin overlay scroll
// bars. Everything is drawn in `draw(_:)`, so that a picture of the window made off screen
// (`OffscreenPicture`, the self-test) shows what the screen shows.

/// The colours of the window.
@MainActor
enum Palette {
    /// The system accent (about #3478F6 dark, #007AFF light on this Mac): «Подписаться», the
    /// selected tab's underline, the toggles of the panels while they show, «Мониторы».
    static var accent: NSColor { .controlAccentColor }
    static let accentText = NSColor.white

    // «Зимняя» (our own colours; nothing is taken from Wallpaper Engine).
    static let winterTop = NSColor(srgbRed: 0x14 / 255, green: 0x26 / 255, blue: 0x36 / 255, alpha: 1)
    static let winterBottom = NSColor(srgbRed: 0x0B / 255, green: 0x15 / 255, blue: 0x1E / 255, alpha: 1)
    static let winterPanel = NSColor(srgbRed: 0x10 / 255, green: 0x20 / 255, blue: 0x30 / 255, alpha: 0.82)
    static let winterPanelOpaque = NSColor(srgbRed: 0x10 / 255, green: 0x20 / 255, blue: 0x30 / 255, alpha: 1)
    static let winterStroke = NSColor(srgbRed: 0xBF / 255, green: 0xE0 / 255, blue: 0xF5 / 255, alpha: 0.16)
    static let frost = NSColor(srgbRed: 0xEE / 255, green: 0xF7 / 255, blue: 0xFF / 255, alpha: 1)
    static let rime = NSColor(srgbRed: 0xCF / 255, green: 0xE8 / 255, blue: 0xFF / 255, alpha: 0.25)
    static let snowCap = NSColor(srgbRed: 0xF4 / 255, green: 0xFA / 255, blue: 0xFF / 255, alpha: 0.92)
}

/// The skin the window shows now, for the views that draw themselves. The window sets it
/// (`MainWindowController.applyLook`) and posts `Look.changed`.
@MainActor
enum Look {
    /// 1.1.1 touch-up (the owner's word): the corners of the panels and tiles are nearly sharp.
    static let cornerRadius: CGFloat = 4

    /// 1.1.1 touch-up (review fix): «Фильтры» has no numbers, so a filter in force is said by its
    /// picture (a filled circle) and the accent tint.
    static func filtersImage(filtering: Bool) -> NSImage? {
        NSImage(systemSymbolName: filtering ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease",
                accessibilityDescription: Text.filtersButton)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 13, weight: .regular))
    }
    static var skin: WindowSkin = .plain
    /// «Уменьшение прозрачности»: panels are filled opaque.
    static var reduceTransparency = false
    static let changed = Notification.Name("local.driftglass.look.changed")

    static func post() {
        NotificationCenter.default.post(name: changed, object: nil)
    }

    /// An SF Symbol at the size of the control; nil when the system has no such symbol (the
    /// control keeps its text; said once in the log of the run).
    static func symbol(_ name: String, _ label: String, size: CGFloat = 13, weight: NSFont.Weight = .medium) -> NSImage? {
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: label) else {
            if missingSymbols.insert(name).inserted { NSLog("Driftglass: no SF Symbol named %@", name) }
            return nil
        }
        return image.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: size, weight: weight, scale: .medium))
    }

    static var missingSymbols: Set<String> = []

    // MARK: - Every button with its symbol

    /// The symbol of a button by its exact title.
    static let symbolForTitle: [String: String] = {
        // Several constants share one text («Сбросить», «Загрузить»…): the first named wins.
        let pairs: KeyValuePairs<String, String> = [
            Text.tabLibrary: "internaldrive", Text.tabExplore: "location.north.circle", Text.tabWorkshop: "wrench.and.screwdriver",
            Text.buttonMonitors: "display", Text.settingsSheetTitle: "gearshape", Text.buttonAdd: "plus", Text.buttonReload: "arrow.clockwise",
            Text.buttonBackToGrid: "arrow.uturn.backward",
            Text.filterResetButton: "arrow.counterclockwise", Text.workshopResetFilters: "arrow.counterclockwise",
            Text.workshopFilterAll: "checklist.checked", Text.workshopFilterNone: "checklist.unchecked",
            Text.collectionsMenu: "rectangle.stack", Text.buttonCopyDownloadCommand: "doc.on.doc", Text.buttonReveal: "folder", Text.buttonRemove: "trash",
            Text.buttonOpenInWorkshop: "arrow.up.right.square", Text.buttonCopyLink: "link", Text.buttonUnsubscribe: "xmark",
            Text.buttonUnsubscribeOneClick: "xmark", Text.buttonAuthorWorks: "person.crop.square",
            Text.buttonReset: "arrow.counterclockwise", Text.buttonResetOptions: "arrow.counterclockwise", Text.buttonResetAll: "arrow.counterclockwise",
            Text.buttonWorkshopPresets: "magnifyingglass",
            Text.buttonPresetLoad: "folder", Text.presetLoadFromFile: "folder", Text.presetLoadFromClipboard: "doc.on.clipboard",
            Text.buttonPresetSave: "square.and.arrow.down", Text.buttonApplyToAll: "rectangle.stack", Text.buttonShareJSON: "square.and.arrow.up",
            Text.fileChooseButton: "folder", Text.fileClearButton: "xmark.circle",
            Text.workshopStepTitle(.subscribe): "arrow.down.circle", Text.workshopStepTitle(.cancelDownload): "xmark.circle",
            Text.workshopStepTitle(.unsubscribe): "xmark",
            Text.buttonComment: "text.bubble", Text.buttonRateInSteam: "hand.thumbsup",
            Text.buttonOpenInSteam: "arrow.up.forward.app", Text.buttonCancelDownload: "xmark.circle",
            Text.exploreAddButton: "plus", Text.exploreMore: "chevron.right", Text.exploreNewRowCreate: "checkmark", Text.confirmCancel: "xmark",
            Text.stripLoad: "folder", Text.stripSave: "square.and.arrow.down", Text.stripConfigure: "gearshape.2", Text.stripAddWallpaper: "plus",
            Text.stripClear: "trash",
            Text.buttonRestartSteam: "arrow.triangle.2.circlepath", Text.openWallpaperButton: "photo.on.rectangle", Text.openOfflineWallpaper: "film",
            Text.openPictureItem: "photo", Text.buttonOK: "checkmark", Text.buttonCancelChanges: "xmark", Text.buttonStartAgent: "play.fill",
            Text.buttonPause: "pause.fill", Text.buttonResume: "play.fill", Text.buttonStopPlayback: "stop.fill", Text.buttonPlay: "play.fill",
            Text.buttonPrevious: "backward.end.fill", Text.buttonNext: "forward.end.fill", Text.buttonStop: "xmark.rectangle",
            Text.monitorsChangeWallpaper: "photo", Text.monitorsRemoveWallpaper: "rectangle.badge.xmark", Text.buttonApply: "checkmark.circle",
            Text.buttonDone: "checkmark", Text.buttonSaveProfile: "square.and.arrow.down", Text.buttonLoadProfile: "folder", Text.buttonDeleteProfile: "trash",
            Text.screensaverModeDone: "checkmark", Text.screensaverModeMatches: "photo", Text.screensaverModeSeparate: "moon.stars",
            Text.settingsPerformance: "speedometer", Text.settingsGeneral: "gearshape", Text.settingsAbout: "info.circle",
            Text.buttonAskPermission: "waveform", Text.buttonOpenPrivacy: "gearshape.fill", Text.settingsScreensaverButton: "moon.stars",
            Text.buttonCheckUpdates: "arrow.down.circle", Text.buttonCheckSubscriptions: "arrow.triangle.2.circlepath",
            Text.buttonAppRules: "list.bullet.rectangle", Text.buttonHotkeys: "keyboard", Text.blockListButton: "person.crop.circle.badge.xmark",
            Text.buttonResetSettings: "exclamationmark.triangle", Text.settingsDiagnostics: "stethoscope", Text.settingsStopEngine: "stop.circle",
            Text.settingsUninstall: "trash", Text.buttonWorkshopReload: "arrow.clockwise", RelatedTexts.downloadAll: "arrow.down.circle",
            Text.installedMenuWallpapers: "photo", Text.installedMenuWallpapersWE: "photo", Text.installedMenuScreensaver: "moon.stars",
            Text.buttonClose: "xmark", Text.workshopReload: "arrow.clockwise", Text.buttonRules: "list.bullet.rectangle",
            Text.buttonScreensaver: "moon.stars", Text.buttonStopAgent: "stop.circle", Text.buttonSteamImport: "square.and.arrow.down.on.square",
            Text.buttonRemoveFromPlaylist: "minus.circle", Text.buttonAssignPlaylist: "checkmark.circle", Text.monitorsOverlayClose: "chevron.up",
            Text.heartLabel(false): "heart", Text.heartLabel(true): "heart.fill",
            Text.hotkeyRecordButton: "record.circle", Text.hotkeyClearButton: "xmark.circle", Text.unblockButton: "person.crop.circle.badge.checkmark",
            Text.wizardBack: "chevron.left", Text.wizardNext: "chevron.right", Text.wizardSkip: "forward",
            Text.appRuleAddButton: "plus", Text.appRuleRemoveButton: "minus", Text.appRuleEditButton: "pencil",
            Text.appRuleUpButton: "arrow.up", Text.appRuleDownButton: "arrow.down", Text.buttonMoveUp: "arrow.up", Text.buttonMoveDown: "arrow.down",
            Text.sharePresetCopy: "doc.on.doc", Text.sharePresetPaste: "doc.on.clipboard", Text.diagnosticsCopy: "doc.on.doc",
            Text.buttonWindowsTransfer: "arrow.right.doc.on.clipboard", Text.buttonUninstall: "trash", Text.buttonShowScreensaver: "moon.stars",
            Text.workshopBack: "chevron.left", Text.workshopForward: "chevron.right", Text.workshopHome: "house",
            "▲": "arrow.up", "▼": "arrow.down", "×": "xmark", "✕": "xmark", "☆": "star", "★": "star.fill", "👍": "hand.thumbsup",
            "👎": "hand.thumbsdown", "🗑": "trash", "▾": "chevron.down", Text.stripRemoveWallpaper: "minus",
            // 1.1.1: the panel of a reset Steam row.
            Text.rowResetNotNow: "clock", Text.rowResetCloseSteam: "power",
        ]
        var table: [String: String] = [:]
        for (title, symbol) in pairs where table[title] == nil { table[title] = symbol }
        return table
    }()

    /// Titles that show their symbol alone (the words go into the tooltip).
    static let iconOnlyTitles: [String: String] = [
        "▲": Text.installedDirectionTip, "▼": Text.installedDirectionTip, "×": Text.removeFromPlaylistTip, "✕": Text.closeTip,
        "☆": Text.exploreFollowTip, "★": Text.exploreFollowTip, "👍": Text.exploreLikeTip, "👎": Text.exploreDislikeTip, "🗑": Text.exploreRemoveRowTip,
        Text.exploreAddButton: Text.exploreAddRowTitle,
    ]

    /// Titles that begin with these words (titles that carry a number or a name).
    static let symbolForPrefix: [(prefix: String, symbol: String)] = [
        ("Фильтры (", "line.3.horizontal.decrease"), ("Фильтры", "line.3.horizontal.decrease"),
        ("Просмотр (", "square.stack.3d.up"), ("Просмотреть всё от", "person.crop.square"), ("Заблок.", "person.crop.circle.badge.xmark"),
        ("Разблок.", "person.crop.circle.badge.checkmark"), ("Заблокированных обоев", "eye.slash"), ("Скрыть заблокированные", "eye"),
        ("♥", "heart.fill"), ("♡", "heart"),
    ]

    /// The symbol for a title no table names, by the words it holds (every button carries one).
    static let symbolForWord: [(word: String, symbol: String)] = [
        ("Удалить", "trash"), ("Убрать", "minus.circle"), ("Очистить", "trash"), ("Сохранить", "square.and.arrow.down"), ("Загрузить", "folder"),
        ("Отмена", "xmark"), ("Отменить", "xmark.circle"), ("Закрыть", "xmark"), ("Готово", "checkmark"), ("Применить", "checkmark.circle"),
        ("Скопировать", "doc.on.doc"), ("Копировать", "doc.on.doc"), ("Открыть", "arrow.up.right.square"), ("Показать", "eye"),
        ("Скрыть", "eye.slash"), ("Выбрать", "folder"), ("Обновить", "arrow.clockwise"), ("Перезапустить", "arrow.triangle.2.circlepath"),
        ("Остановить", "stop.circle"), ("Запустить", "play.fill"), ("Импорт", "square.and.arrow.down.on.square"), ("Перенести", "arrow.right.doc.on.clipboard"),
        ("Назначить", "checkmark.circle"), ("Переименовать", "pencil"), ("Изменить", "pencil"), ("Добавить", "plus"), ("Создать", "plus"),
        ("Новая", "plus"), ("Новый", "plus"), ("Сбросить", "arrow.counterclockwise"), ("Вернуть", "arrow.uturn.backward"), ("Назад", "chevron.left"),
        ("Далее", "chevron.right"), ("Пропустить", "forward"), ("Steam", "arrow.up.forward.app"), ("Подписаться", "arrow.down.circle"),
        ("Отписаться", "xmark"), ("Записать", "record.circle"), ("Проверить", "checkmark.circle"), ("Запросить", "questionmark.circle"),
        ("Да", "checkmark"), ("Нет", "xmark"), ("ОК", "checkmark"), ("Продолжить", "play.fill"), ("Пауза", "pause.fill"), ("Плейлист", "list.bullet"),
        ("Коллекц", "rectangle.stack"), ("Профил", "person.crop.rectangle.stack"), ("Мастерск", "wrench.and.screwdriver"),
    ]

    /// The last resort, so that no button stands without a symbol.
    static let genericSymbol = "circle.dashed"

    static func symbolName(forTitle title: String) -> String? {
        let trimmed = title.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        if let exact = symbolForTitle[trimmed] { return exact }
        if let entry = symbolForPrefix.first(where: { trimmed.hasPrefix($0.prefix) }) { return entry.symbol }
        if let entry = symbolForWord.first(where: { trimmed.contains($0.word) }) { return entry.symbol }
        return genericSymbol
    }

    /// The titles of pager numbers carry no symbol.
    static func isPagerNumber(_ title: String) -> Bool { !title.isEmpty && title.allSatisfy(\.isNumber) }

    /// Whether a control is a check box or a radio button (exempt).
    static func isToggle(_ button: NSButton) -> Bool {
        let role = button.accessibilityRole()
        if role == .checkBox || role == .radioButton { return true }
        // A check box or a radio button shows its state by its picture (and has a second one).
        guard let cell = button.cell as? NSButtonCell else { return false }
        return cell.showsStateBy == .contentsCellMask && button.alternateImage != nil
    }

    /// The last title a button was decorated for, so a redraw does not set the same image again.
    private static let decorated = NSMapTable<NSButton, NSString>.weakToStrongObjects()

    /// Gives every button below `view` its symbol: push buttons by their title, a pull-down by its
    /// face, the items of every pop-up and pull-down menu, every segment of a segmented control.
    /// Check boxes, radio buttons and pager numbers are exempt.
    static func decorate(_ view: NSView) {
        if let segmented = view as? NSSegmentedControl {
            for segment in 0..<segmented.segmentCount where segmented.image(forSegment: segment) == nil {
                if let label = segmented.label(forSegment: segment), let name = symbolName(forTitle: label), let image = symbol(name, label) {
                    segmented.setImage(image, forSegment: segment)
                    segmented.setImageScaling(.scaleProportionallyDown, forSegment: segment)
                }
            }
        } else if let popup = view as? NSPopUpButton {
            decorateMenu(popup)
        } else if let button = view as? NSButton, !(button is AccentButton), !(button is TabButton), !(button is PageButton),
                  !(button is DisclosureButton), !isToggle(button) {
            decorateButton(button)
        }
        // The insides of a text or search field are the system's own.
        if view is NSTextField { return }
        for subview in view.subviews { decorate(subview) }
    }

    static func decorateButton(_ button: NSButton) {
        let title = button.title
        let last = decorated.object(forKey: button)
        if let last, last as String == title, button.image != nil { return }
        // A symbol the code gave the button itself stays.
        if last == nil, button.image != nil { return }
        decorated.setObject(title as NSString, forKey: button)
        guard !isPagerNumber(title), let name = symbolName(forTitle: title) else { return }
        let small = button.controlSize == .small || button.controlSize == .mini
        guard let image = symbol(name, title, size: button.controlSize == .mini ? 10 : (small ? 11 : 13)) else { return }
        button.image = image
        button.imageHugsTitle = true
        if let tip = iconOnlyTitles[title] {
            button.imagePosition = .imageOnly
            if button.toolTip == nil || button.toolTip?.isEmpty == true { button.toolTip = tip }
            button.setAccessibilityLabel(tip)
        } else {
            button.imagePosition = title == Text.exploreMore ? .imageTrailing : .imageLeading
        }
    }

    /// A pop-up or pull-down: the face of a pull-down, and every item of its menu.
    static func decorateMenu(_ popup: NSPopUpButton) {
        // A pop-up that chooses a value shows no symbol on its face (the display, the order): only
        // the items of a pull-down menu, and a pull-down's own face, get one.
        guard popup.pullsDown else { return }
        for (index, item) in popup.itemArray.enumerated() where item.image == nil {
            let title = index == 0 ? (item.title.isEmpty ? popup.title : item.title) : item.title
            if let name = symbolName(forTitle: title), let image = symbol(name, title) { item.image = image }
        }
    }

    /// The menu items of a menu the window builds (the tab's menu, «Вид»).
    static func decorate(menu: NSMenu) {
        for item in menu.items where item.image == nil && !item.isSeparatorItem && item.submenu == nil {
            if let name = symbolName(forTitle: item.title), name != genericSymbol, let image = symbol(name, item.title) { item.image = image }
        }
    }
}

extension NSButton {
    /// The symbol of a control by name: before its title, or alone (then the tooltip and the
    /// accessibility label carry the words).
    @MainActor
    func setSymbol(_ name: String, only: Bool = false) {
        let small = controlSize == .small || controlSize == .mini
        image = Look.symbol(name, title, size: small ? 11 : 13)
        imageHugsTitle = true
        imagePosition = only ? .imageOnly : .imageLeading
        if only {
            if toolTip == nil { toolTip = title }
            setAccessibilityLabel(title)
        }
    }
}

// MARK: - The blue button

/// «Подписаться» in the accent colour, drawn by itself: the blue does not depend on the window
/// being key and shows in pictures made off screen.
@MainActor
final class AccentButton: NSButton {
    var symbolName: String? { didSet { needsDisplay = true } }
    var small = false { didSet { invalidateIntrinsicContentSize() } }
    /// False: drawn as a plain button (the same control serves «Отменить загрузку», which is not
    /// blue; «Подписаться» and «Отписаться…» are).
    var accented = true { didSet { needsDisplay = true } }

    convenience init(title: String, symbol: String?, target: AnyObject?, action: Selector?) {
        self.init(frame: .zero)
        self.title = title
        self.symbolName = symbol
        self.target = target
        self.action = action
        isBordered = false
        setButtonType(.momentaryPushIn)
        focusRingType = .none
    }

    override var title: String { didSet { invalidateIntrinsicContentSize(); needsDisplay = true } }

    private var drawnFont: NSFont { NSFont.systemFont(ofSize: small ? 11 : 13, weight: .semibold) }

    private var textColour: NSColor { accented ? Palette.accentText : .labelColor }

    private var symbolImage: NSImage? {
        guard let symbolName else { return nil }
        let configuration = NSImage.SymbolConfiguration(pointSize: small ? 11 : 13, weight: .semibold)
            .applying(NSImage.SymbolConfiguration(paletteColors: [textColour]))
        return NSImage(systemSymbolName: symbolName, accessibilityDescription: title)?.withSymbolConfiguration(configuration)
    }

    override var intrinsicContentSize: NSSize {
        let text = (title as NSString).size(withAttributes: [.font: drawnFont])
        let imageWidth = symbolImage.map { $0.size.width + 6 } ?? 0
        return NSSize(width: ceil(text.width + imageWidth + (small ? 20 : 28)), height: small ? 22 : 28)
    }

    /// The colour of the bezel as drawn now (the self-test compares a picture with it).
    var fillColour: NSColor {
        let base = accented ? Palette.accent : NSColor.labelColor.withAlphaComponent(0.13)
        if !isEnabled { return base.withAlphaComponent(0.35) }
        if isHighlighted { return base.withAlphaComponent(0.85) }
        return base
    }

    override func draw(_ dirtyRect: NSRect) {
        let radius: CGFloat = small ? 5 : 6
        let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
        fillColour.setFill()
        NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
        let attributes: [NSAttributedString.Key: Any] = [.font: drawnFont, .foregroundColor: textColour.withAlphaComponent(isEnabled ? 1 : 0.6)]
        let text = (title as NSString).size(withAttributes: attributes)
        let image = symbolImage
        let imageSize = image?.size ?? .zero
        let total = text.width + (image == nil ? 0 : imageSize.width + 6)
        var x = (bounds.width - total) / 2
        if let image {
            let y = (bounds.height - imageSize.height) / 2
            image.draw(in: NSRect(x: x, y: y, width: imageSize.width, height: imageSize.height))
            x += imageSize.width + 6
        }
        (title as NSString).draw(at: NSPoint(x: x, y: (bounds.height - text.height) / 2), withAttributes: attributes)
    }
}

// MARK: - Thin overlay scroll bars

/// A thin knob without a slot, drawn as overlay scroll bars are (the classic wide bars appear when a
/// mouse is attached; this one never does).
@MainActor
final class ThinScroller: NSScroller {
    override class var isCompatibleWithOverlayScrollers: Bool { true }
    private var hovering = false { didSet { needsDisplay = true } }
    private var area: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area { removeTrackingArea(area) }
        // A tracking area of this view only (no event monitor, no permission).
        let made = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow], owner: self, userInfo: nil)
        addTrackingArea(made)
        area = made
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }

    override func drawKnobSlot(in slotRect: NSRect, highlight flag: Bool) {}

    override func draw(_ dirtyRect: NSRect) {
        drawKnob()
    }

    /// The colour of the knob in the skin now.
    var knobColour: NSColor {
        if Look.skin == .winter { return Palette.frost.withAlphaComponent(hovering ? 0.60 : 0.40) }
        return NSColor.labelColor.withAlphaComponent(hovering ? 0.45 : 0.30)
    }

    override func drawKnob() {
        let knob = rect(for: .knob)
        guard knob.width > 0, knob.height > 0 else { return }
        let thickness: CGFloat = hovering ? 7 : 4
        let vertical = bounds.height >= bounds.width
        let rect: NSRect
        if vertical {
            rect = NSRect(x: bounds.maxX - thickness - 2, y: knob.minY + 2, width: thickness, height: max(thickness, knob.height - 4))
        } else {
            rect = NSRect(x: knob.minX + 2, y: bounds.maxY - thickness - 2, width: max(thickness, knob.width - 4), height: thickness)
        }
        knobColour.setFill()
        NSBezierPath(roundedRect: rect, xRadius: thickness / 2, yRadius: thickness / 2).fill()
    }
}

/// Draws the rounded frame of a panel over a scroll view (it takes no clicks).
@MainActor
final class PanelFrameView: NSView {
    /// The rounded frame (a border was asked for).
    var stroked = false { didSet { needsDisplay = true } }
    /// The winter skin puts a thin snow cap on the top edge of a side panel.
    var capped = false { didSet { needsDisplay = true } }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override var isOpaque: Bool { false }
    override var isFlipped: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        if stroked {
            let colour = Look.skin == .winter ? Palette.winterStroke : NSColor.separatorColor
            colour.setStroke()
            let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: Look.cornerRadius, yRadius: Look.cornerRadius)
            path.lineWidth = 1
            path.stroke()
        }
        if capped, Look.skin == .winter, bounds.width > 24 {
            // 3 pt of snow along the top edge, inside the panel.
            SnowCap.draw(over: NSRect(x: bounds.minX + 2, y: bounds.maxY - 4, width: bounds.width - 4, height: 1), height: 3, seed: 0x5EED &+ UInt64(bounds.width), icicles: 0)
        }
    }
}

/// 1.1.1 touch-up (the owner's word): a row that scrolls sideways (the rows of «Рекомендации»)
/// passes an up-and-down turn of the wheel on to the page around it, so that the page scrolls
/// wherever the pointer is; a sideways swipe still moves the row. A gesture keeps its direction.
@MainActor
final class HorizontalRowScrollView: ThinScrollView {
    private var passingOn = true
    private var decided = false

    override func scrollWheel(with event: NSEvent) {
        let phase = event.phase
        // A trackpad gesture: its start and end go to both (each keeps its own gesture whole); its
        // direction is the first movement that has one (the start often has none).
        if phase.contains(.began) || phase.contains(.mayBegin) {
            decided = false
            super.scrollWheel(with: event)
            nextResponder?.scrollWheel(with: event)
            return
        }
        if phase.contains(.ended) || phase.contains(.cancelled) {
            super.scrollWheel(with: event)
            nextResponder?.scrollWheel(with: event)
            return
        }
        let across = abs(event.scrollingDeltaX), down = abs(event.scrollingDeltaY)
        let wheel = phase.isEmpty && event.momentumPhase.isEmpty
        if wheel {
            // A mouse wheel: every turn by itself.
            passingOn = down >= across
        } else if !decided, across != down {
            passingOn = down > across
            decided = true
        }
        if passingOn {
            nextResponder?.scrollWheel(with: event)
        } else {
            super.scrollWheel(with: event)
        }
    }
}

/// Every scroll view of the window app: thin overlay scroll bars that survive a change of the
/// system's scroll bar style, no bezel; a rounded frame where a border was asked for; the panel fill
/// of the winter skin.
@MainActor
class ThinScrollView: NSScrollView {
    private let frameView = PanelFrameView(frame: .zero)
    private var wantsFrame = false
    /// The background the code asked for (the plain skin's).
    private var plainBackground: NSColor = .controlBackgroundColor
    private var plainDraws = true
    private var applyingSkin = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setUp()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { return nil }

    private func setUp() {
        verticalScroller = ThinScroller()
        horizontalScroller = ThinScroller()
        super.scrollerStyle = .overlay
        autohidesScrollers = true
        super.borderType = .noBorder
        frameView.frame = bounds
        frameView.autoresizingMask = [.width, .height]
        addSubview(frameView)
        plainBackground = super.backgroundColor
        plainDraws = super.drawsBackground
        NotificationCenter.default.addObserver(self, selector: #selector(lookChanged(_:)), name: Look.changed, object: nil)
        applySkin()
    }

    /// Always overlay, whatever the system's preferred style says now or later.
    override var scrollerStyle: NSScroller.Style {
        get { super.scrollerStyle }
        set { super.scrollerStyle = .overlay }
    }

    /// No bezel: a rounded frame stands where a border was asked for. 1.1.1 touch-up (the owner's
    /// word): what scrolls is cut to that frame, so that no tile shows past its rounded corners.
    override var borderType: NSBorderType {
        get { .noBorder }
        set {
            super.borderType = .noBorder
            wantsFrame = newValue != .noBorder
            frameView.stroked = wantsFrame
            wantsLayer = true
            layer?.cornerRadius = wantsFrame ? Look.cornerRadius : 0
            layer?.masksToBounds = wantsFrame
        }
    }

    /// A side panel: the winter skin gives its top edge a snow cap.
    var capped: Bool {
        get { frameView.capped }
        set { frameView.capped = newValue }
    }

    override var backgroundColor: NSColor {
        get { super.backgroundColor }
        set {
            if !applyingSkin { plainBackground = newValue }
            super.backgroundColor = newValue
        }
    }

    override var drawsBackground: Bool {
        get { super.drawsBackground }
        set {
            if !applyingSkin { plainDraws = newValue }
            super.drawsBackground = newValue
        }
    }

    override func tile() {
        super.tile()
        // The frame stays the top view, above the clip view and the scrollers.
        if frameView.superview === self, subviews.last !== frameView {
            frameView.removeFromSuperview()
            addSubview(frameView)
        }
        frameView.frame = bounds
    }

    @objc private func lookChanged(_ notification: Notification) { applySkin() }

    /// The winter skin fills a panel that draws a background with the panel colour; the plain skin
    /// puts back what the code asked for.
    func applySkin() {
        applyingSkin = true
        defer { applyingSkin = false }
        if Look.skin == .winter, plainDraws {
            super.drawsBackground = true
            super.backgroundColor = Look.reduceTransparency ? Palette.winterPanelOpaque : Palette.winterPanel
        } else {
            super.drawsBackground = plainDraws
            super.backgroundColor = plainBackground
        }
        frameView.needsDisplay = true
        verticalScroller?.needsDisplay = true
    }

    /// The frame is drawn (a border was asked for).
    var showsFrame: Bool { wantsFrame }
}
