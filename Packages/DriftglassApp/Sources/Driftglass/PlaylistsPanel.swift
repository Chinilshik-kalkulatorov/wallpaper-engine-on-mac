import AppKit
import DriftglassCore

/// The tab «Плейлисты»: the playlists of the library on the left; on the right the wallpapers of
/// the chosen one in their order (drag a row, or «Вверх» and «Вниз»), how it plays (order, mode
/// with the interval or the times of the day, transition), and the display it is handed to.
///
/// The panel draws the model and reports what the owner did as model actions. Questions (a name,
/// "really delete?") are asked by the window controller, so the self-test can answer them.
@MainActor
final class PlaylistsPanel: NSView, NSTableViewDataSource, NSTableViewDelegate {
    static let rowType = NSPasteboard.PasteboardType("local.driftglass.playlist-row")

    let listTable = NSTableView()
    let itemsTable = NSTableView()
    private let listScroll = ThinScrollView()
    private let itemsScroll = ThinScrollView()
    let newButton = NSButton(title: Text.playlistNew, target: nil, action: nil)
    let fromCollectionPopup = NSPopUpButton(frame: .zero, pullsDown: true)
    let renameButton = NSButton(title: Text.buttonRenamePlaylist, target: nil, action: nil)
    let deleteButton = NSButton(title: Text.buttonDeletePlaylist, target: nil, action: nil)
    let emptyLabel = NSTextField(wrappingLabelWithString: Text.playlistsEmpty)

    let titleLabel = NSTextField(labelWithString: "")
    let itemsEmptyLabel = NSTextField(wrappingLabelWithString: "")
    let upButton = NSButton(title: Text.buttonMoveUp, target: nil, action: nil)
    let downButton = NSButton(title: Text.buttonMoveDown, target: nil, action: nil)
    let removeItemButton = NSButton(title: Text.buttonRemoveFromPlaylist, target: nil, action: nil)
    let orderPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    let modePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let intervalLabel = NSTextField(labelWithString: Text.playlistIntervalLabel)
    let intervalField = NSTextField()
    let intervalUnitPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let timesLabel = NSTextField(labelWithString: Text.playlistTimesLabel)
    let timesField = NSTextField()
    let transitionPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let transitionSecondsLabel = NSTextField(labelWithString: Text.playlistTransitionSecondsLabel)
    let transitionSecondsField = NSTextField()
    let assignPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    let assignButton = NSButton(title: Text.buttonAssignPlaylist, target: nil, action: nil)
    /// Where the playlist plays now, and why it cannot be assigned when it cannot.
    let playingLabel = NSTextField(wrappingLabelWithString: "")
    private var detailViews: [NSView] = []

    var onAction: ((AppModel.Action) -> Void)?
    /// The window controller asks for the name.
    var onNew: (() -> Void)?
    var onNewFromCollection: ((String) -> Void)?
    var onRename: ((String) -> Void)?
    var onDelete: ((String) -> Void)?

    private(set) var playlists: [PlaylistInfo] = []
    /// The name of the playlist that is chosen on the left.
    private(set) var selectedName: String?
    /// A playlist to choose as soon as it exists (the one that was just created or renamed).
    var pendingSelection: String?
    private var shownCollections: [CollectionInfo] = []
    private var shownDisplays: [String] = []
    private var failures: [String: String] = [:]
    private var itemsSignature: [String] = ["?"]
    private var rendering = false
    /// The playlist for which "at given times" was chosen while no time is saved yet: its times
    /// field stays on screen until a time is entered (nothing is saved before that).
    private var awaitingTimes: String?

    static let intervalUnitSeconds = [1, 60, 3600]

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        build()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { return nil }

    var selected: PlaylistInfo? { playlists.first { $0.name == selectedName } }

    /// The key of the wallpaper chosen in the list of the playlist.
    var selectedItemKey: String? {
        let row = itemsTable.selectedRow
        guard let playlist = selected, row >= 0, row < playlist.items.count else { return nil }
        return playlist.items[row].key
    }

    // MARK: - Layout

    private func configure(_ table: NSTableView, in scroll: NSScrollView, columns: [(id: String, title: String, width: CGFloat, flexible: Bool)], header: Bool) {
        for column in columns {
            let tableColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(column.id))
            tableColumn.title = column.title
            tableColumn.width = column.width
            tableColumn.minWidth = column.flexible ? 120 : column.width
            if !column.flexible { tableColumn.maxWidth = column.width }
            tableColumn.resizingMask = column.flexible ? .autoresizingMask : []
            table.addTableColumn(tableColumn)
        }
        table.dataSource = self
        table.delegate = self
        table.allowsMultipleSelection = false
        table.allowsEmptySelection = true
        table.rowHeight = 22
        table.usesAlternatingRowBackgroundColors = true
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        if !header { table.headerView = nil }
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false
    }

    private func line(_ views: [NSView]) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 8
        return stack
    }

    private func spacer() -> NSView {
        let view = NSView()
        view.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        view.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        return view
    }

    private func build() {
        configure(listTable, in: listScroll, columns: [("name", Text.tabPlaylists, 240, true)], header: false)
        // The number and the state keep their width; the title takes the spare room.
        configure(itemsTable, in: itemsScroll, columns: [("number", Text.playlistColumnNumber, 36, false), ("title", Text.playlistColumnTitle, 300, true),
                                                         ("kind", Text.playlistColumnKind, 300, false)], header: true)
        itemsTable.registerForDraggedTypes([Self.rowType])
        itemsTable.setDraggingSourceOperationMask(.move, forLocal: true)
        itemsTable.toolTip = Text.playlistDragTip

        fromCollectionPopup.addItem(withTitle: Text.playlistFromCollectionMenu)
        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.font = NSFont.systemFont(ofSize: 11)
        emptyLabel.preferredMaxLayoutWidth = 250
        titleLabel.font = NSFont.systemFont(ofSize: 13, weight: .bold)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        itemsEmptyLabel.textColor = .secondaryLabelColor
        itemsEmptyLabel.alignment = .center
        itemsEmptyLabel.translatesAutoresizingMaskIntoConstraints = false
        playingLabel.font = NSFont.systemFont(ofSize: 11)
        playingLabel.textColor = .secondaryLabelColor
        playingLabel.isSelectable = true

        for order in PlaylistOptions.Order.allCases { orderPopup.addItem(withTitle: Text.playlistOrderName(order)) }
        for mode in PlaylistOptions.Mode.allCases { modePopup.addItem(withTitle: Text.playlistModeName(mode)) }
        for unit in Text.playlistIntervalUnits { intervalUnitPopup.addItem(withTitle: unit) }
        for transition in PlaylistOptions.Transition.allCases { transitionPopup.addItem(withTitle: Text.playlistTransitionName(transition)) }
        intervalField.alignment = .right
        intervalField.widthAnchor.constraint(equalToConstant: 64).isActive = true
        timesField.placeholderString = Text.playlistTimesPlaceholder
        timesField.widthAnchor.constraint(equalToConstant: 220).isActive = true
        transitionSecondsField.alignment = .right
        transitionSecondsField.widthAnchor.constraint(equalToConstant: 52).isActive = true
        assignPopup.widthAnchor.constraint(lessThanOrEqualToConstant: 260).isActive = true

        func connect(_ control: NSControl, _ action: Selector) {
            control.target = self
            control.action = action
        }
        connect(newButton, #selector(newPressed(_:)))
        connect(renameButton, #selector(renamePressed(_:)))
        connect(deleteButton, #selector(deletePressed(_:)))
        connect(upButton, #selector(upPressed(_:)))
        connect(downButton, #selector(downPressed(_:)))
        connect(removeItemButton, #selector(removeItemPressed(_:)))
        connect(assignButton, #selector(assignPressed(_:)))
        for control in [orderPopup, modePopup, intervalField, intervalUnitPopup, timesField, transitionPopup, transitionSecondsField] as [NSControl] {
            connect(control, #selector(optionsChanged(_:)))
        }

        let listButtons = line([newButton, fromCollectionPopup])
        let listButtons2 = line([renameButton, deleteButton, spacer()])
        let left = NSStackView(views: [listScroll, emptyLabel, listButtons, listButtons2])
        left.orientation = .vertical
        left.alignment = .leading
        left.spacing = 8
        left.translatesAutoresizingMaskIntoConstraints = false
        for view in [listScroll, listButtons2] as [NSView] { view.widthAnchor.constraint(equalTo: left.widthAnchor).isActive = true }

        let itemButtons = line([upButton, downButton, removeItemButton, spacer()])
        let playRow = line([NSTextField(labelWithString: Text.playlistOrderLabel), orderPopup, NSTextField(labelWithString: Text.playlistModeLabel), modePopup,
                            intervalLabel, intervalField, intervalUnitPopup, timesLabel, timesField, spacer()])
        let transitionRow = line([NSTextField(labelWithString: Text.playlistTransitionLabel), transitionPopup, transitionSecondsLabel, transitionSecondsField, spacer()])
        let assignRow = line([NSTextField(labelWithString: Text.playlistAssignLabel), assignPopup, assignButton, spacer()])
        let right = NSStackView(views: [titleLabel, itemsScroll, itemButtons, playRow, transitionRow, assignRow, playingLabel])
        right.orientation = .vertical
        right.alignment = .leading
        right.spacing = 8
        right.translatesAutoresizingMaskIntoConstraints = false
        for view in [itemsScroll, itemButtons, playRow, transitionRow, assignRow, playingLabel] as [NSView] {
            view.widthAnchor.constraint(equalTo: right.widthAnchor).isActive = true
        }
        detailViews = [itemsScroll, itemButtons, playRow, transitionRow, assignRow, playingLabel]

        addSubview(left)
        addSubview(right)
        addSubview(itemsEmptyLabel)
        listScroll.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .vertical)
        itemsScroll.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .vertical)
        NSLayoutConstraint.activate([
            left.topAnchor.constraint(equalTo: topAnchor),
            left.bottomAnchor.constraint(equalTo: bottomAnchor),
            left.leadingAnchor.constraint(equalTo: leadingAnchor),
            left.widthAnchor.constraint(equalToConstant: 270),
            right.topAnchor.constraint(equalTo: topAnchor),
            right.bottomAnchor.constraint(equalTo: bottomAnchor),
            right.leadingAnchor.constraint(equalTo: left.trailingAnchor, constant: 14),
            right.trailingAnchor.constraint(equalTo: trailingAnchor),
            listScroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 90),
            itemsScroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 90),
            itemsEmptyLabel.centerXAnchor.constraint(equalTo: itemsScroll.centerXAnchor),
            itemsEmptyLabel.centerYAnchor.constraint(equalTo: itemsScroll.centerYAnchor),
            itemsEmptyLabel.widthAnchor.constraint(lessThanOrEqualTo: itemsScroll.widthAnchor, constant: -40),
        ])
        playingLabel.preferredMaxLayoutWidth = 700
    }

    // MARK: - Drawing the model

    /// Chooses a playlist on the left, as a click does.
    func select(playlist name: String?) {
        selectedName = name
        pendingSelection = nil
        rendering = true
        if let index = playlists.firstIndex(where: { $0.name == name }) {
            listTable.selectRowIndexes([index], byExtendingSelection: false)
        } else {
            listTable.deselectAll(nil)
        }
        rendering = false
        itemsTable.deselectAll(nil)
    }

    /// Chooses a wallpaper in the list of the playlist, as a click does.
    @discardableResult
    func selectItem(key: String?) -> Bool {
        guard let key, let index = selected?.items.firstIndex(where: { $0.key == key }) else {
            itemsTable.deselectAll(nil)
            renderButtons()
            return false
        }
        itemsTable.selectRowIndexes([index], byExtendingSelection: false)
        renderButtons()
        return true
    }

    func update(model: AppModel) {
        rendering = true
        defer { rendering = false }
        let keptItem = selectedItemKey
        let changed = model.playlists != playlists
        playlists = model.playlists
        if let pending = pendingSelection, let found = playlists.first(where: { $0.isNamed(pending) }) {
            selectedName = found.name
            pendingSelection = nil
        }
        if selected == nil { selectedName = playlists.first?.name }
        if changed { listTable.reloadData() }
        let index = playlists.firstIndex { $0.name == selectedName }
        if listTable.selectedRow != (index ?? -1) {
            if let index { listTable.selectRowIndexes([index], byExtendingSelection: false) } else { listTable.deselectAll(nil) }
        }
        emptyLabel.isHidden = !playlists.isEmpty

        if model.collections != shownCollections {
            shownCollections = model.collections
            let menu = NSMenu()
            menu.autoenablesItems = false
            menu.addItem(NSMenuItem(title: Text.playlistFromCollectionMenu, action: nil, keyEquivalent: ""))
            if model.collections.isEmpty {
                let none = NSMenuItem(title: Text.playlistNoCollections, action: nil, keyEquivalent: "")
                none.isEnabled = false
                menu.addItem(none)
            }
            for collection in model.collections {
                let item = NSMenuItem(title: Text.playlistFromCollection(collection.name, collection.count), action: #selector(fromCollectionChosen(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = collection.name
                item.isEnabled = collection.count > 0
                menu.addItem(item)
            }
            fromCollectionPopup.menu = menu
        }

        // The failures the agent reports for this playlist, by item key, in its own words after
        // the meaning of its code.
        failures = [:]
        if let name = selectedName {
            for display in model.displaysPlaying(playlist: name) {
                for failure in display.playlist?.failures ?? [] {
                    failures[failure.key] = Text.agentRefusal(code: failure.code, words: failure.error)
                }
            }
        }
        // The list is read again only when what it shows changed, so the regular status poll
        // does not disturb a row that is being dragged.
        let signature = [selectedName ?? ""] + (selected?.items.flatMap { [$0.key, $0.title, $0.isPlayable ? "1" : "0", failures[$0.key] ?? ""] } ?? [])
        if signature != itemsSignature {
            itemsSignature = signature
            itemsTable.reloadData()
            if let keptItem, let row = selected?.items.firstIndex(where: { $0.key == keptItem }) {
                itemsTable.selectRowIndexes([row], byExtendingSelection: false)
            } else {
                itemsTable.deselectAll(nil)
            }
        }

        let names = model.displays.map { DisplayPresentation.name($0) }
        if names != shownDisplays || assignPopup.numberOfItems == 0 {
            let kept = assignPopup.selectedItem?.tag ?? -1
            shownDisplays = names
            assignPopup.removeAllItems()
            assignPopup.addItem(withTitle: Text.allDisplays)
            assignPopup.lastItem?.tag = -1
            for display in model.displays {
                assignPopup.addItem(withTitle: DisplayPresentation.name(display))
                assignPopup.lastItem?.tag = Int(display.id)
            }
            if !assignPopup.selectItem(withTag: kept) { assignPopup.selectItem(withTag: -1) }
        }
        renderDetail(model: model)
    }

    private func renderDetail(model: AppModel) {
        renameButton.isEnabled = selected != nil
        deleteButton.isEnabled = selected != nil
        guard let playlist = selected else {
            titleLabel.stringValue = playlists.isEmpty ? "" : Text.playlistNoneChosen
            for view in detailViews { view.isHidden = true }
            itemsEmptyLabel.isHidden = true
            return
        }
        for view in detailViews { view.isHidden = false }
        titleLabel.stringValue = Text.playlistRowTitle(playlist)
        itemsEmptyLabel.stringValue = Text.playlistItemsEmpty
        itemsEmptyLabel.isHidden = !playlist.items.isEmpty
        renderButtons()

        let options = playlist.options
        if options.mode == .daily || awaitingTimes != playlist.name { awaitingTimes = nil }
        // The mode on screen: what is saved, or "at given times" while its times are being typed.
        let shownMode = awaitingTimes == playlist.name ? PlaylistOptions.Mode.daily : options.mode
        orderPopup.selectItem(at: PlaylistOptions.Order.allCases.firstIndex(of: options.order) ?? 0)
        modePopup.selectItem(at: PlaylistOptions.Mode.allCases.firstIndex(of: shownMode) ?? 0)
        transitionPopup.selectItem(at: PlaylistOptions.Transition.allCases.firstIndex(of: options.transition) ?? 0)
        // The interval in the largest unit that holds it without a remainder.
        var unit = 0
        if options.intervalSeconds % 3600 == 0 { unit = 2 } else if options.intervalSeconds % 60 == 0 { unit = 1 }
        if intervalField.currentEditor() == nil {
            intervalField.stringValue = String(options.intervalSeconds / Self.intervalUnitSeconds[unit])
            intervalUnitPopup.selectItem(at: unit)
        }
        if timesField.currentEditor() == nil { timesField.stringValue = options.times.joined(separator: ", ") }
        if transitionSecondsField.currentEditor() == nil {
            transitionSecondsField.stringValue = PropertyDescription.numberText(options.transitionSeconds).replacingOccurrences(of: ".", with: ",")
        }
        // Only what the chosen mode uses is shown.
        for view in [intervalLabel, intervalField, intervalUnitPopup] as [NSView] { view.isHidden = shownMode != .timer }
        for view in [timesLabel, timesField] as [NSView] { view.isHidden = shownMode != .daily }
        for view in [transitionSecondsLabel, transitionSecondsField] as [NSView] { view.isHidden = options.transition != .fade }

        // Assigning: disabled with the reason when the agent cannot take a playlist, or when
        // nothing of this one is downloaded.
        var reason = model.playlistBlocked
        if reason == nil, playlist.presentCount == 0 { reason = Text.playlistNothingToPlay(playlist.name, notDownloaded: playlist.missingCount, windowsPrograms: playlist.notPlayableCount) }
        assignButton.isEnabled = reason == nil && !model.isBusy
        assignPopup.isEnabled = reason == nil
        assignButton.toolTip = reason
        let playing = model.displaysPlaying(playlist: playlist.name).map { display -> String in
            var text = DisplayPresentation.name(display)
            if let status = display.playlist, status.count > 0 { text += " — " + Text.playlistPosition(index: status.index, count: status.count) }
            return text
        }
        // What the agent could not show in the last round, one line per wallpaper (the row of the
        // wallpaper says the same, as far as its column is wide).
        let failed = playlist.items.compactMap { item in failures[item.key].map { Text.playlistItemFailed(item.title, $0) } }
        playingLabel.stringValue = ([[reason, model.playlistBlocked == nil ? Text.playlistPlaying(playing) : nil].compactMap { $0 }.joined(separator: " ")]
            + failed.prefix(6)).joined(separator: "\n")
        playingLabel.toolTip = playingLabel.stringValue
    }

    private func renderButtons() {
        let row = itemsTable.selectedRow
        let count = selected?.items.count ?? 0
        upButton.isEnabled = row > 0
        downButton.isEnabled = row >= 0 && row < count - 1
        removeItemButton.isEnabled = row >= 0
    }

    // MARK: - Tables

    func numberOfRows(in tableView: NSTableView) -> Int {
        tableView === listTable ? playlists.count : (selected?.items.count ?? 0)
    }

    private func cell(_ tableView: NSTableView, id: String, text: String, colour: NSColor = .labelColor, alignment: NSTextAlignment = .left, tip: String? = nil) -> NSView {
        let identifier = NSUserInterfaceItemIdentifier("cell-" + id)
        let view = tableView.makeView(withIdentifier: identifier, owner: nil) as? NSTableCellView ?? {
            let made = NSTableCellView()
            made.identifier = identifier
            let label = NSTextField(labelWithString: "")
            label.lineBreakMode = .byTruncatingTail
            label.translatesAutoresizingMaskIntoConstraints = false
            made.addSubview(label)
            made.textField = label
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: made.leadingAnchor, constant: 2),
                label.trailingAnchor.constraint(equalTo: made.trailingAnchor, constant: -2),
                label.centerYAnchor.constraint(equalTo: made.centerYAnchor),
            ])
            return made
        }()
        view.textField?.stringValue = text
        view.textField?.textColor = colour
        view.textField?.alignment = alignment
        view.toolTip = tip ?? text
        return view
    }

    /// What the third column says about a wallpaper of the playlist: its kind, that it is not
    /// downloaded and is passed over, or what the agent said when it could not show it.
    func stateText(of item: PlaylistInfo.Item) -> (text: String, isProblem: Bool) {
        if !item.isPresent { return (Text.playlistItemMissing, true) }
        if !item.isPlayable { return (Text.playlistItemWindowsOnly, true) }
        if let failure = failures[item.key] { return (failure, true) }
        return (Text.kindName(item.kind.rawValue), false)
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        if tableView === listTable {
            guard row < playlists.count else { return nil }
            return cell(tableView, id: "name", text: Text.playlistRowTitle(playlists[row]))
        }
        guard let playlist = selected, row < playlist.items.count else { return nil }
        let item = playlist.items[row]
        switch tableColumn?.identifier.rawValue {
        case "number":
            return cell(tableView, id: "number", text: String(row + 1), colour: .secondaryLabelColor, alignment: .right)
        case "kind":
            let state = stateText(of: item)
            return cell(tableView, id: "kind", text: state.text, colour: state.isProblem ? .systemOrange : .secondaryLabelColor)
        default:
            return cell(tableView, id: "title", text: item.title, colour: item.isPlayable ? .labelColor : .secondaryLabelColor)
        }
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !rendering else { return }
        if notification.object as? NSTableView === listTable {
            let row = listTable.selectedRow
            selectedName = row >= 0 && row < playlists.count ? playlists[row].name : nil
            itemsTable.deselectAll(nil)
            // The detail follows the choice; the model has not changed.
            onSelectionChange?()
        } else {
            renderButtons()
        }
    }

    /// Called when another playlist was chosen: the window draws the model again.
    var onSelectionChange: (() -> Void)?

    // Dragging a row of the playlist to another place.

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        guard tableView === itemsTable, let playlist = selected, row < playlist.items.count else { return nil }
        let item = NSPasteboardItem()
        item.setString(playlist.items[row].key, forType: Self.rowType)
        return item
    }

    func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int, proposedDropOperation dropOperation: NSTableView.DropOperation) -> NSDragOperation {
        guard tableView === itemsTable, info.draggingSource as? NSTableView === itemsTable, dropOperation == .above else { return [] }
        return .move
    }

    func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int, dropOperation: NSTableView.DropOperation) -> Bool {
        guard tableView === itemsTable, let key = info.draggingPasteboard.pasteboardItems?.first?.string(forType: Self.rowType) else { return false }
        return dropItem(key: key, beforeRow: row)
    }

    /// What a drag ends in: the wallpaper is put before the row it was dropped on (the row
    /// numbers are those before the move, as the table reports them).
    @discardableResult
    func dropItem(key: String, beforeRow row: Int) -> Bool {
        guard let playlist = selected, let from = playlist.items.firstIndex(where: { $0.key == key }) else { return false }
        let target = row > from ? row - 1 : row
        guard target != from else { return false }
        onAction?(.movePlaylistItem(playlist.name, key: key, to: target))
        return true
    }

    // MARK: - Controls

    @objc private func newPressed(_ sender: Any?) { onNew?() }

    @objc private func fromCollectionChosen(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String else { return }
        onNewFromCollection?(name)
    }

    @objc private func renamePressed(_ sender: Any?) {
        guard let name = selectedName else { return }
        onRename?(name)
    }

    @objc private func deletePressed(_ sender: Any?) {
        guard let name = selectedName else { return }
        onDelete?(name)
    }

    private func move(by offset: Int) {
        let row = itemsTable.selectedRow
        guard let playlist = selected, row >= 0, row < playlist.items.count else { return }
        let target = row + offset
        guard target >= 0, target < playlist.items.count else { return }
        onAction?(.movePlaylistItem(playlist.name, key: playlist.items[row].key, to: target))
    }

    @objc private func upPressed(_ sender: Any?) { move(by: -1) }
    @objc private func downPressed(_ sender: Any?) { move(by: 1) }

    @objc private func removeItemPressed(_ sender: Any?) {
        guard let playlist = selected, let key = selectedItemKey else { return }
        onAction?(.removeFromPlaylist(playlist.name, keys: [key]))
    }

    /// The settings as the controls stand now; nil with the reason when a field holds no usable value.
    func optionsFromControls() -> (options: PlaylistOptions?, problem: String?) {
        guard let playlist = selected else { return (nil, nil) }
        var options = playlist.options
        options.order = PlaylistOptions.Order.allCases[max(0, min(orderPopup.indexOfSelectedItem, PlaylistOptions.Order.allCases.count - 1))]
        options.mode = PlaylistOptions.Mode.allCases[max(0, min(modePopup.indexOfSelectedItem, PlaylistOptions.Mode.allCases.count - 1))]
        options.transition = PlaylistOptions.Transition.allCases[max(0, min(transitionPopup.indexOfSelectedItem, PlaylistOptions.Transition.allCases.count - 1))]
        if options.mode == .timer {
            let unit = Self.intervalUnitSeconds[max(0, min(intervalUnitPopup.indexOfSelectedItem, 2))]
            guard let number = Double(intervalField.stringValue.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")),
                  number.isFinite, number > 0, number * Double(unit) <= 1_000_000 else { return (nil, Text.playlistBadInterval) }
            options.intervalSeconds = Int((number * Double(unit)).rounded())
        }
        if options.mode == .daily {
            guard let times = PlaylistOptions.parseTimes(timesField.stringValue) else { return (nil, Text.playlistBadTimes) }
            options.times = times
        }
        if options.transition == .fade {
            guard let seconds = Double(transitionSecondsField.stringValue.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")),
                  seconds.isFinite else { return (nil, Text.playlistBadTransitionSeconds) }
            options.transitionSeconds = seconds
        }
        return (options, nil)
    }

    /// Called when a field holds no usable value: the window says why.
    var onProblem: ((String) -> Void)?
    /// Called with a hint that is no error (what to enter next).
    var onNote: ((String) -> Void)?

    @objc private func optionsChanged(_ sender: Any?) {
        guard !rendering, let playlist = selected else { return }
        let read = optionsFromControls()
        guard let options = read.options else {
            if let problem = read.problem { onProblem?(Text.playlistFailed(problem)) }
            return
        }
        // "At given times" before a time is entered: the times field appears and nothing is
        // saved until it holds a time; the playlist keeps changing the way it did.
        if options.mode == .daily, options.times.isEmpty {
            if (sender as? NSControl) === modePopup {
                awaitingTimes = playlist.name
                onNote?(Text.playlistEnterTimes)
            } else {
                onProblem?(Text.playlistFailed(Text.playlistDailyNeedsTimes))
            }
            return
        }
        if options.mode != .daily { awaitingTimes = nil }
        guard options != playlist.options else {
            // Back to the saved mode without a change: only the fields on screen follow.
            onSelectionChange?()
            return
        }
        onAction?(.setPlaylistOptions(playlist.name, options))
    }

    @objc private func assignPressed(_ sender: Any?) {
        guard let playlist = selected else { return }
        let tag = assignPopup.selectedItem?.tag ?? -1
        onAction?(.assignPlaylist(playlist.name, display: tag >= 0 ? UInt32(tag) : nil))
    }
}
