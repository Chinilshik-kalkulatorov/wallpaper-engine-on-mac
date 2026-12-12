import AppKit
import DriftglassCore

/// One declared property in the settings panel: its label and the control that fits its kind. A
/// kind that cannot be changed yet is shown with its value and a line that says so.
@MainActor
final class PropertyRow: NSView {
    let name: String
    private(set) var property: PropertyDescription
    private let titleLabel = NSTextField(labelWithString: "")
    let valueLabel = NSTextField(labelWithString: "")
    /// 1.1.1 touch-up: Wallpaper Engine's small picture in front of the name (its own options).
    private let iconView = NSImageView()
    /// The name of a slider row wraps to its column's width.
    private var wrapsName = false

    override func layout() {
        super.layout()
        guard wrapsName else { return }
        let width = titleLabel.frame.width
        if width > 0, abs(titleLabel.preferredMaxLayoutWidth - width) > 0.5 {
            titleLabel.preferredMaxLayoutWidth = width
            titleLabel.invalidateIntrinsicContentSize()
        }
    }
    var icon: String? { didSet { renderIcon() } }
    private(set) var slider: NSSlider?
    private(set) var checkbox: NSButton?
    private(set) var colourWell: NSColorWell?
    private(set) var popup: NSPopUpButton?
    private(set) var field: NSTextField?
    /// Called with the value the owner chose.
    var onChange: ((String, PropertyValue) -> Void)?
    /// A value the owner chose that the model has not answered for yet.
    private(set) var pending: PropertyValue?
    private var colourTimer: Timer?
    /// True while the mouse drags the slider: the model's value must not move the knob then.
    private var dragging = false
    /// How the value beside a slider or a colour is worded (a playback option: «70 %», «1,5×»);
    /// nil shows the plain number.
    private let valueFormatter: ((PropertyValue) -> String)?
    /// Why the control is disabled, when it is.
    private(set) var disabledReason: String?
    /// Round 3: «Выбрать…» and «Очистить» of a `file` or `directory` property of a web wallpaper,
    /// shown while the agent takes a file or folder of this Mac (`web-user-files`).
    private(set) var chooseButton: NSButton?
    private(set) var clearButton: NSButton?
    private var choiceOffered = false
    /// Called with the property's name and whether it wants a folder; nil path clears it.
    var onChooseFile: ((String, Bool) -> Void)?
    var onClearFile: ((String) -> Void)?

    init(_ property: PropertyDescription, valueFormatter: ((PropertyValue) -> String)? = nil) {
        name = property.name
        self.property = property
        self.valueFormatter = valueFormatter
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        build()
        show(property.value)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { return nil }

    private func fill(_ view: NSView) {
        view.translatesAutoresizingMaskIntoConstraints = false
        addSubview(view)
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: topAnchor),
            view.bottomAnchor.constraint(equalTo: bottomAnchor),
            view.leadingAnchor.constraint(equalTo: leadingAnchor),
            view.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    private func line(_ views: [NSView]) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.distribution = .fill
        stack.spacing = 8
        return stack
    }

    /// 1.1.1 touch-up (the owner's word, Wallpaper Engine's panel): the name at the left, what
    /// changes it at the right, on one line.
    private func nameAndControl(_ control: NSView, value: NSView? = nil, fixedName: Bool = false) -> NSStackView {
        let gap = NSView()
        gap.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        gap.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        var views: [NSView] = [iconView, titleLabel]
        if !fixedName { views.append(gap) }
        views.append(control)
        if let value { views.append(value) }
        return line(views)
    }

    private func renderIcon() {
        guard let icon, let image = NSImage(systemSymbolName: icon, accessibilityDescription: nil) else {
            iconView.isHidden = true
            return
        }
        iconView.image = image.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 12, weight: .regular))
        iconView.contentTintColor = .secondaryLabelColor
        iconView.isHidden = false
    }

    private func column(_ views: [NSView]) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 3
        for view in views { view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        return stack
    }

    private func build() {
        titleLabel.stringValue = property.label
        // 1.1.1 touch-up: a name that does not fit is read in full in its tip.
        titleLabel.toolTip = property.label
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        valueLabel.textColor = .secondaryLabelColor
        valueLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        valueLabel.setContentHuggingPriority(.required, for: .horizontal)
        valueLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.widthAnchor.constraint(equalToConstant: 18).isActive = true
        iconView.isHidden = true

        switch property.control {
        case .heading:
            // A group heading (no type) is bold; a label of type "text" is plain.
            titleLabel.font = NSFont.systemFont(ofSize: 12, weight: property.type == "text" ? .regular : .semibold)
            titleLabel.textColor = property.type == "text" ? .secondaryLabelColor : .labelColor
            titleLabel.lineBreakMode = .byWordWrapping
            titleLabel.maximumNumberOfLines = 3
            fill(titleLabel)
        case .toggle:
            // The name at the left, the box at the right (Wallpaper Engine's «Отразить ☐»).
            let box = NSButton(checkboxWithTitle: "", target: self, action: #selector(toggled(_:)))
            box.toolTip = property.name
            box.setAccessibilityLabel(property.label)
            box.setContentHuggingPriority(.required, for: .horizontal)
            checkbox = box
            fill(nameAndControl(box))
        case .slider(let minimum, let maximum, let whole):
            let control = NSSlider(value: minimum, minValue: minimum, maxValue: maximum, target: self, action: #selector(slid(_:)))
            control.isContinuous = true
            if whole, maximum - minimum <= 40 {
                control.numberOfTickMarks = Int(maximum - minimum) + 1
                control.allowsTickMarkValuesOnly = true
            }
            slider = control
            // One line: the name, the slider, the value (Wallpaper Engine's «Громкость ——●—— 50»).
            control.setContentHuggingPriority(.defaultLow, for: .horizontal)
            control.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            control.controlSize = .small
            valueLabel.alignment = .right
            // Review fix: a short value does not fight the value column's least width.
            valueLabel.setContentHuggingPriority(.defaultHigh, for: .horizontal)
            valueLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 34).isActive = true
            // The names make one column (40 % of the row); a long one takes two lines, and its
            // tip says it whole. Review fix: tied to the row only once the label is in it.
            titleLabel.lineBreakMode = .byWordWrapping
            titleLabel.maximumNumberOfLines = 2
            titleLabel.cell?.truncatesLastVisibleLine = true
            titleLabel.setContentCompressionResistancePriority(.defaultHigh, for: .vertical)
            wrapsName = true
            fill(nameAndControl(control, value: valueLabel, fixedName: true))
            titleLabel.widthAnchor.constraint(equalTo: widthAnchor, multiplier: 0.4).isActive = true
        case .number:
            let input = NSTextField()
            input.target = self
            input.action = #selector(numberEntered(_:))
            input.alignment = .right
            input.widthAnchor.constraint(equalToConstant: 90).isActive = true
            field = input
            fill(nameAndControl(input))
        case .colour:
            let well = NSColorWell()
            well.target = self
            well.action = #selector(colourChosen(_:))
            well.widthAnchor.constraint(equalToConstant: 44).isActive = true
            well.heightAnchor.constraint(equalToConstant: 24).isActive = true
            colourWell = well
            // Only the swatch, as in the Windows version; the numbers stay in the label's text
            // (and the value in its tooltip) for whoever reads them.
            valueLabel.isHidden = true
            fill(nameAndControl(well))
        case .choice:
            let menu = NSPopUpButton(frame: .zero, pullsDown: false)
            for option in property.options { menu.addItem(withTitle: option.label.isEmpty ? option.value.plainText : option.label) }
            menu.target = self
            menu.action = #selector(chosen(_:))
            menu.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            menu.widthAnchor.constraint(lessThanOrEqualToConstant: 170).isActive = true
            popup = menu
            fill(nameAndControl(menu))
        case .text:
            let input = NSTextField()
            input.target = self
            input.action = #selector(textEntered(_:))
            input.lineBreakMode = .byTruncatingTail
            field = input
            fill(column([titleLabel, input]))
        case .notEditable:
            valueLabel.font = NSFont.systemFont(ofSize: 11)
            valueLabel.lineBreakMode = .byTruncatingTail
            valueLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
            valueLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            titleLabel.textColor = .secondaryLabelColor
            if property.type == "file" || property.type == "directory" {
                let choose = NSButton(title: Text.fileChooseButton, target: self, action: #selector(choosePressed(_:)))
                let clear = NSButton(title: Text.fileClearButton, target: self, action: #selector(clearPressed(_:)))
                for button in [choose, clear] {
                    button.controlSize = .small
                    button.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
                    button.isHidden = true
                }
                chooseButton = choose
                clearButton = clear
                fill(column([titleLabel, valueLabel, line([choose, clear])]))
            } else {
                fill(column([titleLabel, valueLabel]))
            }
        }
    }

    /// The control of this row, whichever kind it is.
    var control: NSControl? { slider ?? checkbox ?? colourWell ?? popup ?? field }

    var isControlEnabled: Bool { control?.isEnabled ?? false }

    /// Disables the control with the reason as its tooltip (a playback option the renderer does
    /// not take, a rule of an agent that has none), or enables it again.
    func setEnabled(_ enabled: Bool, reason: String?) {
        disabledReason = enabled ? nil : reason
        control?.isEnabled = enabled
        control?.toolTip = enabled ? property.name : reason
        titleLabel.textColor = enabled ? .labelColor : .disabledControlTextColor
        titleLabel.toolTip = enabled ? property.label : reason
    }

    private func numberLabel(_ number: Double) -> String {
        valueFormatter?(.number(number)) ?? PropertyDescription.numberText(number)
    }

    /// True while the owner is typing into this row's field.
    private var isBeingEdited: Bool { field?.currentEditor() != nil }

    /// Takes the value in force from the model. A value the owner has just chosen is kept on
    /// screen until the model has answered for it (`busy` false), so the control does not jump.
    func update(_ newProperty: PropertyDescription, busy: Bool) {
        // The choices of a menu can change (the colour tables of the base files).
        if case .choice = newProperty.control, let popup, newProperty.options != property.options {
            popup.removeAllItems()
            for option in newProperty.options { popup.addItem(withTitle: option.label.isEmpty ? option.value.plainText : option.label) }
        }
        property = newProperty
        // The range of a slider can change with what shows (the rates of a scene's engine).
        if case .slider(let minimum, let maximum, _) = newProperty.control, let slider, !dragging,
           slider.minValue != minimum || slider.maxValue != maximum {
            slider.minValue = minimum
            slider.maxValue = maximum
        }
        if pending != nil, busy { return }
        pending = nil
        // A control the owner has his hand on keeps what he sees: a field he types into, a slider
        // he drags, a colour that is still on its way.
        if isBeingEdited || dragging || colourTimer != nil { return }
        show(newProperty.value)
    }

    private func show(_ value: PropertyValue?) {
        switch property.control {
        case .heading:
            break
        case .toggle:
            if case .bool(let flag)? = value { checkbox?.state = flag ? .on : .off }
        case .slider:
            if case .number(let number)? = value {
                slider?.doubleValue = number
                valueLabel.stringValue = numberLabel(number)
            }
        case .number:
            if case .number(let number)? = value { field?.stringValue = PropertyDescription.numberText(number) }
        case .colour:
            if case .string(let text)? = value, let parts = PropertyDescription.colourComponents(text) {
                colourWell?.color = NSColor(srgbRed: parts[0], green: parts[1], blue: parts[2], alpha: 1)
                // Two decimals are what can be told apart; the whole number is in the tooltip.
                valueLabel.stringValue = Text.colourValue(text)
                valueLabel.toolTip = text
            }
        case .choice:
            if let value, let index = property.options.firstIndex(where: { $0.value == value }) { popup?.selectItem(at: index) }
        case .text:
            if case .string(let text)? = value { field?.stringValue = text }
        case .notEditable where choiceOffered:
            var chosen: String?
            if case .string(let text)? = value, !text.isEmpty, text.hasPrefix("/") { chosen = text }
            valueLabel.stringValue = Text.filePropertyValue(chosen)
            valueLabel.toolTip = chosen
            titleLabel.textColor = .labelColor
            clearButton?.isHidden = chosen == nil
        case .notEditable:
            var parts = [Text.propertyNotEditable(type: property.type)]
            if let value, !value.plainText.isEmpty { parts.append(Text.propertyCurrentValue(DisplayText.clean(value.plainText, limit: 60))) }
            valueLabel.stringValue = parts.joined(separator: " · ")
            valueLabel.toolTip = valueLabel.stringValue
        }
    }

    /// Round 3: shows or hides «Выбрать…» for a file or folder property.
    func offerFileChoice(_ offered: Bool) {
        guard chooseButton != nil, offered != choiceOffered else { return }
        choiceOffered = offered
        chooseButton?.isHidden = !offered
        if !offered { clearButton?.isHidden = true }
        show(property.value)
    }

    @objc private func choosePressed(_ sender: Any?) { onChooseFile?(name, property.type == "directory") }
    @objc private func clearPressed(_ sender: Any?) { onClearFile?(name) }

    private func commit(_ value: PropertyValue) {
        pending = value
        onChange?(name, value)
    }

    @objc private func toggled(_ sender: NSButton) {
        commit(.bool(sender.state == .on))
    }

    /// The slider reports while it is dragged: the number beside it follows, and the value is
    /// sent when the mouse lets go (or at once for a key press or a click on the track).
    @objc private func slid(_ sender: NSSlider) {
        var raw = sender.doubleValue
        // A slider of fractions without a declared step moves in thousandths, not in the noise
        // of the mouse position.
        if property.fraction != false, property.step == nil { raw = (raw * 1000).rounded() / 1000 }
        let value = property.accepted(.number(raw)) ?? .number(raw)
        if case .number(let number) = value { valueLabel.stringValue = numberLabel(number) }
        if let event = NSApp.currentEvent, event.type == .leftMouseDragged || event.type == .leftMouseDown {
            dragging = true
            return
        }
        dragging = false
        if case .number(let number) = value { sender.doubleValue = number }
        commit(value)
    }

    @objc private func numberEntered(_ sender: NSTextField) {
        let text = sender.stringValue.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard let number = Double(text), number.isFinite else {
            show(property.value)
            return
        }
        commit(.number(number))
    }

    /// The colour panel reports every movement; the last colour is sent once it has stood still
    /// for a moment.
    @objc private func colourChosen(_ sender: NSColorWell) {
        valueLabel.stringValue = Self.colourText(sender.color)
        colourTimer?.invalidate()
        colourTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.flushColour() }
        }
    }

    /// Sends a colour that is still waiting for the panel to stand still.
    func flushColour() {
        guard let well = colourWell, colourTimer != nil else { return }
        colourTimer?.invalidate()
        colourTimer = nil
        commit(.string(Self.colourText(well.color)))
    }

    /// "r g b" with components from 0 to 1 in sRGB, three decimals: the form Wallpaper Engine stores.
    static func colourText(_ colour: NSColor) -> String {
        let converted = colour.usingColorSpace(.sRGB) ?? colour
        return [converted.redComponent, converted.greenComponent, converted.blueComponent]
            .map { PropertyDescription.numberText((min(1, max(0, Double($0))) * 1000).rounded() / 1000) }.joined(separator: " ")
    }

    @objc private func chosen(_ sender: NSPopUpButton) {
        let index = sender.indexOfSelectedItem
        guard index >= 0, index < property.options.count else { return }
        commit(property.options[index].value)
    }

    @objc private func textEntered(_ sender: NSTextField) {
        guard .string(sender.stringValue) != property.value else { return }
        commit(.string(sender.stringValue))
    }
}

/// The settings of the wallpaper chosen in the grid, in the order of the Windows version
/// (increment 6): what it is (and, for a Workshop file, author, type and size, tags with the
/// content rating, favourite, the Workshop actions), «Свойства» with «Цветовая схема», the
/// options of Wallpaper Engine and then the wallpaper's own properties; «Звук и воспроизведение»
/// with the sound, the loudness, the network switch of a page, the frame-rate limit and the
/// engine of a scene; «Пресеты Мастерской»; «Ваши пресеты».
///
/// The panel draws `SettingsView` and reports what the owner changed as model actions; it holds no
/// state of its own except what is on its way to the model.
@MainActor
final class SettingsPanel: NSView {
    private let scrollView = ThinScrollView()
    let document = FlippedView()
    private let stack = NSStackView()
    /// 1.1.0: a side panel; the winter skin gives its top edge a snow cap.
    var capped: Bool {
        get { scrollView.capped }
        set { scrollView.capped = newValue }
    }
    private let heading = NSTextField(labelWithString: Text.settingsTitle)
    let titleLabel = NSTextField(wrappingLabelWithString: "")
    let stateLabel = NSTextField(wrappingLabelWithString: "")
    /// «Реагирует на звук», for a wallpaper that reads the sound.
    let readsAudioLabel = NSTextField(labelWithString: "♪ " + Text.readsAudioLine)
    let soundCheckbox = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    /// 1.1.1 touch-up: «Звук» as the other rows: the name at the left, the box at the right.
    private let soundNameLabel = NSTextField(labelWithString: Text.checkboxItemSound)
    private(set) lazy var soundRow: NSStackView = {
        let icon = NSImageView(image: NSImage(systemSymbolName: "speaker.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 12, weight: .regular)) ?? NSImage())
        icon.contentTintColor = .secondaryLabelColor
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.widthAnchor.constraint(equalToConstant: 18).isActive = true
        soundNameLabel.toolTip = Text.itemSoundTip
        let gap = NSView()
        gap.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        let row = NSStackView(views: [icon, soundNameLabel, gap, soundCheckbox])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 8
        return row
    }()
    let networkCheckbox = NSButton(checkboxWithTitle: Text.checkboxNetwork, target: nil, action: nil)
    let networkLabel = NSTextField(wrappingLabelWithString: "")
    private let propertiesHeading = NSTextField(labelWithString: Text.propertiesHeading)
    let resetButton = NSButton(title: Text.buttonReset, target: nil, action: nil)
    let noteLabel = NSTextField(wrappingLabelWithString: "")
    private let propertiesStack = NSStackView()
    private let separators = [NSBox(), NSBox(), NSBox(), NSBox()]
    private(set) var rows: [PropertyRow] = []
    private var shape = ""
    private(set) var shownItemID: String?

    // «Цветовая схема»: the wallpaper's `schemecolor`, at the head of «Свойства».
    private let schemeHolder = NSStackView()
    private(set) var schemeRow: PropertyRow?
    private var schemeShape = ""

    // The Workshop details (increment 6).
    let workshopBox = NSStackView()
    let kindSizeLabel = NSTextField(labelWithString: "")
    let authorLabel = NSTextField(labelWithString: "")
    let tagsLabel = NSTextField(wrappingLabelWithString: "")
    let updatedLabel = NSTextField(labelWithString: "")
    let favouriteCheckbox = NSButton(checkboxWithTitle: Text.favouriteCheckbox, target: nil, action: nil)
    let openInWorkshopButton = NSButton(title: Text.buttonOpenInWorkshop, target: nil, action: nil)
    let copyLinkButton = NSButton(title: Text.buttonCopyLink, target: nil, action: nil)
    let unsubscribeButton = NSButton(title: Text.buttonUnsubscribe, target: nil, action: nil)
    let authorWorksButton = NSButton(title: Text.buttonAuthorWorks, target: nil, action: nil)

    // 1.1.1 touch-up: the head of the details as Wallpaper Engine has it. The author with the
    // avatar and, at the right, the number of the author's files; the kind with the green trophy
    // and «Реагирует на звук» beside it; the tags as pills; the stars and the heart; «✓ Вы
    // подписаны», Steam and «≡». The buttons of before that are not in it (copy the link, the
    // author's files) are entries of «≡».
    let avatarView = ThumbnailView()
    let authorNameButton = LinkLabel(labelWithString: "")
    let worksButton = NSButton(title: "", target: nil, action: nil)
    let authorRow = NSStackView()
    let metaRow = NSStackView()
    /// 1.1.1 touch-up: a wallpaper its author removed from the Workshop says so in red.
    let goneLabel = NSTextField(wrappingLabelWithString: "")
    let tagPills = TagPillsView(maxWidth: SettingsPanel.width - 24)
    let starsLabel = NSTextField(labelWithString: "")
    let heartButton = NSButton(title: "", target: nil, action: nil)
    let starsRow = NSStackView()
    let moreButton = NSButton(title: "", target: nil, action: nil)
    let subscribeRow = NSStackView()
    private(set) var isFavourite = false
    private(set) var isSubscribed = false
    private var subscribeWorkshopID: String?
    /// The menu of «≡» for the shown wallpaper (the window builds it: the tile's own menu).
    var menuForItem: ((String) -> NSMenu?)?
    /// Loads the author's avatar (the window's picture store).
    var loadPicture: ((String, @escaping @MainActor (NSImage?) -> Void) -> NSImage?)?
    private var avatarAddress: String?
    /// The menu «≡» showed last (for the self-test).
    private(set) var lastMoreMenu: NSMenu?
    /// False in the self-test: «≡» and «?» build what they show without showing it.
    var popsUp = true

    // Playback options: the options of Wallpaper Engine under «Свойства», the loudness, the
    // frame-rate limit and the engine under «Звук и воспроизведение».
    private let playbackHeading = NSTextField(labelWithString: Text.soundAndPlaybackHeading)
    let resetOptionsButton = NSButton(title: Text.buttonResetOptions, target: nil, action: nil)
    private(set) var optionRows: [OptionName: PropertyRow] = [:]
    private let engineLabel = NSTextField(labelWithString: Text.engineLabel)
    let enginePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private var engineRow = NSStackView()
    let engineStatusLabel = NSTextField(wrappingLabelWithString: "")
    /// A scene that loaded and draws one flat colour: said in words, with what to do about it
    /// (the other engine). Right under the state line, where it cannot be missed.
    let blankLabel = NSTextField(wrappingLabelWithString: "")
    /// Why option controls are disabled, what is not offered, and which changes start the
    /// wallpaper over: under the options of «Свойства».
    let playbackNoteLabel = NSTextField(wrappingLabelWithString: "")
    private var engineChoices: [EngineView.Choice] = []

    // «Пресеты Мастерской» and «Ваши пресеты».
    private let workshopPresetsHeading = NSTextField(labelWithString: Text.workshopPresetsHeading)
    let workshopPresetsButton = NSButton(title: Text.buttonWorkshopPresets, target: nil, action: nil)
    private let presetsHeading = NSTextField(labelWithString: Text.presetsHeading)
    let loadPresetButton = NSPopUpButton(frame: .zero, pullsDown: true)
    let savePresetButton = NSButton(title: Text.buttonPresetSave, target: nil, action: nil)
    let applyToAllButton = NSButton(title: Text.buttonApplyToAll, target: nil, action: nil)
    let shareButton = NSButton(title: Text.buttonShareJSON, target: nil, action: nil)
    let resetAllButton = NSButton(title: Text.buttonResetAll, target: nil, action: nil)
    let presetsLabel = NSTextField(wrappingLabelWithString: "")
    // 1.1.1 touch-up: «Пресеты» as in Wallpaper Engine: «Обзор» «?», then «Загрузить»
    // «Сохранить» «▾» (applying to all, sharing and resetting are the entries of «▾»).
    private let presetsBlockHeading = NSTextField(labelWithString: Text.presetsBlockHeading)
    let presetsHelpButton = NSButton(title: "?", target: nil, action: nil)
    let presetsMoreButton = NSPopUpButton(frame: .zero, pullsDown: true)
    private var presetsRows: [NSView] = []
    private var presetRows: [NSView] = []
    private var shownPresets: [String] = []

    func optionRow(_ name: OptionName) -> PropertyRow? { optionRows[name] }

    /// The options under «Свойства», in the order of the Windows version (round 2 of increment
    /// 11: «Громкость» is one of them).
    static let propertyOptions: [OptionName] = OptionName.propertySection
    /// Our own rows, in the closed group at the end.
    static let playbackOptions: [OptionName] = OptionName.playbackSection

    // Round 2 of increment 11.
    /// The preview of the chosen wallpaper, at the top of the panel.
    let previewView = ThumbnailView()
    private var previewPath: String?
    /// «Дополнительно (Mac)»: our own rows (network, frame limit, engine), closed until it is clicked.
    let ownGroupButton = DisclosureButton(title: "", target: nil, action: nil)
    private(set) var ownGroupOpen = false
    private let ownGroupStack = NSStackView()
    /// The groups of the wallpaper's own properties: the header and the rows it folds.
    private(set) var groupButtons: [String: DisclosureButton] = [:]
    private var groupMembers: [String: [NSView]] = [:]
    private var openGroups: Set<String> = []

    /// 1.1.1 touch-up: the small pictures Wallpaper Engine puts in front of its options.
    static func optionIcon(_ name: OptionName) -> String? {
        switch name {
        case .volume: return "speaker.wave.2.fill"
        case .rate: return "play.fill"
        case .scaling: return "photo"
        case .background: return "rectangle.inset.filled"
        case .flip: return "arrow.left.arrow.right"
        case .filter: return "camera.filters"
        case .color: return "slider.horizontal.3"
        case .brightness: return "sun.max"
        case .contrast: return "circle.lefthalf.filled"
        case .saturation: return "drop"
        case .hue: return "paintpalette"
        case .filterStrength: return "dial.low"
        case .position, .panX, .panY: return "arrow.up.and.down.and.arrow.left.and.right"
        case .zoom: return "plus.magnifyingglass"
        case .audio: return "waveform"
        case .parallax: return "move.3d"
        case .fps: return "speedometer"
        }
    }

    /// What an option is built from: the same row as a declared property of that kind.
    static func optionDescription(_ name: OptionName) -> PropertyDescription {
        let label = Text.optionLabel(name)
        switch name {
        case .volume:
            return PropertyDescription(name: name.rawValue, type: "slider", label: label, settable: true, value: .number(1),
                                       min: OptionValues.volumeRange.lowerBound, max: OptionValues.volumeRange.upperBound, step: 0.01, fraction: true)
        case .rate:
            // Wallpaper Engine's 10 to 200 %, in steps of 5 %.
            return PropertyDescription(name: name.rawValue, type: "slider", label: label, settable: true, value: .number(1),
                                       min: OptionValues.panelRateRange.lowerBound, max: OptionValues.panelRateRange.upperBound, step: 0.05, fraction: true)
        case .scaling:
            return PropertyDescription(name: name.rawValue, type: "combo", label: label, settable: true, value: .string("fill"),
                                       options: OptionValues.scalings.map { .init(label: Text.scalingName($0), value: .string($0)) })
        case .background:
            return PropertyDescription(name: name.rawValue, type: "color", label: label, settable: true, value: .string("0 0 0"))
        case .flip, .color:
            return PropertyDescription(name: name.rawValue, type: "bool", label: label, settable: true, value: .bool(false))
        case .position, .panX, .panY:
            return PropertyDescription(name: name.rawValue, type: "slider", label: label, settable: true, value: .number(50),
                                       min: OptionValues.percentRange.lowerBound, max: OptionValues.percentRange.upperBound, fraction: false)
        case .zoom:
            return PropertyDescription(name: name.rawValue, type: "slider", label: label, settable: true, value: .number(100),
                                       min: OptionValues.zoomRange.lowerBound, max: OptionValues.zoomRange.upperBound, fraction: false)
        case .audio:
            return PropertyDescription(name: name.rawValue, type: "bool", label: label, settable: true, value: .bool(true))
        case .parallax:
            return PropertyDescription(name: name.rawValue, type: "bool", label: label, settable: true, value: .bool(true))
        case .fps:
            return PropertyDescription(name: name.rawValue, type: "slider", label: label, settable: true, value: .number(Double(OptionValues.defaultFrameRate)),
                                       min: Double(OptionValues.fpsRange.lowerBound), max: Double(OptionValues.fpsRange.upperBound), fraction: false)
        case .brightness, .contrast, .saturation, .hue:
            return PropertyDescription(name: name.rawValue, type: "slider", label: label, settable: true, value: .number(50),
                                       min: OptionValues.percentRange.lowerBound, max: OptionValues.percentRange.upperBound, fraction: false)
        case .filterStrength:
            return PropertyDescription(name: name.rawValue, type: "slider", label: label, settable: true, value: .number(100),
                                       min: OptionValues.percentRange.lowerBound, max: OptionValues.percentRange.upperBound, fraction: false)
        case .filter:
            return PropertyDescription(name: name.rawValue, type: "combo", label: label, settable: true, value: .string(""),
                                       options: [.init(label: Text.filterNone, value: .string(""))])
        }
    }

    var onAction: ((AppModel.Action) -> Void)?
    /// Round 3: «Выбрать…» of a file or folder property: the window asks with an open panel.
    var onChooseFile: ((_ itemID: String, _ name: String, _ folder: Bool) -> Void)?
    /// What needs a question, a file or the clipboard first (the window does that).
    var onPresetRequest: ((PresetRequest) -> Void)?

    static let width: CGFloat = 330

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        build()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { return nil }

    private func small(_ button: NSButton, _ action: Selector, tip: String? = nil) {
        button.controlSize = .small
        button.bezelStyle = .rounded
        button.target = self
        button.action = action
        button.toolTip = tip
        button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    }

    private func pair(_ left: NSView, _ right: NSView) -> NSStackView {
        let row = NSStackView(views: [left, right])
        row.orientation = .horizontal
        row.distribution = .fillEqually
        row.spacing = 6
        return row
    }

    private func headingRow(_ label: NSTextField, _ button: NSButton?) -> NSStackView {
        label.font = NSFont.systemFont(ofSize: 12, weight: .bold)
        let spacer = NSView()
        spacer.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        let row = NSStackView(views: [label, spacer] + (button.map { [$0] } ?? []))
        row.orientation = .horizontal
        row.alignment = .centerY
        return row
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

        heading.font = NSFont.systemFont(ofSize: 13, weight: .bold)
        titleLabel.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        titleLabel.maximumNumberOfLines = 2
        stateLabel.font = NSFont.systemFont(ofSize: 11)
        stateLabel.textColor = .secondaryLabelColor
        readsAudioLabel.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        readsAudioLabel.textColor = .systemTeal
        readsAudioLabel.toolTip = Text.readsAudioTip
        readsAudioLabel.isHidden = true
        networkLabel.font = NSFont.systemFont(ofSize: 11)
        networkLabel.textColor = .secondaryLabelColor
        networkLabel.isSelectable = true
        noteLabel.font = NSFont.systemFont(ofSize: 11)
        noteLabel.textColor = .secondaryLabelColor
        noteLabel.isSelectable = true
        soundCheckbox.toolTip = Text.itemSoundTip
        soundCheckbox.setAccessibilityLabel(Text.checkboxItemSound)
        networkCheckbox.toolTip = Text.networkTip
        resetButton.toolTip = Text.resetTip
        resetButton.controlSize = .small
        resetButton.bezelStyle = .rounded
        for box in separators { box.boxType = .separator }

        // The Workshop details.
        for label in [kindSizeLabel, authorLabel, updatedLabel] {
            label.font = NSFont.systemFont(ofSize: 11)
            label.textColor = .secondaryLabelColor
            label.lineBreakMode = .byTruncatingTail
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        authorLabel.toolTip = Text.authorTip
        tagsLabel.font = NSFont.systemFont(ofSize: 11)
        tagsLabel.textColor = .secondaryLabelColor
        tagsLabel.maximumNumberOfLines = 3
        favouriteCheckbox.controlSize = .small
        favouriteCheckbox.target = self
        favouriteCheckbox.action = #selector(favouriteToggled(_:))
        small(openInWorkshopButton, #selector(openInWorkshopPressed(_:)))
        small(copyLinkButton, #selector(copyLinkPressed(_:)))
        small(unsubscribeButton, #selector(unsubscribePressed(_:)), tip: Text.unsubscribeTip)
        small(authorWorksButton, #selector(authorWorksPressed(_:)))
        buildHead()

        playbackHeading.font = NSFont.systemFont(ofSize: 12, weight: .bold)
        resetOptionsButton.toolTip = Text.resetOptionsTip
        resetOptionsButton.controlSize = .small
        resetOptionsButton.bezelStyle = .rounded
        resetOptionsButton.target = self
        resetOptionsButton.action = #selector(resetOptionsPressed(_:))
        for name in OptionName.allCases {
            let formatter: ((PropertyValue) -> String)? = [.scaling, .flip, .color, .parallax, .filter, .audio].contains(name) ? nil : { Text.optionValue(name, $0) }
            let row = PropertyRow(Self.optionDescription(name), valueFormatter: formatter)
            row.onChange = { [weak self] _, value in
                guard let self, let itemID = self.shownItemID else { return }
                self.onAction?(.setOption(itemID: itemID, name: name, value: value))
            }
            optionRows[name] = row
        }
        for (name, row) in optionRows { row.icon = Self.optionIcon(name) }
        optionRows[.filter]?.toolTip = Text.filterTip
        optionRows[.color]?.toolTip = Text.colourTip
        optionRows[.parallax]?.toolTip = Text.parallaxTip
        engineLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        enginePopup.target = self
        enginePopup.action = #selector(engineChosen(_:))
        enginePopup.toolTip = Text.engineTip
        enginePopup.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        enginePopup.widthAnchor.constraint(lessThanOrEqualToConstant: 190).isActive = true
        engineRow = NSStackView(views: [engineLabel, enginePopup])
        engineRow.orientation = .horizontal
        engineRow.alignment = .centerY
        engineRow.spacing = 8
        for label in [engineStatusLabel, playbackNoteLabel, presetsLabel] {
            label.font = NSFont.systemFont(ofSize: 11)
            label.textColor = .secondaryLabelColor
            label.isSelectable = true
        }
        blankLabel.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        blankLabel.textColor = .systemOrange
        blankLabel.isSelectable = true
        blankLabel.isHidden = true

        soundCheckbox.target = self
        soundCheckbox.action = #selector(soundToggled(_:))
        networkCheckbox.target = self
        networkCheckbox.action = #selector(networkToggled(_:))
        resetButton.target = self
        resetButton.action = #selector(resetPressed(_:))

        schemeHolder.orientation = .vertical
        schemeHolder.alignment = .leading
        propertiesStack.orientation = .vertical
        propertiesStack.alignment = .leading
        propertiesStack.spacing = 9

        // «Пресеты».
        small(workshopPresetsButton, #selector(workshopPresetsPressed(_:)), tip: Text.workshopPresetsTip)
        workshopPresetsButton.title = Text.workshopPresetsBrowse
        workshopPresetsButton.image = Self.steamIcon(size: 14)
        workshopPresetsButton.imagePosition = .imageLeading
        workshopPresetsButton.imageHugsTitle = true
        small(presetsHelpButton, #selector(presetsHelpPressed(_:)), tip: Text.presetsHelpTip)
        presetsHelpButton.image = NSImage(systemSymbolName: "questionmark", accessibilityDescription: Text.presetsHelpTip)
        presetsHelpButton.imagePosition = .imageOnly
        presetsHelpButton.setContentHuggingPriority(.required, for: .horizontal)
        presetsHelpButton.widthAnchor.constraint(equalToConstant: 28).isActive = true
        presetsMoreButton.controlSize = .small
        presetsMoreButton.pullsDown = true
        // One «▾»: the face's own symbol, without the pop-up's second arrow.
        (presetsMoreButton.cell as? NSPopUpButtonCell)?.arrowPosition = .noArrow
        presetsMoreButton.toolTip = Text.presetsMoreTip
        presetsMoreButton.setContentHuggingPriority(.required, for: .horizontal)
        presetsMoreButton.widthAnchor.constraint(equalToConstant: 36).isActive = true
        if let menu = presetsMoreButton.menu {
            menu.autoenablesItems = false
            menu.removeAllItems()
            // The face of the pull-down: Wallpaper Engine's «▾», as a symbol.
            let face = menu.addItem(withTitle: "", action: nil, keyEquivalent: "")
            face.image = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: Text.presetsMoreTip)
            for (title, action) in [(Text.buttonApplyToAll, #selector(applyToAllPressed(_:))), (Text.buttonShareJSON, #selector(sharePressed(_:))),
                                    (Text.buttonResetAll, #selector(resetAllPressed(_:)))] {
                let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
                item.target = self
            }
        }
        loadPresetButton.controlSize = .small
        loadPresetButton.toolTip = Text.presetLoadTip
        loadPresetButton.menu?.autoenablesItems = false
        small(savePresetButton, #selector(savePresetPressed(_:)), tip: Text.presetSaveTip)
        small(applyToAllButton, #selector(applyToAllPressed(_:)), tip: Text.applyToAllTip)
        small(shareButton, #selector(sharePressed(_:)), tip: Text.shareJSONTip)
        small(resetAllButton, #selector(resetAllPressed(_:)), tip: Text.resetAllTip)
        // Red like the Windows button. Neither a tint nor a bezel colour shows on a small rounded
        // button drawn off screen (seen in the self-test pictures); a red title does.
        let centred = NSMutableParagraphStyle()
        centred.alignment = .center
        resetAllButton.attributedTitle = NSAttributedString(string: Text.buttonResetAll, attributes: [
            .foregroundColor: NSColor.systemRed, .font: NSFont.systemFont(ofSize: NSFont.systemFontSize(for: .small)), .paragraphStyle: centred,
        ])
        rebuildLoadMenu([])

        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(stack)
        // Round 2: the preview on top; «Звук» and «Громкость» inside «Свойства»; our own rows
        // (network, frame limit, engine) in one closed group at the end of the properties.
        previewView.translatesAutoresizingMaskIntoConstraints = false
        previewView.heightAnchor.constraint(equalToConstant: 150).isActive = true
        previewView.isHidden = true
        ownGroupButton.target = self
        ownGroupButton.action = #selector(ownGroupPressed(_:))
        ownGroupButton.toolTip = Text.groupCollapsedTip
        ownGroupStack.orientation = .vertical
        ownGroupStack.alignment = .leading
        ownGroupStack.spacing = 8
        var own: [NSView] = [networkCheckbox, networkLabel]
        if let fps = optionRows[.fps] { own.append(fps) }
        own += [engineRow, engineStatusLabel, resetOptionsButton]
        for view in own {
            ownGroupStack.addArrangedSubview(view)
            if view !== resetOptionsButton { view.widthAnchor.constraint(equalTo: ownGroupStack.widthAnchor).isActive = true }
        }
        // 1.1.1 touch-up: no «Настройки обоев» over it (the owner's word); the head as in Windows.
        heading.isHidden = true
        var wide: [NSView] = [previewView, titleLabel, workshopBox, metaRow, goneLabel, tagPills, starsRow, subscribeRow, stateLabel, blankLabel, separators[0],
                              headingRow(propertiesHeading, resetButton), schemeHolder, soundRow]
        wide += Self.propertyOptions.compactMap { optionRows[$0] }
        // What is said about the options stands under them, in «Свойства», where they are.
        let browseRow = NSStackView(views: [workshopPresetsButton, presetsHelpButton])
        browseRow.spacing = 6
        let ownRow = NSStackView(views: [loadPresetButton, savePresetButton, presetsMoreButton])
        ownRow.spacing = 6
        loadPresetButton.setContentHuggingPriority(.defaultLow, for: .horizontal)
        savePresetButton.setContentHuggingPriority(.defaultLow, for: .horizontal)
        loadPresetButton.widthAnchor.constraint(equalTo: savePresetButton.widthAnchor).isActive = true
        presetsRows = [browseRow, ownRow]
        wide += [playbackNoteLabel, noteLabel, propertiesStack, separators[1], ownGroupButton, ownGroupStack,
                 separators[2], headingRow(presetsBlockHeading, nil), browseRow, ownRow, presetsLabel]
        for view in wide {
            stack.addArrangedSubview(view)
            view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: Self.width),
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            document.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
            document.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            document.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor),
            stack.topAnchor.constraint(equalTo: document.topAnchor, constant: 10),
            stack.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -12),
            stack.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -12),
        ])
        for label in [titleLabel, stateLabel, blankLabel, networkLabel, noteLabel, engineStatusLabel, playbackNoteLabel, tagsLabel, presetsLabel, goneLabel] {
            label.preferredMaxLayoutWidth = Self.width - 44
        }
    }

    /// The views of the sections below the state line, for hiding them while no wallpaper is
    /// chosen or for a wallpaper that cannot play here.
    private var sectionViews: [NSView] {
        var views: [NSView] = OptionName.allCases.compactMap { optionRows[$0] }
        views += separators as [NSView]
        views += [engineRow, engineStatusLabel, networkCheckbox, networkLabel, playbackNoteLabel, soundRow, noteLabel, propertiesStack,
                  ownGroupButton, ownGroupStack,
                  schemeHolder, presetsLabel, metaRow, starsRow] + presetsRows
        for view in [propertiesHeading, presetsBlockHeading] as [NSView] {
            if let row = view.superview, row !== stack { views.append(row) }
        }
        return views
    }

    /// Steam's own icon (from the Steam application, when it is installed), or a globe.
    static func steamIcon(size: CGFloat) -> NSImage? {
        let image: NSImage?
        if let steam = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.valvesoftware.steam") {
            image = NSWorkspace.shared.icon(forFile: steam.path).copy() as? NSImage
        } else {
            image = NSImage(systemSymbolName: "globe", accessibilityDescription: nil)
        }
        image?.size = NSSize(width: size, height: size)
        return image
    }

    private func buildHead() {
        avatarView.translatesAutoresizingMaskIntoConstraints = false
        avatarView.cornerRadius = 11
        avatarView.placeholderSymbol = "person.crop.circle.fill"
        NSLayoutConstraint.activate([avatarView.widthAnchor.constraint(equalToConstant: 22), avatarView.heightAnchor.constraint(equalToConstant: 22)])
        authorNameButton.lineBreakMode = .byTruncatingTail
        authorNameButton.onClick = { [weak self] in self?.authorWorksPressed(nil) }
        authorNameButton.toolTip = Text.authorWorksTip
        authorNameButton.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        worksButton.bezelStyle = .inline
        worksButton.controlSize = .small
        worksButton.image = NSImage(systemSymbolName: "person.2.fill", accessibilityDescription: Text.authorWorksTip)
        worksButton.imagePosition = .imageLeading
        worksButton.target = self
        worksButton.action = #selector(authorWorksPressed(_:))
        worksButton.toolTip = Text.authorWorksTip
        worksButton.setContentHuggingPriority(.required, for: .horizontal)
        let gap = NSView()
        gap.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        authorRow.setViews([avatarView, authorNameButton, gap, worksButton], in: .leading)
        authorRow.orientation = .horizontal
        authorRow.alignment = .centerY
        authorRow.spacing = 6
        workshopBox.orientation = .vertical
        workshopBox.alignment = .leading
        workshopBox.spacing = 4
        workshopBox.addArrangedSubview(authorRow)
        authorRow.widthAnchor.constraint(equalTo: workshopBox.widthAnchor).isActive = true

        kindSizeLabel.textColor = .secondaryLabelColor
        readsAudioLabel.setContentHuggingPriority(.required, for: .horizontal)
        let metaGap = NSView()
        metaGap.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        metaRow.setViews([kindSizeLabel, readsAudioLabel, metaGap], in: .leading)
        metaRow.orientation = .horizontal
        metaRow.alignment = .firstBaseline
        metaRow.spacing = 10

        starsLabel.font = NSFont.systemFont(ofSize: 15)
        starsLabel.textColor = .labelColor
        heartButton.bezelStyle = .rounded
        heartButton.controlSize = .regular
        heartButton.imagePosition = .imageOnly
        heartButton.widthAnchor.constraint(equalToConstant: 34).isActive = true
        heartButton.target = self
        heartButton.action = #selector(heartPressed(_:))
        heartButton.setContentHuggingPriority(.required, for: .horizontal)
        let starsGap = NSView()
        starsGap.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        starsRow.setViews([starsLabel, starsGap, heartButton], in: .leading)
        starsRow.orientation = .horizontal
        starsRow.alignment = .centerY

        // Wallpaper Engine's row: «✓ Вы подписаны» across the panel, Steam and «≡» as squares.
        unsubscribeButton.title = Text.subscribedButton
        unsubscribeButton.image = NSImage(systemSymbolName: "checkmark", accessibilityDescription: nil)
        unsubscribeButton.imagePosition = .imageLeading
        unsubscribeButton.imageHugsTitle = true
        unsubscribeButton.controlSize = .regular
        unsubscribeButton.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        unsubscribeButton.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        openInWorkshopButton.title = ""
        openInWorkshopButton.image = Self.steamIcon(size: 16)
        openInWorkshopButton.imagePosition = .imageOnly
        openInWorkshopButton.controlSize = .regular
        openInWorkshopButton.toolTip = Text.buttonOpenInWorkshop
        openInWorkshopButton.setContentHuggingPriority(.required, for: .horizontal)
        openInWorkshopButton.widthAnchor.constraint(equalToConstant: 34).isActive = true
        moreButton.bezelStyle = .rounded
        moreButton.controlSize = .regular
        moreButton.image = NSImage(systemSymbolName: "line.3.horizontal", accessibilityDescription: Text.detailsMoreTip)
        moreButton.imagePosition = .imageOnly
        moreButton.target = self
        moreButton.action = #selector(morePressed(_:))
        moreButton.toolTip = Text.detailsMoreTip
        moreButton.setContentHuggingPriority(.required, for: .horizontal)
        moreButton.widthAnchor.constraint(equalToConstant: 34).isActive = true
        for view in [unsubscribeButton, openInWorkshopButton, moreButton] { subscribeRow.addArrangedSubview(view) }
        subscribeRow.orientation = .horizontal
        subscribeRow.distribution = .fill
        subscribeRow.alignment = .centerY
        subscribeRow.spacing = 4
    }

    /// The head of a wallpaper: the author, the kind with the trophy, the pills, the stars and the heart.
    private func updateHead(_ view: SettingsView) {
        let head = view.head
        let details = view.workshop
        // The author.
        if let head {
            let name = head.authorName ?? head.authorID.map(Text.authorSteamProfile) ?? Text.authorUnknownShort
            authorNameButton.attributedStringValue = NSAttributedString(string: name, attributes: [
                .font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: head.authorID == nil ? NSColor.secondaryLabelColor : NSColor.linkColor,
            ])
            authorNameButton.isEnabled = head.authorID != nil
            worksButton.title = head.authorWorks.map(String.init) ?? ""
            worksButton.imagePosition = head.authorWorks == nil ? .imageOnly : .imageLeading
            worksButton.isHidden = head.authorID == nil
            if head.avatarAddress != avatarAddress {
                avatarAddress = head.avatarAddress
                avatarView.image = nil
                if let address = head.avatarAddress, let loadPicture {
                    avatarView.image = loadPicture(address) { [weak self] image in
                        guard let self, self.avatarAddress == address else { return }
                        self.avatarView.image = image
                    }
                }
            }
        }
        // The kind and the size, the green trophy in front (Wallpaper Engine's line).
        let meta = NSMutableAttributedString()
        let font = NSFont.systemFont(ofSize: 11)
        if head?.approved == true {
            meta.append(InstalledFilterColumn.iconTitle("", symbol: "trophy.fill", colour: .weApproved))
            meta.append(NSAttributedString(string: " ", attributes: [.font: font]))
        }
        // As Wallpaper Engine: «Видео · 1920 x 1080 - Full HD · 215 МБ»; the pills keep the genres
        // and the age rating (the kind, the resolution and the marks have their own places).
        let skipped = DetailsTags.notPills
        let resolutions = DetailsTags.resolutions
        var resolution: String?
        var pills: [String] = []
        for tag in details?.tags ?? [] {
            let lower = tag.lowercased()
            if resolutions.contains(lower) || tag.range(of: #"^\d{3,5} ?[xх×] ?\d{3,5}"#, options: .regularExpression) != nil {
                if resolution == nil { resolution = tag }
                continue
            }
            if skipped.contains(lower) { continue }
            pills.append(Text.workshopTag(tag))
        }
        let kindWord = Text.kindName(view.kind.rawValue)
        var parts = [kindWord.prefix(1).uppercased() + kindWord.dropFirst()]
        if let resolution { parts.append(resolution) }
        if let size = details?.sizeBytes, size > 0 { parts.append(Text.bytes(size)) }
        let words = parts.joined(separator: " · ")
        meta.append(NSAttributedString(string: words, attributes: [.font: font, .foregroundColor: NSColor.secondaryLabelColor]))
        kindSizeLabel.attributedStringValue = meta
        kindSizeLabel.toolTip = ([head?.approved == true ? Text.markApproved : nil, details?.updated.map(Text.workshopUpdated)] as [String?]).compactMap { $0 }.joined(separator: "\n")
        // The genres and the rating as pills.
        if let rating = details?.contentRating { pills.append(Text.contentRatingName(rating)) }
        tagPills.titles = pills
        tagPills.isHidden = pills.isEmpty
        // The stars (Workshop files) and the heart (every wallpaper).
        if let head {
            let stars = head.stars ?? 0
            let text = NSMutableAttributedString()
            // Wallpaper Engine's pale blue stars.
            let lit = NSColor(srgbRed: 0.56, green: 0.74, blue: 0.93, alpha: 1)
            for index in 0..<5 {
                text.append(NSAttributedString(string: "★  ", attributes: [.font: NSFont.systemFont(ofSize: 17),
                    .foregroundColor: head.stars != nil && index < stars ? lit : NSColor.tertiaryLabelColor]))
            }
            starsLabel.attributedStringValue = text
            starsLabel.toolTip = Text.starsTip(head.stars, count: head.ratingCount)
            starsLabel.isHidden = false
        } else {
            starsLabel.isHidden = true
        }
        // The library's list is fresh after a click on the heart; the subject is read again later.
        isFavourite = view.isFavourite
        renderHeart()
        let goneText = NSMutableAttributedString(attributedString: InstalledFilterColumn.iconTitle("", symbol: "icloud.slash.fill", colour: .systemRed))
        goneText.append(NSAttributedString(string: " " + Text.detailsGone, attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .medium),
                                                                                      .foregroundColor: NSColor.systemRed]))
        goneLabel.attributedStringValue = goneText
        goneLabel.toolTip = Text.markGone
        goneLabel.isHidden = !view.isGoneFromWorkshop
        // «✓ Вы подписаны» (a click unsubscribes) or «Подписаться» (a click subscribes), as the tile's menu.
        isSubscribed = view.isSubscribed
        unsubscribeButton.title = isSubscribed ? Text.subscribedButton : Text.menuSubscribe
        unsubscribeButton.image = NSImage(systemSymbolName: isSubscribed ? "checkmark" : "arrow.down.circle", accessibilityDescription: nil)
        subscribeWorkshopID = details?.workshopID
    }

    private func renderHeart() {
        let configuration = NSImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
            .applying(NSImage.SymbolConfiguration(paletteColors: [isFavourite ? .weFavourite : .secondaryLabelColor]))
        heartButton.image = NSImage(systemSymbolName: isFavourite ? "heart.fill" : "heart", accessibilityDescription: nil)?.withSymbolConfiguration(configuration)
        heartButton.toolTip = isFavourite ? Text.heartOnTip : Text.heartOffTip
        heartButton.setAccessibilityLabel(isFavourite ? Text.heartOnTip : Text.heartOffTip)
    }

    @objc func heartPressed(_ sender: Any?) {
        guard let itemID = shownItemID else { return }
        isFavourite.toggle()
        renderHeart()
        onAction?(.setFavourite(keys: [itemID], isFavourite))
    }

    @objc func morePressed(_ sender: NSButton) {
        guard let itemID = shownItemID, let menu = menuForItem?(itemID) ?? NSMenu() as NSMenu? else { return }
        // The buttons of before that the head has no room for come first.
        var extra: [NSMenuItem] = []
        if !workshopBox.isHidden {
            for (title, action) in [(Text.buttonCopyLink, #selector(copyLinkPressed(_:))), (Text.buttonAuthorWorks, #selector(authorWorksPressed(_:)))] {
                let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
                item.target = self
                item.isEnabled = action != #selector(authorWorksPressed(_:)) || authorNameButton.isEnabled
                extra.append(item)
            }
            extra.append(.separator())
        }
        for (index, item) in extra.enumerated() { menu.insertItem(item, at: index) }
        lastMoreMenu = menu
        guard popsUp, window != nil else { return }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
    }

    @objc func presetsHelpPressed(_ sender: NSButton) {
        let label = NSTextField(wrappingLabelWithString: Text.presetsHelp)
        label.font = NSFont.systemFont(ofSize: 12)
        label.preferredMaxLayoutWidth = 300
        let holder = NSView()
        label.translatesAutoresizingMaskIntoConstraints = false
        holder.addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: holder.topAnchor, constant: 12), label.bottomAnchor.constraint(equalTo: holder.bottomAnchor, constant: -12),
            label.leadingAnchor.constraint(equalTo: holder.leadingAnchor, constant: 14), label.trailingAnchor.constraint(equalTo: holder.trailingAnchor, constant: -14),
            label.widthAnchor.constraint(equalToConstant: 300),
        ])
        let controller = NSViewController()
        controller.view = holder
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = controller
        guard popsUp, window != nil else { return }
        popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .maxY)
    }

    /// Draws the playback options: every control follows what the agent says it does with the
    /// option for this wallpaper (`optionSupport`); a control that would do nothing is absent
    /// (increment 6), a disabled one carries its reason, and the reasons are written out below
    /// the controls.
    private func updatePlayback(_ view: PlaybackView, busy: Bool) {
        for row in view.rows {
            guard let control = optionRows[row.name] else { continue }
            var description = Self.optionDescription(row.name)
            description.value = row.value
            // The rate of a scene on an engine that plays only part of the range.
            if let range = row.range {
                description.min = range.lowerBound
                description.max = range.upperBound
            }
            if let choices = row.choices { description.options = choices }
            control.isHidden = !row.present
            control.update(description, busy: busy)
            control.setEnabled(row.enabled, reason: row.reason)
            if row.name == .scaling, row.enabled { control.popup?.toolTip = Text.scalingTip }
        }
        resetOptionsButton.isEnabled = view.canReset && !busy
        renderOwnGroup()
        if let engine = view.engine {
            engineRow.isHidden = false
            if engine.choices != engineChoices {
                engineChoices = engine.choices
                enginePopup.removeAllItems()
                enginePopup.menu?.autoenablesItems = false
                for choice in engine.choices {
                    enginePopup.addItem(withTitle: choice.title)
                    enginePopup.lastItem?.isEnabled = choice.available
                }
            }
            if let index = engine.choices.firstIndex(where: { $0.name == engine.selected }) { enginePopup.selectItem(at: index) }
            enginePopup.isEnabled = engine.enabled
            enginePopup.toolTip = engine.reason ?? Text.engineTip
            engineLabel.textColor = engine.enabled ? .labelColor : .disabledControlTextColor
            // Why the engine cannot be chosen stands with the engine, under «Звук и воспроизведение».
            let lines = [engine.reason, engine.status].compactMap { $0 }
            engineStatusLabel.stringValue = lines.joined(separator: "\n")
            engineStatusLabel.isHidden = lines.isEmpty
        } else {
            engineRow.isHidden = true
            engineStatusLabel.isHidden = true
        }
        let notes = view.notes
        playbackNoteLabel.stringValue = notes.joined(separator: "\n")
        playbackNoteLabel.isHidden = notes.isEmpty
    }

    /// The Workshop details: shown only for a Workshop file.
    private func updateWorkshop(_ view: SettingsView) {
        guard let details = view.workshop else {
            workshopBox.isHidden = true
            return
        }
        workshopBox.isHidden = false
        kindSizeLabel.stringValue = Text.workshopKindSize(view.kind, size: details.sizeBytes)
        authorLabel.stringValue = Text.authorLine(details.author)
        var tags = details.tags
        if let rating = details.contentRating { tags.append(Text.contentRatingName(rating)) }
        tagsLabel.stringValue = tags.joined(separator: " · ")
        tagsLabel.isHidden = tags.isEmpty
        updatedLabel.stringValue = details.updated.map(Text.workshopUpdated) ?? ""
        updatedLabel.isHidden = details.updated == nil
        favouriteCheckbox.state = details.isFavourite ? .on : .off
        authorWorksButton.isEnabled = details.author != nil
        authorWorksButton.toolTip = details.author == nil ? Text.authorUnknown : nil
    }

    /// «Загрузить»: the saved presets of this wallpaper, then a file and the clipboard, then
    /// the menu that deletes one.
    private func rebuildLoadMenu(_ names: [String]) {
        guard let menu = loadPresetButton.menu else { return }
        menu.removeAllItems()
        // The first item of a pull-down menu is its title.
        menu.addItem(withTitle: Text.buttonPresetLoad, action: nil, keyEquivalent: "")
        for name in names {
            let item = menu.addItem(withTitle: name, action: #selector(loadPresetChosen(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = name
        }
        if !names.isEmpty { menu.addItem(.separator()) }
        let file = menu.addItem(withTitle: Text.presetLoadFromFile, action: #selector(loadPresetFromFile(_:)), keyEquivalent: "")
        file.target = self
        let clipboard = menu.addItem(withTitle: Text.presetLoadFromClipboard, action: #selector(loadPresetFromClipboard(_:)), keyEquivalent: "")
        clipboard.target = self
        if !names.isEmpty {
            menu.addItem(.separator())
            let delete = NSMenuItem(title: Text.presetDeleteMenu, action: nil, keyEquivalent: "")
            let submenu = NSMenu(title: Text.presetDeleteMenu)
            for name in names {
                let item = submenu.addItem(withTitle: name, action: #selector(deletePresetChosen(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = name
            }
            delete.submenu = submenu
            menu.addItem(delete)
        }
        shownPresets = names
    }

    /// The titles of the load menu, for the self-test.
    var loadMenuTitles: [String] { loadPresetButton.menu?.items.map(\.title) ?? [] }

    func row(named name: String) -> PropertyRow? { rows.first { $0.name == name } ?? (schemeRow?.name == name ? schemeRow : nil) }

    /// Draws the view of the model. `selection` is how many wallpapers are chosen in the grid;
    /// `displayNames` names the displays for the line that says where the wallpaper shows.
    func update(_ view: SettingsView?, selection: Int, busy: Bool, displayNames: [UInt32: String]) {
        guard let view else {
            shownItemID = nil
            titleLabel.stringValue = ""
            titleLabel.isHidden = true
            stateLabel.stringValue = selection == 0 ? Text.settingsNoSelection : (selection > 1 ? Text.settingsSeveralSelected : Text.settingsLoading)
            for control in sectionViews { control.isHidden = true }
            stateLabel.textColor = .secondaryLabelColor
            blankLabel.isHidden = true
            readsAudioLabel.isHidden = true
            workshopBox.isHidden = true
            tagPills.isHidden = true
            subscribeRow.isHidden = true
            goneLabel.isHidden = true
            rebuild([], scheme: nil, itemID: nil)
            return
        }
        updateWorkshop(view)
        updateHead(view)
        workshopBox.isHidden = view.head == nil
        // A Workshop file: «✓ Вы подписаны», Steam, «≡» in their row; any other wallpaper: «≡»
        // beside the heart, and no row of its own.
        let fromWorkshop = view.workshop != nil
        subscribeRow.isHidden = !fromWorkshop
        let host = fromWorkshop ? subscribeRow : starsRow
        if moreButton.superview !== host {
            (moreButton.superview as? NSStackView)?.removeArrangedSubview(moreButton)
            moreButton.removeFromSuperview()
            if fromWorkshop {
                subscribeRow.addArrangedSubview(moreButton)
            } else {
                starsRow.insertArrangedSubview(moreButton, at: max(0, starsRow.arrangedSubviews.count - 1))
            }
        }
        if let notPlayable = view.notPlayable {
            // A program for Windows: what it is and why nothing can be set for it.
            shownItemID = view.itemID
            titleLabel.isHidden = false
            titleLabel.stringValue = view.title
            stateLabel.stringValue = notPlayable
            stateLabel.textColor = .systemOrange
            for control in sectionViews { control.isHidden = true }
            // 1.1.1 touch-up: the head stays (the kind, the stars and the heart; the author and
            // «≡» above and below), only the controls that would do nothing go.
            metaRow.isHidden = false
            starsRow.isHidden = false
            blankLabel.isHidden = true
            readsAudioLabel.isHidden = true
            rebuild([], scheme: nil, itemID: view.itemID)
            return
        }
        stateLabel.textColor = .secondaryLabelColor
        shownItemID = view.itemID
        titleLabel.isHidden = false
        titleLabel.stringValue = view.title
        if !view.isPresent {
            stateLabel.stringValue = Text.settingsNotDownloaded
        } else if view.isShowing {
            stateLabel.stringValue = Text.settingsShowing(view.showingOn.map { displayNames[$0] ?? Text.displayNumber($0) })
        } else {
            stateLabel.stringValue = Text.settingsNotShowing
        }
        for control in sectionViews { control.isHidden = false }
        readsAudioLabel.isHidden = !view.readsAudio
        blankLabel.stringValue = view.playback.engine?.blank ?? ""
        blankLabel.isHidden = view.playback.engine?.blank == nil
        updatePlayback(view.playback, busy: busy)
        soundCheckbox.isEnabled = view.isPresent
        soundNameLabel.textColor = view.isPresent ? .labelColor : .disabledControlTextColor
        soundCheckbox.state = view.soundOn ? .on : .off
        networkCheckbox.isHidden = !view.offersNetwork
        networkLabel.isHidden = !view.offersNetwork
        networkCheckbox.isEnabled = view.isPresent
        networkCheckbox.state = view.networkAllowed ? .on : .off
        networkLabel.stringValue = Text.networkLine(view.network, showing: view.isShowing)
        networkLabel.toolTip = networkLabel.stringValue
        resetButton.isEnabled = (view.hasSavedProperties || view.playback.canResetPropertyOptions) && !busy
        noteLabel.stringValue = view.note ?? ""
        noteLabel.isHidden = view.note == nil
        propertiesStack.isHidden = view.properties.isEmpty
        rebuild(view.properties, scheme: view.schemeColour, itemID: view.itemID)
        for row in rows {
            row.offerFileChoice(view.offersFileProperties)
            row.onChooseFile = { [weak self] name, folder in
                guard let self, let itemID = self.shownItemID else { return }
                self.onChooseFile?(itemID, name, folder)
            }
            row.onClearFile = { [weak self] name in
                guard let self, let itemID = self.shownItemID else { return }
                self.onAction?(.setFileProperty(itemID: itemID, name: name, path: nil))
            }
        }
        for property in view.properties { rows.first { $0.name == property.name }?.update(property, busy: busy) }
        if let scheme = view.schemeColour { schemeRow?.update(scheme, busy: busy) }
        schemeHolder.isHidden = view.schemeColour == nil

        // «Пресеты Мастерской» and «Ваши пресеты».
        workshopPresetsButton.isEnabled = view.canSearchPresets && !busy
        let names = view.presets.map(\.name)
        if names != shownPresets { rebuildLoadMenu(names) }
        for button in [loadPresetButton, savePresetButton, applyToAllButton, shareButton, resetAllButton, presetsMoreButton] as [NSControl] {
            button.isEnabled = view.isPresent && !busy
        }
        presetsLabel.stringValue = names.isEmpty ? Text.presetsNone : Text.presetsSaved(names)
    }

    /// The controls are built again only when what they are built from changed (another wallpaper,
    /// another list of properties, other ranges or options), never for a change of values, so a
    /// control that is in use is not replaced under the owner's hand.
    private func rebuild(_ properties: [PropertyDescription], scheme: PropertyDescription?, itemID: String?) {
        let wantedScheme = (itemID ?? "") + "\n" + (scheme?.shape ?? "")
        if wantedScheme != schemeShape {
            schemeShape = wantedScheme
            if let old = schemeRow {
                schemeHolder.removeArrangedSubview(old)
                old.removeFromSuperview()
                schemeRow = nil
            }
            if let scheme {
                let row = PropertyRow(scheme)
                row.onChange = { [weak self] name, value in
                    guard let self, let itemID = self.shownItemID else { return }
                    self.onAction?(.setProperty(itemID: itemID, name: name, value: value))
                }
                row.icon = "paintpalette.fill"
                schemeHolder.addArrangedSubview(row)
                row.widthAnchor.constraint(equalTo: schemeHolder.widthAnchor).isActive = true
                schemeRow = row
            }
        }
        let wanted = (itemID ?? "") + "\n" + properties.map(\.shape).joined(separator: "\n")
        guard wanted != shape else { return }
        shape = wanted
        // Everything the stack holds goes (the row of a group heading is never in it, and the
        // stack view raises an exception for a view that is not one of its arranged subviews).
        for view in propertiesStack.arrangedSubviews {
            propertiesStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        groupButtons = [:]
        groupMembers = [:]
        openGroups = []
        // Round 2: a property of the type `group` opens a group, as in Wallpaper Engine: every
        // row after it up to the next group folds under its header, and the group is closed
        // until its header is clicked.
        var currentGroup: String?
        rows = properties.map { property in
            let row = PropertyRow(property)
            row.onChange = { [weak self] name, value in
                guard let self, let itemID = self.shownItemID else { return }
                self.onAction?(.setProperty(itemID: itemID, name: name, value: value))
            }
            if property.type == "group" {
                currentGroup = property.name
                let header = DisclosureButton(title: "", target: self, action: #selector(groupPressed(_:)))
                header.identifier = NSUserInterfaceItemIdentifier(property.name)
                header.toolTip = Text.groupCollapsedTip
                groupButtons[property.name] = header
                groupMembers[property.name] = []
                propertiesStack.addArrangedSubview(header)
                header.widthAnchor.constraint(equalTo: propertiesStack.widthAnchor).isActive = true
                // The row itself stays out of the view: the header shows its label.
                return row
            }
            propertiesStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: propertiesStack.widthAnchor).isActive = true
            if let currentGroup { groupMembers[currentGroup, default: []].append(row) }
            return row
        }
        renderGroups(properties)
    }

    /// The headers of the groups with their arrows, and the rows they fold.
    private func renderGroups(_ properties: [PropertyDescription]) {
        for (name, header) in groupButtons {
            let open = openGroups.contains(name)
            let label = properties.first { $0.name == name }?.label ?? name
            header.render(label, open: open, font: NSFont.systemFont(ofSize: 12, weight: .semibold))
            for member in groupMembers[name] ?? [] { member.isHidden = !open }
        }
    }

    /// The names of the groups that are open (for the self-test).
    var openGroupNames: Set<String> { openGroups }

    @objc func groupPressed(_ sender: NSButton) {
        guard let name = sender.identifier?.rawValue else { return }
        if openGroups.contains(name) { openGroups.remove(name) } else { openGroups.insert(name) }
        renderGroups(rows.map(\.property))
    }

    @objc func ownGroupPressed(_ sender: Any?) {
        ownGroupOpen.toggle()
        renderOwnGroup()
    }

    private func renderOwnGroup() {
        ownGroupButton.render(Text.ownRowsGroup, open: ownGroupOpen)
        ownGroupStack.isHidden = !ownGroupOpen || ownGroupButton.isHidden
    }

    /// The preview of the chosen wallpaper at the top of the panel; nil hides it.
    func showPreview(path: String?, video: String?, thumbnails: ThumbnailStore) {
        let wanted = path ?? video.map { "frame:" + $0 }
        guard wanted != previewPath else { return }
        previewPath = wanted
        previewView.image = nil
        previewView.isHidden = wanted == nil
        let show: @MainActor (NSImage?) -> Void = { [weak self] image in
            guard let self, self.previewPath == wanted else { return }
            self.previewView.image = image
        }
        if let path {
            previewView.image = thumbnails.image(for: path, completion: show)
        } else if let video {
            previewView.image = thumbnails.videoFrame(for: video, completion: show)
        }
    }

    @objc private func soundToggled(_ sender: NSButton) {
        guard let itemID = shownItemID else { return }
        onAction?(.setItemSound(itemID: itemID, on: sender.state == .on))
    }

    @objc private func networkToggled(_ sender: NSButton) {
        guard let itemID = shownItemID else { return }
        onAction?(.setNetwork(itemID: itemID, allowed: sender.state == .on))
    }

    @objc private func resetPressed(_ sender: Any?) {
        guard let itemID = shownItemID else { return }
        onAction?(.resetProperties(itemID: itemID, options: OptionName.propertySection))
    }

    @objc private func resetOptionsPressed(_ sender: Any?) {
        guard let itemID = shownItemID else { return }
        onAction?(.resetOptions(itemID: itemID, names: OptionName.playbackSection))
    }

    @objc private func engineChosen(_ sender: NSPopUpButton) {
        let index = sender.indexOfSelectedItem
        guard let itemID = shownItemID, index >= 0, index < engineChoices.count else { return }
        onAction?(.setEngine(itemID: itemID, engine: engineChoices[index].name))
    }

    @objc private func favouriteToggled(_ sender: NSButton) {
        guard let itemID = shownItemID else { return }
        onAction?(.setFavourite(keys: [itemID], sender.state == .on))
    }

    @objc func openInWorkshopPressed(_ sender: Any?) {
        guard let itemID = shownItemID else { return }
        onAction?(.openInWorkshop(itemID: itemID))
    }

    @objc func copyLinkPressed(_ sender: Any?) {
        guard let itemID = shownItemID else { return }
        onAction?(.copyWorkshopLink(itemID: itemID))
    }

    /// 1.1.0: «Отписаться…» in one click (the window asks first); nil: Steam's page, as before.
    var onUnsubscribe: ((String) -> Void)?

    @objc func unsubscribePressed(_ sender: Any?) {
        guard let itemID = shownItemID else { return }
        if !isSubscribed, let id = subscribeWorkshopID {
            onAction?(.workshopSubscribe([id]))
            return
        }
        if let onUnsubscribe {
            onUnsubscribe(itemID)
        } else {
            onAction?(.unsubscribeInSteam(itemID: itemID))
        }
    }

    @objc func authorWorksPressed(_ sender: Any?) {
        guard let itemID = shownItemID else { return }
        onAction?(.showAuthorWorks(itemID: itemID))
    }

    @objc func workshopPresetsPressed(_ sender: Any?) {
        guard let itemID = shownItemID else { return }
        onAction?(.showWorkshopPresets(itemID: itemID))
    }

    @objc func savePresetPressed(_ sender: Any?) {
        guard let itemID = shownItemID else { return }
        onPresetRequest?(.save(itemID: itemID))
    }

    @objc func loadPresetChosen(_ sender: NSMenuItem) {
        guard let itemID = shownItemID, let name = sender.representedObject as? String else { return }
        onAction?(.loadPreset(itemID: itemID, name: name))
    }

    @objc func deletePresetChosen(_ sender: NSMenuItem) {
        guard let itemID = shownItemID, let name = sender.representedObject as? String else { return }
        onPresetRequest?(.delete(itemID: itemID, name: name))
    }

    @objc func loadPresetFromFile(_ sender: Any?) {
        guard let itemID = shownItemID else { return }
        onPresetRequest?(.loadFile(itemID: itemID))
    }

    @objc func loadPresetFromClipboard(_ sender: Any?) {
        guard let itemID = shownItemID else { return }
        onPresetRequest?(.loadClipboard(itemID: itemID))
    }

    @objc func applyToAllPressed(_ sender: Any?) {
        guard let itemID = shownItemID else { return }
        onPresetRequest?(.applyToAll(itemID: itemID))
    }

    @objc func sharePressed(_ sender: Any?) {
        guard let itemID = shownItemID else { return }
        onAction?(.sharePreset(itemID: itemID))
    }

    @objc func resetAllPressed(_ sender: Any?) {
        guard let itemID = shownItemID else { return }
        onPresetRequest?(.resetAll(itemID: itemID))
    }

    /// The menu item of the load menu with this title, for the self-test.
    func loadMenuItem(titled title: String) -> NSMenuItem? { loadPresetButton.menu?.items.first { $0.title == title } }
}

/// A label that acts on a click, with the hand over it (the author's name in the details: a link
/// rather than a button).
@MainActor
final class LinkLabel: NSTextField {
    var onClick: (() -> Void)?

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        onClick?()
    }

    override func resetCursorRects() {
        if onClick != nil, isEnabled { addCursorRect(bounds, cursor: .pointingHand) }
    }
}
