import AppKit
import DriftglassCore
import LibraryKit

// The self-test steps of 1.1.0 (docs/02-architecture.md, "Increment 12 contract"): the tab bar
// with «Установлено ▾» inside its tab, a symbol on every button, the thin overlay scroll bars, the
// side panels that hide and are remembered, the skins with the winter drawing and its budget,
// «Внешний вид» and the new value of the sound rule in «Настройки», one-click «Подписаться» and
// «Отписаться» through a scripted helper, and the fast Workshop (placeholders, five quick clicks
// as one request, the next page asked ahead, a resting pointer, and the timing of the real
// transport against a stand-in with the measured delays). Against the contract stand-in of the
// agent and the Workshop in memory; nothing is put on screen, no synthetic event is posted, no
// address is opened, the helper is never started, no network is reached.
//
//   DRIFTGLASS_SELFTEST_ONLY=v110 Driftglass --selftest <folder>

/// The helper of one-click subscriptions as the self-test plays it: every call is recorded, the
/// answers are scripted. Nothing is started.
final class SelfTestUGCRunner: SteamUGCHelperRunning, @unchecked Sendable {
    private let lock = NSLock()
    private var calls: [[String]] = []
    /// What a run that is not refused answers: `ok` for subscribe and unsubscribe; `--follow`
    /// gives two lines of progress (25 %, 50 %) and then stays open, as a real follow of a file the
    /// client still fetches does, until it is ended from the window (at most 60 s). A follow that
    /// ends before the file is settled drops its share (review of 1.1.0, finding 4).
    var refusal: SteamUGCResult.Outcome?

    var recorded: [[String]] { lock.withLock { calls } }

    func run(arguments: [String], limit: Double, line: @escaping @Sendable (String) -> Void) async -> SteamUGCHelperExit {
        lock.withLock { calls.append(arguments) }
        if let refusal = lock.withLock({ self.refusal }) {
            line(SteamUGCResult(result: refusal).json)
            return SteamUGCHelperExit(status: SteamUGCResult(result: refusal).exitCode)
        }
        let ids = arguments.dropFirst().prefix { $0 != "--follow" && $0 != "--json" }
        for id in ids {
            let state = SteamUGCItemState(raw: 1 | 32)
            line(SteamUGCResult(result: .ok, eresult: arguments.first == "state" ? nil : 1, id: String(id), state: state, bytesDownloaded: 0,
                                bytesTotal: 8_000_000, initMs: 30).json)
        }
        if let index = arguments.firstIndex(of: "--follow"), index + 1 < arguments.count {
            let id = arguments[index + 1]
            for (done, raw) in [(Int64(2_000_000), UInt32(1 | 16)), (4_000_000, 1 | 16)] {
                try? await Task.sleep(nanoseconds: 30_000_000)
                line(SteamUGCResult(result: .ok, id: id, state: SteamUGCItemState(raw: raw), bytesDownloaded: done, bytesTotal: 8_000_000).json)
            }
            let end = Date().addingTimeInterval(60)
            while !Task.isCancelled, Date() < end { try? await Task.sleep(nanoseconds: 50_000_000) }
        }
        return SteamUGCHelperExit(status: 0)
    }
}

/// The Workshop stand-in behind the real network transport, with the delays measured on this Mac
/// (research v110-workshop): 0.7 s a page, 0.15 to 0.35 s a picture. Only for the timing step.
final class SelfTestDelayedWorkshop: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var stand: WorkshopStandIn?
    private var work: Task<Void, Never>?

    override class func canInit(with request: URLRequest) -> Bool { request.url?.scheme == "https" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let stand = Self.stand else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost))
            return
        }
        let host = url.host ?? ""
        let picture = host.hasSuffix("steamusercontent.com") || host.hasSuffix("steamstatic.com")
        let delay = picture ? Double.random(in: 0.15...0.35) : 0.7
        let loader = Handoff(value: self as URLProtocol).value
        let box = UnsafeProtocolBox(loader)
        work = Task.detached {
            let loader = box.value
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled else { return }
            do {
                let data = try await stand.transport.send(WorkshopRequest(kind: picture ? .picture : .page, url: url))
                let type = picture ? "image/png" : "text/html; charset=utf-8"
                let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                               headerFields: ["Content-Type": type, "Content-Length": "\(data.count)"])!
                loader.client?.urlProtocol(loader, didReceive: response, cacheStoragePolicy: .notAllowed)
                loader.client?.urlProtocol(loader, didLoad: data)
                loader.client?.urlProtocolDidFinishLoading(loader)
            } catch {
                loader.client?.urlProtocol(loader, didFailWithError: error)
            }
        }
    }

    override func stopLoading() { work?.cancel() }
}

/// A patch of the accent colour, the reference of the pixel checks.
@MainActor
final class AccentSwatchView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        Palette.accent.setFill()
        bounds.fill()
    }
}

/// Carries the URL protocol into the task that answers it (the system calls it from one thread at a time).
final class UnsafeProtocolBox: @unchecked Sendable {
    let value: URLProtocol
    init(_ value: URLProtocol) { self.value = value }
}

extension SelfTest {
    private static let label110 = "1.1.0: "

    /// The whole of 1.1.0 as its own run.
    func oneOneZeroOnly(opened: () -> [URL]) async {
        check("only the steps of 1.1.0 were asked for", true, "\(Self.onlyVariable)=v110: no agent is started, no launchd job is made")
        await model.start(startAgent: false)
        window.render()
        guard let content = findContent(), let agent = selfTestAgent else {
            check("test content for 1.1.0", false, "content/test-clips was not found, or the run has no stand-in")
            return
        }
        window.addURLs([content])
        await settle()
        agent.setStandIn(true)
        await model.refresh(includeJob: false)
        await settle()
        await oneOneZeroFlows(agent: agent, opened: opened)
        agent.setStandIn(false)
    }

    private func send110(_ control: NSControl) async {
        _ = control.sendAction(control.action, to: control.target)
        await settle()
    }

    /// Every view below `view`, depth first.
    private func allViews(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(allViews) }

    private func visible(_ view: NSView) -> Bool {
        var current: NSView? = view
        while let each = current {
            if each.isHidden || each.alphaValue == 0 { return false }
            current = each.superview
        }
        return view.frame.width > 0 && view.frame.height > 0
    }

    /// The buttons below `view` that show and carry no symbol (check boxes, radio buttons, pager
    /// numbers and value pop-ups are exempt).
    private func buttonsWithoutSymbol(_ view: NSView) -> [String] {
        allViews(view).compactMap { each -> String? in
            guard let button = each as? NSButton, visible(button), !Look.isToggle(button) else { return nil }
            if let popup = button as? NSPopUpButton {
                guard popup.pullsDown else { return nil }
                return popup.itemArray.first?.image == nil ? "▾ " + popup.title : nil
            }
            if Look.isPagerNumber(button.title) || button.title.isEmpty && button.image == nil && button.attributedTitle.length == 0 { return nil }
            // «Подписаться» (AccentButton) draws its symbol itself: its `image` stays nil.
            if let accent = button as? AccentButton { return accent.symbolName == nil ? button.title : nil }
            return button.image == nil ? button.title : nil
        }
    }

    /// The scroll views below `view` that are not the thin overlay kind.
    private func classicScrollViews(_ view: NSView) -> [String] {
        allViews(view).compactMap { each -> String? in
            guard let scroll = each as? NSScrollView else { return nil }
            return (scroll is ThinScrollView && scroll.scrollerStyle == .overlay) ? nil : String(describing: type(of: scroll.documentView ?? scroll))
        }
    }

    /// A picture of a view as a bitmap, for its pixels.
    private func bitmap(_ view: NSView) -> NSBitmapImageRep? {
        view.layoutSubtreeIfNeeded()
        guard let representation = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: representation)
        return representation
    }

    /// The colour at a point of `view` (its own coordinates) in a bitmap of `root`.
    private func pixel(_ rep: NSBitmapImageRep, root: NSView, view: NSView, at point: NSPoint) -> NSColor? {
        let inRoot = root.convert(point, from: view)
        let scale = CGFloat(rep.pixelsWide) / max(1, root.bounds.width)
        let x = Int(inRoot.x * scale)
        let y = root.isFlipped ? Int(inRoot.y * scale) : Int((root.bounds.height - inRoot.y) * scale)
        guard x >= 0, y >= 0, x < rep.pixelsWide, y < rep.pixelsHigh else { return nil }
        return rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB)
    }

    private func luminance(_ colour: NSColor?) -> Double {
        guard let colour else { return 0 }
        return Double(0.2126 * colour.redComponent + 0.7152 * colour.greenComponent + 0.0722 * colour.blueComponent) * 255
    }

    private func distance(_ a: NSColor?, _ b: NSColor?) -> Double {
        guard let a, let b else { return 999 }
        return [abs(a.redComponent - b.redComponent), abs(a.greenComponent - b.greenComponent), abs(a.blueComponent - b.blueComponent)].map { Double($0) * 255 }.max() ?? 999
    }

    /// The mean luminance of the top band of the window's content (0 to 255).
    private func bandLuminance(_ rep: NSBitmapImageRep) -> Double {
        var total = 0.0, count = 0
        let rows = min(rep.pixelsHigh, Int(Double(rep.pixelsHigh) * 100 / max(1, Double(window.dropView.bounds.height))))
        for y in stride(from: 0, to: rows, by: 4) {
            for x in stride(from: 0, to: rep.pixelsWide, by: 8) {
                total += luminance(rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
                count += 1
            }
        }
        return count == 0 ? 0 : total / Double(count)
    }

    func oneOneZeroFlows(agent: SelfTestAgent, opened: () -> [URL]) async {
        let label = Self.label110
        let capabilities = SelfTestAgent.roundOneCapabilities.union(SelfTestAgent.roundTwoCapabilities).union(SelfTestAgent.roundThreeCapabilities)
            .union(SelfTestAgent.oneOneZeroCapabilities)
        for capability in capabilities { agent.setCapability(capability, listed: true) }
        agent.setArrangement(SelfTestAgent.oneDisplay)
        model.dailyUpdateCheck = false
        model.workshopFilterDelay = 0.15
        var questions: [Confirmation] = []
        let reply = true
        let runConfirm = window.confirm
        window.confirm = { question, decide in
            questions.append(question)
            decide(reply)
        }
        var shownMenus: [NSMenu] = []
        window.tabBar.showMenuHandler = { menu, _ in shownMenus.append(menu) }
        let stand = SelfTestWorld.workshop
        // The steps below subscribe in one click; the library keeps such files waiting until the
        // client lists them. What they leave is ended again at the end (later steps of the whole
        // run count the waiting files and read the panels from window-state.json).
        let jobsBefore = Set(model.downloadJobs.map(\.workshopID))
        let entriesBefore = Set(model.items.map(\.id))
        defer {
            window.confirm = runConfirm
            window.tabBar.showMenuHandler = nil
            model.steamUGC = nil
            for capability in capabilities { agent.setCapability(capability, listed: false) }
        }
        await model.refresh(includeJob: false)
        await model.perform(.setWindowSkin("plain")).value
        window.applyLook()
        await showPane(.library)

        // MARK: The tab bar

        let content = window.dropView
        let tabTitles = window.tabBar.tabs.map(\.title)
        check(label + "the tab bar holds «Установлено ▾», «Рекомендации», «Мастерская» with their symbols; the segmented tabs and the «▾» next to them are in no view",
              tabTitles == ["Установлено", "Рекомендации", "Мастерская"] && window.tabBar.window === window.window && window.tabs.superview == nil
                && window.installedMenuButton.superview == nil && window.tabBar.tabs.allSatisfy { $0.image != nil } && window.tabBar.tabs[0].hasMenu
                && window.tabBar.selected == 0, tabTitles.joined(separator: " | "))
        let menu = window.tabBar.menu()
        let items = menu.items.map(\.title)
        check(label + "the menu of «Установлено» says «Настроить обои / Настроить заставку», the current mode ticked, each with a symbol",
              items == [Text.installedMenuWallpapers, Text.installedMenuScreensaver] && Text.installedMenuWallpapers == "Настроить обои"
                && menu.items.first?.state == .on && menu.items.last?.state == .off && menu.items.allSatisfy { $0.image != nil }, items.joined(separator: " | "))
        // A click on the chevron opens the menu (recorded, not shown).
        window.tabBar.showMenu(under: window.tabBar.tabs[0])
        check(label + "the chevron of «Установлено» opens its menu under the tab", shownMenus.count == 1, "\(shownMenus.count) menus")
        if let item = menu.items.last, let action = item.action {
            _ = NSApp.sendAction(action, to: item.target, from: item)
            await settle()
        }
        check(label + "«Настроить заставку» from the tab's menu switches the grid and the tab's symbol",
              model.screensaverMode && window.tabBar.tabs[0].shownSymbol == "moon.stars" && window.tabBar.menu().items.last?.state == .on, "")
        window.tabBar.choose(0)
        await settle()
        check(label + "a click on the active «Установлено» goes back to the wallpapers, as on Windows", !model.screensaverMode && window.tabBar.tabs[0].shownSymbol == nil, "")
        window.tabBar.choose(2)
        await settle()
        check(label + "a click on a tab shows it", window.pane == .workshop && window.tabBar.selected == 2 && !window.workshopGrid.isHidden, "\(window.pane)")
        _ = await waitUntil { self.model.workshop.result != nil && !self.model.workshop.loading }
        await settle()

        // MARK: Symbols and scroll bars

        var missing: [String] = []
        for pane in [MainWindowController.Pane.library, .explore, .workshop] {
            await showPane(pane)
            _ = await waitUntil(seconds: 3) { self.model.explore.loading.isEmpty }
            await settle()
            missing += buttonsWithoutSymbol(content).map { "\(pane): \($0)" }
        }
        check(label + "every visible button of the three tabs carries an SF Symbol (check boxes, radio buttons and page numbers excepted)",
              missing.isEmpty, missing.isEmpty ? "none without" : missing.prefix(12).joined(separator: "; "))
        check(label + "no SF Symbol name of the window is missing on this system", Look.missingSymbols.isEmpty, Look.missingSymbols.sorted().joined(separator: ", "))
        var classic = classicScrollViews(content)
        window.showSettings(nil)
        await settle()
        if let panel = window.settingsSheet?.panel {
            classic += classicScrollViews(panel)
            let settingsMissing = buttonsWithoutSymbol(panel)
            check(label + "every visible button of «Настройки» carries an SF Symbol, and its tabs too",
                  settingsMissing.isEmpty && (0..<panel.tabs.segmentCount).allSatisfy { panel.tabs.image(forSegment: $0) != nil },
                  settingsMissing.joined(separator: "; "))
        }
        check(label + "every scroll view of the window and of «Настройки» is a thin overlay one", classic.isEmpty, classic.joined(separator: ", "))
        let probe = window.workshopGrid.scrollView
        probe.scrollerStyle = .legacy
        check(label + "a thin scroll view stays overlay when the classic style is asked for (as after a mouse is attached)",
              probe.scrollerStyle == .overlay && probe.verticalScroller is ThinScroller && probe.borderType == .noBorder, "")

        // MARK: «Внешний вид» and the sound rule in «Настройки»

        if let panel = window.settingsSheet?.panel {
            let general = model.settingsWindowView.general
            let appearance = general.first
            check(label + "«Общее» begins with «Внешний вид»: «Тема:» with «Обычная / Зимняя / Авто по сезону», «Оформление окна:», «Падающий снег»",
                  appearance?.id == "appearance" && appearance?.title == "Внешний вид"
                    && appearance?.rows.map(\.id) == ["windowSkin", "windowTheme", "winterSnowfall"]
                    && appearance?.rows.first.map { row -> Bool in
                        if case .choice(let choices) = row.control { return choices.map(\.title) == ["Обычная", "Зимняя", "Авто по сезону"] }
                        return false
                    } == true && panel.row("windowSkin") != nil,
                  appearance?.rows.map(\.label).joined(separator: " | ") ?? "no section")
            let playback = model.settingsWindowView.section("playback")
            let fullscreen = playback?.rows.first { $0.id == "whenFullscreen" }
            var offered: [String] = []
            if case .choice(let choices)? = fullscreen?.control { offered = choices.map(\.title) }
            check(label + "«Производительность» offers «Пауза изображения (звук продолжается)» for the cover and the full screen of an agent with pause-picture",
                  offered.contains("Пауза изображения (звук продолжается)") && playback?.lines.contains(Text.settingsPausePictureLine) == true, offered.joined(separator: " | "))
            model.perform(.setEngineSetting(.whenFullscreen, value: .string("pause-picture")))
            await settle()
            let sent = agent.lastRequest(named: "set-rules")?["rules"] as? [String: Any]
            check(label + "choosing it sends whenFullscreen pause-picture to the agent", sent?["whenFullscreen"] as? String == "pause-picture",
                  "\(sent ?? [:])")
            model.perform(.setWindowSkin("winter"))
            await settle()
            let theme = model.settingsWindowView.row("windowTheme")
            check(label + "under winter «Оформление окна» is disabled with its reason, and «Отмена» of «Настройки» puts the skin back",
                  model.windowState.skin == "winter" && theme?.enabled == false && theme?.reason == "Зимняя тема всегда тёмная"
                    && window.settingsSheet?.window.appearance?.name == .darkAqua, theme?.reason ?? "")
            window.closeSettings(cancel: true)
            await settle()
            check(label + "«Отмена» restored the skin", model.windowState.skin == "plain" && Look.skin == .plain, model.windowState.skin)
        }

        // MARK: The panels

        await showPane(.library)
        // From the defaults: the filter column hidden, the details shown (an earlier step of the
        // whole run may have left «Фильтры» open, which 1.1.0 remembers).
        if !window.filterColumn.isHidden { await send110(window.filtersButton) }
        if window.settingsPanel.isHidden { await send110(window.installedDetailsToggle) }
        if let clip = model.items.first { window.grid.select(itemID: clip.id); await settle() }
        let gridBefore = window.grid.scrollView.frame.width
        await send110(window.installedDetailsToggle)
        content.layoutSubtreeIfNeeded()
        let stateFile = WindowState.load(from: model.paths.windowState)
        check(label + "«Показать или скрыть подробности» hides the details of «Установлено», the grid takes the room, and it is remembered",
              window.settingsPanel.isHidden && window.grid.scrollView.frame.width > gridBefore + 100 && stateFile.panels["installed.right"] == false,
              "grid \(Int(gridBefore)) → \(Int(window.grid.scrollView.frame.width))")
        await send110(window.filtersButton)
        check(label + "«Фильтры» shows the filter column, remembered as well, with the accent on its symbol",
              !window.filterColumn.isHidden && WindowState.load(from: model.paths.windowState).panels["installed.left"] == true
                && window.filtersButton.contentTintColor == Palette.accent, "")
        await send110(window.filtersButton)
        picture("v110-installed-details-hidden")
        await send110(window.installedDetailsToggle)
        check(label + "the details come back", !window.settingsPanel.isHidden && window.filterColumn.isHidden, "")
        await showPane(.workshop)
        let grid = window.workshopGrid
        let before = grid.scrollView.frame.width
        let viewMenu = window.makeViewMenu()
        check(label + "«Вид» names the panels of the tab that shows, and «Тема» with the three skins",
              viewMenu.items.map(\.title).prefix(2) == [Text.menuHideFilters, Text.menuHideDetails]
                && viewMenu.items.last?.submenu?.items.map(\.title) == ["Обычная", "Зимняя", "Авто по сезону"]
                && viewMenu.items.first?.keyEquivalentModifierMask == [.control, .command], viewMenu.items.map(\.title).joined(separator: " | "))
        window.toggleFiltersFromMenu(nil)
        await settle()
        window.toggleDetailsFromMenu(nil)
        await settle()
        content.layoutSubtreeIfNeeded()
        window.updateViewMenu(viewMenu)
        let saved = WindowState.load(from: model.paths.windowState).panels
        check(label + "both panels of «Мастерская» collapse to no width, the grid takes the room, «Вид» says «Показать…», the state is saved",
              grid.filterScroll.isHidden && grid.details.isHidden && grid.details.widthConstraint.constant == 0 && grid.scrollView.frame.width > before + 400
                && saved["workshop.left"] == false && saved["workshop.right"] == false
                && viewMenu.items.prefix(2).map(\.title) == [Text.menuShowFilters, Text.menuShowDetails],
              "grid \(Int(before)) → \(Int(grid.scrollView.frame.width)); \(saved)")
        picture("v110-workshop-panels-collapsed")
        window.toggleFiltersFromMenu(nil)
        window.toggleDetailsFromMenu(nil)
        await settle()
        check(label + "and come back", !grid.filterScroll.isHidden && !grid.details.isHidden && grid.details.widthConstraint.constant == 300, "")
        await showPane(.explore)
        window.updateViewMenu(viewMenu)
        check(label + "on «Рекомендации» the panel items of «Вид» are disabled", viewMenu.items.prefix(2).allSatisfy { !$0.isEnabled }, "")

        // MARK: The fast Workshop

        await showPane(.workshop)
        _ = await waitUntil { !self.model.workshop.loading }
        let clicks = stand.browseQueries.count
        for (tag, on) in [("Anime", false), ("Game", false), ("Abstract", false), ("Nature", false), ("Anime", true)] {
            model.perform(.workshopFilterBox(group: "tags", tag: tag, on: on))
        }
        await settle()
        check(label + "five quick clicks of the filter boxes send one request, 300 ms after the last", stand.browseQueries.count - clicks == 1,
              "\(stand.browseQueries.count - clicks) requests")
        await model.perform(.workshopResetFilters).value
        await settle()
        if let result = model.workshop.result, result.currentPage < result.totalPages {
            var next = result.query
            next.page = result.currentPage + 1
            let catalog = model.library.catalog
            var held = false
            for _ in 0..<100 {
                if await catalog.cachedBrowse(next) != nil {
                    held = true
                    break
                }
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
            check(label + "after the thumbnails of the shown page arrived, the next page of the same query was asked ahead (it is held now)", held,
                  "page \(next.page) of \(result.totalPages)")
        } else {
            skip(label + "the next page is asked ahead", "the shown page is the last one")
        }
        let hoverID = model.workshop.tiles.dropFirst(3).first?.id ?? ""
        let itemsBefore = stand.itemRequests.count
        model.perform(.workshopHover(hoverID))
        _ = await waitUntil(seconds: 3) { stand.itemRequests.count > itemsBefore }
        check(label + "a pointer resting on a tile asks its item page ahead", stand.itemRequests.suffix(from: itemsBefore).contains(hoverID), hoverID)
        // The tile that stands in while a page is on its way.
        let cell = WorkshopTileCell()
        cell.loadView()
        cell.view.frame = NSRect(origin: .zero, size: WorkshopTileCell.cellSize)
        cell.configure(WorkshopTile.placeholder(0), pictures: grid.pictures)
        check(label + "a placeholder tile is a neutral fill with a symbol and no title", cell.thumbnail.placeholderSymbol == "photo" && cell.titleLabel.stringValue.isEmpty, "")
        picture("v110-placeholder-tile", view: cell.view)
        await workshopTiming(label: label)

        // MARK: One click

        let runner = SelfTestUGCRunner()
        model.steamUGC = SteamUGCClient(runner: runner)
        let target = model.workshop.tiles.first { !$0.mark.installed && $0.step == .subscribe && !$0.item.tags.contains("Preset") }?.id ?? ""
        grid.select(ids: [target])
        await settle()
        let details = grid.details
        check(label + "«Подписаться» is the accent's blue button", details.stepButton.accented && details.stepButton.title == "Подписаться"
            && details.stepButton.symbolName == "arrow.down.circle", details.stepButton.title)
        let accentCheck = { (name: String) async in
            // A swatch of the accent drawn by the same window, in the same picture, is the reference.
            let swatch = AccentSwatchView(frame: NSRect(x: 2, y: 2, width: 12, height: 12))
            content.addSubview(swatch)
            defer { swatch.removeFromSuperview() }
            guard let rep = self.bitmap(content) else { return }
            let drawn = self.pixel(rep, root: content, view: details.stepButton, at: NSPoint(x: 5, y: details.stepButton.bounds.midY))
            let accent = self.pixel(rep, root: content, view: swatch, at: NSPoint(x: 6, y: 6))
            self.check(label + name, details.stepButton.accented && self.distance(drawn, accent) <= 12,
                       "drawn \(drawn.map { "\($0)" } ?? "nothing"), accent \(accent.map { "\($0)" } ?? "nothing")")
        }
        await accentCheck("in the picture «Подписаться» is drawn in the accent colour (within 12 of 255)")
        picture("v110-plain-workshop-details")
        let openedBefore = opened().count
        _ = await click(details.stepButton, label + "«Подписаться» in one click")
        await window.pendingQuestion?.value
        await settle()
        _ = await waitUntil(seconds: 3) { self.model.workshopProgress[target]?.downloaded == 4_000_000 }
        await settle()
        let tile = model.workshop.tile(target)
        check(label + "one click subscribes through the helper, opens nothing in Steam, and the tile follows the client with its share",
              runner.recorded.contains(["subscribe", target, "--json"]) && opened().count == openedBefore
                && messageText.hasPrefix("Подписка оформлена в Steam") && tile?.jobText == "Steam скачивает: 50 %"
                && runner.recorded.contains { $0.contains("--follow") && $0.first == "state" },
              "\(runner.recorded) | \(tile?.jobText ?? "no tile") | \(messageText)")
        // The subscription is made: nothing asks for a click in Steam any more.
        check(label + "a one-click subscription is not listed under «Ждут подписки в Steam», the Steam bar does not count it, its step is «Отменить загрузку»",
              !model.waitingForSubscription.contains { $0.workshopID == target } && !model.steamBar.text.hasPrefix("Ждут подписки")
                && details.stepButton.title == "Отменить загрузку" && !details.stepButton.accented,
              "\(model.waitingForSubscription.map(\.workshopID)) | \(model.steamBar.text) | \(details.stepButton.title)")
        picture("v110-one-click-progress")
        // A preset whose base the library lacks asks «Подписаться на оба?».
        let preset = "2930000006"
        let base = "2930000070"
        stand.setRequired(WorkshopRequiredItem(workshopID: base, title: "Selftest: мастерская 70"), for: preset)
        // An earlier step may hold the preset's page from before it named its base.
        _ = try? await model.library.catalog.details(id: preset, tile: nil, policy: .refresh)
        if model.workshop.tile(preset) != nil {
            grid.select(ids: [preset])
            await settle()
            questions = []
            _ = await click(details.stepButton, label + "«Подписаться» of a preset")
            await window.pendingQuestion?.value
            await settle()
            check(label + "a preset asks «Подписаться на оба?» naming its base, and both are subscribed in one run",
                  questions.first?.title == "Подписаться на оба?" && questions.first?.text.contains("Selftest: мастерская 70") == true
                    && runner.recorded.contains(["subscribe", preset, base, "--json"]), "\(questions.map(\.title)) | \(runner.recorded.suffix(2))")
        } else {
            skip(label + "a preset asks «Подписаться на оба?»", "the preset of the stand-in is not on the shown page")
        }
        // Steam not running: today's Steam page, with the reason.
        runner.refusal = .steamNotRunning
        let fallbackID = model.workshop.tiles.first { $0.step == .subscribe && !$0.item.tags.contains("Preset") && $0.id != target }?.id ?? ""
        grid.select(ids: [fallbackID])
        await settle()
        _ = await click(details.stepButton, label + "«Подписаться» while Steam is not running")
        await window.pendingQuestion?.value
        await settle()
        check(label + "while Steam is not running «Подписаться» opens the file's page in Steam and says why",
              opened().last?.absoluteString == "steam://url/CommunityFilePage/\(fallbackID)" && messageText.contains("Steam не запущен"), messageText)
        runner.refusal = nil
        // «Отписаться» in one click (after the question).
        grid.select(ids: [target])
        await settle()
        if details.stepButton.title == "Отменить загрузку" || details.stepButton.title == "Отписаться…" {
            let pageCount = opened().count
            window.askUnsubscribe(target)
            _ = await waitUntil(seconds: 5) { runner.recorded.contains(["unsubscribe", target, "--json"]) }
            await settle()
            check(label + "«Отписаться» goes through the helper after the question and opens no page",
                  runner.recorded.contains(["unsubscribe", target, "--json"]) && opened().count == pageCount && messageText.hasPrefix("Подписка на"),
                  messageText)
        } else {
            check(label + "«Отписаться» goes through the helper after the question and opens no page", false, "the button reads \(details.stepButton.title)")
        }
        model.endDownloadFollows()
        // The waits these steps made end again, through the scripted helper (nothing is opened).
        let cleanup = SelfTestUGCRunner()
        model.steamUGC = SteamUGCClient(runner: cleanup)
        for id in Set(model.downloadJobs.map(\.workshopID)).subtracting(jobsBefore).sorted() {
            await model.perform(.workshopCancelDownload(id)).value
            await settle()
        }
        _ = await waitUntil(seconds: 5) { Set(self.model.downloadJobs.map(\.workshopID)).subtracting(jobsBefore).isEmpty }
        // Their entries (files that are not here) go too, as the 1.0.0 steps do with theirs: later
        // steps count the pictures of the files that are not here.
        let leftEntries = model.items.filter { !entriesBefore.contains($0.id) && !$0.isPresent }.map(\.id)
        if !leftEntries.isEmpty {
            await model.perform(.removeItems(leftEntries)).value
            await settle()
        }
        check(label + "the waits of one-click subscriptions made here end again, and their files that are not here leave the grid (later steps count them)",
              Set(model.downloadJobs.map(\.workshopID)).subtracting(jobsBefore).isEmpty
                && !model.items.contains { !entriesBefore.contains($0.id) && !$0.isPresent },
              "still waiting: \(Set(model.downloadJobs.map(\.workshopID)).subtracting(jobsBefore).sorted()); entries removed: \(leftEntries.sorted())")
        model.steamUGC = nil

        // MARK: The skins

        await showPane(.library)
        let plainRep = bitmap(content)
        picture("v110-plain-installed")
        model.perform(.setWindowSkin("winter"))
        await settle()
        check(label + "«Зимняя»: dark appearance, the backdrop below every control, the snow still in the self-test",
              Look.skin == .winter && window.window.appearance?.name == .darkAqua && !window.backdrop.isHidden && content.subviews.first === window.backdrop
                && window.backdrop.flakeLayers.isEmpty && window.window.titlebarAppearsTransparent, "")
        if let rep = bitmap(content), let plainRep, let cap = window.tabBar.selectedCapRect, let back = bitmap(window.backdrop) {
            var brightest = 0.0
            for x in stride(from: cap.minX, to: cap.maxX, by: 2) {
                for y in stride(from: cap.minY, to: cap.maxY, by: 1) {
                    brightest = max(brightest, luminance(pixel(rep, root: content, view: window.tabBar, at: NSPoint(x: x, y: y))))
                }
            }
            check(label + "the snow cap over the selected tab has pixels brighter than 230", brightest > 230, "brightest \(Int(brightest))")
            // The backdrop alone: its top band (frost) against its middle (none).
            let band = bandLuminance(back), middle = bandLuminance(back.cropped(rows: 0.45...0.6) ?? back)
            check(label + "the frost band at the top of the winter backdrop is brighter than its plain middle, and differs from the plain skin's top",
                  band > middle + 2 && band != bandLuminance(plainRep), String(format: "band %.1f, middle %.1f, plain top %.1f", band, middle, bandLuminance(plainRep)))
        }
        picture("v110-winter-installed")
        await showPane(.workshop)
        grid.select(ids: [model.workshop.tiles.first { $0.step == .subscribe }?.id ?? ""])
        await settle()
        await accentCheck("in winter «Подписаться» keeps the accent's blue")
        picture("v110-winter-workshop-details")

        // The snow's budget, on a backdrop of its own at the size of his display.
        let snow = WinterBackdropView(frame: NSRect(x: 0, y: 0, width: 1470, height: 900))
        snow.live = true
        snow.reduceMotionHook = false
        snow.lowPowerHook = false
        snow.snowfall = true
        snow.refreshSnow()
        let layers = snow.flakeLayers.count
        let animations = snow.flakeAnimations
        check(label + "the falling snow: at most 60 flake layers from at most 3 pictures, every animation at no more than 30 frames a second",
              layers > 0 && layers <= 60 && Set(snow.flakeLayers.compactMap { $0.contents.map { ObjectIdentifier($0 as AnyObject) } }).count <= 3
                && !animations.isEmpty && animations.allSatisfy { $0.preferredFrameRateRange.maximum <= 30 },
              "\(layers) layers, \(animations.count) animations")
        snow.setSeen(false)
        let pausedSpeed = snow.snowSpeed
        snow.setSeen(true)
        check(label + "a covered window holds the snow still (speed 0) and lets it fall again when seen", pausedSpeed == 0 && snow.snowSpeed == 1, "")
        snow.reduceMotionHook = true
        check(label + "under «Уменьшение движения» no flake animates", snow.flakeLayers.isEmpty && snow.flakeAnimations.isEmpty, "")
        snow.reduceMotionHook = false
        snow.lowPowerHook = true
        check(label + "in the energy-saving mode no flake animates", snow.flakeLayers.isEmpty, "")
        _ = bitmap(snow)
        check(label + "the frost pictures stay within 3.5 MB", snow.frostBytes > 0 && snow.frostBytes <= 3_500_000, "\(snow.frostBytes) bytes")
        model.perform(.setWindowSkin("seasonal"))
        await settle()
        let expected = WindowSkin.effective(choice: "seasonal", date: model.today())
        check(label + "«Авто по сезону» follows the calendar", Look.skin == expected, "\(expected)")

        // The header of a narrow window.
        model.perform(.setWindowSkin("plain"))
        await settle()
        let frame = window.window.frame
        window.window.setFrame(NSRect(x: frame.minX, y: frame.minY, width: 1180, height: frame.height), display: false)
        window.updateHeaderCompaction()
        let narrow = window.monitorsButton.imagePosition == .imageOnly && window.settingsButton.imagePosition == .imageOnly
        window.window.setFrame(NSRect(x: frame.minX, y: frame.minY, width: 1300, height: frame.height), display: false)
        window.updateHeaderCompaction()
        check(label + "below 1240 pt the right-hand buttons of the tab row keep only their symbols", narrow && window.monitorsButton.imagePosition == .imageLeading, "")
        // The window's own width (1200 pt) with no resize seen, and a button whose decoration set
        // its position again: the next drawing makes the header compact.
        window.window.setFrame(NSRect(x: frame.minX, y: frame.minY, width: 1200, height: frame.height), display: false)
        window.monitorsButton.imagePosition = .imageLeading
        window.renderLook(pane: window.pane)
        check(label + "at the default 1200 pt the header is compact after a drawing, without a resize",
              window.monitorsButton.imagePosition == .imageOnly && window.reloadButton.imagePosition == .imageOnly, "")
        window.window.setFrame(frame, display: false)
        window.updateHeaderCompaction()
        await settle()
    }

    /// The real transport and disk cache against the stand-in with the measured delays: cold, the
    /// first page within 1.5 s and every thumbnail within 4 s; warm (a new catalogue over the same
    /// disk cache, as after a relaunch), everything within 0.3 s.
    private func workshopTiming(label: String) async {
        SelfTestDelayedWorkshop.stand = SelfTestWorld.workshop
        let folder = delegate.paths.supportDirectory.appendingPathComponent("v110-speed-cache", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func catalogue() -> WorkshopCatalog {
            var network = WorkshopNetworkTransport.Configuration()
            network.makeSessionConfiguration = { _ in
                let session = URLSessionConfiguration.ephemeral
                session.protocolClasses = [SelfTestDelayedWorkshop.self]
                return session
            }
            var configuration = WorkshopCatalog.Configuration()
            configuration.diskCache = WorkshopDiskCache(directory: folder)
            return WorkshopCatalog.live(configuration: configuration, network: network)
        }
        let query = WorkshopFilter.defaults.query(page: 2, searchText: "", ageGateConfirmed: false)
        func measure(_ catalog: WorkshopCatalog) async -> (page: Double, pictures: Double, count: Int)? {
            let start = Date()
            guard let page = try? await catalog.browse(query, policy: .normal, priority: .interactive) else { return nil }
            let pageTime = Date().timeIntervalSince(start)
            let store = WorkshopPictureStore()
            store.catalog = catalog
            let addresses = page.items.compactMap(\.thumbnailURL)
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                var resumed = false
                store.onPageLoaded = {
                    guard !resumed else { return }
                    resumed = true
                    continuation.resume()
                }
                store.loadPage(addresses, maxPixelSize: WorkshopTileCell.thumbnailPixels)
            }
            let loaded = addresses.filter { store.image($0, maxPixelSize: WorkshopTileCell.thumbnailPixels, owner: AnyHashable("timing")) { _ in } != nil }.count
            return (pageTime, Date().timeIntervalSince(start), loaded)
        }
        guard let cold = await measure(catalogue()) else {
            check(label + "the real transport: a cold page within 1.5 s and every thumbnail within 4 s", false, "the page could not be had")
            return
        }
        check(label + "the real transport with the measured delays: a cold page within 1.5 s and all its thumbnails within 4 s (not one a second)",
              cold.page <= 1.5 && cold.pictures <= 4 && cold.count >= 20, String(format: "page %.2f s, %d thumbnails by %.2f s", cold.page, cold.count, cold.pictures))
        guard let warm = await measure(catalogue()) else {
            check(label + "warm, from the disk cache, within 0.3 s", false, "the page could not be had")
            return
        }
        check(label + "warm (a new catalogue over the same disk cache, as after a relaunch): the page and every thumbnail within 0.3 s",
              warm.pictures <= 0.3 && warm.count == cold.count, String(format: "page %.3f s, %d thumbnails by %.3f s", warm.page, warm.count, warm.pictures))
    }
}

extension NSBitmapImageRep {
    /// The rows between two fractions of the height, as a bitmap of their own.
    func cropped(rows: ClosedRange<Double>) -> NSBitmapImageRep? {
        guard let image = cgImage else { return nil }
        let top = Int(Double(pixelsHigh) * rows.lowerBound), bottom = Int(Double(pixelsHigh) * rows.upperBound)
        guard bottom > top, let part = image.cropping(to: CGRect(x: 0, y: top, width: pixelsWide, height: bottom - top)) else { return nil }
        return NSBitmapImageRep(cgImage: part)
    }
}
