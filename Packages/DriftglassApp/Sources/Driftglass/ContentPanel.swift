import AppKit
import DriftglassCore

/// A view whose origin is at the top left, for the document of a scroll view that grows downwards.
/// It paints its own background, so a picture of it made off screen looks like it does on screen.
@MainActor
final class FlippedView: NSView {
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.textBackgroundColor.setFill()
        dirtyRect.fill()
    }
}

/// The tab "Получение обоев": the steps that bring the owner's wallpapers onto this Mac through
/// his own Steam client, with buttons instead of text to retype, a live line about what the
/// read-only bridge sees arriving, and the wanted lists with their download plan.
///
/// The panel only shows the model and reports clicks; what a click does is decided by the window
/// controller, so the self-test can press the same controls.
@MainActor
final class ContentPanel: NSView {
    let scrollView = ThinScrollView()
    /// Everything the panel shows, at its full height (the scroll view shows a part of it).
    let document = FlippedView()
    private let stack = NSStackView()

    let guideButton = NSButton(title: Text.buttonOpenGuide, target: nil, action: nil)
    let openConsoleButton = NSButton(title: Text.buttonOpenConsole, target: nil, action: nil)
    let copyBaseButton = NSButton(title: Text.buttonCopyCommand, target: nil, action: nil)
    let baseStateLabel = NSTextField(wrappingLabelWithString: "")
    /// Whether the second line of `baseStateLabel` is drawn in the colour of "something to do".
    private(set) var baseWaitColoured = false
    let liveLabel = NSTextField(wrappingLabelWithString: "")
    let collectionField = NSTextField()
    let importCollectionButton = NSButton(title: Text.buttonImportCollection, target: nil, action: nil)
    let importFilesButton = NSButton(title: Text.buttonImportWantedFiles, target: nil, action: nil)
    let deleteListPopup = NSPopUpButton(frame: .zero, pullsDown: true)
    let listsLabel = NSTextField(wrappingLabelWithString: "")
    let refreshMetadataButton = NSButton(title: Text.buttonRefreshMetadata, target: nil, action: nil)
    let metadataLabel = NSTextField(labelWithString: "")
    let summaryLabel = NSTextField(wrappingLabelWithString: "")
    let copyPlanButton = NSButton(title: Text.buttonCopyPlanCommands, target: nil, action: nil)
    let batchPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    let saveCommandsButton = NSButton(title: Text.buttonSaveCommands, target: nil, action: nil)
    // Increment 9.
    /// «Перенести с Windows…».
    let windowsButton = NSButton(title: Text.buttonWindowsTransfer, target: nil, action: nil)
    /// «Подписки в Steam», «Избранное в Steam».
    let steamSubscriptionsButton = NSButton(title: Text.buttonSteamSubscriptions, target: nil, action: nil)
    let steamFavouritesButton = NSButton(title: Text.buttonSteamFavourites, target: nil, action: nil)
    /// «Скопировать пачку» and «Сбросить» (the calibration of the console).
    let copyBatchButton = NSButton(title: Text.buttonCopyBatch, target: nil, action: nil)
    let resetCalibrationButton = NSButton(title: Text.buttonResetCalibration, target: nil, action: nil)
    let calibrationLabel = NSTextField(wrappingLabelWithString: "")
    /// The plan per item: the counts, then one line per wallpaper the log speaks of.
    let progressLabel = NSTextField(wrappingLabelWithString: "")
    let progressDetailLabel = NSTextField(wrappingLabelWithString: "")

    /// Asked for when a list is chosen in the "delete a list" menu.
    var onDeleteList: ((String) -> Void)?
    private var shownLists: [String] = []

    static let batchSizes = [1, 5, 10, 25]

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        build()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { return nil }

    /// How many console lines "copy commands" takes.
    var batchSize: Int { batchPopup.selectedItem?.tag ?? 5 }

    private func heading(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = NSFont.systemFont(ofSize: 13, weight: .bold)
        return label
    }

    private func paragraph(_ text: String, secondary: Bool = false) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.isSelectable = true
        if secondary { label.textColor = .secondaryLabelColor }
        return label
    }

    private func command(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        label.isSelectable = true
        return label
    }

    private func row(_ views: [NSView]) -> NSStackView {
        let row = NSStackView(views: views)
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 10
        return row
    }

    private func separator() -> NSBox {
        let box = NSBox()
        box.boxType = .separator
        return box
    }

    private func build() {
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .bezelBorder
        scrollView.drawsBackground = true
        scrollView.backgroundColor = .textBackgroundColor
        addSubview(scrollView)

        document.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = document

        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(stack)

        let untested = paragraph(Text.contentUntested, secondary: true)
        for label in [baseStateLabel, liveLabel, listsLabel, summaryLabel] { label.isSelectable = true }
        metadataLabel.textColor = .secondaryLabelColor
        metadataLabel.lineBreakMode = .byTruncatingTail
        metadataLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        collectionField.placeholderString = Text.collectionFieldPlaceholder
        collectionField.widthAnchor.constraint(greaterThanOrEqualToConstant: 380).isActive = true
        deleteListPopup.addItem(withTitle: Text.wantedDeleteMenu)
        for size in Self.batchSizes {
            batchPopup.addItem(withTitle: Text.planBatchName(size))
            batchPopup.lastItem?.tag = size
        }
        batchPopup.selectItem(withTag: 5)

        for label in [calibrationLabel, progressLabel, progressDetailLabel] { label.isSelectable = true }
        progressDetailLabel.font = NSFont.systemFont(ofSize: 11)
        progressDetailLabel.textColor = .secondaryLabelColor
        resetCalibrationButton.toolTip = Text.resetCalibrationTip
        let windowsText = paragraph(Text.windowsSectionText, secondary: true)
        let steamPagesText = paragraph(Text.steamPagesText, secondary: true)
        let wrapped: [NSView] = [
            paragraph(Text.contentIntro), untested,
            paragraph(Text.stepConsoleText, secondary: true),
            paragraph(Text.stepBaseText, secondary: true), baseStateLabel,
            paragraph(Text.stepItemsText, secondary: true),
            liveLabel,
            paragraph(Text.wantedIntro, secondary: true), listsLabel,
            summaryLabel, paragraph(Text.planNote, secondary: true),
            windowsText, steamPagesText, calibrationLabel, progressLabel, progressDetailLabel,
        ]
        let rows: [NSView] = [
            wrapped[0], wrapped[1], guideButton,
            separator(),
            heading(Text.windowsSectionTitle), windowsText, windowsButton,
            separator(),
            heading(Text.stepConsoleTitle), wrapped[2], openConsoleButton,
            heading(Text.stepBaseTitle), wrapped[3], row([command(SteamCommands.base), copyBaseButton]), wrapped[4],
            heading(Text.stepItemsTitle), wrapped[5],
            heading(Text.stepLiveTitle), wrapped[6],
            separator(),
            heading(Text.wantedTitle), wrapped[7],
            steamPagesText, row([steamSubscriptionsButton, steamFavouritesButton]),
            row([collectionField, importCollectionButton]),
            row([importFilesButton, deleteListPopup]),
            wrapped[8],
            row([refreshMetadataButton, metadataLabel]),
            heading(Text.planTitle), wrapped[9],
            row([copyBatchButton, resetCalibrationButton]), calibrationLabel,
            row([copyPlanButton, batchPopup, saveCommandsButton]),
            wrapped[10],
            heading(Text.progressTitle), progressLabel, progressDetailLabel,
        ]
        for view in rows { stack.addArrangedSubview(view) }

        var constraints = [
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            document.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
            document.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            document.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor),
            stack.topAnchor.constraint(equalTo: document.topAnchor, constant: 12),
            stack.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -14),
            stack.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -14),
        ]
        // Paragraphs and separators take the whole width, so the text wraps inside the panel.
        for view in rows where wrapped.contains(where: { $0 === view }) || view is NSBox {
            constraints.append(view.widthAnchor.constraint(equalTo: stack.widthAnchor))
        }
        NSLayoutConstraint.activate(constraints)

        deleteListPopup.target = self
        deleteListPopup.action = #selector(deleteListChosen(_:))
    }

    @objc private func deleteListChosen(_ sender: NSPopUpButton) {
        guard let name = sender.selectedItem?.representedObject as? String else { return }
        onDeleteList?(name)
    }

    /// Draws what the model holds. `depotQuietMinutes`: how long the base files must be quiet
    /// before they are taken without an end mark of Steam.
    func update(model: AppModel, depotQuietMinutes: Int, guideAvailable: Bool) {
        // What the library holds, and, when base files lie in the Steam folder and are not
        // taken yet, why not (with the console command when typing it again is what helps:
        // the button above copies exactly that line).
        // Only the line that asks the owner to do something is coloured: the state of the
        // library is plain text, and so is a copy in the Steam folder that nobody needs.
        let waiting = Text.baseWaitLine(model.steam, base: model.base)
        let text = NSMutableAttributedString(string: Text.baseStateLine(model.base),
                                             attributes: [.foregroundColor: NSColor.labelColor, .font: baseStateLabel.font as Any])
        if let waiting {
            let colour: NSColor = Text.baseWaitNeedsCommand(model.steam, base: model.base) ? .systemOrange : .secondaryLabelColor
            text.append(NSAttributedString(string: "\n" + waiting, attributes: [.foregroundColor: colour, .font: baseStateLabel.font as Any]))
        }
        if baseStateLabel.attributedStringValue.string != text.string || baseWaitColoured != (waiting != nil && Text.baseWaitNeedsCommand(model.steam, base: model.base)) {
            baseStateLabel.attributedStringValue = text
            baseWaitColoured = waiting != nil && Text.baseWaitNeedsCommand(model.steam, base: model.base)
        }
        liveLabel.stringValue = Text.steamLiveLine(model.steam, checked: model.steamChecked, lastNote: model.lastSteamNote,
                                                    depotQuietMinutes: depotQuietMinutes, baseReasonsShownAbove: waiting != nil)
        listsLabel.stringValue = Text.wantedListsText(model.wanted)
        summaryLabel.stringValue = Text.wantedSummaryText(model.wanted)
        metadataLabel.stringValue = model.wanted.lists.isEmpty && model.missingCount == 0 ? "" : Text.metadataNeeded(model.wanted)
        refreshMetadataButton.isEnabled = !model.metadataRunning
        importCollectionButton.isEnabled = !model.isBusy
        copyPlanButton.isEnabled = !model.wanted.lists.isEmpty
        copyBatchButton.isEnabled = !model.wanted.lists.isEmpty
        resetCalibrationButton.isEnabled = model.calibration.mode != .unknown || model.pendingBatch != nil
        calibrationLabel.stringValue = Text.calibrationLine(model.calibration, pending: model.pendingBatch)
        progressLabel.stringValue = Text.downloadProgressLine(model.downloadReport)
        let detail = Text.downloadProgressDetail(model.downloadReport)
        progressDetailLabel.stringValue = detail
        progressDetailLabel.isHidden = detail.isEmpty
        windowsButton.isEnabled = !model.windows.working
        saveCommandsButton.isEnabled = !model.wanted.lists.isEmpty
        guideButton.isEnabled = guideAvailable
        guideButton.toolTip = guideAvailable ? nil : Text.guideNotFound

        let names = model.wanted.lists.map(\.name)
        if names != shownLists {
            shownLists = names
            while deleteListPopup.numberOfItems > 1 { deleteListPopup.removeItem(at: deleteListPopup.numberOfItems - 1) }
            for list in model.wanted.lists {
                deleteListPopup.addItem(withTitle: Text.wantedDeleteItem(Text.wantedListName(list.name, kind: list.kind)))
                deleteListPopup.lastItem?.representedObject = list.name
            }
        }
        deleteListPopup.isEnabled = !names.isEmpty
    }
}
