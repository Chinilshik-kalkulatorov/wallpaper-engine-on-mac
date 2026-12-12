import AppKit
import Darwin
import DriftglassCore
import WebKit

/// `Driftglass --selftest <folder>`: builds the real window without putting it on screen, starts a
/// throw-away agent under launchd with a label of its own, and drives every control the way a
/// click does. It writes pictures of the window content and a result file, and the process ends
/// with status 0 or 1.
///
/// The library it works in is a temporary one, the Steam folder is a fake tree it writes itself and
/// the Steam Web API is answered from canned replies (`SelfTestWorld`): no run of it reads the real
/// Steam folder, reaches the network, touches the clipboard or opens anything.
///
/// What it cannot do without a person: show the open and save panels and perform a real drag. They
/// end in `addURLs`, `importWantedFiles` and `saveCommands(to:)`, which is what the self-test calls;
/// the sheets that ask a question are answered through the same callbacks they call.
@MainActor
final class SelfTest {
    /// No filter, every place: «Все обои» (1.1.1 touch-up: playlists are places, and a wallpaper in
    /// one is not on «Главная»).
    static var everything: LibraryFilter {
        var filter = LibraryFilter()
        filter.place = .all
        return filter
    }

    /// Runs an entry of «В плейлист ▾» of the row of ticked wallpapers.
    func runTickCommand(_ title: String) {
        guard let item = window.toPlaylistButton.menu?.items.first(where: { $0.title == title }) else {
            check("the entry «\(title)» of «В плейлист»", false, "not in the menu")
            return
        }
        window.tickCommandChosen(item)
    }

    struct Step {
        let name: String
        let ok: Bool
        let detail: String
        /// The step could not be run here and says why; it neither passed nor failed.
        var skipped = false
    }

    unowned let delegate: AppDelegate
    let window: MainWindowController
    let output: URL
    private var steps: [Step] = []
    private var pictures: [String] = []
    private var finished = false
    /// The stub of the Workshop pages the tab «Мастерская» is given in place of the real site.
    private let workshopStub = SelfTestWorkshopSite()
    private var interceptedQuit: String?
    private let started = Date()

    static let realLoginDirectoryVariable = "DRIFTGLASS_SELFTEST_REAL_LOGIN_DIR"
    static let contentVariable = "DRIFTGLASS_TEST_CONTENT"
    /// `live`: instead of the self-test, one look at the real Workshop pages through the tab
    /// «Мастерская» as it is, asked for by hand. The regular self-test never reaches the network.
    static let workshopVariable = "DRIFTGLASS_SELFTEST_WORKSHOP"
    /// `real-library`: instead of the whole self-test, only its look at the window with the real
    /// library (`RealLibraryLook`): no agent process and no launchd job, so nothing of the
    /// system is touched and macOS shows no notice. The whole self-test makes the same look as
    /// one of its parts.
    static let onlyVariable = "DRIFTGLASS_SELFTEST_ONLY"
    /// The whole run must end within this many seconds.
    static let timeLimit: TimeInterval = 540

    init(delegate: AppDelegate, window: MainWindowController, output: URL) {
        self.delegate = delegate
        self.window = window
        self.output = output
    }

    /// The folders of a self-test run. Without `DRIFTGLASS_RUNTIME_DIR` a throw-away directory is
    /// made (and removed at the end). The "start at login" copy goes into a folder inside it,
    /// unless `DRIFTGLASS_SELFTEST_REAL_LOGIN_DIR=1` asks for the real ~/Library/LaunchAgents.
    static func makePaths(resolved: AppPaths, environment: [String: String]) -> (paths: AppPaths, created: Bool)? {
        var support = resolved.supportDirectory
        var created = false
        if !resolved.isOverridden {
            var template = Array((NSTemporaryDirectory() + "dg-st.XXXXXX").utf8CString)
            guard mkdtemp(&template) != nil else { return nil }
            let made = String(decoding: template.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            support = URL(fileURLWithPath: made, isDirectory: true)
            created = true
        }
        let login: URL
        if environment[AppPaths.loginAgentsVariable]?.hasPrefix("/") == true {
            login = resolved.loginAgentsDirectory
        } else if environment[realLoginDirectoryVariable] == "1" {
            login = AppPaths.realLoginAgentsDirectory()
        } else {
            login = support.appendingPathComponent("LaunchAgents", isDirectory: true)
        }
        return (AppPaths(supportDirectory: support, isOverridden: true, loginAgentsDirectory: login), created)
    }

    // MARK: - Recording

    func check(_ name: String, _ ok: Bool, _ detail: String = "") {
        steps.append(Step(name: name, ok: ok, detail: detail))
        print("\(ok ? "ok  " : "FAIL") \(name)\(detail.isEmpty ? "" : ": \(detail)")")
    }

    /// A step that cannot be run here (an agent that lacks the capability, a debug run without the
    /// bundle): one clear line, counted on its own.
    func skip(_ name: String, _ why: String) {
        steps.append(Step(name: name, ok: true, detail: why, skipped: true))
        print("skip \(name): \(why)")
    }

    /// The window's content, or the sheet «Получение обоев» while it is the one that is "open"
    /// (increment 11: it is no tab any more).
    func picture(_ name: String, view: NSView? = nil) {
        let sheet = window.contentSheet.flatMap { $0.isOpen ? $0.window.contentView : nil }
        guard let target = view ?? sheet ?? window.window.contentView else { return }
        let file = String(format: "%02d-%@.png", pictures.count + 1, name)
        if OffscreenPicture.write(target, to: output.appendingPathComponent(file)) {
            pictures.append(file)
        } else {
            check("picture \(name)", false, "the view could not be drawn into a file")
        }
    }

    /// Waits for every started action and for the previews, then draws the model.
    func settle() async {
        await delegate.model.waitUntilIdle()
        for _ in 0..<100 where window.grid.thumbnails.pendingCount > 0 || window.workshopGrid.pictures.pendingCount > 0 {
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        window.render()
        window.window.contentView?.layoutSubtreeIfNeeded()
    }

    /// Presses a control like a click. A disabled control is a failed step, not a silent skip.
    func click(_ button: NSButton, _ name: String) async -> Bool {
        guard button.isEnabled else {
            check(name, false, "the control \"\(button.title)\" is disabled")
            return false
        }
        // A control that is in no window (the unseen «Применить» of increment 11) is sent its
        // action directly, which is all a click on it would do.
        if button.window == nil {
            // A check box (or another button that shows its state) turns to its next state
            // first, as a click does; a push button keeps its state. Round 2 of increment 11 took
            // «Только избранные» and «Запускать при входе в систему» of the old panel out of every
            // view, so their clicks come here.
            if let cell = button.cell as? NSButtonCell, !cell.showsStateBy.isEmpty { button.setNextState() }
            _ = button.sendAction(button.action, to: button.target)
        } else {
            button.performClick(nil)
        }
        await settle()
        return true
    }

    var model: AppModel { delegate.model }
    var messageText: String { model.message?.text ?? "" }

    func findContent() -> URL? {
        if let named = ProcessInfo.processInfo.environment[Self.contentVariable], named.hasPrefix("/") {
            return URL(fileURLWithPath: named, isDirectory: true)
        }
        // content/test-clips of the repository, looked for upwards from the executable.
        return findUp("content/test-clips")
    }

    /// A folder of the repository, looked for upwards from the executable (the bundle lies in `build/`).
    func findUp(_ relative: String) -> URL? {
        var folder = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath().deletingLastPathComponent()
        for _ in 0..<10 {
            let candidate = folder.appendingPathComponent(relative, isDirectory: true)
            if FileManager.default.fileExists(atPath: candidate.path) { return candidate }
            folder = folder.deletingLastPathComponent()
        }
        return nil
    }

    // MARK: - The settings panel

    private var settings: SettingsPanel { window.settingsPanel }

    /// Chooses one wallpaper in the grid, as a click does, and waits for its settings.
    private func chooseForSettings(_ id: String) async {
        window.grid.select(itemID: id)
        await settle()
        await settle()
    }

    private func saved(_ key: String) async -> SavedSettings? {
        if case .success(let saved) = await model.library.run({ try $0.savedSettings(key: key) }) { return saved }
        return nil
    }

    /// The value in force as the agent reports it for the first display.
    private func shownValue(_ name: String) -> PropertyValue? {
        model.displays.first?.wallpaper?.properties.first { $0.name == name }?.value
    }

    private func shownSource(_ name: String) -> String? {
        model.displays.first?.wallpaper?.properties.first { $0.name == name }?.source
    }

    /// Sends the action of a control after its value was set, as the control does for a click.
    private func act(_ control: NSControl?) async -> Bool {
        guard let control, control.isEnabled, !control.isHidden else { return false }
        _ = control.sendAction(control.action, to: control.target)
        await settle()
        return true
    }

    /// An item no agent may play (a Windows executable), with a preview picture made here.
    /// `type`: `application`, which the window itself knows to be unplayable, or a kind nobody
    /// knows, which the window hands to the agent and the agent refuses.
    /// `file`: what the project names. With a type nobody knows the formats library goes by the
    /// extension of that file, so an item that is to stay of an unknown kind must not name an
    /// `.exe` (that is a program for Windows, which the window passes over by itself).
    private func makeRefusedItem(type: String = "application", title: String = "Selftest: программа Windows", file: String = "app.exe") -> URL? {
        let folder = delegate.paths.supportDirectory.appendingPathComponent("selftest-\(type)-item", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let project = #"{"type":"\#(type)","file":"\#(file)","title":"\#(title)","preview":"preview.png"}"#
            try Data(project.utf8).write(to: folder.appendingPathComponent("project.json"))
            try Data("MZ".utf8).write(to: folder.appendingPathComponent(file))
            let size = NSSize(width: 320, height: 180)
            let image = NSImage(size: size, flipped: false) { rect in
                NSGradient(starting: .systemTeal, ending: .systemIndigo)?.draw(in: rect, angle: 35)
                return true
            }
            if let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff),
               let png = bitmap.representation(using: .png, properties: [:]) {
                try png.write(to: folder.appendingPathComponent("preview.png"))
            }
            return folder
        } catch {
            return nil
        }
    }

    private func launchctl(_ arguments: [String]) -> CommandResult {
        SystemCommandRunner().run(AgentJobManager.launchctl, arguments)
    }

    // MARK: - The agent of a self-test run is not seen on the desktop

    /// The agent says where its wallpaper windows sit (`state.level`). The one a self-test run
    /// starts must say that they sit below the system's desktop picture: the agent's test hook
    /// `DRIFTGLASS_TEST_HIDDEN_WINDOW`, which reaches it through the launchd job. Checked after
    /// every start of the agent, because each is a new process that launchd has to hand the
    /// hook again.
    private func checkHidden(_ when: String) {
        let level = model.snapshot?.level
        check("the agent of the self-test keeps its windows below the desktop picture (\(when))", level?.contains("test hook") == true,
              "the agent reports the window level \(level.map { "\"\($0)\"" } ?? "not at all"); pid \(model.snapshot?.pid ?? 0)")
    }

    /// The window list (bounds, level and owner of every window, which needs no permission) as
    /// the proof that does not rest on the agent's own word: every window of the agent that is
    /// as large as a display sits below the Dock's desktop picture (desktop level minus one),
    /// and none sits where a wallpaper is seen (from the desktop picture up to the icons).
    private func checkWindowsBelowTheDesktop(_ name: String) {
        guard let pid = model.snapshot?.pid else {
            check(name, false, "no agent answers")
            return
        }
        let desktop = Int(CGWindowLevelForKey(.desktopWindow))
        let icons = Int(CGWindowLevelForKey(.desktopIconWindow))
        let list = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []
        var layers: [Int] = []
        for entry in list where (entry[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid {
            guard let layer = (entry[kCGWindowLayer as String] as? NSNumber)?.intValue,
                  let bounds = entry[kCGWindowBounds as String] as? [String: Any],
                  let width = (bounds["Width"] as? NSNumber)?.doubleValue, let height = (bounds["Height"] as? NSNumber)?.doubleValue else { continue }
            // The wallpaper windows cover a display; whatever else AppKit keeps for a process is small.
            if width >= 600, height >= 400 { layers.append(layer) }
        }
        let seen = layers.filter { $0 >= desktop - 1 && $0 <= icons }
        check(name, !layers.isEmpty && seen.isEmpty && layers.allSatisfy { $0 == desktop - 2 },
              "display-sized windows of the agent (pid \(pid)) at the levels \(layers.map { "desktop\($0 - desktop >= 0 ? "+" : "")\($0 - desktop)" }); the Dock's desktop picture is at desktop-1")
    }

    // MARK: - Driving the controls

    /// Chooses an entry of a pop-up as a click would and sends its action.
    func choose(_ popup: NSPopUpButton, index: Int) async {
        popup.selectItem(at: index)
        _ = popup.sendAction(popup.action, to: popup.target)
        await settle()
    }

    private func search(_ text: String) async {
        window.searchField.stringValue = text
        _ = window.searchField.sendAction(window.searchField.action, to: window.searchField.target)
        await settle()
    }

    /// «Файл» → «Получение обоев…»: the sheet is built, never shown.
    func showContent() async {
        window.showContent(nil)
        await settle()
        window.contentSheet?.window.contentView?.layoutSubtreeIfNeeded()
    }

    func showPane(_ pane: MainWindowController.Pane) async {
        window.closeContent()
        // Round 2 of increment 11: «Плейлисты» is no tab any more; a step that asks for it stays
        // on the tab that shows (its panel is in no view and is driven directly).
        if pane.rawValue < window.tabs.segmentCount {
            window.tabs.selectedSegment = pane.rawValue
            _ = window.tabs.sendAction(window.tabs.action, to: window.tabs.target)
        }
        await settle()
    }

    func entry(titled title: String) -> LibraryEntry? { model.items.first { $0.title == title } }
    func entry(_ key: String) -> LibraryEntry? { model.items.first { $0.id == key } }

    /// One look at the Steam folders, as the timer of the window starts it.
    func steamLook() async {
        model.perform(.steamWatch)
        await settle()
    }

    var isError: Bool { model.message?.isError == true }

    /// Applies a scene the agent is expected to refuse (the test scene has nothing to show) and
    /// checks that the message is the agent's own words followed by what the application knows
    /// about the base files for that failure code.
    private func applyRefusedScene(_ scene: LibraryEntry, name: String, socket: String) async {
        guard let folder = scene.folderPath else {
            check(name, false, "the scene has no folder")
            return
        }
        let direct = try? SocketAgentClient(socketPath: socket).send(.set(path: folder, display: nil, muted: true), timeout: 60)
        window.targetPopup.selectItem(withTag: -1)
        window.grid.select(itemID: scene.id)
        guard await click(window.applyButton, name) else { return }
        guard let direct, !direct.ok else {
            check(name, !isError, "the agent accepted the scene: \(messageText)")
            return
        }
        let expected = Text.agentRefusal(code: direct.code, words: direct.error, appending: Text.sceneBaseReason(model.base, code: direct.code))
        check(name, isError && messageText == expected, "code \(direct.code ?? "none"): \(messageText)")
    }

    /// What the self-test may record as asked to open (never opened): the four steam:// addresses
    /// of `SteamAddresses` (the console, the Steam page of a Workshop file, the owner's
    /// subscriptions and favourites), the System Settings pane of the sound permission.
    static func recordedOpenAllowed(_ address: URL) -> Bool {
        let text = address.absoluteString
        return SteamClientAddresses.isAllowed(text) || text == AppModel.audioSettingsAddress
    }

    // MARK: - The audio helper of the bundle

    /// `Contents/Helpers/Driftglass Audio.app`: its Info.plist (identifier, names, `LSUIElement`,
    /// the usage text), its one entitlement, the hardened runtime, and with the local signing
    /// identity (`DRIFTGLASS_SELFTEST_CERTIFICATE`, set by tools/build-app.sh) designated
    /// requirements of the helper and the app that name its certificate. Read from the files;
    /// the helper is never started. A run outside a bundle (a debug build) skips it.
    private func audioHelperStep() {
        let name = "the bundle's audio helper: Info.plist, its one entitlement, the hardened runtime, the designated requirements"
        let app = Bundle.main.bundleURL
        guard app.pathExtension == "app" else {
            skip(name, "not run from a bundle (\(app.path)); tools/build-app.sh --selftest runs it in the bundle")
            return
        }
        let helper = app.appendingPathComponent("Contents/Helpers/\(AudioHelperCheck.bundleName)", isDirectory: true)
        guard FileManager.default.fileExists(atPath: helper.path) else {
            // A bundle built without it says so in its build-info.txt (DRIFTGLASS_AUDIO_HELPER=auto
            // with an agent that has no driftglass-audio, or off).
            let info = (try? String(contentsOf: app.appendingPathComponent("Contents/Resources/build-info.txt"), encoding: .utf8)) ?? ""
            let note = info.split(whereSeparator: \.isNewline).first { $0.hasPrefix("audio helper") }.map(String.init)
            if let note, !note.hasSuffix(": bundled") {
                skip(name, note)
            } else {
                check(name, false, "Contents/Helpers/\(AudioHelperCheck.bundleName) is missing")
            }
            return
        }
        let plist = (NSDictionary(contentsOf: helper.appendingPathComponent("Contents/Info.plist")) as? [String: Any]) ?? [:]
        let certificate = ProcessInfo.processInfo.environment["DRIFTGLASS_SELFTEST_CERTIFICATE"].flatMap { $0.isEmpty ? nil : $0 }
        let helperSignature = AudioHelperCheck.signature(of: helper)
        let appSignature = AudioHelperCheck.signature(of: app)
        let problems = AudioHelperCheck.problems(info: plist, helper: helperSignature, app: appSignature, certificate: certificate)
        let detail = problems.isEmpty
            ? "\(AudioHelperCheck.identifier), entitlements \(helperSignature?.entitlements ?? []), runtime; helper: \(helperSignature?.designatedRequirement ?? "?"); app: \(appSignature?.designatedRequirement ?? "?")"
                + (certificate == nil ? " (no identity named: ad hoc or not known)" : "")
            : problems.joined(separator: "; ")
        check(name, problems.isEmpty, detail)
    }

    // MARK: - The run

    func run() async {
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.timeLimit) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.finished else { return }
                self.check("time limit", false, "the self-test did not end within \(Int(Self.timeLimit)) s")
                _ = try? jobManager.stop()
                self.delegate.exitStatus = 1
                NSApp.terminate(nil)
            }
        }
        try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        // 1.1.1 touch-up: the head of the details does not ask the stand-in Workshop for item pages
        // (the steps count its requests); the unit tests look at that. «≡» and «?» show nothing.
        model.fetchesInstalledItemPages = false
        window.settingsPanel.popsUp = false
        let paths = delegate.paths
        let label = jobManager.job.label
        print("self-test: run-time directory \(paths.supportDirectory.path), job label \(label), agent \(jobManager.job.program)")

        // What a click on "copy", "open the Steam console" or "open the instructions" would do is
        // recorded instead of done; questions are answered by the script.
        var copied: [String] = []
        var openedAddresses: [URL] = []
        var openedFiles: [URL] = []
        window.copyHandler = { text in
            copied.append(text)
            return true
        }
        window.openAddressHandler = { address in
            openedAddresses.append(address)
            return true
        }
        window.openFileHandler = { file in
            openedFiles.append(file)
            return true
        }
        var questions: [Confirmation] = []
        var answer = false
        window.confirm = { question, decide in
            questions.append(question)
            decide(answer)
        }
        var typed: String?
        var textQuestions: [TextQuestion] = []
        window.askText = { question, decide in
            textQuestions.append(question)
            decide(typed)
        }
        // The tab «Мастерская» gets a stub of the Workshop pages behind a scheme of its own: the
        // same hosts and paths, answered in this process. The real site is never asked.
        model.workshopSite = WorkshopSite(scheme: SelfTestWorkshopSite.scheme)
        window.workshopPanel.site = model.workshopSite
        window.workshopPanel.schemeHandler = workshopStub

        // 1.1.0: the steps of before draw the plain skin (their pictures and colours were made with
        // it); the steps of 1.1.0 switch the skins themselves.
        await model.perform(.setWindowSkin("plain")).value
        window.applyLook()

        if ProcessInfo.processInfo.environment[Self.onlyVariable] == "v110" {
            // Only the steps of 1.1.0 against the contract stand-in: no agent process, no launchd
            // job, nothing on the screen, no network, the helper of Steam never started.
            await oneOneZeroOnly(opened: { openedAddresses })
            await endRun()
            return
        }

        if ProcessInfo.processInfo.environment[Self.onlyVariable] == "v111" {
            // Only the steps of 1.1.1 against the contract stand-in: no agent process, no launchd
            // job, nothing on the screen, the row helper and the service scripted, Steam a stand-in.
            await oneOneOneOnly(opened: { openedAddresses })
            await endRun()
            return
        }

        if ProcessInfo.processInfo.environment[Self.onlyVariable] == "real-library" {
            check("only the look at the real library was asked for", true, "\(Self.onlyVariable)=real-library: no agent is started, no launchd job is made")
            await realLibraryLook()
            await endRun()
            return
        }

        if ProcessInfo.processInfo.environment[Self.onlyVariable] == "increment-6" {
            // Only the steps of increment 6 against the contract stand-in: no agent process, no
            // launchd job, nothing on the screen; the library holds the test items, one page and
            // one Workshop file made here.
            check("only the stand-in steps of increment 6 were asked for", true, "\(Self.onlyVariable)=increment-6: no agent is started, no launchd job is made")
            await model.start(startAgent: false)
            guard let content = findContent(), let testItems = findUp("content/test-items"), let agent = selfTestAgent else {
                check("test content for increment 6", false, "content/test-clips or content/test-items was not found, or the run has no stand-in")
                await endRun()
                return
            }
            let workshop = delegate.paths.supportDirectory.appendingPathComponent("selftest-workshop/9100", isDirectory: true)
            try? FileManager.default.createDirectory(at: workshop, withIntermediateDirectories: true)
            try? Data(#"{"type":"web","file":"index.html","title":"Selftest: страница Мастерской","workshopid":"9100","contentrating":"Everyone","tags":["Selftest"]}"#.utf8)
                .write(to: workshop.appendingPathComponent("project.json"))
            try? Data("<html><body>Selftest</body></html>".utf8).write(to: workshop.appendingPathComponent("index.html"))
            window.addURLs([content, testItems.appendingPathComponent("canvas-properties"), workshop])
            await settle()
            agent.setStandIn(true)
            await model.refresh(includeJob: false)
            await settle()
            guard let clip = entry(titled: "drift-2560x1664-30fps-h264") else {
                check("test items for increment 6", false, "\(model.items.count) items: \(model.items.map(\.title).joined(separator: ", "))")
                await endRun()
                return
            }
            await incrementSixFlows(agent: agent, clip: clip, page: entry(titled: "Driftglass canvas properties"), copied: { copied },
                                    opened: { openedAddresses }, answer: { answer = $0 }, type: { typed = $0 })
            agent.setStandIn(false)
            await endRun()
            return
        }

        if ProcessInfo.processInfo.environment[Self.onlyVariable] == "increment-7" {
            // Only the steps of increment 7 against the contract stand-in: no agent process, no
            // launchd job, nothing on the screen.
            check("only the stand-in steps of increment 7 were asked for", true, "\(Self.onlyVariable)=increment-7: no agent is started, no launchd job is made")
            await model.start(startAgent: false)
            guard let content = findContent(), let testItems = findUp("content/test-items"), let agent = selfTestAgent else {
                check("test content for increment 7", false, "content/test-clips or content/test-items was not found, or the run has no stand-in")
                await endRun()
                return
            }
            window.addURLs([content, testItems.appendingPathComponent("canvas-properties")])
            await settle()
            agent.setStandIn(true)
            await model.refresh(includeJob: false)
            await settle()
            guard let clip = entry(titled: "drift-2560x1664-30fps-h264") else {
                check("test items for increment 7", false, "\(model.items.count) items: \(model.items.map(\.title).joined(separator: ", "))")
                await endRun()
                return
            }
            await incrementSevenFlows(agent: agent, clip: clip, page: entry(titled: "Driftglass canvas properties"))
            agent.setStandIn(false)
            await endRun()
            return
        }

        if ProcessInfo.processInfo.environment[Self.onlyVariable] == "round-1" {
            // Only the steps of increment 11, round 1 (the skeleton and the tab «Мастерская» as a
            // grid) against the contract stand-in, a Workshop in memory and a Steam client that
            // exists only as files of the fake Steam tree: no agent process, no launchd job,
            // nothing on the screen, no network.
            await roundOneOnly(copied: { copied }, opened: { openedAddresses }, answer: { answer = $0 }, type: { typed = $0 })
            await endRun()
            return
        }

        if ProcessInfo.processInfo.environment[Self.onlyVariable] == "round-2" {
            // Only the steps of increment 11, round 2 (the window and the settings as Wallpaper
            // Engine) against the contract stand-in: no agent process, no launchd job, nothing on
            // the screen, no network.
            await roundTwoOnly(copied: { copied }, answer: { answer = $0 }, type: { typed = $0 })
            await endRun()
            return
        }

        if ProcessInfo.processInfo.environment[Self.onlyVariable] == "round-3" {
            // Only the steps of increment 11, round 3 (the rest of one to one) against the contract
            // stand-in: no agent process, no launchd job, nothing on the screen, no network.
            await roundThreeOnly(copied: { copied }, opened: { openedAddresses }, answer: { answer = $0 }, type: { typed = $0 })
            await endRun()
            return
        }

        if ProcessInfo.processInfo.environment[Self.onlyVariable] == "uninstall" {
            // Only «Удалить Driftglass…» (increment 8) against two throw-away worlds with the launchd
            // stand-in: no agent process, no launchd job, nothing on the screen, no Trash.
            check("only the removal steps were asked for", true, "\(Self.onlyVariable)=uninstall: no agent is started, no launchd job is made")
            await model.start(startAgent: false)
            await uninstallLook(realLaunchd: false)
            await endRun()
            return
        }

        if ProcessInfo.processInfo.environment[Self.onlyVariable] == "increment-9" {
            // Only «Перенести с Windows…», the batches and the Steam pages (increment 9) on a synthetic
            // copy written into the run-time directory, against the contract stand-in: no agent
            // process, no launchd job, nothing on the screen.
            check("only the steps of increment 9 were asked for", true, "\(Self.onlyVariable)=increment-9: no agent is started, no launchd job is made")
            await model.start(startAgent: false)
            await windowsLook(copied: { copied }, opened: { openedAddresses })
            await endRun()
            return
        }

        if ProcessInfo.processInfo.environment[Self.workshopVariable] == "live" {
            await model.start(startAgent: false)
            await workshopLiveLook(copied: { copied }, opened: { openedAddresses })
            await endRun()
            return
        }

        // 1. The launch record.
        let logText = delegate.log.tail()
        check("launch log written", logText.contains(Text.logLaunchMarker) && logText.contains("--selftest"),
              "launch.log holds the start record with the arguments")
        check("isolation", paths.isOverridden && label != JobLabel.real && label.hasPrefix(JobLabel.real + ".")
            && model.library.environment.libraryRoot.path.hasPrefix(paths.supportDirectory.path)
            && model.library.environment.steamRoot.path.hasPrefix(paths.supportDirectory.path),
              "label \(label); library and fake Steam tree inside the run-time directory")

        // 2. The window exists, is not on screen, and the application is not active.
        check("window built off screen", !window.window.isVisible && !NSApp.isActive,
              "visible \(window.window.isVisible), active \(NSApp.isActive)")

        // The audio helper the bundle carries (increment 6 contract, "Bundle").
        audioHelperStep()

        // 3. No agent, an empty library, no Steam folder: «Установлено» says where wallpapers come
        //    from, and the one banner says that the wallpapers are not running (increment 11).
        await model.start(startAgent: false)
        await steamLook()
        check("agent not running is shown", model.agent == .notRunning && model.agentLine == Text.agentNotRunning
            && !window.bannerRow.isHidden && window.bannerLabel.stringValue == Text.engineBanner(Text.engineNoAnswer) && window.startAgentButton.isEnabled,
              "\(model.agentLine); the banner: \(window.bannerLabel.stringValue)")
        check("an empty library opens on «Установлено» and says where wallpapers come from",
              model.libraryLoaded && model.totalCount == 0 && window.pane == .library && !window.emptyLabel.isHidden
                && window.emptyLabel.stringValue == Text.libraryEmpty && window.emptyLabel.stringValue.contains("«Мастерская»"),
              "\(model.totalCount) wallpapers, pane \(window.pane)")
        await showContent()
        check("Steam not found is said", model.steamChecked && !model.steam.steamFound
            && window.steamLabel.stringValue == Text.steamStatusLine(model.steam, checked: true)
            && window.steamLabel.stringValue.contains("Steam не найден") && window.steamLabel.stringValue.contains("базовые файлы Wallpaper Engine: нет"),
              window.steamLabel.stringValue)
        picture("empty-library-getting-content")

        // 4. The panel: buttons instead of text to retype.
        if await click(window.contentPanel.openConsoleButton, "open the Steam console") {
            check("open the Steam console", openedAddresses.map(\.absoluteString) == [SteamCommands.consoleAddress]
                && SteamCommands.consoleAddress == "steam://open/console" && messageText == Text.steamConsoleOpened,
                  "asked to open: \(openedAddresses.map(\.absoluteString)) (recorded, not opened)")
        }
        if await click(window.contentPanel.copyBaseButton, "copy the command for the base files") {
            check("copy the command for the base files", copied.last == "download_depot 431960 431961\n" && !isError, copied.last ?? "nothing")
        }
        if window.guide != nil {
            if await click(window.contentPanel.guideButton, "open the instructions") {
                check("open the instructions", openedFiles.count == 1 && openedFiles.first == window.guide,
                      openedFiles.first?.lastPathComponent ?? "nothing")
            }
        } else {
            check("open the instructions", !window.contentPanel.guideButton.isEnabled, "no instructions file beside this build; the button is disabled")
        }
        check("no list, no plan", !window.contentPanel.copyPlanButton.isEnabled && window.contentPanel.summaryLabel.stringValue == Text.wantedSummaryText(WantedSummary()),
              window.contentPanel.summaryLabel.stringValue)
        await showPane(.library)
        check("the empty grid says what to do", !window.emptyLabel.isHidden && window.emptyLabel.stringValue == Text.libraryEmpty, "")
        picture("empty-library-grid")

        // 5. Add a folder (the way a drop and the open panel do): everything is copied into the library.
        guard let content = findContent() else {
            check("test content", false, "content/test-clips was not found; name it with \(Self.contentVariable)")
            await endRun()
            return
        }
        let sourceBefore = SelfTestWorld.fingerprint(content)
        window.addURLs([content])
        await settle()
        let kinds = Dictionary(grouping: model.items, by: \.kind).mapValues(\.count)
        let itemsFolder = model.library.environment.libraryRoot.appendingPathComponent("items", isDirectory: true)
        check("add a folder imports it into the library",
              model.items.count == 5 && model.presentCount == 5 && kinds[.video] == 4 && kinds[.scene] == 1 && !isError
                && model.items.allSatisfy { $0.folderPath?.hasPrefix(itemsFolder.path + "/") == true },
              "\(model.items.count) items \(kinds.map { "\($0.key.rawValue)=\($0.value)" }.sorted()); \(messageText)")
        check("the source is left as it was", SelfTestWorld.fingerprint(content) == sourceBefore && !sourceBefore.isEmpty,
              "\(sourceBefore.count) entries compared by name, size and time")
        let videoItem = entry(titled: "Driftglass test item")
        let clipItem = entry(titled: "drift-2560x1664-30fps-h264")
        let sceneItem = entry(titled: "Driftglass test scene")
        guard let videoItem, let clipItem, let sceneItem, let clipFolder = clipItem.folderPath else {
            check("test items", false, "the test clips are missing in \(content.path)")
            await endRun()
            return
        }
        let generated = (try? Data(contentsOf: URL(fileURLWithPath: clipFolder).appendingPathComponent("project.json")))
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: String] }
        check("a bare video file becomes an item of its own", clipItem.origin == .local && clipItem.id.hasPrefix("local-")
            && generated == ["type": "video", "file": "drift-2560x1664-30fps-h264.mp4", "title": "drift-2560x1664-30fps-h264"]
            && FileManager.default.fileExists(atPath: clipFolder + "/drift-2560x1664-30fps-h264.mp4")
            && !FileManager.default.fileExists(atPath: content.appendingPathComponent("project.json").path),
              "generated project.json: \(generated ?? [:])")
        window.addURLs([content])
        await settle()
        check("add the same folder again", model.items.count == 5 && !isError && messageText.hasPrefix("Уже в библиотеке без изменений (5)"), messageText)
        let notWallpaper = output.appendingPathComponent("not-a-wallpaper.txt")
        try? Data("x".utf8).write(to: notWallpaper)
        window.addURLs([notWallpaper])
        await settle()
        check("add a file that is no wallpaper", model.items.count == 5 && isError && messageText.contains(Text.failure(.notAWallpaper)), messageText)
        var refusedItem: LibraryEntry?
        if let refused = makeRefusedItem() {
            window.addURLs([refused])
            await settle()
            refusedItem = model.items.first { $0.kind == .application }
            check("add an item folder", refusedItem != nil && model.items.count == 6 && !isError, messageText)
        } else {
            check("add an item folder", false, "the test item could not be written")
        }

        // 6. The free-space floor: refused in plain words with the numbers, and nothing is left behind.
        let floorClip = output.appendingPathComponent("floor-test.webm")
        try? FileManager.default.removeItem(at: floorClip)
        try? FileManager.default.copyItem(at: content.appendingPathComponent("small-vp8.webm"), to: floorClip)
        let folderCount = (try? FileManager.default.contentsOfDirectory(atPath: itemsFolder.path).count) ?? -1
        SelfTestWorld.space.free = (5 << 30) + 1000
        window.addURLs([floorClip])
        await settle()
        check("the free-space floor is said with its numbers",
              isError && model.items.count == 6 && messageText.contains("Не хватает места на диске") && messageText.contains("свободными должны остаться 5,00 ГБ")
                && messageText.contains("свободно 5,00 ГБ") && (try? FileManager.default.contentsOfDirectory(atPath: itemsFolder.path).count) == folderCount,
              messageText)
        picture("free-space-floor")
        SelfTestWorld.space.free = 100 << 30
        // The date an item was added has whole seconds; this one must be the newest.
        try? await Task.sleep(nanoseconds: 1_100_000_000)
        window.addURLs([floorClip])
        await settle()
        check("with room the same file is imported", model.items.count == 7 && !isError, messageText)
        picture("library")

        // 7. Search through the full-text index, filters, order.
        await search("drift 2560")
        check("search by words of the title", model.items.map(\.id) == [clipItem.id], "\(model.items.count) shown")
        picture("search")
        await search("такого-нет")
        check("search that finds nothing", model.items.isEmpty && !window.emptyLabel.isHidden && window.emptyLabel.stringValue == Text.filterFoundNothing,
              "\(model.items.count) shown")
        picture("search-nothing")
        await search("")
        check("search cleared", model.items.count == 7, "\(model.items.count) shown")
        await choose(window.kindPopup, index: 1)
        check("filter by kind: scenes", model.items.map(\.id) == [sceneItem.id] && model.presentCount == 7, "\(model.items.count) shown of \(model.presentCount)")
        await choose(window.kindPopup, index: 2)
        check("filter by kind: video", model.items.count == 5 && model.items.allSatisfy { $0.kind == .video }, "\(model.items.count) shown")
        await choose(window.kindPopup, index: 0)
        await choose(window.sortPopup, index: LibraryFilter.Sort.added.rawValue)
        check("order: newest first", model.items.first?.title == "floor-test", model.items.first?.title ?? "")
        await choose(window.sortPopup, index: LibraryFilter.Sort.title.rawValue)

        // 8. Favourites.
        check("the favourite switch needs a selection", !window.favouriteCheckbox.isEnabled)
        window.grid.select(itemIDs: [videoItem.id, clipItem.id])
        if await click(window.favouriteCheckbox, "mark as favourite") {
            check("mark as favourite", entry(videoItem.id)?.isFavourite == true && entry(clipItem.id)?.isFavourite == true
                && window.favouriteCheckbox.state == .on && messageText == Text.favouriteAdded(2, asked: 2), messageText)
        }
        if await click(window.favouritesOnlyCheckbox, "only favourites") {
            check("only favourites", Set(model.items.map(\.id)) == [videoItem.id, clipItem.id], "\(model.items.count) shown")
        }
        picture("favourites")
        window.grid.select(itemID: clipItem.id)
        if await click(window.favouriteCheckbox, "take the favourite mark away") {
            check("take the favourite mark away", model.items.map(\.id) == [videoItem.id], "\(model.items.count) shown")
        }
        _ = await click(window.favouritesOnlyCheckbox, "all again")
        check("all again", model.items.count == 7 && entry(videoItem.id)?.isFavourite == true && entry(clipItem.id)?.isFavourite == false, "\(model.items.count) shown")

        // 9. Playlists as places (1.1.1 touch-up, the owner's word): ticked wallpapers go into a
        // playlist and leave «Главная»; from a playlist into a second one they stay in both; taken
        // out they come back; a deleted playlist gives them back.
        window.setTicks([videoItem.id, sceneItem.id])
        await settle()
        check("ticked wallpapers show the row «Отмечено: 2» with «В плейлист»", !window.tickBar.isHidden
            && window.tickCountLabel.stringValue == Text.ticksCount(2) && window.removeFromPlaceButton.isHidden
            && window.toPlaylistButton.menu?.items.contains { $0.title == Text.ticksNewPlaylist } == true, window.tickCountLabel.stringValue)
        typed = "Море"
        runTickCommand(Text.ticksNewPlaylist)
        await settle()
        check("a new playlist with the ticked ones: they leave «Главная», the ticks go", Set(model.playlist(named: "Море")?.keys ?? []) == [videoItem.id, sceneItem.id]
            && model.filter.place == .main && model.items.count == 5 && !model.items.contains { $0.id == videoItem.id } && window.tickedKeys.isEmpty
            && window.tickBar.isHidden, "\(model.items.count) shown; \(messageText)")
        await choose(window.collectionPopup, index: window.placeIndex(.playlist("Море")))
        check("a playlist is a place of its own", model.filter.place == .playlist("Море") && Set(model.items.map(\.id)) == [videoItem.id, sceneItem.id],
              "\(model.items.count) shown")
        picture("playlist-place")
        typed = "Океан"
        window.renamePlaylist("Море")
        await settle()
        check("a renamed playlist stays the place", model.filter.place == .playlist("Океан") && model.items.count == 2 && model.playlist(named: "Океан") != nil,
              messageText)
        window.setTicks([videoItem.id])
        typed = "Ночь"
        runTickCommand(Text.ticksNewPlaylist)
        await settle()
        check("one wallpaper in two playlists: sent from a playlist it stays there", model.playlist(named: "Ночь")?.keys == [videoItem.id]
            && model.playlist(named: "Океан")?.keys.contains(videoItem.id) == true && model.filter.place == .playlist("Океан") && model.items.count == 2, messageText)
        window.setTicks([sceneItem.id])
        await settle()
        check("in a playlist the row offers «Убрать из «Океан»»", !window.removeFromPlaceButton.isHidden && window.removeFromPlaceButton.title == Text.ticksRemoveFrom("Океан"), "")
        _ = await click(window.removeFromPlaceButton, "«Убрать из «Океан»»")
        check("«Убрать из» takes it out of the playlist shown", model.playlist(named: "Океан")?.keys == [videoItem.id] && model.items.map(\.id) == [videoItem.id], messageText)
        await choose(window.collectionPopup, index: window.placeIndex(.main))
        check("«Главная» shows what is in no playlist", model.filter.place == .main && model.items.count == 6 && model.items.contains { $0.id == sceneItem.id }
            && !model.items.contains { $0.id == videoItem.id }, "\(model.items.count) shown")
        await choose(window.collectionPopup, index: window.placeIndex(.all))
        check("«Все обои» shows every one", model.filter.place == .all && model.items.count == 7, "\(model.items.count) shown")
        await choose(window.collectionPopup, index: window.placeIndex(.playlist("Океан")))
        answer = false
        window.deletePlaylist("Океан")
        await settle()
        check("deleting a playlist asks first", questions.last?.title == Text.confirmDeletePlaylistTitle("Океан") && model.playlist(named: "Океан") != nil, "declined")
        answer = true
        window.deletePlaylist("Океан")
        await settle()
        window.deletePlaylist("Ночь")
        await settle()
        check("a deleted playlist's place goes back to «Главная», its wallpapers with it", model.playlist(named: "Океан") == nil && model.playlist(named: "Ночь") == nil
            && model.filter.place == .main && model.items.count == 7, "\(model.items.count) shown; \(messageText)")
        // The steps after this one make playlists of their own and then pick their wallpapers in the
        // grid: they look at «Все обои», where a wallpaper in a playlist is shown too.
        await choose(window.collectionPopup, index: window.placeIndex(.all))
        check("«Все обои» stays the place while other filters change", model.filter.place == .all && model.items.count == 7, "\(model.items.count) shown")

        // 10. Apply while no agent runs: an error, not a pretend success.
        window.grid.select(itemIDs: [])
        check("apply is disabled without a selection", !window.applyButton.isEnabled)
        window.grid.select(itemID: videoItem.id)
        if await click(window.applyButton, "apply without an agent") {
            check("apply without an agent", isError && messageText == Text.agentNotRunningError, messageText)
        }
        picture("apply-without-agent")

        // 11. Start the agent: a launchd job with the test label.
        if await click(window.startAgentButton, "start agent") {
            let job = jobManager.loaded()
            check("start agent", model.snapshot != nil && job?.isRunning == true && job.map(jobManager.pointsAtCurrentAgent) == true && !isError,
                  "\(messageText) job pid \(job?.pid ?? 0), agent pid \(model.snapshot?.pid ?? 0), loaded from \(job?.path ?? "?"); capabilities \(model.snapshot?.capabilities ?? [])")
            check("the agent is not a child of the application",
                  job?.pid != nil && job?.pid == model.snapshot?.pid && ProcessInspector.parent(of: job?.pid ?? 0) == 1,
                  "parent of the agent: pid \(ProcessInspector.parent(of: job?.pid ?? 0) ?? -1)")
            // The restart rule is in the job exactly when the agent lists `restart-safe`.
            let safe = model.snapshot?.can("restart-safe") == true
            let description = (try? Data(contentsOf: paths.jobDescription(label: label))).flatMap {
                try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any]
            }
            let written = (description?["KeepAlive"] as? [String: Any])?["SuccessfulExit"] as? Bool == false
            check("the launchd job has the restart rule only for an agent that lists restart-safe",
                  job?.restartsOnFailure == safe && written == safe && model.agentLine.contains(Text.agentRestartRule) == safe,
                  "agent lists restart-safe: \(safe); KeepAlive in the description: \(written); launchd reports the rule: \(job?.restartsOnFailure ?? false); \(model.agentLine)")
            // The job of a self-test run, and only of one, hands the agent the hook that keeps
            // its windows below the desktop picture.
            let handed = description?["EnvironmentVariables"] as? [String: String]
            check("the launchd job of the self-test hands the agent the hidden-window hook",
                  handed == [AgentJobDescription.hiddenWindowVariable: "1"] && jobManager.job.environment == handed
                    && AgentJobDescription.make(paths: paths, agentPath: jobManager.job.program, label: label).environment.isEmpty,
                  "EnvironmentVariables of the job description: \(handed ?? [:]); a job that is not made for a self-test carries none")
            checkHidden("first start")
        }
        guard let display = model.displays.first else {
            check("displays", false, "the agent reports no display; \(messageText)")
            picture("no-displays")
            await endRun()
            return
        }
        check("displays", !window.displayRows.isEmpty, "\(model.displays.count) display(s): \(DisplayPresentation.name(display))")
        picture("agent-running")

        // 12. Apply to all displays with the button; the agent is given the folder inside the library.
        window.targetPopup.selectItem(withTag: -1)
        window.grid.select(itemID: videoItem.id)
        if await click(window.applyButton, "apply to all displays") {
            let shown = model.displays.first?.wallpaper
            check("apply to all displays", !isError && shown?.title == "Driftglass test item" && shown?.kind == "video" && shown?.source == videoItem.folderPath,
                  "\(messageText) | \(model.displays.first.map(DisplayPresentation.stateLine) ?? "")")
            checkWindowsBelowTheDesktop("the window of the test wallpaper sits below the desktop picture, where it is not seen")
        }
        picture("applied")

        // 13. Apply to one display by double-click (the handler a double-click calls).
        window.targetPopup.selectItem(withTag: Int(display.id))
        if window.targetDisplay == display.id {
            window.grid.select(itemID: clipItem.id)
            window.grid.onActivate?(clipItem)
            await settle()
            check("apply to one display by double-click", !isError && model.displays.first?.wallpaper?.title == "drift-2560x1664-30fps-h264", messageText)
        } else {
            check("apply to one display by double-click", false, "the display is not in the pop-up")
        }
        // Both were written into the history: "recently used" puts the last one first.
        await choose(window.sortPopup, index: LibraryFilter.Sort.recent.rawValue)
        check("applied wallpapers are in the history", Array(model.items.prefix(2).map(\.id)) == [clipItem.id, videoItem.id],
              model.items.prefix(3).map(\.title).joined(separator: ", "))
        await choose(window.sortPopup, index: LibraryFilter.Sort.title.rawValue)

        // 14 to 16. Pause, resume, sound.
        if let row = window.displayRows.first {
            if await click(row.pauseButton, "pause") {
                check("pause", model.displays.first?.isPausedByUser == true && model.displays.first?.playing == false,
                      model.displays.first.map(DisplayPresentation.stateLine) ?? "")
            }
            picture("paused")
            if await click(row.resumeButton, "resume") {
                check("resume", model.displays.first?.isPausedByUser == false,
                      model.displays.first.map(DisplayPresentation.stateLine) ?? "")
            }
            if await click(row.soundCheckbox, "sound on") {
                check("sound on", model.displays.first?.wallpaper?.muted == false && !isError,
                      "\(messageText) (\(model.snapshot?.can("mute") == true ? "mute request" : "set again"))")
            }
            picture("sound-on")
            if await click(row.soundCheckbox, "sound off") {
                check("sound off", model.displays.first?.wallpaper?.muted == true && !isError, messageText)
            }
        } else {
            check("display row", false, "no row for the display")
        }

        // 17. A program for Windows (increment 5): marked in the grid, «Применить» disabled with
        // the reason instead of a failure after the click, and the wallpaper before it stays.
        // What the agent itself says to such an item is asked directly and put into words.
        if let refusedItem, let folder = refusedItem.folderPath {
            window.targetPopup.selectItem(withTag: -1)
            window.grid.select(itemID: refusedItem.id)
            await settle()
            let reason = Text.kindNotPlayable(refusedItem.kind, title: refusedItem.title) ?? ""
            let sentBefore = selfTestAgent?.forwardedRequests.count ?? 0
            check("a Windows program cannot be applied: the button is disabled with the reason",
                  !window.applyButton.isEnabled && !reason.isEmpty && window.applyButton.toolTip == reason
                    && !window.applyReasonLabel.isHidden && window.applyReasonLabel.stringValue == reason
                    && window.settingsPanel.stateLabel.stringValue == Text.windowsProgramNote && window.settingsPanel.rows.isEmpty,
                  window.applyReasonLabel.stringValue)
            // A double-click takes the way of the button: the reason, and no request to the agent.
            window.activate(refusedItem)
            await settle()
            check("a double-click on a Windows program answers with the reason and asks no agent",
                  isError && messageText == reason && (selfTestAgent?.forwardedRequests.count ?? 0) == sentBefore
                    && model.displays.first?.wallpaper?.title == "drift-2560x1664-30fps-h264", messageText)
            let direct = try? SocketAgentClient(socketPath: paths.socket.path).send(.set(path: folder, display: nil, muted: true), timeout: 30)
            let own = direct?.error ?? ""
            // A failure code this version knows is answered in Russian, the agent's words follow as the detail.
            if model.snapshot?.can("error-codes") == true {
                let meaning = direct?.code.flatMap(Text.agentCodeMeaning)
                check("a refusal with a known code is answered in Russian", direct?.ok == false && direct?.code == "unsupported-kind" && meaning != nil
                    && Text.agentRefusal(code: direct?.code, words: own) == (meaning ?? "") + " Подробности: " + DisplayText.clean(own, limit: 400),
                      "code \(direct?.code ?? "none"): \(Text.agentRefusal(code: direct?.code, words: own))")
            } else {
                skip("a refusal with a known code is answered in Russian", "this agent does not list the capability error-codes; its words are shown alone")
            }
            picture("refused-kind")
        }
        // 18. A scene while the library has no base files: the missing base is named next to the
        // agent's words (as the reason when the agent's own code says `assets-missing`).
        await applyRefusedScene(sceneItem, name: "a refused scene: the agent's words and the missing base files", socket: paths.socket.path)
        check("the base files are missing at this point", model.base == .missing && Text.sceneBaseReason(.missing, code: "assets-missing") == nil
            && Text.agentCodeMeaning("assets-missing")?.contains("нет базовых файлов Wallpaper Engine") == true,
              "the agent's code assets-missing is answered by its own meaning; nothing is added twice")
        picture("scene-without-base")

        await settingsFlows(videoItem: videoItem, clipItem: clipItem)
        await steamFlows(clip: URL(fileURLWithPath: videoItem.folderPath ?? "").appendingPathComponent("loop.mp4"), sceneItem: sceneItem)
        await sceneFlow()
        await wantedFlows(copied: { copied })
        await removalFlows(refusedItem: refusedItem)
        await reviewFlows(content: content)
        // Increment 4. The library side of playlists needs no agent; the rest runs against the
        // bundled agent as far as it lists the capabilities, and then against the stand-in of
        // the contract.
        let playlistName = await playlistLibraryFlows(first: clipItem, second: videoItem, third: sceneItem)
        // A third wallpaper every agent can show, for the playlist that is edited while it plays.
        let page = entry(titled: "Driftglass canvas properties")
        await incrementFourFlows(clip: clipItem, video: videoItem, page: page, playlist: playlistName)
        await bundledEnginesFlow(clip: clipItem)
        await incrementSevenBundled()
        await standInFlows(clip: clipItem, video: videoItem, page: page, playlist: playlistName, copied: { copied }, opened: { openedAddresses },
                           answer: { answer = $0 }, type: { typed = $0 })
        if let playlistName {
            model.perform(.deletePlaylist(playlistName))
            await settle()
        }
        // The second app stage of increment 4: previews, and the tab «Мастерская».
        await previewFlows(clip: clipItem)
        await workshopFlows(copied: { copied }, opened: { openedAddresses })
        await restartFlow(clipItem: clipItem)
        // Increment 9: «Перенести с Windows…», the batches, the Steam pages (against the stand-in).
        await windowsLook(copied: { copied }, opened: { openedAddresses })
        await model.refresh(includeJob: false)
        await settle()

        // Stop the wallpaper.
        window.targetPopup.selectItem(withTag: -1)
        window.grid.select(itemID: clipItem.id)
        _ = await click(window.applyButton, "apply before stop")
        if let row = window.displayRows.first, await click(row.stopButton, "stop") {
            check("stop", model.displays.first?.wallpaper == nil && !isError,
                  model.displays.first.map(DisplayPresentation.stateLine) ?? "")
        }
        picture("stopped")

        // Start at login: on writes the copy of the job description, off removes it.
        let loginFile = paths.loginJobDescription(label: label)
        if await click(window.loginCheckbox, "start at login on") {
            let written = (try? Data(contentsOf: loginFile)).flatMap {
                try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any]
            }
            check("start at login on", model.loginItemEnabled && written?["Label"] as? String == label
                && (written?["ProgramArguments"] as? [String])?.first == jobManager.job.program, loginFile.path)
        }
        // Stop the agent; start it again while the copy exists (launchd is then given the copy,
        // as at login); switch "start at login" off, which must leave nothing that refers to it.
        if await click(window.stopAgentButton, "stop agent") {
            check("stop agent", model.agent == .notRunning && jobManager.loaded() == nil && !isError, messageText)
        }
        picture("agent-stopped")
        func samePath(_ left: String?, _ right: URL) -> Bool {
            guard let left else { return false }
            return URL(fileURLWithPath: left).resolvingSymlinksInPath().path == right.resolvingSymlinksInPath().path
        }
        if await click(window.startAgentButton, "start agent from the start-at-login copy") {
            let job = jobManager.loaded()
            check("start agent from the start-at-login copy", model.snapshot != nil && samePath(job?.path, loginFile),
                  "loaded from \(job?.path ?? "nothing")")
            checkHidden("started from the start-at-login copy")
        }
        if await click(window.loginCheckbox, "start at login off") {
            let job = jobManager.loaded()
            check("start at login off", !model.loginItemEnabled && !FileManager.default.fileExists(atPath: loginFile.path)
                && samePath(job?.path, paths.jobDescription(label: label)) && model.snapshot != nil,
                  "\(messageText); job now loaded from \(job?.path ?? "nothing"); the agent answers: \(model.snapshot != nil)")
            checkHidden("loaded again from the application's folder")
        }
        if await click(window.stopAgentButton, "stop agent again") {
            check("stop agent again", model.agent == .notRunning && jobManager.loaded() == nil, messageText)
        }

        // «Удалить Driftglass…» (increment 8): a throw-away world with a real launchd job of its own
        // label that runs the bundled agent, and one with the launchd stand-in.
        await uninstallLook(realLaunchd: true)

        // A loaded job that points at another program is replaced.
        let foreign = paths.supportDirectory.appendingPathComponent("foreign-job.plist")
        let foreignJob: [String: Any] = ["Label": label, "ProgramArguments": ["/bin/sleep", "120"], "RunAtLoad": true]
        try? PropertyListSerialization.data(fromPropertyList: foreignJob, format: .xml, options: 0).write(to: foreign)
        let bootstrapped = launchctl(["bootstrap", jobManager.domain, foreign.path])
        let before = jobManager.loaded()
        if bootstrapped.status == 0, before?.arguments.first == "/bin/sleep" {
            model.perform(.refresh)
            await settle()
            if await click(window.startAgentButton, "replace a job that points elsewhere") {
                let job = jobManager.loaded()
                check("replace a job that points elsewhere", model.snapshot != nil && job.map(jobManager.pointsAtCurrentAgent) == true
                    && messageText == Text.agentReloaded("/bin/sleep"), messageText)
                checkHidden("after a job that pointed elsewhere was replaced")
            }
        } else {
            check("replace a job that points elsewhere", false, "could not load the stand-in job: \(bootstrapped.output)")
        }

        // Launch diagnostics.
        delegate.showDiagnostics(nil)
        if let diagnostics = delegate.diagnostics {
            check("launch diagnostics window", !diagnostics.window.isVisible && diagnostics.text.contains(Text.logLaunchMarker),
                  "\(diagnostics.text.split(separator: "\n").count) lines")
            if let view = diagnostics.window.contentView { picture("launch-diagnostics", view: view) }
        } else {
            check("launch diagnostics window", false, "not built")
        }

        // A second start with the same folder finds the lock held, tells this instance to
        // show its window and ends (here with status 1, because it was asked for a self-test).
        let second = Process()
        second.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
        second.arguments = ["--selftest", output.appendingPathComponent("second-start").path]
        var secondEnvironment = ProcessInfo.processInfo.environment
        secondEnvironment[AppPaths.runtimeVariable] = paths.supportDirectory.path
        second.environment = secondEnvironment
        second.standardOutput = FileHandle.nullDevice
        second.standardError = FileHandle.nullDevice
        do {
            try second.run()
            let secondPID = second.processIdentifier
            for _ in 0..<200 where second.isRunning {
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
            if second.isRunning { second.terminate() }
            let expected = Text.logSecondStart(Int(secondPID))
            for _ in 0..<60 where !delegate.log.tail().contains(expected) {
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
            let text = delegate.log.tail()
            check("a second start hands over to the running application",
                  !second.isRunning && second.terminationStatus == 1 && text.contains(expected)
                    && text.contains(Text.logHandOver(getpid())) && !window.window.isVisible,
                  "second process \(secondPID) ended with status \(second.isRunning ? -1 : second.terminationStatus)")
        } catch {
            check("a second start hands over to the running application", false, "\(error)")
        }

        // A quit Apple event is recorded with its sender (refused once, to go on).
        delegate.terminationInterceptor = { [weak self] source in
            self?.interceptedQuit = source
            return false
        }
        let quit = NSAppleEventDescriptor(eventClass: 0x6165_7674, eventID: 0x7175_6974,
                                          targetDescriptor: NSAppleEventDescriptor(processIdentifier: getpid()),
                                          returnID: -1, transactionID: 0)
        var sendError = ""
        do {
            _ = try quit.sendEvent(options: [.noReply], timeout: 5)
        } catch {
            sendError = "\(error)"
        }
        for _ in 0..<60 where interceptedQuit == nil {
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        delegate.terminationInterceptor = nil
        check("quit Apple event recorded", interceptedQuit == Text.logQuitAppleEvent(sender: getpid(), path: interceptedPath()),
              interceptedQuit ?? "no quit request arrived \(sendError)")

        // The window with the real library (increment 5): skipped with one line where the
        // owner's content is not there.
        await realLibraryLook()

        // Recorded, never done: the Steam console of the first steps and, since increment 6, the
        // Steam page of a Workshop file («Отписаться в Steam…») and the System Settings pane.
        check("nothing reached the clipboard, Steam or the network",
              openedAddresses.first?.absoluteString == SteamCommands.consoleAddress && openedAddresses.allSatisfy { Self.recordedOpenAllowed($0) }
                && SelfTestWeb.requests.allSatisfy { $0.hasPrefix("POST /ISteamRemoteStorage/") || $0.hasPrefix("GET /ugc/") },
              "\(copied.count) copies and \(openedAddresses.count + openedFiles.count) opens recorded (\(openedAddresses.map(\.absoluteString).joined(separator: ", "))); \(SelfTestWeb.requests.count) Web API requests answered from canned replies")
        await endRun()
    }

    // MARK: - «Удалить Driftglass…»

    /// The removal against throw-away worlds (SelfTestUninstall.swift). `realLaunchd`: the first
    /// world gets a real job that runs the agent this self-test runs, when that program exists.
    private func uninstallLook(realLaunchd: Bool) async {
        let look = UninstallCheck(delegate: delegate, window: window, output: output,
                                  check: { [weak self] name, ok, detail in self?.check(name, ok, detail) },
                                  skip: { [weak self] name, why in self?.skip(name, why) },
                                  recordPicture: { [weak self] file in self?.pictures.append(file) })
        let agent = realLaunchd && FileManager.default.isExecutableFile(atPath: jobManager.job.program) ? jobManager.job.program : nil
        await look.run(realLaunchd: realLaunchd, agentProgram: agent)
    }

    // MARK: - «Перенести с Windows…» (increment 9)

    /// SelfTestWindows.swift: the sheet on a synthetic copy, the batches, the Steam pages.
    private func windowsLook(copied: @escaping () -> [String], opened: @escaping () -> [URL]) async {
        let look = WindowsTransferCheck(delegate: delegate, window: window, output: output,
                                        check: { [weak self] name, ok, detail in self?.check(name, ok, detail) },
                                        recordPicture: { [weak self] file in self?.pictures.append(file) },
                                        copied: copied, opened: opened)
        await look.run()
    }

    // MARK: - The real library

    /// Every tab and panel with the 20 real wallpapers, on a throw-away copy (SelfTestRealLibrary.swift).
    private func realLibraryLook() async {
        let look = RealLibraryLook(paths: delegate.paths, output: output,
                                   check: { [weak self] name, ok, detail in self?.check(name, ok, detail) },
                                   skip: { [weak self] name, why in self?.skip(name, why) },
                                   recordPicture: { [weak self] file in self?.pictures.append(file) })
        await look.run()
    }

    // MARK: - Settings of one wallpaper

    /// The settings panel: built from what a wallpaper declares, changes applied at once and saved,
    /// reset, the sound of a wallpaper, and the network switch of a web wallpaper.
    private func settingsFlows(videoItem: LibraryEntry, clipItem: LibraryEntry) async {
        let panel = settings
        await showPane(.library)
        // Nothing chosen, then a video: no properties and no network switch, and that is said.
        window.grid.select(itemIDs: [])
        await settle()
        check("the settings panel says what to do without a selection", panel.shownItemID == nil && panel.stateLabel.stringValue == Text.settingsNoSelection
            && panel.rows.isEmpty && panel.soundRow.isHidden, panel.stateLabel.stringValue)
        await chooseForSettings(clipItem.id)
        check("a video has a sound switch, no properties and no network switch",
              panel.shownItemID == clipItem.id && panel.rows.isEmpty && !panel.soundRow.isHidden && panel.networkCheckbox.isHidden
                && panel.noteLabel.stringValue == Text.propertiesNone && !panel.resetButton.isEnabled, panel.noteLabel.stringValue)

        guard let items = findUp("content/test-items") else {
            check("test wallpapers with properties", false, "content/test-items was not found beside this build")
            return
        }
        window.addURLs([items.appendingPathComponent("canvas-properties"), items.appendingPathComponent("network-routes")])
        await settle()
        guard let canvas = entry(titled: "Driftglass canvas properties"), let routes = entry(titled: "Driftglass network routes") else {
            check("test wallpapers with properties", false, "the two web test wallpapers were not imported: \(messageText)")
            return
        }

        // 1. Not on a display: the panel is built from the item itself (WEKit), every kind of property.
        await chooseForSettings(canvas.id)
        let view = model.settingsView
        let kinds = view?.properties.map { "\($0.name)=\($0.control)" } ?? []
        check("the panel is built from the declared properties of a wallpaper that is not showing",
              // «Цветовая схема» heads «Свойства» on a row of its own since increment 6.
              view?.fromAgent == false && view?.isShowing == false && panel.schemeRow?.name == "schemecolor" && panel.rows.map(\.name)
                == ["dotcolor", "speed", "count", "trails", "shape", "quality", "caption", "followpointer", "details", "backdrop"]
                && panel.stateLabel.stringValue == Text.settingsNotShowing && !panel.networkCheckbox.isHidden && panel.networkCheckbox.state == .off,
              "\(panel.rows.count) rows; \(panel.stateLabel.stringValue)")
        let speed = panel.row(named: "speed"), count = panel.row(named: "count")
        check("a control for every kind: sliders with their range, switches, colours, lists, text",
              speed?.slider?.minValue == 0 && speed?.slider?.maxValue == 10 && speed?.slider?.doubleValue == 2
                && view?.properties.first { $0.name == "speed" }?.control == .slider(min: 0, max: 10, whole: false)
                && view?.properties.first { $0.name == "count" }?.control == .slider(min: 1, max: 400, whole: true) && count?.slider?.doubleValue == 60
                && panel.row(named: "trails")?.checkbox?.state == .on && panel.row(named: "schemecolor")?.colourWell != nil
                && panel.row(named: "shape")?.popup?.itemTitles == ["Circle", "Square", "Triangle"] && panel.row(named: "shape")?.popup?.indexOfSelectedItem == 0
                && panel.row(named: "quality")?.popup?.titleOfSelectedItem == "Normal" && panel.row(named: "caption")?.field?.stringValue == "Driftglass",
              kinds.joined(separator: ", "))
        // Round 3 of increment 11: with the agent's `web-user-files` a web wallpaper's file
        // property is chosen with «Выбрать…» / «Очистить» and its line says what is chosen.
        let backdropLine = view?.offersFileProperties == true ? Text.filePropertyValue(nil) : Text.propertyNotEditable(type: "file")
        check("a kind that cannot be edited yet is shown as such, not hidden",
              view?.properties.first { $0.name == "backdrop" }?.control == .notEditable && panel.row(named: "backdrop")?.valueLabel.stringValue == backdropLine
                && view?.properties.first { $0.name == "details" }?.control == .heading && view?.properties.first { $0.name == "details" }?.label == "Display",
              panel.row(named: "backdrop")?.valueLabel.stringValue ?? "no row")
        picture("settings-declared")

        // 2. A change while it is not showing is saved, and comes back when the wallpaper is applied.
        speed?.slider?.doubleValue = 4
        if await act(speed?.slider) {
            let kept = await saved(canvas.id)
            check("a change of a wallpaper that is not showing is saved", kept?.properties == ["speed": .number(4)] && !isError
                && messageText == Text.propertyApplied("Speed", "4", displays: 0), messageText)
        } else {
            check("a change of a wallpaper that is not showing is saved", false, "the slider of speed is missing or disabled")
        }
        window.targetPopup.selectItem(withTag: -1)
        if await click(window.applyButton, "apply a wallpaper with saved settings") {
            await chooseForSettings(canvas.id)
            check("saved values come back when the wallpaper is applied", !isError && model.displays.first?.wallpaper?.source == canvas.folderPath
                && shownValue("speed") == .number(4) && shownSource("speed") == "override" && model.settingsView?.fromAgent == true
                && panel.stateLabel.stringValue.hasPrefix("Показываются:") && panel.row(named: "speed")?.slider?.doubleValue == 4,
                  "\(messageText) | speed \(shownValue("speed")?.plainText ?? "?") (\(shownSource("speed") ?? "?")); \(panel.stateLabel.stringValue)")
        }

        // 3. Changes apply at once to the display that shows it (`set-properties`) and are saved.
        guard model.snapshot?.canSetProperties == true, model.displays.first?.wallpaper?.source == canvas.folderPath else {
            skip("live changes of properties", "the web test wallpaper is not showing or this agent has no set-properties: \(messageText)")
            return
        }
        let position = model.displays.first?.wallpaper.map { _ in model.snapshot?.uptimeSeconds ?? 0 } ?? 0
        panel.row(named: "shape")?.popup?.selectItem(at: 1)
        _ = await act(panel.row(named: "shape")?.popup)
        check("a list of options", shownValue("shape") == .string("square") && messageText == Text.propertyApplied("Shape", "Square", displays: 1), messageText)
        panel.row(named: "quality")?.popup?.selectItem(at: 2)
        _ = await act(panel.row(named: "quality")?.popup)
        check("a list whose options are numbers keeps the number", shownValue("quality") == .number(3), shownValue("quality")?.plainText ?? "?")
        panel.row(named: "count")?.slider?.doubleValue = 120.4
        _ = await act(panel.row(named: "count")?.slider)
        check("a slider of whole numbers sends a whole number", shownValue("count") == .number(120) && panel.row(named: "count")?.valueLabel.stringValue == "120"
            && !isError, "\(messageText) | count \(shownValue("count")?.plainText ?? "?")")
        panel.row(named: "speed")?.slider?.doubleValue = 7.25
        _ = await act(panel.row(named: "speed")?.slider)
        check("a slider of fractions", shownValue("speed") == .number(7.25) && !isError, shownValue("speed")?.plainText ?? "?")
        if let box = panel.row(named: "trails")?.checkbox, await click(box, "a switch") {
            check("a switch", shownValue("trails") == .bool(false) && messageText == Text.propertyApplied("Trails", "нет", displays: 1), messageText)
        }
        panel.row(named: "caption")?.field?.stringValue = "привет, стол"
        _ = await act(panel.row(named: "caption")?.field)
        check("a text", shownValue("caption") == .string("привет, стол") && !isError, shownValue("caption")?.plainText ?? "?")
        if let row = panel.row(named: "dotcolor"), let well = row.colourWell {
            well.color = NSColor(srgbRed: 1, green: 0.4, blue: 0.1, alpha: 1)
            _ = well.sendAction(well.action, to: well.target)
            row.flushColour()
            await settle()
            check("a colour", shownValue("dotcolor") == .string("1 0.4 0.1") && row.valueLabel.stringValue == "1 0.4 0.1" && !isError,
                  "\(messageText) | dotcolor \(shownValue("dotcolor")?.plainText ?? "?")")
        } else {
            check("a colour", false, "no colour well for dotcolor")
        }
        let kept = await saved(canvas.id)
        check("every change is saved for the wallpaper",
              kept?.properties == ["speed": .number(7.25), "shape": .string("square"), "quality": .number(3), "count": .number(120), "trails": .bool(false),
                                   "caption": .string("привет, стол"), "dotcolor": .string("1 0.4 0.1")]
                && model.displays.first?.wallpaper?.source == canvas.folderPath && (model.snapshot?.uptimeSeconds ?? 0) >= position,
              "\(kept?.properties.count ?? 0) values saved; the wallpaper was not set again")
        picture("settings-changed")
        // The whole panel at its full height: the scroll view shows only the upper part of it.
        settings.document.layoutSubtreeIfNeeded()
        picture("settings-whole-panel", view: settings.document)

        // 4. "Сбросить": back to the declared defaults, here and on the display.
        if await click(panel.resetButton, "reset the properties") {
            let after = await saved(canvas.id)
            let sources = Set(model.displays.first?.wallpaper?.properties.map(\.source) ?? [])
            check("reset returns to the declared defaults", after?.properties.isEmpty == true && sources == ["default"] && shownValue("speed") == .number(2)
                && shownValue("shape") == .string("circle") && panel.row(named: "speed")?.slider?.doubleValue == 2 && !panel.resetButton.isEnabled
                && messageText == Text.propertiesAndOptionsReset(displays: 1), "\(messageText) | sources \(sources.sorted())")
        }

        // 5. The sound belongs to the wallpaper: saved with it, silent for another one, back with this one.
        if await click(panel.soundCheckbox, "sound of a wallpaper") {
            let withSound = await saved(canvas.id)
            check("the sound of a wallpaper is switched and saved", model.displays.first?.wallpaper?.muted == false && withSound?.soundOn == true && !isError,
                  "\(messageText) (\(model.snapshot?.can("mute") == true ? "mute request" : "set again"))")
        }
        window.grid.select(itemID: videoItem.id)
        _ = await click(window.applyButton, "apply another wallpaper")
        let silent = model.displays.first?.wallpaper?.muted
        window.grid.select(itemID: canvas.id)
        _ = await click(window.applyButton, "apply the wallpaper with sound again")
        check("the sound comes back with its wallpaper and not with another", silent == true && model.displays.first?.wallpaper?.muted == false
            && model.displays.first?.wallpaper?.source == canvas.folderPath, "another wallpaper muted: \(silent.map(String.init) ?? "?")")
        await chooseForSettings(canvas.id)
        _ = await click(panel.soundCheckbox, "sound of a wallpaper off")

        // 6. The network switch of a web wallpaper: off by default, the hosts it tried, saved.
        await chooseForSettings(routes.id)
        check("the network switch is off by default", panel.networkCheckbox.state == .off && !panel.networkCheckbox.isHidden
            && panel.networkLabel.stringValue == Text.networkHostsUnknown, panel.networkLabel.stringValue)
        if await click(window.applyButton, "apply a web wallpaper that reaches for the network") {
            // The page tries its routes after it has loaded; the agent counts what it stopped.
            for _ in 0..<60 where (model.displays.first?.wallpaper?.network?.attempts ?? 0) == 0 {
                try? await Task.sleep(nanoseconds: 250_000_000)
                await model.refresh(includeJob: false)
            }
            await settle()
            let network = model.displays.first?.wallpaper?.network
            check("the hosts a wallpaper tried to reach are listed as the agent reports them",
                  network?.allowed == false && (network?.attempts ?? 0) > 0 && network?.triedHosts.contains { $0.host == "127.0.0.1" } == true
                    && panel.networkLabel.stringValue == Text.networkLine(network, showing: true) && panel.networkLabel.stringValue.contains("127.0.0.1"),
                  panel.networkLabel.stringValue)
            picture("settings-network-hosts")
            if await click(panel.networkCheckbox, "allow the outside network") {
                let allowed = await saved(routes.id)
                check("the network switch is carried out and saved", model.displays.first?.wallpaper?.allowNetwork == true && allowed?.networkAllowed == true
                    && messageText == Text.networkChanged(true, displays: 1) && panel.networkLabel.stringValue == Text.networkAllowedNote, messageText)
            }
            window.grid.select(itemID: videoItem.id)
            _ = await click(window.applyButton, "apply another wallpaper")
            window.grid.select(itemID: routes.id)
            _ = await click(window.applyButton, "apply the web wallpaper again")
            check("the network permission comes back with its wallpaper", model.displays.first?.wallpaper?.allowNetwork == true
                && model.displays.first?.wallpaper?.source == routes.folderPath, messageText)
            await chooseForSettings(routes.id)
            if await click(panel.networkCheckbox, "close the outside network again") {
                let closed = await saved(routes.id)
                check("the network switch off again", model.displays.first?.wallpaper?.allowNetwork == false && closed?.networkAllowed == false
                    && messageText == Text.networkChanged(false, displays: 1), messageText)
            }
        }
        // The video of before is back on the display for the steps that follow.
        window.grid.select(itemID: clipItem.id)
        _ = await click(window.applyButton, "apply the clip again")
    }

    // MARK: - A scene through the bundled agent and scene host

    /// A synthetic scene is applied through the agent, which starts the scene host that lies next
    /// to it. Skipped, with a line that says why, when this run has no such host or the agent
    /// does not list the capability.
    private func sceneFlow() async {
        let name = "a synthetic scene plays through the bundled agent and scene host"
        guard model.snapshot?.can("scene") == true else {
            skip(name, "the agent does not list the capability scene (capabilities: \(model.snapshot?.capabilities?.joined(separator: ", ") ?? "none listed"))")
            return
        }
        let host = URL(fileURLWithPath: jobManager.job.program).deletingLastPathComponent().appendingPathComponent("driftglass-scenehost-mirage")
        guard FileManager.default.isExecutableFile(atPath: host.path) else {
            skip(name, "no driftglass-scenehost-mirage next to the agent (\(jobManager.job.program)): this run does not use the bundle")
            return
        }
        guard let fixture = findUp("Packages/SceneHostMirage/Tests/SceneHostMirageTests/Fixtures/dg-synthetic") else {
            skip(name, "the synthetic scene Packages/SceneHostMirage/Tests/SceneHostMirageTests/Fixtures/dg-synthetic was not found beside this build")
            return
        }
        guard model.base == .present else {
            check(name, false, "the base files should be in the library at this point: \(model.base)")
            return
        }
        await showPane(.library)
        window.addURLs([fixture])
        await settle()
        guard let scene = model.items.first(where: { $0.kind == .scene && $0.title.hasPrefix("Driftglass test fixture") }) else {
            check(name, false, "the scene fixture was not imported: \(messageText)")
            return
        }
        window.targetPopup.selectItem(withTag: -1)
        window.grid.select(itemID: scene.id)
        guard await click(window.applyButton, name) else { return }
        await chooseForSettings(scene.id)
        let shown = model.displays.first?.wallpaper
        let block = shown?.scene
        let children = ProcessInspector.children(of: model.snapshot?.pid ?? 0)
        check(name, !isError && shown?.kind == "scene" && shown?.source == scene.folderPath && block?.engine == "mirage" && (block?.frames ?? 0) >= 1
            && (block?.hostPid ?? 0) > 0 && children.contains(block?.hostPid ?? -1)
            && ProcessInspector.executablePath(of: block?.hostPid ?? 0).map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path } == host.resolvingSymlinksInPath().path,
              "\(messageText) | engine \(block?.engine ?? "?") \(block?.engineVersion ?? ""), host pid \(block?.hostPid ?? 0) (a child of the agent: \(children.contains(block?.hostPid ?? -1))), frames \(block?.frames ?? 0), issues \(block?.issues.count ?? -1)")
        let row = window.displayRows.first
        check("the display row shows the scene block of the status", row?.sceneLabel.isHidden == false && block != nil
            && row?.sceneLabel.stringValue == block.map(Text.sceneLine) && row?.sceneLabel.stringValue.contains("движок mirage") == true,
              row?.sceneLabel.stringValue ?? "no row")
        picture("scene-playing")
        // A property of a scene through the same panel.
        if let tile = settings.row(named: "tilecolor"), let well = tile.colourWell {
            well.color = NSColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)
            _ = well.sendAction(well.action, to: well.target)
            tile.flushColour()
            await settle()
            check("a property of a scene is changed while it plays", shownValue("tilecolor") == .string("0 0 1") && !isError
                && model.displays.first?.wallpaper?.scene?.hostPid == block?.hostPid, "\(messageText) | tilecolor \(shownValue("tilecolor")?.plainText ?? "?")")
            _ = await click(settings.resetButton, "reset the scene")
        } else {
            check("a property of a scene is changed while it plays", false, "the panel has no colour well for tilecolor (rows: \(settings.rows.map(\.name)))")
        }
        // Another kind takes its place: the row loses the scene line and the host ends. It is the
        // wallpaper that came from Steam, which the steps that follow expect on the display.
        if let clip = entry("9001") ?? entry(titled: "drift-2560x1664-30fps-h264") {
            // Every host this scene had (the reset started a new one).
            let hosts = Set([block?.hostPid, model.displays.first?.wallpaper?.scene?.hostPid].compactMap { $0 }.filter { $0 > 0 })
            window.grid.select(itemID: clip.id)
            _ = await click(window.applyButton, "apply a video after the scene")
            var gone = false
            for _ in 0..<40 where !gone {
                gone = hosts.allSatisfy { ProcessInspector.executablePath(of: $0) == nil }
                if !gone { try? await Task.sleep(nanoseconds: 250_000_000) }
            }
            check("the scene line goes with the scene, and so does the host process",
                  window.displayRows.first?.sceneLabel.isHidden == true && gone && !hosts.isEmpty,
                  "host processes \(hosts.sorted()) gone: \(gone)")
        }
    }

    // MARK: - Increment 4: playback options, the scene engine, playlists, rules

    private func near(_ value: Double?, _ wanted: Double) -> Bool { value.map { abs($0 - wanted) < 0.011 } ?? false }
    private var shownOptions: OptionValues? { model.displays.first?.wallpaper?.options }
    private func support(_ name: OptionName) -> OptionSupport? { model.displays.first?.wallpaper?.optionSupport[name] }
    private var playlists: PlaylistsPanel { window.playlistsPanel }

    /// A view of a window that was never on screen (the rules sheet) is laid out and drawn once
    /// before its picture is taken: its sliders place their knobs only after a layout pass of
    /// their own, which a window on screen gets by itself.
    private func settleOffscreen(_ view: NSView) async {
        view.window?.layoutIfNeeded()
        try? await Task.sleep(nanoseconds: 100_000_000)
        func mark(_ part: NSView) {
            part.needsLayout = true
            part.needsDisplay = true
            part.subviews.forEach(mark)
        }
        mark(view)
        view.layoutSubtreeIfNeeded()
        view.display()
    }

    /// Chooses an entry of a menu the way a click does.
    func chooseMenuItem(_ menu: NSMenu?, titled title: String) async -> Bool {
        guard let item = menu?.items.first(where: { $0.title == title }), item.isEnabled, let action = item.action else { return false }
        _ = NSApp.sendAction(action, to: item.target, from: item)
        await settle()
        return true
    }

    /// The playback options of a wallpaper that is showing: every control follows what the agent
    /// says it does with the option, a change is carried out at once and saved, the options come
    /// back with the wallpaper, and "Сбросить" puts the defaults back. `label` says which agent
    /// answers (the bundled one, or the contract stand-in).
    private func optionSteps(label: String, item: LibraryEntry, other: LibraryEntry) async {
        let panel = settings
        await showPane(.library)
        window.targetPopup.selectItem(withTag: -1)
        window.grid.select(itemID: item.id)
        guard await click(window.applyButton, label + "apply a wallpaper for its playback options") else { return }
        await chooseForSettings(item.id)
        let kind = model.settingsView?.kind ?? item.kind
        // What the agent says about each option decides whether its control can be used.
        var followed = true
        var states: [String] = []
        // The six of increment 4 (the options of increment 6 have steps of their own).
        for name in OptionName.legacy {
            let row = panel.optionRow(name)
            let taken = support(name) != OptionSupport.none
            states.append("\(name.rawValue)=\(support(name)?.rawValue ?? "?")")
            if name == .background { continue }
            if row?.isControlEnabled != taken { followed = false }
            if !taken, row?.disabledReason != Text.optionNotTaken(name, kind: kind) { followed = false }
        }
        check(label + "the playback controls follow what the renderer does with each option", followed && model.displays.first?.wallpaper?.source == item.folderPath,
              "\(kind.rawValue): \(states.joined(separator: ", ")); note: \(panel.playbackNoteLabel.stringValue)")
        check(label + "the colour of the bars is disabled while the picture fills the display",
              panel.optionRow(.background)?.isControlEnabled == false && panel.optionRow(.background)?.disabledReason == Text.backgroundNeedsBars
                && panel.playbackNoteLabel.stringValue.contains(Text.backgroundNeedsBars), panel.playbackNoteLabel.stringValue)

        var expected = OptionValues()
        if support(.volume) != OptionSupport.none, let row = panel.optionRow(.volume) {
            row.slider?.doubleValue = 0.4
            _ = await act(row.slider)
            let kept = await saved(item.id)
            expected.volume = 0.4
            check(label + "the loudness is changed at once and saved as a level", near(shownOptions?.volume, 0.4) && kept?.options.volume == 0.4 && !isError
                && row.valueLabel.stringValue == "40 %" && messageText.hasPrefix("«Громкость»: 40 %. Применено (дисплеев: 1) и сохранено."),
                  "\(messageText) | in force: \(shownOptions?.volume.map { String($0) } ?? "?")")
        }
        if support(.scaling) != OptionSupport.none, let row = panel.optionRow(.scaling) {
            row.popup?.selectItem(at: OptionValues.scalings.firstIndex(of: "fit") ?? 1)
            _ = await act(row.popup)
            expected.scaling = "fit"
            let reloads = messageText.contains("начались заново")
            check(label + "the scaling is changed, and a renderer that has to start over says so", shownOptions?.scaling == "fit" && !isError
                && messageText.hasPrefix("«Выравнивание»: Заполнение.") && reloads == (support(.scaling) == .reload), messageText)
            if support(.background) != OptionSupport.none, let bars = panel.optionRow(.background), let well = bars.colourWell {
                check(label + "with bars on screen their colour can be chosen", bars.isControlEnabled, bars.disabledReason ?? "enabled")
                well.color = NSColor(srgbRed: 0.2, green: 0.4, blue: 1, alpha: 1)
                _ = well.sendAction(well.action, to: well.target)
                bars.flushColour()
                await settle()
                expected.background = "0.2 0.4 1"
                check(label + "the colour of the bars", shownOptions?.background.flatMap(PropertyDescription.colourComponents) == [0.2, 0.4, 1] && !isError, messageText)
            }
        }
        if support(.flip) != OptionSupport.none, let box = panel.optionRow(.flip)?.checkbox, await click(box, label + "mirror the picture") {
            expected.flip = true
            check(label + "mirror the picture", shownOptions?.flip == true && !isError, messageText)
        }
        if support(.rate) != OptionSupport.none, let row = panel.optionRow(.rate) {
            row.slider?.doubleValue = 1.5
            _ = await act(row.slider)
            expected.rate = 1.5
            check(label + "the rate", near(shownOptions?.rate, 1.5) && row.valueLabel.stringValue == "150 %" && !isError, messageText)
        }
        if support(.fps) != OptionSupport.none, let row = panel.optionRow(.fps) {
            row.slider?.doubleValue = 24.3
            _ = await act(row.slider)
            expected.fps = 24
            check(label + "the frame-rate limit is a whole number", shownOptions?.fps == 24 && row.valueLabel.stringValue == "24 кадр/с" && !isError, messageText)
        }
        let kept = await saved(item.id)
        // Round 2 of increment 11: the «Сбросить» of «Свойства» (resetButton) puts back the options
        // shown there; the one of our own group (resetOptionsButton) the frame-rate limit alone,
        // so it is enabled only when that limit was changed.
        let ownReset = expected.keeping(OptionName.playbackSection).isEmpty != panel.resetOptionsButton.isEnabled
        check(label + "every changed option is saved for the wallpaper", kept?.options == expected && !expected.isEmpty && ownReset && panel.resetButton.isEnabled,
              "saved: \(String(describing: kept?.options)); expected: \(String(describing: expected)); reset of «Свойства» \(panel.resetButton.isEnabled), of our rows \(panel.resetOptionsButton.isEnabled)")
        picture(label.isEmpty ? "playback-options" : "stand-in-playback-options")
        settings.document.layoutSubtreeIfNeeded()
        picture(label.isEmpty ? "playback-options-whole-panel" : "stand-in-playback-options-whole-panel", view: settings.document)

        // Another wallpaper has its own options; this one gets its options back with `set`.
        window.grid.select(itemID: other.id)
        _ = await click(window.applyButton, label + "apply another wallpaper")
        let others = shownOptions
        window.grid.select(itemID: item.id)
        _ = await click(window.applyButton, label + "apply the wallpaper with options again")
        check(label + "the options come back with their wallpaper and not with another",
              others?.scaling == "fill" && near(others?.volume, 1) && shownOptions?.scaling == expected.scaling && shownOptions?.flip == expected.flip
                && (expected.volume == nil || near(shownOptions?.volume, 0.4)), "another wallpaper: \(String(describing: others)); this one: \(String(describing: shownOptions))")
        await chooseForSettings(item.id)
        // An agent that reports `optionsSet` takes `null` and puts the options back while the
        // wallpaper runs (contract, "Clarifications"); one of before gets the wallpaper set again.
        let clarified = model.displays.first?.wallpaper?.optionsSet != nil
        // Each «Сбросить» puts back what stands under its heading (review of increment 6): the one
        // of «Свойства» the properties and the options shown there, the one of «Звук и
        // воспроизведение» the loudness and the frame-rate limit.
        let hadProperties = await saved(item.id)?.properties.isEmpty == false
        if await click(panel.resetButton, label + "«Сбросить» of «Свойства»") {
            let after = await saved(item.id)
            let expectedText = hadProperties ? Text.propertiesAndOptionsReset(displays: 1)
                : clarified ? Text.propertiesAndOptionsReset(displays: 0, live: 1) : Text.propertiesAndOptionsReset(displays: 1)
            // Round 2 of increment 11: «Громкость» stands inside «Свойства» and goes back with them;
            // only the frame-rate limit of our own group stays.
            check(label + "«Сбросить» of «Свойства» puts back the options shown there, the loudness among them",
                  after?.options == expected.keeping(OptionName.playbackSection) && shownOptions?.scaling == "fill" && shownOptions?.flip == false
                    && near(shownOptions?.volume, 1) && messageText == expectedText,
                  "\(messageText) | saved: \(String(describing: after?.options))")
        }
        // The «Сбросить» of our own rows is inside the group «Дополнительно (Mac)», which is closed
        // until it is clicked (round 2 of increment 11).
        if !panel.ownGroupOpen { panel.ownGroupPressed(nil) }
        if expected.keeping(OptionName.playbackSection).isEmpty {
            let after = await saved(item.id)
            check(label + "reset puts the default options back", after?.options.isEmpty == true && !panel.resetOptionsButton.isEnabled, messageText)
        } else if await click(panel.resetOptionsButton, label + "reset the playback options") {
            let after = await saved(item.id)
            let expectedText = clarified ? Text.playbackOptionsReset(displays: 0, live: 1) : Text.playbackOptionsReset(displays: 1)
            check(label + "reset puts the default options back", after?.options.isEmpty == true && shownOptions?.scaling == "fill" && near(shownOptions?.volume, 1)
                && shownOptions?.flip == false && !panel.resetOptionsButton.isEnabled && !panel.resetButton.isEnabled && messageText == expectedText
                && (!clarified || model.displays.first?.wallpaper?.optionsSet?.isEmpty == true),
                  "\(clarified ? "set-options with null (the agent reports optionsSet)" : "set again (the agent does not report optionsSet)"): \(messageText)")
        }
    }

    /// The engine of a scene: `auto` and the engines the agent lists, one chosen by name and
    /// saved, and what an engine that was tried first reported. `working` is an engine that shows
    /// the scene; `failing` one that the agent refuses, when there is one.
    private func engineSteps(label: String, scene: LibraryEntry, working: String, failing: String?) async {
        let panel = settings
        await showPane(.library)
        window.targetPopup.selectItem(withTag: -1)
        window.grid.select(itemID: scene.id)
        guard await click(window.applyButton, label + "apply a scene for the engine choice") else { return }
        await chooseForSettings(scene.id)
        let engines = model.snapshot?.sceneEngines ?? []
        let titles = [Text.engineAuto] + engines.map { Text.engineChoice($0.name, available: $0.available) }
        let enabled = panel.enginePopup.itemArray.map(\.isEnabled)
        check(label + "the engine list is auto and the engines of the agent; one that is not installed cannot be chosen",
              !panel.enginePopup.isHiddenOrHasHiddenAncestor && panel.enginePopup.isEnabled && panel.enginePopup.itemTitles == titles
                && enabled == [true] + engines.map(\.available) && panel.enginePopup.indexOfSelectedItem == 0, "\(titles) enabled \(enabled)")
        let block = model.displays.first?.wallpaper?.scene
        check(label + "the panel says which engine draws the scene and what was tried before it",
              block != nil && panel.engineStatusLabel.stringValue == block.map { Text.engineStatus($0) } && !panel.engineStatusLabel.isHidden,
              panel.engineStatusLabel.stringValue)
        picture(label.isEmpty ? "scene-engine" : "stand-in-scene-engine")
        if let index = engines.firstIndex(where: { $0.name == working }) {
            panel.enginePopup.selectItem(at: index + 1)
            _ = await act(panel.enginePopup)
            let kept = await saved(scene.id)
            check(label + "an engine chosen by name is used and saved", !isError && kept?.engine == working && model.displays.first?.wallpaper?.scene?.engine == working
                && messageText == Text.engineChanged(working, displays: 1) && panel.enginePopup.indexOfSelectedItem == index + 1,
                  "\(messageText) | drawn by \(model.displays.first?.wallpaper?.scene?.engine ?? "?")")
        } else {
            check(label + "an engine chosen by name is used and saved", false, "the agent does not list \(working)")
        }
        if let failing, let index = engines.firstIndex(where: { $0.name == failing }) {
            panel.enginePopup.selectItem(at: index + 1)
            _ = await act(panel.enginePopup)
            let kept = await saved(scene.id)
            check(label + "an engine the agent refuses is not saved, and its words are shown", isError && kept?.engine == working
                && messageText.hasPrefix("Сцена не загрузилась. Подробности:") && panel.enginePopup.titleOfSelectedItem == working, messageText)
        }
        panel.enginePopup.selectItem(at: 0)
        _ = await act(panel.enginePopup)
        let back = await saved(scene.id)
        check(label + "back to auto", !isError && back?.engine == nil && messageText == Text.engineChanged(nil, displays: 1), messageText)
    }

    /// Playlists in the library: nothing here needs an agent. Returns the name of the playlist
    /// that is left for the steps with an agent.
    private func playlistLibraryFlows(first: LibraryEntry, second: LibraryEntry, third: LibraryEntry) async -> String? {
        var typed: String?
        var asked: [Confirmation] = []
        var answer = false
        // The questions of these steps are answered here; afterwards the run's own answers are
        // in force again (the steps of increment 6 set them through `answer` and `type`).
        let runAskText = window.askText, runConfirm = window.confirm
        defer {
            window.askText = runAskText
            window.confirm = runConfirm
        }
        window.askText = { _, decide in decide(typed) }
        window.confirm = { question, decide in
            asked.append(question)
            decide(answer)
        }
        await showPane(.playlists)
        // Round 2 of increment 11: «Плейлисты» is no tab any more. The steps below still drive
        // the saved playlists of the library through its panel, which is in no view.
        check("the panel of the saved playlists says how to make the first playlist", !playlists.emptyLabel.isHidden
            && playlists.emptyLabel.stringValue == Text.playlistsEmpty && !playlists.renameButton.isEnabled && model.playlists.isEmpty, "\(model.playlists.count) playlists")
        picture("playlists-empty")

        // From the selection of the grid.
        await showPane(.library)
        window.grid.select(itemIDs: [first.id, second.id])
        await settle()
        typed = "Вечерний"
        guard await chooseMenuItem(window.playlistsMenuButton.menu, titled: Text.playlistNewWithSelection) else {
            check("a playlist is made from the selected wallpapers", false, "the menu «Плейлисты» has no enabled entry for it")
            return nil
        }
        check("a playlist is made from the selected wallpapers", Set(model.playlist(named: "Вечерний")?.keys ?? []) == [first.id, second.id] && !isError
            && messageText == Text.playlistCreated("Вечерний", added: 2), messageText)
        // Another wallpaper joins it through the same menu.
        window.grid.select(itemID: third.id)
        await settle()
        if await chooseMenuItem(window.playlistsMenuButton.menu, titled: Text.playlistAddSelection("Вечерний")) {
            check("a wallpaper is added to a playlist", model.playlist(named: "Вечерний")?.keys.last == third.id && model.playlist(named: "Вечерний")?.items.count == 3, messageText)
        } else {
            check("a wallpaper is added to a playlist", false, "no entry \(Text.playlistAddSelection("Вечерний"))")
        }
        // From a collection, in the collection's order.
        model.perform(.createCollection("Для плейлиста", adding: [third.id, first.id]))
        await settle()
        await showPane(.playlists)
        typed = "Из коллекции"
        if await chooseMenuItem(playlists.fromCollectionPopup.menu, titled: Text.playlistFromCollection("Для плейлиста", 2)) {
            check("a playlist is made from a collection", model.playlist(named: "Из коллекции")?.keys == [third.id, first.id] && playlists.selectedName == "Из коллекции"
                && playlists.itemsTable.numberOfRows == 2, "\(messageText) | chosen: \(playlists.selectedName ?? "none")")
        } else {
            check("a playlist is made from a collection", false, "the menu «Из коллекции» has no entry for the collection")
        }

        // The order: «Вверх», «Вниз», and what a drag of a row ends in.
        playlists.select(playlist: "Вечерний")
        await settle()
        let start = model.playlist(named: "Вечерний")?.keys ?? []
        check("the playlist shows its wallpapers in order", playlists.itemsTable.numberOfRows == 3 && playlists.titleLabel.stringValue == "Вечерний — 3"
            && !playlists.upButton.isEnabled && !playlists.removeItemButton.isEnabled, playlists.titleLabel.stringValue)
        guard start.count == 3 else { return nil }
        playlists.selectItem(key: start[2])
        if await click(playlists.upButton, "move a wallpaper up") {
            check("move a wallpaper up", model.playlist(named: "Вечерний")?.keys == [start[0], start[2], start[1]] && playlists.selectedItemKey == start[2], messageText)
        }
        if await click(playlists.downButton, "move a wallpaper down") {
            check("move a wallpaper down", model.playlist(named: "Вечерний")?.keys == start && !playlists.downButton.isEnabled, messageText)
        }
        _ = playlists.dropItem(key: start[2], beforeRow: 0)
        await settle()
        check("a row dragged to the top becomes the first", model.playlist(named: "Вечерний")?.keys == [start[2], start[0], start[1]], messageText)
        _ = playlists.dropItem(key: start[2], beforeRow: 3)
        await settle()
        check("a row dragged below the last becomes the last", model.playlist(named: "Вечерний")?.keys == start, messageText)
        playlists.selectItem(key: start[1])
        if await click(playlists.removeItemButton, "take a wallpaper out of the playlist") {
            check("take a wallpaper out of the playlist", model.playlist(named: "Вечерний")?.keys == [start[0], start[2]] && entry(start[1]) != nil, messageText)
        }
        window.setPlaylist("Вечерний", holds: true, keys: [start[1]])
        await settle()
        // What was taken out and put back is the last one now.
        let order = [start[0], start[2], start[1]]

        // How it plays.
        playlists.orderPopup.selectItem(at: 1)
        _ = await act(playlists.orderPopup)
        check("the order of play", model.playlist(named: "Вечерний")?.options.order == .shuffle && messageText == Text.playlistOptionsSaved("Вечерний"), messageText)
        playlists.modePopup.selectItem(at: 1)
        _ = await act(playlists.modePopup)
        check("«в заданное время» asks for a time before anything is saved", model.playlist(named: "Вечерний")?.options.mode == .timer && !playlists.timesField.isHidden
            && playlists.intervalField.isHidden && playlists.modePopup.indexOfSelectedItem == 1 && messageText == Text.playlistEnterTimes && !isError, messageText)
        playlists.timesField.stringValue = "25:00"
        _ = await act(playlists.timesField)
        check("a time that is none is refused in plain words", isError && messageText == Text.playlistFailed(Text.playlistBadTimes)
            && model.playlist(named: "Вечерний")?.options.mode == .timer, messageText)
        playlists.timesField.stringValue = "20:30, 8:00"
        _ = await act(playlists.timesField)
        check("change at times of the day", model.playlist(named: "Вечерний")?.options.mode == .daily && model.playlist(named: "Вечерний")?.options.times == ["08:00", "20:30"]
            && playlists.timesField.stringValue == "08:00, 20:30" && !isError, messageText)
        picture("playlist-daily")
        playlists.modePopup.selectItem(at: 0)
        _ = await act(playlists.modePopup)
        playlists.intervalField.stringValue = "10"
        playlists.intervalUnitPopup.selectItem(at: 1)
        _ = await act(playlists.intervalField)
        check("change by a timer", model.playlist(named: "Вечерний")?.options.mode == .timer && model.playlist(named: "Вечерний")?.options.intervalSeconds == 600
            && playlists.timesField.isHidden && !playlists.intervalField.isHidden, messageText)
        playlists.intervalField.stringValue = "3"
        playlists.intervalUnitPopup.selectItem(at: 0)
        _ = await act(playlists.intervalField)
        check("an interval the agent would refuse is not saved", isError && messageText == Text.playlistFailed(Text.playlistBadInterval)
            && model.playlist(named: "Вечерний")?.options.intervalSeconds == 600, messageText)
        playlists.transitionPopup.selectItem(at: 0)
        _ = await act(playlists.transitionPopup)
        let without = model.playlist(named: "Вечерний")?.options.transition
        playlists.transitionPopup.selectItem(at: 1)
        _ = await act(playlists.transitionPopup)
        playlists.transitionSecondsField.stringValue = "2,5"
        _ = await act(playlists.transitionSecondsField)
        check("the transition and its length", without == PlaylistOptions.Transition.none && model.playlist(named: "Вечерний")?.options.transition == .fade
            && model.playlist(named: "Вечерний")?.options.transitionSeconds == 2.5, messageText)
        playlists.orderPopup.selectItem(at: 0)
        _ = await act(playlists.orderPopup)

        // Rename, and delete after a question.
        typed = "Ночной"
        if await click(playlists.renameButton, "rename a playlist") {
            check("rename a playlist", model.playlist(named: "Ночной")?.keys == order && model.playlist(named: "Вечерний") == nil && playlists.selectedName == "Ночной", messageText)
        }
        playlists.select(playlist: "Из коллекции")
        await settle()
        if await click(playlists.deleteButton, "delete a playlist asks first") {
            check("delete a playlist asks first", asked.last?.title == Text.confirmDeletePlaylistTitle("Из коллекции") && asked.last?.button == Text.confirmDeletePlaylistButton
                && model.playlist(named: "Из коллекции") != nil, asked.last?.text ?? "no question")
        }
        answer = true
        if await click(playlists.deleteButton, "delete a playlist") {
            check("delete a playlist", model.playlist(named: "Из коллекции") == nil && model.playlists.map(\.name) == ["Ночной"] && entry(third.id) != nil
                && messageText == Text.playlistDeleted("Из коллекции", stillPlaying: 0), messageText)
        }
        model.perform(.deleteCollection("Для плейлиста"))
        await settle()
        playlists.select(playlist: "Ночной")
        await settle()
        picture("playlists")
        // The two wallpapers every agent can show stay in it for the steps with an agent.
        window.setPlaylist("Ночной", holds: false, keys: [third.id])
        await settle()
        return model.playlist(named: "Ночной")?.keys == [start[0], start[1]] ? "Ночной" : nil
    }

    /// A playlist handed to an agent: assigned from the tab, shown in the display row with its
    /// position and the buttons for the next and the previous wallpaper, sent again when it is
    /// edited, and ended by a single wallpaper. With `refused` (the stand-in only): a wallpaper of
    /// the playlist that the agent cannot show, whose failure is shown in its row.
    private func playlistAgentSteps(label: String, name: String, extra: LibraryEntry, refused: LibraryEntry?) async {
        await showPane(.playlists)
        playlists.select(playlist: name)
        await settle()
        guard let display = model.displays.first, let playlist = model.playlist(named: name) else {
            check(label + "assign a playlist to a display", false, "no display or no playlist «\(name)»")
            return
        }
        playlists.assignPopup.selectItem(withTag: Int(display.id))
        guard await click(playlists.assignButton, label + "assign a playlist to a display") else { return }
        var status = model.displays.first?.playlist
        check(label + "assign a playlist to a display", status?.name == name && status?.count == playlist.presentCount && status?.key == playlist.keys.first
            && model.displays.first?.wallpaper?.source == entry(playlist.keys.first ?? "")?.folderPath && messageText.hasPrefix("Плейлист «\(name)» играет:"),
              "\(messageText) | agent: \(status.map { "\($0.name) \($0.index + 1)/\($0.count) key \($0.key ?? "?")" } ?? "no playlist")")
        guard let row = window.displayRows.first, status != nil else { return }
        check(label + "the display row shows the playlist, the position and the time to the next change",
              !row.playlistLabel.isHidden && row.playlistLabel.stringValue == status.map { Text.playlistLine($0, inLibrary: true) }
                && row.playlistLabel.stringValue.hasPrefix("плейлист «\(name)» · 1 из \(playlist.presentCount)") && !row.nextButton.isHidden && !row.previousButton.isHidden,
              row.playlistLabel.stringValue)
        check(label + "next and previous are enabled for a playlist of several wallpapers, and their tooltips say what they do",
              row.nextButton.isEnabled == (playlist.presentCount > 1) && row.nextButton.toolTip == (playlist.presentCount > 1 ? Text.nextTip : Text.playlistStepsOneItem)
                && row.previousButton.toolTip == (playlist.presentCount > 1 ? Text.previousTip : Text.playlistStepsOneItem),
              "\(row.nextButton.isEnabled) | \(row.nextButton.toolTip ?? "no tooltip")")
        check(label + "the playlist tab says where it plays", playlists.playingLabel.stringValue.contains("Сейчас играет:") && playlists.playingLabel.stringValue.contains("1 из"),
              playlists.playingLabel.stringValue)
        if await click(row.nextButton, label + "next wallpaper of the playlist") {
            status = model.displays.first?.playlist
            check(label + "next wallpaper of the playlist", status?.index == 1 && status?.key == playlist.keys[1] && messageText == Text.donePlaylistNext
                && row.playlistLabel.stringValue.contains("2 из"), row.playlistLabel.stringValue)
        }
        if await click(row.previousButton, label + "previous wallpaper of the playlist") {
            status = model.displays.first?.playlist
            check(label + "previous wallpaper of the playlist", status?.index == 0 && status?.key == playlist.keys.first && messageText == Text.donePlaylistPrevious, row.playlistLabel.stringValue)
        }
        // The sound of the wallpaper that shows is changed behind the application's back, as
        // the agent's menu does it: the library follows.
        let followed = await soundFollowSteps(label: label, display: display.id)
        // Edited while it plays: the agent gets it again, and what shows keeps its place.
        window.setPlaylist(name, holds: true, keys: [extra.id])
        await settle()
        status = model.displays.first?.playlist
        check(label + "a playlist that is edited while it plays is handed over again", status?.count == playlist.presentCount + 1 && status?.key == playlist.keys.first
            && messageText == Text.playlistAdded(name, added: 1, asked: 1) + " " + Text.playlistResent(displays: 1), messageText)
        if let followed { await soundKeptSteps(label: label, key: followed) }
        // A changed setting of one of its wallpapers travels the same way.
        model.perform(.setItemSound(itemID: extra.id, on: true))
        await settle()
        check(label + "a changed setting of one of its wallpapers hands the playlist over again", messageText.hasSuffix(Text.playlistResent(displays: 1)) && !isError, messageText)
        model.perform(.setItemSound(itemID: extra.id, on: false))
        await settle()

        if let refused, let agent = selfTestAgent {
            // A wallpaper the agent cannot show is passed over; its failure is shown in its row.
            window.setPlaylist(name, holds: true, keys: [refused.id])
            await settle()
            _ = model.perform(.movePlaylistItem(name, key: refused.id, to: 1))
            await settle()
            if await click(row.nextButton, label + "a wallpaper that cannot be shown is passed over") {
                status = model.displays.first?.playlist
                let words = status?.failures.first.map { Text.agentRefusal(code: $0.code, words: $0.error) } ?? ""
                let state = model.playlist(named: name)?.items.first { $0.key == refused.id }.map { playlists.stateText(of: $0) }
                check(label + "a wallpaper that cannot be shown is passed over, and its row says why",
                      status?.failures.map(\.key) == [refused.id] && status?.index == 2 && row.playlistLabel.stringValue.contains("не показано: 1")
                        && state?.text == words && state?.isProblem == true && words.hasPrefix("Обои этого типа не показываются."),
                      "\(row.playlistLabel.stringValue) | row: \(state?.text ?? "?")")
                check(label + "the request named the wallpapers by their item keys",
                      (agent.lastRequest(named: "set-playlist")?["playlist"] as? [String: Any]).flatMap { $0["items"] as? [[String: Any]] }?.map { $0["key"] as? String }
                        == model.playlist(named: name)?.items.filter(\.isPresent).map(\.key), "")
            }
        }
        picture(label.isEmpty ? "playlist-playing" : "stand-in-playlist-playing")

        // A single wallpaper ends the playlist of the display.
        await showPane(.library)
        window.targetPopup.selectItem(withTag: -1)
        window.grid.select(itemID: extra.id)
        if await click(window.applyButton, label + "a single wallpaper ends the playlist") {
            check(label + "a single wallpaper ends the playlist", model.displays.first?.playlist == nil && window.displayRows.first?.playlistLabel.isHidden == true
                && window.displayRows.first?.nextButton.isHidden == true, messageText)
        }
        if let refused {
            window.setPlaylist(name, holds: false, keys: [refused.id])
            await settle()
        }
        window.setPlaylist(name, holds: false, keys: [extra.id])
        await settle()
    }

    /// The sound of a playlist item changed from outside the application (the finishing round of
    /// increment 4). Against the stand-in, its menu changes it; against the bundled agent a `mute`
    /// request goes straight to its socket, past the application, which is what the agent's menu
    /// does as well (no real menu can be clicked here: that would take synthetic events). Then
    /// one look at the agent: the library holds the agent's value, the panel shows it, and the
    /// application sent the agent nothing for it. Returns the item key when the library followed.
    private func soundFollowSteps(label: String, display: UInt32) async -> String? {
        let name = label + "a sound changed in the agent's menu is taken by the library, and nothing is sent back"
        guard let shown = model.displays.first?.wallpaper, let key = shown.playlistKey, key == model.displays.first?.playlist?.key, let muted = shown.muted else {
            check(name, false, "the agent reports no wallpaper.playlistKey for the wallpaper of the playlist (it reports \(model.displays.first?.wallpaper?.playlistKey ?? "none"), the playlist names \(model.displays.first?.playlist?.key ?? "none"))")
            return nil
        }
        await showPane(.library)
        await chooseForSettings(key)
        let savedBefore = await saved(key)?.soundOn
        guard (savedBefore ?? false) == !muted, settings.soundCheckbox.state == (muted ? .off : .on) else {
            check(name, false, "before the change the library (\(savedBefore.map { "\($0)" } ?? "no choice")) and the agent (muted \(muted)) already differ")
            return nil
        }
        let followedBefore = model.soundFollowed
        let said = model.message
        let sentBefore = selfTestAgent.map { label.isEmpty ? $0.forwardedRequests : $0.requests } ?? []
        // The owner turns the sound around in the agent's menu.
        if label.isEmpty {
            let direct = try? SocketAgentClient(socketPath: delegate.paths.socket.path).send(.mute(display: display, muted: !muted), timeout: 15)
            guard direct?.ok == true else {
                check(name, false, "the agent refused the mute request that stands for its menu: \(direct?.error ?? "no reply")")
                return nil
            }
        } else {
            selfTestAgent?.menuSound(on: muted)
        }
        // The regular look of the window (every two seconds while it is open).
        await model.poll(includeJob: false)
        await settle()
        let savedAfter = await saved(key)?.soundOn
        let sentAfter = selfTestAgent.map { label.isEmpty ? $0.forwardedRequests : $0.requests } ?? []
        check(name, savedAfter == muted && model.soundFollowed == followedBefore + 1 && model.displays.first?.wallpaper?.muted == !muted
            && sentAfter == sentBefore && model.message == said,
              "library: sound \(savedBefore.map { $0 ? "on" : "off" } ?? "no choice") -> \(savedAfter.map { $0 ? "on" : "off" } ?? "no choice"); the agent reports muted \(model.displays.first?.wallpaper?.muted.map { "\($0)" } ?? "?"); requests of the application meanwhile: \(sentAfter.count - sentBefore.count)")
        check(label + "the settings panel shows the sound the library took", settings.shownItemID == key && settings.soundCheckbox.state == (muted ? .on : .off),
              "the switch is \(settings.soundCheckbox.state == .on ? "on" : "off")")
        // A second look changes nothing.
        await model.poll(includeJob: false)
        await settle()
        let savedAgain = await saved(key)?.soundOn
        check(label + "a second look at the agent changes nothing", model.soundFollowed == followedBefore + 1 && savedAgain == muted, "")
        await showPane(.playlists)
        return savedAfter == muted ? key : nil
    }

    /// After the handover that follows: the playlist item carries the sound the library took,
    /// so the choice made in the agent's menu is kept (before the finishing round the library's
    /// old value went back to the agent here). Then the window turns the sound around once more:
    /// its own change wins and stays, look after look.
    private func soundKeptSteps(label: String, key: String) async {
        guard let wanted = await saved(key)?.soundOn else {
            check(label + "the next handover of the playlist keeps the sound chosen in the agent's menu", false, "nothing is saved for \(key)")
            return
        }
        var detail = "the agent reports muted \(model.displays.first?.wallpaper?.muted.map { "\($0)" } ?? "?")"
        var carried = true
        if !label.isEmpty, let agent = selfTestAgent {
            // The stand-in shows the request itself.
            let items = (agent.lastRequest(named: "set-playlist")?["playlist"] as? [String: Any]).flatMap { $0["items"] as? [[String: Any]] } ?? []
            let item = items.first { $0["key"] as? String == key }
            carried = item?["muted"] as? Bool == !wanted
            detail += "; the handover names the item with muted \(item?["muted"] as? Bool ?? wanted)"
        }
        check(label + "the next handover of the playlist keeps the sound chosen in the agent's menu",
              carried && model.displays.first?.wallpaper?.playlistKey == key && model.displays.first?.wallpaper?.muted == !wanted, detail)
        // The other direction: the switch of the settings panel.
        await showPane(.library)
        await chooseForSettings(key)
        let followedBefore = model.soundFollowed
        if await click(settings.soundCheckbox, label + "the window changes the sound of the playlist item") {
            let now = await saved(key)?.soundOn
            check(label + "the window changes the sound of the playlist item", now == !wanted && model.displays.first?.wallpaper?.muted == wanted && !isError, messageText)
            await model.poll(includeJob: false)
            await model.poll(includeJob: false)
            await settle()
            let later = await saved(key)?.soundOn
            check(label + "the window's own change stays, look after look", later == !wanted && model.soundFollowed == followedBefore
                && model.displays.first?.wallpaper?.muted == wanted && settings.soundCheckbox.state == (wanted ? .off : .on),
                  "library: sound \(later.map { $0 ? "on" : "off" } ?? "no choice"); taken from the agent meanwhile: \(model.soundFollowed - followedBefore)")
        }
        await showPane(.playlists)
    }

    /// The sheet «Правила»: what the agent reports, each rule changed with its control and put back.
    private func rulesSteps(label: String) async {
        window.showRules(nil)
        await settle()
        guard let panel = window.rulesSheet?.panel, let before = model.snapshot?.rules else {
            check(label + "the rules sheet shows what the agent reports", false, "no sheet or no rules in the state")
            return
        }
        // A rule can be changed when the agent reports it and lists what the rule needs (the
        // switch for clicks has a capability of its own).
        // The rule audio has its own section with a switch («Реакция на звук», increment 6).
        let shown = AgentRules.Name.allCases.allSatisfy { name in
            let enabled = name == .audio ? panel.audioCheckbox.isEnabled : panel.row(name)?.isControlEnabled
            return enabled == (before[name] != nil && (name.capability.map { model.snapshot?.can($0) == true } ?? true))
        }
        check(label + "the rules sheet shows what the agent reports", shown && panel.reasonLabel.isHidden && window.rulesSheet?.window.isVisible == false
            && panel.row(.onBattery)?.popup?.indexOfSelectedItem == (before.onBattery == "pause" ? 1 : 0)
            && panel.row(.pauseWhenCovered)?.checkbox?.state == (before.pauseWhenCovered == true ? .on : .off)
            && panel.row(.fps)?.slider?.doubleValue == Double(before.fps ?? -1), "\(before)")
        panel.row(.onBattery)?.popup?.selectItem(at: before.onBattery == "pause" ? 0 : 1)
        _ = await act(panel.row(.onBattery)?.popup)
        let battery = model.snapshot?.rules?.onBattery
        panel.row(.lowPowerMode)?.popup?.selectItem(at: before.lowPowerMode == "pause" ? 0 : 1)
        _ = await act(panel.row(.lowPowerMode)?.popup)
        check(label + "the rules for battery and Low Power Mode", battery == (before.onBattery == "pause" ? "keep" : "pause") && battery != nil
            && model.snapshot?.rules?.lowPowerMode == (before.lowPowerMode == "pause" ? "keep" : "pause") && !isError, messageText)
        panel.row(.fps)?.slider?.doubleValue = 24.4
        _ = await act(panel.row(.fps)?.slider)
        panel.row(.sceneScale)?.slider?.doubleValue = 0.74
        _ = await act(panel.row(.sceneScale)?.slider)
        check(label + "the default frame-rate limit and the quality of scenes", model.snapshot?.rules?.fps == 24 && near(model.snapshot?.rules?.sceneScale, 0.75)
            && panel.row(.fps)?.valueLabel.stringValue == "24 кадр/с" && panel.row(.sceneScale)?.valueLabel.stringValue == "75 %" && !isError,
              "\(messageText) | fps \(model.snapshot?.rules?.fps ?? -1), scale \(model.snapshot?.rules?.sceneScale ?? -1)")
        if let box = panel.row(.pauseWhenCovered)?.checkbox, await click(box, label + "pause when covered") {
            check(label + "pause when covered", model.snapshot?.rules?.pauseWhenCovered == !(before.pauseWhenCovered ?? true) && !isError, messageText)
        }
        // The finishing round of increment 4: clicks on the desktop are passed on to the wallpaper.
        let clicksName = label + "the switch for clicks on the desktop changes the rule clicks"
        if model.snapshot?.can("clicks") == true {
            if let was = before.clicks, let box = panel.row(.clicks)?.checkbox {
                let stateBefore = box.state
                if await click(box, clicksName) {
                    check(clicksName, stateBefore == (was ? .on : .off) && model.snapshot?.rules?.clicks == !was && box.state == (was ? .off : .on)
                        && messageText == Text.ruleChanged(.clicks, .bool(!was)) && !isError && panel.ownReason(.clicks) == nil,
                          "\(messageText) | the agent reports clicks \(model.snapshot?.rules?.clicks.map { "\($0)" } ?? "not at all")")
                }
            } else {
                check(clicksName, false, "the agent lists the capability clicks and reports no rule clicks: \(before)")
            }
        } else {
            let row = panel.row(.clicks)
            check(label + "without the capability clicks the switch is disabled and the reason is written below it",
                  row?.isControlEnabled == false && row?.disabledReason == Text.clicksNotInAgent && panel.ownReason(.clicks) == Text.clicksNotInAgent
                    && row?.checkbox?.state == .off && panel.reasonLabel.isHidden, panel.ownReason(.clicks) ?? "no reason is shown")
            skip(clicksName, "the bundled agent does not list the capability clicks yet (it lists: \(model.snapshot?.capabilities?.joined(separator: ", ") ?? "nothing"))")
        }
        await settleOffscreen(panel)
        picture(label.isEmpty ? "rules" : "stand-in-rules", view: panel)
        // Everything back as it was.
        for name in AgentRules.Name.allCases {
            if let value = before[name], model.snapshot?.rules?[name] != value {
                model.perform(.setRule(name: name, value: value))
                await settle()
            }
        }
        check(label + "the rules are back as they were", model.snapshot?.rules == before, "\(String(describing: model.snapshot?.rules))")
    }

    /// Increment 4 against the agent of this bundle, as far as it lists the capabilities. A step
    /// whose capability is absent is skipped with a line that says so; what the window shows
    /// instead (the control disabled, with the reason) is checked.
    private func incrementFourFlows(clip: LibraryEntry, video: LibraryEntry, page: LibraryEntry?, playlist: String?) async {
        let listed = model.snapshot?.capabilities ?? []
        func lacks(_ capability: String) -> String {
            "the bundled agent does not list the capability \(capability) yet (it lists: \(listed.isEmpty ? "nothing" : listed.joined(separator: ", ")))"
        }
        let panel = settings
        await showPane(.library)
        window.targetPopup.selectItem(withTag: -1)
        window.grid.select(itemID: clip.id)
        _ = await click(window.applyButton, "apply a wallpaper before the playback options")
        await chooseForSettings(clip.id)
        // Every option of increment 4 that the renderer takes has its control; one it does not
        // take is absent (increment 6: "absent where it would do nothing").
        let taken = OptionName.legacy.filter { support($0) != OptionSupport.none }
        check("the panel has a control for every playback option the renderer takes", taken.allSatisfy { panel.optionRow($0)?.isHidden == false }
            && OptionName.legacy.filter { support($0) == OptionSupport.none }.allSatisfy { panel.optionRow($0)?.isHidden == true }
            && panel.optionRow(.volume)?.slider != nil && panel.optionRow(.rate)?.slider != nil && panel.optionRow(.scaling)?.popup?.numberOfItems == OptionValues.scalings.count
            && panel.optionRow(.background)?.colourWell != nil && panel.optionRow(.flip)?.checkbox != nil && panel.optionRow(.fps)?.slider != nil
            && panel.enginePopup.isHiddenOrHasHiddenAncestor, "a video has no engine choice")
        if model.snapshot?.can("options") == true {
            await optionSteps(label: "", item: clip, other: video)
        } else {
            check("without the capability options every playback control is disabled and says why",
                  OptionName.legacy.allSatisfy { panel.optionRow($0)?.isControlEnabled == false && panel.optionRow($0)?.disabledReason == Text.optionsNotInAgent }
                    && panel.playbackNoteLabel.stringValue == Text.optionsNotInAgent && !panel.resetOptionsButton.isEnabled, panel.playbackNoteLabel.stringValue)
            picture("playback-options-not-in-agent")
            skip("playback options are applied at once, saved and reset (bundled agent)", lacks("options"))
        }

        if let scene = model.items.first(where: { $0.kind == .scene && $0.isPresent && $0.title.hasPrefix("Driftglass test fixture") }), model.snapshot?.can("scene") == true {
            if model.snapshot?.can("scene-engines") == true, let working = model.snapshot?.sceneEngines.first(where: \.available)?.name {
                await engineSteps(label: "", scene: scene, working: working, failing: nil)
            } else {
                await chooseForSettings(scene.id)
                check("without the capability scene-engines the engine choice is disabled and says why",
                      !panel.enginePopup.isHiddenOrHasHiddenAncestor && !panel.enginePopup.isEnabled && panel.engineStatusLabel.stringValue.contains(Text.enginesNotInAgent),
                      panel.engineStatusLabel.stringValue)
                skip("the engine of a scene is chosen and saved (bundled agent)", lacks("scene-engines"))
            }
        } else {
            skip("the engine of a scene is chosen and saved (bundled agent)", "no scene is in the library or the agent does not list scene; see the scene step above")
        }

        if let playlist, let page {
            if model.snapshot?.can("playlist") == true {
                await playlistAgentSteps(label: "", name: playlist, extra: page, refused: nil)
            } else {
                await showPane(.playlists)
                playlists.select(playlist: playlist)
                await settle()
                check("without the capability playlist assigning is disabled and says why", !playlists.assignButton.isEnabled
                    && playlists.playingLabel.stringValue == Text.playlistNotInAgent && playlists.assignButton.toolTip == Text.playlistNotInAgent, playlists.playingLabel.stringValue)
                picture("playlist-not-in-agent")
                skip("a playlist is assigned, stepped through and handed over again (bundled agent)", lacks("playlist"))
            }
        } else {
            check("a playlist for the steps with an agent", false, "the playlist of the library steps or the web test wallpaper is missing")
        }

        if model.snapshot?.can("rules") == true {
            await rulesSteps(label: "")
        } else {
            window.showRules(nil)
            await settle()
            let rules = window.rulesSheet?.panel
            check("without the capability rules every rule is disabled and says why",
                  rules != nil && AgentRules.Name.allCases.allSatisfy { rules?.row($0)?.isControlEnabled == false && rules?.row($0)?.disabledReason == Text.rulesNotInAgent }
                    && rules?.reasonLabel.stringValue == Text.rulesNotInAgent && rules?.reasonLabel.isHidden == false, rules?.reasonLabel.stringValue ?? "no sheet")
            if let rules {
                await settleOffscreen(rules)
                picture("rules-not-in-agent", view: rules)
            }
            skip("the rules are changed through the sheet (bundled agent)", lacks("rules"))
        }
    }

    /// The same flows against the stand-in of the increment 4 contract (`SelfTestAgent`): the
    /// real window, the real library, and an agent in memory that follows the text of the
    /// contract. This proves the window against the contract, not the bundled agent; every step
    /// says so in its name.
    private func standInFlows(clip: LibraryEntry, video: LibraryEntry, page: LibraryEntry?, playlist: String?, copied: () -> [String], opened: () -> [URL],
                              answer: (Bool) -> Void, type: (String?) -> Void) async {
        let label = "contract stand-in: "
        guard let agent = selfTestAgent else {
            check(label + "switched on", false, "this run has no stand-in transport")
            return
        }
        let realDisplays = model.displays.map(\.id)
        agent.setStandIn(true)
        await model.refresh(includeJob: false)
        await settle()
        check(label + "the window shows the stand-in's display and uses what it lists",
              model.displays.map(\.id) == [UInt32(SelfTestAgent.displayID)] && window.displayRows.count == 1 && model.playlistBlocked == nil
                && model.snapshot?.sceneEngines.map(\.name) == ["wm", "mirage", "lwe"] && model.rulesView.enabled,
              "capabilities: \(model.snapshot?.capabilities?.joined(separator: ", ") ?? "none")")

        // Playback options: a video (no frame-rate limit), then a page (no rate, no loudness, a
        // scaling that starts it over).
        await optionSteps(label: label, item: clip, other: video)
        check(label + "an option the renderer does not take is disabled with the reason",
              settings.optionRow(.fps)?.isControlEnabled == false && settings.optionRow(.fps)?.disabledReason == "«Ограничение кадров»: такие обои (видео) этот параметр не принимают.",
              settings.optionRow(.fps)?.disabledReason ?? "enabled")
        if let page {
            window.grid.select(itemID: page.id)
            _ = await click(window.applyButton, label + "apply a web page")
            await chooseForSettings(page.id)
            let note = settings.playbackNoteLabel.stringValue
            // What the real agent reports for a page: loudness, mirror, frame-rate limit and the
            // colour settings live; no rate, no scaling, no bars, no filter, no parallax.
            check(label + "a page: loudness, mirror and frame-rate limit; no rate, no alignment and no filter, and that is said",
                  settings.optionRow(.rate)?.isHidden == true && settings.optionRow(.scaling)?.isHidden == true && settings.optionRow(.background)?.isHidden == true
                    && settings.optionRow(.filter)?.isHidden == true && settings.optionRow(.volume)?.isHidden == false && settings.optionRow(.volume)?.isControlEnabled == true
                    && settings.optionRow(.fps)?.isControlEnabled == true && settings.optionRow(.flip)?.isControlEnabled == true
                    && note.contains("не предлагаются") && note.contains("«\(Text.optionLabel(.rate))»") && note.contains("«\(Text.optionLabel(.scaling))»")
                    && !note.contains(Text.optionsReload([.scaling])), note)
            if let box = settings.optionRow(.flip)?.checkbox, await click(box, label + "mirror the page") {
                check(label + "a page is mirrored while it runs, without starting over",
                      shownOptions?.flip == true && messageText == Text.optionApplied(.flip, Text.optionValue(.flip, .bool(true)), displays: 1, reloaded: false), messageText)
            }
            settings.document.layoutSubtreeIfNeeded()
            picture("stand-in-playback-options-web", view: settings.document)
            if await click(settings.resetButton, label + "«Сбросить» of «Свойства» for the page") {
                check(label + "the mirror of the page is put back by the «Сбросить» of «Свойства»", shownOptions?.flip == false, messageText)
            }
        } else {
            check(label + "a page: loudness, mirror and frame-rate limit; no rate, no alignment and no filter, and that is said", false, "the web test wallpaper is not in the library")
        }

        // The engine of a scene.
        if let scene = model.items.first(where: { $0.kind == .scene && $0.isPresent }) {
            await engineSteps(label: label, scene: scene, working: "mirage", failing: "wm")
            check(label + "auto was not spelled out in the request, a name was",
                  agent.requests.contains { $0.contains("\"engine\":\"mirage\"") } && !agent.requests.contains { $0.contains("\"engine\":\"auto\"") }, "")
        } else {
            check(label + "the engine of a scene", false, "no scene is in the library")
        }

        // A playlist, with a wallpaper the agent cannot show: an item of a kind nobody knows.
        // (A program for Windows is not handed to the agent at all since increment 5; the
        // window itself passes it over.)
        var refused: LibraryEntry?
        if let folder = makeRefusedItem(type: "hologram", title: "Selftest: неизвестный тип", file: "data.bin") {
            window.addURLs([folder])
            await settle()
            refused = entry(titled: "Selftest: неизвестный тип")
        }
        if let playlist, let page {
            await playlistAgentSteps(label: label, name: playlist, extra: page, refused: refused)
        } else {
            check(label + "a playlist", false, "the playlist of the library steps or the web test wallpaper is missing")
        }

        await rulesSteps(label: label)
        check(label + "only the rule that changed travelled", agent.requests.contains(#"{"request":"set-rules","rules":{"fps":24}}"#)
            && agent.requests.contains(#"{"request":"set-rules","rules":{"clicks":false}}"#), "")
        // An agent that lists `rules` and not `clicks`: that one switch is disabled, the reason
        // stands below it, and nothing of the rule is sent.
        agent.setCapability("clicks", listed: false)
        await model.refresh(includeJob: false)
        await settle()
        if let panel = window.rulesSheet?.panel {
            let sentBefore = agent.requests.count
            let row = panel.row(.clicks)
            model.perform(.setRule(name: .clicks, value: .bool(false)))
            await settle()
            check(label + "without the capability clicks the switch is disabled, the reason is written below it, and nothing is sent",
                  row?.isControlEnabled == false && row?.disabledReason == Text.clicksNotInAgent && panel.ownReason(.clicks) == Text.clicksNotInAgent
                    && row?.checkbox?.state == .off && panel.reasonLabel.isHidden && panel.row(.fps)?.isControlEnabled == true
                    && messageText == Text.clicksNotInAgent && isError && agent.requests.count == sentBefore,
                  "\(panel.ownReason(.clicks) ?? "no reason is shown") | \(messageText)")
            await settleOffscreen(panel)
            picture("stand-in-rules-without-clicks", view: panel)
            // The same agent with the rule still in its status (saved rules that outlived the
            // feature): the reported `true` must not draw the disabled switch as on.
            agent.setCapability("clicks", listed: false, stillReported: true)
            await model.refresh(includeJob: false)
            await settle()
            check(label + "a rule clicks that is reported without the capability leaves the switch off and disabled",
                  model.snapshot?.rules?.clicks == true && model.snapshot?.can("clicks") == false && row?.checkbox?.state == .off
                    && row?.isControlEnabled == false && panel.ownReason(.clicks) == Text.clicksNotInAgent && model.rulesView.rules.clicks == nil,
                  "the agent reports clicks \(model.snapshot?.rules?.clicks.map { "\($0)" } ?? "not at all"); the switch is \(row?.checkbox?.state == .on ? "on" : "off")")
        } else {
            check(label + "without the capability clicks the switch is disabled, the reason is written below it, and nothing is sent", false, "no sheet")
        }
        agent.setCapability("clicks", listed: true)
        await model.refresh(includeJob: false)
        await settle()

        // Increment 6: the panel of the Windows version, presets, the Workshop details, sound.
        await incrementSixFlows(agent: agent, clip: clip, page: page, copied: copied, opened: opened, answer: answer, type: type)
        // Increment 7: «Мониторы» and «Заставка».
        await incrementSevenFlows(agent: agent, clip: clip, page: page)
        // Increment 11, round 1: the window as Wallpaper Engine, the tab «Мастерская» as a grid.
        await roundOneFlows(agent: agent, clip: clip, copied: copied, opened: opened, answer: answer, type: type)
        // Increment 11, round 2: the window and the settings as Wallpaper Engine.
        await roundTwoFlows(agent: agent, clip: clip, copied: copied, answer: answer, type: type)
        // Increment 11, round 3: the rest of one to one.
        await roundThreeFlows(agent: agent, clip: clip, opened: opened)
        // 1.1.0: the window as Wallpaper Engine on Windows, one click, the fast Workshop.
        await oneOneZeroFlows(agent: agent, opened: opened)
        // 1.1.1: the row keeps itself (the panel, the settings, the service).
        await oneOneOneFlows(agent: agent, opened: opened)

        // Back to the agent of the bundle.
        agent.setStandIn(false)
        await model.refresh(includeJob: true)
        await settle()
        check("after the stand-in the window shows the bundled agent again", model.displays.map(\.id) == realDisplays && model.snapshot?.pid == jobManager.loaded()?.pid
            && model.snapshot?.pid != getpid(), "displays \(model.displays.map(\.id)), agent pid \(model.snapshot?.pid ?? 0)")
    }

    // MARK: - Increment 6 against the contract stand-in

    /// The window of increment 6 against the stand-in of the contract: the options of Wallpaper
    /// Engine in the order of the Windows version (the colour tables come from files written into
    /// the library's base files here), presets with their JSON, «Применить ко всем обоям»,
    /// «Сбросить», the Workshop details and actions (recorded, never opened), «Реакция на звук» in
    /// the rules sheet (the permission asked for and System Settings opened only by their
    /// buttons; recorded), the live level of a display row with its timer, the grid's new order
    /// and rating filter. The stand-in's sound is invented: nothing of the system's audio is used.
    private func incrementSixFlows(agent: SelfTestAgent, clip: LibraryEntry, page: LibraryEntry?, copied: () -> [String], opened: () -> [URL],
                                   answer: (Bool) -> Void, type: (String?) -> Void) async {
        let label = "contract stand-in, increment 6: "
        let panel = settings
        // The questions of these steps are answered here (earlier steps of the whole run install
        // answers of their own); the run's answers are put back afterwards.
        var reply = false
        let runConfirm = window.confirm
        defer { window.confirm = runConfirm }
        window.confirm = { _, decide in decide(reply) }
        // Two colour tables in the base files of this library (names only; nothing reads them).
        let lut = model.library.environment.libraryRoot.appendingPathComponent("base/assets/materials/lut", isDirectory: true)
        try? FileManager.default.createDirectory(at: lut, withIntermediateDirectories: true)
        for stem in ["lutx32_daisy", "selftest_film"] { try? Data().write(to: lut.appendingPathComponent(stem + ".tex")) }
        defer { try? FileManager.default.removeItem(at: lut) }

        // A scene: the options of Wallpaper Engine under «Свойства».
        guard let scene = model.items.first(where: { $0.kind == .scene && $0.isPresent }) else {
            check(label + "the panel of a scene", false, "no scene is in the library")
            return
        }
        await showPane(.library)
        window.targetPopup.selectItem(withTag: -1)
        window.grid.select(itemID: scene.id)
        _ = await click(window.applyButton, label + "apply a scene")
        await chooseForSettings(scene.id)
        let visible = OptionName.allCases.filter { panel.optionRow($0)?.isHidden == false }
        let filterTitles = panel.optionRow(.filter)?.popup?.itemTitles ?? []
        check(label + "a scene shows rate, alignment, flip, the filter and the colour switch; parallax only where the scene offers it",
              [.rate, .scaling, .flip, .filter, .color].allSatisfy(visible.contains) && !visible.contains(.parallax) && !visible.contains(.filterStrength)
                && OptionName.colourSliders.allSatisfy { !visible.contains($0) } && filterTitles == [Text.filterNone, "18 Ромашки", "Selftest film"],
              "shown: \(visible.map(\.rawValue).joined(separator: ", ")); filters: \(filterTitles.joined(separator: ", "))")
        panel.optionRow(.filter)?.popup?.selectItem(at: 1)
        _ = await act(panel.optionRow(.filter)?.popup)
        check(label + "a colour table is chosen by its readable name, travels as its stem, and «Сила фильтра» appears",
              shownOptions?.filter == "lutx32_daisy" && panel.optionRow(.filterStrength)?.isHidden == false
                && agent.lastRequest(named: "set-options").flatMap { ($0["options"] as? [String: Any])?["filter"] as? String } == "lutx32_daisy",
              messageText)
        if let box = panel.optionRow(.color)?.checkbox, await click(box, label + "«Показать настройки цвета»") {
            check(label + "the four colour sliders appear with the colour switch", OptionName.colourSliders.allSatisfy { panel.optionRow($0)?.isHidden == false }
                && shownOptions?.color == true, messageText)
            panel.optionRow(.brightness)?.slider?.doubleValue = 70
            _ = await act(panel.optionRow(.brightness)?.slider)
            let keptBrightness = await saved(scene.id)?.options.brightness
            check(label + "brightness is changed at once and saved", shownOptions?.brightness == 70 && keptBrightness == 70
                && panel.optionRow(.brightness)?.valueLabel.stringValue == "70", messageText)
        }
        panel.document.layoutSubtreeIfNeeded()
        picture("six-panel-scene", view: panel.document)

        // A page: no filter, no rate, no parallax.
        if let page {
            window.grid.select(itemID: page.id)
            _ = await click(window.applyButton, label + "apply a web page")
            await chooseForSettings(page.id)
            let shown = OptionName.allCases.filter { panel.optionRow($0)?.isHidden == false }
            check(label + "a page offers no filter, no rate and no parallax, and says so",
                  !shown.contains(.filter) && !shown.contains(.rate) && !shown.contains(.parallax) && shown.contains(.color)
                    && panel.playbackNoteLabel.stringValue.contains("не предлагаются"), "shown: \(shown.map(\.rawValue).joined(separator: ", "))")
            // «Реагирует на звук»: the stand-in says that this page reads the sound.
            agent.setAudioReaders([URL(fileURLWithPath: page.folderPath ?? "").lastPathComponent])
            await model.refresh(includeJob: false)
            await settle()
            check(label + "a wallpaper that reads the sound says so in its panel", !panel.readsAudioLabel.isHidden && model.settingsView?.readsAudio == true,
                  panel.readsAudioLabel.stringValue)

            // «Ваши пресеты».
            type("Selftest пресет")
            _ = await click(panel.savePresetButton, label + "«Сохранить…»")
            check(label + "a preset is saved under the name and listed in «Загрузить»",
                  messageText == Text.presetSaved("Selftest пресет", replaced: false) && panel.loadMenuTitles.contains("Selftest пресет"), panel.loadMenuTitles.joined(separator: " | "))
            // Round 2 of increment 11: «Поделиться JSON’ом» opens «Поделиться пресетом» with
            // Wallpaper Engine's flat JSON (the steps of round 2 look at the dialog). The versioned
            // document of before is still read, so one is written here the way it used to be shared.
            _ = await click(panel.shareButton, label + "«Поделиться JSON’ом»")
            let dialog = window.sharePresetSheet
            let flat = ((try? JSONSerialization.jsonObject(with: Data((dialog?.panel.textView.string ?? "").utf8))) as? [String: Any]) ?? [:]
            check(label + "«Поделиться JSON’ом» opens the dialog with the flat JSON of the wallpaper's values",
                  dialog?.isOpen == true && !flat.isEmpty && flat["format"] == nil, String((dialog?.panel.textView.string ?? "").prefix(120)))
            if let cancel = dialog?.panel.cancelButton { _ = await click(cancel, label + "«Отмена» of «Поделиться пресетом»") }
            let json = PresetDocument(name: page.title, wallpaperTitle: page.title, wallpaperKind: "web", workshopID: page.workshopID,
                                      properties: ["selftest_also_not_declared": .number(2)], options: OptionValues()).encoded()
            window.clipboardReader = { json.replacingOccurrences(of: "\"properties\" : {", with: "\"properties\" : {\"selftest_not_declared\" : 1,") }
            let fromClipboard = await chooseMenuItem(panel.loadPresetButton.menu, titled: Text.presetLoadFromClipboard)
            check(label + "«Загрузить» → «Из буфера обмена» reads it back and names what the wallpaper does not declare",
                  fromClipboard && !isError && messageText.contains("«selftest_not_declared»"), messageText)
            let hostile = delegate.paths.supportDirectory.appendingPathComponent("selftest-hostile-preset.json")
            try? Data(String(repeating: "[", count: 64).utf8).write(to: hostile)
            window.choosePresetFile = { take in take(hostile) }
            let fromFile = await chooseMenuItem(panel.loadPresetButton.menu, titled: Text.presetLoadFromFile)
            check(label + "a hostile file is refused with words and changes nothing",
                  fromFile && isError && messageText == Text.presetDocumentNotLoaded(.file(hostile.lastPathComponent), PresetDocument.ReadError.tooDeep.text), messageText)
            try? FileManager.default.removeItem(at: hostile)
            let loaded = await chooseMenuItem(panel.loadPresetButton.menu, titled: "Selftest пресет")
            check(label + "a saved preset is loaded from the menu", loaded && !isError && messageText.hasPrefix(Text.presetLabel("Selftest пресет")), messageText)
            panel.document.layoutSubtreeIfNeeded()
            picture("six-panel-web-presets", view: panel.document)
            // Round 2 of increment 11: the dialog with a box per shared option.
            _ = await click(panel.applyToAllButton, label + "«Применить ко всем обоям»")
            if let sheet = window.applyToAllSheet, sheet.isOpen {
                _ = await click(sheet.panel.okButton, label + "«ОК» of «Применить ко всем обоям»")
            }
            check(label + "«Применить ко всем обоям» asks first and then writes every wallpaper", messageText.hasPrefix("Настроек скопировано:"), messageText)
            // «Сбросить» asks first and names what will be lost (review of increment 6); «Отмена» keeps everything.
            let beforeReset = await saved(page.id)
            let question = model.resetAllQuestion(itemID: page.id)
            reply = false
            _ = await click(panel.resetAllButton, label + "«Сбросить», then «Отмена»")
            let kept = await saved(page.id)
            check(label + "«Сбросить» asks first, and «Отмена» changes nothing",
                  question != nil && kept == beforeReset && (beforeReset?.properties.isEmpty == false || beforeReset?.options.isEmpty == false),
                  question?.text ?? "no question")
            reply = true
            _ = await click(panel.resetAllButton, label + "«Сбросить»")
            let after = await saved(page.id)
            check(label + "«Сбросить» puts properties and options back", after?.properties.isEmpty == true && after?.options.isEmpty == true, messageText)
            agent.setAudioReaders([])
        } else {
            check(label + "the page steps", false, "the web test wallpaper is not in the library")
        }

        // The Workshop details and actions.
        // 1.1.1 touch-up: a subscribed one, whose button says «✓ Вы подписаны» and unsubscribes.
        if let file = model.items.first(where: { $0.origin == .workshop && $0.isPresent && $0.isSubscribed })
            ?? model.items.first(where: { $0.origin == .workshop && $0.isPresent }) {
            await chooseForSettings(file.id)
            let before = opened().count
            check(label + "a Workshop file shows its details and its buttons", !panel.workshopBox.isHidden && !panel.kindSizeLabel.stringValue.isEmpty
                && panel.unsubscribeButton.toolTip == Text.unsubscribeTip, panel.kindSizeLabel.stringValue)
            // 1.1.1 touch-up: the head as in Wallpaper Engine: the author, the stars and the heart,
            // «✓ Вы подписаны», Steam's button and «≡» with what the buttons of before did.
            panel.morePressed(panel.moreButton)
            let entries = panel.lastMoreMenu?.items.map(\.title) ?? []
            check(label + "the head: author, stars, heart, «Вы подписаны», Steam, and «≡» with the link, the author's files and Finder",
                  panel.unsubscribeButton.title == (file.isSubscribed ? Text.subscribedButton : Text.menuSubscribe) && !panel.subscribeRow.isHidden && !panel.authorRow.isHidden
                    && !panel.starsRow.isHidden && !panel.heartButton.isHidden && !panel.openInWorkshopButton.isHidden
                    && entries.contains(Text.buttonCopyLink) && entries.contains(Text.buttonAuthorWorks) && entries.contains(Text.menuOpenInFinder),
                  entries.joined(separator: " | "))
            _ = await click(panel.copyLinkButton, label + "«Скопировать ссылку»")
            check(label + "«Скопировать ссылку» copies the address of the item page", copied().last == WorkshopSite.publicItemAddress(file.workshopID ?? ""), copied().last ?? "")
            check(label + "nothing was opened before the click on «Отписаться в Steam…»", opened().count == before, "\(opened().count - before) opened")
            if file.isSubscribed {
                _ = await click(panel.unsubscribeButton, label + "«Отписаться в Steam…»")
                check(label + "«Отписаться в Steam…» asks Steam to show the item page, and only that (recorded, not opened)",
                      opened().count == before + 1 && opened().last?.absoluteString == "steam://url/CommunityFilePage/\(file.workshopID ?? "")" && messageText == Text.steamPageOpened,
                      opened().last?.absoluteString ?? "")
            } else {
                check(label + "a Workshop file Steam does not list as subscribed offers «Подписаться», not «Вы подписаны»",
                      panel.unsubscribeButton.title == Text.menuSubscribe && !panel.isSubscribed, panel.unsubscribeButton.title)
            }
            panel.document.layoutSubtreeIfNeeded()
            picture("six-panel-workshop-file", view: panel.document)
        } else {
            check(label + "the Workshop details", false, "no Workshop file is in the library")
        }

        // «Реакция на звук» in the rules sheet.
        agent.setAudio(["permission": "denied", "source": "none", "capturing": false])
        window.showRules(nil)
        await settle()
        if let rules = window.rulesSheet?.panel {
            check(label + "the rules sheet says the state of the sound in words and offers System Settings when the permission is denied",
                  rules.audioStateLabel.stringValue == Text.audioStateLine("нет разрешения") && rules.audioCheckbox.isEnabled
                    && !rules.openPrivacyButton.isHidden && !rules.askPermissionButton.isEnabled && rules.askPermissionButton.toolTip == Text.askPermissionDeniedTip,
                  rules.audioStateLabel.stringValue)
            await settleOffscreen(rules)
            picture("six-rules-sound-denied", view: rules)
            // Not asked yet: the button asks macOS.
            agent.setAudio(["permission": "not-determined"])
            await model.refresh(includeJob: false)
            await settle()
            let asked = agent.requests.filter { $0.contains("audio-permission") }.count
            agent.setPermissionAnswer("granted")
            _ = await click(rules.askPermissionButton, label + "«Запросить разрешение»")
            check(label + "«Запросить разрешение» sends audio-permission once, on the click, and says the outcome",
                  agent.requests.filter { $0.contains("audio-permission") }.count == asked + 1 && messageText == Text.audioPermissionOutcome("granted"), messageText)
            let openedBefore = opened().count
            agent.setAudio(["permission": "denied"])
            await model.refresh(includeJob: false)
            await settle()
            _ = await click(rules.openPrivacyButton, label + "«Открыть Системные настройки»")
            check(label + "the privacy button asks for System Settings at Screen & System Audio Recording (recorded, not opened)",
                  opened().count == openedBefore + 1 && opened().last?.absoluteString == AppModel.audioSettingsAddress, opened().last?.absoluteString ?? "")
            _ = await click(rules.audioCheckbox, label + "the switch «Реакция на звук»")
            check(label + "the switch sends the rule audio", agent.lastRequest(named: "set-rules").flatMap { ($0["rules"] as? [String: Any])?["audio"] as? String } == "off", messageText)
            _ = await click(rules.audioCheckbox, label + "the switch «Реакция на звук» on again")
            agent.setAudio(["permission": "granted", "source": "test-tone", "capturing": true, "level": 0.6, "demand": [SelfTestAgent.displayID]])
            await model.refresh(includeJob: false)
            await settle()
            await settleOffscreen(rules)
            picture("six-rules-sound-listening", view: rules)
            check(label + "while the stand-in captures, the sheet says «слушаю»", rules.audioStateLabel.stringValue.contains("слушаю"), rules.audioStateLabel.stringValue)
            window.closeRules()
        } else {
            check(label + "the rules sheet", false, "no sheet")
        }

        // The live level of a display row: drawn and kept live only while sound is captured.
        let row = window.displayRows.first
        check(label + "the display row shows a live level while sound is captured, with its timer",
              row?.levelIndicator.isHidden == false && abs((row?.levelIndicator.doubleValue ?? 0) - 0.6) < 0.01 && window.levelTimerRunning,
              "level \(row?.levelIndicator.doubleValue ?? -1), timer \(window.levelTimerRunning)")
        picture("six-display-row-level")
        agent.setAudio(["capturing": false, "demand": [Int]()])
        await model.refresh(includeJob: false)
        await settle()
        check(label + "no level and no timer when nothing is captured", row?.levelIndicator.isHidden == true && !window.levelTimerRunning, "")

        // The grid: by size, by date updated, by content rating.
        let sizes = window.sortPopup.itemArray.map(\.title)
        check(label + "the grid can be sorted by size and by date updated and filtered by content rating",
              sizes.contains(Text.sortSize) && sizes.contains(Text.sortUpdated) && window.ratingPopup.numberOfItems == 4, sizes.joined(separator: ", "))
        window.sortPopup.selectItem(withTag: LibraryFilter.Sort.size.rawValue)
        _ = await act(window.sortPopup)
        let bySize = model.items.compactMap(\.sizeBytes)
        check(label + "the order by size is largest first", model.filter.sort == .size && bySize == bySize.sorted(by: >), "\(bySize.prefix(5))")
        window.sortPopup.selectItem(withTag: LibraryFilter.Sort.title.rawValue)
        _ = await act(window.sortPopup)
    }

    // MARK: - Increment 7: «Мониторы» and «Заставка»

    /// The arrangements the stand-in is given (AppKit's global points, y upward): the built-in
    /// display of this Mac, a second one to its right, one above it, one to its left with negative
    /// coordinates, and three of different sizes (the third standing upright).
    private typealias StandInDisplay = SelfTestAgent.StandInDisplay
    private static var builtinDisplay: StandInDisplay {
        StandInDisplay(id: SelfTestAgent.displayID, name: "Встроенный дисплей", frame: CGRect(x: 0, y: 0, width: 1470, height: 956),
                       pixels: (2560, 1664), main: true, builtin: true)
    }
    private static let arrangements: [(name: String, picture: String, displays: [StandInDisplay])] = [
        ("two displays side by side", "side-by-side",
         [builtinDisplay, StandInDisplay(id: 78, name: "Тестовый справа", frame: CGRect(x: 1470, y: 0, width: 1920, height: 1080), pixels: (3840, 2160))]),
        ("one display above the other", "above",
         [builtinDisplay, StandInDisplay(id: 79, name: "Тестовый сверху", frame: CGRect(x: -225, y: 956, width: 1920, height: 1080), pixels: (1920, 1080))]),
        ("one display to the left, with negative coordinates", "left-negative",
         [builtinDisplay, StandInDisplay(id: 80, name: "Тестовый слева", frame: CGRect(x: -2560, y: -200, width: 2560, height: 1440), pixels: (5120, 2880))]),
        ("three displays of different sizes", "three",
         [builtinDisplay, StandInDisplay(id: 78, name: "Тестовый справа", frame: CGRect(x: 1470, y: 0, width: 1920, height: 1080), pixels: (3840, 2160)),
          StandInDisplay(id: 81, name: "Тестовый вертикальный", frame: CGRect(x: 3390, y: -300, width: 1080, height: 1920), pixels: (1080, 1920))]),
    ]

    /// Whether the drawing keeps the arrangement: every rectangle where its frame says, at one
    /// scale, inside the drawing. `detail` says what was drawn.
    private func drawnToScale(_ panel: MonitorsPanel, _ displays: [StandInDisplay]) -> (ok: Bool, detail: String) {
        let rects = displays.compactMap { panel.arrangement.rect(of: UInt32($0.id)) }
        guard rects.count == displays.count, let first = rects.first, let base = displays.first else { return (false, "\(rects.count) of \(displays.count) rectangles") }
        let scale = first.width / base.frame.width
        let bounds = panel.arrangement.bounds.insetBy(dx: ArrangementView.margin - 0.5, dy: ArrangementView.margin - 0.5)
        var ok = scale > 0
        for (rect, display) in zip(rects, displays) {
            let close = { (a: CGFloat, b: CGFloat) in abs(a - b) < 0.75 }
            ok = ok && close(rect.width, display.frame.width * scale) && close(rect.height, display.frame.height * scale)
                && close(rect.minX - first.minX, (display.frame.minX - base.frame.minX) * scale)
                && close(rect.minY - first.minY, (display.frame.minY - base.frame.minY) * scale) && bounds.contains(rect)
        }
        return (ok, rects.map { "(\(Int($0.minX)),\(Int($0.minY)) \(Int($0.width))×\(Int($0.height)))" }.joined(separator: " ") + " at \(String(format: "%.4f", scale))")
    }

    /// The two sheets of increment 7 against the stand-in: «Мониторы» with one display and with
    /// the fake arrangements, a display chosen by a click on its rectangle, a wallpaper and a
    /// playlist for it, the three layouts and an agent without `layout`; «Заставка» with every
    /// control, the state in words as the stand-in's world changes (input, a video, a lock),
    /// «Показать сейчас», and an agent without `screensaver`. The stand-in's screensaver is a
    /// state: nothing is shown on any screen.
    private func incrementSevenFlows(agent: SelfTestAgent, clip: LibraryEntry, page: LibraryEntry?) async {
        let label = "contract stand-in, increment 7: "
        let menuTitles = NSApp.mainMenu?.items.compactMap(\.submenu).flatMap { $0.items.map(\.title) } ?? []
        check(label + "«Мониторы» and «Заставка» are buttons of the top row and entries of the menu «Обои»",
              window.monitorsButton.title == Text.buttonMonitors && window.screensaverButton.title == Text.buttonScreensaver
                && !window.monitorsButton.isHidden && !window.screensaverButton.isHidden
                && menuTitles.contains(Text.menuMonitors) && menuTitles.contains(Text.menuScreensaver), menuTitles.filter { $0.hasSuffix("…") }.joined(separator: ", "))
        guard let folder = clip.folderPath else {
            check(label + "the test clip", false, "the clip has no folder")
            return
        }
        // The grid shows everything (an earlier step may have left a filter): «Все обои».
        model.setFilter(SelfTest.everything)
        await settle()
        // A playlist of two wallpapers every agent shows, for «Применить» of a playlist.
        let playlistName = "Selftest: мониторы"
        model.perform(.createPlaylist(playlistName, adding: [clip.id] + (page.map { [$0.id] } ?? [])))
        await settle()

        // «Мониторы» with the one display of this Mac, which shows the clip.
        agent.setArrangement(SelfTestAgent.oneDisplay)
        model.perform(.apply(itemID: clip.id, display: nil))
        await settle()
        guard await click(window.monitorsButton, label + "the button «Мониторы» opens the sheet"), let sheet = window.monitorsSheet else {
            check(label + "the sheet «Мониторы»", false, "no sheet")
            return
        }
        await settle()
        let panel = sheet.panel
        let one = drawnToScale(panel, SelfTestAgent.oneDisplay)
        check(label + "one display: drawn, chosen, the layouts offered with the note that they matter with two or more",
              sheet.isOpen && one.ok && panel.chosenDisplay == UInt32(SelfTestAgent.displayID) && !panel.singleDisplayLabel.isHidden
                && panel.singleDisplayLabel.stringValue == Text.monitorsSingleDisplay && panel.shownLayout == .separate
                && DisplayLayout.allCases.allSatisfy { panel.layoutButtons[$0]?.isHidden == false } && panel.layoutReasonLabel.isHidden
                && panel.chosenLabel.stringValue == Text.monitorChosen(SelfTestAgent.displayName) && panel.chosenDetailLabel.stringValue.contains("2560×1664")
                && panel.arrangementNoteLabel.isHidden && panel.pickedChoice == .wallpaper(id: clip.id) && panel.applyButton.isEnabled
                && panel.legendLabel.isHidden,
              "\(one.detail); the pop-up shows \(panel.choicePopup.titleOfSelectedItem ?? "nothing")")
        await settleOffscreen(panel)
        picture("seven-monitors-one", view: panel)

        // The fake arrangements, each drawn to scale.
        for arrangement in Self.arrangements {
            agent.setArrangement(arrangement.displays)
            await model.refresh(includeJob: false)
            await settle()
            let drawn = drawnToScale(panel, arrangement.displays)
            check(label + "\(arrangement.name): drawn to scale where the frames put them, the main display chosen",
                  drawn.ok && panel.chosenDisplay == UInt32(SelfTestAgent.displayID) && panel.singleDisplayLabel.isHidden && model.displays.count == arrangement.displays.count,
                  drawn.detail)
            await settleOffscreen(panel)
            picture("seven-monitors-\(arrangement.picture)", view: panel)
        }
        // Three displays: a click on the right one chooses it; a wallpaper for it alone.
        guard let three = Self.arrangements.last?.displays else { return }
        agent.setArrangement(three)
        await model.refresh(includeJob: false)
        await settle()
        if let rect = panel.arrangement.rect(of: 78) {
            panel.arrangement.click(at: CGPoint(x: rect.midX, y: rect.midY))
            await settle()
        }
        // Round 2 of increment 11: «Мониторы» is an overlay of the window; the panel inside it is
        // as tall as its content (the overlay scrolls when the window is lower).
        check(label + "three displays: the legend under the drawing names every number, and the panel is as tall as its content",
              !panel.legendLabel.isHidden && panel.legendLabel.stringValue == Text.monitorsLegend(three.map(\.name))
                && abs(panel.frame.height - panel.fittedSize.height) < 1 && !window.monitorsOverlay.isHidden,
              "\(panel.legendLabel.stringValue) | panel \(Int(panel.frame.height)) pt, content \(Int(panel.fittedSize.height)) pt")
        check(label + "a click on a rectangle chooses that display", panel.chosenDisplay == 78 && panel.arrangement.chosen == 78
            && panel.chosenLabel.stringValue == Text.monitorChosen("Тестовый справа") && panel.chosenDetailLabel.stringValue.contains("3840×2160"),
              panel.chosenLabel.stringValue)
        let offered = panel.choicePopup.itemArray.map(\.title)
        check(label + "the pop-up offers the library's playlists and wallpapers, no program for Windows",
              offered.contains(Text.monitorChoiceWallpaper(clip.title, kind: clip.kind)) && offered.contains { $0.hasPrefix("Плейлист «\(playlistName)»") }
                && !model.wallpaperChoices.contains { $0.kind == .application }, offered.prefix(8).joined(separator: " | "))
        if panel.pick(.wallpaper(id: clip.id)), await click(panel.applyButton, label + "«Применить» a wallpaper for the chosen display") {
            let sent = agent.lastRequest(named: "set")
            check(label + "«Применить» sends the wallpaper for that display alone, and the display shows it",
                  sent?["display"] as? Int == 78 && sent?["path"] as? String == folder
                    && model.displays.first { $0.id == 78 }?.wallpaper?.source == folder && !isError, messageText)
        } else {
            check(label + "«Применить» sends the wallpaper for that display alone, and the display shows it", false, "the clip is not offered")
        }
        if let rect = panel.arrangement.rect(of: 81) {
            panel.arrangement.click(at: CGPoint(x: rect.midX, y: rect.midY))
            await settle()
        }
        if panel.pick(.playlist(name: playlistName)), await click(panel.applyButton, label + "«Применить» a playlist for the chosen display") {
            let sent = agent.lastRequest(named: "set-playlist")
            check(label + "«Применить» hands the playlist to that display alone",
                  sent?["display"] as? Int == 81 && (sent?["playlist"] as? [String: Any])?["name"] as? String == playlistName
                    && model.displays.first { $0.id == 81 }?.playlist?.name == playlistName && !isError, messageText)
        } else {
            check(label + "«Применить» hands the playlist to that display alone", false, "the playlist is not offered")
        }
        // Back on the right display, the pop-up shows what it shows.
        if let rect = panel.arrangement.rect(of: 78) {
            panel.arrangement.click(at: CGPoint(x: rect.midX, y: rect.midY))
            await settle()
        }
        check(label + "a display chosen again shows its own wallpaper in the pop-up", panel.pickedChoice == .wallpaper(id: clip.id),
              panel.choicePopup.titleOfSelectedItem ?? "")
        await settleOffscreen(panel)
        picture("seven-monitors-three-chosen", view: panel)
        // The main window: a row per display, and the two buttons in the top row.
        check(label + "the main window has a row for each of the three displays", window.displayRows.map(\.displayID) == three.map { UInt32($0.id) },
              "\(window.displayRows.count) rows")
        picture("seven-window-three-displays")

        // The three layouts.
        if let button = panel.layoutButtons[.clone], await click(button, label + "«\(Text.layoutTitle(.clone))»") {
            check(label + "«\(Text.layoutTitle(.clone))» sends set-layout clone and says that the choice is for every display",
                  agent.lastRequest(named: "set-layout")?["layout"] as? String == "clone" && model.snapshot?.layout == "clone" && panel.shownLayout == .clone
                    && !panel.applyNoteLabel.isHidden && panel.applyNoteLabel.stringValue == Text.monitorApplyAllNote(.clone)
                    && messageText == Text.layoutChanged(.clone), messageText)
            await settleOffscreen(panel)
            picture("seven-monitors-clone", view: panel)
        }
        if let button = panel.layoutButtons[.span], await click(button, label + "«\(Text.layoutTitle(.span))»") {
            check(label + "«\(Text.layoutTitle(.span))» sends set-layout span, with the note about web pages",
                  agent.lastRequest(named: "set-layout")?["layout"] as? String == "span" && panel.shownLayout == .span
                    && panel.layoutNotes[.span]?.stringValue.contains("Веб-страницы не растягиваются") == true && panel.layoutNotes[.span]?.isHidden == false
                    && panel.applyNoteLabel.stringValue == Text.monitorApplyAllNote(.span), messageText)
        }
        if let button = panel.layoutButtons[.separate], await click(button, label + "«\(Text.layoutTitle(.separate))»") {
            check(label + "back to «\(Text.layoutTitle(.separate))»: every display has its own wallpaper again",
                  model.snapshot?.layout == "separate" && panel.shownLayout == .separate && panel.applyNoteLabel.isHidden
                    && model.displays.first { $0.id == 78 }?.wallpaper?.source == folder && model.displays.first { $0.id == 81 }?.playlist?.name == playlistName,
                  messageText)
        }
        // An agent without `layout`: no frames, no layouts, and nothing of it is sent.
        agent.setCapability("layout", listed: false)
        await model.refresh(includeJob: false)
        await settle()
        let sentBefore = agent.requests.count
        model.perform(.setLayout(.span))
        await settle()
        check(label + "without the capability layout the three choices are absent, the reason stands in their place, the displays stand in a row, nothing is sent",
              DisplayLayout.allCases.allSatisfy { panel.layoutButtons[$0]?.isHidden == true && panel.layoutNotes[$0]?.isHidden == true }
                && !panel.layoutReasonLabel.isHidden && panel.layoutReasonLabel.stringValue == Text.layoutNotInAgent
                && panel.arrangementNoteLabel.stringValue == Text.monitorsPositionsUnknown && agent.requests.count == sentBefore
                && messageText == Text.layoutNotInAgent && isError && panel.arrangement.placed.count == 3 && !panel.arrangement.positionsKnown,
              panel.layoutReasonLabel.stringValue)
        await settleOffscreen(panel)
        picture("seven-monitors-without-layout", view: panel)
        agent.setCapability("layout", listed: true)
        agent.setArrangement(SelfTestAgent.oneDisplay)
        await model.refresh(includeJob: false)
        await settle()
        panel.doneButton.performClick(nil)
        await settle()
        check(label + "«Готово» closes «Мониторы»", !sheet.isOpen, "")

        await screensaverSevenSteps(agent: agent, clip: clip, label: label)
        model.perform(.deletePlaylist(playlistName))
        await settle()
    }

    private func screensaverSevenSteps(agent: SelfTestAgent, clip: LibraryEntry, label: String) async {
        guard let folder = clip.folderPath else { return }
        // Something shows, as «Текущие обои» needs; a program for Windows is in the library.
        window.targetPopup.selectItem(withTag: -1)
        window.grid.select(itemID: clip.id)
        _ = await click(window.applyButton, label + "apply the clip before the screensaver")
        model.setFilter(SelfTest.everything)
        await settle()
        if !model.items.contains(where: { $0.kind == .application && $0.isPresent }), let program = makeRefusedItem() {
            window.addURLs([program])
            await settle()
        }
        guard await click(window.screensaverButton, label + "the button «Заставка» opens the sheet"), let sheet = window.screensaverSheet else {
            check(label + "the sheet «Заставка»", false, "no sheet")
            return
        }
        await settle()
        let panel = sheet.panel
        let windowsTitles = model.items.filter { $0.kind == .application && $0.isPresent }.map(\.title)
        check(label + "the sheet shows every control and «выключена»; «Что показывать» offers «Текущие обои» and the wallpapers, no program for Windows",
              sheet.isOpen && panel.reasonLabel.isHidden && !panel.enabledCheckbox.isHidden && panel.enabledCheckbox.state == .off
                && panel.minutesField.stringValue == "10" && panel.mediaCheckbox.state == .on && panel.stateLabel.stringValue == "Заставка выключена."
                && panel.sourceTitles.first == Text.screensaverCurrent && panel.sourceTitles.contains(Text.monitorChoiceWallpaper(clip.title, kind: clip.kind))
                && !windowsTitles.isEmpty && !panel.sourceTitles.contains { title in windowsTitles.contains { title.hasPrefix($0) } }
                && panel.showNowButton.isEnabled,
              "\(panel.stateLabel.stringValue) | \(panel.sourceTitles.prefix(6).joined(separator: " | "))")
        await settleOffscreen(panel)
        picture("seven-screensaver-off", view: panel)

        func sentSettings() -> [String: Any]? { agent.lastRequest(named: "set-screensaver")?["screensaver"] as? [String: Any] }
        if await click(panel.enabledCheckbox, label + "the switch «\(Text.screensaverEnable)»") {
            check(label + "the switch sends enabled alone, and the state follows the agent: «включится через 10 мин»",
                  sentSettings().map { $0.count == 1 && $0["enabled"] as? Bool == true } == true && panel.enabledCheckbox.state == .on
                    && panel.stateLabel.stringValue == "Заставка включится через 10 мин." && messageText == Text.screensaverTurnedOn(minutes: 10),
                  panel.stateLabel.stringValue)
        }
        agent.setIdle(150)
        await model.refresh(includeJob: false)
        await settle()
        check(label + "the countdown follows the idle time the agent reads", panel.stateLabel.stringValue == "Заставка включится через 7 мин 30 с."
            && panel.detailLabel.stringValue == "Без действий: 2 мин 30 с." && !panel.detailLabel.isHidden, panel.stateLabel.stringValue)
        await settleOffscreen(panel)
        picture("seven-screensaver-on", view: panel)
        panel.minutesStepper.integerValue = 5
        _ = await act(panel.minutesStepper)
        check(label + "«Через» 5 minutes with the stepper", sentSettings().map { $0.count == 1 && $0["idleMinutes"] as? Int == 5 } == true
            && panel.minutesField.stringValue == "5" && panel.stateLabel.stringValue == "Заставка включится через 2 мин 30 с.", panel.stateLabel.stringValue)
        let before = agent.requests.count
        panel.minutesField.stringValue = "0"
        _ = await act(panel.minutesField)
        check(label + "a number of minutes out of range is refused with words and not sent", agent.requests.filter { !$0.contains("\"status\"") }.count == before
            && isError && messageText == Text.screensaverMinutesRefused && panel.minutesField.stringValue == "5", messageText)
        if panel.pickSource(clip.id) {
            await settle()
            let source = sentSettings()?["source"] as? [String: Any]
            check(label + "a wallpaper for «Что показывать» travels as set carries it (its folder and its sound), and the pop-up shows it",
                  source?["path"] as? String == folder && source?["muted"] as? Bool != nil && panel.sourcePopup.titleOfSelectedItem == Text.monitorChoiceWallpaper(clip.title, kind: clip.kind)
                    && messageText == Text.screensaverShowsItem(clip.title), "\(source ?? [:])")
        } else {
            check(label + "a wallpaper for «Что показывать»", false, "the clip is not offered")
        }
        if panel.pickSource(nil) {
            await settle()
            check(label + "«Текущие обои» sends source current", sentSettings()?["source"] as? String == "current" && panel.sourcePopup.indexOfSelectedItem == 0, messageText)
        }
        // A video plays elsewhere.
        agent.setMediaPlaying(true)
        await model.refresh(includeJob: false)
        await settle()
        check(label + "while a video plays: «Не включится: идёт видео.»", panel.stateLabel.stringValue == "Не включится: идёт видео.", panel.stateLabel.stringValue)
        await settleOffscreen(panel)
        picture("seven-screensaver-video", view: panel)
        if await click(panel.mediaCheckbox, label + "«\(Text.screensaverRespectMedia)» off") {
            check(label + "the switch for video sends respectMedia, and the countdown is back", sentSettings().map { $0.count == 1 && $0["respectMedia"] as? Bool == false } == true
                && panel.stateLabel.stringValue.hasPrefix("Заставка включится через"), panel.stateLabel.stringValue)
            _ = await click(panel.mediaCheckbox, label + "«\(Text.screensaverRespectMedia)» on again")
        }
        // The agent names the program that keeps the display awake (`caffeinate` is one).
        agent.setMediaPlaying(true, heldBy: ["caffeinate"])
        await model.refresh(includeJob: false)
        await settle()
        check(label + "the program that keeps the display awake is named", panel.stateLabel.stringValue == "Не включится: идёт видео (дисплею не даёт уснуть: caffeinate).",
              panel.stateLabel.stringValue)
        agent.setMediaPlaying(false)
        // A power rule: the agent says `battery` for both rules; the pause reasons tell which.
        agent.setPowerHolds(["low-power"])
        await model.refresh(includeJob: false)
        await settle()
        let lowPowerLine = panel.stateLabel.stringValue
        agent.setPowerHolds(["battery"])
        await model.refresh(includeJob: false)
        await settle()
        let batteryLine = panel.stateLabel.stringValue
        check(label + "blockedBy battery is worded after the rule that holds: Low Power Mode is not called the battery",
              lowPowerLine.contains("режим энергосбережения") && !lowPowerLine.contains("аккумулятор") && lowPowerLine.contains(Text.ruleLabel(.lowPowerMode))
                && batteryLine.contains("от аккумулятора") && batteryLine.contains(Text.ruleLabel(.onBattery)) && panel.showNowButton.isEnabled,
              "\(lowPowerLine) | \(batteryLine)")
        agent.setPowerHolds([])
        // The screen is locked: nothing starts, «Показать сейчас» cannot be pressed (the agent
        // refuses a start for it), and a refusal that comes anyway is in Russian.
        agent.setScreensaverBlock("locked")
        await model.refresh(includeJob: false)
        await settle()
        let lockedLine = panel.stateLabel.stringValue
        check(label + "while the screen is locked: «Не включится: экран заблокирован.», and «Показать сейчас» is disabled with the reason",
              lockedLine == "Не включится: экран заблокирован." && !panel.showNowButton.isEnabled
                && panel.showNowButton.toolTip == Text.screensaverCannotShow("экран заблокирован"), "\(lockedLine) | \(panel.showNowButton.toolTip ?? "no tip")")
        model.perform(.showScreensaver)
        await settle()
        let reply = agent.lastRequest(named: "screensaver")
        check(label + "a start the agent refuses (the screen locked meanwhile) is reported with the agent's code in Russian",
              reply?["action"] as? String == "start" && isError && messageText.hasPrefix(Text.agentCodeMeaning("screensaver-blocked") ?? "?"), messageText)
        agent.setScreensaverBlock(nil)
        await model.refresh(includeJob: false)
        await settle()
        if await click(panel.showNowButton, label + "«Показать сейчас»") {
            check(label + "«Показать сейчас» sends screensaver start, and the sheet says «показывается»",
                  agent.lastRequest(named: "screensaver")?["action"] as? String == "start" && panel.stateLabel.stringValue == "Заставка показывается."
                    && !panel.showNowButton.isEnabled && panel.showNowButton.toolTip == Text.screensaverAlreadyShown && messageText == Text.screensaverStarted,
                  panel.stateLabel.stringValue)
            await settleOffscreen(panel)
            picture("seven-screensaver-active", view: panel)
        }
        agent.endScreensaverByInput()
        await model.refresh(includeJob: false)
        await settle()
        check(label + "the first input ends it, and the countdown starts again", panel.stateLabel.stringValue == "Заставка включится через 5 мин."
            && panel.showNowButton.isEnabled, panel.stateLabel.stringValue)
        // An agent without `screensaver`.
        agent.setCapability("screensaver", listed: false)
        await model.refresh(includeJob: false)
        await settle()
        let sentNow = agent.requests.count
        model.perform(.showScreensaver)
        await settle()
        check(label + "without the capability screensaver every control is absent, the reason is written, and nothing is sent",
              panel.enabledCheckbox.isHidden && panel.minutesField.superview?.isHidden == true && panel.sourcePopup.superview?.isHidden == true
                && panel.mediaCheckbox.isHidden && panel.showNowButton.superview?.isHidden == true && panel.stateLabel.isHidden
                && !panel.reasonLabel.isHidden && panel.reasonLabel.stringValue == Text.screensaverNotInAgent
                && agent.requests.count == sentNow && messageText == Text.screensaverNotInAgent, panel.reasonLabel.stringValue)
        await settleOffscreen(panel)
        picture("seven-screensaver-without", view: panel)
        agent.setCapability("screensaver", listed: true)
        await model.refresh(includeJob: false)
        await settle()
        _ = await click(panel.enabledCheckbox, label + "the switch «\(Text.screensaverEnable)» off")
        check(label + "the switch off: «выключена»", panel.stateLabel.stringValue == "Заставка выключена." && sentSettings()?["enabled"] as? Bool == false, panel.stateLabel.stringValue)
        await minutesTypedSteps(agent: agent, sheet: sheet, label: label)
    }

    /// «Через» typed through the field editor, as the owner types: Return belongs to «Готово»
    /// (its key equivalent) and a click on «Готово» does not take the focus from the field; the
    /// typed minutes are sent all the same, once, and the field shows the agent's value when the
    /// sheet opens again. The sheet's window is never put on screen; the Return is handed to its
    /// own performKeyEquivalent, nothing is posted to the system.
    private func minutesTypedSteps(agent: SelfTestAgent, sheet: ScreensaverSheetController, label: String) async {
        let panel = sheet.panel
        func sentMinutes() -> [Int] {
            agent.requests.compactMap { line -> Int? in
                guard let data = line.data(using: .utf8), let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      object["request"] as? String == "set-screensaver" else { return nil }
                return (object["screensaver"] as? [String: Any])?["idleMinutes"] as? Int
            }
        }
        func type(_ text: String) -> Bool {
            guard sheet.window.makeFirstResponder(panel.minutesField), let editor = panel.minutesField.currentEditor() as? NSTextView else { return false }
            editor.selectAll(nil)
            editor.insertText(text, replacementRange: editor.selectedRange())
            return panel.minutesField.stringValue == text || editor.string == text
        }
        let before = sentMinutes().count
        let typed = type("15")
        let returnKey = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                         windowNumber: sheet.window.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
                                         isARepeat: false, keyCode: 36)
        let tookReturn = returnKey.map { sheet.window.performKeyEquivalent(with: $0) } ?? false
        await settle()
        let afterReturn = Array(sentMinutes().dropFirst(before))
        check(label + "«Через» typed with the keyboard, then Return: «Готово» takes the Return, closes the sheet, and the 15 minutes are sent once",
              typed && tookReturn && !sheet.isOpen && afterReturn == [15] && panel.minutesField.currentEditor() == nil && !model.wantsWallpaperChoices,
              "typed \(typed), Return taken \(tookReturn), sent \(afterReturn)")
        guard await click(window.screensaverButton, label + "«Заставка» opens again") else { return }
        check(label + "opened again, «Через» shows what the agent has, not a text left in an editor",
              sheet.isOpen && panel.minutesField.stringValue == "15" && panel.minutesStepper.integerValue == 15 && panel.minutesField.currentEditor() == nil,
              panel.minutesField.stringValue)
        // Typed, then «Готово» clicked with the mouse (the button does not take the focus).
        let typedAgain = type("7")
        panel.doneButton.performClick(nil)
        await settle()
        let afterClick = Array(sentMinutes().dropFirst(before))
        check(label + "«Через» typed, then «Готово» clicked: the 7 minutes are sent and «Готово» closes «Заставка»",
              typedAgain && !sheet.isOpen && afterClick == [15, 7] && !model.wantsWallpaperChoices, "sent \(afterClick)")
    }

    /// The two sheets against the agent of this bundle, as far as it lists the capabilities.
    /// Nothing is changed in it: only what it reports is drawn.
    private func incrementSevenBundled() async {
        let label = "increment 7, the bundled agent: "
        window.showMonitors(nil)
        await settle()
        if let panel = window.monitorsSheet?.panel {
            let displays = model.displays
            if model.snapshot?.can("layout") == true {
                check(label + "«Мониторы» draws the displays the agent reports, to scale from their frames, with the layout it reports",
                      !displays.isEmpty && displays.allSatisfy { $0.frame != nil && $0.uuid != nil && $0.pixels != nil } && panel.arrangement.positionsKnown
                        && panel.arrangement.placed.count == displays.count && panel.shownLayout.map(\.rawValue) == model.snapshot?.layout,
                      displays.map { "\($0.name) \($0.frame.map { "\(Int($0.x)),\(Int($0.y)) \(Int($0.width))×\(Int($0.height))" } ?? "no frame")" }.joined(separator: "; "))
            } else {
                check(label + "without the capability layout the three choices are absent and the reason is written",
                      DisplayLayout.allCases.allSatisfy { panel.layoutButtons[$0]?.isHidden == true } && panel.layoutReasonLabel.stringValue == Text.layoutNotInAgent, "")
                skip(label + "the layouts against the bundled agent", "it does not list the capability layout (it lists: \(model.snapshot?.capabilities?.joined(separator: ", ") ?? "nothing"))")
            }
            await settleOffscreen(panel)
            picture("monitors-bundled", view: panel)
        }
        window.closeMonitors()
        window.showScreensaver(nil)
        await settle()
        if let panel = window.screensaverSheet?.panel {
            if model.snapshot?.can("screensaver") == true, let status = model.snapshot?.screensaver {
                check(label + "«Заставка» shows what the agent reports, in words", !panel.enabledCheckbox.isHidden
                    && panel.stateLabel.stringValue == model.screensaverView.state && panel.enabledCheckbox.state == (status.enabled == true ? .on : .off)
                    && panel.minutesField.stringValue == "\(status.idleMinutes ?? -1)",
                      panel.stateLabel.stringValue)
            } else if model.snapshot?.can("screensaver") == true {
                check(label + "«Заставка» shows what the agent reports, in words", false, "the agent lists screensaver and reports no state.screensaver")
            } else {
                check(label + "without the capability screensaver the controls are absent and the reason is written",
                      panel.enabledCheckbox.isHidden && panel.reasonLabel.stringValue == Text.screensaverNotInAgent, "")
                skip(label + "the screensaver against the bundled agent", "it does not list the capability screensaver")
            }
            await settleOffscreen(panel)
            picture("screensaver-bundled", view: panel)
        }
        window.closeScreensaver()
    }

    // MARK: - The restart rule

    /// An agent that lists `restart-safe` runs under a job with the restart rule: killed, it is
    /// started again by launchd and shows its wallpaper again.
    private func restartFlow(clipItem: LibraryEntry) async {
        let name = "launchd starts a killed agent again, and the wallpaper comes back"
        guard model.snapshot?.can("restart-safe") == true, jobManager.loaded()?.restartsOnFailure == true, let pid = model.snapshot?.pid else {
            skip(name, "this agent does not list the capability restart-safe, so its job has no restart rule")
            return
        }
        window.targetPopup.selectItem(withTag: -1)
        window.grid.select(itemID: clipItem.id)
        _ = await click(window.applyButton, "apply before the kill")
        let source = model.displays.first?.wallpaper?.source
        kill(pid, SIGKILL)
        var back: Int32?
        for _ in 0..<120 where back == nil {
            try? await Task.sleep(nanoseconds: 250_000_000)
            await model.refresh(includeJob: true)
            if let now = model.snapshot?.pid, now != pid, model.displays.first?.wallpaper != nil { back = now }
        }
        await settle()
        let job = jobManager.loaded()
        check(name, back != nil && job?.pid == back && job?.restartsOnFailure == true && model.displays.first?.wallpaper?.source == source
            && ProcessInspector.parent(of: back ?? 0) == 1 && model.snapshot?.restoreSkipped == nil,
              "killed pid \(pid); launchd started pid \(back ?? 0); shows \(model.displays.first?.wallpaper?.title ?? "nothing")")
        // launchd handed the hook to the new process as well: the wallpaper that came back is not seen either.
        if back != nil {
            checkHidden("after launchd started it again")
            checkWindowsBelowTheDesktop("the wallpaper that came back after the kill sits below the desktop picture too")
        }
    }

    // MARK: - Steam, read-only

    /// A fake Steam tree appears piece by piece; the regular look and the button import from it.
    private func steamFlows(clip: URL, sceneItem: LibraryEntry) async {
        let paths = delegate.paths
        let steamRoot = SelfTestWorld.steamRoot(paths: paths)
        let itemA = SelfTestWorld.makeWorkshopItem("9001", title: "Selftest: закат над морем", clip: clip, paths: paths)
        let depot = SelfTestWorld.makeBaseDepot(clip: clip, paths: paths)
        SelfTestWorld.age(itemA, seconds: 7200)
        SelfTestWorld.age(depot, seconds: 7200)
        // Written this moment: a download that is still arriving.
        let itemB = SelfTestWorld.makeWorkshopItem("9004", title: "Selftest: ещё загружается", clip: clip, paths: paths)
        let steamBefore = SelfTestWorld.fingerprint(steamRoot)
        let presentBefore = model.presentCount

        // The first look sees them and takes nothing yet: a download is imported when the next
        // look finds it unchanged.
        await steamLook()
        check("the status line counts what Steam has downloaded",
              model.steam.steamFound && model.steam.readyItems == 1 && model.steam.baseReady && model.steam.arriving.count == 1
                && model.presentCount == presentBefore
                && window.steamLabel.stringValue == "Steam найден · базовые файлы Wallpaper Engine: нет · ждут импорта: 2 (обоев 1 и базовые файлы) · загружаются: 1",
              window.steamLabel.stringValue)
        await showContent()
        // Since increment 5 the line says why a folder is not taken yet (LibraryKit's reasons).
        check("the live line shows what is arriving, and why it is not taken yet",
              window.contentPanel.liveLabel.stringValue.contains("Ещё не взято из папок Steam: обои 9004")
                && window.contentPanel.liveLabel.stringValue.contains("Причина: файлы менялись")
                && window.contentPanel.liveLabel.stringValue.contains("Готово к импорту: 2"), window.contentPanel.liveLabel.stringValue)
        picture("steam-arriving")

        // The second look imports the base files (provisionally: no end was logged) and the wallpaper.
        await steamLook()
        let taken = entry("9001")
        var provisional = false
        if case .provisional = model.base { provisional = true }
        check("the regular look imports finished downloads by itself",
              taken?.isPresent == true && taken?.origin == .workshop && taken?.title == "Selftest: закат над морем" && provisional && !isError
                && model.presentCount == presentBefore + 2 && messageText.contains(Text.steamTookItems(["Selftest: закат над морем"]))
                && messageText.contains(Text.steamTookBase(provisional: true, stockItems: 1)),
              messageText)
        check("the base files are named as taken provisionally",
              window.steamLabel.stringValue.hasPrefix("Steam найден · базовые файлы Wallpaper Engine: взяты предварительно · ждут импорта: 0")
                && window.contentPanel.baseStateLabel.stringValue == Text.baseStateLine(model.base)
                && FileManager.default.fileExists(atPath: model.library.environment.libraryRoot.appendingPathComponent("base/assets/shaders/genericimage2.frag").path)
                && !FileManager.default.fileExists(atPath: model.library.environment.libraryRoot.appendingPathComponent("base/bin").path),
              window.steamLabel.stringValue)
        picture("steam-imported-provisional")
        await showPane(.library)
        check("the stock wallpaper of the base files is in the grid", entry(titled: "Selftest: стандартные волны")?.origin == .stock, "")

        // A scene with a provisional base: named as a possible reason when the agent fails to load it.
        await applyRefusedScene(sceneItem, name: "a refused scene: the agent's words and the provisional base files", socket: paths.socket.path)

        // Steam logs the end of the depot download: the copy is no longer provisional.
        SelfTestWorld.logDepotEnd(paths: paths)
        if await click(window.steamImportButton, "import from Steam after the end was logged") {
            check("a logged end makes the base files final", model.base == .present && messageText.contains(Text.steamBaseConfirmed)
                && messageText.contains(Text.steamArrivingCount(1))
                && window.steamLabel.stringValue.hasPrefix("Steam найден · базовые файлы Wallpaper Engine: в библиотеке · ждут импорта: 0 · загружаются: 1"),
                  "\(messageText) | \(window.steamLabel.stringValue)")
        }
        // The download that was arriving has finished: the button takes it at once.
        SelfTestWorld.age(itemB, seconds: 600)
        if await click(window.steamImportButton, "import from Steam") {
            check("the button imports what has finished", entry("9004")?.isPresent == true && !isError
                && messageText.contains(Text.steamTookItems(["Selftest: ещё загружается"])) && model.steam.arriving.isEmpty && model.steam.waitingCount == 0,
                  messageText)
        }
        // What came from Steam is a real wallpaper: the agent plays our copy of it.
        if let taken = entry("9001") {
            window.targetPopup.selectItem(withTag: -1)
            window.grid.select(itemID: taken.id)
            if await click(window.applyButton, "apply a wallpaper imported from Steam") {
                let shown = model.displays.first?.wallpaper
                check("apply a wallpaper imported from Steam", !isError && shown?.title == "Selftest: закат над морем"
                    && shown?.source == taken.folderPath && taken.folderPath?.contains("/library/items/9001") == true, messageText)
            }
        }
        var touched = SelfTestWorld.fingerprint(steamRoot)
        // The log was written by the self-test itself, after the first reading.
        touched.removeAll { $0.hasPrefix("/logs") }
        var expected = steamBefore
        // Ageing the second download changed its times; everything else must be as it was.
        expected.removeAll { $0.contains("/9004") }
        touched.removeAll { $0.contains("/9004") }
        let differing = Set(touched).symmetricDifference(expected).sorted().prefix(4).joined(separator: " ; ")
        check("nothing in the Steam tree was changed by the imports", touched == expected && !expected.isEmpty,
              "\(expected.count) entries compared\(differing.isEmpty ? "" : "; differing: \(differing)")")
        picture("steam-imported")
    }

    // MARK: - Wanted lists

    private func wantedFlows(copied: () -> [String]) async {
        let panel = window.contentPanel
        await showContent()

        // A collection typed into the field, read through the (stubbed) Web API; titles, sizes
        // and pictures follow by themselves.
        panel.collectionField.stringValue = "https://steamcommunity.com/sharedfiles/filedetails/?id=\(SelfTestWeb.collectionID)"
        if await click(panel.importCollectionButton, "import a collection") {
            let forest = entry("9002")
            check("import a collection", model.wanted.lists.map(\.name) == ["collection-900"] && model.wanted.lists.first?.itemCount == 3
                && model.wanted.lists.first?.presentCount == 1 && forest?.isPresent == false && !isError
                && messageText.hasPrefix(Text.wantedImported(list: "коллекция 900", total: 3, added: 3, present: 1)), messageText)
            check("titles, sizes and pictures come from the Workshop", forest?.title == "Selftest: туманный лес" && forest?.kind == .scene
                && forest?.sizeBytes == 3 << 20 && forest?.previewPath?.hasSuffix("/cache/previews/9002.png") == true
                && entry("9003")?.notPublic == true && model.progress == nil,
                  "\(forest?.title ?? "?"), \(forest?.sizeBytes ?? -1) bytes, preview \(forest?.previewPath ?? "none")")
        }
        picture("wanted-collection")
        await showPane(.library)
        await choose(window.presencePopup, index: LibraryFilter.Presence.missing.rawValue)
        check("wanted wallpapers are tiles that say not downloaded", Set(model.items.map(\.id)) == ["9002", "9003"]
            && window.countLabel.stringValue.contains("не загружено: 2"), window.countLabel.stringValue)
        picture("not-downloaded-tiles")
        window.grid.select(itemID: "9002")
        check("a wallpaper that is not downloaded cannot be applied", !window.applyButton.isEnabled && window.copyCommandButton.isEnabled)
        if await click(window.copyCommandButton, "copy the command of a chosen wallpaper") {
            check("copy the command of a chosen wallpaper", copied().last == "workshop_download_item 431960 9002\n" && !isError, copied().last ?? "nothing")
        }
        if let forest = entry("9002") {
            window.grid.onActivate?(forest)
            await settle()
            // Increment 11, stage A: a double click on a tile without files subscribes. The page of
            // the file is asked of his Steam client (recorded by the self-test's opener, never opened).
            check("a double-click on it subscribes: his Steam client is asked to show the page of the file", !isError
                && messageText == Text.subscribeAsked("Selftest: туманный лес", opened: true, pageWanted: true), messageText)
        }
        await choose(window.presencePopup, index: LibraryFilter.Presence.all.rawValue)

        // A text file with ids, while there is no network: a clear message, and nothing is lost.
        let list = output.appendingPathComponent("wanted-ids.txt")
        try? Data("9005\nworkshop_download_item 431960 9006\n# комментарий\nэто не номер\n".utf8).write(to: list)
        SelfTestWeb.offline = true
        window.importWantedFiles([list])
        await settle()
        check("a text list is imported and being offline is said", model.wanted.lists.map(\.name) == ["collection-900", "manual"]
            && entry("9005")?.isPresent == false && isError && messageText.contains(Text.wantedRejectedLines(1))
            && messageText.contains("Нет связи с Мастерской Steam") && model.wanted.needingMetadata == 2, messageText)
        await showContent()
        picture("wanted-offline")
        SelfTestWeb.offline = false
        if await click(panel.refreshMetadataButton, "refresh metadata") {
            check("refresh metadata with progress shown", !isError && entry("9005")?.title == "Selftest: ночной город" && entry("9006")?.sizeBytes == 7 << 30
                && model.wanted.needingMetadata == 0 && model.wanted.needingPreviews == 0 && messageText.contains(Text.metadataDone(asked: 2, answered: 2, notPublic: 0, unanswered: 0)),
                  messageText)
        }

        // The plan: count, total size, and what fits above the free-space floor.
        SelfTestWorld.space.free = 10 << 30
        model.perform(.reloadLibrary)
        await settle()
        let wanted = model.wanted
        check("the plan counts what is wanted and what fits",
              wanted.wantedCount == 3 && wanted.wantedBytes == (3 << 20) + (40 << 20) + (7 << 30) && wanted.unknownSizeCount == 0
                && wanted.unavailableCount == 1 && wanted.availableBytes == 5 << 30 && wanted.fitCount == 2 && wanted.fitBytes == 43 << 20
                && panel.summaryLabel.stringValue == Text.wantedSummaryText(wanted) && panel.summaryLabel.stringValue.contains("Помещается сейчас: 2 из 3"),
              panel.summaryLabel.stringValue.replacingOccurrences(of: "\n", with: " | "))
        picture("wanted-plan")
        // The whole panel at its full height: the scroll view shows only the upper part of it.
        window.contentPanel.document.layoutSubtreeIfNeeded()
        picture("getting-content-whole-panel", view: window.contentPanel.document)
        if await click(panel.copyPlanButton, "copy the commands of the plan") {
            check("copy the commands of the plan: scenes first, what does not fit is left out",
                  copied().last == "workshop_download_item 431960 9002\nworkshop_download_item 431960 9005\n"
                    && messageText == Text.copiedPlanCommands(2, bytes: 43 << 20), copied().last?.replacingOccurrences(of: "\n", with: " | ") ?? "nothing")
        }
        // A favourite goes first.
        await showPane(.library)
        window.grid.select(itemID: "9005")
        _ = await click(window.favouriteCheckbox, "mark a wanted wallpaper as favourite")
        panel.batchPopup.selectItem(withTag: 1)
        if await click(panel.copyPlanButton, "copy one command: the favourite first") {
            check("copy one command: the favourite first", copied().last == "workshop_download_item 431960 9005\n" && panel.batchSize == 1, copied().last ?? "nothing")
        }
        // Several chosen tiles: one line each, whatever their size.
        window.grid.select(itemIDs: ["9002", "9006", "9001"])
        if await click(window.copyCommandButton, "copy the commands of chosen wallpapers") {
            // In the order of the grid (by title): the ocean before the forest; the one that is here is left out.
            check("copy the commands of chosen wallpapers", copied().last == "workshop_download_item 431960 9006\nworkshop_download_item 431960 9002\n"
                && messageText == Text.copiedItemCommands(2, skipped: 1) && window.copyCommandButton.title == Text.buttonCopyDownloadCommands(2),
                  copied().last?.replacingOccurrences(of: "\n", with: " | ") ?? "nothing")
        }
        // The whole list as a file; never inside a Steam folder.
        let saved = output.appendingPathComponent("steam-console-commands.txt")
        try? FileManager.default.removeItem(at: saved)
        window.saveCommands(to: saved)
        await settle()
        check("save the list of commands", (try? String(contentsOf: saved, encoding: .utf8))
            == "workshop_download_item 431960 9005\nworkshop_download_item 431960 9002\nworkshop_download_item 431960 9006\n" && !isError, messageText)
        let inSteam = SelfTestWorld.steamRoot(paths: delegate.paths).appendingPathComponent("commands.txt")
        window.saveCommands(to: inSteam)
        await settle()
        check("nothing is written into a Steam folder", isError && !FileManager.default.fileExists(atPath: inSteam.path), messageText)

        // Steam downloads one of them: the import takes it and the tile becomes a real wallpaper.
        let clip = URL(fileURLWithPath: entry("9001")?.folderPath ?? "").appendingPathComponent("loop.mp4")
        let arrived = SelfTestWorld.makeWorkshopItem("9002", title: "Selftest: туманный лес", clip: clip, paths: delegate.paths)
        SelfTestWorld.age(arrived, seconds: 600)
        await steamLook()
        await steamLook()
        let forest = entry("9002")
        check("a downloaded wanted wallpaper becomes a real one", forest?.isPresent == true && forest?.folderPath != nil && forest?.kind == .video
            && model.wanted.wantedCount == 2 && messageText.contains(Text.steamTookItems(["Selftest: туманный лес"])), messageText)
        picture("wanted-arrived")
        SelfTestWorld.space.free = 100 << 30

        // A record without files is dropped without a question; a list is deleted after one.
        window.grid.select(itemID: "9003")
        check("a record without files is dropped, not deleted", window.removeButton.title == Text.buttonDropRecord)
        if await click(window.removeButton, "drop a record") {
            check("drop a record", entry("9003") == nil && messageText == Text.removedRecords(1) && model.wanted.lists.first?.itemCount == 2, messageText)
        }
        window.confirm = { _, decide in decide(true) }
        window.deleteWantedList("manual")
        await settle()
        // 9005 is a favourite and stays; 9006 was only on that list and goes.
        check("delete a wanted list", model.wanted.lists.map(\.name) == ["collection-900"] && entry("9006") == nil && entry("9005") != nil
            && messageText == Text.wantedListDeleted("manual", droppedTiles: 1), messageText)
    }

    // MARK: - Removing

    private func removalFlows(refusedItem: LibraryEntry?) async {
        var asked: [Confirmation] = []
        var answer = false
        window.confirm = { question, decide in
            asked.append(question)
            decide(answer)
        }
        // A local item: asked first; declined, nothing goes; accepted, our copy goes and the source stays.
        if let refusedItem, let folder = refusedItem.folderPath {
            let source = delegate.paths.supportDirectory.appendingPathComponent("selftest-application-item/project.json")
            window.grid.select(itemID: refusedItem.id)
            let count = model.items.count
            if await click(window.removeButton, "remove asks first") {
                check("remove asks first", asked.last?.title == Text.confirmRemoveTitle([refusedItem.title]) && asked.last?.button == Text.confirmRemoveButton
                    && model.items.count == count && FileManager.default.fileExists(atPath: folder), asked.last?.text ?? "no question")
            }
            answer = true
            if await click(window.removeButton, "remove a wallpaper") {
                check("remove deletes our copy only", entry(refusedItem.id) == nil && !FileManager.default.fileExists(atPath: folder)
                    && FileManager.default.fileExists(atPath: source.path) && !isError && messageText.hasPrefix("Удалено из библиотеки (1)"), messageText)
            }
        }
        // A Workshop item: the copy goes, the tile stays as not downloaded, and Steam's copy is not
        // pulled in again by itself; it comes back when it is asked for.
        if let sunset = entry("9001"), let folder = sunset.folderPath {
            window.grid.select(itemID: sunset.id)
            if await click(window.removeButton, "remove a wallpaper that is on a display") {
                check("a removed wallpaper is taken off the display first", model.displays.first?.wallpaper == nil && messageText.contains(Text.removedWasShowing)
                    && !FileManager.default.fileExists(atPath: folder), messageText)
                check("a removed Workshop wallpaper stays as a tile", entry("9001")?.isPresent == false && entry("9001")?.downloadCommand != nil, "")
            }
            if await click(window.steamImportButton, "import after a removal") {
                check("Steam's copy of a removed wallpaper is not pulled in again", entry("9001")?.isPresent == false && model.steam.removedEarlier == 1
                    && messageText.contains(Text.steamRemovedEarlier(1)) && window.steamLabel.stringValue.contains("удалены вами из библиотеки: 1"), messageText)
            }
            // The tile that stayed carries what the owner made for it. Dropping it would take that
            // away for good, so it asks first and names what goes; declined, everything stays.
            window.grid.select(itemID: "9001")
            _ = await click(window.favouriteCheckbox, "mark the remaining tile as favourite")
            _ = await model.library.run { try $0.changeSettings(key: "9001") { $0.soundOn = true } }
            model.perform(.reloadLibraryQuietly)
            await settle()
            window.grid.select(itemID: "9001")
            await settle()
            answer = false
            let questions = asked.count
            check("a record that carries marks is dropped only after a question", window.removeButton.title == Text.buttonDropRecordAsks, window.removeButton.title)
            if await click(window.removeButton, "drop a record that carries marks") {
                let question = asked.count == questions + 1 ? asked.last : nil
                let kept = await saved("9001")
                check("dropping a record with a favourite mark and settings asks and names them",
                      question?.title == Text.confirmDropTitle(["Selftest: закат над морем"]) && question?.button == Text.confirmDropButton
                        && question?.text.contains("отметка «избранное» (1)") == true && question?.text.contains("сохранённые настройки (1)") == true
                        && entry("9001")?.isFavourite == true && kept?.soundOn == true,
                      question?.text ?? "no question was asked; the record is \(entry("9001") == nil ? "gone" : "still there")")
            }
            answer = true
            window.grid.select(itemID: "9001")
            window.importSelectedFromSteam(nil)
            await settle()
            let back = await saved("9001")
            check("it comes back when it is asked for", entry("9001")?.isPresent == true && !isError && model.steam.removedEarlier == 0
                && entry("9001")?.isFavourite == true && back?.soundOn == true, messageText)
            _ = await model.library.run { try $0.changeSettings(key: "9001") { $0.soundOn = nil } }
            window.grid.select(itemID: "9001")
            _ = await click(window.favouriteCheckbox, "take the favourite mark off again")
        }
        // A stock wallpaper belongs to the base files.
        if let stock = entry(titled: "Selftest: стандартные волны") {
            window.grid.select(itemID: stock.id)
            if await click(window.removeButton, "remove a stock wallpaper") {
                check("a stock wallpaper is not removed on its own", entry(stock.id)?.isPresent == true && isError && messageText == Text.failure(.stockItem), messageText)
            }
        }
        picture("after-remove")
    }

    // MARK: - What the review of increment 3 found

    private func writePicture(width: Int, height: Int, to url: URL) -> Bool {
        let image = NSImage(size: NSSize(width: width, height: height), flipped: false) { rect in
            NSGradient(starting: .systemRed, ending: .systemBlue)?.draw(in: rect, angle: 60)
            return true
        }
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
                                            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return false }
        bitmap.size = NSSize(width: width, height: height)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        image.draw(in: NSRect(x: 0, y: 0, width: width, height: height))
        NSGraphicsContext.restoreGraphicsState()
        guard let data = bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.8]) else { return false }
        return (try? data.write(to: url)) != nil
    }

    /// A personal folder named with digits, the sound of a stock wallpaper, leftovers of an
    /// import that was cut short, the bound of the preview cache, and a quit during an import.
    private func reviewFlows(content: URL) async {
        let paths = delegate.paths
        let libraryRoot = model.library.environment.libraryRoot
        let itemsFolder = libraryRoot.appendingPathComponent("items", isDirectory: true)
        await showPane(.library)

        // A folder of the owner's that happens to be named with digits is his own wallpaper, not
        // Workshop item 2024: no download command, and it goes entirely when removed.
        let personal = paths.supportDirectory.appendingPathComponent("selftest-own/2024", isDirectory: true)
        try? FileManager.default.createDirectory(at: personal, withIntermediateDirectories: true)
        try? Data(#"{"type":"video","file":"small-vp8.webm","title":"Selftest: свой ролик 2024"}"#.utf8).write(to: personal.appendingPathComponent("project.json"))
        try? FileManager.default.copyItem(at: content.appendingPathComponent("small-vp8.webm"), to: personal.appendingPathComponent("small-vp8.webm"))
        window.addURLs([personal])
        await settle()
        let own = entry(titled: "Selftest: свой ролик 2024")
        check("a personal folder named with digits is a local wallpaper", own?.origin == .local && own?.id.hasPrefix("local-") == true
            && own?.workshopID == nil && entry("2024") == nil && !isError, "key \(own?.id ?? "none"), origin \(own?.origin.rawValue ?? "none"); \(messageText)")

        // The Sound switch of a display row is saved for a stock wallpaper too.
        if let stock = entry(titled: "Selftest: стандартные волны"), model.snapshot != nil {
            window.targetPopup.selectItem(withTag: -1)
            window.grid.select(itemID: stock.id)
            if await click(window.applyButton, "apply a stock wallpaper"), let row = window.displayRows.first {
                row.soundCheckbox.state = .on
                _ = await act(row.soundCheckbox)
                let kept = await saved(stock.id)
                check("the Sound switch of a display is saved for a stock wallpaper", kept?.soundOn == true && !isError
                    && model.displays.first?.wallpaper?.muted == false, "saved soundOn \(String(describing: kept?.soundOn)); \(messageText)")
                row.soundCheckbox.state = .off
                _ = await act(row.soundCheckbox)
            }
        } else {
            skip("the Sound switch of a display is saved for a stock wallpaper", "no stock wallpaper or no agent in this run")
        }

        // What an import that was killed left: half a copy (removed) and a complete copy that was
        // never recorded (back in the grid). "Обновить" clears it up and says so.
        var dead: Int32 = 99_990
        while dead > 90_000, !(kill(dead, 0) != 0 && errno == ESRCH) { dead -= 1 }
        let half = itemsFolder.appendingPathComponent(".staging-\(dead)-5e1f7e57", isDirectory: true)
        try? FileManager.default.createDirectory(at: half, withIntermediateDirectories: true)
        try? Data(repeating: 7, count: 4096).write(to: half.appendingPathComponent("half.mp4"))
        let orphanKey = "local-" + UUID().uuidString.lowercased()
        let orphan = itemsFolder.appendingPathComponent(orphanKey, isDirectory: true)
        try? FileManager.default.createDirectory(at: orphan, withIntermediateDirectories: true)
        try? Data(#"{"type":"video","file":"small-vp8.webm","title":"Selftest: прерванный импорт"}"#.utf8).write(to: orphan.appendingPathComponent("project.json"))
        try? FileManager.default.copyItem(at: content.appendingPathComponent("small-vp8.webm"), to: orphan.appendingPathComponent("small-vp8.webm"))
        if await click(window.reloadButton, "reload after a killed import") {
            let adopted = entry(orphanKey)
            check("leftovers of a killed import are cleared up on reload", !FileManager.default.fileExists(atPath: half.path)
                && adopted?.isPresent == true && adopted?.title == "Selftest: прерванный импорт" && !isError
                && messageText.hasPrefix(Text.recovered(RecoveryReport(removedLeftovers: 1, adopted: ["Selftest: прерванный импорт"]))),
                  messageText)
        }

        // The preview cache: pictures no larger than a tile needs, and a strict bound on what is kept.
        let pictures = output.appendingPathComponent("thumbnail-bound", isDirectory: true)
        try? FileManager.default.removeItem(at: pictures)
        try? FileManager.default.createDirectory(at: pictures, withIntermediateDirectories: true)
        let first = pictures.appendingPathComponent("preview-000.jpg")
        if writePicture(width: 512, height: 512, to: first) {
            // Enough pictures to fill the cache past its limit, whatever the limit is (1.1.1
            // touch-up: 160 MB, every animated preview plays).
            let perPicture = ThumbnailStore.makeThumbnail(path: first.path).map(ThumbnailStore.cost(of:)) ?? 0
            // The cache is bounded by bytes and by number: past both.
            let count = perPicture > 0 ? max(ThumbnailStore.costLimit / perPicture, ThumbnailStore.countLimit) + 12 : 300
            var files = [first.path]
            for index in 1..<count {
                let copy = pictures.appendingPathComponent(String(format: "preview-%03d.jpg", index))
                try? FileManager.default.copyItem(at: first, to: copy)
                files.append(copy.path)
            }
            let made = ThumbnailStore.makeThumbnail(path: first.path)
            let store = ThumbnailStore()
            for file in files {
                _ = store.image(for: file) { _ in }
                // One at a time, so that the order of use is the order of the files (a busy Mac
                // may take its time over one picture).
                for _ in 0..<4000 where store.pendingCount > 0 { try? await Task.sleep(nanoseconds: 5_000_000) }
            }
            let each = made.map(ThumbnailStore.cost(of:)) ?? 0
            check("previews are made no larger than a tile needs", made?.width == ThumbnailStore.maxPixelSize && made?.height == ThumbnailStore.maxPixelSize,
                  "a 512x512 picture becomes \(made?.width ?? 0)x\(made?.height ?? 0), \(each / 1024) KB in memory")
            check("the preview cache keeps a bounded amount", each > 0 && count > ThumbnailStore.countLimit && each * count > ThumbnailStore.costLimit
                && store.cachedBytes <= ThumbnailStore.costLimit && store.cachedCount == min(ThumbnailStore.costLimit / each, ThumbnailStore.countLimit)
                && !store.isCached(files[0]) && store.isCached(files[count - 1]),
                  "\(count) pictures of \(each / 1024) KB shown; kept \(store.cachedCount) (\(store.cachedBytes >> 20) MB of at most \(ThumbnailStore.costLimit >> 20) MB)")
        } else {
            check("the preview cache keeps a bounded amount", false, "the test picture could not be written")
        }
        try? FileManager.default.removeItem(at: pictures)

        // A quit in the middle of an import is held back until the copy is in the library; then
        // the application ends by itself. (The request is refused once here, to go on.)
        let late = paths.supportDirectory.appendingPathComponent("selftest-late-item", isDirectory: true)
        try? FileManager.default.createDirectory(at: late, withIntermediateDirectories: true)
        try? Data(#"{"type":"video","file":"small-vp8.webm","title":"Selftest: импорт при выходе"}"#.utf8).write(to: late.appendingPathComponent("project.json"))
        try? FileManager.default.copyItem(at: content.appendingPathComponent("small-vp8.webm"), to: late.appendingPathComponent("small-vp8.webm"))
        interceptedQuit = nil
        delegate.terminationInterceptor = { [weak self] source in
            self?.interceptedQuit = source
            return false
        }
        SelfTestWorld.space.hold()
        window.addURLs([late])
        for _ in 0..<800 where !SelfTestWorld.space.isHolding { try? await Task.sleep(nanoseconds: 25_000_000) }
        let importHeld = SelfTestWorld.space.isHolding && model.fileWorkRunning
        // Closing the window, as a click on its close button asks.
        let mayClose = window.windowShouldClose(window.window)
        let saidWhy = messageText == Text.quitWaitsForFileWork
        // Nothing ends while the copy is under way.
        try? await Task.sleep(nanoseconds: 300_000_000)
        let quitBeforeEnd = interceptedQuit
        let stagedDuring = ((try? FileManager.default.contentsOfDirectory(atPath: itemsFolder.path)) ?? []).filter { $0.hasPrefix(".staging-") }
        check("closing the window during an import is held back", importHeld && !mayClose && saidWhy && model.quitHeld && quitBeforeEnd == nil
            && delegate.log.tail().contains(Text.logQuitHeld) && entry(titled: "Selftest: импорт при выходе") == nil,
              "import under way: \(importHeld); may close: \(mayClose); half-made copies in the library: \(stagedDuring.count); message: \(messageText)")
        SelfTestWorld.space.release()
        for _ in 0..<800 where interceptedQuit == nil { try? await Task.sleep(nanoseconds: 25_000_000) }
        await settle()
        let stagedAfter = ((try? FileManager.default.contentsOfDirectory(atPath: itemsFolder.path)) ?? []).filter { $0.hasPrefix(".staging-") }
        let arrived = entry(titled: "Selftest: импорт при выходе")
        check("the application ends by itself once the import is in the library", interceptedQuit == Text.logQuitInternal && arrived?.isPresent == true
            && stagedAfter.isEmpty && !model.quitHeld && !model.fileWorkRunning && delegate.log.tail().contains(Text.logQuitResumed),
              "quit request after the import: \(interceptedQuit ?? "none"); imported: \(arrived?.isPresent == true); half-made copies left: \(stagedAfter.count)")
        delegate.terminationInterceptor = nil
        interceptedQuit = nil
    }

    // MARK: - Both scene engines through the bundled agent

    /// The synthetic scene is applied through the bundled agent once with every engine whose host
    /// lies next to the agent, named in the engine choice of the settings panel. Skipped, with a
    /// line that says why, for an agent that does not list `scene-engines`.
    private func bundledEnginesFlow(clip: LibraryEntry) async {
        let name = "a synthetic scene is applied through the bundled agent with each engine by name"
        guard model.snapshot?.can("scene-engines") == true else {
            skip(name, "the bundled agent does not list the capability scene-engines (it lists: \(model.snapshot?.capabilities?.joined(separator: ", ") ?? "nothing"))")
            return
        }
        guard model.snapshot?.can("scene") == true,
              let scene = model.items.first(where: { $0.kind == .scene && $0.isPresent && $0.title.hasPrefix("Driftglass test fixture") }) else {
            skip(name, "the agent does not list scene, or the scene fixture is not in the library; see the scene step above")
            return
        }
        let helpers = URL(fileURLWithPath: jobManager.job.program).deletingLastPathComponent()
        let engines = model.snapshot?.sceneEngines ?? []
        var played: [String] = []
        await showPane(.library)
        window.targetPopup.selectItem(withTag: -1)
        window.grid.select(itemID: scene.id)
        guard await click(window.applyButton, name) else { return }
        await chooseForSettings(scene.id)
        for (index, engine) in engines.enumerated() {
            let step = "the bundled agent draws the synthetic scene with the engine \(engine.name)"
            let host = helpers.appendingPathComponent("driftglass-scenehost-\(engine.name)")
            guard FileManager.default.isExecutableFile(atPath: host.path) else {
                if engine.available {
                    check(step, false, "the agent calls the engine available, and no driftglass-scenehost-\(engine.name) lies next to it")
                } else {
                    skip(step, "no driftglass-scenehost-\(engine.name) next to the agent (\(helpers.path)), and the agent says so")
                }
                continue
            }
            guard engine.available, settings.enginePopup.numberOfItems > index + 1 else {
                check(step, false, "driftglass-scenehost-\(engine.name) lies next to the agent, and the agent does not offer the engine")
                continue
            }
            settings.enginePopup.selectItem(at: index + 1)
            _ = await act(settings.enginePopup)
            // The scene was set again with this engine: its first frames arrive within moments.
            var block = model.displays.first?.wallpaper?.scene
            for _ in 0..<60 where !(block?.engine == engine.name && (block?.frames ?? 0) >= 1 && (block?.hostPid ?? 0) > 0) {
                try? await Task.sleep(nanoseconds: 250_000_000)
                await model.refresh(includeJob: false)
                block = model.displays.first?.wallpaper?.scene
            }
            await settle()
            let shown = model.displays.first?.wallpaper
            let children = ProcessInspector.children(of: model.snapshot?.pid ?? 0)
            let running = ProcessInspector.executablePath(of: block?.hostPid ?? 0).map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path }
            let ok = shown?.kind == "scene" && shown?.source == scene.folderPath && block?.engine == engine.name && (block?.frames ?? 0) >= 1
                && children.contains(block?.hostPid ?? -1) && running == host.resolvingSymlinksInPath().path
            check(step, ok, "\(messageText) | engine \(block?.engine ?? "?") \(block?.engineVersion ?? ""), frames \(block?.frames ?? 0), host pid \(block?.hostPid ?? 0) running \(running ?? "nothing"), issues \(block?.issues.count ?? -1), unresolved \(block?.unresolved.count ?? -1)")
            if ok { played.append(engine.name) }
            picture("scene-engine-\(engine.name)")
        }
        check(name, !played.isEmpty && played.count == engines.filter { FileManager.default.isExecutableFile(atPath: helpers.appendingPathComponent("driftglass-scenehost-\($0.name)").path) }.count,
              "drawn by: \(played.joined(separator: ", ")); the agent lists: \(engines.map { "\($0.name)\($0.available ? "" : " (not available)")" }.joined(separator: ", "))")
        // Back to the automatic choice, and a video in place of the scene so that no host stays.
        settings.enginePopup.selectItem(at: 0)
        _ = await act(settings.enginePopup)
        window.grid.select(itemID: clip.id)
        _ = await click(window.applyButton, "apply a video after the engines")
    }

    // MARK: - Previews: an animation under the pointer, a frame of a video

    func waitUntil(seconds: Double = 10, _ condition: () -> Bool) async -> Bool {
        let rounds = Int(seconds / 0.05)
        for _ in 0..<rounds where !condition() {
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return condition()
    }

    private func previewFlows(clip: LibraryEntry) async {
        let grid = window.grid
        await showPane(.library)
        await search("")
        // A video that ships no preview picture (the bare video file added at the start) shows a
        // frame of itself; the frame lies in the cache folder of the library, not in the item.
        let frames = model.library.videoFrameDirectory
        if let fresh = entry(clip.id), let video = fresh.videoPath, let folder = fresh.folderPath {
            await search("drift 2560")
            _ = await waitUntil(seconds: 20) { grid.thumbnails.isCached(ThumbnailStore.frameKey(video)) }
            await settle()
            let made = ((try? FileManager.default.contentsOfDirectory(atPath: frames.path)) ?? []).filter { $0.hasSuffix(".jpg") }
            let inItem = ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).sorted()
            let cell = grid.collectionView.item(at: IndexPath(item: 0, section: 0)) as? WallpaperCell
            check("a video without a preview shows a frame of its own video", fresh.previewPath == nil && grid.thumbnails.isCached(ThumbnailStore.frameKey(video))
                && cell?.itemID == fresh.id && cell?.thumbnail.image != nil && made.count >= 1
                && frames.deletingLastPathComponent().lastPathComponent == "cache" && !frames.path.contains("/items/") && inItem == ["drift-2560x1664-30fps-h264.mp4", "project.json"],
                  "frames in \(frames.lastPathComponent): \(made.count); the item folder holds \(inItem)")
            picture("video-frame-as-preview")
        } else {
            check("a video without a preview shows a frame of its own video", false, "the bare video item has a preview or no video path: \(String(describing: entry(clip.id)?.previewPath))")
        }

        // Two wallpapers with an animated preview.gif.
        let source = delegate.paths.supportDirectory.appendingPathComponent("selftest-animated", isDirectory: true)
        let video = URL(fileURLWithPath: clip.folderPath ?? "").appendingPathComponent("drift-2560x1664-30fps-h264.mp4")
        let first = SelfTestWorld.makeAnimatedItem("alpha", title: "Selftest: живое превью один", hue: 0.58, clip: video, in: source)
        let second = SelfTestWorld.makeAnimatedItem("beta", title: "Selftest: живое превью два", hue: 0.08, clip: video, in: source)
        window.addURLs([first, second])
        await settle()
        await search("живое превью")
        guard let one = entry(titled: "Selftest: живое превью один"), let two = entry(titled: "Selftest: живое превью два"),
              let onePath = one.previewPath, let twoPath = two.previewPath else {
            check("an animated preview plays while the pointer is over its tile", false, "the two test wallpapers were not imported: \(messageText)")
            return
        }
        grid.collectionView.layoutSubtreeIfNeeded()
        func cell(_ item: LibraryEntry) -> WallpaperCell? {
            model.items.firstIndex { $0.id == item.id }.flatMap { grid.collectionView.item(at: IndexPath(item: $0, section: 0)) as? WallpaperCell }
        }
        // The tiles were made by the layout just now; their still pictures are read in the background.
        _ = await waitUntil(seconds: 10) { cell(one)?.thumbnail.image != nil && cell(two)?.thumbnail.image != nil }
        // 1.1.1 touch-up (the owner's word): every animated preview in view plays by itself; the
        // pointer starts and stops nothing.
        let playing = await waitUntil(seconds: 10) { (cell(one)?.animator.framesShown ?? 0) >= 4 && (cell(two)?.animator.framesShown ?? 0) >= 2 }
        check("every animated preview in view plays by itself, without the pointer", playing && onePath.hasSuffix("preview.gif") && twoPath.hasSuffix("preview.gif")
            && cell(one)?.thumbnail.animationFrame != nil && cell(two)?.thumbnail.animationFrame != nil
            && grid.thumbnails.isCached(ThumbnailStore.animationKey(onePath)) && grid.thumbnails.cachedBytes <= ThumbnailStore.costLimit,
              "\(cell(one)?.animator.framesShown ?? 0) and \(cell(two)?.animator.framesShown ?? 0) frames drawn; the cache holds \(grid.thumbnails.cachedBytes >> 10) KB of at most \(ThumbnailStore.costLimit >> 20) MB")
        picture("preview-animating")
        // A redraw of the window (the status poll) does not disturb what plays.
        window.render()
        check("a redraw of the window leaves them playing", cell(one)?.animator.isPlaying == true && cell(two)?.thumbnail.animationFrame != nil, "")
        // A tile whose preview is a plain picture plays nothing.
        await search("")
        if let plain = model.items.first(where: { $0.previewPath?.hasSuffix(".png") == true }), let tile = cell(plain) {
            try? await Task.sleep(nanoseconds: 200_000_000)
            check("a still preview has nothing to play", !tile.animator.isPlaying && tile.thumbnail.animationFrame == nil, plain.title)
        }
        // 1.1.1 touch-up (the owner's word, Wallpaper Engine's tile): the empty box at the top right
        // shows under the pointer (and while ticked); the tile has no tip of its own.
        if let playable = model.items.first(where: { $0.isPresent && Text.kindNotPlayable($0.kind, title: $0.title) == nil }),
           let tile = cell(playable), tile.playlistBox.state == .off,
           let enter = NSEvent.enterExitEvent(with: .mouseEntered, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.window.windowNumber,
                                              context: nil, eventNumber: 0, trackingNumber: 0, userData: nil),
           let leave = NSEvent.enterExitEvent(with: .mouseExited, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.window.windowNumber,
                                              context: nil, eventNumber: 0, trackingNumber: 0, userData: nil) {
            let hiddenAtRest = tile.playlistBox.isHidden
            tile.mouseEntered(with: enter)
            let shownUnderPointer = !tile.playlistBox.isHidden
            tile.mouseExited(with: leave)
            check("the box of a tile shows under the pointer only, and the tile shows no tip",
                  hiddenAtRest && shownUnderPointer && tile.playlistBox.isHidden && tile.view.toolTip == nil && !tile.infoText.isEmpty,
                  "\(playable.title): at rest \(hiddenAtRest ? "hidden" : "shown"), under the pointer \(shownUnderPointer ? "shown" : "hidden")")
        } else {
            check("the box of a tile shows under the pointer only, and the tile shows no tip", false, "no playable tile without a tick in view")
        }
    }

    // MARK: - The tab «Мастерская»

    /// A picture of the window with the page of the web view in it. The page is drawn by another
    /// process, so it is asked for as a snapshot and put where the web view lies.
    private func webPicture(_ name: String) async {
        guard let content = window.window.contentView, let web = window.workshopPanel.webView else {
            picture(name)
            return
        }
        content.layoutSubtreeIfNeeded()
        let snapshot: Handoff<NSImage?> = await withCheckedContinuation { continuation in
            web.takeSnapshot(with: nil) { image, _ in continuation.resume(returning: Handoff(value: image)) }
        }
        guard let representation = content.bitmapImageRepForCachingDisplay(in: content.bounds) else {
            check("picture \(name)", false, "the window could not be drawn into a file")
            return
        }
        // The web view is left out of the drawing of the window (with it in the tree the views
        // around the tab come out empty in a picture made this way) and its snapshot is put in.
        let place = web.convert(web.bounds, to: content)
        web.isHidden = true
        content.cacheDisplay(in: content.bounds, to: representation)
        web.isHidden = false
        if let image = snapshot.value, let context = NSGraphicsContext(bitmapImageRep: representation) {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = context
            image.draw(in: place)
            NSGraphicsContext.restoreGraphicsState()
        }
        let file = String(format: "%02d-%@.png", pictures.count + 1, name)
        if let data = representation.representation(using: .png, properties: [:]), (try? data.write(to: output.appendingPathComponent(file))) != nil {
            pictures.append(file)
        } else {
            check("picture \(name)", false, "the picture could not be written")
        }
        if snapshot.value == nil { check("picture \(name)", false, "the web view gave no snapshot of its page") }
    }

    /// Clicks a link of the stub page by its id. This is the self-test acting as the owner's
    /// hand on a page of its own making; the application itself runs no script in any page.
    private func clickLink(_ id: String) async {
        guard let web = window.workshopPanel.webView else { return }
        let found: Bool = await withCheckedContinuation { continuation in
            web.evaluateJavaScript("(function () { var link = document.getElementById('\(id)'); if (!link) { return false; } link.click(); return true; })()") { value, _ in
                continuation.resume(returning: (value as? Bool) ?? false)
            }
        }
        if !found { check("the stub page has the link \(id)", false, "no element with that id on \(web.url?.absoluteString ?? "no page")") }
        // The navigation, or its refusal, is decided in the next turns of the main queue.
        try? await Task.sleep(nanoseconds: 300_000_000)
        await settle()
    }

    private func workshopFlows(copied: () -> [String], opened: () -> [URL]) async {
        let panel = window.workshopPanel
        let site = model.workshopSite
        let stub = workshopStub
        let item = "dgws://steamcommunity.com/sharedfiles/filedetails/?id=9101"
        let openedAtStart = opened().count
        func kind() -> WorkshopAddress? { panel.webView?.url.map { site.classify($0) } }
        func shows(_ wanted: WorkshopAddress) async -> Bool {
            let arrived = await waitUntil { kind() == wanted && panel.webView?.isLoading == false && model.workshopPage?.kind == wanted }
            await settle()
            return arrived
        }

        // Nothing of the tab exists before it is opened.
        check("the tab «Мастерская» loads nothing before it is opened", panel.webView == nil && panel.state == .idle && stub.requests.isEmpty
            && model.workshopPage == nil && window.tabs.segmentCount == 3 && window.tabs.label(forSegment: 2) == Text.tabWorkshop,
              "no web view, no request; \(window.tabs.segmentCount) tabs")
        let apiBefore = SelfTestWeb.requests.count
        // Increment 11: the tab is a native grid, and the pages of Steam are shown here only as
        // its fallback («Показать страницы Steam здесь»). These steps are about that fallback.
        model.perform(.workshopShowSteamPages(true))
        await settle()
        await showPane(.workshop)
        let ready = await waitUntil(seconds: 20) { panel.state == .ready }
        guard ready, let web = panel.webView else {
            check("the front page of the Workshop is shown", false, "the tab did not become ready: \(panel.state), \(panel.placeholderLabel.stringValue)")
            return
        }
        let home = await shows(.home)
        check("the front page of the Workshop is shown", home && panel.addressField.stringValue == site.home.absoluteString
            && web.title == "Мастерская Wallpaper Engine (заглушка)" && model.workshopPage?.title == web.title && !panel.backButton.isEnabled
            && !panel.forwardButton.isEnabled && panel.reloadButton.isEnabled && panel.homeButton.isEnabled && panel.bar.isHidden
            && !panel.addressField.isEditable && SelfTestWeb.requests.count == apiBefore,
              "address \(panel.addressField.stringValue), title \(web.title ?? "none"); the address line cannot be edited; the Web API was asked nothing")
        // The store of the web view is its own and is not kept; no script of the application is in the page.
        let store = web.configuration.websiteDataStore
        check("the web view has a store of its own that is not persistent, and no script of ours", !store.isPersistent && store !== WKWebsiteDataStore.default()
            && web.configuration.userContentController.userScripts.isEmpty && web.configuration.preferences.javaScriptCanOpenWindowsAutomatically == false,
              "persistent: \(store.isPersistent); user scripts: \(web.configuration.userContentController.userScripts.count)")
        // What the page asked for: the hosts on the list reached the stub, the others never did.
        _ = await waitUntil(seconds: 5) { stub.saw(host: "images.steamusercontent.com") && stub.saw(host: "community.fastly.steamstatic.com") }
        try? await Task.sleep(nanoseconds: 400_000_000)
        check("a page loads its styles and pictures from the hosts on the list", stub.count("steamcommunity.com/app/431960/workshop") == 1
            && stub.count("community.fastly.steamstatic.com/public/css/workshop.css") == 1 && stub.count("images.steamusercontent.com/ugc/9101/preview.png") == 1
            && stub.count("images.steamusercontent.com/ugc/9102/preview.png") == 1, "\(stub.requests)")
        // The stub logs the path decoded: `/%6Cogin/…` and `/l%6Fgin/…` would show as `/login/…`.
        check("requests to other hosts and to the sign-in paths never leave the page, written plainly or with escapes", !stub.saw(host: "tracker.example.org") && !stub.saw(host: "www.youtube.com")
            && !stub.saw(host: "store.steampowered.com") && !stub.requests.contains { $0.contains("/login") },
              "hosts that were asked: \(Set(stub.requests.compactMap { $0.split(separator: "/").first.map(String.init) }).sorted())")
        check("the diagnostic line says what is allowed and what was stopped", panel.diagnosticLabel.stringValue == Text.workshopBlockedLine(panel.blocked)
            && panel.diagnosticLabel.stringValue.contains("steamcommunity.com, *.steamstatic.com и images.steamusercontent.com"), panel.diagnosticLabel.stringValue)
        await webPicture("workshop-front-page")

        // An item page: the bar.
        await clickLink("item")
        let onItem = await shows(.item(id: "9101"))
        _ = await waitUntil { model.workshopPage?.bar?.facts != nil }
        await settle()
        let expected = "Обои «Selftest: маяк» (сцена, \(Text.bytes(6 << 20))): нет ни в библиотеке, ни в списке загрузки."
        // The button of the bar subscribes, as the grid does; the console line is not offered here.
        check("an item page shows the bar: what the file is and where it stands", onItem && panel.addressField.stringValue == item && !panel.bar.isHidden
            && panel.barStatusLabel.stringValue == expected && !panel.addButton.isHidden && panel.addButton.isEnabled && panel.addButton.title == Text.menuSubscribe
            && panel.copyButton.isHidden && panel.collectionButton.isHidden && panel.barNoteLabel.stringValue == Text.workshopBarNote && panel.backButton.isEnabled,
              panel.barStatusLabel.stringValue)
        check("the bar says that the application downloads nothing itself", panel.barNoteLabel.stringValue.contains("сам ничего не скачивает") && !panel.barNoteLabel.isHiddenOrHasHiddenAncestor, panel.barNoteLabel.stringValue)
        check("the Web API was asked once, with nothing but the id", SelfTestWeb.requests.count == apiBefore + 1 && SelfTestWeb.requests.last?.hasPrefix("POST /ISteamRemoteStorage/GetPublishedFileDetails/v1") == true,
              SelfTestWeb.requests.suffix(2).joined(separator: " | "))
        await webPicture("workshop-item-page")
        if await click(panel.addButton, "subscribe to the wallpaper of the item page") {
            let tile = entry("9101")
            let job = model.downloadJobs.first { $0.workshopID == "9101" }
            check("subscribe to the wallpaper of the item page", !isError && job.map(Text.downloadState) == "ждёт подписки в Steam"
                && opened().last?.absoluteString == "steam://url/CommunityFilePage/9101" && opened().count == openedAtStart + 1
                && tile?.isPresent == false && tile?.title == "Selftest: маяк" && tile?.kind == .scene && tile?.sizeBytes == 6 << 20
                && tile?.clientNote == "ждёт подписки в Steam",
                  "\(messageText) | tile: \(tile?.title ?? "none"), \(tile?.clientNote ?? "no note"); asked to open (recorded, not opened): \(opened().last?.absoluteString ?? "nothing")")
            check("nothing was downloaded by the application", opened().allSatisfy { Self.recordedOpenAllowed($0) } && !FileManager.default.fileExists(atPath: model.library.environment.libraryRoot.appendingPathComponent("items/9101").path)
                && !stub.requests.contains { $0.hasSuffix(".zip") }, "the page of the file in the Steam client is the only address this step asked for")
        }
        await webPicture("workshop-item-listed")
        await showPane(.library)
        await choose(window.presencePopup, index: LibraryFilter.Presence.missing.rawValue)
        check("the tile is in the grid as not downloaded", model.items.contains { $0.id == "9101" && !$0.isPresent && $0.downloadCommand == "workshop_download_item 431960 9101" },
              window.countLabel.stringValue)
        picture("workshop-tile-in-grid")
        await choose(window.presencePopup, index: LibraryFilter.Presence.all.rawValue)
        await showPane(.workshop)

        // A click that leads to a sign-in page: not loaded, and a note says why.
        let loads = stub.requests.count
        await clickLink("subscribe")
        check("a click that leads to signing in loads nothing and says why", panel.note == Text.workshopNoSignIn && kind() == .item(id: "9101") && stub.requests.count == loads
            && !stub.requests.contains { $0.contains("/login") } && panel.blocked.counts[.signIn] == 1
            && Text.workshopNoSignIn.contains("Вход в Steam здесь не предлагается") && Text.workshopNoSignIn.contains("«Подписаться»"), panel.note ?? "no note")
        await webPicture("workshop-sign-in-refused")

        // Back, and forward again.
        if await click(panel.backButton, "back") {
            let back = await shows(.home)
            check("back", back && panel.forwardButton.isEnabled && panel.bar.isHidden && panel.note == nil, panel.addressField.stringValue)
        }
        if await click(panel.forwardButton, "forward") {
            let forward = await shows(.item(id: "9101"))
            check("forward", forward && !panel.bar.isHidden && !panel.forwardButton.isEnabled, panel.addressField.stringValue)
        }
        if await click(panel.homeButton, "home") {
            let again = await shows(.home)
            check("home", again && panel.addressField.stringValue == site.home.absoluteString, panel.addressField.stringValue)
        }

        // steam:// links are never opened.
        let openedBefore = opened().count
        await clickLink("steam")
        check("a steam:// link is not opened", panel.note == Text.workshopNoSteamLinks && opened().count == openedBefore && kind() == .home && panel.blocked.counts[.steamLink] == 1,
              panel.note ?? "no note")
        // A page outside the Workshop.
        await clickLink("store")
        check("a page outside the Workshop is not loaded", panel.note == Text.workshopOutside(.otherHost("store.steampowered.com")) && kind() == .home
            && !stub.saw(host: "store.steampowered.com") && panel.blocked.counts[.outsidePage] == 1, panel.note ?? "no note")
        // A page that changes its own address by script, without a navigation anybody is asked
        // about: the tab leaves the address at once and says why.
        await clickLink("push-signin")
        let leftSignIn = await waitUntil { kind() == .home && panel.webView?.isLoading == false && panel.blocked.counts[.signIn] == 2 }
        await settle()
        check("a sign-in address a page gives itself by script is left at once", leftSignIn && panel.note == Text.workshopNoSignIn
            && panel.addressField.stringValue == site.home.absoluteString && !stub.requests.contains { $0.contains("/login") },
              "\(panel.addressField.stringValue) | \(panel.note ?? "no note")")
        await clickLink("push-outside")
        let leftOutside = await waitUntil { kind() == .home && panel.webView?.isLoading == false && panel.blocked.counts[.outsidePage] == 2 }
        await settle()
        check("an address outside the Workshop a page gives itself by script is left at once", leftOutside && panel.note == Text.workshopOutside(.otherPage)
            && panel.addressField.stringValue == site.home.absoluteString && !stub.requests.contains { $0.contains("/discussions") },
              "\(panel.addressField.stringValue) | \(panel.note ?? "no note")")
        // A download.
        await clickLink("download")
        check("a download is refused", panel.note == Text.workshopNoDownload && kind() == .home && panel.blocked.counts[.download] == 1, panel.note ?? "no note")
        // A link that asks for a new window: no window; a Workshop page is shown in the tab instead.
        let windows = NSApp.windows.count
        await clickLink("newwindow-outside")
        check("a new window is refused", panel.note == Text.workshopNoNewWindow && kind() == .home && NSApp.windows.count == windows && panel.blocked.counts[.newWindow] == 1,
              "\(panel.note ?? "no note") | windows \(NSApp.windows.count)")
        await clickLink("newwindow")
        let inPlace = await shows(.item(id: "9102"))
        check("a Workshop page that asks for a new window is shown in the tab itself", inPlace && NSApp.windows.count == windows && panel.note == nil,
              "\(panel.addressField.stringValue) | windows \(NSApp.windows.count)")
        // The same page opened by a script of the page (`window.open` after a click): shown in
        // the tab as well, not counted, and no note that would say it leads outside.
        if await click(panel.homeButton, "home before the window a script opens") { _ = await shows(.home) }
        let refusedWindows = panel.blocked.counts[.newWindow] ?? 0
        await clickLink("open-script")
        let scripted = await shows(.item(id: "9101"))
        check("a Workshop page a script opens in a new window is shown in the tab itself", scripted && NSApp.windows.count == windows && panel.note == nil
            && (panel.blocked.counts[.newWindow] ?? 0) == refusedWindows, "\(panel.addressField.stringValue) | \(panel.note ?? "no note") | windows \(NSApp.windows.count)")

        // A collection page: «Загрузить коллекцию».
        if await click(panel.homeButton, "home before the collection") { _ = await shows(.home) }
        await clickLink("collection")
        let onCollection = await shows(.item(id: SelfTestWeb.browserCollectionID))
        _ = await waitUntil { model.workshopPage?.bar?.facts != nil }
        await settle()
        check("a collection page offers to load the collection, and nothing else", onCollection && !panel.bar.isHidden && panel.addButton.isHidden && panel.copyButton.isHidden
            && !panel.collectionButton.isHidden && panel.collectionButton.isEnabled
            && panel.barStatusLabel.stringValue == "Коллекция «\(SelfTestWeb.browserCollectionTitle)»: её обои можно добавить в список загрузки целиком.", panel.barStatusLabel.stringValue)
        if await click(panel.collectionButton, "load the collection of the page") {
            let list = model.wanted.lists.first { $0.name == "collection-\(SelfTestWeb.browserCollectionID)" }
            check("load the collection of the page", !isError && list?.itemCount == 2 && entry("9102")?.title == "Selftest: дождь" && entry("9102")?.isPresent == false
                && messageText.hasPrefix(Text.wantedImported(list: "коллекция 910", total: 2, added: 2, present: 0))
                && panel.barStatusLabel.stringValue == "Коллекция «\(SelfTestWeb.browserCollectionTitle)»: уже загружена списком, обоев 2, из них в библиотеке 0.",
                  "\(messageText) | \(panel.barStatusLabel.stringValue)")
        }
        await webPicture("workshop-collection-page")

        // A listing, a reload, and an address that is asked for without a click.
        if await click(panel.homeButton, "home before the listing") { _ = await shows(.home) }
        await clickLink("browse")
        let listing = await shows(.browse)
        let before = stub.count("steamcommunity.com/workshop/browse")
        check("a listing has no bar", listing && panel.bar.isHidden && before == 1, panel.addressField.stringValue)
        if await click(panel.reloadButton, "reload") {
            let reloaded = await waitUntil { stub.count("steamcommunity.com/workshop/browse") == before + 1 && panel.webView?.isLoading == false }
            check("reload", reloaded && kind() == .browse, "\(stub.count("steamcommunity.com/workshop/browse")) loads of the listing")
        }
        _ = web.load(URLRequest(url: URL(string: "dgws://steamcommunity.com/login/home/") ?? site.home))
        try? await Task.sleep(nanoseconds: 300_000_000)
        await settle()
        check("a sign-in page is not loaded however it is asked for", kind() == .browse && panel.note == Text.workshopNoSignIn && panel.blocked.counts[.signIn] == 3
            && !stub.requests.contains { $0.contains("/login") }, panel.note ?? "no note")
        _ = web.load(URLRequest(url: URL(string: "https://steamcommunity.com/app/431960/workshop/") ?? site.home))
        try? await Task.sleep(nanoseconds: 300_000_000)
        await settle()
        check("the stub never ends up on the network: the real scheme is refused in a self-test", kind() == .browse && panel.blocked.counts[.outsidePage] == 3, panel.note ?? "no note")
        let line = panel.diagnosticLabel.stringValue
        check("the diagnostic line counts what was stopped", line == Text.workshopBlockedLine(panel.blocked) && line.contains("переходов ко входу в Steam: 3")
            && line.contains("ссылок steam://: 1") && line.contains("новых окон: 1") && line.contains("загрузок файлов: 1") && line.contains("store.steampowered.com"), line)
        await webPicture("workshop-listing-and-diagnostics")

        // What this flow left goes again: the wait for the subscription with its record, and the
        // list of the collection with its tiles.
        model.perform(.workshopCancelDownload("9101"))
        await settle()
        model.perform(.removeItems(["9101"]))
        await settle()
        model.perform(.deleteWantedList("collection-\(SelfTestWeb.browserCollectionID)"))
        await settle()
        check("the wait for a subscription can be ended, and the list of a collection is an ordinary wanted list", model.downloadJobs.isEmpty
            && !model.wanted.lists.contains { $0.name == "collection-\(SelfTestWeb.browserCollectionID)" } && entry("9101") == nil && entry("9102") == nil,
              "\(model.wanted.lists.map(\.name)); waiting: \(model.downloadJobs.map(\.workshopID)); \(messageText)")
        model.perform(.workshopShowSteamPages(false))
        await settle()
        await showPane(.library)
    }

    /// Clicks the first link of the page whose address contains `text` and returns that address.
    /// The hand of the developer on a real page, in the look that is asked for by hand; the
    /// application itself runs no script in any page.
    private func clickFirstLink(containing text: String) async -> String {
        guard let web = window.workshopPanel.webView else { return "" }
        let script = """
        (function () { var links = document.links, index;
          for (index = 0; index < links.length; index += 1) {
            if (String(links[index].getAttribute('href') || '').indexOf('\(text)') >= 0) { var address = String(links[index].href); links[index].click(); return address; } }
          return ''; })()
        """
        let found: String = await withCheckedContinuation { continuation in
            web.evaluateJavaScript(script) { value, _ in continuation.resume(returning: (value as? String) ?? "") }
        }
        try? await Task.sleep(nanoseconds: 500_000_000)
        await settle()
        return found
    }

    /// One look at the real Workshop pages through the tab as it is: the real site, the real
    /// rule list, the real keyless Web API; a throw-away library; no agent. Asked for by hand
    /// (`DRIFTGLASS_SELFTEST_WORKSHOP=live`), never part of the regular self-test. Nothing of
    /// this Mac or its owner is sent: the pages are asked for as any browser asks, signed out.
    private func workshopLiveLook(copied: () -> [String], opened: () -> [URL]) async {
        let panel = window.workshopPanel
        let site = WorkshopSite()
        model.workshopSite = site
        panel.site = site
        panel.schemeHandler = nil
        func kind() -> WorkshopAddress? { panel.webView?.url.map { site.classify($0) } }
        await showPane(.workshop)
        let ready = await waitUntil(seconds: 30) { panel.state == .ready }
        guard ready, let web = panel.webView else {
            check("live: the real front page of the Workshop is shown", false, "the tab did not become ready: \(panel.state), \(panel.placeholderLabel.stringValue)")
            return
        }
        let home = await waitUntil(seconds: 45) { kind() == .home && !web.isLoading && model.workshopPage?.kind == .home }
        await settle()
        check("live: the real front page of the Workshop is shown", home && panel.addressField.stringValue == site.home.absoluteString && panel.bar.isHidden
            && panel.note == nil && !(web.title ?? "").isEmpty && !web.configuration.websiteDataStore.isPersistent
            && web.configuration.userContentController.userScripts.isEmpty,
              "address \(panel.addressField.stringValue), title \(web.title ?? "none"), note \(panel.note ?? "none")")
        // The pictures of the tiles arrive a little later.
        try? await Task.sleep(nanoseconds: 4_000_000_000)
        await webPicture("live-workshop-front-page")

        // An item page: the first wallpaper of the front page.
        let clicked = await clickFirstLink(containing: "sharedfiles/filedetails/?id=")
        let onItem = await waitUntil(seconds: 45) { kind()?.itemID != nil && !web.isLoading && model.workshopPage?.kind.itemID != nil }
        _ = await waitUntil(seconds: 30) { model.workshopPage?.bar?.facts != nil || { if case .unknown = model.workshopPage?.bar?.subject { return true }; return false }() }
        await settle()
        let id = kind()?.itemID ?? ""
        let facts = model.workshopPage?.bar?.facts
        check("live: an item page gets the bar, and the Web API says what the file is", onItem && !id.isEmpty && clicked.contains(id) && !panel.bar.isHidden
            && facts?.kind == .wallpaper && !(facts?.title ?? "").isEmpty && panel.barStatusLabel.stringValue == model.workshopPage?.bar?.status
            && panel.addButton.isEnabled && panel.copyButton.isEnabled && panel.collectionButton.isHidden,
              "\(panel.addressField.stringValue) | \(panel.barStatusLabel.stringValue)")
        try? await Task.sleep(nanoseconds: 2_000_000_000)
        await webPicture("live-workshop-item-page")
        if panel.copyButton.isEnabled, await click(panel.copyButton, "live: copy the command") {
            check("live: copy the command", copied().last == "workshop_download_item 431960 \(id)\n", copied().last ?? "nothing")
        }
        if panel.addButton.isEnabled, await click(panel.addButton, "live: add to the download list") {
            _ = await waitUntil(seconds: 30) { entry(id)?.previewPath != nil }
            await settle()
            let tile = entry(id)
            check("live: the wallpaper goes onto the list with its title, size and picture from the Web API", !isError
                && model.wanted.lists.contains { $0.name == WorkshopBar.listName && $0.itemCount == 1 } && tile?.isPresent == false
                && tile?.title == facts?.title && (tile?.sizeBytes ?? 0) > 0 && tile?.previewPath != nil && !panel.addButton.isEnabled,
                  "\(messageText) | tile \(tile?.title ?? "none"), \(tile?.sizeBytes ?? 0) bytes, preview \(tile?.previewPath.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "none")")
            check("live: nothing was downloaded or opened", opened().isEmpty
                && !FileManager.default.fileExists(atPath: model.library.environment.libraryRoot.appendingPathComponent("items/\(id)").path), "")
            await showPane(.library)
            await choose(window.presencePopup, index: LibraryFilter.Presence.missing.rawValue)
            picture("live-workshop-tile-in-grid")
            await choose(window.presencePopup, index: LibraryFilter.Presence.all.rawValue)
            await showPane(.workshop)
        }
        // The sign-in link of the real page.
        let signIn = await clickFirstLink(containing: "/login")
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        await settle()
        check("live: the sign-in link of the real page loads nothing and says why", !signIn.isEmpty && panel.note == Text.workshopNoSignIn && kind()?.itemID == id
            && (panel.blocked.counts[.signIn] ?? 0) >= 1, "\(signIn) | \(panel.note ?? "no note")")
        await webPicture("live-workshop-sign-in-refused")
        // A page of the community that is no Workshop page.
        let outside = await clickFirstLink(containing: "/discussions")
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        await settle()
        check("live: a community page outside the Workshop is not loaded", !outside.isEmpty && kind()?.itemID == id && (panel.blocked.counts[.outsidePage] ?? 0) >= 1
            && panel.note?.hasPrefix("Вкладка показывает только страницы Мастерской Wallpaper Engine") == true, "\(outside) | \(panel.note ?? "no note")")

        // The listing of collections, and the page of the first collection.
        _ = web.load(URLRequest(url: URL(string: "https://steamcommunity.com/workshop/browse/?appid=431960&section=collections") ?? site.home))
        let listing = await waitUntil(seconds: 45) { kind() == .browse && !web.isLoading && model.workshopPage?.kind == .browse }
        await settle()
        check("live: a listing is shown without a bar", listing && panel.bar.isHidden, panel.addressField.stringValue)
        try? await Task.sleep(nanoseconds: 3_000_000_000)
        await webPicture("live-workshop-collections")
        let collection = await clickFirstLink(containing: "sharedfiles/filedetails/?id=")
        let onCollection = await waitUntil(seconds: 45) { kind()?.itemID != nil && !web.isLoading && model.workshopPage?.kind.itemID != nil }
        _ = await waitUntil(seconds: 30) { model.workshopPage?.bar?.facts != nil }
        await settle()
        let collectionBar = model.workshopPage?.bar
        check("live: a collection page offers to load the collection", onCollection && !collection.isEmpty && collectionBar?.isCollection == true
            && !panel.collectionButton.isHidden && panel.collectionButton.isEnabled && panel.addButton.isHidden,
              "\(panel.addressField.stringValue) | \(panel.barStatusLabel.stringValue)")
        await webPicture("live-workshop-collection-page")
        if await click(panel.backButton, "live: back") {
            let back = await waitUntil(seconds: 30) { kind() == .browse && !web.isLoading }
            check("live: back", back && panel.forwardButton.isEnabled, panel.addressField.stringValue)
        }
        if await click(panel.homeButton, "live: home") {
            let again = await waitUntil(seconds: 45) { kind() == .home && !web.isLoading }
            check("live: home", again, panel.addressField.stringValue)
        }
        print("live: \(panel.diagnosticLabel.stringValue)")
        await showPane(.library)
    }

    private func interceptedPath() -> String? {
        ProcessInspector.executablePath(of: getpid()).map { LaunchFactsCollector.mask($0, identity: .current) }
    }

    /// Stops the test agent, checks that nothing is left, and ends the process through SIGTERM,
    /// the way Steam's STOP is expected to.
    func endRun() async {
        model.perform(.stopAgent)
        await settle()
        let left = jobManager.loaded()
        check("no job left loaded", left == nil, left.map { "still loaded: \($0.arguments)" } ?? jobManager.target)
        check("no agent left running", model.agent == .notRunning, model.agentLine)
        check("no start-at-login copy left", !jobManager.loginItemEnabled, jobManager.loginFile.path)
        // SIGTERM ends the application cleanly; the result is completed in `finish`.
        kill(getpid(), SIGTERM)
    }

    /// Called from `applicationWillTerminate`: the last checks, the result file, the exit status.
    func finish() {
        guard !finished else { return }
        finished = true
        let logText = delegate.log.tail()
        let expected = Text.logSignal("SIGTERM", sender: getpid(), path: interceptedPath())
        check("SIGTERM recorded and the application quits cleanly", logText.contains(expected) && logText.contains(Text.logExit),
              expected)

        let failed = steps.filter { !$0.ok }
        let skipped = steps.filter(\.skipped)
        let result: [String: Any] = [
            "ok": failed.isEmpty,
            "passed": steps.count - failed.count - skipped.count,
            "failed": failed.count,
            "skipped": skipped.count,
            "seconds": (Date().timeIntervalSince(started) * 10).rounded() / 10,
            "version": appVersion,
            "agent": jobManager.job.program,
            "jobLabel": jobManager.job.label,
            "pictures": pictures,
            "steps": steps.map { ["name": $0.name, "ok": $0.ok, "skipped": $0.skipped, "detail": $0.detail] as [String: Any] },
        ]
        if let data = try? JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) {
            try? data.write(to: output.appendingPathComponent("selftest-result.json"))
        }
        // The launch log of the run is kept beside the result; the throw-away directory goes.
        try? FileManager.default.removeItem(at: output.appendingPathComponent("launch.log"))
        try? FileManager.default.copyItem(at: delegate.paths.launchLog, to: output.appendingPathComponent("launch.log"))
        try? FileManager.default.removeItem(at: output.appendingPathComponent("agent-launchd.log"))
        try? FileManager.default.copyItem(at: delegate.paths.agentJobLog, to: output.appendingPathComponent("agent-launchd.log"))
        if delegate.selfTestOwnsDirectory {
            try? FileManager.default.removeItem(at: delegate.paths.supportDirectory)
        }
        print("self-test: \(steps.count - failed.count - skipped.count) passed, \(failed.count) failed, \(skipped.count) skipped; result in \(output.path)")
        delegate.exitStatus = failed.isEmpty ? 0 : 1
    }
}
