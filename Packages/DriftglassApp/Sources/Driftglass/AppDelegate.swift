import AppKit
import DriftglassCore

/// "Launch diagnostics": the launch log as text, with the three things one does with it.
@MainActor
final class DiagnosticsWindowController: NSObject {
    let window: NSWindow
    private let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 780, height: 420))
    private let log: LaunchLog
    private let pathLabel = NSTextField(labelWithString: "")

    init(log: LaunchLog) {
        self.log = log
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 520),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: true)
        super.init()
        window.title = Text.diagnosticsTitle
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 520, height: 300)

        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false
        textView.isEditable = false
        textView.isSelectable = true
        textView.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        textView.autoresizingMask = [.width]
        textView.textContainerInset = NSSize(width: 6, height: 6)
        scroll.documentView = textView

        pathLabel.textColor = .secondaryLabelColor
        pathLabel.lineBreakMode = .byTruncatingMiddle
        pathLabel.stringValue = Text.diagnosticsPath(LaunchFactsCollector.mask(log.url.path, identity: .current))
        pathLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        pathLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let refresh = NSButton(title: Text.buttonReload, target: self, action: #selector(reload(_:)))
        let copy = NSButton(title: Text.diagnosticsCopy, target: self, action: #selector(copyAll(_:)))
        let reveal = NSButton(title: Text.buttonReveal, target: self, action: #selector(reveal(_:)))
        let buttons = NSStackView(views: [pathLabel, refresh, copy, reveal])
        buttons.orientation = .horizontal
        buttons.distribution = .fill
        buttons.spacing = 10
        buttons.translatesAutoresizingMaskIntoConstraints = false

        let content = BackgroundView(frame: NSRect(x: 0, y: 0, width: 820, height: 520))
        content.addSubview(scroll)
        content.addSubview(buttons)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: content.topAnchor, constant: 12),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
            scroll.bottomAnchor.constraint(equalTo: buttons.topAnchor, constant: -10),
            buttons.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            buttons.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
            buttons.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -12),
        ])
        window.contentView = content
        window.center()
        reload(nil)
    }

    var text: String { textView.string }

    @objc func reload(_ sender: Any?) {
        let tail = log.tail()
        textView.string = tail.isEmpty ? Text.diagnosticsEmpty : tail
        textView.scrollToEndOfDocument(nil)
    }

    @objc func copyAll(_ sender: Any?) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(textView.string, forType: .string)
    }

    @objc func reveal(_ sender: Any?) {
        NSWorkspace.shared.activateFileViewerSelecting([log.url])
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let paths: AppPaths
    let model: AppModel
    let log: LaunchLog
    let selfTestOutput: URL?
    private(set) var mainWindow: MainWindowController?
    private(set) var diagnostics: DiagnosticsWindowController?
    private let signals = SignalWatcher()
    private var statusTimer: Timer?
    private var ticks = 0
    private var isTerminating = false
    /// The self-test may refuse one termination request to see that it arrived.
    var terminationInterceptor: ((String) -> Bool)?
    /// Exit status when the application ends (the self-test sets 1 on failure).
    var exitStatus: Int32 = 0
    var selfTest: SelfTest?
    /// True when the self-test made its own throw-away directory and removes it at the end.
    var selfTestOwnsDirectory = false
    /// What the command line asked for (`--show <place>`).
    var launchRequest = LaunchRequest()
    private var triedFilterSave = false
    /// A quit was held once for a click on a tile that had not been sent yet.
    private var triedClickSettle = false
    /// Set when «Удалить Driftglass…» has removed this application's own folder: the launch log
    /// lived there and is not written again (a line would make the file anew).
    private(set) var logStopped = false

    static let showNotification = Notification.Name("local.driftglass.app.show")

    init(paths: AppPaths, model: AppModel, log: LaunchLog, selfTestOutput: URL?) {
        self.paths = paths
        self.model = model
        self.log = log
        self.selfTestOutput = selfTestOutput
    }

    /// Writes to the launch log and, when it is open, to the diagnostics window.
    func record(_ lines: [String]) {
        // While the application's own folder is being emptied (and after), a line would make
        // `launch.log` anew in it.
        guard !logStopped, !model.frozenForRemoval else { return }
        log.append(lines)
        if diagnostics?.window.isVisible == true { diagnostics?.reload(nil) }
    }

    func record(_ line: String) { record([line]) }

    // MARK: - Start

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = buildMenu()
        let controller = MainWindowController(model: model, live: selfTestOutput == nil)
        controller.onClose = { [weak self] in self?.mainWindowClosed() }
        controller.showDiagnosticsHandler = { [weak self] in self?.showDiagnostics(nil) }
        // Steam is started only at the end of «Перезапустить Steam», on the owner's click.
        if selfTestOutput == nil { model.startSteam = { AppDelegate.startSteamClient() } }
        controller.shouldClose = { [weak self] in self?.mayEndNow() ?? true }
        mainWindow = controller
        // A quit that was held back for the library goes on by itself when the work has ended.
        model.onQuitReady = { [weak self] in
            self?.record(Text.logQuitResumed)
            NSApp.terminate(nil)
        }
        // «Удалить Driftglass…» ends with the application quitting.
        model.onUninstalled = { [weak self] report in self?.uninstalled(report) }

        signals.start { [weak self] signalNumber, sender in
            self?.signalArrived(signalNumber, sender: sender)
        }
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(showRequested(_:)), name: Self.showNotification,
            object: paths.supportDirectory.path, suspensionBehavior: .deliverImmediately)

        if let selfTestOutput {
            // The self-test builds everything and shows nothing: no window on screen, no activation.
            let test = SelfTest(delegate: self, window: controller, output: selfTestOutput)
            selfTest = test
            Task { await test.run() }
            return
        }

        controller.show()
        if let place = launchRequest.show {
            record(Text.logShowPlace(place.rawValue))
            controller.show(place)
        }
        NSApp.activate(ignoringOtherApps: true)
        Task {
            // The application starts the wallpapers itself (increment 11); a failure is the one
            // banner of the window.
            await model.start(startAgent: true)
            // What every display shows now is what «Отмена» goes back to.
            await model.takeSnapshot()
            // The first look at the Steam folders; the timer repeats it while the window is open.
            model.perform(.steamWatch)
        }
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        statusTimer = timer
    }

    /// Seconds between two looks at the Steam folders while the window is open.
    static let steamLookInterval = 20

    /// Every two seconds the agent is asked for its state; launchd is asked every tenth second.
    /// Every twentieth second the read-only bridge looks at the Steam folders (off the main
    /// thread) and imports the downloads that have finished.
    private func tick() {
        ticks += 1
        let includeJob = ticks % 5 == 0
        Task { await model.poll(includeJob: includeJob) }
        if ticks % (Self.steamLookInterval / 2) == 0 { model.perform(.steamWatch) }
    }

    // MARK: - Events worth recording

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        record(Text.logReopen)
        bringForward()
        // Steam's «ЗАПУСТИТЬ» for a running application arrives as this event: «Установлено».
        mainWindow?.show(.installed)
        return false
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        record(Text.logOpenURLs(urls.map { LaunchFactsCollector.mask($0.isFileURL ? $0.path : $0.absoluteString, identity: .current) }))
        mainWindow?.addURLs(urls.filter(\.isFileURL))
        bringForward()
    }

    @objc private func showRequested(_ notification: Notification) {
        record(Text.logSecondStart(notification.userInfo?["pid"] as? Int))
        handOver(LaunchRequest.received(notification.userInfo))
    }

    /// What a second start handed over: `--quit-window` (Steam's «ЗАКРЫТЬ»: the window closes and
    /// the application ends, the wallpapers keep playing), or a place to show.
    func handOver(_ request: LaunchRequest) {
        if request.quitWindow {
            record(Text.logQuitWindow)
            quitWindow()
            return
        }
        bringForward()
        if let place = request.show {
            record(Text.logShowPlace(place.rawValue))
            mainWindow?.show(place)
        }
    }

    /// Ends the application as «ОК» does, whatever sheet is open: what was chosen stays, the
    /// filter state is stored, the agent and the wallpapers keep running.
    func quitWindow() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.model.saveWorkshopFilterNow()
            await self.model.perform(.acceptChanges).value
            NSApp.terminate(nil)
        }
    }

    /// Starts the Steam client that is installed on this Mac. Called only at the end of
    /// «Перезапустить Steam».
    static func startSteamClient() -> Bool {
        guard let steam = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.valvesoftware.steam") else { return false }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        NSWorkspace.shared.openApplication(at: steam, configuration: configuration, completionHandler: nil)
        return true
    }

    @objc func showAbout(_ sender: Any?) {
        guard selfTestOutput == nil else { return }
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: Text.appName,
            .applicationVersion: appVersionText,
            .credits: NSAttributedString(string: Text.aboutCredits, attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.labelColor]),
            NSApplication.AboutPanelOptionKey(rawValue: "Copyright"): Text.aboutCopyright,
        ])
    }

    func bringForward() {
        guard selfTestOutput == nil, let window = mainWindow?.window else { return }
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func signalArrived(_ signalNumber: Int32, sender: Int32) {
        let path = sender > 0 ? ProcessInspector.executablePath(of: sender) : nil
        record(Text.logSignal(SignalWatcher.name(of: signalNumber), sender: sender,
                              path: path.map { LaunchFactsCollector.mask($0, identity: .current) }))
        NSApp.terminate(nil)
    }

    private func mainWindowClosed() {
        guard !isTerminating else { return }
        record(Text.logWindowClosed)
        NSApp.terminate(nil)
    }

    /// False while files of the library are being copied or deleted: the request (Quit, closing
    /// the window, a signal) is held back, said in the window and written to the launch log, and
    /// the application ends by itself when the work is done. A process that ends in the middle of
    /// a copy leaves the half-made copy on a disk that has little room. A second request is not
    /// held back. While «Удалить Driftglass…» works every request is held, and the application
    /// quits when the removal has ended (`AppModel.answerQuit`).
    private func mayEndNow() -> Bool {
        switch model.answerQuit() {
        case .now:
            return true
        case .afterFileWork:
            record(Text.logQuitHeld)
            return false
        case .afterRemoval:
            // «Удалить Driftglass…» is under way; the application quits when it has ended.
            record(Text.logQuitHeldForRemoval)
            return false
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // A quit Apple event is what "Quit" from the Dock, from another application or from a
        // script sends; its sender is recorded. Without one the request came from inside.
        var source = Text.logQuitInternal
        // Four-character codes: 'quit' is the quit event, 'spid' the process id of its sender.
        if let event = NSAppleEventManager.shared().currentAppleEvent, event.eventID == 0x7175_6974 {
            let sender = event.attributeDescriptor(forKeyword: 0x7370_6964)?.int32Value ?? 0
            let path = sender > 0 ? ProcessInspector.executablePath(of: sender) : nil
            source = Text.logQuitAppleEvent(sender: sender, path: path.map { LaunchFactsCollector.mask($0, identity: .current) })
        }
        record(Text.logTerminateRequested(source))
        // Cancelled and taken up again when the library is done: no nested run loop is involved,
        // so it works the same for a menu command, an Apple event and a signal.
        guard mayEndNow() else { return .terminateCancel }
        // A tile was clicked and its `set` has not been sent or answered yet: the wallpaper he
        // chose last is shown first, as «ОК» does it. A second request to quit goes through.
        if selfTestOutput == nil, model.clicksUnsettled, !triedClickSettle {
            triedClickSettle = true
            Task { @MainActor [weak self] in
                await self?.model.settleClicks()
                NSApp.terminate(nil)
            }
            return .terminateCancel
        }
        // A change of the filters of «Мастерская» made in the last second is stored first.
        if selfTestOutput == nil, model.workshopFilterUnsaved || model.installedFilterUnsaved, !triedFilterSave {
            triedFilterSave = true
            Task { @MainActor [weak self] in
                await self?.model.saveWorkshopFilterNow()
                await self?.model.saveInstalledFilterNow()
                NSApp.terminate(nil)
            }
            return .terminateCancel
        }
        if let terminationInterceptor, !terminationInterceptor(source) {
            return .terminateCancel
        }
        isTerminating = true
        return .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        statusTimer?.invalidate()
        // The agent is a launchd job of its own: it and the wallpaper stay.
        record(Text.logExit)
        selfTest?.finish()
        if exitStatus != 0 { exit(exitStatus) }
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    // MARK: - Menu

    private func item(_ title: String, _ action: Selector?, key: String = "", target: AnyObject? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = target
        return item
    }

    private func buildMenu() -> NSMenu {
        let main = NSMenu()

        let app = NSMenu()
        app.addItem(item(Text.menuAbout, #selector(showAbout(_:)), target: self))
        app.addItem(.separator())
        app.addItem(item(Text.menuSettings, #selector(menuSettings(_:)), key: ",", target: self))
        app.addItem(item(Text.menuDiagnostics, #selector(showDiagnostics(_:)), key: "d", target: self))
        app.addItem(.separator())
        app.addItem(item(Text.menuUninstall, #selector(menuUninstall(_:)), target: self))
        app.addItem(.separator())
        app.addItem(item(Text.menuHide, #selector(NSApplication.hide(_:)), key: "h"))
        app.addItem(item(Text.menuQuit, #selector(NSApplication.terminate(_:)), key: "q"))
        let appItem = NSMenuItem()
        appItem.submenu = app
        main.addItem(appItem)

        let file = NSMenu(title: Text.menuFile)
        file.addItem(item(Text.menuAdd, #selector(menuAdd(_:)), key: "o", target: self))
        file.addItem(item(Text.menuReload, #selector(menuReload(_:)), key: "r", target: self))
        file.addItem(item(Text.menuSteamImport, #selector(menuSteamImport(_:)), key: "i", target: self))
        file.addItem(item(Text.menuWindowsTransfer, #selector(menuWindowsTransfer(_:)), target: self))
        file.addItem(item(Text.menuContentSheet, #selector(menuShowContent(_:)), target: self))
        file.addItem(.separator())
        file.addItem(item(Text.menuCloseWindow, #selector(NSWindow.performClose(_:)), key: "w"))
        let fileItem = NSMenuItem()
        fileItem.submenu = file
        main.addItem(fileItem)

        let edit = NSMenu(title: Text.menuEdit)
        edit.addItem(item(Text.menuCut, #selector(NSText.cut(_:)), key: "x"))
        edit.addItem(item(Text.menuCopy, #selector(NSText.copy(_:)), key: "c"))
        edit.addItem(item(Text.menuPaste, #selector(NSText.paste(_:)), key: "v"))
        edit.addItem(item(Text.menuSelectAll, #selector(NSText.selectAll(_:)), key: "a"))
        edit.addItem(.separator())
        edit.addItem(item(Text.menuFind, #selector(menuFind(_:)), key: "f", target: self))
        let editItem = NSMenuItem()
        editItem.submenu = edit
        main.addItem(editItem)

        let wallpaper = NSMenu(title: Text.menuWallpaper)
        wallpaper.addItem(item(Text.menuPauseAll, #selector(menuPauseAll(_:)), target: self))
        wallpaper.addItem(item(Text.menuResumeAll, #selector(menuResumeAll(_:)), target: self))
        wallpaper.addItem(item(Text.menuStopAll, #selector(menuStopAll(_:)), target: self))
        wallpaper.addItem(.separator())
        wallpaper.addItem(item(Text.menuMonitors, #selector(menuMonitors(_:)), target: self))
        wallpaper.addItem(item(Text.menuScreensaver, #selector(menuScreensaver(_:)), target: self))
        wallpaper.addItem(item(Text.menuRules, #selector(menuRules(_:)), target: self))
        let wallpaperItem = NSMenuItem()
        wallpaperItem.submenu = wallpaper
        main.addItem(wallpaperItem)

        let window = NSMenu(title: Text.menuWindow)
        window.addItem(item(Text.menuMinimize, #selector(NSWindow.performMiniaturize(_:)), key: "m"))
        window.addItem(item(Text.menuMainWindow, #selector(menuShowMain(_:)), key: "0", target: self))
        window.addItem(.separator())
        window.addItem(item(Text.menuShowLibrary, #selector(menuShowLibrary(_:)), key: "1", target: self))
        window.addItem(item(Text.menuShowWorkshop, #selector(menuShowWorkshop(_:)), key: "2", target: self))
        let windowItem = NSMenuItem()
        windowItem.submenu = window
        main.addItem(windowItem)
        NSApp.windowsMenu = window
        return main
    }

    @objc func showDiagnostics(_ sender: Any?) {
        let controller = diagnostics ?? DiagnosticsWindowController(log: log)
        diagnostics = controller
        controller.reload(nil)
        guard selfTestOutput == nil else { return }
        controller.window.makeKeyAndOrderFront(nil)
    }

    @objc func menuAdd(_ sender: Any?) { mainWindow?.addWithPanel(sender) }
    @objc func menuReload(_ sender: Any?) {
        // ⌘R is «Обновить» of the window: in the grid of «Мастерская» it asks the page again.
        if let mainWindow { mainWindow.reloadLibrary(sender) } else { model.perform(.reloadLibrary) }
    }
    @objc func menuSteamImport(_ sender: Any?) { model.perform(.steamImport) }
    @objc func menuWindowsTransfer(_ sender: Any?) { mainWindow?.showWindowsTransfer(sender) }
    @objc func menuShowLibrary(_ sender: Any?) { mainWindow?.showPane(.library) }
    @objc func menuShowContent(_ sender: Any?) { mainWindow?.showContent(sender) }
    @objc func menuSettings(_ sender: Any?) { mainWindow?.showSettings(sender) }
    @objc func menuShowWorkshop(_ sender: Any?) { mainWindow?.showPane(.workshop) }
    @objc func menuRules(_ sender: Any?) { mainWindow?.showRules(sender) }
    @objc func menuMonitors(_ sender: Any?) { mainWindow?.showMonitors(sender) }
    @objc func menuScreensaver(_ sender: Any?) { mainWindow?.showScreensaver(sender) }
    @objc func menuPauseAll(_ sender: Any?) { model.perform(.pause(display: nil)) }
    @objc func menuResumeAll(_ sender: Any?) { model.perform(.resume(display: nil)) }
    @objc func menuStopAll(_ sender: Any?) { model.perform(.stop(display: nil)) }
    @objc func menuShowMain(_ sender: Any?) { bringForward() }
    @objc func menuUninstall(_ sender: Any?) { mainWindow?.showUninstall(sender) }

    /// The removal is complete: the timers stop, and when it was this application's own folder
    /// nothing is written into it again. Then the application quits.
    func uninstalled(_ report: UninstallReport) {
        if report.supportDirectory.standardizedFileURL.path == paths.supportDirectory.standardizedFileURL.path {
            statusTimer?.invalidate()
            statusTimer = nil
            logStopped = true
        }
        mainWindow?.closeUninstall()
        NSApp.terminate(nil)
    }

    @objc func menuFind(_ sender: Any?) {
        guard let controller = mainWindow else { return }
        // «Перейти к поиску»: the search box of the tab that shows.
        if controller.pane == .workshop, !controller.model.workshop.showsSteamPages {
            controller.window.makeFirstResponder(controller.workshopGrid.searchField)
            return
        }
        controller.showPane(.library)
        controller.window.makeFirstResponder(controller.searchField)
    }
}
