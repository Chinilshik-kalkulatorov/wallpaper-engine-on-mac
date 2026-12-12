import AppKit
import DriftglassCore

/// A view that paints the window background itself, so that a picture of it made off screen has
/// the same background as the window on screen.
@MainActor
class BackgroundView: NSView {
    override var isOpaque: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        // 1.1.0: the winter skin's top colour (the backdrop draws the rest over it).
        (Look.skin == .winter ? Palette.winterTop : NSColor.windowBackgroundColor).setFill()
        // Never beyond the view: with a layer-backed view below it (the web view of the tab
        // «Мастерская») a drawing into a picture hands over a rectangle larger than the view.
        dirtyRect.intersection(bounds).fill()
    }
}

/// The content view of the main window: accepts files and folders dropped on it.
@MainActor
final class DropView: BackgroundView {
    var onDrop: (([URL]) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { return nil }

    private func fileURLs(_ sender: NSDraggingInfo) -> [URL] {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        return sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL] ?? []
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        fileURLs(sender).isEmpty ? [] : .copy
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = fileURLs(sender)
        guard !urls.isEmpty else { return false }
        onDrop?(urls)
        return true
    }
}

/// One display: what it shows and the four controls.
@MainActor
final class DisplayRowView: NSView {
    let displayID: UInt32
    private let nameLabel = NSTextField(labelWithString: "")
    private let wallpaperLabel = NSTextField(labelWithString: "")
    let stateLabel = NSTextField(labelWithString: "")
    /// What the agent reports about a scene (engine, frames, issues); hidden for other kinds.
    let sceneLabel = NSTextField(labelWithString: "")
    let pauseButton = NSButton(title: Text.buttonPause, target: nil, action: nil)
    let resumeButton = NSButton(title: Text.buttonResume, target: nil, action: nil)
    let stopButton = NSButton(title: Text.buttonStop, target: nil, action: nil)
    let stopPlaybackButton = NSButton(title: Text.buttonStopPlayback, target: nil, action: nil)
    let playButton = NSButton(title: Text.buttonPlay, target: nil, action: nil)
    let soundCheckbox = NSButton(checkboxWithTitle: Text.checkboxSound, target: nil, action: nil)
    /// The playlist this display plays: its name, the place of what shows, the time to the next
    /// change; hidden while it plays none.
    let playlistLabel = NSTextField(labelWithString: "")
    let previousButton = NSButton(title: Text.buttonPrevious, target: nil, action: nil)
    let nextButton = NSButton(title: Text.buttonNext, target: nil, action: nil)
    /// The live level of the sound the wallpaper of this display hears (increment 6): shown only
    /// while the agent captures and this display asks for sound.
    let levelIndicator = NSLevelIndicator()
    var onAction: ((AppModel.Action) -> Void)?

    init(displayID: UInt32) {
        self.displayID = displayID
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        nameLabel.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        wallpaperLabel.lineBreakMode = .byTruncatingTail
        stateLabel.font = NSFont.systemFont(ofSize: 11)
        stateLabel.textColor = .secondaryLabelColor
        stateLabel.lineBreakMode = .byTruncatingTail
        sceneLabel.font = NSFont.systemFont(ofSize: 11)
        sceneLabel.textColor = .secondaryLabelColor
        sceneLabel.lineBreakMode = .byTruncatingTail
        sceneLabel.isHidden = true
        playlistLabel.font = NSFont.systemFont(ofSize: 11)
        playlistLabel.textColor = .secondaryLabelColor
        playlistLabel.lineBreakMode = .byTruncatingTail
        playlistLabel.isHidden = true
        for label in [nameLabel, wallpaperLabel, stateLabel, sceneLabel, playlistLabel] {
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            label.setContentHuggingPriority(.defaultLow, for: .horizontal)
        }
        let texts = NSStackView(views: [nameLabel, wallpaperLabel, stateLabel, sceneLabel, playlistLabel])
        texts.orientation = .vertical
        texts.alignment = .leading
        texts.spacing = 2

        pauseButton.target = self
        pauseButton.action = #selector(pause(_:))
        resumeButton.target = self
        resumeButton.action = #selector(resume(_:))
        stopButton.target = self
        stopButton.action = #selector(stop(_:))
        soundCheckbox.target = self
        soundCheckbox.action = #selector(sound(_:))
        previousButton.target = self
        previousButton.action = #selector(previous(_:))
        previousButton.toolTip = Text.previousTip
        nextButton.target = self
        nextButton.action = #selector(next(_:))
        nextButton.toolTip = Text.nextTip
        previousButton.isHidden = true
        nextButton.isHidden = true
        levelIndicator.levelIndicatorStyle = .continuousCapacity
        levelIndicator.minValue = 0
        levelIndicator.maxValue = 1
        levelIndicator.warningValue = 0.85
        levelIndicator.criticalValue = 0.98
        levelIndicator.controlSize = .small
        levelIndicator.isEditable = false
        levelIndicator.widthAnchor.constraint(equalToConstant: 60).isActive = true
        levelIndicator.isHidden = true
        // Round 2: Windows' «stop» and «play» (the renderer is unloaded, the wallpaper stays chosen).
        for (button, action) in [(stopPlaybackButton, #selector(stopPlayback(_:))), (playButton, #selector(play(_:)))] {
            button.target = self
            button.action = action
            button.controlSize = .small
            button.bezelStyle = .rounded
            button.isHidden = true
        }
        let controls = NSStackView(views: [levelIndicator, previousButton, nextButton, pauseButton, resumeButton, stopPlaybackButton, playButton, stopButton,
                                           soundCheckbox])
        controls.orientation = .horizontal
        controls.spacing = 8
        controls.setContentHuggingPriority(.required, for: .horizontal)
        controls.setContentCompressionResistancePriority(.required, for: .horizontal)

        // Round 2: the row lives in the overlay «Мониторы», which is narrower than the window
        // was: what the display shows stands above its controls.
        let row = NSStackView(views: [texts, controls])
        row.orientation = .vertical
        row.alignment = .leading
        row.spacing = 6
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        texts.widthAnchor.constraint(equalTo: row.widthAnchor).isActive = true
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor),
            row.bottomAnchor.constraint(equalTo: bottomAnchor),
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { return nil }

    /// `playlistKnown`: the playlist the display plays is one of the library. `title` gives the
    /// title of an item key, for the failures the agent reports. `busy`: an action is under way.
    func update(_ display: DisplayInfo, playlistKnown: Bool = true, busy: Bool = false, title: (String) -> String? = { _ in nil }) {
        // The playlist: what plays, where it is in it, when it changes next, and the buttons
        // for the next and the previous wallpaper. Without a playlist there is nothing to step
        // through, and the buttons are not shown.
        if let line = DisplayPresentation.playlistLine(display, inLibrary: playlistKnown) {
            playlistLabel.stringValue = line
            playlistLabel.toolTip = DisplayPresentation.playlistTip(display, title: title)
            playlistLabel.textColor = display.playlist?.failures.isEmpty == false ? .systemOrange : .secondaryLabelColor
            playlistLabel.isHidden = false
        } else {
            playlistLabel.isHidden = true
        }
        // Disabled with the reason in the tooltip: one wallpaper only, or an action under way.
        let stepsBlocked = DisplayPresentation.playlistStepsBlocked(display, busy: busy)
        previousButton.isHidden = display.playlist == nil
        nextButton.isHidden = display.playlist == nil
        previousButton.isEnabled = stepsBlocked == nil
        nextButton.isEnabled = stepsBlocked == nil
        previousButton.toolTip = stepsBlocked ?? Text.previousTip
        nextButton.toolTip = stepsBlocked ?? Text.nextTip
        nameLabel.stringValue = DisplayPresentation.name(display)
        wallpaperLabel.stringValue = DisplayPresentation.wallpaperLine(display)
        let state = DisplayPresentation.stateLine(display)
        stateLabel.stringValue = state
        stateLabel.toolTip = state
        // A scene that plays and shows one flat colour: the line that says "playing" warns.
        stateLabel.textColor = display.wallpaper?.scene?.isBlank == true ? .systemOrange : .secondaryLabelColor
        // A scene: which engine draws it and what it found missing, as the agent reports it.
        if let scene = DisplayPresentation.sceneLine(display) {
            sceneLabel.stringValue = scene
            sceneLabel.toolTip = DisplayPresentation.sceneTip(display)
            sceneLabel.textColor = display.wallpaper?.scene.map { $0.issues.isEmpty && $0.unresolved.isEmpty && !$0.isBlank } == false ? .systemOrange : .secondaryLabelColor
            sceneLabel.isHidden = false
        } else {
            sceneLabel.isHidden = true
        }
        let hasWallpaper = display.wallpaper != nil
        pauseButton.isEnabled = hasWallpaper && !display.isPausedByUser
        resumeButton.isEnabled = hasWallpaper && display.isPausedByUser
        stopButton.isEnabled = hasWallpaper
        soundCheckbox.isEnabled = hasWallpaper
        soundCheckbox.state = display.wallpaper?.muted == false ? .on : .off
    }

    /// Draws the live level; nil hides it.
    func showLevel(_ level: Double?) {
        guard let level else {
            levelIndicator.isHidden = true
            return
        }
        levelIndicator.isHidden = false
        levelIndicator.doubleValue = min(max(level, 0), 1)
        levelIndicator.toolTip = Text.audioLevelTip(level)
    }

    @objc func pause(_ sender: Any?) { onAction?(.pause(display: displayID)) }
    @objc func resume(_ sender: Any?) { onAction?(.resume(display: displayID)) }
    @objc func stop(_ sender: Any?) { onAction?(.stop(display: displayID)) }
    @objc func sound(_ sender: Any?) { onAction?(.sound(display: displayID, on: soundCheckbox.state == .on)) }
    @objc func previous(_ sender: Any?) { onAction?(.playlistPrevious(display: displayID)) }
    @objc func next(_ sender: Any?) { onAction?(.playlistNext(display: displayID)) }
    @objc func stopPlayback(_ sender: Any?) { onAction?(.stopPlayback(display: displayID)) }
    @objc func play(_ sender: Any?) { onAction?(.play(display: displayID)) }

    /// «Стоп» and «Играть» exist only for an agent that lists `stop-play`.
    func updateStopPlay(_ display: DisplayInfo, offered: Bool, busy: Bool) {
        let stopped = display.isStopped
        stopPlaybackButton.isHidden = !offered || stopped || display.wallpaper == nil
        playButton.isHidden = !offered || !stopped
        stopPlaybackButton.isEnabled = !busy
        playButton.isEnabled = !busy
        // A playlist in the mode «Время суток» cannot be stepped: the agent says so.
        if display.playlist?.canStep == false {
            previousButton.isEnabled = false
            nextButton.isEnabled = false
        }
    }
}

/// A question with two answers that the window asks before something is deleted.
struct Confirmation: Equatable {
    let title: String
    let text: String
    let button: String
}

/// A question that is answered with a line of text (the name of a collection).
struct TextQuestion: Equatable {
    let title: String
    let initial: String
}

/// The main window. It draws what the model holds and turns every control into a model action.
@MainActor
final class MainWindowController: NSObject, NSWindowDelegate {
    /// The tabs: «Установлено», «Мастерская» and, until round 2 of increment 11, «Плейлисты».
    /// «Получение обоев» is a sheet under «Файл» (`showContent`).
    /// Round 3: «Установлено», «Рекомендации», «Мастерская», in Wallpaper Engine's order.
    enum Pane: Int { case library = 0, explore = 1, workshop = 2, playlists = 3 }

    let model: AppModel
    let window: NSWindow
    let grid = LibraryGridController()
    let contentPanel = ContentPanel(frame: .zero)
    /// The settings of the wallpaper chosen in the grid, to the right of the grid.
    let settingsPanel = SettingsPanel(frame: .zero)
    /// The tab «Плейлисты».
    let playlistsPanel = PlaylistsPanel(frame: .zero)
    /// The tab «Мастерская»: the public Workshop pages in a web view. Nothing of it is loaded
    /// before the tab is opened for the first time.
    let workshopPanel = WorkshopPanel(frame: .zero)
    /// The tab «Мастерская» as a native grid (increment 11). The web view above stands in for it
    /// only after «Показать страницы Steam здесь».
    let workshopGrid = WorkshopGridPanel(frame: .zero)
    /// The sheet «Получение обоев» and the window «Настройки», once they were asked for.
    private(set) var contentSheet: ContentSheetController?
    private(set) var settingsSheet: AppSettingsWindowController?
    // Increment 11, round 2.
    /// The filter column of «Установлено», its «Фильтры (N из M)», the order with its direction,
    /// the pager under the grid.
    let filterColumn = InstalledFilterColumn(frame: .zero)
    let filtersButton = NSButton(title: Text.filtersButton, target: nil, action: nil)
    let installedSortPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    let directionButton = NSButton(title: "▲", target: nil, action: nil)
    let pager = PagerRow(frame: .zero)
    /// The window is seen (not covered, not in the Dock): the grid's previews may play.
    var previewsSeen = true
    /// 1.1.1 touch-up (the owner's word, 11 Dec): the wallpapers ticked by the box of their tiles,
    /// in the order they were ticked, and the row that acts on them: into a playlist (more than
    /// one is fine), out of the playlist shown, the ticks off.
    private(set) var tickedKeys: [String] = []
    let tickBar = NSStackView()
    let tickCountLabel = NSTextField(labelWithString: "")
    let toPlaylistButton = NSPopUpButton(frame: .zero, pullsDown: true)
    let removeFromPlaceButton = NSButton(title: "", target: nil, action: nil)
    let clearTicksButton = NSButton(title: Text.ticksClear, target: nil, action: nil)
    private var shownPlaces: [String] = ["?"]
    private var placeCommandsSignature: String?
    private var placeCommandItems: [NSMenuItem] = []
    private var tickMenuSignature: String?
    private var shownInstalledPage = 0
    let pageLabel = NSTextField(labelWithString: "")
    private var sortSignature: [InstalledSortChoice] = []
    /// The playlist strip of the target display, in the bottom bar.
    let stripView = PlaylistStripView(frame: .zero)
    /// «Открыть обои ▾».
    let openWallpaperButton = NSPopUpButton(frame: .zero, pullsDown: true)
    private(set) var stripSettings: StripSettingsController?
    private(set) var applyToAllSheet: PanelSheetController<ApplyToAllPanel>?
    private(set) var sharePresetSheet: PanelSheetController<SharePresetPanel>?
    /// «Мониторы» lies over the window as an overlay.
    let monitorsOverlay = MonitorsOverlayView()
    private let monitorsScroll = ThinScrollView()
    private var monitorsScrollHeight: NSLayoutConstraint?
    /// Asks «Безопасный запуск». The self-test answers it; the default is a sheet with the box.
    var askSafeStart: ((SafeStartQuestion, @escaping @MainActor (SafeStartAnswer) -> Void) -> Void)?
    private var askingSafeStart = false
    /// Chooses the files of «Открыть оффлайн обои»; the self-test answers it.
    var chooseOfflineFiles: ((@escaping @MainActor ([URL]) -> Void) -> Void)?
    private var shownSharedSerial = 0
    /// The sheet «Правила», once it was asked for.
    private(set) var rulesSheet: RulesSheetController?
    /// The sheets «Мониторы» and «Заставка» (increment 7), once they were asked for.
    private(set) var monitorsSheet: MonitorsSheetController?
    private(set) var screensaverSheet: ScreensaverSheetController?
    /// The sheet «Удалить Driftglass» (increment 8), once it was asked for.
    private(set) var uninstallSheet: UninstallSheetController?
    /// The sheet «Перенести с Windows» (increment 9), once it was asked for.
    private(set) var windowsSheet: WindowsSheetController?
    /// False for the self-test: nothing is put on screen.
    let live: Bool
    /// The wallpaper the model was last asked to show the settings of.
    private var requestedSettingsID: String?
    /// Called when the owner closes the window.
    var onClose: (() -> Void)?
    /// Asked before the window closes (closing it ends the application); false keeps it open.
    var shouldClose: (() -> Bool)?

    let dropView = DropView(frame: NSRect(x: 0, y: 0, width: 1200, height: 800))
    /// The one banner about the wallpapers' own program: «Обои не запущены: … [Запустить]».
    let bannerLabel = NSTextField(labelWithString: "")
    let bannerRow = NSStackView()
    /// «Монитор N», before the pop-up that chooses the display the grid acts on; both show only
    /// with several displays.
    let targetLabel = NSTextField(labelWithString: "")
    let settingsButton = NSButton(title: Text.settingsSheetTitle, target: nil, action: nil)
    /// The bottom bar: the line about the Steam client with its one button, «ОК» and «Отмена».
    let steamBarLabel = NSTextField(labelWithString: "")
    let steamBarButton = NSButton(title: Text.buttonRestartSteam, target: nil, action: nil)
    let okButton = NSButton(title: Text.buttonOK, target: nil, action: nil)
    let cancelButton = NSButton(title: Text.buttonCancelChanges, target: nil, action: nil)
    let backToGridButton = NSButton(title: Text.buttonBackToGrid, target: nil, action: nil)
    /// Closes the window (which ends the application; the wallpapers keep playing). The self-test
    /// records the call instead.
    var closeHandler: (() -> Void)?
    /// How many times the window was asked to close through «ОК», «Отмена» or the red button.
    private(set) var closeRequests = 0
    private var closing = false
    private var closeAccepted = false
    /// Asks for a birth date (the age question of the tab «Мастерская»). The self-test answers it.
    var askBirthDate: ((@escaping @MainActor (BirthDate?) -> Void) -> Void)?
    private var askingAge = false
    /// «Диагностика запуска» of «Настройки» (the application delegate shows its window).
    var showDiagnosticsHandler: (() -> Void)?
    /// 1.1.1: the panel of a reset Steam row; drawn again with the window.
    var rowPresenter: RowResetPresenter?
    /// The display the pop-up was last set to from the model (-1: every display, -2: never).
    private var shownModelTarget = -2
    let startAgentButton = NSButton(title: Text.buttonStartAgent, target: nil, action: nil)
    let stopAgentButton = NSButton(title: Text.buttonStopAgent, target: nil, action: nil)
    let rulesButton = NSButton(title: Text.buttonRules, target: nil, action: nil)
    /// The buttons of the Windows version's toolbar (increment 7): they open the two sheets.
    let monitorsButton = NSButton(title: Text.buttonMonitors, target: nil, action: nil)
    let screensaverButton = NSButton(title: Text.buttonScreensaver, target: nil, action: nil)
    let loginCheckbox = NSButton(checkboxWithTitle: Text.checkboxLogin, target: nil, action: nil)
    private let displaysStack = NSStackView()
    private let noDisplaysLabel = NSTextField(labelWithString: "")
    private(set) var displayRows: [DisplayRowView] = []
    private var levelTimer: Timer?
    private var levelLookRunning = false

    // 1.1.0 (MainWindowController+Look.swift).
    /// The tab bar with «Установлено ▾» inside its tab. The segmented control below stays as the
    /// model of the selection (in no view): older steps of the self-test set it.
    let tabBar = TabBarView(frame: .zero)
    /// The drawing of the winter skin, the first subview of the window's content.
    let backdrop = WinterBackdropView(frame: NSRect(x: 0, y: 0, width: 1200, height: 800))
    /// «Показать или скрыть подробности» at the right end of the row above the grid of «Установлено».
    let installedDetailsToggle = NSButton(title: Text.detailsToggleTip, target: nil, action: nil)
    /// The panels of «Установлено» as shown (a change is animated).
    var installedLeftShown = false
    var installedRightShown = true
    /// What the model was last told about the tab «Мастерская» being on screen.
    var workshopVisibilitySent: Bool?
    /// The right-hand buttons of the tab row show their symbols alone (a narrow window).
    var compactHeader = false
    var lookObservers: [NSObjectProtocol] = []
    var backdropScreensAsleep = false
    /// The question «Подписаться на оба?» on its way (the self-test waits for it).
    var pendingQuestion: Task<Void, Never>?
    /// Round 2: «Плейлисты» is no tab any more (the strip of the bottom bar took its place).
    let tabs = NSSegmentedControl(labels: [Text.tabLibrary, Text.tabExplore, Text.tabWorkshop], trackingMode: .selectOne, target: nil, action: nil)
    // Round 3 (MainWindowController+RoundThree.swift).
    /// The tab «Рекомендации».
    let explorePanel = ExplorePanel(frame: .zero)
    /// «Установлено ▾»: «Обои» and «Настроить заставку».
    let installedMenuButton = NSPopUpButton(frame: .zero, pullsDown: true)
    /// The bar above the grid while it chooses the screensaver.
    let screensaverBar = NSStackView()
    let screensaverHint = NSTextField(labelWithString: "")
    let screensaverModeControl = NSSegmentedControl(labels: [Text.screensaverModeMatches, Text.screensaverModeSeparate], trackingMode: .selectOne,
                                                    target: nil, action: nil)
    let screensaverDoneButton = NSButton(title: Text.screensaverModeDone, target: nil, action: nil)
    /// «Правило для приложения … сейчас активно и перекрывает ваши настройки обоев.»
    let appRuleBannerLabel = NSTextField(labelWithString: "")
    /// «Сохранить профиль…», «Загрузить профиль ▾», «Удалить профиль ▾» under «Мониторы».
    let profilesRow = NSStackView()
    let saveProfileButton = NSButton(title: Text.buttonSaveProfile, target: nil, action: nil)
    let loadProfileButton = NSPopUpButton(frame: .zero, pullsDown: true)
    let deleteProfileButton = NSPopUpButton(frame: .zero, pullsDown: true)
    var profilesSignature: [String] = ["?"]
    var appRulesSheet: PanelSheetController<AppRulesPanel>?
    var hotkeysSheet: PanelSheetController<HotkeysPanel>?
    var blockListSheet: PanelSheetController<BlockListPanel>?
    var exploreRowSheet: PanelSheetController<ExploreNewRowPanel>?
    var wizardSheet: PanelSheetController<WizardPanel>?
    /// Chooses the picture of «Открыть фоновое изображение» and the file or folder of a property;
    /// the self-test answers them.
    var choosePicture: ((@escaping @MainActor (URL?) -> Void) -> Void)?
    var chooseFileForProperty: ((_ directory: Bool, _ decide: @escaping @MainActor (URL?) -> Void) -> Void)?
    let countLabel = NSTextField(labelWithString: "")
    let addButton = NSButton(title: Text.buttonAdd, target: nil, action: nil)
    let reloadButton = NSButton(title: Text.buttonReload, target: nil, action: nil)
    let steamLabel = NSTextField(labelWithString: "")
    let steamImportButton = NSButton(title: Text.buttonSteamImport, target: nil, action: nil)

    private let libraryPane = NSStackView()
    let searchField = NSSearchField()
    let kindPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    let favouritesOnlyCheckbox = NSButton(checkboxWithTitle: Text.checkboxFavouritesOnly, target: nil, action: nil)
    let collectionPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    let collectionsMenuButton = NSPopUpButton(frame: .zero, pullsDown: true)
    let playlistsMenuButton = NSPopUpButton(frame: .zero, pullsDown: true)
    let presencePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    let sortPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    /// The filter by content rating (increment 6).
    let ratingPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    let emptyLabel = NSTextField(wrappingLabelWithString: "")
    let targetPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    let applyButton = NSButton(title: Text.buttonApply, target: nil, action: nil)
    /// Why «Применить» is disabled for the chosen wallpaper although its files are here (a
    /// program for Windows): one line under the row of buttons, hidden otherwise.
    let applyReasonLabel = NSTextField(labelWithString: "")
    let favouriteCheckbox = NSButton(checkboxWithTitle: Text.checkboxFavourite, target: nil, action: nil)
    let copyCommandButton = NSButton(title: Text.buttonCopyDownloadCommand, target: nil, action: nil)
    let revealButton = NSButton(title: Text.buttonReveal, target: nil, action: nil)
    let removeButton = NSButton(title: Text.buttonRemove, target: nil, action: nil)

    private let progressRow = NSStackView()
    let progressBar = NSProgressIndicator()
    let progressLabel = NSTextField(labelWithString: "")
    private let messageLabel = NSTextField(wrappingLabelWithString: "")
    private let spinner = NSProgressIndicator()
    private var shownMessageSerial = -1
    private var popupDisplays: [DisplayInfo] = []
    private var shownCollections: [CollectionInfo] = []
    private var paneChosen = false
    private var renderingFilter = false
    /// What the pull-down "Коллекции" was last built from; it is rebuilt only when that changes,
    /// so a redraw never replaces a menu that is open.
    private var collectionsMenuSignature: [String] = ["?"]
    private var playlistsMenuSignature: [String] = ["?"]

    /// Asks before files are deleted. The self-test replaces it; the default is a sheet on the window.
    var confirm: ((Confirmation, @escaping @MainActor (Bool) -> Void) -> Void)?
    /// Asks for a line of text. The self-test replaces it; the default is a sheet with a text field.
    var askText: ((TextQuestion, @escaping @MainActor (String?) -> Void) -> Void)?
    /// Puts text on the clipboard.
    var copyHandler: (String) -> Bool
    /// Reads the text on the clipboard (only for «Загрузить» → «Из буфера обмена»), at most
    /// `PresetDocument.maximumBytes` and one byte more.
    var clipboardReader: () -> String?
    /// Chooses a file for «Загрузить» → «Из файла…» (an open panel); the self-test answers it.
    var choosePresetFile: ((@escaping @MainActor (URL?) -> Void) -> Void)?
    /// Opens an address, only for the button that says so: one of the four steam:// addresses of
    /// `SteamAddresses`, or the pane of System Settings for the sound permission.
    var openAddressHandler: (URL) -> Bool
    /// Opens a file with the program the system has for it (the recovery instructions).
    var openFileHandler: (URL) -> Bool
    /// The recovery instructions (`docs/03-library-recovery.md`), when they were found.
    let guide: URL?

    /// `live` false (the self-test): nothing is remembered, and until the self-test puts its own
    /// recorders in, a copy or an open does nothing and reports failure, so no run of it can reach
    /// the clipboard or Steam by accident.
    init(model: AppModel, live: Bool) {
        self.model = model
        self.live = live
        guide = RecoveryGuide.locate()
        if live {
            copyHandler = { text in
                NSPasteboard.general.clearContents()
                return NSPasteboard.general.setString(text, forType: .string)
            }
            openAddressHandler = { NSWorkspace.shared.open($0) }
            openFileHandler = { NSWorkspace.shared.open($0) }
            clipboardReader = { NSPasteboard.general.string(forType: .string).map(PresetDocument.bounded) }
        } else {
            clipboardReader = { nil }
            copyHandler = { _ in false }
            openAddressHandler = { _ in false }
            openFileHandler = { _ in false }
        }
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: true)
        super.init()
        window.title = Text.appName
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 1160, height: 680)
        window.delegate = self
        window.contentView = dropView
        buildLayout()
        ensureMonitorsSheet()
        wire()
        window.center()
        if live { window.setFrameAutosaveName("DriftglassMainWindow4") }
        render()
    }

    // MARK: - Layout

    private func sectionTitle(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = NSFont.systemFont(ofSize: 13, weight: .bold)
        return label
    }

    /// A horizontal row that fills its width; the view that hugs least takes the spare room.
    private func row(_ views: [NSView], alignment: NSLayoutConstraint.Attribute = .centerY) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .horizontal
        stack.distribution = .fill
        stack.alignment = alignment
        stack.spacing = 10
        stack.setHuggingPriority(.defaultHigh, for: .vertical)
        // Buttons keep their own width; the spare room goes to the labels and spacers.
        for case let button as NSButton in views {
            button.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        }
        return stack
    }

    private func spacer() -> NSView {
        let view = NSView()
        view.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        view.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        return view
    }

    private func flexible(_ label: NSTextField) {
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.setContentHuggingPriority(.defaultLow, for: .horizontal)
    }

    private func buildLayout() {
        // The agent block left the window (increment 11): the application starts the wallpapers
        // itself, and a failure is this one banner.
        flexible(bannerLabel)
        bannerLabel.textColor = .systemRed
        bannerLabel.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        let agentRow = bannerRow
        bannerRow.orientation = .horizontal
        bannerRow.alignment = .centerY
        bannerRow.spacing = 10
        bannerRow.addArrangedSubview(bannerLabel)
        bannerRow.addArrangedSubview(startAgentButton)
        startAgentButton.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        bannerRow.isHidden = true

        displaysStack.orientation = .vertical
        displaysStack.alignment = .leading
        displaysStack.spacing = 8
        displaysStack.distribution = .fill
        displaysStack.setHuggingPriority(.defaultHigh, for: .vertical)
        noDisplaysLabel.textColor = .secondaryLabelColor
        displaysStack.addArrangedSubview(noDisplaysLabel)

        tabs.selectedSegment = Pane.library.rawValue
        tabs.segmentStyle = .rounded
        tabs.setContentHuggingPriority(.required, for: .horizontal)
        tabs.setContentCompressionResistancePriority(.required, for: .horizontal)
        countLabel.textColor = .secondaryLabelColor
        flexible(countLabel)
        targetLabel.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        targetLabel.setContentHuggingPriority(.required, for: .horizontal)
        targetLabel.isHidden = true
        targetPopup.isHidden = true
        targetPopup.toolTip = Text.chooseMonitorTip
        backToGridButton.isHidden = true
        // 1.1.0: the tab bar takes the place of the segmented tabs and of the «▾» next to them.
        // 1.1.1 touch-up: no «Добавить…» in the row (the owner's word); it stays in «Файл».
        // 1.1.1 touch-up (the owner's word): the counts line is gone from the top; the tabs come first.
        let libraryRow = row([tabBar, targetLabel, targetPopup, backToGridButton, spacer(), monitorsButton, settingsButton,
                              reloadButton], alignment: .bottom)

        // The line about the Steam folders lives in the sheet «Получение обоев» now.
        steamLabel.font = NSFont.systemFont(ofSize: 12)
        steamLabel.lineBreakMode = .byTruncatingTail

        // The library pane: filters, the grid, what to do with the selection.
        searchField.placeholderString = Text.searchPlaceholder
        searchField.sendsSearchStringImmediately = true
        searchField.sendsWholeSearchString = false
        searchField.widthAnchor.constraint(equalToConstant: 230).isActive = true
        searchField.toolTip = Text.searchTip
        kindPopup.addItem(withTitle: Text.filterAllKinds)
        kindPopup.lastItem?.representedObject = nil
        for kind in [ItemKind.scene, .video, .web, .application, .preset] {
            kindPopup.addItem(withTitle: Text.kindFilterName(kind))
            kindPopup.lastItem?.representedObject = kind.rawValue
        }
        for presence in LibraryFilter.Presence.allCases {
            presencePopup.addItem(withTitle: Text.presenceName(presence))
            presencePopup.lastItem?.tag = presence.rawValue
        }
        for sort in LibraryFilter.Sort.allCases {
            sortPopup.addItem(withTitle: Text.sortName(sort))
            sortPopup.lastItem?.tag = sort.rawValue
        }
        ratingPopup.addItem(withTitle: Text.ratingAll)
        ratingPopup.lastItem?.representedObject = nil
        for rating in ["Everyone", "Questionable", "Mature"] {
            ratingPopup.addItem(withTitle: Text.contentRatingName(rating))
            ratingPopup.lastItem?.representedObject = rating
        }
        ratingPopup.widthAnchor.constraint(lessThanOrEqualToConstant: 170).isActive = true
        collectionPopup.addItem(withTitle: Text.filterAllCollections)
        collectionsMenuButton.addItem(withTitle: Text.collectionsMenu)
        playlistsMenuButton.addItem(withTitle: Text.playlistsMenu)
        // A long collection name must not push the row out of the window.
        collectionPopup.widthAnchor.constraint(lessThanOrEqualToConstant: 190).isActive = true
        for popup in [kindPopup, collectionPopup, presencePopup, ratingPopup, sortPopup, targetPopup] {
            popup.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        // Round 2: the row above the grid as Wallpaper Engine has it: the search field,
        // «Фильтры (N из M)», the order and its direction. The pop-ups of before (kind, presence,
        // rating, the old order) and «Только избранные» are in no view: the filter column took
        // their place, and only older self-test steps still press them.
        filtersButton.setButtonType(.pushOnPushOff)
        filtersButton.bezelStyle = .rounded
        directionButton.bezelStyle = .rounded
        directionButton.toolTip = Text.installedDirectionTip
        directionButton.setContentHuggingPriority(.required, for: .horizontal)
        installedSortPopup.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        pageLabel.textColor = .secondaryLabelColor
        pageLabel.font = NSFont.systemFont(ofSize: 11)
        pageLabel.setContentHuggingPriority(.required, for: .horizontal)
        installedDetailsToggle.bezelStyle = .rounded
        installedDetailsToggle.setSymbol("sidebar.right", only: true)
        installedDetailsToggle.toolTip = Text.detailsToggleTip
        // 1.1.1 touch-up: «Коллекции ▾» moved up here from the row under the grid, which is gone.
        // 1.1.1 touch-up: one collections control (it filters and manages), then «Показано: … ·
        // страница N из M» right of it; the counts of the library are its tip.
        let filterRow = row([searchField, filtersButton, installedSortPopup, directionButton, collectionPopup, pageLabel, spacer(),
                             installedDetailsToggle])

        grid.scrollView.translatesAutoresizingMaskIntoConstraints = false
        grid.scrollView.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .vertical)
        grid.scrollView.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        emptyLabel.alignment = .center
        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false

        targetPopup.widthAnchor.constraint(lessThanOrEqualToConstant: 220).isActive = true
        // No «Применить»: a click on an installed tile shows it (increment 11). The button itself
        // stays as an unseen control that does the same for the chosen tile.
        // 1.1.1 touch-up (the owner's word: the bottom was too heavy): no row of buttons under the
        // grid. The favourite is the heart of the details; Finder, removal, collections and the
        // rest are «≡» of the details and the tile's menu, which act on the whole selection.
        // The controls stay, unseen, for the steps of the self-test that press them.
        let applyRow = row([favouriteCheckbox, spacer(), copyCommandButton, revealButton, removeButton])
        favouriteCheckbox.allowsMixedState = true
        applyReasonLabel.font = NSFont.systemFont(ofSize: 11)
        applyReasonLabel.textColor = .systemOrange
        applyReasonLabel.lineBreakMode = .byTruncatingTail
        applyReasonLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        applyReasonLabel.isHidden = true

        // The grid and, to its right, the settings of the chosen wallpaper.
        // Round 2: the filter column to the left of the grid, the pager under it.
        let gridColumn = NSStackView(views: [grid.scrollView, pager])
        gridColumn.orientation = .vertical
        gridColumn.spacing = 4
        gridColumn.setHuggingPriority(NSLayoutConstraint.Priority(1), for: .vertical)
        gridColumn.setHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        grid.scrollView.widthAnchor.constraint(equalTo: gridColumn.widthAnchor).isActive = true
        pager.widthAnchor.constraint(equalTo: gridColumn.widthAnchor).isActive = true
        pager.setContentHuggingPriority(.required, for: .vertical)
        filterColumn.isHidden = true
        let middle = NSStackView(views: [filterColumn, gridColumn, settingsPanel])
        middle.orientation = .horizontal
        middle.alignment = .top
        middle.distribution = .fill
        middle.spacing = 10
        middle.setHuggingPriority(NSLayoutConstraint.Priority(1), for: .vertical)
        gridColumn.heightAnchor.constraint(equalTo: middle.heightAnchor).isActive = true
        filterColumn.heightAnchor.constraint(equalTo: middle.heightAnchor).isActive = true
        settingsPanel.heightAnchor.constraint(equalTo: middle.heightAnchor).isActive = true

        libraryPane.orientation = .vertical
        libraryPane.alignment = .leading
        libraryPane.spacing = 6
        libraryPane.distribution = .fill
        buildRoundThreeLayout()
        _ = applyRow
        for view in [screensaverBar, filterRow, middle, applyReasonLabel] as [NSView] {
            libraryPane.addArrangedSubview(view)
            view.widthAnchor.constraint(equalTo: libraryPane.widthAnchor).isActive = true
        }
        libraryPane.translatesAutoresizingMaskIntoConstraints = false

        // Both panes lie in one container; one of them is hidden.
        let panes = NSView()
        panes.translatesAutoresizingMaskIntoConstraints = false
        panes.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .vertical)
        panes.addSubview(libraryPane)
        // The tab «Плейлисты» is gone (round 2). Its panel is in no view; the older self-test
        // steps still drive the saved playlists through it.
        panes.addSubview(workshopPanel)
        panes.addSubview(workshopGrid)
        panes.addSubview(explorePanel)
        panes.addSubview(emptyLabel)

        progressBar.style = .bar
        progressBar.controlSize = .small
        progressBar.minValue = 0
        progressBar.widthAnchor.constraint(equalToConstant: 220).isActive = true
        progressLabel.textColor = .secondaryLabelColor
        flexible(progressLabel)
        progressRow.orientation = .horizontal
        progressRow.alignment = .centerY
        progressRow.spacing = 10
        progressRow.addArrangedSubview(progressBar)
        progressRow.addArrangedSubview(progressLabel)
        progressRow.isHidden = true

        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        messageLabel.isSelectable = true
        // 1.1.1 touch-up: in the bottom row, up to two lines; the whole text is its tip.
        messageLabel.maximumNumberOfLines = 2
        messageLabel.lineBreakMode = .byWordWrapping
        messageLabel.cell?.truncatesLastVisibleLine = true
        messageLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        messageLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        messageLabel.font = NSFont.systemFont(ofSize: 12)

        // The bottom bar: what the Steam client is doing, «ОК» and «Отмена».
        flexible(steamBarLabel)
        steamBarLabel.font = NSFont.systemFont(ofSize: 11)
        okButton.keyEquivalent = "\r"
        // «Отмена» has no key: it puts back every wallpaper chosen in this session and ends the
        // application without a question, and Escape is what a hand presses to leave a search
        // box or a menu. The button is the contract's; the key was never in it.
        okButton.toolTip = Text.okTip
        // Round 2: «Открыть обои ▾» with «Открыть оффлайн обои», and above the bar the playlist
        // strip of the target display.
        openWallpaperButton.addItem(withTitle: Text.openWallpaperButton)
        openWallpaperButton.addItem(withTitle: Text.openOfflineWallpaper)
        openWallpaperButton.lastItem?.target = self
        openWallpaperButton.lastItem?.action = #selector(openOfflineWithPanel(_:))
        // Round 3: «Открыть фоновое изображение (без анимации)» (the agent's still-picture kind).
        openWallpaperButton.addItem(withTitle: Text.openPictureItem)
        openWallpaperButton.lastItem?.target = self
        openWallpaperButton.lastItem?.action = #selector(openPictureWithPanel(_:))
        openWallpaperButton.setContentHuggingPriority(.required, for: .horizontal)
        // 1.1.1 touch-up: one row at the bottom, as in Wallpaper Engine: «Открыть обои» at the left,
        // what just happened and what the Steam client does in the middle, «ОК» and «Отмена».
        let bottomRow = row([openWallpaperButton, spinner, messageLabel, steamBarLabel, steamBarButton, okButton, cancelButton])
        // The Steam line keeps up to 380 pt; a long message gives way first (its tip has it all).
        steamBarLabel.lineBreakMode = .byTruncatingTail
        steamBarLabel.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(260), for: .horizontal)
        steamBarLabel.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        steamBarLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 380).isActive = true
        messageLabel.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(200), for: .horizontal)
        steamBarButton.isHidden = true

        // 1.1.1 touch-up: the row of the ticked wallpapers, over the strip; hidden while none is.
        for button in [removeFromPlaceButton, clearTicksButton] {
            button.bezelStyle = .rounded
            button.imagePosition = .imageLeading
        }
        removeFromPlaceButton.image = NSImage(systemSymbolName: "minus.circle", accessibilityDescription: nil)
        clearTicksButton.image = NSImage(systemSymbolName: "xmark.circle", accessibilityDescription: nil)
        toPlaylistButton.addItem(withTitle: Text.ticksToPlaylist)
        toPlaylistButton.item(at: 0)?.image = NSImage(systemSymbolName: "text.badge.plus", accessibilityDescription: nil)
        tickCountLabel.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        for view in [tickCountLabel, toPlaylistButton, removeFromPlaceButton, clearTicksButton] as [NSView] { tickBar.addArrangedSubview(view) }
        tickBar.addArrangedSubview(spacer())
        tickBar.orientation = .horizontal
        tickBar.alignment = .centerY
        tickBar.spacing = 8
        tickBar.isHidden = true
        collectionPopup.toolTip = Text.placeTip

        let column = NSStackView(views: [agentRow, appRuleBannerLabel, libraryRow, panes, tickBar, stripView, progressRow, bottomRow])
        column.orientation = .vertical
        column.distribution = .fill
        column.alignment = .leading
        column.spacing = 6
        column.translatesAutoresizingMaskIntoConstraints = false
        // 1.1.0: the winter backdrop lies below every control.
        backdrop.translatesAutoresizingMaskIntoConstraints = false
        backdrop.live = live
        dropView.addSubview(backdrop)
        dropView.addSubview(column)
        // The overlay «Мониторы» lies over everything of the window; hidden until it is asked for.
        monitorsOverlay.translatesAutoresizingMaskIntoConstraints = false
        monitorsOverlay.isHidden = true
        monitorsScroll.translatesAutoresizingMaskIntoConstraints = false
        monitorsScroll.hasVerticalScroller = true
        monitorsScroll.borderType = .lineBorder
        monitorsScroll.drawsBackground = true
        monitorsOverlay.addSubview(monitorsScroll)
        dropView.addSubview(monitorsOverlay)
        profilesRow.translatesAutoresizingMaskIntoConstraints = false
        monitorsOverlay.addSubview(profilesRow)
        let overlayHeight = monitorsScroll.heightAnchor.constraint(equalToConstant: 400)
        monitorsScrollHeight = overlayHeight
        var constraints = [
            backdrop.topAnchor.constraint(equalTo: dropView.topAnchor),
            backdrop.bottomAnchor.constraint(equalTo: dropView.bottomAnchor),
            backdrop.leadingAnchor.constraint(equalTo: dropView.leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: dropView.trailingAnchor),
            monitorsOverlay.topAnchor.constraint(equalTo: dropView.topAnchor),
            monitorsOverlay.bottomAnchor.constraint(equalTo: dropView.bottomAnchor),
            monitorsOverlay.leadingAnchor.constraint(equalTo: dropView.leadingAnchor),
            monitorsOverlay.trailingAnchor.constraint(equalTo: dropView.trailingAnchor),
            monitorsScroll.topAnchor.constraint(equalTo: monitorsOverlay.topAnchor, constant: 8),
            monitorsScroll.centerXAnchor.constraint(equalTo: monitorsOverlay.centerXAnchor),
            monitorsScroll.widthAnchor.constraint(equalToConstant: MonitorsPanel.size.width + 18),
            overlayHeight,
            column.topAnchor.constraint(equalTo: dropView.topAnchor, constant: 16),
            column.bottomAnchor.constraint(equalTo: dropView.bottomAnchor, constant: -14),
            column.leadingAnchor.constraint(equalTo: dropView.leadingAnchor, constant: 16),
            column.trailingAnchor.constraint(equalTo: dropView.trailingAnchor, constant: -16),
            panes.heightAnchor.constraint(greaterThanOrEqualToConstant: 260),
            emptyLabel.centerXAnchor.constraint(equalTo: grid.scrollView.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: grid.scrollView.centerYAnchor),
            emptyLabel.widthAnchor.constraint(lessThanOrEqualTo: grid.scrollView.widthAnchor, constant: -60),
            messageLabel.heightAnchor.constraint(greaterThanOrEqualToConstant: 32),
        ]
        constraints += [
            profilesRow.topAnchor.constraint(equalTo: monitorsScroll.bottomAnchor, constant: 8),
            profilesRow.centerXAnchor.constraint(equalTo: monitorsOverlay.centerXAnchor),
        ]
        for pane in [libraryPane, workshopPanel, workshopGrid, explorePanel] as [NSView] {
            constraints += [
                pane.topAnchor.constraint(equalTo: panes.topAnchor),
                pane.bottomAnchor.constraint(equalTo: panes.bottomAnchor),
                pane.leadingAnchor.constraint(equalTo: panes.leadingAnchor),
                pane.trailingAnchor.constraint(equalTo: panes.trailingAnchor),
            ]
        }
        // Every row is as wide as the column.
        for row in [agentRow, appRuleBannerLabel, libraryRow, panes, tickBar, stripView, progressRow, bottomRow] as [NSView] {
            constraints.append(row.widthAnchor.constraint(equalTo: column.widthAnchor))
        }
        NSLayoutConstraint.activate(constraints)
    }

    private func wire() {
        func connect(_ control: NSControl, _ action: Selector) {
            control.target = self
            control.action = action
        }
        connect(startAgentButton, #selector(startAgent(_:)))
        connect(stopAgentButton, #selector(stopAgent(_:)))
        connect(loginCheckbox, #selector(toggleLoginItem(_:)))
        connect(rulesButton, #selector(showRules(_:)))
        connect(monitorsButton, #selector(showMonitors(_:)))
        connect(screensaverButton, #selector(showScreensaver(_:)))
        monitorsButton.toolTip = Text.monitorsButtonTip
        screensaverButton.toolTip = Text.screensaverButtonTip
        connect(tabs, #selector(tabChanged(_:)))
        connect(addButton, #selector(addWithPanel(_:)))
        connect(reloadButton, #selector(reloadLibrary(_:)))
        connect(steamImportButton, #selector(steamImport(_:)))
        for control in [searchField, kindPopup, favouritesOnlyCheckbox, collectionPopup, presencePopup, ratingPopup, sortPopup] as [NSControl] {
            connect(control, #selector(filterChanged(_:)))
        }
        connect(applyButton, #selector(applySelected(_:)))
        connect(targetPopup, #selector(targetChanged(_:)))
        connect(settingsButton, #selector(showSettings(_:)))
        connect(steamBarButton, #selector(steamBarPressed(_:)))
        connect(okButton, #selector(okPressed(_:)))
        connect(cancelButton, #selector(cancelPressed(_:)))
        connect(backToGridButton, #selector(backToGrid(_:)))
        connect(favouriteCheckbox, #selector(toggleFavourite(_:)))
        connect(copyCommandButton, #selector(copySelectedCommands(_:)))
        connect(revealButton, #selector(revealSelected(_:)))
        connect(removeButton, #selector(removeSelected(_:)))
        copyCommandButton.toolTip = Text.copyCommandTip
        connect(contentPanel.guideButton, #selector(openGuide(_:)))
        connect(contentPanel.openConsoleButton, #selector(openSteamConsole(_:)))
        connect(contentPanel.copyBaseButton, #selector(copyBaseCommand(_:)))
        connect(contentPanel.collectionField, #selector(importCollection(_:)))
        connect(contentPanel.importCollectionButton, #selector(importCollection(_:)))
        connect(contentPanel.importFilesButton, #selector(importWantedFilesWithPanel(_:)))
        connect(contentPanel.refreshMetadataButton, #selector(refreshMetadata(_:)))
        connect(contentPanel.copyPlanButton, #selector(copyPlanCommands(_:)))
        connect(contentPanel.saveCommandsButton, #selector(saveCommandsWithPanel(_:)))
        contentPanel.onDeleteList = { [weak self] name in self?.deleteWantedList(name) }
        // Increment 9.
        connect(contentPanel.windowsButton, #selector(showWindowsTransfer(_:)))
        connect(contentPanel.steamSubscriptionsButton, #selector(openSteamSubscriptions(_:)))
        connect(contentPanel.steamFavouritesButton, #selector(openSteamFavourites(_:)))
        connect(contentPanel.copyBatchButton, #selector(copyConsoleBatch(_:)))
        connect(contentPanel.resetCalibrationButton, #selector(resetConsoleCalibration(_:)))

        settingsPanel.onAction = { [weak self] action in self?.model.perform(action) }
        // 1.1.1 touch-up: «≡» of the details is the tile's own menu; the author's avatar comes
        // through the pictures of the Workshop.
        settingsPanel.menuForItem = { [weak self] id in self?.detailsMenu(id) }
        settingsPanel.loadPicture = { [weak self] address, completion in
            self?.workshopGrid.pictures.image(address, maxPixelSize: 64, owner: AnyHashable("details-avatar"), completion: completion)
        }
        playlistsPanel.onAction = { [weak self] action in self?.model.perform(action) }
        playlistsPanel.onSelectionChange = { [weak self] in self?.render() }
        playlistsPanel.onProblem = { [weak self] text in self?.model.report(text, isError: true) }
        playlistsPanel.onNote = { [weak self] text in self?.model.report(text, isError: false) }
        playlistsPanel.onNew = { [weak self] in self?.createPlaylist(keys: []) }
        playlistsPanel.onNewFromCollection = { [weak self] collection in self?.createPlaylist(fromCollection: collection) }
        playlistsPanel.onRename = { [weak self] name in self?.renamePlaylist(name) }
        playlistsPanel.onDelete = { [weak self] name in self?.deletePlaylist(name) }
        workshopPanel.onAction = { [weak self] action in self?.model.perform(action) }
        workshopPanel.site = model.workshopSite
        workshopPanel.rulesDirectory = model.paths.supportDirectory.appendingPathComponent("cache/workshop-rules", isDirectory: true)
        grid.thumbnails.frameCache = VideoFrameCache(directory: model.library.videoFrameDirectory)
        dropView.onDrop = { [weak self] urls in self?.addURLs(urls) }
        grid.onSelectionChange = { [weak self] in self?.renderSelection() }
        grid.onActivate = { [weak self] item in self?.activate(item) }
        grid.menuProvider = { [weak self] item in self?.menu(for: item) }
        // Increment 11: a click on an installed tile shows it on the target display at once; the
        // arrow keys move and show; Delete asks and unsubscribes or removes.
        grid.onClick = { [weak self] item in
            guard let self else { return }
            // Round 3: while the grid chooses the screensaver a click chooses it.
            if self.model.screensaverMode {
                self.model.perform(.screensaverChoose(item.id))
            } else {
                self.model.tileClicked(item.id)
            }
        }
        grid.onKeyMove = { [weak self] in
            guard let self, let item = self.grid.selectedItem else { return }
            self.model.tileClicked(item.id)
        }
        grid.onDelete = { [weak self] in self?.deleteSelected() }
        // Round 2: the check box of a tile, the filter column, the order, the pager, the strip.
        // 1.1.1 touch-up (the owner's word): the box ticks the wallpaper; the row over the strip
        // puts the ticked ones into a playlist.
        grid.onPlaylistToggle = { [weak self] item in self?.toggleTick(item.id) }
        connect(removeFromPlaceButton, #selector(removeTickedFromPlace(_:)))
        connect(clearTicksButton, #selector(clearTicks(_:)))
        filterColumn.onAction = { [weak self] action in self?.model.perform(action) }
        filterColumn.isSectionOpen = { [weak self] group in self?.model.filterSectionOpen(group) ?? AppModel.filterSectionsOpenByDefault.contains(group) }
        filterColumn.onSectionToggle = { [weak self] group, open in self?.model.setFilterSectionOpen(group, open) }
        connect(filtersButton, #selector(toggleInstalledFilters(_:)))
        connect(installedSortPopup, #selector(installedSortChanged(_:)))
        connect(directionButton, #selector(installedDirectionChanged(_:)))
        pager.onPage = { [weak self] page in self?.model.perform(.installedPage(page)) }
        pager.onGap = { [weak self] in
            guard let self else { return }
            self.ask(TextQuestion(title: Text.pagerPrompt, initial: "")) { typed in
                guard let typed, let page = WorkshopPager.page(typed: typed, total: self.model.installed.pageCount) else { return }
                self.model.perform(.installedPage(page))
            }
        }
        stripView.thumbnails = grid.thumbnails
        stripView.onAction = { [weak self] action in self?.model.perform(action) }
        stripView.onSave = { [weak self] in self?.saveStrip() }
        stripView.onConfigure = { [weak self] in self?.showStripSettings() }
        stripView.onDeleteSaved = { [weak self] name in self?.deleteSavedPlaylist(name) }
        stripView.onDayEnd = { [weak self] entryID in self?.askDayEnd(entryID) }
        stripView.presetNames = { [weak self] key in self?.model.strip?.presets[key] ?? [] }
        monitorsOverlay.onBackgroundClick = { [weak self] in self?.closeMonitors() }
        workshopGrid.onAction = { [weak self] action in self?.model.perform(action) }
        workshopGrid.onUnsubscribe = { [weak self] id in self?.askUnsubscribe(id) }
        workshopGrid.onApplyInstalled = { [weak self] id in self?.applyInstalled(id) }
        workshopGrid.menuProvider = { [weak self] tile, selection in self?.menu(for: tile, selection: selection) }
        workshopGrid.askPage = { [weak self] decide in
            self?.ask(TextQuestion(title: Text.pagerPrompt, initial: "")) { typed in decide(typed) }
        }
        model.onChange = { [weak self] in self?.render() }
        model.copyText = { [weak self] text in self?.copyHandler(text) ?? false }
        model.openAddress = { [weak self] address in self?.openAddressHandler(address) ?? false }
        model.onAudioLevel = { [weak self] in self?.renderLevels() }
        model.showWorkshopPane = { [weak self] in self?.showPane(.workshop) }
        model.showWorkshopAddress = { [weak self] address in
            guard let self else { return }
            self.showPane(.workshop)
            self.workshopPanel.open(address)
        }
        settingsPanel.onPresetRequest = { [weak self] request in self?.presetRequest(request) }
        wireRoundThree()
        wireLook()
    }

    // MARK: - Drawing the model

    func render() {
        let banner = model.engineBanner
        bannerRow.isHidden = banner == nil
        bannerLabel.stringValue = banner?.text ?? ""
        bannerLabel.toolTip = banner?.text
        let running = model.snapshot != nil
        let jobLoaded = model.jobStatus?.loaded ?? false
        startAgentButton.isEnabled = !model.isBusy && !(running && jobLoaded)
        stopAgentButton.isEnabled = !model.isBusy && (jobLoaded || running)
        loginCheckbox.state = model.loginItemEnabled ? .on : .off

        renderDisplays()
        renderTargets()
        renderFilter()
        if !paneChosen, model.libraryLoaded {
            paneChosen = true
            tabs.selectedSegment = Pane.library.rawValue
        }

        let pane = Pane(rawValue: tabs.selectedSegment) ?? .library
        libraryPane.isHidden = pane != .library
        renderLook(pane: pane)
        renderRoundThree(pane: pane)
        rowPresenter?.render()
        playlistsPanel.update(model: model)
        renderInstalled()
        renderDialogs()
        // «Мастерская»: the native grid; the web view only after «Показать страницы Steam здесь».
        let steamPages = model.workshop.showsSteamPages
        workshopGrid.isHidden = pane != .workshop || steamPages
        workshopPanel.isHidden = pane != .workshop || !steamPages
        backToGridButton.isHidden = workshopPanel.isHidden
        workshopPanel.subscribeMode = true
        if pane == .workshop {
            // The first look at the tab is what loads the first page.
            if steamPages {
                workshopPanel.activate()
            } else if !model.workshop.opened {
                model.perform(.workshopOpen)
            }
        }
        workshopPanel.update(model: model)
        workshopGrid.update(model: model)
        // The age question of the filter panel.
        if model.workshop.ageQuestion != nil, !askingAge {
            askingAge = true
            birthDateQuestion { [weak self] answer in
                guard let self else { return }
                self.askingAge = false
                if let answer {
                    self.model.perform(.workshopAgeAnswer(year: answer.year, month: answer.month, day: answer.day))
                } else {
                    self.model.perform(.workshopAgeCancel)
                }
            }
        }
        // The bottom bar and the header of the grid.
        let bar = model.steamBar
        steamBarLabel.stringValue = bar.text
        steamBarLabel.toolTip = bar.tip.isEmpty ? bar.text : bar.text + "\n" + bar.tip
        steamBarLabel.textColor = bar.isWarning ? .systemOrange : .secondaryLabelColor
        steamBarButton.isHidden = bar.button == nil
        steamBarButton.isEnabled = !bar.busy && !model.isBusy
        steamBarButton.toolTip = bar.tip
        cancelButton.toolTip = model.cancelBlocked ?? Text.cancelTip
        // «Монитор N · Выбрать монитор:» and the pop-up of the displays, only with several displays.
        let header = model.targetHeaderWords
        targetLabel.stringValue = header.map { $0 + ":" } ?? ""
        targetLabel.toolTip = model.targetHeader
        targetLabel.isHidden = header == nil
        targetPopup.isHidden = header == nil
        if let sheet = settingsSheet, sheet.isOpen {
            sheet.panel.update(model.settingsWindowView, busy: model.isBusy)
            Look.decorate(sheet.panel)
        }
        // Review fix: the animated previews play only while «Установлено» is seen.
        grid.setPreviewsSeen(pane == .library && previewsSeen)
        rulesSheet?.panel.update(model.rulesView, busy: model.isBusy)
        rulesSheet?.panel.updateAudio(model.audioView, rules: model.rulesView, busy: model.isBusy)
        if let sheet = monitorsSheet, sheet.isOpen {
            sheet.panel.update(model.monitorsView, busy: model.isBusy)
            sheet.panel.updateRoundTwo(offersStopPlay: model.offersStopPlay, busy: model.isBusy)
            fitMonitorsOverlay()
        }
        if let sheet = screensaverSheet, sheet.isOpen {
            sheet.panel.update(model.screensaverView, busy: model.isBusy)
            sheet.fit()
        }
        if let sheet = uninstallSheet, sheet.isOpen {
            sheet.panel.update(model.uninstallView)
            sheet.fit()
        }
        if let sheet = windowsSheet, sheet.isOpen {
            sheet.panel.update(model.windowsView)
            sheet.fit()
        }

        steamLabel.stringValue = Text.steamStatusLine(model.steam, checked: model.steamChecked)
        steamLabel.toolTip = steamLabel.stringValue + "\n" + Text.steamStatusTip(model.steam)
        steamImportButton.isEnabled = model.steamChecked

        grid.setTileSize(model.installed.tileSize)
        grid.setItems(model.items, busyItemID: model.applyingItemID, baseReason: Text.sceneTileNote(model.base),
                      inPlaylist: Set(tickedKeys))
        renderTickBar()
        countLabel.stringValue = model.libraryLoaded
            ? Text.itemCount(shown: model.items.count, present: model.presentCount, missing: model.missingCount) : Text.libraryLoading
        // The counts of the library are the tip of the page line (review fix: set after they are).
        pageLabel.toolTip = countLabel.stringValue.isEmpty ? nil : countLabel.stringValue
        var empty: String?
        if let failure = model.libraryFailure {
            empty = failure
        } else if !model.libraryLoaded {
            empty = Text.libraryLoading
        } else if model.totalCount == 0 {
            empty = Text.libraryEmpty
        } else if model.items.isEmpty {
            empty = Text.filterFoundNothing
        }
        emptyLabel.stringValue = empty ?? ""
        emptyLabel.textColor = model.libraryFailure == nil ? .secondaryLabelColor : .systemRed
        emptyLabel.isHidden = empty == nil || pane != .library
        renderSelection()

        contentPanel.update(model: model, depotQuietMinutes: Int(model.library.environment.bridgePolicy.depotQuietSeconds / 60),
                            guideAvailable: guide != nil)

        if let progress = model.progress {
            progressRow.isHidden = false
            progressLabel.stringValue = progress.text
            if progress.total > 0 {
                progressBar.isIndeterminate = false
                progressBar.maxValue = Double(progress.total)
                progressBar.doubleValue = Double(progress.done)
            } else {
                progressBar.isIndeterminate = true
            }
        } else {
            progressRow.isHidden = true
        }

        // 1.1.1 touch-up: the message shares the bottom row; it wraps at the width the row leaves it
        // (0: the label's own frame), not at the window's.
        messageLabel.preferredMaxLayoutWidth = 0
        if let message = model.message, message.serial != shownMessageSerial {
            shownMessageSerial = message.serial
            messageLabel.stringValue = message.text
            messageLabel.toolTip = message.text
            messageLabel.textColor = message.isError ? .systemRed : .labelColor
        }
        // Hidden while idle, so the stack view gives its place to the message.
        if model.isBusy {
            spinner.isHidden = false
            spinner.startAnimation(nil)
        } else {
            spinner.stopAnimation(nil)
            spinner.isHidden = true
        }
    }

    private func renderDisplays() {
        let displays = model.displays
        if displays.map(\.id) != displayRows.map(\.displayID) {
            for row in displayRows {
                displaysStack.removeArrangedSubview(row)
                row.removeFromSuperview()
            }
            displayRows = displays.map { display in
                let row = DisplayRowView(displayID: display.id)
                row.onAction = { [weak self] action in self?.model.perform(action) }
                displaysStack.addArrangedSubview(row)
                row.widthAnchor.constraint(equalTo: displaysStack.widthAnchor).isActive = true
                return row
            }
        }
        for (row, display) in zip(displayRows, displays) {
            row.update(display, playlistKnown: model.libraryPlaylist(of: display) != nil || display.playsStrip, busy: model.isBusy) { [model] key in
                model.title(forKey: PlaylistKey.item(of: key))
            }
            row.updateStopPlay(display, offered: model.offersStopPlay, busy: model.isBusy)
        }
        renderLevels()
        noDisplaysLabel.isHidden = !displays.isEmpty
        noDisplaysLabel.stringValue = model.snapshot == nil ? Text.displaysNeedAgent : Text.displaysNone
    }

    /// The live levels of the display rows, and the quick look that keeps them live: a timer that
    /// exists only while the agent captures sound for a display (increment 6: no timer when
    /// nothing is captured).
    func renderLevels() {
        for row in displayRows { row.showLevel(model.liveLevel(display: row.displayID)) }
        if model.needsLiveLevel {
            guard levelTimer == nil else { return }
            levelTimer = Timer.scheduledTimer(withTimeInterval: MainWindowController.levelInterval, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, !self.levelLookRunning else { return }
                    self.levelLookRunning = true
                    Task { @MainActor [weak self] in
                        await self?.model.refreshAudioLevel()
                        self?.levelLookRunning = false
                    }
                }
            }
        } else {
            levelTimer?.invalidate()
            levelTimer = nil
        }
    }

    /// Seconds between two looks at the level while sound is captured.
    static let levelInterval: TimeInterval = 0.25
    /// True while the timer of the live level exists (for the self-test).
    var levelTimerRunning: Bool { levelTimer != nil }

    /// The pop-up that chooses the display the grid acts on («Выбрать монитор»): every display
    /// and «Все мониторы». It follows the model's target whenever that changes; what a click on
    /// it chooses goes to the model (`targetChanged`).
    private func renderTargets() {
        let displays = model.displays
        let wanted = model.targetDisplay.map { Int($0) } ?? -1
        if displays.map(\.id) != popupDisplays.map(\.id) || displays.map(\.name) != popupDisplays.map(\.name) || targetPopup.numberOfItems == 0 {
            popupDisplays = displays
            targetPopup.removeAllItems()
            targetPopup.addItem(withTitle: Text.allMonitors)
            targetPopup.lastItem?.tag = -1
            for display in displays {
                targetPopup.addItem(withTitle: DisplayPresentation.name(display))
                targetPopup.lastItem?.tag = Int(display.id)
            }
            shownModelTarget = -2
        }
        guard wanted != shownModelTarget else { return }
        shownModelTarget = wanted
        if !targetPopup.selectItem(withTag: wanted) { targetPopup.selectItem(withTag: -1) }
    }

    @objc func targetChanged(_ sender: Any?) {
        model.perform(.setTargetDisplay(targetDisplay))
    }

    /// The filter controls follow the model (a collection that was renamed or deleted, for example).
    private func renderFilter() {
        renderingFilter = true
        defer { renderingFilter = false }
        let filter = model.filter
        // 1.1.1 touch-up (the owner's word): the places of «Установлено»: «Главная» (the wallpapers in
        // no playlist), «Все обои», then every saved playlist; below them what manages them.
        let placeSignature = model.playlists.map { "\($0.name)\u{1}\($0.items.count)" }
        if placeSignature != shownPlaces {
            shownPlaces = placeSignature
            collectionPopup.removeAllItems()
            placeCommandItems = []
            func add(_ title: String, _ place: LibraryFilter.Place) {
                let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                item.representedObject = PlaceItem(place)
                collectionPopup.menu?.addItem(item)
            }
            add(Text.placeMain, .main)
            add(Text.placeAll, .all)
            if !model.playlists.isEmpty { collectionPopup.menu?.addItem(.separator()) }
            for playlist in model.playlists { add(Text.placePlaylist(playlist.name, Set(playlist.keys).count), .playlist(playlist.name)) }
            placeCommandsSignature = nil
        }
        rebuildPlaceCommands()
        let index = placeIndex(filter.place)
        if collectionPopup.indexOfSelectedItem != index { collectionPopup.selectItem(at: index) }
        if searchField.stringValue != filter.text, window.firstResponder !== searchField.currentEditor() { searchField.stringValue = filter.text }
        let kindIndex = filter.kind.flatMap { kind in kindPopup.itemArray.firstIndex(where: { $0.representedObject as? String == kind.rawValue }) } ?? 0
        if kindPopup.indexOfSelectedItem != kindIndex { kindPopup.selectItem(at: kindIndex) }
        favouritesOnlyCheckbox.state = filter.favouritesOnly ? .on : .off
        presencePopup.selectItem(withTag: filter.presence.rawValue)
        sortPopup.selectItem(withTag: filter.sort.rawValue)
        let ratingIndex = filter.rating.flatMap { rating in ratingPopup.itemArray.firstIndex(where: { $0.representedObject as? String == rating }) } ?? 0
        if ratingPopup.indexOfSelectedItem != ratingIndex { ratingPopup.selectItem(at: ratingIndex) }
        rebuildCollectionsMenu()
        rebuildPlaylistsMenu()
    }

    /// The pull-down «Плейлисты» of the grid: a new playlist with the selected wallpapers, and
    /// "add the selection to / take the selection out of" for every playlist. Everything else
    /// about a playlist is on its own tab.
    private func rebuildPlaylistsMenu() {
        let chosen = grid.selectedItems.map(\.id)
        let signature = model.playlists.flatMap { [$0.name, "="] + $0.keys } + ["|"] + chosen
        guard signature != playlistsMenuSignature else { return }
        playlistsMenuSignature = signature
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(NSMenuItem(title: Text.playlistsMenu, action: nil, keyEquivalent: ""))
        func add(_ title: String, _ action: Selector, enabled: Bool = true, name: String? = nil) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.isEnabled = enabled
            item.representedObject = name
            menu.addItem(item)
        }
        add(Text.playlistNewWithSelection, #selector(newPlaylistWithSelection(_:)), enabled: !chosen.isEmpty)
        if !model.playlists.isEmpty, !chosen.isEmpty {
            menu.addItem(.separator())
            let holding = model.playlistsHoldingAll(chosen)
            for playlist in model.playlists {
                if holding.contains(playlist.name) {
                    add(Text.playlistRemoveSelection(playlist.name), #selector(removeSelectionFromPlaylist(_:)), name: playlist.name)
                } else {
                    add(Text.playlistAddSelection(playlist.name), #selector(addSelectionToPlaylist(_:)), name: playlist.name)
                }
            }
        }
        playlistsMenuButton.menu = menu
    }

    /// The pull-down "Коллекции": create, rename and delete, and put the selected wallpapers into
    /// a collection or take them out.
    private func rebuildCollectionsMenu() {
        let chosen = grid.selectedItems.map(\.id)
        let signature = [model.filter.collection ?? "", "|"] + model.collections.flatMap { [$0.name, "="] + $0.keys } + ["|"] + chosen
        guard signature != collectionsMenuSignature else { return }
        collectionsMenuSignature = signature
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(NSMenuItem(title: Text.collectionsMenu, action: nil, keyEquivalent: ""))
        func add(_ title: String, _ action: Selector, enabled: Bool = true, name: String? = nil) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.isEnabled = enabled
            item.representedObject = name
            menu.addItem(item)
        }
        let selected = chosen
        add(Text.collectionNew, #selector(newCollection(_:)))
        add(Text.collectionNewWithSelection, #selector(newCollectionWithSelection(_:)), enabled: !selected.isEmpty)
        if let current = model.filter.collection {
            add(Text.collectionRename(current), #selector(renameCurrentCollection(_:)))
            add(Text.collectionDelete(current), #selector(deleteCurrentCollection(_:)))
        } else {
            add(Text.collectionRenameNone, #selector(renameCurrentCollection(_:)), enabled: false)
            add(Text.collectionDeleteNone, #selector(deleteCurrentCollection(_:)), enabled: false)
        }
        if !model.collections.isEmpty, !selected.isEmpty {
            menu.addItem(.separator())
            let holding = model.collectionsHoldingAll(selected)
            for collection in model.collections {
                if holding.contains(collection.name) {
                    add(Text.collectionRemoveSelection(collection.name), #selector(removeSelectionFromCollection(_:)), name: collection.name)
                } else {
                    add(Text.collectionAddSelection(collection.name), #selector(addSelectionToCollection(_:)), name: collection.name)
                }
            }
        }
        collectionsMenuButton.menu = menu
    }

    /// 1.1.1 touch-up: «Все коллекции» and «Коллекции ▾» are one control. Below the collections to
    /// show, the pop-up holds what the pull-down held: new, rename, delete, the selection in or out.
    private func rebuildCollectionPopupCommands(selected: [String]) {
        guard let menu = collectionPopup.menu else { return }
        while let last = menu.items.last, last.isSeparatorItem || last.representedObject is CollectionCommand {
            menu.removeItem(last)
        }
        func add(_ title: String, enabled: Bool = true, _ run: @escaping () -> Void) {
            let item = NSMenuItem(title: title, action: #selector(collectionCommandChosen(_:)), keyEquivalent: "")
            item.target = self
            item.isEnabled = enabled
            item.representedObject = CollectionCommand(run)
            menu.addItem(item)
        }
        menu.autoenablesItems = false
        menu.addItem(.separator())
        add(Text.collectionNew) { [weak self] in self?.newCollection(nil) }
        add(Text.collectionNewWithSelection, enabled: !selected.isEmpty) { [weak self] in self?.newCollectionWithSelection(nil) }
        if let current = model.filter.collection {
            add(Text.collectionRename(current)) { [weak self] in self?.renameCurrentCollection(nil) }
            add(Text.collectionDelete(current)) { [weak self] in self?.deleteCurrentCollection(nil) }
        }
        if !model.collections.isEmpty, !selected.isEmpty {
            menu.addItem(.separator())
            let holding = model.collectionsHoldingAll(selected)
            for collection in model.collections {
                let name = collection.name
                if holding.contains(name) {
                    add(Text.collectionRemoveSelection(name)) { [weak self] in self?.runCollectionSelector(#selector(Self.removeSelectionFromCollection(_:)), name: name) }
                } else {
                    add(Text.collectionAddSelection(name)) { [weak self] in self?.runCollectionSelector(#selector(Self.addSelectionToCollection(_:)), name: name) }
                }
            }
        }
    }

    /// An entry of the place pop-up that does something was chosen: it runs, and the pop-up shows
    /// the place in force again (an entry is no place).
    @objc func collectionCommandChosen(_ sender: NSMenuItem) {
        (sender.representedObject as? CollectionCommand)?.run()
        collectionPopup.selectItem(at: placeIndex(model.filter.place))
    }

    /// Where a place stands in the pop-up («Главная» when it is not there).
    func placeIndex(_ place: LibraryFilter.Place) -> Int {
        collectionPopup.itemArray.firstIndex { item in
            guard let shown = (item.representedObject as? PlaceItem)?.place else { return false }
            if case .playlist(let one) = shown, case .playlist(let other) = place { return PlaylistInfo.nameKey(one) == PlaylistInfo.nameKey(other) }
            return shown == place
        } ?? 0
    }

    /// 1.1.1 touch-up: below the places, what manages them: a new playlist (with the ticked
    /// wallpapers), and for the playlist shown: on the display, rename, delete.
    private func rebuildPlaceCommands() {
        guard let menu = collectionPopup.menu else { return }
        let current = model.filter.place.playlistName
        let signature = (current ?? "\u{0}") + "|" + shownPlaces.joined(separator: "|")
        guard signature != placeCommandsSignature else { return }
        placeCommandsSignature = signature
        // What was added last time goes; the places stay.
        for item in placeCommandItems where menu.items.contains(item) { menu.removeItem(item) }
        placeCommandItems = []
        func add(_ title: String, symbol: String, _ run: @escaping () -> Void) {
            let item = NSMenuItem(title: title, action: #selector(collectionCommandChosen(_:)), keyEquivalent: "")
            item.target = self
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            item.representedObject = CollectionCommand(run)
            menu.addItem(item)
            placeCommandItems.append(item)
        }
        menu.autoenablesItems = false
        let separator = NSMenuItem.separator()
        menu.addItem(separator)
        placeCommandItems.append(separator)
        add(Text.placeNewPlaylist, symbol: "plus") { [weak self] in
            guard let self else { return }
            let keys = self.tickedKeys
            self.createPlaylist(keys: keys) { [weak self] in if !keys.isEmpty { self?.setTicks([]) } }
        }
        if let current {
            add(Text.placePlay(current), symbol: "play.fill") { [weak self] in self?.model.playPlaylistOnTarget(current) }
            add(Text.placeRename(current), symbol: "pencil") { [weak self] in self?.renamePlaylist(current) }
            add(Text.placeDelete(current), symbol: "trash") { [weak self] in self?.deletePlaylist(current) }
        }
    }

    // MARK: - Ticked wallpapers (1.1.1 touch-up)

    func toggleTick(_ key: String) {
        if let index = tickedKeys.firstIndex(of: key) {
            tickedKeys.remove(at: index)
        } else {
            tickedKeys.append(key)
        }
        showTicks()
    }

    @objc func clearTicks(_ sender: Any?) { setTicks([]) }

    func setTicks(_ keys: [String]) {
        tickedKeys = keys
        showTicks()
    }

    private func showTicks() {
        grid.setItems(model.items, busyItemID: model.applyingItemID, baseReason: Text.sceneTileNote(model.base), inPlaylist: Set(tickedKeys))
        renderTickBar()
    }

    /// The row over the strip: how many are ticked, «В плейлист ▾» (a new one, every other saved
    /// playlist, the display's own), «Убрать из «X»» in a playlist, «Снять отметки».
    private func renderTickBar() {
        tickBar.isHidden = tickedKeys.isEmpty
        guard !tickedKeys.isEmpty else { return }
        tickCountLabel.stringValue = Text.ticksCount(tickedKeys.count)
        let current = model.filter.place.playlistName
        removeFromPlaceButton.isHidden = current == nil
        if let current { removeFromPlaceButton.title = Text.ticksRemoveFrom(current) }
        let signature = [current ?? "\u{0}"] + model.playlists.map(\.name)
        guard signature.joined(separator: "|") != tickMenuSignature else { return }
        tickMenuSignature = signature.joined(separator: "|")
        let menu = NSMenu()
        menu.autoenablesItems = false
        let face = NSMenuItem(title: Text.ticksToPlaylist, action: nil, keyEquivalent: "")
        face.image = NSImage(systemSymbolName: "text.badge.plus", accessibilityDescription: nil)
        menu.addItem(face)
        func add(_ title: String, symbol: String, _ run: @escaping () -> Void) {
            let item = NSMenuItem(title: title, action: #selector(tickCommandChosen(_:)), keyEquivalent: "")
            item.target = self
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            item.representedObject = CollectionCommand(run)
            menu.addItem(item)
        }
        add(Text.ticksNewPlaylist, symbol: "plus") { [weak self] in
            guard let self else { return }
            self.createPlaylist(keys: self.tickedKeys) { [weak self] in self?.setTicks([]) }
        }
        let others = model.playlists.filter { playlist in current.map { !playlist.isNamed($0) } ?? true }
        if !others.isEmpty { menu.addItem(.separator()) }
        for playlist in others {
            let name = playlist.name
            add(Text.ticksIntoPlaylist(name), symbol: "music.note.list") { [weak self] in
                guard let self else { return }
                self.model.perform(.addToPlaylist(name, keys: self.tickedKeys))
                self.setTicks([])
            }
        }
        menu.addItem(.separator())
        add(Text.ticksIntoMonitor, symbol: "display") { [weak self] in
            guard let self else { return }
            self.model.perform(.stripCheck(keys: self.tickedKeys, on: true))
            self.setTicks([])
        }
        toPlaylistButton.menu = menu
    }

    @objc func tickCommandChosen(_ sender: NSMenuItem) {
        (sender.representedObject as? CollectionCommand)?.run()
    }

    @objc func removeTickedFromPlace(_ sender: Any?) {
        guard let current = model.filter.place.playlistName, !tickedKeys.isEmpty else { return }
        model.perform(.removeFromPlaylist(current, keys: tickedKeys))
        setTicks([])
    }

    private func runCollectionSelector(_ selector: Selector, name: String) {
        let item = NSMenuItem(title: name, action: selector, keyEquivalent: "")
        item.representedObject = name
        _ = perform(selector, with: item)
    }

    private func renderSelection() {
        let selected = grid.selectedItems
        let single = selected.count == 1 ? selected[0] : nil
        // Disabled with the reason instead of failing after the click: a wallpaper that is not
        // downloaded, and a program for Windows, which nothing on a Mac can run.
        let notPlayable = single.flatMap { Text.kindNotPlayable($0.kind, title: $0.title) }
        applyButton.isEnabled = single?.isPresent == true && notPlayable == nil
        applyButton.toolTip = single.flatMap { $0.isPresent ? notPlayable : Text.itemNotDownloaded($0.title, command: $0.downloadCommand) }
        applyReasonLabel.stringValue = (single?.isPresent == true ? notPlayable : nil) ?? ""
        applyReasonLabel.toolTip = applyReasonLabel.stringValue
        // Not while the message line below says the very same thing (after a double-click).
        applyReasonLabel.isHidden = applyReasonLabel.stringValue.isEmpty || model.message?.text == applyReasonLabel.stringValue
        revealButton.isEnabled = single?.folderPath != nil
        favouriteCheckbox.isEnabled = !selected.isEmpty
        let favourites = selected.filter(\.isFavourite).count
        favouriteCheckbox.state = selected.isEmpty || favourites == 0 ? .off : (favourites == selected.count ? .on : .mixed)
        let downloadable = selected.filter { $0.downloadCommand != nil }.count
        copyCommandButton.isEnabled = downloadable > 0
        copyCommandButton.title = Text.buttonCopyDownloadCommands(downloadable)
        // The console path is the fallback: its button shows only for a tile it can act on.
        copyCommandButton.isHidden = downloadable == 0
        let plan = model.removalPlan(for: selected.map(\.id))
        removeButton.isEnabled = !selected.isEmpty
        removeButton.title = Text.removeTitle(dropsOnlyRecords: !plan.records.isEmpty && plan.copies.isEmpty, asks: plan.recordsCarryMarks)
        rebuildCollectionsMenu()
        rebuildPlaylistsMenu()
        stripView.update(model.stripView(selection: selected.map(\.id)), selection: selected.map(\.id), busy: model.isBusy)
        renderSettings(single: single, count: selected.count)
    }

    /// The settings panel follows the selection: one chosen wallpaper has its settings shown.
    private func renderSettings(single: LibraryEntry?, count: Int) {
        if single?.id != requestedSettingsID {
            requestedSettingsID = single?.id
            model.perform(.showSettings(itemID: single?.id))
        }
        var names: [UInt32: String] = [:]
        for display in model.displays { names[display.id] = DisplayPresentation.name(display) }
        let view = model.settingsView
        settingsPanel.update(view?.itemID == single?.id ? view : nil, selection: count, busy: model.isBusy, displayNames: names)
        // Round 2: the preview of the chosen wallpaper stands at the top of the panel.
        settingsPanel.showPreview(path: single?.previewPath, video: single?.videoPath, thumbnails: grid.thumbnails)
    }

    /// The display chosen in the pop-up; nil is "all displays".
    var targetDisplay: UInt32? {
        guard let tag = targetPopup.selectedItem?.tag, tag >= 0 else { return nil }
        return UInt32(tag)
    }

    var pane: Pane { Pane(rawValue: tabs.selectedSegment) ?? .library }

    func showPane(_ pane: Pane) {
        paneChosen = true
        // «Плейлисты» is no tab any more: asked for (by an older self-test step), it leaves the
        // tab that shows where it is.
        if pane != .playlists { tabs.selectedSegment = pane.rawValue }
        closeMonitors()
        render()
    }

    // MARK: - Controls: the agent and the displays

    @objc func startAgent(_ sender: Any?) { model.perform(.startAgent) }
    @objc func stopAgent(_ sender: Any?) { model.perform(.stopAgent) }
    @objc func toggleLoginItem(_ sender: Any?) { model.perform(.setLoginItem(loginCheckbox.state == .on)) }
    /// «Обновить» and ⌘R. While the grid of «Мастерская» shows, the page is asked of Steam again
    /// (past the ten-minute memory) and pictures that failed are asked for again; everywhere else
    /// the library, the wanted lists and the Steam folders are read again.
    @objc func reloadLibrary(_ sender: Any?) {
        if pane == .workshop, !model.workshop.showsSteamPages, model.workshop.opened {
            workshopGrid.pictures.forgetFailures()
            model.perform(.workshopReload)
        } else {
            model.perform(.reloadLibrary)
        }
    }
    @objc func steamImport(_ sender: Any?) { model.perform(.steamImport) }

    @objc func tabChanged(_ sender: Any?) {
        paneChosen = true
        render()
    }

    // MARK: - Controls: the grid

    /// Every filter control ends here: the model reads the list again from the library.
    @objc func filterChanged(_ sender: Any?) {
        guard !renderingFilter else { return }
        var filter = LibraryFilter()
        filter.text = searchField.stringValue
        filter.kind = (kindPopup.selectedItem?.representedObject as? String).map { ItemKind(name: $0) }
        filter.favouritesOnly = favouritesOnlyCheckbox.state == .on
        // 1.1.1 touch-up: the pop-up chooses the place (an entry that does something is none: the
        // place in force stays). Another place starts with nothing ticked.
        filter.place = (collectionPopup.selectedItem?.representedObject as? PlaceItem)?.place ?? model.filter.place
        filter.collection = nil
        if filter.place != model.filter.place, !tickedKeys.isEmpty { setTicks([]) }
        filter.presence = LibraryFilter.Presence(rawValue: presencePopup.selectedItem?.tag ?? 0) ?? .all
        filter.sort = LibraryFilter.Sort(rawValue: sortPopup.selectedItem?.tag ?? 0) ?? .title
        filter.rating = ratingPopup.selectedItem?.representedObject as? String
        model.setFilter(filter)
    }

    private func apply(_ item: LibraryEntry, display: UInt32?) {
        model.perform(.apply(itemID: item.id, display: display))
    }

    @objc func applySelected(_ sender: Any?) {
        guard let item = grid.selectedItem else { return }
        apply(item, display: targetDisplay)
    }

    /// A double click (increment 11). A wallpaper that is here: shown on the target display, and
    /// the window closes when the wallpapers took it. A Workshop file that is not here: «Подписаться».
    /// Anything else answers with what to do instead.
    func activate(_ item: LibraryEntry) {
        if item.isPresent {
            // The first click of the double click has sent the `set` already (`tileClicked`): the
            // model waits for it and sends nothing a second time. Whoever waits for the model
            // waits for this too.
            model.activateTile(item.id) { [weak self] shows in
                if shows { self?.finishAndClose(cancel: false) }
            }
        } else if let id = item.workshopID {
            model.perform(.workshopSubscribe([id]))
        } else {
            apply(item, display: targetDisplay)
        }
    }

    /// A double click on a tile of «Мастерская» whose files are here.
    func applyInstalled(_ id: String) {
        // The grid of «Установлено» follows its filter; the model looks among every wallpaper,
        // and sends no `set` for one that shows on the target display already.
        model.activateTile(id) { [weak self] shows in
            if shows { self?.finishAndClose(cancel: false) }
        }
    }

    /// Delete: one wallpaper he is subscribed to is unsubscribed (after the question); anything
    /// else goes the way «Удалить…» does.
    func deleteSelected() {
        let selected = grid.selectedItems
        guard !selected.isEmpty else { return }
        if selected.count == 1, selected[0].isSubscribed, let id = selected[0].workshopID {
            askUnsubscribe(id)
        } else {
            removeSelected(nil)
        }
    }

    /// «Отписаться…»: one question that names the presets that build on the wallpaper and says
    /// that our copy goes; then the model carries it out and Steam shows the page.
    func askUnsubscribe(_ id: String) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let question = await self.model.unsubscribeQuestion(id: id)
            self.ask(Confirmation(title: question.title, text: question.text, button: question.button)) { [weak self] confirmed in
                if confirmed { self?.model.perform(.workshopUnsubscribe(id)) }
            }
        }
    }

    @objc func subscribeFromMenu(_ sender: NSMenuItem) {
        guard let ids = sender.representedObject as? [String], !ids.isEmpty else { return }
        model.perform(.workshopSubscribe(ids))
    }

    @objc func unsubscribeFromMenu(_ sender: NSMenuItem) {
        guard let id = (sender.representedObject as? [String])?.first else { return }
        askUnsubscribe(id)
    }

    @objc func cancelDownloadFromMenu(_ sender: NSMenuItem) {
        guard let id = (sender.representedObject as? [String])?.first else { return }
        model.perform(.workshopCancelDownload(id))
    }

    @objc func openInWorkshopFromMenu(_ sender: NSMenuItem) {
        guard let id = (sender.representedObject as? [String])?.first else { return }
        model.perform(.workshopOpenInSteam(id))
    }

    @objc func copyLinkFromMenu(_ sender: NSMenuItem) {
        guard let id = (sender.representedObject as? [String])?.first else { return }
        model.perform(.workshopCopyLink(id))
    }

    @objc func workshopFavouriteFromMenu(_ sender: NSMenuItem) {
        guard let ids = sender.representedObject as? [String], !ids.isEmpty else { return }
        model.perform(.workshopFavourite(ids, sender.tag == 1))
    }

    /// The menu of a tile of «Мастерская».
    func menu(for tile: WorkshopTile, selection: [WorkshopTile]) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let tiles = selection.contains(where: { $0.id == tile.id }) ? selection : [tile]
        let ids = tiles.map(\.id)
        func add(_ title: String, _ action: Selector, object: Any?, tag: Int = 0, enabled: Bool = true) {
            let entry = NSMenuItem(title: title, action: action, keyEquivalent: "")
            entry.target = self
            entry.representedObject = object
            entry.tag = tag
            entry.isEnabled = enabled
            menu.addItem(entry)
        }
        if tiles.count == 1 {
            switch tile.step {
            case .subscribe: add(Text.menuSubscribe, #selector(subscribeFromMenu(_:)), object: ids)
            case .cancelDownload: add(Text.workshopStepTitle(.cancelDownload), #selector(cancelDownloadFromMenu(_:)), object: ids)
            case .unsubscribe: add(Text.menuUnsubscribe, #selector(unsubscribeFromMenu(_:)), object: ids)
            }
        } else {
            let wanted = tiles.filter { $0.step == .subscribe }.map(\.id)
            add(Text.menuSubscribe, #selector(subscribeFromMenu(_:)), object: wanted, enabled: !wanted.isEmpty)
        }
        let allFavourite = tiles.allSatisfy(\.mark.favourite)
        add(allFavourite ? Text.menuFavouriteRemove : Text.menuFavouriteAdd, #selector(workshopFavouriteFromMenu(_:)), object: ids, tag: allFavourite ? 0 : 1)
        if tiles.count == 1 {
            menu.addItem(.separator())
            add(Text.menuOpenInWorkshop, #selector(openInWorkshopFromMenu(_:)), object: ids)
            add(Text.buttonCopyLink, #selector(copyLinkFromMenu(_:)), object: ids)
            // Round 3: presets, the author's files, the block, a collection.
            addRelatedEntries(to: menu, tile: tile)
        }
        return menu
    }

    /// The ids a menu entry or a button acts on: the item the context menu was opened for, or the selection.
    private func keys(for sender: Any?) -> [String] {
        if let keys = (sender as? NSMenuItem)?.representedObject as? [String] { return keys }
        return grid.selectedItems.map(\.id)
    }

    @objc func toggleFavourite(_ sender: Any?) {
        let chosen = keys(for: sender)
        let entries = chosen.compactMap { key in model.items.first(where: { $0.id == key }) }
        guard !entries.isEmpty else { return }
        // Not everything is a favourite yet: mark all. Everything is: take the marks away.
        model.perform(.setFavourite(keys: entries.map(\.id), !entries.allSatisfy(\.isFavourite)))
    }

    @objc func copySelectedCommands(_ sender: Any?) {
        model.perform(.copyItemCommands(keys(for: sender)))
    }

    @objc func importSelectedFromSteam(_ sender: Any?) {
        let ids = keys(for: sender).compactMap { key in model.items.first(where: { $0.id == key })?.workshopID }
        guard !ids.isEmpty else { return }
        model.perform(.steamImportItems(ids))
    }

    @objc func revealSelected(_ sender: Any?) {
        let key = keys(for: sender).first
        guard let folder = model.items.first(where: { $0.id == key })?.folderPath else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: folder)])
    }

    /// Removes our copies of the selected wallpapers (or of the one a context menu was opened
    /// for). The owner is asked first whenever something would go for good: files of our copy,
    /// or what he made for a record that is dropped (its favourite mark, its places in
    /// collections, its saved settings). Only a bare record goes without a question.
    @objc func removeSelected(_ sender: Any?) {
        let chosen = keys(for: sender)
        let plan = model.removalPlan(for: chosen)
        guard plan.needsConfirmation else {
            model.perform(.removeItems(chosen))
            // Review fix (1.1.1 touch-up): a removed wallpaper is ticked no more.
            if tickedKeys.contains(where: chosen.contains) { setTicks(tickedKeys.filter { !chosen.contains($0) }) }
            return
        }
        let question: Confirmation
        if plan.copies.isEmpty {
            question = Confirmation(
                title: Text.confirmDropTitle(plan.records.map(\.title)),
                text: Text.confirmDropText(records: plan.records.count, recordMarks: plan.recordMarks ?? ""),
                button: Text.confirmDropButton)
        } else {
            question = Confirmation(
                title: Text.confirmRemoveTitle(plan.copies.map(\.title)),
                text: Text.confirmRemoveText(copies: plan.copies.count, bytes: plan.copyBytes,
                                             workshop: plan.copies.filter { $0.origin == .workshop }.count, records: plan.records.count,
                                             folder: LaunchFactsCollector.mask(model.library.environment.libraryRoot.path, identity: .current),
                                             local: plan.localCopies, recordMarks: plan.recordMarks),
                button: Text.confirmRemoveButton)
        }
        ask(question) { [weak self] confirmed in
            guard confirmed, let self else { return }
            self.model.perform(.removeItems(plan.keys))
            if self.tickedKeys.contains(where: plan.keys.contains) { self.setTicks(self.tickedKeys.filter { !plan.keys.contains($0) }) }
        }
    }

    func ask(_ question: Confirmation, _ decide: @escaping @MainActor (Bool) -> Void) {
        if let confirm {
            confirm(question, decide)
            return
        }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = question.title
        alert.informativeText = question.text
        alert.addButton(withTitle: question.button)
        alert.addButton(withTitle: Text.confirmCancel)
        alert.beginSheetModal(for: window) { response in
            MainActor.assumeIsolated { decide(response == .alertFirstButtonReturn) }
        }
    }

    func ask(_ question: TextQuestion, _ decide: @escaping @MainActor (String?) -> Void) {
        if let askText {
            askText(question, decide)
            return
        }
        let alert = NSAlert()
        alert.messageText = question.title
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        field.stringValue = question.initial
        alert.accessoryView = field
        alert.addButton(withTitle: Text.collectionNameButton)
        alert.addButton(withTitle: Text.confirmCancel)
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window) { response in
            MainActor.assumeIsolated { decide(response == .alertFirstButtonReturn ? field.stringValue : nil) }
        }
    }

    // MARK: - Controls: adding

    /// "Добавить…": an open panel for folders and video files, attached to the window.
    @objc func addWithPanel(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.message = Text.addPanelMessage
        panel.prompt = Text.addPanelPrompt
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK else { return }
            self?.addURLs(panel.urls)
        }
    }

    /// What the open panel and a drop on the window both end in: an import into the library.
    func addURLs(_ urls: [URL]) {
        let paths = urls.filter(\.isFileURL).map(\.path)
        guard !paths.isEmpty else { return }
        model.perform(.addPaths(paths))
    }

    // MARK: - Controls: collections

    @objc func newCollection(_ sender: Any?) { createCollection(withSelection: false) }
    @objc func newCollectionWithSelection(_ sender: Any?) { createCollection(withSelection: true) }

    func createCollection(withSelection: Bool, keys chosen: [String]? = nil) {
        let keys = withSelection ? (chosen ?? grid.selectedItems.map(\.id)) : []
        ask(TextQuestion(title: Text.collectionNamePrompt, initial: "")) { [weak self] name in
            guard let name, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            self?.model.perform(.createCollection(name, adding: keys))
        }
    }

    @objc func newCollectionFromMenu(_ sender: NSMenuItem) {
        createCollection(withSelection: true, keys: sender.representedObject as? [String])
    }

    @objc func renameCurrentCollection(_ sender: Any?) {
        guard let current = model.filter.collection else { return }
        ask(TextQuestion(title: Text.collectionRenamePrompt(current), initial: current)) { [weak self] name in
            guard let name, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, name != current else { return }
            self?.model.perform(.renameCollection(current, to: name))
        }
    }

    @objc func deleteCurrentCollection(_ sender: Any?) {
        guard let current = model.filter.collection else { return }
        let count = model.collections.first(where: { $0.name == current })?.count ?? 0
        ask(Confirmation(title: Text.confirmDeleteCollectionTitle(current), text: Text.confirmDeleteCollectionText(count),
                         button: Text.confirmDeleteCollectionButton)) { [weak self] confirmed in
            if confirmed { self?.model.perform(.deleteCollection(current)) }
        }
    }

    @objc func addSelectionToCollection(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String else { return }
        setCollection(name, holds: true, keys: grid.selectedItems.map(\.id))
    }

    @objc func removeSelectionFromCollection(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String else { return }
        setCollection(name, holds: false, keys: grid.selectedItems.map(\.id))
    }

    /// Puts wallpapers into a collection or takes them out. Menu entries end here.
    func setCollection(_ name: String, holds: Bool, keys: [String]) {
        guard !keys.isEmpty else { return }
        model.perform(holds ? .addToCollection(name, keys: keys) : .removeFromCollection(name, keys: keys))
    }

    @objc func newPlaylistFromTileMenu(_ sender: NSMenuItem) {
        createPlaylist(keys: sender.representedObject as? [String] ?? [])
    }

    @objc func toggleSavedPlaylistFromMenu(_ sender: NSMenuItem) {
        guard let pair = sender.representedObject as? [String], pair.count >= 2 else { return }
        let keys = Array(pair.dropFirst())
        setPlaylist(pair[0], holds: !model.playlistsHoldingAll(keys).contains(pair[0]), keys: keys)
    }

    @objc func toggleCollectionFromMenu(_ sender: NSMenuItem) {
        guard let pair = sender.representedObject as? [String], pair.count >= 2 else { return }
        let keys = Array(pair.dropFirst())
        setCollection(pair[0], holds: !model.collectionsHoldingAll(keys).contains(pair[0]), keys: keys)
    }

    // MARK: - Controls: playlists

    @objc func newPlaylistWithSelection(_ sender: Any?) {
        createPlaylist(keys: keys(for: sender))
    }

    /// Asks for a name and creates a playlist with these wallpapers (none: an empty one).
    /// `made` runs once the playlist is there (review fix: not on «Отмена», not on a refused name).
    func createPlaylist(keys: [String], made: (() -> Void)? = nil) {
        ask(TextQuestion(title: Text.playlistNamePrompt, initial: "")) { [weak self] name in
            guard let self, let name, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            self.playlistsPanel.pendingSelection = name
            let task = self.model.perform(.createPlaylist(name, adding: keys))
            guard let made else { return }
            Task { @MainActor [weak self] in
                await task.value
                if self?.model.playlist(named: name) != nil { made() }
            }
        }
    }

    /// Asks for a name (the collection's own is offered) and creates a playlist with its wallpapers.
    func createPlaylist(fromCollection collection: String) {
        ask(TextQuestion(title: Text.playlistNamePrompt, initial: collection)) { [weak self] name in
            guard let self, let name, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            self.playlistsPanel.pendingSelection = name
            self.model.perform(.createPlaylistFromCollection(name, collection: collection))
        }
    }

    func renamePlaylist(_ current: String) {
        ask(TextQuestion(title: Text.playlistRenamePrompt(current), initial: current)) { [weak self] name in
            guard let self, let name, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, name != current else { return }
            self.playlistsPanel.pendingSelection = name
            self.model.perform(.renamePlaylist(current, to: name))
        }
    }

    /// Deleting a playlist asks first, and says where it is playing now.
    func deletePlaylist(_ name: String) {
        let count = model.playlist(named: name)?.items.count ?? 0
        let playing = model.displaysPlaying(playlist: name).map { DisplayPresentation.name($0) }
        ask(Confirmation(title: Text.confirmDeletePlaylistTitle(name), text: Text.confirmDeletePlaylistText(count, playingOn: playing),
                         button: Text.confirmDeletePlaylistButton)) { [weak self] confirmed in
            if confirmed { self?.model.perform(.deletePlaylist(name)) }
        }
    }

    @objc func addSelectionToPlaylist(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String else { return }
        setPlaylist(name, holds: true, keys: grid.selectedItems.map(\.id))
    }

    @objc func removeSelectionFromPlaylist(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String else { return }
        setPlaylist(name, holds: false, keys: grid.selectedItems.map(\.id))
    }

    /// Puts wallpapers into a playlist or takes them out. Menu entries end here.
    func setPlaylist(_ name: String, holds: Bool, keys: [String]) {
        guard !keys.isEmpty else { return }
        model.perform(holds ? .addToPlaylist(name, keys: keys) : .removeFromPlaylist(name, keys: keys))
    }

    @objc func togglePlaylistFromMenu(_ sender: NSMenuItem) {
        guard let pair = sender.representedObject as? [String], pair.count >= 2 else { return }
        let keys = Array(pair.dropFirst())
        setPlaylist(pair[0], holds: !model.playlistsHoldingAll(keys).contains(pair[0]), keys: keys)
    }

    @objc func newPlaylistFromMenu(_ sender: NSMenuItem) {
        createPlaylist(keys: sender.representedObject as? [String] ?? [])
    }

    // MARK: - Controls: rules

    /// «Правила…»: the rules of the agent in a sheet on this window. The self-test builds the
    /// sheet without showing it.
    @objc func showRules(_ sender: Any?) {
        closeSettings()
        let controller = rulesSheet ?? RulesSheetController()
        rulesSheet = controller
        controller.panel.onAction = { [weak self] action in self?.model.perform(action) }
        controller.panel.onDone = { [weak self] in self?.closeRules() }
        controller.panel.update(model.rulesView, busy: model.isBusy)
        controller.panel.updateAudio(model.audioView, rules: model.rulesView, busy: model.isBusy)
        model.perform(.refresh)
        guard live, controller.window.sheetParent == nil else { return }
        window.beginSheet(controller.window)
    }

    func closeRules() {
        guard let sheet = rulesSheet?.window, sheet.sheetParent != nil else { return }
        window.endSheet(sheet)
    }

    // MARK: - Controls: «Мониторы» and «Заставка» (increment 7)

    /// «Мониторы»: the arrangement of the displays and what each shows, in a sheet on this
    /// window. The self-test builds the sheet without showing it.
    @objc func showMonitors(_ sender: Any?) {
        let controller = ensureMonitorsSheet()
        controller.isOpen = true
        controller.panel.onAction = { [weak self] action in self?.model.perform(action) }
        controller.panel.onDone = { [weak self] in self?.closeMonitors() }
        controller.panel.currentChoice = { [weak self] id in self?.model.currentChoice(display: id) }
        model.wantsWallpaperChoices = true
        controller.panel.update(model.monitorsView, busy: model.isBusy)
        controller.panel.onRemove = { [weak self] display in self?.model.perform(.removeWallpaper(display: display)) }
        controller.panel.updateRoundTwo(offersStopPlay: model.offersStopPlay, busy: model.isBusy)
        model.perform(.refresh)
        model.perform(.loadWallpaperChoices)
        // Round 2: an overlay over the window, not a sheet.
        monitorsOverlay.isHidden = false
        fitMonitorsOverlay()
        controller.panel.scroll(NSPoint(x: 0, y: controller.panel.bounds.height))
    }

    /// The overlay as tall as the panel needs, within the window.
    private func fitMonitorsOverlay() {
        guard let panel = monitorsSheet?.panel else { return }
        let size = panel.fittedSize
        if abs(panel.frame.height - size.height) > 0.5 || abs(panel.frame.width - size.width) > 0.5 { panel.setFrameSize(size) }
        let wanted = min(size.height + 2, max(200, dropView.bounds.height - 16))
        if let monitorsScrollHeight, abs(monitorsScrollHeight.constant - wanted) > 0.5 { monitorsScrollHeight.constant = wanted }
    }

    /// The sheet «Мониторы» exists from the start: the display rows of the window live in it
    /// (increment 11): what each display shows, pause, sound, the playlist steps.
    @discardableResult
    private func ensureMonitorsSheet() -> MonitorsSheetController {
        if let monitorsSheet { return monitorsSheet }
        let controller = MonitorsSheetController()
        controller.panel.hostDisplays(displaysStack)
        // A click on a display makes it the one the grid acts on.
        controller.panel.onChoose = { [weak self] id in self?.model.perform(.setTargetDisplay(id)) }
        monitorsSheet = controller
        // The panel lives in the overlay of the window (round 2), in a scroll view for a
        // window that is lower than the panel.
        controller.window.contentView = NSView(frame: NSRect(origin: .zero, size: MonitorsPanel.size))
        controller.panel.translatesAutoresizingMaskIntoConstraints = true
        monitorsScroll.documentView = controller.panel
        return controller
    }

    func closeMonitors() {
        guard monitorsSheet?.isOpen == true else { return }
        monitorsSheet?.isOpen = false
        monitorsOverlay.isHidden = true
        model.wantsWallpaperChoices = screensaverSheet?.isOpen == true
    }

    /// «Заставка»: the screensaver of the agent, in a sheet on this window.
    @objc func showScreensaver(_ sender: Any?) {
        closeMonitors()
        let controller = screensaverSheet ?? ScreensaverSheetController()
        screensaverSheet = controller
        controller.isOpen = true
        controller.panel.onAction = { [weak self] action in self?.model.perform(action) }
        controller.panel.onDone = { [weak self] in self?.closeScreensaver() }
        model.wantsWallpaperChoices = true
        controller.panel.prepareToShow()
        controller.panel.update(model.screensaverView, busy: model.isBusy)
        controller.fit()
        model.perform(.refresh)
        model.perform(.loadWallpaperChoices)
        guard live, controller.window.sheetParent == nil else { return }
        window.beginSheet(controller.window)
    }

    func closeScreensaver() {
        // What was typed into «Через» and not yet sent goes now (Return is «Готово»'s).
        screensaverSheet?.panel.commitEditing()
        screensaverSheet?.isOpen = false
        model.wantsWallpaperChoices = monitorsSheet?.isOpen == true
        guard let sheet = screensaverSheet?.window, sheet.sheetParent != nil else { return }
        window.endSheet(sheet)
    }

    // MARK: - «Удалить Driftglass…» (increment 8)

    /// The sheet that lists what goes and what stays; it is measured anew every time it opens,
    /// with the switch for the library off. The self-test builds it without showing it.
    @objc func showUninstall(_ sender: Any?) {
        closeSettings()
        let controller = uninstallSheet ?? UninstallSheetController()
        uninstallSheet = controller
        controller.isOpen = true
        controller.panel.onAction = { [weak self] action in self?.model.perform(action) }
        controller.panel.onCancel = { [weak self] in self?.closeUninstall() }
        controller.panel.onRemove = { [weak self] in self?.confirmUninstall() }
        model.perform(.surveyUninstall)
        controller.panel.update(model.uninstallView)
        controller.fit()
        guard live, controller.window.sheetParent == nil else { return }
        window.beginSheet(controller.window)
    }

    func closeUninstall() {
        uninstallSheet?.isOpen = false
        guard let sheet = uninstallSheet?.window, sheet.sheetParent != nil else { return }
        window.endSheet(sheet)
    }

    /// The second step: a question that names what will be deleted. Only its «Удалить» starts the
    /// removal. The question is asked on the sheet when the sheet is shown.
    func confirmUninstall() {
        guard model.uninstallView.canRemove, let question = model.uninstallConfirmation else { return }
        let confirmation = Confirmation(title: question.title, text: question.text, button: question.button)
        let decide: @MainActor (Bool) -> Void = { [weak self] confirmed in
            if confirmed { self?.model.perform(.uninstall) }
        }
        if let confirm {
            confirm(confirmation, decide)
            return
        }
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = confirmation.title
        alert.informativeText = confirmation.text
        alert.addButton(withTitle: confirmation.button)
        alert.addButton(withTitle: Text.confirmCancel)
        let parent = uninstallSheet?.window.sheetParent != nil ? uninstallSheet?.window ?? window : window
        alert.beginSheetModal(for: parent) { response in
            MainActor.assumeIsolated { decide(response == .alertFirstButtonReturn) }
        }
    }

    // MARK: - «Перенести с Windows…» (increment 9)

    /// The open panel for folders and files (several at once); what is chosen is looked at in the
    /// sheet, read only, before anything is copied. The self-test calls `windowsChosen` instead.
    @objc func showWindowsTransfer(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.message = Text.windowsPanelMessage
        panel.prompt = Text.windowsPanelPrompt
        let parent = windowsSheet?.window.sheetParent != nil ? windowsSheet?.window ?? window : window
        panel.beginSheetModal(for: parent) { [weak self] response in
            guard response == .OK else { return }
            self?.windowsChosen(panel.urls)
        }
    }

    /// What the open panel ends in: the sheet opens (or stays) and the scan starts.
    func windowsChosen(_ urls: [URL]) {
        let paths = urls.filter(\.isFileURL).map { $0.standardizedFileURL.path }
        guard !paths.isEmpty else { return }
        showWindowsSheet()
        model.perform(.windowsScan(paths))
    }

    /// The sheet on this window. The self-test builds it without showing it.
    func showWindowsSheet() {
        let controller = windowsSheet ?? WindowsSheetController()
        windowsSheet = controller
        controller.isOpen = true
        controller.panel.onAction = { [weak self] action in self?.model.perform(action) }
        controller.panel.onChoose = { [weak self] in self?.showWindowsTransfer(nil) }
        controller.panel.onClose = { [weak self] in self?.closeWindowsSheet() }
        controller.panel.update(model.windowsView)
        controller.fit()
        guard live, controller.window.sheetParent == nil else { return }
        window.beginSheet(controller.window)
    }

    func closeWindowsSheet() {
        // Never while files are being copied: «Остановить» first.
        guard !model.windows.working else { return }
        windowsSheet?.isOpen = false
        guard let sheet = windowsSheet?.window, sheet.sheetParent != nil else { return }
        window.endSheet(sheet)
    }

    @objc func openSteamSubscriptions(_ sender: Any?) { model.perform(.openSteamPage(.subscriptions)) }
    @objc func openSteamFavourites(_ sender: Any?) { model.perform(.openSteamPage(.favourites)) }
    @objc func copyConsoleBatch(_ sender: Any?) { model.perform(.copyConsoleBatch) }
    @objc func resetConsoleCalibration(_ sender: Any?) { model.perform(.resetConsoleCalibration) }

    // MARK: - Controls: getting content

    /// "Открыть консоль Steam": the one request the application makes of Steam, on this click.
    @objc func openSteamConsole(_ sender: Any?) { model.perform(.openSteamConsole) }
    @objc func copyBaseCommand(_ sender: Any?) { model.perform(.copyBaseCommand) }
    @objc func refreshMetadata(_ sender: Any?) { model.perform(.refreshMetadata) }
    @objc func copyPlanCommands(_ sender: Any?) { model.perform(.copyPlanCommands(limit: contentPanel.batchSize)) }

    @objc func openGuide(_ sender: Any?) {
        if let guide, openFileHandler(guide) {
            model.report(Text.guideOpened, isError: false)
        } else {
            model.report(Text.guideNotFound, isError: true)
        }
    }

    @objc func importCollection(_ sender: Any?) {
        model.perform(.importCollection(contentPanel.collectionField.stringValue))
    }

    @objc func importWantedFilesWithPanel(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.message = Text.wantedFilesPanelMessage
        panel.prompt = Text.wantedFilesPanelPrompt
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK else { return }
            self?.importWantedFiles(panel.urls)
        }
    }

    /// What the open panel for saved pages and text files ends in.
    func importWantedFiles(_ urls: [URL]) {
        let paths = urls.filter(\.isFileURL).map(\.path)
        guard !paths.isEmpty else { return }
        model.perform(.importWantedFiles(paths))
    }

    func deleteWantedList(_ name: String) {
        let shown = model.wanted.lists.first(where: { $0.name == name }).map { Text.wantedListName($0.name, kind: $0.kind) } ?? name
        ask(Confirmation(title: Text.confirmDeleteWantedTitle(shown), text: Text.confirmDeleteWantedText,
                         button: Text.confirmDeleteWantedButton)) { [weak self] confirmed in
            if confirmed { self?.model.perform(.deleteWantedList(name)) }
        }
    }

    @objc func saveCommandsWithPanel(_ sender: Any?) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = Text.saveCommandsFileName
        panel.canCreateDirectories = true
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            self?.saveCommands(to: url)
        }
    }

    /// What the save panel ends in.
    func saveCommands(to url: URL) {
        model.perform(.saveCommands(path: url.path))
    }

    // MARK: - Menu of an item

    /// The menu «≡» of the details: the tile's own menu for that wallpaper.
    func detailsMenu(_ id: String) -> NSMenu? {
        model.items.first(where: { $0.id == id }).map { menu(for: $0) }
    }

    private func menu(for item: LibraryEntry) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        // The entries act on the whole selection when the item is part of it.
        let selection = grid.selectedItems
        let entries = selection.contains(where: { $0.id == item.id }) ? selection : [item]
        let keys = entries.map(\.id)
        func add(_ title: String, _ action: Selector, object: Any? = nil, tag: Int = 0, enabled: Bool = true, to target: NSMenu? = nil) {
            let entry = NSMenuItem(title: title, action: action, keyEquivalent: "")
            entry.target = self
            entry.representedObject = object
            entry.tag = tag
            entry.isEnabled = enabled
            (target ?? menu).addItem(entry)
        }
        // Increment 11: «Подписаться» / «Отписаться», the favourite mark, the page in his Steam
        // client, Finder. («Применить на…» and «Скопировать команду» are gone: a click applies.)
        if entries.count == 1, let id = item.workshopID {
            if item.isSubscribed {
                add(Text.menuUnsubscribe, #selector(unsubscribeFromMenu(_:)), object: [id])
            } else {
                add(Text.menuSubscribe, #selector(subscribeFromMenu(_:)), object: [id])
            }
        } else if entries.count > 1 {
            let wanted = entries.filter { !$0.isSubscribed }.compactMap(\.workshopID)
            if !wanted.isEmpty { add(Text.menuSubscribe, #selector(subscribeFromMenu(_:)), object: wanted) }
        }
        add(entries.allSatisfy(\.isFavourite) ? Text.menuFavouriteRemove : Text.menuFavouriteAdd, #selector(toggleFavourite(_:)), object: keys)
        if entries.count == 1, let id = item.workshopID {
            add(Text.menuOpenInWorkshop, #selector(openInWorkshopFromMenu(_:)), object: [id])
        }
        if entries.count == 1, item.folderPath != nil {
            add(Text.menuOpenInFinder, #selector(revealSelected(_:)), object: keys)
        }
        menu.addItem(.separator())

        // 1.1.1 touch-up (review fix): playlists are the places now; «В плейлист ▸» stands where the
        // collections were (a tick: all of these are in it; choosing it then takes them out).
        let playlistsMenu = NSMenu()
        playlistsMenu.autoenablesItems = false
        add(Text.ticksNewPlaylist, #selector(newPlaylistFromTileMenu(_:)), object: keys, to: playlistsMenu)
        let holding = model.playlistsHoldingAll(keys)
        if !model.playlists.isEmpty { playlistsMenu.addItem(.separator()) }
        for playlist in model.playlists {
            add(Text.ticksIntoPlaylist(playlist.name), #selector(toggleSavedPlaylistFromMenu(_:)), object: [playlist.name] + keys, to: playlistsMenu)
            playlistsMenu.items.last?.state = holding.contains(playlist.name) ? .on : .off
        }
        let playlistsEntry = NSMenuItem(title: Text.ticksToPlaylist, action: nil, keyEquivalent: "")
        playlistsEntry.submenu = playlistsMenu
        menu.addItem(playlistsEntry)
        // Round 2: the playlist of the target display, and «Вид ▸».
        let playable = entries.filter { $0.isPresent && Text.kindNotPlayable($0.kind, title: $0.title) == nil }.map(\.id)
        add(Text.addToPlaylistMenu, #selector(addToStripFromMenu(_:)), object: playable, enabled: !playable.isEmpty)
        if keys.contains(where: { model.stripHolds($0) }) {
            add(Text.removeFromPlaylistMenu, #selector(removeFromStripFromMenu(_:)), object: keys.filter { model.stripHolds($0) })
        }
        menu.addItem(.separator())
        let viewEntry = NSMenuItem(title: Text.viewMenu, action: nil, keyEquivalent: "")
        viewEntry.submenu = viewMenu()
        menu.addItem(viewEntry)
        menu.addItem(.separator())
        if entries.contains(where: { $0.downloadCommand != nil }) {
            // 1.1.1 touch-up: the row under the grid is gone; its «Скопировать команду» is here.
            let commands = entries.filter { $0.downloadCommand != nil }.map(\.id)
            add(Text.buttonCopyDownloadCommands(commands.count), #selector(copySelectedCommands(_:)), object: commands)
            add(Text.menuImportFromSteam, #selector(importSelectedFromSteam(_:)), object: keys)
        }
        let plan = model.removalPlan(for: keys)
        // A wallpaper Steam no longer lists for him keeps its copy until he removes it here.
        let onlyCopies = !plan.copies.isEmpty && entries.allSatisfy { $0.subscriptionState == "unsubscribed" }
        add(onlyCopies ? Text.menuRemoveCopy : Text.removeTitle(dropsOnlyRecords: !plan.records.isEmpty && plan.copies.isEmpty, asks: plan.recordsCarryMarks),
            #selector(removeSelected(_:)), object: keys, enabled: !plan.isEmpty)
        // Round 3: «Обновить» for a held update, a hot key for the wallpaper.
        if entries.count == 1, let only = entries.first { addRoundThreeEntries(to: menu, item: only) }
        return menu
    }

    @objc func applyFromMenu(_ sender: NSMenuItem) {
        guard let itemID = sender.representedObject as? String else { return }
        model.perform(.apply(itemID: itemID, display: sender.tag >= 0 ? UInt32(sender.tag) : nil))
    }

    // MARK: - «Получение обоев» and «Настройки» (increment 11)

    /// «Файл» → «Получение обоев…»: the console path of before, in a sheet on this window. The
    /// self-test builds the sheet without showing it.
    @objc func showContent(_ sender: Any?) {
        closeSettings()
        let controller = contentSheet ?? ContentSheetController(panel: contentPanel, steamLabel: steamLabel, steamImportButton: steamImportButton)
        contentSheet = controller
        controller.isOpen = true
        controller.onDone = { [weak self] in self?.closeContent() }
        render()
        guard live, controller.window.sheetParent == nil else { return }
        window.beginSheet(controller.window)
    }

    func closeContent() {
        contentSheet?.isOpen = false
        guard let sheet = contentSheet?.window, sheet.sheetParent != nil else { return }
        window.endSheet(sheet)
    }

    /// «Настройки» (⌘,): Wallpaper Engine's settings in a window of their own, with the tabs
    /// «Производительность», «Общее» and «О приложении». Every change is carried out at once;
    /// «Отмена» puts back the values the window opened with. The self-test builds the window
    /// without showing it.
    @objc func showSettings(_ sender: Any?) {
        let controller = settingsSheet ?? AppSettingsWindowController(panel: AppSettingsPanel(version: appVersionText))
        settingsSheet = controller
        controller.panel.onAction = { [weak self] action in self?.model.perform(action) }
        controller.panel.onOK = { [weak self] in self?.closeSettings() }
        controller.panel.onCancel = { [weak self] in self?.closeSettings(cancel: true) }
        controller.onClose = { [weak self] in self?.closeSettings() }
        controller.panel.onScreensaver = { [weak self] in self?.showScreensaver(nil) }
        controller.panel.onDiagnostics = { [weak self] in
            self?.closeSettings()
            self?.showDiagnosticsHandler?()
        }
        controller.panel.onUninstall = { [weak self] in
            self?.closeSettings()
            self?.showUninstall(nil)
        }
        // Round 3: the dialogs of «Ещё».
        controller.panel.onAppRules = { [weak self] in self?.showAppRules() }
        controller.panel.onHotkeys = { [weak self] in self?.showHotkeys() }
        controller.panel.onBlockList = { [weak self] in self?.showBlockList() }
        controller.panel.onResetSettings = { [weak self] in self?.askResetSettings() }
        if !controller.isOpen {
            controller.isOpen = true
            // Each opening starts on «Производительность», also after the window was closed on
            // another tab (the controller is kept between openings).
            controller.panel.showTab(0)
            model.perform(.settingsOpened)
        }
        controller.panel.update(model.settingsWindowView, busy: model.isBusy)
        // 1.1.0: the skin and the symbols of the window «Настройки».
        applyLook()
        Look.decorate(controller.panel)
        guard live else { return }
        if !controller.window.isVisible { controller.window.center() }
        controller.window.makeKeyAndOrderFront(nil)
    }

    /// «ОК» (and the red button) keeps what was changed; «Отмена» puts it back first.
    func closeSettings(cancel: Bool = false) {
        guard let controller = settingsSheet, controller.isOpen else { return }
        controller.isOpen = false
        model.perform(cancel ? .settingsCancelled : .settingsAccepted)
        controller.window.orderOut(nil)
    }

    /// `--show <place>`: from the menu-bar item of the wallpapers and from the Steam row's launcher.
    func show(_ place: ShowPlace) {
        switch place {
        case .installed: showPane(.library)
        // Round 3: the agent's «Открыть Мастерскую» opens «Рекомендации», as in Wallpaper Engine.
        case .workshop, .explore: showPane(.explore)
        case .browse: showPane(.workshop)
        case .screensaver: showScreensaver(nil)
        case .monitors: showMonitors(nil)
        case .settings: showSettings(nil)
        }
    }

    @objc func steamBarPressed(_ sender: Any?) {
        if model.steamBar.button == .restartSteam { model.perform(.restartSteam) }
    }

    @objc func backToGrid(_ sender: Any?) { model.perform(.workshopShowSteamPages(false)) }

    /// The age question: a birth date. The default is a sheet with a date field; the self-test
    /// answers through `askBirthDate`.
    private func birthDateQuestion(_ decide: @escaping @MainActor (BirthDate?) -> Void) {
        if let askBirthDate {
            askBirthDate(decide)
            return
        }
        guard live else {
            decide(nil)
            return
        }
        let alert = NSAlert()
        alert.messageText = Text.ageQuestionTitle
        alert.informativeText = Text.ageQuestionText
        let picker = NSDatePicker(frame: NSRect(x: 0, y: 0, width: 160, height: 26))
        picker.datePickerStyle = .textFieldAndStepper
        picker.datePickerElements = [.yearMonthDay]
        picker.calendar = Calendar(identifier: .gregorian)
        picker.maxDate = Date()
        picker.dateValue = Date()
        alert.accessoryView = picker
        alert.addButton(withTitle: Text.ageQuestionButton)
        alert.addButton(withTitle: Text.confirmCancel)
        alert.beginSheetModal(for: window) { response in
            MainActor.assumeIsolated {
                guard response == .alertFirstButtonReturn else {
                    decide(nil)
                    return
                }
                let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: picker.dateValue)
                decide(BirthDate(year: parts.year ?? 0, month: parts.month ?? 0, day: parts.day ?? 0))
            }
        }
    }

    // MARK: - «ОК», «Отмена» and the red button (increment 11)

    // MARK: - Round 2: «Установлено», the strip, the dialogs

    private func renderInstalled() {
        let installed = model.installed
        setInstalledPanels(left: installed.panelShown, right: model.panelShown(.installedRight))
        if installed.panelShown { filterColumn.update(model.installedFilterPanel) }
        filtersButton.title = model.installedFilterButtonTitle
        filtersButton.toolTip = model.installedFilterButtonTip
        filtersButton.state = installed.panelShown ? .on : .off
        let choices = model.installedSortChoices
        if choices != sortSignature {
            sortSignature = choices
            installedSortPopup.removeAllItems()
            installedSortPopup.menu?.autoenablesItems = false
            for choice in choices {
                installedSortPopup.addItem(withTitle: choice.title)
                installedSortPopup.lastItem?.representedObject = choice.name
                installedSortPopup.lastItem?.isEnabled = choice.enabled
                installedSortPopup.lastItem?.toolTip = choice.tip
            }
        }
        if let index = choices.firstIndex(where: { $0.name == installed.filter.sort.rawValue }), installedSortPopup.indexOfSelectedItem != index {
            installedSortPopup.selectItem(at: index)
        }
        directionButton.title = installed.filter.descending ? "▼" : "▲"
        pager.update(current: installed.page, total: installed.pageCount)
        pager.isHidden = installed.pageCount <= 1
        // 1.1.1 touch-up: another page starts at its top (the owner's word).
        if installed.page != shownInstalledPage {
            shownInstalledPage = installed.page
            grid.scrollView.contentView.scroll(to: .zero)
            grid.scrollView.reflectScrolledClipView(grid.scrollView.contentView)
        }
        pageLabel.stringValue = model.libraryLoaded
            ? Text.installedPageLine(shown: model.items.count, filtered: installed.filteredCount, page: installed.page, pages: installed.pageCount) : ""
    }

    /// The questions the model has for the owner: «Безопасный запуск», «Поделиться пресетом».
    private func renderDialogs() {
        if let question = model.safeStart, !askingSafeStart, askSafeStart != nil || live {
            askingSafeStart = true
            safeStartQuestion(question) { [weak self] answer in
                guard let self else { return }
                self.askingSafeStart = false
                self.model.perform(.safeStartAnswer(restore: answer.restore, protect: answer.protect))
            }
        }
        if let shared = model.sharedPreset, shared.serial != shownSharedSerial {
            shownSharedSerial = shared.serial
            showSharePreset(shared)
        } else if model.sharedPreset == nil {
            // The dialog was closed: the model numbers the next one from 1 again.
            shownSharedSerial = 0
        }
    }

    @objc func toggleInstalledFilters(_ sender: Any?) { model.perform(.installedToggleFilterPanel) }

    @objc func installedSortChanged(_ sender: Any?) {
        guard let name = installedSortPopup.selectedItem?.representedObject as? String else { return }
        model.perform(.installedSort(name))
    }

    @objc func installedDirectionChanged(_ sender: Any?) { model.perform(.installedDescending(!model.installed.filter.descending)) }

    /// «Вид ▸»: the three tile sizes and the three page sizes, the current ones ticked.
    func viewMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for size in ["small", "medium", "large"] {
            let item = menu.addItem(withTitle: Text.tileSizeName(size), action: #selector(tileSizeChosen(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = size
            item.state = model.installed.tileSize.rawValue == size ? .on : .off
        }
        menu.addItem(.separator())
        for count in [50, 100, 200] {
            let item = menu.addItem(withTitle: Text.perPageName(count), action: #selector(perPageChosen(_:)), keyEquivalent: "")
            item.target = self
            item.tag = count
            item.state = model.installed.perPage == count ? .on : .off
        }
        return menu
    }

    @objc func tileSizeChosen(_ sender: NSMenuItem) {
        guard let size = sender.representedObject as? String else { return }
        model.perform(.installedTileSize(size))
    }

    @objc func perPageChosen(_ sender: NSMenuItem) { model.perform(.installedPerPage(sender.tag)) }

    @objc func addToStripFromMenu(_ sender: NSMenuItem) {
        guard let keys = sender.representedObject as? [String], !keys.isEmpty else { return }
        model.perform(.stripAdd(keys: keys, at: nil))
    }

    @objc func removeFromStripFromMenu(_ sender: NSMenuItem) {
        guard let keys = sender.representedObject as? [String], !keys.isEmpty else { return }
        model.perform(.stripRemove(keys: keys))
    }

    /// «Сохранить»: asks for the name; a saved playlist of that name is overwritten.
    func saveStrip() {
        ask(TextQuestion(title: Text.stripSaveTitle + ". " + Text.stripSaveNote, initial: model.strip?.name ?? "")) { [weak self] name in
            guard let self, let name, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            self.model.perform(.stripSave(name))
        }
    }

    /// Deleting a saved playlist still asks.
    func deleteSavedPlaylist(_ name: String) {
        ask(Confirmation(title: Text.stripDeleteQuestion(name), text: Text.stripDeleteText, button: Text.stripDeleteMenu)) { [weak self] confirmed in
            if confirmed { self?.model.perform(.stripDeleteSaved(name)) }
        }
    }

    /// The end of a thumbnail's part of the day: typed as ЧЧ:ММ, in steps of five minutes.
    func askDayEnd(_ entryID: Int64) {
        ask(TextQuestion(title: Text.stripDayEndQuestion, initial: "12:00")) { [weak self] typed in
            guard let self, let typed else { return }
            guard let time = PlaylistOptions.normalizedTime(typed), let hour = Int(time.prefix(2)), let minute = Int(time.suffix(2)) else {
                self.model.report(Text.stripDayEndInvalid, isError: true)
                return
            }
            let minutes = ((hour * 60 + minute) / 5) * 5
            guard (5...1435).contains(minutes) else {
                self.model.report(Text.stripDayEndInvalid, isError: true)
                return
            }
            self.model.perform(.stripEntryDayEnd(entryID, dayEnd: Double(minutes) / 1440))
        }
    }

    /// «Настроить»: Wallpaper Engine's «Настройка плейлиста». The self-test builds the sheet
    /// without showing it.
    func showStripSettings() {
        guard let view = model.stripSettingsView else { return }
        let controller = stripSettings ?? StripSettingsController()
        stripSettings = controller
        controller.isOpen = true
        controller.panel.show(view)
        controller.panel.onDone = { [weak self] options in self?.stripSettingsDone(options) }
        guard live, controller.window.sheetParent == nil else { return }
        window.beginSheet(controller.window)
    }

    private func closeStripSettings() {
        stripSettings?.isOpen = false
        guard let sheet = stripSettings?.window, sheet.sheetParent != nil else { return }
        window.endSheet(sheet)
    }

    /// «ОК» of «Настройка плейлиста». «День недели» with more than seven wallpapers asks first.
    func stripSettingsDone(_ options: PlaylistOptions) {
        let count = stripSettings?.panel.shown?.entryCount ?? 0
        closeStripSettings()
        guard options.mode == .weekday, count > PlaylistOptions.weekdayLimit else {
            model.perform(.stripConfigure(options, truncate: false))
            return
        }
        ask(Confirmation(title: Text.stripWeekdayQuestion(count), text: Text.stripWeekdayText, button: Text.stripWeekdayButton)) { [weak self] confirmed in
            if confirmed { self?.model.perform(.stripConfigure(options, truncate: true)) }
        }
    }

    /// «Открыть обои ▾ → Открыть оффлайн обои»: files or folders are imported and the first is shown.
    @objc func openOfflineWithPanel(_ sender: Any?) {
        let take: @MainActor ([URL]) -> Void = { [weak self] urls in
            guard let self, !urls.isEmpty else { return }
            self.model.perform(.openOffline(urls.map(\.path)))
        }
        if let chooseOfflineFiles {
            chooseOfflineFiles(take)
            return
        }
        guard live else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.message = Text.openOfflinePanelMessage
        panel.beginSheetModal(for: window) { response in
            MainActor.assumeIsolated { take(response == .OK ? panel.urls : []) }
        }
    }

    /// «Безопасный запуск»: «ОК» shows the saved wallpapers again; the box is «Защита от сбоев».
    private func safeStartQuestion(_ question: SafeStartQuestion, _ decide: @escaping @MainActor (SafeStartAnswer) -> Void) {
        if let askSafeStart {
            askSafeStart(question, decide)
            return
        }
        let alert = NSAlert()
        alert.messageText = Text.safeStartTitle
        alert.informativeText = Text.safeStartText(question.reason)
        let box = NSButton(checkboxWithTitle: Text.safeStartProtect, target: nil, action: nil)
        box.state = question.protect ? .on : .off
        if question.offersProtection { alert.accessoryView = box }
        alert.addButton(withTitle: Text.buttonOK)
        alert.addButton(withTitle: Text.buttonCancelChanges)
        alert.beginSheetModal(for: window) { response in
            MainActor.assumeIsolated { decide(SafeStartAnswer(restore: response == .alertFirstButtonReturn, protect: box.state == .on)) }
        }
    }

    /// «Применить ко всем обоям»: a box per shared option, and the scope.
    func showApplyToAll(itemID: String) {
        guard let view = model.applyToAllView(itemID: itemID, selection: grid.selectedItems.map(\.id)) else { return }
        let controller = applyToAllSheet ?? PanelSheetController(panel: ApplyToAllPanel(frame: NSRect(origin: .zero, size: ApplyToAllPanel.size)),
                                                                 size: ApplyToAllPanel.size, title: Text.buttonApplyToAll)
        applyToAllSheet = controller
        controller.isOpen = true
        controller.panel.show(view)
        controller.window.setContentSize(controller.panel.fittedSize)
        controller.panel.onCancel = { [weak self] in self?.closeApplyToAll() }
        controller.panel.onDone = { [weak self] options, selection in
            self?.closeApplyToAll()
            self?.model.perform(.applySharedToAll(itemID: itemID, options: options, selection: selection))
        }
        guard live, controller.window.sheetParent == nil else { return }
        window.beginSheet(controller.window)
    }

    private func closeApplyToAll() {
        applyToAllSheet?.isOpen = false
        guard let sheet = applyToAllSheet?.window, sheet.sheetParent != nil else { return }
        window.endSheet(sheet)
    }

    /// «Поделиться пресетом»: the JSON text with «Копировать» and «Вставить».
    private func showSharePreset(_ view: SharedPresetView) {
        let controller = sharePresetSheet ?? PanelSheetController(panel: SharePresetPanel(frame: NSRect(origin: .zero, size: SharePresetPanel.size)),
                                                                  size: SharePresetPanel.size, title: Text.sharePresetTitle)
        sharePresetSheet = controller
        controller.isOpen = true
        controller.panel.show(view)
        let itemID = view.itemID
        controller.panel.onCopy = { [weak self] text in self?.model.perform(.copySharedPreset(itemID: itemID, text: text)) }
        controller.panel.readClipboard = { [weak self] in self?.clipboardReader() }
        controller.panel.onApply = { [weak self] text in self?.model.perform(.applySharedPreset(itemID: itemID, text: text)) }
        controller.panel.onClose = { [weak self] in
            guard let self else { return }
            self.sharePresetSheet?.isOpen = false
            self.model.closeSharedPreset()
            if let sheet = self.sharePresetSheet?.window, sheet.sheetParent != nil { self.window.endSheet(sheet) }
        }
        guard live, controller.window.sheetParent == nil else { return }
        window.beginSheet(controller.window)
    }

    @objc func okPressed(_ sender: Any?) { finishAndClose(cancel: false) }
    @objc func cancelPressed(_ sender: Any?) { finishAndClose(cancel: true) }

    /// «ОК» keeps what was chosen; «Отмена» first has the wallpapers put back what every display
    /// showed when the window opened. Then the window closes: the application ends, the
    /// wallpapers keep playing. The filter state of «Мастерская» is stored first.
    func finishAndClose(cancel: Bool) {
        guard !closing else { return }
        closing = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.model.saveWorkshopFilterNow()
            await self.model.saveInstalledFilterNow()
            await self.model.perform(cancel ? .cancelChanges : .acceptChanges).value
            self.closing = false
            self.closeRequests += 1
            if let closeHandler = self.closeHandler {
                closeHandler()
                return
            }
            guard self.live else { return }
            self.closeAccepted = true
            self.window.performClose(nil)
            // A close that was held back (files of the library are being copied) can be asked again.
            self.closeAccepted = false
            // The window stays open after «ОК»: what shows now is what a later «Отмена» goes back to.
            if !cancel, self.window.isVisible { await self.model.takeSnapshot() }
        }
    }

    // MARK: - Window

    func show() {
        // 1.1.0: the season is looked at again whenever the window is shown.
        applyLook()
        window.makeKeyAndOrderFront(nil)
    }

    /// Closing the window ends the application; while files of the library are being copied or
    /// deleted the first try keeps it open and says why.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        // Held back while files of the library are being copied (said at once, as before).
        guard shouldClose?() ?? true else { return false }
        // The red button acts as «ОК»: the snapshot is let go and the filter state stored first;
        // then the window is asked to close once more and goes.
        guard closeAccepted else {
            finishAndClose(cancel: false)
            return false
        }
        return true
    }

    func windowWillClose(_ notification: Notification) {
        // 1.1.0: a helper that follows a download ends its Steam session with the window.
        model.endDownloadFollows()
        onClose?()
    }

    func windowDidResize(_ notification: Notification) {
        updateHeaderCompaction()
    }
}

/// An entry of the collections pop-up that does something (1.1.1 touch-up).
final class CollectionCommand: NSObject {
    let run: () -> Void
    init(_ run: @escaping () -> Void) { self.run = run }
}

/// An entry of the place pop-up of «Установлено» (1.1.1 touch-up): «Главная», «Все обои» or a
/// saved playlist.
final class PlaceItem: NSObject {
    let place: LibraryFilter.Place
    init(_ place: LibraryFilter.Place) { self.place = place }
}
