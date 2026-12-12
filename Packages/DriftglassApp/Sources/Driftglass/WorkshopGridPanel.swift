import AppKit
import DriftglassCore
import ImageIO
import LibraryKit

// Increment 11, round 1, stage B: the tab «Мастерская» as a native grid. Top row: the search box,
// «Точная фраза», «Фильтры» and the sort; left: the filter panel in Wallpaper Engine's order;
// centre: the tiles; bottom: the pager; right: the details of the selected file. The panel only
// draws `AppModel.workshop` and reports clicks as model actions, so the self-test and the tests
// drive the same calls.

/// The pictures of the grid, asked of the catalogue (which keeps the rules of the web requests)
/// and decoded off the main thread to no more than the size they are shown at. Bounded in bytes.
///
/// Only what he is looking at is fetched: a request belongs to the cell (or the details panel)
/// that asked for it and is cancelled when that one shows something else, and every request of
/// a page he left is cancelled when another page shows (`PictureRequests`). The catalogue starts
/// pictures one a second in the order asked, so without this the page on screen would wait
/// behind the pages before it.
@MainActor
final class WorkshopPictureStore {
    var catalog: WorkshopCatalog?
    private var cache = BoundedCache<String, NSImage>(costLimit: 40 << 20, countLimit: 240)
    let requests = PictureRequests<CGImage>()
    /// Pictures that are still on their way.
    var pendingCount: Int { requests.pendingCount }
    var cachedCount: Int { cache.count }

    init() {
        requests.onLoaded = { [weak self] key, cgImage in
            let made = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
            _ = self?.cache.insert(made, for: key, cost: cgImage.bytesPerRow * cgImage.height)
        }
    }

    static func key(_ address: String, maxPixelSize: Int) -> String { "\(maxPixelSize)|\(address)" }

    /// The picture when it is in memory already; otherwise nil, and `completion` is called once
    /// it has arrived (with nil when it could not be had). `owner`: who shows it; when the owner
    /// lets go (`release`) before it arrived, the request is cancelled and nothing is called.
    ///
    /// 1.1.0: `purpose` and `priority` go to the catalogue (its disk cache and its picture lane:
    /// a cell on screen is `.visible`, the rest of the page `.prefetch`, the large preview of the
    /// details `.interactive`). A picture read from disk is decoded off the main thread as well.
    @discardableResult
    func image(_ address: String, maxPixelSize: Int, owner: AnyHashable, purpose: WorkshopPicturePurpose = .tile,
               priority: WorkshopRequest.Priority = .visible, completion: @escaping @MainActor (NSImage?) -> Void) -> NSImage? {
        let key = Self.key(address, maxPixelSize: maxPixelSize)
        if let cached = cache.value(for: key) { return cached }
        guard let catalog else { return nil }
        requests.ask(key, owner: owner, load: {
            let picture = try await catalog.picture(address: address, purpose: purpose, priority: priority)
            try Task.checkCancellation()
            let decoded = WorkshopPictureStore.decode(picture.data, maxPixelSize: maxPixelSize)
            // A picture that cannot be decoded is forgotten, so that it is fetched again.
            if decoded == nil { await catalog.forgetPicture(address: address) }
            return PictureRequests<CGImage>.Loaded(decoded)
        }, completion: { [weak self] cgImage in
            // `onLoaded` has put it into the cache; what could not be had is nil.
            completion(cgImage == nil ? nil : self?.cache.value(for: key))
            self?.noteIdle()
        })
        return nil
    }

    /// The owner of the requests that load every thumbnail of the shown page.
    static let pageOwner = AnyHashable("page")
    /// Called once when no picture is on its way any more after a page asked for its thumbnails.
    var onPageLoaded: (() -> Void)?
    private var pageWaiting = false

    /// Asks the thumbnails of every tile of the page at prefetch priority (the cells on screen
    /// have asked theirs at `.visible` already); `onPageLoaded` follows when all have arrived.
    func loadPage(_ addresses: [String], maxPixelSize: Int) {
        pageWaiting = true
        for address in addresses {
            image(address, maxPixelSize: maxPixelSize, owner: Self.pageOwner, priority: .prefetch) { _ in }
        }
        noteIdle()
    }

    private func noteIdle() {
        guard pageWaiting, requests.pendingCount == 0 else { return }
        pageWaiting = false
        onPageLoaded?()
    }

    /// The owner shows something else now: what it waited for alone is no longer fetched.
    func release(owner: AnyHashable) { requests.release(owner: owner) }

    /// Another page shows: the pictures of the page before are no longer fetched, and what
    /// failed there is forgotten (a picture that failed once is asked again on a new page).
    func pageChanged(keeping addresses: [String], maxPixelSize: Int) {
        requests.keepOnly(Set(addresses.map { Self.key($0, maxPixelSize: maxPixelSize) }), andOf: WorkshopPictureStore.detailsOwner)
        requests.release(owner: Self.pageOwner)
        pageWaiting = false
        requests.forgetFailures()
    }

    /// Who the details panel is, for the pictures it waits for.
    static let detailsOwner = AnyHashable("details")

    func isPending(_ address: String, maxPixelSize: Int) -> Bool { requests.isPending(Self.key(address, maxPixelSize: maxPixelSize)) }

    nonisolated static func decode(_ data: Data, maxPixelSize: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: maxPixelSize, kCGImageSourceShouldCacheImmediately: true]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// «Перезагрузка» and «Обновить»: what failed is asked for again.
    func forgetFailures() { requests.forgetFailures() }
}

/// The strip of marks at the top left of a tile: a trophy for Approved, a heart for our favourite,
/// a disk for installed.
@MainActor
final class MarksView: NSView {
    enum Mark: String {
        case approved = "trophy.fill"
        case favourite = "heart.fill"
        case installed = "internaldrive.fill"
        /// Round 2: a wallpaper for a portrait display (the tile of «Установлено»).
        case portrait = "iphone"
        /// 1.1.1 touch-up: its author removed it from the Workshop; only the copy here is left.
        case gone = "icloud.slash.fill"

        var colour: NSColor {
            switch self {
            case .portrait: return .white
            // 1.1.1 touch-up: Wallpaper Engine's trophy is green.
            case .approved: return .weApproved
            // 1.1.1 touch-up: Wallpaper Engine's favourite is violet, not red.
            case .favourite: return .weFavourite
            case .gone: return .systemRed
            case .installed: return .white
            }
        }
    }

    var marks: [Mark] = [] {
        didSet {
            guard marks != oldValue else { return }
            isHidden = marks.isEmpty
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }

    override var intrinsicContentSize: NSSize { NSSize(width: CGFloat(marks.count) * 18 + 6, height: 20) }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.62).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 3, yRadius: 3).fill()
        var x: CGFloat = 4
        for mark in marks {
            let configuration = NSImage.SymbolConfiguration(pointSize: 11, weight: .bold).applying(NSImage.SymbolConfiguration(paletteColors: [mark.colour]))
            if let image = NSImage(systemSymbolName: mark.rawValue, accessibilityDescription: nil)?.withSymbolConfiguration(configuration) {
                let size = image.size
                let scale = min(14 / max(size.width, 1), 14 / max(size.height, 1))
                let drawn = NSSize(width: size.width * scale, height: size.height * scale)
                image.draw(in: NSRect(x: x + (14 - drawn.width) / 2, y: (bounds.height - drawn.height) / 2, width: drawn.width, height: drawn.height))
            }
            x += 18
        }
    }
}

/// One tile of the Workshop grid: the small picture, the title, the strip of marks (trophy for
/// Approved, heart for our favourite, disk for installed), a ring with the state while the
/// library waits for the file, and the reason across the tile when Steam refuses it.
@MainActor
final class WorkshopTileCell: NSCollectionViewItem {
    static let identifier = NSUserInterfaceItemIdentifier("WorkshopTileCell")
    /// 1.1.1 touch-up: square, as the installed tiles and Wallpaper Engine's.
    static let cellSize = NSSize(width: 140, height: 140)

    private let background = CellBackgroundView()
    let thumbnail = ThumbnailView()
    let titleLabel = NSTextField(labelWithString: "")
    let marksView = MarksView()
    let ring = NSProgressIndicator()
    private(set) var tileID = ""
    /// The address of the picture the cell shows or waits for.
    private var shownAddress: String?
    static let thumbnailPixels = 400
    /// 1.1.0: the pointer rested 400 ms on the tile (its item page is asked ahead).
    var onHover: ((String) -> Void)?
    private var hoverWork: DispatchWorkItem?
    private var hoverArea: NSTrackingArea?
    static let hoverDelay: TimeInterval = 0.4

    override func loadView() {
        background.frame = NSRect(origin: .zero, size: Self.cellSize)
        for view in [thumbnail, titleLabel, marksView, ring] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            background.addSubview(view)
        }
        titleLabel.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.maximumNumberOfLines = 1
        marksView.isHidden = true
        ring.style = .spinning
        ring.controlSize = .regular
        ring.isIndeterminate = true
        ring.isDisplayedWhenStopped = false
        // 1.1.1 touch-up: the picture fills the tile and the title lies on it (Wallpaper Engine).
        thumbnail.cornerRadius = 2
        titleLabel.isHidden = true
        NSLayoutConstraint.activate([
            thumbnail.topAnchor.constraint(equalTo: background.topAnchor),
            thumbnail.leadingAnchor.constraint(equalTo: background.leadingAnchor),
            thumbnail.trailingAnchor.constraint(equalTo: background.trailingAnchor),
            thumbnail.bottomAnchor.constraint(equalTo: background.bottomAnchor),
            marksView.topAnchor.constraint(equalTo: thumbnail.topAnchor, constant: 4),
            marksView.leadingAnchor.constraint(equalTo: thumbnail.leadingAnchor, constant: 4),
            ring.centerXAnchor.constraint(equalTo: thumbnail.centerXAnchor),
            ring.centerYAnchor.constraint(equalTo: thumbnail.centerYAnchor, constant: -8),
            titleLabel.topAnchor.constraint(equalTo: thumbnail.bottomAnchor, constant: 6),
            titleLabel.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: 10),
            titleLabel.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -10),
        ])
        view = background
    }

    override var isSelected: Bool {
        didSet { thumbnail.selected = isSelected }
    }

    /// A tracking area of the tile itself (no event monitor, no permission).
    override func viewDidLayout() {
        super.viewDidLayout()
        guard hoverArea == nil else { return }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
        view.addTrackingArea(area)
        hoverArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        hoverWork?.cancel()
        let id = tileID
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.tileID == id else { return }
                self.onHover?(id)
            }
        }
        hoverWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.hoverDelay, execute: work)
    }

    override func mouseExited(with event: NSEvent) {
        hoverWork?.cancel()
        hoverWork = nil
    }

    static func marks(_ tile: WorkshopTile) -> [MarksView.Mark] {
        var marks: [MarksView.Mark] = []
        if tile.item.isApproved { marks.append(.approved) }
        if tile.mark.favourite { marks.append(.favourite) }
        if tile.mark.installed { marks.append(.installed) }
        return marks
    }

    private(set) var infoText = ""

    static func tip(_ tile: WorkshopTile) -> String {
        var lines = [DisplayText.clean(tile.item.title)]
        if tile.item.isApproved { lines.append(Text.workshopTag("Approved")) }
        if tile.mark.favourite { lines.append(Text.workshopMarkFavourite) }
        if tile.mark.installed { lines.append(Text.workshopInstalled) }
        if let text = tile.errorText ?? tile.jobText { lines.append(text) }
        return lines.joined(separator: "\n")
    }

    func configure(_ tile: WorkshopTile, pictures: WorkshopPictureStore) {
        tileID = tile.id
        // 1.1.0: a placeholder while the page is on its way: a neutral fill with a symbol.
        if tile.isPlaceholder {
            pictures.release(owner: AnyHashable(ObjectIdentifier(self)))
            shownAddress = nil
            view.alphaValue = 1
            titleLabel.stringValue = ""
            thumbnail.caption = nil
            marksView.marks = []
            view.toolTip = Text.placeholderTip
            thumbnail.image = nil
            thumbnail.overlay = nil
            thumbnail.placeholder = ""
            thumbnail.placeholderSymbol = "photo"
            ring.stopAnimation(nil)
            return
        }
        thumbnail.placeholderSymbol = nil
        // Round 3: a file of a blocked author shows dimmed after a click on the stub tile.
        view.alphaValue = tile.blockedAuthor ? 0.4 : 1
        let title = DisplayText.clean(tile.item.title)
        titleLabel.stringValue = title.isEmpty ? Text.untitledWorkshopItem(tile.id) : title
        thumbnail.caption = titleLabel.stringValue
        marksView.marks = Self.marks(tile)
        // 1.1.1 touch-up: no tip on a tile (the details say it); kept, unseen, for what reads it.
        infoText = Self.tip(tile)
        view.toolTip = nil
        thumbnail.placeholder = Text.kindName(tile.item.kind ?? "")
        thumbnail.overlay = tile.errorText ?? tile.jobText
        thumbnail.overlayIsError = tile.errorText != nil
        if tile.showsRing {
            ring.startAnimation(nil)
        } else {
            ring.stopAnimation(nil)
        }
        let address = tile.item.thumbnailURL
        // The same picture as before (a mark or a job changed): it shows, or is on its way.
        if address == shownAddress, let address, thumbnail.image != nil || pictures.isPending(address, maxPixelSize: WorkshopTileCell.thumbnailPixels) { return }
        // The cell shows another tile now: the picture it waited for is no longer wanted.
        let owner = AnyHashable(ObjectIdentifier(self))
        pictures.release(owner: owner)
        shownAddress = address
        thumbnail.image = nil
        guard let address else { return }
        let wanted = tile.id
        thumbnail.image = pictures.image(address, maxPixelSize: WorkshopTileCell.thumbnailPixels, owner: owner) { [weak self] image in
            guard let self, self.tileID == wanted else { return }
            self.thumbnail.image = image
        }
    }
}

/// The tags of a Workshop file as pills: each word on a rounded patch, wrapped into as many rows
/// as the width takes. Drawn, not built of views: the details change with every selection.
@MainActor
final class TagPillsView: NSView {
    /// The words the pills show, in order.
    var titles: [String] = [] {
        didSet {
            guard titles != oldValue else { return }
            toolTip = titles.joined(separator: " · ")
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }
    let maxWidth: CGFloat
    private static let font = NSFont.systemFont(ofSize: 10.5, weight: .medium)
    private static let pillHeight: CGFloat = 18
    private static let gap: CGFloat = 4

    init(maxWidth: CGFloat) {
        self.maxWidth = maxWidth
        super.init(frame: NSRect(x: 0, y: 0, width: maxWidth, height: 0))
        translatesAutoresizingMaskIntoConstraints = false
        setContentHuggingPriority(.required, for: .vertical)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { return nil }

    override var isFlipped: Bool { true }

    /// Where each pill goes: left to right, a new row when the next one does not fit.
    func pillFrames() -> [NSRect] {
        var frames: [NSRect] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        for title in titles {
            let width = min(maxWidth, ceil((title as NSString).size(withAttributes: [.font: Self.font]).width) + 16)
            if x > 0, x + width > maxWidth {
                x = 0
                y += Self.pillHeight + Self.gap
            }
            frames.append(NSRect(x: x, y: y, width: width, height: Self.pillHeight))
            x += width + Self.gap
        }
        return frames
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: maxWidth, height: pillFrames().last?.maxY ?? 0)
    }

    override func draw(_ dirtyRect: NSRect) {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.lineBreakMode = .byTruncatingTail
        let attributes: [NSAttributedString.Key: Any] = [.font: Self.font, .foregroundColor: NSColor.labelColor, .paragraphStyle: style]
        for (title, frame) in zip(titles, pillFrames()) {
            NSColor.labelColor.withAlphaComponent(0.10).setFill()
            NSBezierPath(roundedRect: frame, xRadius: Self.pillHeight / 2, yRadius: Self.pillHeight / 2).fill()
            (title as NSString).draw(in: frame.insetBy(dx: 7, dy: 2.5), withAttributes: attributes)
        }
    }
}

/// The details of the selected Workshop file, to the right of the grid, and above them the files
/// that wait for his click in Steam.
@MainActor
final class WorkshopDetailsPanel: NSView {
    static let width: CGFloat = 300

    let scrollView = ThinScrollView()
    private let document = FlippedView()
    private let stack = NSStackView()
    /// 1.1.0: the panel can be hidden («Скрыть подробности»): its width goes to 0.
    private(set) var widthConstraint = NSLayoutConstraint()
    let waitingHeading = NSTextField(labelWithString: Text.waitingHeading)
    let waitingStack = NSStackView()
    let preview = ThumbnailView()
    let titleLabel = NSTextField(wrappingLabelWithString: "")
    let authorLabel = NSTextField(labelWithString: "")
    let kindLabel = NSTextField(labelWithString: "")
    /// The tags as pills (the contract's «tag pills»).
    let tagPills = TagPillsView(maxWidth: WorkshopDetailsPanel.width - 28)
    let ratingLabel = NSTextField(labelWithString: "")
    let subscribersLabel = NSTextField(labelWithString: "")
    let datesLabel = NSTextField(wrappingLabelWithString: "")
    let statusLabel = NSTextField(wrappingLabelWithString: "")
    /// «Подписаться» in the accent's blue; the same control is a plain button for «Отменить
    /// загрузку» and «Отписаться…» (1.1.0).
    let stepButton = AccentButton(title: Text.workshopStepTitle(.subscribe), symbol: "arrow.down.circle", target: nil, action: nil)
    let commentButton = NSButton(title: Text.buttonComment, target: nil, action: nil)
    let rateButton = NSButton(title: Text.buttonRateInSteam, target: nil, action: nil)
    let copyLinkButton = NSButton(title: Text.buttonCopyLink, target: nil, action: nil)
    let heartButton = NSButton(title: Text.buttonHeart(false), target: nil, action: nil)
    // Round 3: related wallpapers.
    let presetsButton = NSButton(title: "", target: nil, action: nil)
    let authorButton = NSButton(title: "", target: nil, action: nil)
    let blockButton = NSButton(title: "", target: nil, action: nil)
    let requiredLabel = NSTextField(wrappingLabelWithString: "")
    let noteLabel = NSTextField(wrappingLabelWithString: "")
    let descriptionLabel = NSTextField(wrappingLabelWithString: "")
    let emptyLabel = NSTextField(wrappingLabelWithString: Text.workshopNoSelection)
    private var detailViews: [NSView] = []
    private(set) var shown: WorkshopDetailsView?
    private(set) var waiting: [DownloadJob] = []
    private var previewAddress: String?

    var onAction: ((AppModel.Action) -> Void)?
    /// «Отписаться…» asks first; the window does that.
    var onUnsubscribe: ((String) -> Void)?
    /// 1.1.0: «Подписаться» (the window asks about a preset's base first).
    var onSubscribe: ((String) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        build()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { return nil }

    private func build() {
        translatesAutoresizingMaskIntoConstraints = false
        let inner = Self.width - 28
        waitingHeading.font = NSFont.systemFont(ofSize: 12, weight: .bold)
        waitingStack.orientation = .vertical
        waitingStack.alignment = .leading
        waitingStack.spacing = 4
        preview.translatesAutoresizingMaskIntoConstraints = false
        preview.heightAnchor.constraint(equalToConstant: inner * 9 / 16).isActive = true
        titleLabel.font = NSFont.systemFont(ofSize: 14, weight: .bold)
        for label in [authorLabel, kindLabel, ratingLabel, subscribersLabel, datesLabel, requiredLabel, noteLabel] {
            label.font = NSFont.systemFont(ofSize: 11)
            label.textColor = .secondaryLabelColor
            label.lineBreakMode = .byTruncatingTail
        }
        ratingLabel.textColor = .labelColor
        statusLabel.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        noteLabel.textColor = .systemOrange
        descriptionLabel.font = NSFont.systemFont(ofSize: 12)
        descriptionLabel.isSelectable = true
        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.alignment = .center
        for label in [titleLabel, datesLabel, statusLabel, requiredLabel, noteLabel, descriptionLabel, emptyLabel] {
            label.preferredMaxLayoutWidth = inner
            label.lineBreakMode = .byWordWrapping
        }
        for (button, action) in [(stepButton, #selector(stepPressed(_:))), (commentButton, #selector(openInSteam(_:))), (rateButton, #selector(openInSteam(_:))),
                                 (copyLinkButton, #selector(copyLink(_:))), (heartButton, #selector(heartPressed(_:))),
                                 (presetsButton, #selector(presetsPressed(_:))), (authorButton, #selector(authorPressed(_:))),
                                 (blockButton, #selector(blockPressed(_:)))] {
            button.target = self
            button.action = action
            button.controlSize = .small
            button.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        }
        stepButton.controlSize = .regular
        commentButton.toolTip = Text.steamOnlyTip
        rateButton.toolTip = Text.steamOnlyTip
        heartButton.toolTip = Text.heartTip
        let steamRow = NSStackView(views: [commentButton, rateButton])
        steamRow.spacing = 6
        let ownRow = NSStackView(views: [copyLinkButton, heartButton])
        ownRow.spacing = 6
        for button in [presetsButton, authorButton, blockButton] { button.lineBreakMode = .byTruncatingTail }
        detailViews = [preview, titleLabel, authorLabel, kindLabel, tagPills, ratingLabel, subscribersLabel, datesLabel, statusLabel, stepButton, steamRow, ownRow,
                       presetsButton, authorButton, blockButton, requiredLabel, noteLabel, descriptionLabel]
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        for view in [waitingHeading, waitingStack] + detailViews + [emptyLabel] as [NSView] { stack.addArrangedSubview(view) }
        for view in [preview, waitingStack, titleLabel, descriptionLabel, emptyLabel] as [NSView] { view.widthAnchor.constraint(equalToConstant: inner).isActive = true }
        document.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(stack)
        scrollView.documentView = document
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .bezelBorder
        scrollView.drawsBackground = true
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scrollView)
        widthConstraint = widthAnchor.constraint(equalToConstant: Self.width)
        scrollView.capped = true
        NSLayoutConstraint.activate([
            widthConstraint,
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            document.widthAnchor.constraint(equalToConstant: Self.width - 4),
            stack.topAnchor.constraint(equalTo: document.topAnchor, constant: 10),
            stack.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 10),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: document.trailingAnchor, constant: -10),
            stack.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -10),
        ])
    }

    private func set(_ label: NSTextField, _ text: String?) {
        label.stringValue = text ?? ""
        label.toolTip = text
        label.isHidden = text?.isEmpty ?? true
    }

    func update(details: WorkshopDetailsView?, selectionCount: Int, waiting: [DownloadJob], busy: Bool, pictures: WorkshopPictureStore) {
        if waiting != self.waiting {
            self.waiting = waiting
            for view in waitingStack.arrangedSubviews {
                waitingStack.removeArrangedSubview(view)
                view.removeFromSuperview()
            }
            for job in waiting.prefix(8) {
                let title = DisplayText.clean(job.title, limit: 60)
                let label = NSTextField(labelWithString: title.isEmpty ? Text.untitledWorkshopItem(job.workshopID) : title)
                label.font = NSFont.systemFont(ofSize: 11)
                label.lineBreakMode = .byTruncatingTail
                label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
                let open = NSButton(title: Text.buttonOpenInSteam, target: self, action: #selector(openWaiting(_:)))
                let cancel = NSButton(title: Text.buttonCancelDownload, target: self, action: #selector(cancelWaiting(_:)))
                for button in [open, cancel] {
                    button.controlSize = .mini
                    button.font = NSFont.systemFont(ofSize: NSFont.systemFontSize(for: .mini))
                    button.identifier = NSUserInterfaceItemIdentifier(job.workshopID)
                    button.setContentHuggingPriority(.required, for: .horizontal)
                }
                let row = NSStackView(views: [label, open, cancel])
                row.spacing = 4
                waitingStack.addArrangedSubview(row)
                row.widthAnchor.constraint(equalTo: waitingStack.widthAnchor).isActive = true
            }
            if waiting.count > 8 { waitingStack.addArrangedSubview(NSTextField(labelWithString: Text.andMore(waiting.count - 8))) }
        }
        waitingHeading.isHidden = waiting.isEmpty
        waitingStack.isHidden = waiting.isEmpty
        shown = details
        guard let details else {
            for view in detailViews { view.isHidden = true }
            emptyLabel.isHidden = false
            emptyLabel.stringValue = selectionCount > 1 ? Text.workshopSelectionCount(selectionCount) : Text.workshopNoSelection
            if previewAddress != nil { pictures.release(owner: WorkshopPictureStore.detailsOwner) }
            previewAddress = nil
            return
        }
        emptyLabel.isHidden = true
        for view in detailViews { view.isHidden = false }
        set(titleLabel, details.title)
        set(authorLabel, details.author.map(Text.workshopAuthor))
        set(kindLabel, details.kindAndSize)
        tagPills.titles = details.tags
        tagPills.isHidden = details.tags.isEmpty
        set(ratingLabel, details.rating)
        set(subscribersLabel, details.subscribers)
        set(datesLabel, details.dates)
        set(statusLabel, details.statusText)
        set(requiredLabel, details.required)
        set(noteLabel, details.note)
        set(descriptionLabel, details.description)
        stepButton.title = details.stepTitle
        // 1.1.0: «Подписаться» and «Отписаться…» in the accent (the contract's one-click pair);
        // «Отменить загрузку» stays plain.
        stepButton.accented = details.step != .cancelDownload
        stepButton.symbolName = details.step == .subscribe ? "arrow.down.circle" : (details.step == .cancelDownload ? "xmark.circle" : "xmark")
        stepButton.isEnabled = !busy
        heartButton.title = Text.buttonHeart(details.isFavourite)
        heartButton.image = Look.symbol(details.isFavourite ? "heart.fill" : "heart", heartButton.title, size: 11)
        heartButton.imagePosition = .imageLeading
        heartButton.contentTintColor = details.isFavourite ? .weFavourite : nil
        // Round 3: «Просмотр (N) пресетов», «Просмотреть всё от {author} (N)», «Заблок. {author}».
        presetsButton.title = details.presetsButton ?? ""
        presetsButton.isHidden = details.presetsButton == nil
        authorButton.title = details.authorButton ?? ""
        authorButton.isHidden = details.authorButton == nil
        blockButton.title = details.blockButton ?? ""
        blockButton.isHidden = details.blockButton == nil
        // The small picture of the tile at once, the full one when it has arrived.
        let address = details.previewAddress ?? details.thumbnailAddress
        if address != previewAddress {
            previewAddress = address
            preview.image = nil
            // The full picture of the file selected before is no longer wanted.
            let owner = WorkshopPictureStore.detailsOwner
            pictures.release(owner: owner)
            if let small = details.thumbnailAddress {
                preview.image = pictures.image(small, maxPixelSize: WorkshopTileCell.thumbnailPixels, owner: owner) { [weak self] image in
                    guard let self, self.previewAddress == address, self.preview.image == nil, let image else { return }
                    self.preview.image = image
                }
            }
            if let address {
                // 1.1.0: the large preview goes first in the picture lane, not behind the thumbnails.
                let full = pictures.image(address, maxPixelSize: 900, owner: owner, purpose: .preview, priority: .interactive) { [weak self] image in
                    guard let self, self.previewAddress == address, let image else { return }
                    self.preview.image = image
                }
                if let full { preview.image = full }
            }
        }
    }

    @objc func stepPressed(_ sender: Any?) {
        guard let shown else { return }
        switch shown.step {
        case .subscribe:
            // 1.1.0: the window asks «Подписаться на оба?» first when a preset needs its base.
            if let onSubscribe { onSubscribe(shown.id) } else { onAction?(.workshopSubscribe([shown.id])) }
        case .cancelDownload: onAction?(.workshopCancelDownload(shown.id))
        case .unsubscribe: onUnsubscribe?(shown.id)
        }
    }

    @objc func openInSteam(_ sender: Any?) {
        guard let shown else { return }
        onAction?(.workshopOpenInSteam(shown.id))
    }

    @objc func copyLink(_ sender: Any?) {
        guard let shown else { return }
        onAction?(.workshopCopyLink(shown.id))
    }

    @objc func heartPressed(_ sender: Any?) {
        guard let shown else { return }
        onAction?(.workshopFavourite([shown.id], !shown.isFavourite))
    }

    @objc func presetsPressed(_ sender: Any?) {
        guard let shown, let base = shown.presetsOf else { return }
        onAction?(.workshopShowPresets(id: base, title: shown.title))
    }

    @objc func authorPressed(_ sender: Any?) {
        guard let shown, let author = shown.authorID else { return }
        onAction?(.workshopShowAuthor(steamID: author, name: shown.authorName ?? author))
    }

    @objc func blockPressed(_ sender: Any?) {
        guard let shown, let author = shown.authorID else { return }
        onAction?(shown.authorBlocked ? .unblockAuthor(author) : .blockAuthor(steamID: author, name: shown.authorName ?? author))
    }

    @objc func openWaiting(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue else { return }
        onAction?(.workshopOpenInSteam(id))
    }

    @objc func cancelWaiting(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue else { return }
        onAction?(.workshopCancelDownload(id))
    }
}

/// The tab itself.
@MainActor
final class WorkshopGridPanel: NSView, NSCollectionViewDataSource, NSCollectionViewDelegate, NSCollectionViewDelegateFlowLayout {
    let searchField = NSSearchField()
    let exactCheckbox = NSButton(checkboxWithTitle: Text.workshopExactPhrase, target: nil, action: nil)
    let filtersButton = NSButton(title: Text.workshopFiltersButton(filtered: false), target: nil, action: nil)
    let sortPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    let countLabel = NSTextField(labelWithString: "")
    let spinner = NSProgressIndicator()

    let filterScroll = ThinScrollView()
    private let filterDocument = FlippedView()
    private let filterStack = NSStackView()
    let resetButton = NSButton(title: Text.workshopResetFilters, target: nil, action: nil)
    /// The boxes of the filter panel by "group|tag".
    private(set) var boxes: [String: NSButton] = [:]
    private var filterSignature: [String] = ["?"]
    private var allNoneTags: [Int: (group: String, tags: [String])] = [:]

    let scrollView = ThinScrollView()
    let collectionView = GridCollectionView()
    let pictures = WorkshopPictureStore()
    let emptyLabel = NSTextField(wrappingLabelWithString: "")
    /// «Перезагрузка» or «Показать страницы Steam здесь», by what went wrong.
    let failureButton = NSButton(title: Text.buttonWorkshopReload, target: nil, action: nil)
    let notesLabel = NSTextField(wrappingLabelWithString: "")
    let pager = PagerRow(frame: .zero)
    let details = WorkshopDetailsPanel(frame: .zero)
    // Round 3: the banner of a related view with its close cross, the order of an author's files,
    // «Загрузить все» of a collection, and the stub tile of the blocked authors' files.
    let bannerLabel = NSTextField(labelWithString: "")
    let bannerClose = NSButton(title: "✕", target: nil, action: nil)
    let authorSortPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    let downloadAllButton = NSButton(title: RelatedTexts.downloadAll, target: nil, action: nil)
    let bannerRow = NSStackView()
    let blockedStubButton = NSButton(title: "", target: nil, action: nil)
    /// 1.1.0: «Показать или скрыть подробности» at the right end of the top row.
    let detailsToggle = NSButton(title: Text.detailsToggleTip, target: nil, action: nil)
    /// What the panels show now (the window animates a change).
    private(set) var leftShown = true
    private(set) var rightShown = true
    /// The duration of a panel's animation (0: none; the self-test and «Уменьшение движения»).
    var panelAnimation: TimeInterval = 0.2
    var onHover: ((String) -> Void)?

    private(set) var tiles: [WorkshopTile] = []
    private var rendering = false
    private var failure: WorkshopFailure?

    var onAction: ((AppModel.Action) -> Void)?
    /// «…» of the pager asks for a number; the window asks (the self-test answers).
    var askPage: ((@escaping @MainActor (String?) -> Void) -> Void)?
    var onUnsubscribe: ((String) -> Void)?
    var onSubscribe: ((String) -> Void)?
    /// A double click on a tile whose files are here: show it and close.
    var onApplyInstalled: ((String) -> Void)?
    var menuProvider: ((WorkshopTile, [WorkshopTile]) -> NSMenu?)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        build()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { return nil }

    // MARK: - Layout

    private func build() {
        translatesAutoresizingMaskIntoConstraints = false
        searchField.placeholderString = Text.workshopSearchPlaceholder
        searchField.sendsSearchStringImmediately = true
        searchField.sendsWholeSearchString = false
        searchField.target = self
        searchField.action = #selector(searchChanged(_:))
        searchField.widthAnchor.constraint(equalToConstant: 240).isActive = true
        exactCheckbox.target = self
        exactCheckbox.action = #selector(exactChanged(_:))
        exactCheckbox.isHidden = true
        filtersButton.target = self
        filtersButton.action = #selector(toggleFilters(_:))
        sortPopup.target = self
        sortPopup.action = #selector(sortChanged(_:))
        sortPopup.autoenablesItems = false
        for entry in WorkshopSort.menu {
            sortPopup.addItem(withTitle: Text.workshopSortEntry(entry))
            sortPopup.lastItem?.representedObject = entry.name
            sortPopup.lastItem?.isEnabled = entry.sort != nil
            if entry.sort == nil { sortPopup.lastItem?.toolTip = Text.workshopSortSteamOnly(entry.title) }
        }
        countLabel.textColor = .secondaryLabelColor
        countLabel.lineBreakMode = .byTruncatingTail
        countLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        countLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        detailsToggle.target = self
        detailsToggle.action = #selector(toggleDetails(_:))
        detailsToggle.bezelStyle = .rounded
        detailsToggle.setSymbol("sidebar.right", only: true)
        detailsToggle.toolTip = Text.detailsToggleTip
        detailsToggle.setContentHuggingPriority(.required, for: .horizontal)
        let topSpacer = NSView()
        topSpacer.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        topSpacer.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        let top = NSStackView(views: [searchField, exactCheckbox, filtersButton, sortPopup, spinner, countLabel, topSpacer, detailsToggle])
        top.orientation = .horizontal
        top.spacing = 10
        top.translatesAutoresizingMaskIntoConstraints = false
        // Round 3: the banner of a related view.
        bannerLabel.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        bannerLabel.lineBreakMode = .byTruncatingTail
        bannerLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        bannerClose.bezelStyle = .inline
        bannerClose.toolTip = Text.relatedCloseTip
        bannerClose.target = self
        bannerClose.action = #selector(closeRelated(_:))
        for sort in AuthorFilesSort.allCases {
            authorSortPopup.addItem(withTitle: sort.title)
            authorSortPopup.lastItem?.representedObject = sort.rawValue
        }
        authorSortPopup.target = self
        authorSortPopup.action = #selector(authorSortChanged(_:))
        downloadAllButton.target = self
        downloadAllButton.action = #selector(downloadAll(_:))
        let sortLabel = NSTextField(labelWithString: Text.relatedSortLabel)
        sortLabel.textColor = .secondaryLabelColor
        let bannerSpacer = NSView()
        bannerSpacer.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        for view in [bannerClose, bannerLabel, bannerSpacer, sortLabel, authorSortPopup, downloadAllButton] as [NSView] { bannerRow.addArrangedSubview(view) }
        bannerRow.orientation = .horizontal
        bannerRow.spacing = 8
        bannerRow.translatesAutoresizingMaskIntoConstraints = false
        bannerRow.isHidden = true
        blockedStubButton.target = self
        blockedStubButton.action = #selector(blockedStubPressed(_:))
        blockedStubButton.bezelStyle = .inline
        blockedStubButton.translatesAutoresizingMaskIntoConstraints = false
        blockedStubButton.isHidden = true

        resetButton.target = self
        resetButton.action = #selector(resetFilters(_:))
        resetButton.controlSize = .small
        resetButton.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        filterStack.orientation = .vertical
        filterStack.alignment = .leading
        filterStack.spacing = 3
        filterStack.translatesAutoresizingMaskIntoConstraints = false
        filterDocument.translatesAutoresizingMaskIntoConstraints = false
        filterDocument.addSubview(filterStack)
        filterScroll.documentView = filterDocument
        filterScroll.hasVerticalScroller = true
        filterScroll.borderType = .bezelBorder
        filterScroll.capped = true
        filterScroll.translatesAutoresizingMaskIntoConstraints = false

        // 1.1.1 touch-up: the tiles almost touch and fill the row (`FillingGrid`).
        let layout = FillingFlowLayout()
        layout.itemSize = WorkshopTileCell.cellSize
        collectionView.collectionViewLayout = layout
        collectionView.register(WorkshopTileCell.self, forItemWithIdentifier: WorkshopTileCell.identifier)
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.isSelectable = true
        collectionView.allowsMultipleSelection = true
        collectionView.allowsEmptySelection = true
        collectionView.backgroundColors = [.clear]
        collectionView.onDoubleClick = { [weak self] indexPath in self?.doubleClicked(at: indexPath.item) }
        collectionView.menuProvider = { [weak self] indexPath in
            guard let self, indexPath.item < self.tiles.count else { return nil }
            return self.menuProvider?(self.tiles[indexPath.item], self.selectedTiles)
        }
        scrollView.documentView = collectionView
        // 1.1.1 touch-up: the tiles fill the row again whenever the width changes.
        scrollView.contentView.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(gridResized(_:)), name: NSView.frameDidChangeNotification,
                                               object: scrollView.contentView)
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .bezelBorder
        scrollView.drawsBackground = true
        scrollView.backgroundColor = .textBackgroundColor
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        emptyLabel.alignment = .center
        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        failureButton.target = self
        failureButton.action = #selector(failurePressed(_:))
        failureButton.translatesAutoresizingMaskIntoConstraints = false
        failureButton.isHidden = true
        notesLabel.font = NSFont.systemFont(ofSize: 11)
        notesLabel.textColor = .systemOrange
        notesLabel.isHidden = true
        notesLabel.translatesAutoresizingMaskIntoConstraints = false
        pager.onPage = { [weak self] page in self?.onAction?(.workshopPage(page)) }
        pager.onGap = { [weak self] in self?.gapPressed(nil) }
        details.onAction = { [weak self] action in self?.onAction?(action) }
        details.onUnsubscribe = { [weak self] id in self?.onUnsubscribe?(id) }
        details.onSubscribe = { [weak self] id in
            guard let self else { return }
            if let onSubscribe = self.onSubscribe { onSubscribe(id) } else { self.onAction?(.workshopSubscribe([id])) }
        }

        for view in [top, bannerRow, filterScroll, scrollView, emptyLabel, failureButton, notesLabel, blockedStubButton, pager, details] as [NSView] { addSubview(view) }
        filterWidth = filterScroll.widthAnchor.constraint(equalToConstant: 216)
        bannerHeight = bannerRow.heightAnchor.constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([
            top.topAnchor.constraint(equalTo: topAnchor),
            top.leadingAnchor.constraint(equalTo: leadingAnchor),
            top.trailingAnchor.constraint(equalTo: trailingAnchor),
            bannerRow.topAnchor.constraint(equalTo: top.bottomAnchor, constant: 6),
            bannerRow.leadingAnchor.constraint(equalTo: scrollView.leadingAnchor),
            bannerRow.trailingAnchor.constraint(equalTo: scrollView.trailingAnchor),
            bannerHeight,
            blockedStubButton.topAnchor.constraint(equalTo: notesLabel.bottomAnchor, constant: 2),
            blockedStubButton.leadingAnchor.constraint(equalTo: scrollView.leadingAnchor),
            filterScroll.topAnchor.constraint(equalTo: top.bottomAnchor, constant: 8),
            filterScroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            filterScroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            filterWidth,
            filterDocument.widthAnchor.constraint(equalToConstant: 198),
            filterStack.topAnchor.constraint(equalTo: filterDocument.topAnchor, constant: 8),
            filterStack.leadingAnchor.constraint(equalTo: filterDocument.leadingAnchor, constant: 8),
            filterStack.trailingAnchor.constraint(lessThanOrEqualTo: filterDocument.trailingAnchor, constant: -4),
            filterStack.bottomAnchor.constraint(equalTo: filterDocument.bottomAnchor, constant: -8),
            details.topAnchor.constraint(equalTo: top.bottomAnchor, constant: 8),
            details.trailingAnchor.constraint(equalTo: trailingAnchor),
            details.bottomAnchor.constraint(equalTo: bottomAnchor),
            scrollView.topAnchor.constraint(equalTo: bannerRow.bottomAnchor, constant: 8),
            scrollView.leadingAnchor.constraint(equalTo: filterScroll.trailingAnchor, constant: 8),
            scrollView.trailingAnchor.constraint(equalTo: details.leadingAnchor, constant: -8),
            notesLabel.topAnchor.constraint(equalTo: scrollView.bottomAnchor, constant: 4),
            notesLabel.leadingAnchor.constraint(equalTo: scrollView.leadingAnchor),
            notesLabel.trailingAnchor.constraint(equalTo: scrollView.trailingAnchor),
            pager.topAnchor.constraint(equalTo: notesLabel.bottomAnchor, constant: 4),
            pager.centerXAnchor.constraint(equalTo: scrollView.centerXAnchor),
            pager.widthAnchor.constraint(equalTo: scrollView.widthAnchor),
            pager.bottomAnchor.constraint(equalTo: bottomAnchor),
            pager.heightAnchor.constraint(equalToConstant: 28),
            emptyLabel.centerXAnchor.constraint(equalTo: scrollView.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: scrollView.centerYAnchor, constant: -16),
            emptyLabel.widthAnchor.constraint(lessThanOrEqualTo: scrollView.widthAnchor, constant: -40),
            failureButton.centerXAnchor.constraint(equalTo: scrollView.centerXAnchor),
            failureButton.topAnchor.constraint(equalTo: emptyLabel.bottomAnchor, constant: 10),
        ])
    }

    private var filterWidth = NSLayoutConstraint()
    private var bannerHeight = NSLayoutConstraint()

    // MARK: - Drawing the model

    var selectedTiles: [WorkshopTile] {
        collectionView.selectionIndexPaths.map(\.item).sorted().filter { $0 < tiles.count }.map { tiles[$0] }
    }

    func update(model: AppModel) {
        rendering = true
        defer { rendering = false }
        let state = model.workshop
        pictures.catalog = model.library.catalog
        if searchField.stringValue != state.searchText, window?.firstResponder !== searchField.currentEditor() || searchField.currentEditor() == nil {
            searchField.stringValue = state.searchText
        }
        exactCheckbox.isHidden = !state.offersExactPhrase
        exactCheckbox.state = state.exactPhrase ? .on : .off
        let panel = model.workshopFilterPanel
        filtersButton.title = Text.workshopFiltersButton(filtered: panel.isFiltered)
        filtersButton.toolTip = Text.filtersButtonTip(filtering: panel.isFiltered)
        setPanels(left: state.filterPanelShown, right: model.panelShown(.workshopRight))
        // No counts on the button (1.1.1 touch-up): a filter in force fills its picture and tints it.
        filtersButton.contentTintColor = (state.filterPanelShown || panel.isFiltered) ? Palette.accent : nil
        filtersButton.image = Look.filtersImage(filtering: panel.isFiltered)
        detailsToggle.contentTintColor = rightShown ? Palette.accent : nil
        renderFilters(panel)
        let sortName = state.filter.sort.rawValue
        if let index = sortPopup.itemArray.firstIndex(where: { $0.representedObject as? String == sortName }), sortPopup.indexOfSelectedItem != index {
            sortPopup.selectItem(at: index)
        }
        if state.loading { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
        countLabel.stringValue = state.shownPaging.map { Text.workshopCount($0.totalCount, page: $0.page, pages: max(1, $0.totalPages)) } ?? ""
        // Round 3: the banner of a related view, with its close cross.
        if let related = state.related {
            bannerRow.isHidden = false
            bannerHeight.constant = 24
            bannerLabel.stringValue = related.banner
            bannerLabel.toolTip = related.banner
            authorSortPopup.isHidden = related.authorSort == nil
            authorSortPopup.superview?.arrangedSubviewsHidden(label: Text.relatedSortLabel, hidden: related.authorSort == nil)
            if let sort = related.authorSort, let index = authorSortPopup.itemArray.firstIndex(where: { $0.representedObject as? String == sort.rawValue }) {
                authorSortPopup.selectItem(at: index)
            }
            downloadAllButton.isHidden = !related.isCollection
            downloadAllButton.isEnabled = state.collection?.items.isEmpty == false && !model.isBusy
        } else {
            bannerRow.isHidden = true
            bannerHeight.constant = 0
        }
        blockedStubButton.title = state.blockedStub ?? (state.showBlocked && !state.blockedTiles.isEmpty ? Text.showBlockedHide : "")
        blockedStubButton.isHidden = state.blockedTiles.isEmpty

        setTiles(state.drawnTiles, selection: state.selection)
        failure = state.failure
        let empty = state.emptyText
        emptyLabel.stringValue = empty ?? ""
        emptyLabel.isHidden = empty == nil
        emptyLabel.textColor = state.failure == nil ? .secondaryLabelColor : .systemRed
        switch state.failure {
        case .formatChanged?:
            failureButton.title = Text.buttonShowSteamPages
            failureButton.isHidden = false
        case .unavailable?, .other?:
            failureButton.title = Text.buttonWorkshopReload
            failureButton.isHidden = false
        case nil:
            failureButton.isHidden = true
        }
        let notes = state.notes
        notesLabel.stringValue = notes.joined(separator: "\n")
        notesLabel.isHidden = notes.isEmpty
        renderPager(current: state.shownPaging?.page ?? state.page, total: state.shownPaging?.totalPages ?? 0)
        details.update(details: model.workshopDetailsView, selectionCount: state.selection.count, waiting: model.waitingForSubscription, busy: model.isBusy,
                       pictures: pictures)
    }

    private func setTiles(_ newTiles: [WorkshopTile], selection: [String]) {
        if newTiles != tiles {
            let sameOrder = newTiles.map(\.id) == tiles.map(\.id)
            tiles = newTiles
            // Another page (or another query): the thumbnails of the tiles that left are no
            // longer fetched, and what failed is asked again.
            if !sameOrder {
                let addresses = newTiles.compactMap { $0.item.thumbnailURL }
                pictures.pageChanged(keeping: addresses, maxPixelSize: WorkshopTileCell.thumbnailPixels)
                // 1.1.0: after the cells on screen have asked theirs, every other thumbnail of the
                // page at prefetch priority; when all are in, the next page may be asked ahead.
                if !addresses.isEmpty {
                    DispatchQueue.main.async { [weak self] in
                        MainActor.assumeIsolated {
                            guard let self, self.tiles.map(\.id) == newTiles.map(\.id) else { return }
                            self.pictures.loadPage(addresses, maxPixelSize: WorkshopTileCell.thumbnailPixels)
                        }
                    }
                }
            }
            if sameOrder {
                for indexPath in collectionView.indexPathsForVisibleItems() {
                    guard indexPath.item < tiles.count, let cell = collectionView.item(at: indexPath) as? WorkshopTileCell else { continue }
                    cell.configure(tiles[indexPath.item], pictures: pictures)
                }
            } else {
                collectionView.reloadData()
            }
        }
        let wanted = Set(tiles.indices.filter { selection.contains(tiles[$0].id) }.map { IndexPath(item: $0, section: 0) })
        if collectionView.selectionIndexPaths != wanted {
            collectionView.deselectAll(nil)
            if !wanted.isEmpty { collectionView.selectItems(at: wanted, scrollPosition: []) }
        }
    }

    private func renderFilters(_ panel: WorkshopFilterPanel) {
        let signature = panel.sections.flatMap { [$0.group.rawValue, $0.subtitle ?? ""] + $0.boxes.map(\.tag) }
        if signature != filterSignature {
            filterSignature = signature
            boxes = [:]
            allNoneTags = [:]
            for view in filterStack.arrangedSubviews {
                filterStack.removeArrangedSubview(view)
                view.removeFromSuperview()
            }
            filterStack.addArrangedSubview(resetButton)
            var lastTitle = ""
            for (index, section) in panel.sections.enumerated() {
                if section.title != lastTitle {
                    lastTitle = section.title
                    let heading = NSTextField(labelWithString: section.title)
                    heading.font = NSFont.systemFont(ofSize: 12, weight: .bold)
                    filterStack.addArrangedSubview(heading)
                    filterStack.setCustomSpacing(8, after: filterStack.arrangedSubviews[filterStack.arrangedSubviews.count - 2])
                }
                if section.hasAllNone {
                    let all = NSButton(title: Text.workshopFilterAll, target: self, action: #selector(allPressed(_:)))
                    let none = NSButton(title: Text.workshopFilterNone, target: self, action: #selector(nonePressed(_:)))
                    for button in [all, none] {
                        button.controlSize = .mini
                        button.font = NSFont.systemFont(ofSize: NSFont.systemFontSize(for: .mini))
                        button.tag = index
                    }
                    if let subtitle = section.subtitle {
                        let label = NSTextField(labelWithString: subtitle)
                        label.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
                        label.textColor = .secondaryLabelColor
                        label.lineBreakMode = .byTruncatingTail
                        filterStack.addArrangedSubview(label)
                    }
                    let row = NSStackView(views: [all, none])
                    row.spacing = 4
                    filterStack.addArrangedSubview(row)
                    allNoneTags[index] = (section.group.rawValue, section.boxes.map(\.tag))
                }
                for box in section.boxes {
                    let key = "\(section.group.rawValue)|\(box.tag)"
                    let button = NSButton(checkboxWithTitle: box.title, target: self, action: #selector(boxChanged(_:)))
                    button.controlSize = .small
                    button.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
                    button.identifier = NSUserInterfaceItemIdentifier(key)
                    button.lineBreakMode = .byTruncatingTail
                    boxes[key] = button
                    filterStack.addArrangedSubview(button)
                }
            }
        }
        for section in panel.sections {
            for box in section.boxes {
                boxes["\(section.group.rawValue)|\(box.tag)"]?.state = box.on ? .on : .off
            }
        }
    }

    private var shownPage = 0
    private func renderPager(current: Int, total: Int) {
        pager.update(current: current, total: total)
        // 1.1.1 touch-up: another page starts at its top.
        if current != shownPage {
            shownPage = current
            scrollView.contentView.scroll(to: .zero)
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }
    }

    private var gridLaidOutWidth: CGFloat = 0
    @objc private func gridResized(_ notification: Notification) {
        let width = scrollView.contentView.bounds.width
        guard abs(width - gridLaidOutWidth) > 0.5 else { return }
        gridLaidOutWidth = width
        collectionView.collectionViewLayout?.invalidateLayout()
    }

    /// The tile's size, stretched to fill the row (`FillingGrid`).
    func collectionView(_ collectionView: NSCollectionView, layout collectionViewLayout: NSCollectionViewLayout, sizeForItemAt indexPath: IndexPath) -> NSSize {
        FillingGrid.size(base: WorkshopTileCell.cellSize, width: FillingGrid.width(of: collectionView))
    }

    /// The buttons of the pager, by what they show (for the self-test).
    var pagerTitles: [String] { pager.titles }

    // MARK: - Controls

    @objc func searchChanged(_ sender: Any?) {
        guard !rendering else { return }
        // At most 40 characters, as the search box of Wallpaper Engine.
        if searchField.stringValue.count > WorkshopQuery.maximumSearchCharacters {
            searchField.stringValue = String(searchField.stringValue.prefix(WorkshopQuery.maximumSearchCharacters))
        }
        onAction?(.workshopSearch(searchField.stringValue))
    }

    @objc func exactChanged(_ sender: Any?) {
        guard !rendering else { return }
        onAction?(.workshopExactPhrase(exactCheckbox.state == .on))
    }

    @objc func toggleFilters(_ sender: Any?) { onAction?(.workshopToggleFilterPanel) }
    @objc func toggleDetails(_ sender: Any?) { onAction?(.togglePanel(PanelKey.workshopRight.rawValue)) }

    /// Shows or hides the two side panels; a change is animated (`panelAnimation`), and the grid's
    /// layout is computed again once, at its end.
    func setPanels(left: Bool, right: Bool) {
        guard left != leftShown || right != rightShown else { return }
        let changedLeft = left != leftShown, changedRight = right != rightShown
        leftShown = left
        rightShown = right
        if changedLeft, left { filterScroll.isHidden = false }
        if changedRight, right { details.isHidden = false }
        let finish: @MainActor () -> Void = { [weak self] in
            guard let self else { return }
            self.filterScroll.isHidden = !self.leftShown
            self.details.isHidden = !self.rightShown
            self.collectionView.collectionViewLayout?.invalidateLayout()
        }
        guard panelAnimation > 0, window != nil else {
            filterWidth.constant = left ? CGFloat(PanelKey.workshopLeft.width) : 0
            details.widthConstraint.constant = right ? CGFloat(PanelKey.workshopRight.width) : 0
            filterScroll.alphaValue = left ? 1 : 0
            details.alphaValue = right ? 1 : 0
            finish()
            return
        }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = panelAnimation
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            context.allowsImplicitAnimation = true
            if changedLeft {
                filterWidth.animator().constant = left ? CGFloat(PanelKey.workshopLeft.width) : 0
                filterScroll.animator().alphaValue = left ? 1 : 0
            }
            if changedRight {
                details.widthConstraint.animator().constant = right ? CGFloat(PanelKey.workshopRight.width) : 0
                details.animator().alphaValue = right ? 1 : 0
            }
            layoutSubtreeIfNeeded()
        }, completionHandler: { MainActor.assumeIsolated { finish() } })
    }
    @objc func resetFilters(_ sender: Any?) { onAction?(.workshopResetFilters) }

    @objc func sortChanged(_ sender: Any?) {
        guard !rendering, let name = sortPopup.selectedItem?.representedObject as? String else { return }
        onAction?(.workshopSort(name))
    }

    @objc func boxChanged(_ sender: NSButton) {
        guard !rendering, let key = sender.identifier?.rawValue, let bar = key.firstIndex(of: "|") else { return }
        onAction?(.workshopFilterBox(group: String(key[..<bar]), tag: String(key[key.index(after: bar)...]), on: sender.state == .on))
    }

    @objc func allPressed(_ sender: NSButton) {
        guard let part = allNoneTags[sender.tag] else { return }
        onAction?(.workshopFilterAll(group: part.group, tags: part.tags, on: true))
    }

    @objc func nonePressed(_ sender: NSButton) {
        guard let part = allNoneTags[sender.tag] else { return }
        onAction?(.workshopFilterAll(group: part.group, tags: part.tags, on: false))
    }

    @objc func gapPressed(_ sender: Any?) {
        askPage? { [weak self] typed in
            guard let self, let typed else { return }
            let total = self.pager.total
            guard let page = WorkshopPager.page(typed: typed, total: total) else { return }
            self.onAction?(.workshopPage(page))
        }
    }

    @objc func failurePressed(_ sender: Any?) {
        if case .formatChanged? = failure {
            onAction?(.workshopShowSteamPages(true))
        } else {
            pictures.forgetFailures()
            onAction?(.workshopReload)
        }
    }

    @objc func closeRelated(_ sender: Any?) { onAction?(.workshopCloseRelated) }
    @objc func downloadAll(_ sender: Any?) { onAction?(.workshopDownloadAll) }
    @objc func blockedStubPressed(_ sender: Any?) { onAction?(.workshopShowBlocked(blockedStubButton.title != Text.showBlockedHide)) }

    @objc func authorSortChanged(_ sender: Any?) {
        guard !rendering, let raw = authorSortPopup.selectedItem?.representedObject as? String else { return }
        onAction?(.workshopAuthorSort(raw))
    }

    private func doubleClicked(at index: Int) {
        guard index < tiles.count else { return }
        let tile = tiles[index]
        // Round 3: a collection (of «Больше» of the row «Коллекции») opens as a grid.
        if tile.item.isCollection {
            onAction?(.workshopShowCollection(id: tile.id, title: tile.item.title))
            return
        }
        if tile.mark.installed {
            onApplyInstalled?(tile.id)
        } else if tile.step == .subscribe {
            if let onSubscribe { onSubscribe(tile.id) } else { onAction?(.workshopSubscribe([tile.id])) }
        }
    }

    /// Selects tiles as clicks would (the self-test; no synthetic event is posted).
    func select(ids: [String]) {
        let wanted = Set(tiles.indices.filter { ids.contains(tiles[$0].id) }.map { IndexPath(item: $0, section: 0) })
        collectionView.deselectAll(nil)
        if !wanted.isEmpty { collectionView.selectItems(at: wanted, scrollPosition: []) }
        selectionChanged()
    }

    /// What a double click on the tile of this file does.
    func activate(id: String) {
        guard let index = tiles.firstIndex(where: { $0.id == id }) else { return }
        doubleClicked(at: index)
    }

    private func selectionChanged() {
        guard !rendering else { return }
        onAction?(.workshopSelect(selectedTiles.map(\.id)))
    }

    // MARK: - The collection view

    func numberOfSections(in collectionView: NSCollectionView) -> Int { 1 }

    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int { tiles.count }

    func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let made = collectionView.makeItem(withIdentifier: WorkshopTileCell.identifier, for: indexPath)
        if let cell = made as? WorkshopTileCell, indexPath.item < tiles.count {
            cell.onHover = { [weak self] id in self?.onHover?(id) }
            cell.configure(tiles[indexPath.item], pictures: pictures)
        }
        return made
    }

    func collectionView(_ collectionView: NSCollectionView, didSelectItemsAt indexPaths: Set<IndexPath>) { selectionChanged() }
    func collectionView(_ collectionView: NSCollectionView, didDeselectItemsAt indexPaths: Set<IndexPath>) { selectionChanged() }
}


extension NSView {
    /// Hides the label of a row of a stack view that stands before a control (the «Сортировка:»
    /// of the banner, which only an author's files have).
    func arrangedSubviewsHidden(label: String, hidden: Bool) {
        guard let stack = self as? NSStackView else { return }
        for case let field as NSTextField in stack.arrangedSubviews where field.stringValue == label { field.isHidden = hidden }
    }
}
