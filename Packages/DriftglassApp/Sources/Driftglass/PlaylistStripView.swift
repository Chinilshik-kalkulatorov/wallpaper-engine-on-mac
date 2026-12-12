import AppKit
import DriftglassCore

// Increment 11, round 2: the playlist strip of the bottom bar. It belongs to the target display:
// a row with the title and Wallpaper Engine's buttons («Загрузить», «Сохранить», «Настроить»,
// «Добавить обои / Удалить обои», «Очистить»), and under it the thumbnails of the playlist, each
// with its ×, in the order they play. A thumbnail is dragged to another place; the menu of a
// thumbnail has Wallpaper Engine's entries. The view only reports what was asked for: every
// change goes through `AppModel.Action` (`strip…`), which sends it to the agent at once.

/// One thumbnail of the strip.
@MainActor
final class StripThumbCell: NSCollectionViewItem {
    static let identifier = NSUserInterfaceItemIdentifier("StripThumbCell")
    static let cellSize = NSSize(width: 104, height: 78)

    let picture = ThumbnailView()
    let removeButton = NSButton(title: "×", target: nil, action: nil)
    let captionLabel = NSTextField(labelWithString: "")
    private(set) var entryID: Int64 = -1
    var onRemove: ((Int64) -> Void)?

    override func loadView() {
        let root = CellBackgroundView(frame: NSRect(origin: .zero, size: Self.cellSize))
        picture.translatesAutoresizingMaskIntoConstraints = false
        captionLabel.translatesAutoresizingMaskIntoConstraints = false
        captionLabel.font = NSFont.systemFont(ofSize: 10)
        captionLabel.textColor = .secondaryLabelColor
        captionLabel.alignment = .center
        captionLabel.lineBreakMode = .byTruncatingTail
        removeButton.translatesAutoresizingMaskIntoConstraints = false
        removeButton.bezelStyle = .circular
        removeButton.controlSize = .mini
        removeButton.font = NSFont.systemFont(ofSize: 10, weight: .bold)
        removeButton.toolTip = Text.stripRemoveTip
        removeButton.target = self
        removeButton.action = #selector(removePressed(_:))
        root.addSubview(picture)
        root.addSubview(captionLabel)
        root.addSubview(removeButton)
        NSLayoutConstraint.activate([
            picture.topAnchor.constraint(equalTo: root.topAnchor, constant: 4),
            picture.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 4),
            picture.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -4),
            picture.heightAnchor.constraint(equalToConstant: 54),
            captionLabel.topAnchor.constraint(equalTo: picture.bottomAnchor, constant: 2),
            captionLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 4),
            captionLabel.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -4),
            removeButton.topAnchor.constraint(equalTo: picture.topAnchor, constant: 1),
            removeButton.trailingAnchor.constraint(equalTo: picture.trailingAnchor, constant: -1),
            removeButton.widthAnchor.constraint(equalToConstant: 18),
            removeButton.heightAnchor.constraint(equalToConstant: 18),
        ])
        view = root
    }

    override var isSelected: Bool {
        didSet { (view as? CellBackgroundView)?.isSelected = isSelected || showing }
    }

    private var showing = false

    func configure(_ thumb: StripView.Thumb, thumbnails: ThumbnailStore) {
        entryID = thumb.entryID
        showing = thumb.isShowing
        (view as? CellBackgroundView)?.isSelected = showing
        picture.placeholder = thumb.title
        picture.band = thumb.isPresent ? (thumb.isPlayable ? nil : Text.cellWindowsOnly) : Text.cellNotDownloaded
        // The name of the entry's preset stands on the thumbnail, as in Wallpaper Engine.
        picture.overlay = thumb.presetName
        picture.overlayIsError = false
        captionLabel.stringValue = thumb.caption ?? thumb.title
        view.toolTip = Text.stripThumbTip(thumb.title, preset: thumb.presetName, caption: thumb.caption, present: thumb.isPresent)
        picture.image = nil
        let wanted = thumb.entryID
        let show: @MainActor (NSImage?) -> Void = { [weak self] image in
            guard let self, self.entryID == wanted else { return }
            self.picture.image = image
        }
        if let preview = thumb.previewPath {
            picture.image = thumbnails.image(for: preview, completion: show)
        } else if let video = thumb.videoPath {
            picture.image = thumbnails.videoFrame(for: video, completion: show)
        }
    }

    @objc func removePressed(_ sender: Any?) { onRemove?(entryID) }
}

/// The collection view of the strip: a click plays from the thumbnail, the menu is the thumbnail's.
@MainActor
final class StripCollectionView: NSCollectionView {
    var onClick: ((IndexPath) -> Void)?
    var menuProvider: ((IndexPath) -> NSMenu?)?

    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        let point = convert(event.locationInWindow, from: nil)
        if event.clickCount == 1, let indexPath = indexPathForItem(at: point) { onClick?(indexPath) }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let point = convert(event.locationInWindow, from: nil)
        guard let indexPath = indexPathForItem(at: point) else { return nil }
        return menuProvider?(indexPath)
    }
}

@MainActor
final class PlaylistStripView: NSView, NSCollectionViewDataSource, NSCollectionViewDelegate {
    static let dragType = NSPasteboard.PasteboardType("local.driftglass.strip-entry")

    let titleLabel = NSTextField(labelWithString: Text.stripWord)
    let loadButton = NSPopUpButton(frame: .zero, pullsDown: true)
    let saveButton = NSButton(title: Text.stripSave, target: nil, action: nil)
    let configureButton = NSButton(title: Text.stripConfigure, target: nil, action: nil)
    let toggleButton = NSButton(title: Text.stripAddWallpaper, target: nil, action: nil)
    let clearButton = NSButton(title: Text.stripClear, target: nil, action: nil)
    let modeLabel = NSTextField(labelWithString: "")
    let noteLabel = NSTextField(labelWithString: "")
    let collectionView = StripCollectionView()
    private let scrollView = ThinScrollView()
    private var stripHeight: NSLayoutConstraint?
    private(set) var view = StripView(title: Text.stripWord, toggleTitle: Text.stripAddWallpaper, options: PlaylistOptions())
    private var loadSignature: [String] = ["?"]
    /// The keys chosen in the grid, as the window last gave them.
    private var selection: [String] = []
    /// The window gives the store of the grid, so that a picture is decoded once for both.
    var thumbnails = ThumbnailStore()

    var onAction: ((AppModel.Action) -> Void)?
    /// «Сохранить», «Настроить», deleting a saved playlist, the marker of a thumbnail: the window asks first.
    var onSave: (() -> Void)?
    var onConfigure: (() -> Void)?
    var onDeleteSaved: ((String) -> Void)?
    var onDayEnd: ((Int64) -> Void)?
    /// The presets of a wallpaper, for «Выбрать пресет».
    var presetNames: ((String) -> [String])?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        build()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { return nil }

    private func build() {
        titleLabel.font = NSFont.systemFont(ofSize: 12, weight: .bold)
        titleLabel.setContentHuggingPriority(.required, for: .horizontal)
        for label in [modeLabel, noteLabel] {
            label.font = NSFont.systemFont(ofSize: 11)
            label.textColor = .secondaryLabelColor
            label.lineBreakMode = .byTruncatingTail
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            label.setContentHuggingPriority(.defaultLow, for: .horizontal)
        }
        noteLabel.textColor = .systemOrange
        loadButton.controlSize = .small
        loadButton.menu?.autoenablesItems = false
        for (button, action) in [(saveButton, #selector(savePressed(_:))), (configureButton, #selector(configurePressed(_:))),
                                 (toggleButton, #selector(togglePressed(_:))), (clearButton, #selector(clearPressed(_:)))] {
            button.controlSize = .small
            button.bezelStyle = .rounded
            button.target = self
            button.action = action
            button.setContentHuggingPriority(.required, for: .horizontal)
        }
        saveButton.toolTip = Text.stripSaveNeedsTwo
        let header = NSStackView(views: [titleLabel, loadButton, saveButton, configureButton, toggleButton, modeLabel, noteLabel, clearButton])
        header.orientation = .horizontal
        header.alignment = .centerY
        header.spacing = 8
        header.translatesAutoresizingMaskIntoConstraints = false

        let layout = NSCollectionViewFlowLayout()
        layout.scrollDirection = .horizontal
        layout.itemSize = StripThumbCell.cellSize
        layout.minimumInteritemSpacing = 4
        layout.minimumLineSpacing = 4
        layout.sectionInset = NSEdgeInsets(top: 2, left: 4, bottom: 2, right: 4)
        collectionView.collectionViewLayout = layout
        collectionView.register(StripThumbCell.self, forItemWithIdentifier: StripThumbCell.identifier)
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.isSelectable = true
        collectionView.allowsMultipleSelection = false
        collectionView.backgroundColors = [.clear]
        collectionView.registerForDraggedTypes([Self.dragType])
        collectionView.setDraggingSourceOperationMask(.move, forLocal: true)
        collectionView.onClick = { [weak self] indexPath in
            guard let self, indexPath.item < self.view.thumbs.count else { return }
            self.onAction?(.stripPlayEntry(self.view.thumbs[indexPath.item].entryID))
        }
        collectionView.menuProvider = { [weak self] indexPath in
            guard let self, indexPath.item < self.view.thumbs.count else { return nil }
            return self.menu(for: self.view.thumbs[indexPath.item], at: indexPath.item)
        }
        scrollView.documentView = collectionView
        scrollView.hasHorizontalScroller = true
        scrollView.hasVerticalScroller = false
        scrollView.borderType = .bezelBorder
        scrollView.drawsBackground = true
        scrollView.backgroundColor = .textBackgroundColor
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(header)
        addSubview(scrollView)
        let height = scrollView.heightAnchor.constraint(equalToConstant: 0)
        stripHeight = height
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: topAnchor),
            header.leadingAnchor.constraint(equalTo: leadingAnchor),
            header.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 4),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
            height,
        ])
        rebuildLoadMenu([])
    }

    /// «Загрузить»: the saved playlists, and a menu that deletes one.
    private func rebuildLoadMenu(_ names: [String]) {
        guard names != loadSignature, let menu = loadButton.menu else { return }
        loadSignature = names
        menu.removeAllItems()
        // The first item of a pull-down menu is its title.
        menu.addItem(withTitle: Text.stripLoad, action: nil, keyEquivalent: "")
        if names.isEmpty {
            let none = menu.addItem(withTitle: Text.stripLoadNone, action: nil, keyEquivalent: "")
            none.isEnabled = false
            return
        }
        let heading = menu.addItem(withTitle: Text.stripLoadTitle, action: nil, keyEquivalent: "")
        heading.isEnabled = false
        for name in names {
            let item = menu.addItem(withTitle: name, action: #selector(loadChosen(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = name
        }
        menu.addItem(.separator())
        let delete = NSMenuItem(title: Text.stripDeleteMenu, action: nil, keyEquivalent: "")
        let submenu = NSMenu(title: Text.stripDeleteMenu)
        for name in names {
            let item = submenu.addItem(withTitle: name, action: #selector(deleteChosen(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = name
        }
        delete.submenu = submenu
        menu.addItem(delete)
    }

    /// The titles of «Загрузить», for the self-test.
    var loadMenuTitles: [String] { loadButton.menu?.items.map(\.title) ?? [] }

    func update(_ newView: StripView, selection: [String], busy: Bool) {
        let before = view.thumbs
        view = newView
        self.selection = selection
        titleLabel.stringValue = newView.title
        rebuildLoadMenu(newView.savedNames)
        loadButton.isEnabled = newView.displayKey != nil && !busy
        saveButton.isEnabled = newView.canSave && !busy
        configureButton.isEnabled = newView.canConfigure && !busy
        toggleButton.title = newView.toggleTitle
        toggleButton.isEnabled = newView.canToggle && !busy
        clearButton.isHidden = !newView.canClear
        clearButton.isEnabled = !busy
        modeLabel.stringValue = newView.modeLine ?? (newView.thumbs.isEmpty ? Text.stripEmptyHint : "")
        noteLabel.stringValue = newView.tooMany ? Text.stripTooMany : (newView.note ?? "")
        noteLabel.toolTip = noteLabel.stringValue
        noteLabel.isHidden = noteLabel.stringValue.isEmpty
        // The strip is as tall as its thumbnails when it has some; only the row of buttons otherwise.
        let wanted: CGFloat = newView.thumbs.isEmpty ? 0 : StripThumbCell.cellSize.height + 22
        if let stripHeight, abs(stripHeight.constant - wanted) > 0.5 { stripHeight.constant = wanted }
        scrollView.isHidden = newView.thumbs.isEmpty
        if before.map(\.entryID) != newView.thumbs.map(\.entryID) {
            collectionView.reloadData()
        } else if before != newView.thumbs {
            for indexPath in collectionView.indexPathsForVisibleItems() where indexPath.item < newView.thumbs.count {
                (collectionView.item(at: indexPath) as? StripThumbCell)?.configure(newView.thumbs[indexPath.item], thumbnails: thumbnails)
            }
        }
    }

    // MARK: - What the self-test presses

    /// The × of a thumbnail.
    func remove(entryID: Int64) { onAction?(.stripRemoveEntry(entryID)) }

    /// A thumbnail dropped at another place (from 0), as the drop handler reports it.
    func move(entryID: Int64, to index: Int) { onAction?(.stripMoveEntry(entryID, to: index)) }

    func cell(entryID: Int64) -> StripThumbCell? {
        guard let index = view.thumbs.firstIndex(where: { $0.entryID == entryID }) else { return nil }
        return collectionView.item(at: IndexPath(item: index, section: 0)) as? StripThumbCell
    }

    /// The menu of a thumbnail: Wallpaper Engine's «Заменить подборкой», «Выбрать пресет»,
    /// «Удалить пресет», and in the mode «Время суток» the border of its part of the day.
    func menu(for thumb: StripView.Thumb, at index: Int) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        func add(_ title: String, _ action: Selector, enabled: Bool = true, object: Any? = nil, to target: NSMenu? = nil) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.tag = index
            item.representedObject = object
            item.isEnabled = enabled
            (target ?? menu).addItem(item)
        }
        let replacement = selection.first { $0 != thumb.key }
        add(Text.stripMenuReplace, #selector(replaceChosen(_:)), enabled: replacement != nil, object: replacement)
        let names = presetNames?(thumb.key) ?? []
        let presets = NSMenu()
        presets.autoenablesItems = false
        if names.isEmpty {
            add(Text.stripMenuNoPresets, #selector(presetChosen(_:)), enabled: false, to: presets)
        } else {
            for name in names { add(name, #selector(presetChosen(_:)), object: name, to: presets) }
        }
        let presetsEntry = NSMenuItem(title: Text.stripMenuChoosePreset, action: nil, keyEquivalent: "")
        presetsEntry.submenu = presets
        menu.addItem(presetsEntry)
        add(Text.stripMenuRemovePreset, #selector(presetRemoved(_:)), enabled: thumb.presetName != nil)
        if view.options.mode == .daytime {
            menu.addItem(.separator())
            add(Text.stripMenuDayEnd, #selector(dayEndChosen(_:)), enabled: index < view.thumbs.count - 1)
            add(Text.stripMenuRemoveDayEnd, #selector(dayEndRemoved(_:)), enabled: thumb.hasDayMarker)
        }
        menu.addItem(.separator())
        add(Text.stripMenuMoveLeft, #selector(shiftLeft(_:)), enabled: index > 0)
        add(Text.stripMenuMoveRight, #selector(shiftRight(_:)), enabled: index < view.thumbs.count - 1)
        add(Text.stripRemoveTip, #selector(removeFromMenu(_:)))
        return menu
    }

    private func thumb(_ sender: NSMenuItem) -> StripView.Thumb? { sender.tag < view.thumbs.count ? view.thumbs[sender.tag] : nil }

    @objc func replaceChosen(_ sender: NSMenuItem) {
        guard let thumb = thumb(sender), let key = sender.representedObject as? String else { return }
        onAction?(.stripReplaceEntry(thumb.entryID, key: key))
    }

    @objc func presetChosen(_ sender: NSMenuItem) {
        guard let thumb = thumb(sender), let name = sender.representedObject as? String else { return }
        onAction?(.stripEntryPreset(thumb.entryID, name: name))
    }

    @objc func presetRemoved(_ sender: NSMenuItem) {
        guard let thumb = thumb(sender) else { return }
        onAction?(.stripEntryPreset(thumb.entryID, name: nil))
    }

    @objc func dayEndChosen(_ sender: NSMenuItem) {
        guard let thumb = thumb(sender) else { return }
        onDayEnd?(thumb.entryID)
    }

    @objc func dayEndRemoved(_ sender: NSMenuItem) {
        guard let thumb = thumb(sender) else { return }
        onAction?(.stripEntryDayEnd(thumb.entryID, dayEnd: nil))
    }

    @objc func shiftLeft(_ sender: NSMenuItem) {
        guard let thumb = thumb(sender) else { return }
        move(entryID: thumb.entryID, to: sender.tag - 1)
    }

    @objc func shiftRight(_ sender: NSMenuItem) {
        guard let thumb = thumb(sender) else { return }
        move(entryID: thumb.entryID, to: sender.tag + 1)
    }

    @objc func removeFromMenu(_ sender: NSMenuItem) {
        guard let thumb = thumb(sender) else { return }
        remove(entryID: thumb.entryID)
    }

    @objc func loadChosen(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String else { return }
        onAction?(.stripLoad(name))
    }

    @objc func deleteChosen(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String else { return }
        onDeleteSaved?(name)
    }

    @objc func savePressed(_ sender: Any?) { onSave?() }
    @objc func configurePressed(_ sender: Any?) { onConfigure?() }
    @objc func togglePressed(_ sender: Any?) { onAction?(.stripToggle(keys: selection)) }
    @objc func clearPressed(_ sender: Any?) { onAction?(.stripClear) }

    // MARK: - The collection view

    func numberOfSections(in collectionView: NSCollectionView) -> Int { 1 }

    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int { view.thumbs.count }

    func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let made = collectionView.makeItem(withIdentifier: StripThumbCell.identifier, for: indexPath)
        if let cell = made as? StripThumbCell, indexPath.item < view.thumbs.count {
            cell.onRemove = { [weak self] entryID in self?.remove(entryID: entryID) }
            cell.configure(view.thumbs[indexPath.item], thumbnails: thumbnails)
        }
        return made
    }

    // Drag to reorder: the entry's number travels on the pasteboard of the drag, and the drop
    // names the place.
    func collectionView(_ collectionView: NSCollectionView, pasteboardWriterForItemAt indexPath: IndexPath) -> NSPasteboardWriting? {
        guard indexPath.item < view.thumbs.count else { return nil }
        let item = NSPasteboardItem()
        item.setString(String(view.thumbs[indexPath.item].entryID), forType: Self.dragType)
        return item
    }

    func collectionView(_ collectionView: NSCollectionView, validateDrop draggingInfo: NSDraggingInfo, proposedIndexPath proposedDropIndexPath: AutoreleasingUnsafeMutablePointer<NSIndexPath>,
                        dropOperation proposedDropOperation: UnsafeMutablePointer<NSCollectionView.DropOperation>) -> NSDragOperation {
        guard draggingInfo.draggingPasteboard.availableType(from: [Self.dragType]) != nil else { return [] }
        proposedDropOperation.pointee = .before
        return .move
    }

    func collectionView(_ collectionView: NSCollectionView, acceptDrop draggingInfo: NSDraggingInfo, indexPath: IndexPath,
                        dropOperation: NSCollectionView.DropOperation) -> Bool {
        guard let text = draggingInfo.draggingPasteboard.string(forType: Self.dragType), let entryID = Int64(text),
              let from = view.thumbs.firstIndex(where: { $0.entryID == entryID }) else { return false }
        // The place counts without the dragged thumbnail itself.
        let place = indexPath.item > from ? indexPath.item - 1 : indexPath.item
        guard place != from else { return false }
        move(entryID: entryID, to: place)
        return true
    }
}

/// «Настройка плейлиста»: Wallpaper Engine's dialog. Only «ОК», as there; the model is asked once.
@MainActor
final class StripSettingsPanel: BackgroundView {
    static let size = NSSize(width: 480, height: 430)

    let modePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    let hoursField = NSTextField()
    let minutesField = NSTextField()
    let orderPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    let transitionCheckbox = NSButton(checkboxWithTitle: Text.stripSettingsTransition, target: nil, action: nil)
    let transitionField = NSTextField()
    let videoEndCheckbox = NSButton(checkboxWithTitle: Text.stripSettingsVideoEnd, target: nil, action: nil)
    let whilePausedCheckbox = NSButton(checkboxWithTitle: Text.stripSettingsWhilePaused, target: nil, action: nil)
    let beginFirstCheckbox = NSButton(checkboxWithTitle: Text.stripSettingsBeginFirst, target: nil, action: nil)
    let introCheckbox = NSButton(checkboxWithTitle: Text.stripSettingsIntro, target: nil, action: nil)
    let noteLabel = NSTextField(wrappingLabelWithString: "")
    let okButton = NSButton(title: Text.buttonOK, target: nil, action: nil)
    private let timerRow = NSStackView()
    private let orderRow = NSStackView()
    private let transitionRow = NSStackView()
    private(set) var shown: StripSettingsView?
    /// «ОК»: the settings as the controls hold them.
    var onDone: ((PlaylistOptions) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        func label(_ text: String) -> NSTextField {
            let field = NSTextField(labelWithString: text)
            field.setContentHuggingPriority(.required, for: .horizontal)
            return field
        }
        func row(_ stack: NSStackView, _ views: [NSView]) -> NSStackView {
            views.forEach(stack.addArrangedSubview)
            stack.orientation = .horizontal
            stack.alignment = .centerY
            stack.spacing = 8
            return stack
        }
        for field in [hoursField, minutesField, transitionField] {
            field.alignment = .right
            field.widthAnchor.constraint(equalToConstant: 64).isActive = true
        }
        for control in [modePopup, transitionCheckbox, beginFirstCheckbox] as [NSControl] {
            control.target = self
            control.action = #selector(controlChanged(_:))
        }
        for name in PlaylistOptions.Order.allCases.reversed() { orderPopup.addItem(withTitle: Text.stripOrderName(name)) }
        let title = NSTextField(labelWithString: Text.stripSettingsTitle)
        title.font = NSFont.systemFont(ofSize: 14, weight: .bold)
        noteLabel.font = NSFont.systemFont(ofSize: 11)
        noteLabel.textColor = .secondaryLabelColor
        noteLabel.preferredMaxLayoutWidth = Self.size.width - 48
        okButton.keyEquivalent = "\r"
        okButton.target = self
        okButton.action = #selector(okPressed(_:))
        let spacer = NSView()
        spacer.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        let buttons = NSStackView(views: [spacer, okButton])
        buttons.orientation = .horizontal
        let views: [NSView] = [
            title,
            row(NSStackView(), [label(Text.stripSettingsMode), modePopup]),
            row(timerRow, [label(Text.stripSettingsHours), hoursField, label(Text.stripSettingsMinutes), minutesField]),
            row(orderRow, [label(Text.stripSettingsOrder), orderPopup]),
            transitionCheckbox,
            row(transitionRow, [label(Text.stripSettingsTransitionTime), transitionField]),
            videoEndCheckbox, whilePausedCheckbox, beginFirstCheckbox, introCheckbox, noteLabel, buttons,
        ]
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 9
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        buttons.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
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

    /// The titles of «Сменить обои», for the self-test.
    var modeTitles: [String] { modePopup.itemTitles }

    func show(_ view: StripSettingsView) {
        shown = view
        modePopup.removeAllItems()
        for mode in view.modes { modePopup.addItem(withTitle: Text.stripModeName(mode)) }
        modePopup.selectItem(at: view.modes.firstIndex(of: view.options.mode) ?? 0)
        let minutes = max(1, view.options.intervalSeconds / 60)
        hoursField.stringValue = String(minutes / 60)
        minutesField.stringValue = String(minutes % 60)
        orderPopup.selectItem(at: view.options.order == .shuffle ? 0 : 1)
        transitionCheckbox.state = view.options.transition == .fade ? .on : .off
        transitionField.stringValue = String(Int((view.options.transitionSeconds * 1000).rounded()))
        videoEndCheckbox.state = view.options.changeOnVideoEnd ? .on : .off
        whilePausedCheckbox.state = view.options.changeWhilePaused ? .on : .off
        beginFirstCheckbox.state = view.options.beginFirst ? .on : .off
        introCheckbox.state = view.options.intro ? .on : .off
        arrange()
    }

    /// The mode the pop-up shows.
    var chosenMode: PlaylistOptions.Mode {
        guard let shown, modePopup.indexOfSelectedItem >= 0, modePopup.indexOfSelectedItem < shown.modes.count else { return .timer }
        return shown.modes[modePopup.indexOfSelectedItem]
    }

    /// What depends on the mode, as in Wallpaper Engine: the timer and its switches only for
    /// «По таймеру»; the order for the timer, the login and «Никогда».
    private func arrange() {
        let mode = chosenMode
        let switches = shown?.offersSwitches ?? false
        timerRow.isHidden = mode != .timer
        orderRow.isHidden = mode == .daytime || mode == .weekday
        transitionRow.isHidden = transitionCheckbox.state != .on
        videoEndCheckbox.isHidden = !switches || mode != .timer
        whilePausedCheckbox.isHidden = !switches || mode != .timer
        beginFirstCheckbox.isHidden = !switches || mode == .daytime || mode == .weekday
        introCheckbox.isHidden = beginFirstCheckbox.isHidden || beginFirstCheckbox.state != .on
        switch mode {
        case .daytime: noteLabel.stringValue = Text.stripSettingsDaytimeNote
        case .weekday: noteLabel.stringValue = Text.stripSettingsWeekdayNote
        case .timer: noteLabel.stringValue = Text.stripSettingsTimerRange
        default: noteLabel.stringValue = ""
        }
        noteLabel.isHidden = noteLabel.stringValue.isEmpty
    }

    /// The settings the controls hold now.
    var options: PlaylistOptions {
        var options = shown?.options ?? PlaylistOptions()
        options.mode = chosenMode
        let minutes = max(0, hoursField.integerValue) * 60 + max(0, minutesField.integerValue)
        options.intervalSeconds = min(max(minutes * 60, 60), PlaylistOptions.intervalRange.upperBound)
        options.order = orderPopup.indexOfSelectedItem == 0 ? .shuffle : .sequence
        options.transition = transitionCheckbox.state == .on ? .fade : .none
        let milliseconds = Double(max(0, transitionField.integerValue))
        options.transitionSeconds = min(max(milliseconds / 1000, PlaylistOptions.transitionRange.lowerBound), PlaylistOptions.transitionRange.upperBound)
        let switches = shown?.offersSwitches ?? false
        options.changeOnVideoEnd = switches && options.mode == .timer && videoEndCheckbox.state == .on
        options.changeWhilePaused = switches && options.mode == .timer && whilePausedCheckbox.state == .on
        options.beginFirst = switches && !beginFirstCheckbox.isHidden && beginFirstCheckbox.state == .on
        options.intro = options.beginFirst && introCheckbox.state == .on
        return options
    }

    @objc func controlChanged(_ sender: Any?) { arrange() }
    @objc func okPressed(_ sender: Any?) { onDone?(options) }
}

@MainActor
final class StripSettingsController: NSObject {
    let window: NSWindow
    let panel = StripSettingsPanel(frame: NSRect(origin: .zero, size: StripSettingsPanel.size))
    var isOpen = false

    override init() {
        window = NSWindow(contentRect: NSRect(origin: .zero, size: StripSettingsPanel.size), styleMask: [.titled], backing: .buffered, defer: true)
        super.init()
        window.title = Text.stripSettingsTitle
        window.isReleasedWhenClosed = false
        window.contentView = panel
    }
}
