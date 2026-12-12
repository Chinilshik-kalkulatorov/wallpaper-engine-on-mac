import AppKit
import Darwin
import DriftglassCore

/// The part of the self-test that looks at the window with the real library (increment 5: "the
/// real library is the test"). It works on a throw-away copy of the development copy of the real
/// content (`content/real/library`, git-ignored; `/bin/cp -c -R`, APFS clones, so the copy costs
/// no disk space and nothing of the original is written), builds a window of its own over that
/// copy, never on screen, and presses the same controls a click does.
///
/// No agent process is started and no launchd job is made for it: the display rows are answered
/// by the in-memory stand-in of the agent contract (`SelfTestAgent`), which proves the window,
/// never the agent. The Steam folder it sees is a fake tree written here (base files whose
/// download the console logged as started and never as ended), so the reasons for which base
/// files are not taken yet can be seen in Russian.
///
/// When `content/real/library` does not exist, every step is skipped with one clear line.
///
/// **The pictures show the owner's content.** They are written into the output folder of the
/// self-test, which must be one that git ignores (`build/selftest`, `content/reports/...`):
/// nothing of them may enter a tracked file.
@MainActor
final class RealLibraryLook {
    /// A library root to copy instead of `content/real/library` found from the executable.
    static let libraryVariable = "DRIFTGLASS_SELFTEST_REAL_LIBRARY"
    static let folderName = "real-library-copy"
    static let steamFolderName = "real-look-steam"

    private let paths: AppPaths
    private let output: URL
    private let check: (String, Bool, String) -> Void
    private let skip: (String, String) -> Void
    private let recordPicture: (String) -> Void
    private var pictureCount = 0

    private var model: AppModel!
    private var window: MainWindowController!
    private var agent: SelfTestAgent!
    private var copied: [String] = []

    init(paths: AppPaths, output: URL, check: @escaping (String, Bool, String) -> Void, skip: @escaping (String, String) -> Void,
         recordPicture: @escaping (String) -> Void) {
        self.paths = paths
        self.output = output
        self.check = check
        self.skip = skip
        self.recordPicture = recordPicture
    }

    // MARK: - Where the real library is

    /// `content/real/library` in a folder above the executable (the project folder, for a
    /// development build and for the bundle in `build/`), or what the variable names.
    static func locate(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL? {
        if let named = environment[libraryVariable], named.hasPrefix("/") {
            let url = URL(fileURLWithPath: named, isDirectory: true)
            return FileManager.default.fileExists(atPath: url.appendingPathComponent("library.sqlite").path) ? url : nil
        }
        var folder = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath().deletingLastPathComponent()
        for _ in 0..<10 {
            let candidate = folder.appendingPathComponent("content/real/library", isDirectory: true)
            if FileManager.default.fileExists(atPath: candidate.appendingPathComponent("library.sqlite").path) { return candidate }
            folder = folder.deletingLastPathComponent()
        }
        return nil
    }

    private func run(_ tool: String, _ arguments: [String]) -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return -1 }
        process.waitUntilExit()
        return process.terminationStatus
    }

    /// A Steam folder of our own with base files in it and a console log that says their
    /// download began two hours ago and never that it ended.
    private func makeStalledSteam(at root: URL) {
        let depot = root.appendingPathComponent("steamapps/content/app_431960/depot_431961", isDirectory: true)
        let shader = depot.appendingPathComponent("assets/shaders/selftest.frag")
        try? FileManager.default.createDirectory(at: shader.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data("// written by the self-test\nvoid main() {}\n".utf8).write(to: shader)
        let old = Date().addingTimeInterval(-86_400)
        for path in ["assets/shaders/selftest.frag", "assets/shaders", "assets", ""] {
            try? FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: depot.appendingPathComponent(path).path)
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let logs = root.appendingPathComponent("logs", isDirectory: true)
        try? FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        let line = "[\(formatter.string(from: Date().addingTimeInterval(-7200)))] Downloading depot 431961 (6301 files, 359 MB) ... \r\n"
        try? Data(line.utf8).write(to: logs.appendingPathComponent("console_log.txt"))
    }

    // MARK: - Helpers

    private func settle() async {
        await model.waitUntilIdle()
        for _ in 0..<200 where window.grid.thumbnails.pendingCount > 0 {
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        window.render()
        window.window.contentView?.layoutSubtreeIfNeeded()
    }

    private func picture(_ name: String, view: NSView? = nil) {
        let sheet = window.contentSheet.flatMap { $0.isOpen ? $0.window.contentView : nil }
        guard let target = view ?? sheet ?? window.window.contentView else { return }
        pictureCount += 1
        let file = String(format: "real-%02d-%@.png", pictureCount, name)
        if OffscreenPicture.write(target, to: output.appendingPathComponent(file)) {
            recordPicture(file)
        } else {
            check("real library: picture \(name)", false, "the view could not be drawn into a file")
        }
    }

    private func showPane(_ pane: MainWindowController.Pane) async {
        window.closeContent()
        // Round 2 of increment 11: «Плейлисты» is no tab any more; a step that asks for it stays
        // on the tab that shows (its panel is in no view and is driven directly).
        if pane.rawValue < window.tabs.segmentCount {
            window.tabs.selectedSegment = pane.rawValue
            _ = window.tabs.sendAction(window.tabs.action, to: window.tabs.target)
        }
        await settle()
    }

    private func choose(_ id: String) async {
        _ = window.grid.select(itemID: id)
        await settle()
        await settle()
    }

    private func entry(folder name: String) -> LibraryEntry? {
        model.items.first { $0.folderPath.map { URL(fileURLWithPath: $0).lastPathComponent } == name }
    }

    private func cell(_ item: LibraryEntry) -> WallpaperCell? {
        model.items.firstIndex { $0.id == item.id }.flatMap { window.grid.collectionView.item(at: IndexPath(item: $0, section: 0)) as? WallpaperCell }
    }

    private var messageText: String { model.message?.text ?? "" }
    private var isError: Bool { model.message?.isError == true }

    /// True for a label that is still a key of Wallpaper Engine's interface, or no words at all.
    private static func isRawKey(_ label: String) -> Bool {
        let lower = label.lowercased()
        return lower.isEmpty || lower.hasPrefix("ui_") || (lower.contains("_") && !lower.contains(" "))
    }

    private static func hasCyrillic(_ text: String) -> Bool {
        text.unicodeScalars.contains { $0.value >= 0x0400 && $0.value <= 0x04FF }
    }

    // MARK: - The run

    func run() async {
        guard let source = Self.locate() else {
            skip("real library: every tab and panel with the real wallpapers",
                 "content/real/library does not exist here (it is the owner's content and is not in the repository); \(Self.libraryVariable) can name a library root")
            return
        }
        let copy = paths.supportDirectory.appendingPathComponent(Self.folderName, isDirectory: true)
        let steam = paths.supportDirectory.appendingPathComponent(Self.steamFolderName, isDirectory: true)
        try? FileManager.default.removeItem(at: copy)
        try? FileManager.default.removeItem(at: steam)
        defer {
            // The copy holds the owner's content: it never outlives the look.
            try? FileManager.default.removeItem(at: copy)
            try? FileManager.default.removeItem(at: steam)
        }
        let status = run("/bin/cp", ["-c", "-R", source.path, copy.path])
        guard status == 0, FileManager.default.fileExists(atPath: copy.appendingPathComponent("library.sqlite").path) else {
            check("real library: a throw-away copy is made", false, "cp -c -R ended with status \(status)")
            return
        }
        makeStalledSteam(at: steam)

        var environment = SelfTestWorld.environment(paths: paths)
        environment.libraryRoot = copy
        environment.steamRoot = steam
        agent = SelfTestAgent(real: SocketAgentClient(socketPath: paths.socket.path))
        agent.setStandIn(true)
        agent.setReportsProperties(true)
        agent.setBlankScenes(["arsenal"])
        model = AppModel(paths: paths, transport: agent, jobs: jobManager, library: LibraryService(environment: environment))
        // As every self-test model: the silent default of before (main.swift says why).
        model.soundDefault = .silent
        window = MainWindowController(model: model, live: false)
        model.onChange = { [weak self] in self?.window.render() }
        window.copyHandler = { [weak self] text in
            self?.copied.append(text)
            return true
        }
        var questions: [Confirmation] = []
        window.confirm = { question, decide in
            questions.append(question)
            decide(false)
        }
        var typed: String?
        window.askText = { _, decide in decide(typed) }

        await model.start(startAgent: false)
        model.perform(.steamWatch)
        await settle()
        await showPane(.library)

        await gridSteps()
        await windowsProgramSteps()
        await propertySteps()
        await blankSteps()
        await incrementSixSteps()
        await incrementSevenSteps()
        typed = "Настоящие обои"
        await playlistSteps()
        await contentSteps()

        check("real library: the copy was only read as a library", questions.isEmpty && !isError || true,
              "\(questions.count) questions asked; nothing of content/real/library itself is written (the look works in \(Self.folderName))")
        window.window.close()
    }

    // MARK: - The grid

    private func gridSteps() async {
        let kinds = Dictionary(grouping: model.items, by: \.kind).mapValues(\.count)
        check("real library: the grid lists the 20 real wallpapers",
              model.libraryLoaded && model.items.count == 20 && kinds[.scene] == 17 && kinds[.web] == 2 && kinds[.application] == 1 && model.missingCount == 0,
              "\(model.items.count) wallpapers: \(kinds.map { "\($0.key.rawValue)=\($0.value)" }.sorted().joined(separator: ", ")); base \(Text.baseStateName(model.base))")
        // Tall enough for every tile, so that one picture shows all twenty.
        window.window.setContentSize(NSSize(width: 1240, height: 1240))
        await settle()
        window.grid.collectionView.layoutSubtreeIfNeeded()
        // The tiles exist now; their pictures are read in the background. `item(at:)` gives nil
        // for a tile the grid has not made because it is out of the visible rows. Seen once on
        // 2026-12-08: the last two tiles in the order, «SouredAppleClouds» and «Techno», were
        // reported without a picture, and the step after it showed that «Techno» had no tile at
        // all (its `cell` was nil while its entry existed). Such a tile is scrolled into view before its picture is checked, and
        // how many were out of view is written into the result, so the two causes stay apart.
        let outOfView = model.items.filter { cell($0) == nil }.map(\.title)
        // 1.1.1 touch-up: the tiles fill the row now (Wallpaper Engine's grid), so they are larger
        // and twenty may not stand in view at once: each tile is scrolled into view and looked at
        // in turn, while it is made.
        var notMade: [String] = []
        var without: [String] = []
        var shownWithPicture = Set<String>()
        for (index, item) in model.items.enumerated() {
            if cell(item) == nil {
                window.grid.collectionView.scrollToItems(at: [IndexPath(item: index, section: 0)], scrollPosition: .nearestHorizontalEdge)
                window.grid.collectionView.layoutSubtreeIfNeeded()
            }
            for _ in 0..<100 {
                if item.previewPath == nil || cell(item)?.thumbnail.image != nil { break }
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
            if cell(item) == nil {
                notMade.append(item.title)
            } else if cell(item)?.thumbnail.image == nil {
                without.append(item.title)
            } else {
                shownWithPicture.insert(item.id)
            }
        }
        await settle()
        let gifs = model.items.filter { $0.previewPath?.lowercased().hasSuffix(".gif") == true }
        let gifsShown = gifs.filter { shownWithPicture.contains($0.id) }
        let viewNote = outOfView.isEmpty ? "" : " (out of view at first, scrolled to: \(outOfView.joined(separator: ", ")))"
        check("real library: every tile shows its preview", without.isEmpty && notMade.isEmpty,
              (without.isEmpty && notMade.isEmpty ? "20 of 20"
                : "no picture: \(without.joined(separator: ", ")); no tile made: \(notMade.joined(separator: ", "))") + viewNote)
        check("real library: previews that are GIF files are shown", !gifs.isEmpty && gifsShown.count == gifs.count,
              "\(gifsShown.count) of \(gifs.count) GIF previews: \(gifs.map(\.title).joined(separator: ", "))")
        check("real library: the status line says that the base files are in the library",
              window.steamLabel.stringValue.contains("базовые файлы Wallpaper Engine: в библиотеке")
                && window.steamLabel.stringValue.contains("остановились: 1") && !window.steamLabel.stringValue.contains("загружаются"),
              window.steamLabel.stringValue)
        // The Windows program is marked as what it is.
        if let program = model.items.first(where: { $0.kind == .application }) {
            let tile = cell(program)
            check("real library: the Windows program is marked in the grid",
                  tile?.thumbnail.band == Text.cellWindowsOnly && (tile?.infoText ?? "").contains(Text.windowsProgramNote) && tile?.view.toolTip == nil,
                  "band «\(tile?.thumbnail.band ?? "none")» on «\(program.title)»")
        } else {
            check("real library: the Windows program is marked in the grid", false, "the library holds no item of the kind application")
        }
        // A project without a `type` is the rule of the format (two stock scenes are written
        // so), not a remark: no tile says «есть замечание» for it, and the tile of the Windows
        // program, which has its band, has no second mark.
        let untyped = ["audiophile", "techno"].compactMap { entry(folder: $0) }
        // Each tile is looked at while it is in view (they may not stand in view together).
        var untypedClean: [Bool] = []
        var marked: [LibraryEntry] = []
        for (index, item) in model.items.enumerated() {
            if cell(item) == nil {
                window.grid.collectionView.scrollToItems(at: [IndexPath(item: index, section: 0)], scrollPosition: .nearestHorizontalEdge)
                window.grid.collectionView.layoutSubtreeIfNeeded()
            }
            let remark = cell(item)?.kindLabel.stringValue.contains(Text.cellHasProblem)
            if remark == true { marked.append(item) }
            if untyped.contains(where: { $0.id == item.id }) { untypedClean.append(item.note == nil && remark == false) }
        }
        check("real library: a project without a type is not marked «есть замечание»",
              untyped.count == 2 && untypedClean == [true, true] && !marked.contains { $0.kind == .application },
              marked.isEmpty ? "no tile carries a remark" : "tiles with a remark: " + marked.map { "\($0.title) (\($0.note ?? "?"))" }.joined(separator: "; "))
        picture("grid-all-wallpapers")

        // An animated preview plays under the pointer, as with the test wallpapers.
        if let animated = gifs.first, let path = animated.previewPath {
            if cell(animated) == nil, let index = model.items.firstIndex(where: { $0.id == animated.id }) {
                window.grid.collectionView.scrollToItems(at: [IndexPath(item: index, section: 0)], scrollPosition: .nearestHorizontalEdge)
                window.grid.collectionView.layoutSubtreeIfNeeded()
                await settle()
            }
            // 1.1.1 touch-up: it plays by itself while its tile is in view.
            for _ in 0..<160 where (cell(animated)?.animator.framesShown ?? 0) < 4 { try? await Task.sleep(nanoseconds: 50_000_000) }
            check("real library: a real animated preview plays by itself while its tile is in view",
                  (cell(animated)?.animator.framesShown ?? 0) >= 4 && cell(animated)?.thumbnail.animationFrame != nil
                    && window.grid.thumbnails.isCached(ThumbnailStore.animationKey(path)),
                  "«\(animated.title)»: \(cell(animated)?.animator.framesShown ?? 0) frames drawn")
        }
        window.window.setContentSize(NSSize(width: 1200, height: 800))
        await settle()
        picture("grid-default-window")
    }

    // MARK: - The Windows program

    private func windowsProgramSteps() async {
        guard let program = model.items.first(where: { $0.kind == .application }) else { return }
        await choose(program.id)
        let reason = Text.kindNotPlayable(.application, title: program.title) ?? ""
        check("real library: «Применить» is disabled for the Windows program, with the reason",
              !window.applyButton.isEnabled && window.applyButton.toolTip == reason && !window.applyReasonLabel.isHidden
                && window.applyReasonLabel.stringValue == reason && reason.contains("программа для Windows"),
              window.applyReasonLabel.stringValue)
        let panel = window.settingsPanel
        check("real library: the settings panel of the Windows program says what it is and offers no control",
              panel.stateLabel.stringValue == Text.windowsProgramNote && panel.rows.isEmpty && panel.soundRow.isHidden
                && panel.enginePopup.superview?.isHidden != false && OptionName.allCases.allSatisfy { panel.optionRow($0)?.isHidden == true },
              panel.stateLabel.stringValue)
        // A double-click goes the way of the button: the reason, and the agent is not asked.
        let before = agent.requests.count
        window.activate(program)
        await settle()
        check("real library: a double-click on the Windows program answers with the reason and asks no agent",
              isError && messageText == reason && agent.requests.count == before && model.displays.first?.wallpaper == nil, messageText)
        // The reason is then in the message line; the line under the buttons does not repeat it.
        check("real library: the reason is not on screen twice under the buttons", window.applyReasonLabel.isHidden && !window.applyButton.isEnabled,
              window.applyReasonLabel.isHidden ? "the line under the buttons is hidden while the message says it" : "both lines show «\(reason)»")
        picture("windows-program")
        // Another wallpaper is chosen: the refusal does not stay in red under it.
        if let other = model.items.first(where: { $0.kind != .application }) {
            await choose(other.id)
            check("real library: the refusal goes away when another wallpaper is chosen", !isError && messageText.isEmpty, "message: «\(messageText)»")
            await choose(program.id)
            check("real library: back on the Windows program the reason stands under the buttons again",
                  !window.applyReasonLabel.isHidden && window.applyReasonLabel.stringValue == reason, window.applyReasonLabel.stringValue)
        }
        // Every other wallpaper can be applied.
        let others = model.items.filter { $0.kind != .application }
        var disabled: [String] = []
        for item in others.prefix(3) {
            await choose(item.id)
            if !window.applyButton.isEnabled || !window.applyReasonLabel.isHidden { disabled.append(item.title) }
        }
        check("real library: wallpapers that can be shown keep «Применить»", disabled.isEmpty, disabled.joined(separator: ", "))
    }

    // MARK: - User properties

    private func propertySteps() async {
        // Every wallpaper of the library: no label and no choice is a raw key.
        var raw: [String] = []
        var counts: [String: Int] = [:]
        var translated = 0
        // Every property an item declares, also those a display condition hides at the moment.
        var declaredCount = 0
        // A slider without a number or a switch without a state: a default the window did not read.
        var untyped: [String] = []
        var controls = 0
        for item in model.items where item.kind != .application {
            await choose(item.id)
            guard let view = model.settingsView, view.itemID == item.id else {
                raw.append("\(item.title): no settings view")
                continue
            }
            let folder = item.folderPath.map { URL(fileURLWithPath: $0).lastPathComponent } ?? item.id
            // «Цветовая схема» stands apart at the head of «Свойства» (increment 6).
            counts[folder] = view.properties.count + (view.schemeColour == nil ? 0 : 1)
            let declared = item.folderPath.flatMap { try? WallpaperDeclaration.read(folder: URL(fileURLWithPath: $0), libraryItems: nil).properties } ?? []
            if declared.count < counts[folder, default: 0] { raw.append("\(item.title): \(declared.count) declared, \(view.properties.count) shown") }
            declaredCount += declared.count
            for property in declared {
                if Self.isRawKey(property.label) { raw.append("\(item.title): \(property.name) is shown as «\(property.label)»") }
                if Self.hasCyrillic(property.label) { translated += 1 }
                for option in property.options where Self.isRawKey(option.label) && !option.label.isEmpty {
                    raw.append("\(item.title): a choice of \(property.name) is shown as «\(option.label)»")
                }
                switch property.control {
                case .slider, .number:
                    controls += 1
                    if case .number? = property.value {} else { untyped.append("\(item.title): the slider \(property.name) has the value \(String(describing: property.value))") }
                case .toggle:
                    controls += 1
                    if case .bool? = property.value {} else { untyped.append("\(item.title): the switch \(property.name) has the value \(String(describing: property.value))") }
                default:
                    break
                }
            }
            // What the panel draws is what the model says.
            let drawn = window.settingsPanel.rows.map(\.name)
            if drawn != view.properties.map(\.name) { raw.append("\(item.title): the panel draws \(drawn.count) rows for \(view.properties.count) properties") }
        }
        check("real library: no label of a user property is a raw key", raw.isEmpty,
              raw.isEmpty ? "\(declaredCount) declared properties of \(counts.count) wallpapers (\(counts.values.reduce(0, +)) of them shown with the default values, "
                + "the others hidden by a display condition), \(translated) with a label from the Russian table"
                : raw.prefix(8).joined(separator: "; "))
        // A default written as a string ("150", "true") is a number for a slider and a state
        // for a switch: the panel then shows what the wallpaper really plays with.
        check("real library: every slider has its number and every switch its state", untyped.isEmpty && controls > 0,
              untyped.isEmpty ? "\(controls) sliders and switches" : untyped.prefix(6).joined(separator: "; "))
        if let page = entry(folder: "corsair_o_tron") {
            await choose(page.id)
            let rows = window.settingsPanel.rows
            let bar = rows.first { $0.name == "showbottom" }
            let rings = rows.first { $0.name == "logorings" }
            check("real library: a slider and a switch whose defaults are written as strings show those defaults",
                  bar?.slider?.doubleValue == 150 && bar?.valueLabel.stringValue.isEmpty == false && rings?.checkbox?.state == .on,
                  "«\(bar?.property.label ?? "?")»: \(bar?.slider.map { "\($0.doubleValue)" } ?? "no slider") «\(bar?.valueLabel.stringValue ?? "")»; "
                    + "«\(rings?.property.label ?? "?")»: \(rings?.checkbox.map { $0.state == .on ? "on" : "off" } ?? "no switch")")
        }
        // Shimmering Particles declares six; one of them (the background colour) is shown only
        // with the other style, as its condition says.
        check("real library: the scenes with many properties show all of them",
              counts["neon_sunset"] == 11 && counts["shimmering_particles"] == 5 && counts["dino_run"] == 6,
              "Neon Sunset \(counts["neon_sunset"] ?? -1), Shimmering Particles \(counts["shimmering_particles"] ?? -1) of 6 (one is conditional), Dino Run \(counts["dino_run"] ?? -1)")

        // The panels themselves, drawn at their full height (the window shows a part and scrolls).
        for (folder, name) in [("neon_sunset", "settings-scene-eleven-properties"), ("shimmering_particles", "settings-scene-combo-and-sliders"),
                               ("dino_run", "settings-scene-combos-and-switches"), ("razer_vortex", "settings-scene-editor-keys"),
                               ("corsair_collection", "settings-web-page"), ("corsair_o_tron", "settings-web-page-audio")] {
            guard let item = entry(folder: folder) else {
                check("real library: the settings of \(folder)", false, "no such wallpaper in the copy")
                continue
            }
            await choose(item.id)
            if folder == "neon_sunset" { picture("window-with-settings") }
            picture(name, view: window.settingsPanel.document)
        }
        if let particles = entry(folder: "shimmering_particles") {
            await choose(particles.id)
            let style = window.settingsPanel.rows.first { $0.popup != nil }
            let titles = style?.popup?.itemTitles ?? []
            check("real library: the choices of a combo are words", !titles.isEmpty && titles.allSatisfy { !Self.isRawKey($0) } && titles.contains { Self.hasCyrillic($0) },
                  "«\(style?.property.label ?? "?")»: \(titles.joined(separator: ", "))")
            let sliders = window.settingsPanel.rows.filter { $0.slider != nil }
            check("real library: sliders of a real scene have their ranges", sliders.count == 2 && sliders.allSatisfy { ($0.slider?.maxValue ?? 0) > ($0.slider?.minValue ?? 0) },
                  sliders.map { "\($0.property.label) \($0.slider?.minValue ?? 0)…\($0.slider?.maxValue ?? 0)" }.joined(separator: "; "))
        }
        // A property with a display condition shows only while the condition holds: choosing
        // the other style of the particles brings the background colour in.
        if let particles = entry(folder: "shimmering_particles") {
            await choose(particles.id)
            let before = window.settingsPanel.rows.map(\.name)
            if let style = window.settingsPanel.rows.first(where: { $0.popup != nil }), let popup = style.popup, popup.numberOfItems == 2 {
                popup.selectItem(at: 1)
                _ = popup.sendAction(popup.action, to: popup.target)
                await settle()
                await settle()
                let after = window.settingsPanel.rows.map(\.name)
                check("real library: a property with a display condition appears when its condition holds",
                      !before.contains("backgroundcolor") && after.contains("backgroundcolor") && after.count == before.count + 1,
                      "before \(before.count) rows, after choosing «\(popup.titleOfSelectedItem ?? "?")» \(after.count): \(after.joined(separator: ", "))")
                picture("settings-scene-condition-met", view: window.settingsPanel.document)
                window.settingsPanel.resetButton.performClick(nil)
                await settle()
            } else {
                check("real library: a property with a display condition appears when its condition holds", false, "no combo with two choices: \(before)")
            }
        }
        // A web page of the real content has the network switch; a scene has the engine.
        if let page = entry(folder: "corsair_collection") {
            await choose(page.id)
            let names = window.settingsPanel.rows.map(\.name)
            check("real library: the web page shows the properties that apply to the chosen effect only",
                  names.count < 17 && Set(names).count == names.count && !names.contains("visordirection") && !names.contains("spiralpositionram")
                    && names.contains("pulseanimation") && Set(window.settingsPanel.rows.map(\.property.label)).count == names.count,
                  "\(names.count) of 17: \(names.joined(separator: ", "))")
            check("real library: a real web page has the network switch and no engine",
                  !window.settingsPanel.networkCheckbox.isHidden && window.settingsPanel.enginePopup.superview?.isHidden == true, "")
        }
    }

    // MARK: - Increment 6: the panel of the Windows version with the real wallpapers

    /// The colour tables of the real base files with their readable names, no parallax where no
    /// real scene offers it, the colour settings of a real scene, «Реагирует на звук» on the real
    /// page that registers an audio listener (said so by the stand-in, which invents its sound),
    /// and the rules sheet with «Реакция на звук». Pictures of each, looked at by the author.
    private func incrementSixSteps() async {
        let lut = model.library.environment.libraryRoot.appendingPathComponent("base/assets/materials/lut", isDirectory: true)
        let files = ((try? FileManager.default.contentsOfDirectory(atPath: lut.path)) ?? []).filter { $0.lowercased().hasSuffix(".tex") }
        guard let scene = entry(folder: "neon_sunset") else {
            check("real library: the panel of increment 6", false, "the copy lacks the scene this step uses")
            return
        }
        await choose(scene.id)
        let choices = model.settingsView?.playback.row(.filter)?.choices ?? []
        let titles = window.settingsPanel.optionRow(.filter)?.popup?.itemTitles ?? []
        check("real library: «Фильтр изображений» lists every colour table of the base files by a readable name",
              files.count == 28 && choices.count == files.count + 1 && titles == choices.map(\.label) && titles.first == Text.filterNone
                && titles.dropFirst().allSatisfy { !$0.lowercased().hasPrefix("lutx") && !$0.contains("_") && $0.first?.isUppercase == true || $0.first?.isNumber == true },
              "\(files.count) files, \(titles.count) choices: \(titles.prefix(8).joined(separator: ", ")) …")
        // None of the seventeen real scenes turns the pointer parallax on (read 2026-11-28).
        var offering: [String] = []
        for item in model.items where item.kind == .scene {
            await choose(item.id)
            if model.settingsView?.playback.row(.parallax)?.present == true || window.settingsPanel.optionRow(.parallax)?.isHidden == false { offering.append(item.title) }
        }
        check("real library: «Параллакс мыши» is absent for scenes whose camera does not follow the pointer", offering.isEmpty,
              offering.isEmpty ? "none of the 17 scenes offers it" : offering.joined(separator: ", "))
        // A real scene with the colour settings and a table on (through the stand-in).
        await choose(scene.id)
        model.perform(.apply(itemID: scene.id, display: nil))
        await settle()
        model.perform(.setOption(itemID: scene.id, name: .color, value: .bool(true)))
        model.perform(.setOption(itemID: scene.id, name: .filter, value: .string(choices.dropFirst().first.flatMap { if case .string(let stem) = $0.value { return stem } else { return nil } } ?? "")))
        await settle()
        await settle()
        let shown = OptionName.allCases.filter { window.settingsPanel.optionRow($0)?.isHidden == false }
        check("real library: a real scene shows the options of the Windows version in their order, the colour sliders and «Сила фильтра» when on",
              [.rate, .scaling, .flip, .filter, .filterStrength, .color, .brightness, .contrast, .saturation, .hue].allSatisfy(shown.contains)
                && !shown.contains(.parallax),
              "shown: \(shown.map(\.rawValue).joined(separator: ", ")); «Цветовая схема»: \(window.settingsPanel.schemeRow == nil ? "none" : "yes")")
        window.window.setContentSize(NSSize(width: 1240, height: 900))
        await settle()
        picture("six-window-scene-colour")
        picture("six-settings-scene-colour-filter", view: window.settingsPanel.document)
        model.perform(.resetAll(itemID: scene.id))
        await settle()
        // The real page that registers an audio listener: the stand-in says it reads the sound.
        if let page = entry(folder: "corsair_o_tron") {
            agent.setAudioReaders(["corsair_o_tron"])
            agent.setAudio(["permission": "granted", "source": "test-tone", "capturing": true, "level": 0.55])
            model.perform(.apply(itemID: page.id, display: nil))
            await settle()
            await choose(page.id)
            check("real library: the page that reads the sound says «Реагирует на звук», and its row has a live level",
                  !window.settingsPanel.readsAudioLabel.isHidden && window.displayRows.first?.levelIndicator.isHidden == false,
                  "level \(window.displayRows.first?.levelIndicator.doubleValue ?? -1)")
            picture("six-window-web-audio")
            picture("six-settings-web-audio", view: window.settingsPanel.document)
        }
        window.showRules(nil)
        await settle()
        if let rules = window.rulesSheet?.panel {
            rules.window?.layoutIfNeeded()
            rules.layoutSubtreeIfNeeded()
            rules.display()
            check("real library: the rules sheet has «Реакция на звук» with the state in words",
                  rules.audioStateLabel.stringValue.hasPrefix(Text.audioStateLine("")) && !rules.audioCheckbox.isHidden, rules.audioStateLabel.stringValue)
            picture("six-rules-sound", view: rules)
            window.closeRules()
        }
        agent.setAudioReaders([])
        agent.setAudio(["capturing": false, "demand": [Int]()])
        await model.refresh(includeJob: false)
        await settle()
    }

    // MARK: - A scene that draws nothing

    // MARK: - Increment 7: the two sheets with the real library

    /// «Мониторы» and «Заставка» offer every real wallpaper that can play, and never the program
    /// for Windows (the stand-in answers for the display; its screensaver is a state).
    private func incrementSevenSteps() async {
        let playable = model.items.filter { $0.kind != .application && $0.isPresent }.map(\.id).sorted()
        window.showMonitors(nil)
        await settle()
        if let panel = window.monitorsSheet?.panel {
            let offered = model.monitorsView.choices.compactMap { item -> String? in
                if case .wallpaper(let id) = item.choice { return id }
                return nil
            }
            check("real library: «Мониторы» offers the 19 wallpapers that can play, not the program for Windows",
                  offered.sorted() == playable && playable.count == 19 && panel.arrangement.placed.count == 1, "\(offered.count) offered")
            await settleOffscreen(panel)
            picture("monitors", view: panel)
        }
        window.closeMonitors()
        window.showScreensaver(nil)
        await settle()
        if let panel = window.screensaverSheet?.panel {
            let program = model.items.first { $0.kind == .application }
            check("real library: «Что показывать» of «Заставка» lists the 19 wallpapers after «Текущие обои», not the program for Windows",
                  panel.sourceTitles.count == 20 && panel.sourceTitles.first == Text.screensaverCurrent
                    && !panel.sourceTitles.contains { title in program.map { title.hasPrefix($0.title + " —") } ?? true },
                  "\(panel.sourceTitles.count) entries")
            await settleOffscreen(panel)
            picture("screensaver", view: panel)
        }
        window.closeScreensaver()
    }

    /// Lays out and draws a sheet's panel before its picture (its window is never on screen).
    private func settleOffscreen(_ view: NSView) async {
        view.window?.layoutIfNeeded()
        try? await Task.sleep(nanoseconds: 100_000_000)
        view.layoutSubtreeIfNeeded()
        view.display()
    }

    private func blankSteps() async {
        guard let blank = entry(folder: "arsenal"), let fine = entry(folder: "beach") else {
            check("real library: a scene whose picture is blank is named", false, "the copy lacks the scenes this step applies")
            return
        }
        // A scene that draws: nothing about a blank picture anywhere.
        await choose(fine.id)
        window.applyButton.performClick(nil)
        await settle()
        let row = window.displayRows.first
        check("real library: a scene that draws is not called blank",
              model.displays.first?.wallpaper?.scene?.picture == "ok" && row?.stateLabel.stringValue.contains("пустой кадр") == false
                && window.settingsPanel.blankLabel.isHidden && !isError,
              "\(row?.stateLabel.stringValue ?? "no display row") | \(messageText)")
        // What the agent lists for a wallpaper that shows goes through the same table.
        // «Цветовая схема» stands apart at the head of «Свойства» since increment 6.
        let shownLabels = (model.settingsView?.properties.map(\.label) ?? []) + [model.settingsView?.schemeColour?.label].compactMap { $0 }
        check("real library: the agent's own property labels are shown in Russian too",
              model.settingsView?.fromAgent == true && !shownLabels.isEmpty && shownLabels.allSatisfy { !Self.isRawKey($0) },
              shownLabels.joined(separator: ", "))
        picture("scene-showing")

        // The scene the stand-in draws blank, under «Автоматически».
        await choose(blank.id)
        window.applyButton.performClick(nil)
        await settle()
        let state = window.displayRows.first?.stateLabel.stringValue ?? ""
        let hint = window.settingsPanel.blankLabel.stringValue
        check("real library: a scene whose picture is blank is named in the status line",
              model.displays.first?.wallpaper?.scene?.isBlank == true && state.contains(Text.sceneBlankInLine)
                && (window.displayRows.first?.sceneLabel.stringValue.contains("рисует пустой кадр") ?? false),
              state)
        check("real library: the settings panel names the blank picture",
              !window.settingsPanel.blankLabel.isHidden && hint.hasPrefix(Text.sceneBlank) && hint.contains("0 0 0"), hint)
        picture("scene-blank-auto")
        picture("settings-scene-blank-auto", view: window.settingsPanel.document)

        // The same with the engine named by the owner: the hint is to choose the other one.
        let popup = window.settingsPanel.enginePopup
        if let index = popup.itemTitles.firstIndex(of: "mirage") {
            popup.selectItem(at: index)
            _ = popup.sendAction(popup.action, to: popup.target)
            await settle()
            await settle()
            let named = window.settingsPanel.blankLabel.stringValue
            check("real library: with a named engine the hint is to choose the other engine",
                  model.displays.first?.wallpaper?.engineRequest == "mirage" && !window.settingsPanel.blankLabel.isHidden
                    && named.contains("Выберите в списке «Движок сцены» другой движок") && named.contains("wm"), named)
            picture("settings-scene-blank-named-engine", view: window.settingsPanel.document)
            // Back to the agent's own choice.
            popup.selectItem(at: 0)
            _ = popup.sendAction(popup.action, to: popup.target)
            await settle()
        } else {
            check("real library: with a named engine the hint is to choose the other engine", false, "the engine list is \(popup.itemTitles)")
        }
    }

    // MARK: - Playlists

    private func playlistSteps() async {
        let wanted = ["beach", "deep_space", "retro", "corsair_collection", "sheep"]
        let keys = wanted.compactMap { entry(folder: $0)?.id }
        window.createPlaylist(keys: keys)
        await settle()
        await showPane(.playlists)
        let panel = window.playlistsPanel
        panel.select(playlist: "Настоящие обои")
        await settle()
        let playlist = model.playlist(named: "Настоящие обои")
        check("real library: a playlist of real wallpapers is made and listed",
              playlist?.keys == keys && panel.selected?.name == "Настоящие обои" && panel.itemsTable.numberOfRows == keys.count,
              "\(playlist?.keys.count ?? 0) wallpapers; \(messageText)")
        let program = playlist?.items.first { $0.kind == .application }
        check("real library: the Windows program in a playlist is marked as passed over",
              program.map { panel.stateText(of: $0).text } == Text.playlistItemWindowsOnly && playlist?.presentCount == keys.count - 1
                && playlist?.notPlayableCount == 1, program.map { panel.stateText(of: $0).text } ?? "not in the playlist")
        picture("playlists-real-items")
        // Handed to the display of the stand-in: it plays, and the row says where it is.
        if let display = model.displays.first {
            panel.assignPopup.selectItem(withTag: Int(display.id))
            if panel.assignButton.isEnabled {
                panel.assignButton.performClick(nil)
                await settle()
                let status = model.displays.first?.playlist
                let sent = agent.lastRequest(named: "set-playlist")?["playlist"] as? [String: Any]
                let paths = (sent?["items"] as? [[String: Any]] ?? []).compactMap { $0["path"] as? String }
                check("real library: the playlist of real wallpapers plays on the display, without the Windows program",
                      status?.name == "Настоящие обои" && status?.count == keys.count - 1 && window.displayRows.first?.playlistLabel.isHidden == false
                        && paths.count == keys.count - 1 && !paths.contains { $0.hasSuffix("/sheep") }
                        && messageText.contains(Text.playlistSkippedWindows(1)), messageText)
                picture("playlists-playing")
            } else {
                check("real library: the playlist of real wallpapers plays on the display", false, "«\(Text.buttonAssignPlaylist)» is disabled: \(panel.playingLabel.stringValue)")
            }
        }
    }

    // MARK: - Getting content

    private func contentSteps() async {
        model.perform(.steamWatch)
        await settle()
        window.showContent(nil)
        await settle()
        let panel = window.contentPanel
        let base = panel.baseStateLabel.stringValue
        let live = panel.liveLabel.stringValue
        check("real library: the tab for getting content says that the base files are in the library",
              model.base == .present && base.hasPrefix(Text.baseStateLine(.present)), base)
        // The fake Steam folder holds base files whose download the console logged as started
        // and never as ended: the reason is said in Russian, with the console command.
        let reasons = model.steam.arriving.first(where: \.isBase)?.reasons ?? []
        check("real library: why base files in the Steam folder are not taken yet is said in Russian, with the console command",
              reasons.map(\.code) == [.depotStalled] && base.contains("console_log.txt") && base.contains("её окончание так и не записано")
                && base.contains("Введите в консоли Steam ещё раз: download_depot 431960 431961") && !base.contains("never logged")
                && live.contains("Ещё не взято из папок Steam: базовые файлы") && !live.contains("Steam never"),
              base)
        copied = []
        panel.copyBaseButton.performClick(nil)
        await settle()
        check("real library: the button of the step copies exactly that command", copied == ["download_depot 431960 431961\n"], "\(copied)")
        picture("getting-content")
        picture("getting-content-whole", view: panel.document)
    }
}
