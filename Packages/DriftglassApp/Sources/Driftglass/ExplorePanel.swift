import AppKit
import DriftglassCore
import LibraryKit

// Increment 11, round 3: the tab «Рекомендации» (Wallpaper Engine's Discover). Rows of tiles from
// public browse queries, each with ★ (follow), 👍, 👎, 🗑 for his own rows and «Больше»; «Все» /
// «Подписки» and «+» above them; the details of the selected tile on the right (the panel of
// «Мастерская»). A row is asked of Steam when it comes into view, never before.

/// One tile of a row: the picture and the title.
@MainActor
final class ExploreTileButton: NSButton {
    let rowID: String
    let tileID: String
    let thumbnail = ThumbnailView()
    let caption = NSTextField(labelWithString: "")
    static let size = NSSize(width: 168, height: 128)
    /// 1.1.1 touch-up (the owner's word): no tip on a tile; kept, unseen, for what reads it.
    private(set) var infoText = ""

    init(rowID: String, tile: WorkshopTile) {
        self.rowID = rowID
        tileID = tile.id
        super.init(frame: NSRect(origin: .zero, size: Self.size))
        title = ""
        bezelStyle = .shadowlessSquare
        setButtonType(.pushOnPushOff)
        isBordered = true
        translatesAutoresizingMaskIntoConstraints = false
        for view in [thumbnail, caption] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        caption.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        caption.lineBreakMode = .byTruncatingTail
        let shown = DisplayText.clean(tile.item.title)
        caption.stringValue = shown.isEmpty ? Text.untitledWorkshopItem(tile.id) : shown
        infoText = WorkshopTileCell.tip(tile)
        toolTip = nil
        thumbnail.placeholder = Text.kindName(tile.item.kind ?? "")
        thumbnail.overlay = tile.errorText ?? tile.jobText
        thumbnail.overlayIsError = tile.errorText != nil
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: Self.size.width),
            heightAnchor.constraint(equalToConstant: Self.size.height),
            thumbnail.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            thumbnail.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            thumbnail.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            thumbnail.heightAnchor.constraint(equalToConstant: 92),
            caption.topAnchor.constraint(equalTo: thumbnail.bottomAnchor, constant: 4),
            caption.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            caption.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { return nil }
}

/// One row: its title, its buttons and its tiles.
@MainActor
final class ExploreRowStrip: NSView {
    let rowID: String
    let titleLabel = NSTextField(labelWithString: "")
    let followButton = NSButton(title: "☆", target: nil, action: nil)
    let likeButton = NSButton(title: "👍", target: nil, action: nil)
    let dislikeButton = NSButton(title: "👎", target: nil, action: nil)
    let removeButton = NSButton(title: "🗑", target: nil, action: nil)
    let moreButton = NSButton(title: Text.exploreMore, target: nil, action: nil)
    let stateLabel = NSTextField(labelWithString: "")
    let tilesScroll = HorizontalRowScrollView()
    let tilesStack = NSStackView()
    private(set) var tileButtons: [ExploreTileButton] = []
    private var tileSignature: [String] = ["?"]
    var onAction: ((AppModel.Action) -> Void)?
    var menuProvider: ((String, String) -> NSMenu?)?

    init(rowID: String) {
        self.rowID = rowID
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = NSFont.systemFont(ofSize: 14, weight: .bold)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        stateLabel.textColor = .secondaryLabelColor
        stateLabel.font = NSFont.systemFont(ofSize: 11)
        followButton.toolTip = Text.exploreFollowTip
        likeButton.toolTip = Text.exploreLikeTip
        dislikeButton.toolTip = Text.exploreDislikeTip
        removeButton.toolTip = Text.exploreRemoveTip
        for (button, action) in [(followButton, #selector(followPressed(_:))), (likeButton, #selector(likePressed(_:))),
                                 (dislikeButton, #selector(dislikePressed(_:))), (removeButton, #selector(removePressed(_:))),
                                 (moreButton, #selector(morePressed(_:)))] {
            button.target = self
            button.action = action
            button.bezelStyle = .inline
            button.controlSize = .small
        }
        likeButton.setButtonType(.pushOnPushOff)
        dislikeButton.setButtonType(.pushOnPushOff)
        let spacer = NSView()
        spacer.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        let header = NSStackView(views: [titleLabel, followButton, likeButton, dislikeButton, removeButton, stateLabel, spacer, moreButton])
        header.orientation = .horizontal
        header.spacing = 6
        header.translatesAutoresizingMaskIntoConstraints = false
        tilesStack.orientation = .horizontal
        tilesStack.spacing = 8
        tilesStack.translatesAutoresizingMaskIntoConstraints = false
        let document = NSView()
        document.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(tilesStack)
        tilesScroll.documentView = document
        tilesScroll.hasHorizontalScroller = true
        tilesScroll.drawsBackground = false
        tilesScroll.translatesAutoresizingMaskIntoConstraints = false
        addSubview(header)
        addSubview(tilesScroll)
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: topAnchor),
            header.leadingAnchor.constraint(equalTo: leadingAnchor),
            header.trailingAnchor.constraint(equalTo: trailingAnchor),
            tilesScroll.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 6),
            tilesScroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            tilesScroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            tilesScroll.heightAnchor.constraint(equalToConstant: ExploreTileButton.size.height + 18),
            tilesScroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            document.topAnchor.constraint(equalTo: tilesScroll.contentView.topAnchor),
            document.leadingAnchor.constraint(equalTo: tilesScroll.contentView.leadingAnchor),
            document.heightAnchor.constraint(equalToConstant: ExploreTileButton.size.height + 4),
            tilesStack.topAnchor.constraint(equalTo: document.topAnchor, constant: 2),
            tilesStack.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            tilesStack.trailingAnchor.constraint(equalTo: document.trailingAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { return nil }

    private(set) var row: ExploreRowView?

    func update(_ view: ExploreRowView, selectedID: String?, pictures: WorkshopPictureStore, busy: Bool) {
        row = view
        titleLabel.stringValue = view.row.title
        titleLabel.textColor = view.row.dimmed ? .tertiaryLabelColor : .labelColor
        alphaValue = view.row.dimmed ? 0.6 : 1
        followButton.title = view.row.followed ? "★" : "☆"
        followButton.toolTip = view.row.followed ? Text.exploreUnfollowTip : Text.exploreFollowTip
        likeButton.state = view.row.rating == .like ? .on : .off
        dislikeButton.state = view.row.rating == .dislike ? .on : .off
        removeButton.isHidden = !view.row.isCustom
        moreButton.isHidden = view.row.moreQuery == nil && view.row.authorID == nil && view.row.collectionID == nil
        var state: String?
        if view.loading { state = Text.exploreRowLoading } else if let failure = view.failure { state = failure } else if !view.asked { state = Text.exploreRowWaiting }
        if view.hiddenByBlock > 0, state == nil { state = Text.exploreBlockedNote(count: view.hiddenByBlock) }
        stateLabel.stringValue = state ?? ""
        stateLabel.textColor = view.failure == nil ? .secondaryLabelColor : .systemRed
        let signature = view.tiles.map { $0.id + "|" + ($0.jobText ?? "") + ($0.errorText ?? "") }
        if signature != tileSignature {
            tileSignature = signature
            for button in tileButtons {
                pictures.release(owner: AnyHashable(ObjectIdentifier(button)))
                tilesStack.removeArrangedSubview(button)
                button.removeFromSuperview()
            }
            tileButtons = view.tiles.map { tile in
                let button = ExploreTileButton(rowID: rowID, tile: tile)
                button.target = self
                button.action = #selector(tilePressed(_:))
                if let address = tile.item.thumbnailURL {
                    button.thumbnail.image = pictures.image(address, maxPixelSize: WorkshopTileCell.thumbnailPixels, owner: AnyHashable(ObjectIdentifier(button))) {
                        [weak button] image in button?.thumbnail.image = image
                    }
                }
                tilesStack.addArrangedSubview(button)
                return button
            }
        }
        for button in tileButtons { button.state = button.tileID == selectedID ? .on : .off }
        for button in [followButton, likeButton, dislikeButton, removeButton] { button.isEnabled = !busy }
    }

    @objc func followPressed(_ sender: Any?) { onAction?(.exploreFollow(rowID, !(row?.row.followed ?? false))) }
    @objc func likePressed(_ sender: Any?) { onAction?(.exploreRate(rowID, row?.row.rating == .like ? "none" : "like")) }
    @objc func dislikePressed(_ sender: Any?) { onAction?(.exploreRate(rowID, row?.row.rating == .dislike ? "none" : "dislike")) }
    @objc func removePressed(_ sender: Any?) { onAction?(.exploreRemoveRow(rowID)) }
    @objc func morePressed(_ sender: Any?) { onAction?(.exploreMore(rowID)) }
    @objc func tilePressed(_ sender: ExploreTileButton) { onAction?(.exploreSelect(rowID: rowID, id: sender.tileID)) }

    override func menu(for event: NSEvent) -> NSMenu? {
        let point = convert(event.locationInWindow, from: nil)
        guard let button = tileButtons.first(where: { $0.convert($0.bounds, to: self).contains(point) }) else { return super.menu(for: event) }
        return menuProvider?(rowID, button.tileID)
    }
}

/// The tab itself.
@MainActor
final class ExplorePanel: NSView {
    let scopeControl = NSSegmentedControl(labels: [Text.exploreAll, Text.exploreFollowedOnly], trackingMode: .selectOne, target: nil, action: nil)
    let addButton = NSButton(title: Text.exploreAddButton, target: nil, action: nil)
    let reloadButton = NSButton(title: Text.buttonReload, target: nil, action: nil)
    let emptyLabel = NSTextField(wrappingLabelWithString: "")
    let scrollView = ThinScrollView()
    private let document = FlippedView()
    let rowsStack = NSStackView()
    let details = WorkshopDetailsPanel(frame: .zero)
    private(set) var strips: [String: ExploreRowStrip] = [:]
    private var order: [String] = ["?"]
    private var asked: Set<String> = []
    weak var pictures: WorkshopPictureStore?
    var onAction: ((AppModel.Action) -> Void)?
    var onAddRow: (() -> Void)?
    var onUnsubscribe: ((String) -> Void)?
    var menuProvider: ((String, String) -> NSMenu?)?
    private var rendering = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        scopeControl.selectedSegment = 0
        scopeControl.target = self
        scopeControl.action = #selector(scopeChanged(_:))
        addButton.target = self
        addButton.action = #selector(addPressed(_:))
        addButton.toolTip = Text.exploreAddTip
        reloadButton.target = self
        reloadButton.action = #selector(reloadPressed(_:))
        reloadButton.toolTip = Text.exploreReloadTip
        let top = NSStackView(views: [scopeControl, addButton, reloadButton])
        top.orientation = .horizontal
        top.spacing = 10
        top.translatesAutoresizingMaskIntoConstraints = false
        rowsStack.orientation = .vertical
        rowsStack.alignment = .leading
        rowsStack.spacing = 18
        rowsStack.translatesAutoresizingMaskIntoConstraints = false
        document.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(rowsStack)
        scrollView.documentView = document
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .bezelBorder
        scrollView.drawsBackground = true
        scrollView.backgroundColor = .textBackgroundColor
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.contentView.postsBoundsChangedNotifications = true
        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.alignment = .center
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        details.onAction = { [weak self] action in self?.onAction?(action) }
        details.onUnsubscribe = { [weak self] id in self?.onUnsubscribe?(id) }
        for view in [top, scrollView, emptyLabel, details] as [NSView] { addSubview(view) }
        NSLayoutConstraint.activate([
            top.topAnchor.constraint(equalTo: topAnchor),
            top.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.topAnchor.constraint(equalTo: top.bottomAnchor, constant: 8),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
            scrollView.trailingAnchor.constraint(equalTo: details.leadingAnchor, constant: -8),
            details.topAnchor.constraint(equalTo: top.bottomAnchor, constant: 8),
            details.trailingAnchor.constraint(equalTo: trailingAnchor),
            details.bottomAnchor.constraint(equalTo: bottomAnchor),
            document.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
            document.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            document.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor),
            rowsStack.topAnchor.constraint(equalTo: document.topAnchor, constant: 10),
            rowsStack.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 10),
            rowsStack.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -10),
            rowsStack.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -10),
            emptyLabel.centerXAnchor.constraint(equalTo: scrollView.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: scrollView.centerYAnchor),
            emptyLabel.widthAnchor.constraint(lessThanOrEqualTo: scrollView.widthAnchor, constant: -40),
        ])
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled(_:)), name: NSView.boundsDidChangeNotification, object: scrollView.contentView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { return nil }

    func update(model: AppModel, pictures: WorkshopPictureStore) {
        rendering = true
        defer { rendering = false }
        self.pictures = pictures
        let state = model.explore
        scopeControl.selectedSegment = state.followedOnly ? 1 : 0
        let views = model.exploreRowViews
        let ids = views.map(\.id)
        if ids != order {
            order = ids
            for view in rowsStack.arrangedSubviews {
                rowsStack.removeArrangedSubview(view)
                view.removeFromSuperview()
            }
            var kept: [String: ExploreRowStrip] = [:]
            for id in ids {
                let strip = strips[id] ?? ExploreRowStrip(rowID: id)
                strip.onAction = { [weak self] action in self?.onAction?(action) }
                strip.menuProvider = { [weak self] row, tile in self?.menuProvider?(row, tile) }
                rowsStack.addArrangedSubview(strip)
                strip.widthAnchor.constraint(equalTo: rowsStack.widthAnchor).isActive = true
                kept[id] = strip
            }
            strips = kept
        }
        for view in views { strips[view.id]?.update(view, selectedID: state.selectionID, pictures: pictures, busy: model.isBusy) }
        let empty: String? = state.failure ?? (state.opened && views.isEmpty ? Text.exploreEmpty : nil)
        emptyLabel.stringValue = empty ?? ""
        emptyLabel.isHidden = empty == nil
        details.update(details: model.exploreDetailsView, selectionCount: state.selectionID == nil ? 0 : 1, waiting: model.waitingForSubscription,
                       busy: model.isBusy, pictures: pictures)
        if !isHidden { askVisibleRows(views) }
    }

    /// The rows that are in view and were never asked for are asked now (one request each).
    func askVisibleRows(_ views: [ExploreRowView]? = nil) {
        layoutSubtreeIfNeeded()
        let visible = scrollView.contentView.bounds
        for strip in rowsStack.arrangedSubviews.compactMap({ $0 as? ExploreRowStrip }) {
            guard let row = strip.row, !row.asked, !asked.contains(strip.rowID) else { continue }
            let frame = strip.convert(strip.bounds, to: scrollView.contentView)
            guard frame.intersects(visible) || visible.isEmpty else { continue }
            asked.insert(strip.rowID)
            onAction?(.exploreLoadRow(strip.rowID))
        }
    }

    /// A reload asks everything again.
    func forgetAsked() { asked = [] }

    @objc func scrolled(_ note: Notification) { askVisibleRows() }
    @objc func scopeChanged(_ sender: Any?) {
        guard !rendering else { return }
        asked = []
        onAction?(.exploreFollowedOnly(scopeControl.selectedSegment == 1))
    }
    @objc func addPressed(_ sender: Any?) { onAddRow?() }
    @objc func reloadPressed(_ sender: Any?) {
        asked = []
        pictures?.forgetFailures()
        onAction?(.exploreReload)
    }

    /// The strip of a row, for the self-test.
    func strip(_ id: String) -> ExploreRowStrip? { strips[id] }
    var rowTitles: [String] { rowsStack.arrangedSubviews.compactMap { ($0 as? ExploreRowStrip)?.titleLabel.stringValue } }
}

/// «+»: «Создать новый запрос»: the category, the order and the value.
@MainActor
final class ExploreNewRowPanel: NSView {
    let categoryPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    let sortPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    let valueField = NSTextField()
    let createButton = NSButton(title: Text.exploreNewRowCreate, target: nil, action: nil)
    let cancelButton = NSButton(title: Text.confirmCancel, target: nil, action: nil)
    let choices = ExploreNewRowChoices.standard
    var onCreate: ((String, String, String?) -> Void)?
    var onCancel: (() -> Void)?

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 460, height: 210))
        let heading = NSTextField(labelWithString: Text.exploreNewRowTitle)
        heading.font = NSFont.systemFont(ofSize: 14, weight: .bold)
        for category in choices.categories {
            categoryPopup.addItem(withTitle: category.title)
            categoryPopup.lastItem?.representedObject = category.name
        }
        categoryPopup.target = self
        categoryPopup.action = #selector(categoryChanged(_:))
        valueField.placeholderString = Text.exploreValueLabel
        createButton.keyEquivalent = "\r"
        createButton.target = self
        createButton.action = #selector(createPressed(_:))
        cancelButton.keyEquivalent = "\u{1b}"
        cancelButton.target = self
        cancelButton.action = #selector(cancelPressed(_:))
        let grid = NSGridView(views: [[NSTextField(labelWithString: Text.exploreCategoryLabel), categoryPopup],
                                      [NSTextField(labelWithString: Text.exploreSortLabel), sortPopup],
                                      [NSTextField(labelWithString: Text.exploreValueLabel), valueField]])
        grid.column(at: 1).width = 230
        let buttons = NSStackView(views: [cancelButton, createButton])
        buttons.spacing = 8
        let column = NSStackView(views: [heading, grid, buttons])
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = 12
        column.translatesAutoresizingMaskIntoConstraints = false
        addSubview(column)
        NSLayoutConstraint.activate([
            column.topAnchor.constraint(equalTo: topAnchor, constant: 18),
            column.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            column.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -20),
            buttons.trailingAnchor.constraint(equalTo: grid.trailingAnchor),
        ])
        categoryChanged(nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { return nil }

    @objc func categoryChanged(_ sender: Any?) {
        sortPopup.removeAllItems()
        let index = max(0, categoryPopup.indexOfSelectedItem)
        let sorts = choices.categories[index].sorts
        for sort in sorts {
            sortPopup.addItem(withTitle: sort.title)
            sortPopup.lastItem?.representedObject = sort.name
        }
        sortPopup.isEnabled = !sorts.isEmpty
    }

    @objc func createPressed(_ sender: Any?) {
        guard let category = categoryPopup.selectedItem?.representedObject as? String else { return }
        onCreate?(category, valueField.stringValue, sortPopup.selectedItem?.representedObject as? String)
    }

    @objc func cancelPressed(_ sender: Any?) { onCancel?() }
}
