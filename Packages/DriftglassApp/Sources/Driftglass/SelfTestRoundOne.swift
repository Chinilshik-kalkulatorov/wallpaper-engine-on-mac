import AppKit
import DriftglassCore

// The self-test steps of increment 11, round 1 (as amended on 2026-12-02): the window as Wallpaper
// Engine and the tab «Мастерская» as a native grid. They run against the contract stand-in of the
// agent (with `snapshot` and `steam-row`), a Workshop in memory (`SelfTestWorld.workshop`), a
// Steam client that exists only as files these steps write into the fake Steam tree, and a row
// helper that answers from a script. What a click would open is recorded, never opened; no agent
// process is needed, nothing is put on screen, no real Steam folder is read.
//
//   DRIFTGLASS_SELFTEST_ONLY=round-1 Driftglass --selftest <folder>

/// The row helper of a self-test run: it records the verbs and answers `patch` with "patched".
final class SelfTestRowHelper: SteamRowHelping, @unchecked Sendable {
    private let lock = NSLock()
    private var log: [SteamRowVerb] = []

    var calls: [SteamRowVerb] { lock.withLock { log } }

    func run(_ verb: SteamRowVerb) -> SteamRowOutcome {
        lock.withLock { log.append(verb) }
        let patched = verb != .unpatch
        let result = verb == .patch ? "patched" : (verb == .unpatch ? "unpatched" : "ok")
        return SteamRowOutcome.parse(output: """
            {"backup":null,"changeNumber":40000001,"detail":null,"installed":true,"launcher":"present","patched":\(patched),"result":"\(result)","steamRunning":false}
            """)
    }
}

extension SelfTest {
    private static let roundOne = "round 1: "

    private func steamFile(_ relative: String) -> URL {
        SelfTestWorld.steamRoot(paths: delegate.paths).appendingPathComponent(relative)
    }

    private func writeSteam(_ relative: String, _ text: String) {
        let url = steamFile(relative)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data(text.utf8).write(to: url)
    }

    /// The client's Workshop manifest in the shape the client writes (invented values).
    private func writeClientManifest(listed: [String], installed: [String]) {
        var text = "\"AppWorkshop\"\n{\n\t\"appid\"\t\t\"431960\"\n\t\"SizeOnDisk\"\t\t\"1\"\n\t\"NeedsUpdate\"\t\t\"0\"\n\t\"NeedsDownload\"\t\t\"0\"\n\t\"WorkshopItemsInstalled\"\n\t{\n"
        for id in installed {
            text += "\t\t\"\(id)\"\n\t\t{\n\t\t\t\"size\"\t\t\"1000\"\n\t\t\t\"timeupdated\"\t\t\"1700000000\"\n\t\t\t\"manifest\"\t\t\"5000000000000000001\"\n\t\t}\n"
        }
        text += "\t}\n\t\"WorkshopItemDetails\"\n\t{\n"
        for id in listed {
            text += "\t\t\"\(id)\"\n\t\t{\n\t\t\t\"manifest\"\t\t\"5000000000000000001\"\n\t\t\t\"timeupdated\"\t\t\"1700000000\"\n\t\t\t\"latest_timeupdated\"\t\t\"1700000000\"\n\t\t\t\"latest_manifest\"\t\t\"5000000000000000001\"\n\t\t}\n"
        }
        text += "\t}\n}\n"
        writeSteam("steamapps/workshop/appworkshop_431960.acf", text)
    }

    private func look() async {
        model.perform(.steamWatch)
        await settle()
    }

    /// The last `set` the stand-in was sent: its path.
    private func lastSetPath(_ agent: SelfTestAgent) -> String? { agent.lastRequest(named: "set")?["path"] as? String }

    private func shownPath() -> String? { model.displays.first?.wallpaper?.source }

    private func act(_ control: NSControl) async {
        _ = control.sendAction(control.action, to: control.target)
        await settle()
    }

    /// The whole of round 1 as its own run: the library gets the test clips, the stand-in answers
    /// for the agent.
    func roundOneOnly(copied: () -> [String], opened: () -> [URL], answer: (Bool) -> Void, type: (String?) -> Void) async {
        check("only the steps of increment 11, round 1 were asked for", true, "\(Self.onlyVariable)=round-1: no agent is started, no launchd job is made")
        await model.start(startAgent: false)
        window.render()
        // No wallpapers are running: the one banner says so, with «Запустить».
        check(Self.roundOne + "without the wallpapers' program the window shows one banner with «Запустить»", !window.bannerRow.isHidden
            && window.bannerLabel.stringValue == "Обои не запущены: программа обоев не отвечает" && window.startAgentButton.title == "Запустить"
            && window.startAgentButton.isEnabled && window.cancelButton.toolTip == Text.cancelNeedsEngine, window.bannerLabel.stringValue)
        picture("round1-banner")
        guard let content = findContent(), let agent = selfTestAgent else {
            check("test content for round 1", false, "content/test-clips was not found, or the run has no stand-in")
            return
        }
        window.addURLs([content])
        await settle()
        agent.setStandIn(true)
        await model.refresh(includeJob: false)
        await settle()
        guard let clip = entry(titled: "drift-2560x1664-30fps-h264") else {
            check("test items for round 1", false, "\(model.items.count) items: \(model.items.map(\.title).joined(separator: ", "))")
            return
        }
        await roundOneFlows(agent: agent, clip: clip, copied: copied, opened: opened, answer: answer, type: type)
        agent.setStandIn(false)
    }

    /// The steps. `agent`: the stand-in, switched on. `clip`: a video wallpaper that is in the library.
    func roundOneFlows(agent: SelfTestAgent, clip: LibraryEntry, copied: () -> [String], opened: () -> [URL],
                       answer: (Bool) -> Void, type: (String?) -> Void) async {
        let label = Self.roundOne
        let stand = SelfTestWorld.workshop
        let panel = window.workshopGrid
        // Nothing of the Workshop is asked for before the tab is looked at.
        let requestsAtStart = stand.browseQueries.count
        agent.setCapability("snapshot", listed: true)
        agent.setCapability("steam-row", listed: true)
        agent.setArrangement(SelfTestAgent.oneDisplay)
        SelfTestWorld.steamRunning.value = false
        model.workshopSearchDelay = 0.05
        model.workshopSaveDelay = 0.05
        var closes = 0
        window.closeHandler = { closes += 1 }
        let helper = SelfTestRowHelper()
        let helperBefore = model.steamRowHelper
        model.steamRowHelper = helper
        var steamStarts = 0
        model.startSteam = {
            steamStarts += 1
            return true
        }
        model.steamExitPoll = 0.02
        defer {
            window.closeHandler = nil
            window.askBirthDate = nil
            model.steamRowHelper = helperBefore
            model.startSteam = nil
            agent.setSteamRow(nil)
            agent.setCapability("snapshot", listed: false)
            agent.setCapability("steam-row", listed: false)
            SelfTestWorld.steamRunning.value = false
        }
        _ = await model.perform(.stop(display: nil)).value
        await model.refresh(includeJob: false)
        await showPane(.library)
        window.searchField.stringValue = ""
        _ = window.searchField.sendAction(window.searchField.action, to: window.searchField.target)
        await settle()
        await look()
        check(label + "without an installed row of Wallpaper Engine in Steam the status bar says so, and offers nothing", !window.steamBarLabel.stringValue.isEmpty
            && window.steamBarLabel.stringValue == model.steamBar.text && window.steamBarButton.isHidden
            && [Text.steamBarNoSteam, Text.steamBarRowNotInstalled].contains(window.steamBarLabel.stringValue), window.steamBarLabel.stringValue)

        // MARK: Stage A, the skeleton

        // Round 3 added «Рекомендации» between the two tabs of round 1.
        check(label + "the window is Wallpaper Engine: its title, its tabs, no agent block", window.window.title == "Wallpaper Engine" && Text.appName == "Wallpaper Engine"
            && (0..<window.tabs.segmentCount).map { window.tabs.label(forSegment: $0) ?? "" } == ["Установлено", "Рекомендации", "Мастерская"]
            && window.bannerRow.isHidden && model.engineBanner == nil && window.startAgentButton.superview === window.bannerRow
            && window.applyButton.superview == nil && window.okButton.title == "ОК" && window.cancelButton.title == "Отмена",
              "title «\(window.window.title)», tabs \((0..<window.tabs.segmentCount).map { window.tabs.label(forSegment: $0) ?? "" })")
        check(label + "with one display the grid has no monitor header and acts on every display", model.targetDisplay == nil && model.targetHeader == nil
            && window.targetLabel.isHidden && window.targetPopup.isHidden, "target \(model.targetDisplay.map(String.init) ?? "all")")

        // The snapshot is taken when the window opens; a click on an installed tile shows it at once.
        guard let other = model.items.first(where: { $0.isPresent && $0.id != clip.id && Text.kindNotPlayable($0.kind, title: $0.title) == nil && $0.kind == .video }),
              let clipFolder = clip.folderPath, let otherFolder = other.folderPath else {
            check(label + "a second wallpaper to click", false, "\(model.items.map(\.title))")
            return
        }
        window.grid.click(itemID: clip.id)
        await settle()
        check(label + "a click on an installed tile selects it and shows it on the display at once", window.grid.selectedItem?.id == clip.id
            && lastSetPath(agent) == clipFolder && shownPath() == clipFolder && agent.lastRequest(named: "set")?["display"] == nil,
              "the stand-in was sent \(lastSetPath(agent).map { URL(fileURLWithPath: $0).lastPathComponent } ?? "nothing"); \(messageText)")
        await model.takeSnapshot()
        check(label + "the wallpapers keep what the displays showed when the window opened", agent.holdsSnapshot && model.snapshotTaken && model.cancelBlocked == nil
            && agent.requests.filter { $0.contains("\"snapshot\"") }.last == AgentRequest.snapshot(.take).line, "snapshot held: \(agent.holdsSnapshot)")
        let setsBefore = agent.requests.filter { $0.contains("\"request\":\"set\"") }.count
        window.grid.click(itemID: clip.id)
        await settle()
        check(label + "a click on the tile that shows already sets nothing again", agent.requests.filter { $0.contains("\"request\":\"set\"") }.count == setsBefore, "")
        window.grid.click(itemID: other.id)
        await settle()
        check(label + "the next click shows the next wallpaper", shownPath() == otherFolder && window.grid.selectedItem?.id == other.id, messageText)
        // The arrow keys move the selection and show what it lands on.
        if let index = window.grid.items.firstIndex(where: { $0.id == other.id }) {
            let step = index + 1 < window.grid.items.count ? 1 : -1
            let landed = window.grid.items[index + step]
            window.grid.moveSelection(by: step)
            await settle()
            let playable = landed.isPresent && Text.kindNotPlayable(landed.kind, title: landed.title) == nil
            check(label + "an arrow key moves the selection and shows the wallpaper it lands on", window.grid.selectedItem?.id == landed.id
                && (playable ? shownPath() == landed.folderPath : shownPath() == otherFolder),
                  "landed on «\(landed.title)» (\(playable ? "shown" : "cannot be shown, the display keeps what it had"))")
        }
        picture("round1-installed")
        // «Отмена»: back to what showed when the window opened, then the window closes.
        _ = await click(window.cancelButton, label + "«Отмена»")
        _ = await waitUntil { closes == 1 }
        await settle()
        check(label + "«Отмена» puts back what the displays showed when the window opened, then closes the window", closes == 1 && shownPath() == clipFolder
            && agent.requests.contains(AgentRequest.snapshot(.restore).line) && messageText == Text.changesCancelled, "closes \(closes); \(messageText)")
        // «ОК» keeps what was chosen and lets the snapshot go.
        window.grid.click(itemID: other.id)
        await settle()
        _ = await click(window.okButton, label + "«ОК»")
        _ = await waitUntil { closes == 2 }
        await settle()
        check(label + "«ОК» keeps what was chosen, lets the snapshot go and closes the window", closes == 2 && shownPath() == otherFolder && !agent.holdsSnapshot
            && agent.requests.last { $0.contains("\"snapshot\"") } == AgentRequest.snapshot(.drop).line, "closes \(closes)")
        // A double click on an installed tile: shown, and the window closes. A double click is
        // a click and then the second one: the wallpaper is sent to the wallpapers once.
        if let entry = model.items.first(where: { $0.id == clip.id }) {
            let setsBeforeDouble = agent.requests.filter { $0.contains("\"request\":\"set\"") }.count
            window.grid.click(itemID: clip.id)
            window.activate(entry)
            _ = await waitUntil { closes == 3 }
            await settle()
            let sent = agent.requests.filter { $0.contains("\"request\":\"set\"") }.count - setsBeforeDouble
            check(label + "a double click on an installed tile shows it once and closes the window", closes == 3 && shownPath() == clipFolder && sent == 1,
                  "closes \(closes); set requests \(sent); \(messageText)")
            // Rule 8: a wallpaper without a saved choice plays at volume 50. Checked against the
            // stand-in only (nothing can be heard); every other step keeps the silent default.
            model.soundDefault = .wallpaperEngine
            window.grid.click(itemID: other.id)
            await settle()
            let last = agent.lastRequest(named: "set")
            check(label + "a wallpaper without a saved sound choice is sent with sound at volume 50 (rule 8)", lastSetPath(agent) == otherFolder
                && last?["muted"] as? Bool == false && (last?["options"] as? [String: Any])?["volume"] as? Double == 0.5,
                  "muted \(String(describing: last?["muted"])); options \(String(describing: last?["options"]))")
            model.soundDefault = .silent
            window.grid.click(itemID: clip.id)
            await settle()
        }

        // Several displays: the header, and the grid acts on the chosen one.
        let right = SelfTestAgent.StandInDisplay(id: 78, name: "Тестовый справа", frame: CGRect(x: 1470, y: 0, width: 1920, height: 1080), pixels: (3840, 2160))
        agent.setArrangement(SelfTestAgent.oneDisplay + [right])
        await model.refresh(includeJob: false)
        await settle()
        // In the whole self-test an earlier step may have chosen the right-hand display, and the
        // choice is remembered (browser.lastselectedmonitor): the header then names monitor 2.
        let remembered = model.targetDisplay == 78 ? 78 : Int(SelfTestAgent.displayID)
        check(label + "with several displays the header names the monitor the grid acts on", model.targetDisplay == UInt32(remembered)
            && !window.targetLabel.isHidden && window.targetLabel.stringValue == "Монитор \(remembered == 78 ? 2 : 1) · Выбрать монитор:" && !window.targetPopup.isHidden
            && window.targetPopup.selectedItem?.tag == remembered && window.targetPopup.numberOfItems == 3, window.targetLabel.stringValue)
        window.targetPopup.selectItem(withTag: 78)
        await act(window.targetPopup)
        window.grid.click(itemID: other.id)
        await settle()
        var storedMonitor: String?
        if case .success(let stored) = await model.library.run({ try $0.browserValue(WindowState.monitorKey) }) { storedMonitor = stored }
        check(label + "the chosen monitor is the one a click goes to, and it is remembered", model.targetDisplay == 78 && window.targetLabel.stringValue.hasPrefix("Монитор 2 · ")
            && agent.lastRequest(named: "set")?["display"] as? Int == 78 && storedMonitor != nil && storedMonitor == model.windowState.lastSelectedMonitor,
              "\(window.targetLabel.stringValue); set for display \(agent.lastRequest(named: "set")?["display"] ?? "none")")
        picture("round1-two-displays")
        // «Мониторы»: the display rows live there now, and a click on a display makes it the target.
        window.show(.monitors)
        await settle()
        if let sheet = window.monitorsSheet {
            sheet.panel.arrangement.onChoose?(UInt32(SelfTestAgent.displayID))
            await settle()
            check(label + "the display rows are in «Мониторы», and a click on a display there chooses it for the grid", sheet.isOpen && window.displayRows.count == 2
                && window.displayRows.allSatisfy { $0.window === window.window } && !window.monitorsOverlay.isHidden
                && model.targetDisplay == UInt32(SelfTestAgent.displayID)
                && window.targetPopup.selectedItem?.tag == SelfTestAgent.displayID, "rows \(window.displayRows.count), target \(model.targetDisplay ?? 0)")
            sheet.fit()
            picture("round1-monitors", view: sheet.panel)
            window.closeMonitors()
        }
        agent.setArrangement(SelfTestAgent.oneDisplay)
        await model.refresh(includeJob: false)
        await settle()

        // `--show <place>` and what a second start hands over.
        // Round 3: `--show workshop` (the agent's «Открыть Мастерскую») opens «Рекомендации», as in
        // Wallpaper Engine; `--show browse` the grid of «Мастерская».
        window.show(.workshop)
        await settle()
        let onWorkshop = window.pane == .explore
        window.show(.installed)
        await settle()
        let onInstalled = window.pane == .library
        window.show(.settings)
        await settle()
        let onSettings = window.settingsSheet?.isOpen == true
        if let sheet = window.settingsSheet {
            // Round 2: «Настройки» is a window of its own with three tabs.
            sheet.panel.update(model.settingsWindowView, busy: model.isBusy)
            sheet.panel.showTab(1)
            let steamShown = sheet.panel.shown.steamLines
            check(label + "«Настройки»: «Общее» with the start at login and the Steam row; «О приложении» with the version",
                  sheet.panel.versionLabel.stringValue == Text.settingsVersion(appVersionText) && sheet.panel.engineLabel.stringValue.hasPrefix("Обои работают")
                    && sheet.panel.row(SettingsWindowView.loginItemID) != nil && steamShown == model.steamRowLines && !steamShown.isEmpty,
                  steamShown.joined(separator: " | "))
            if let box = sheet.panel.row(SettingsWindowView.openSteamPageID)?.checkbox {
                box.state = .off
                await act(box)
                let off = !model.windowState.openSteamPageOnSubscribe && !WindowState.load(from: delegate.paths.windowState).openSteamPageOnSubscribe
                box.state = .on
                await act(box)
                check(label + "«Открывать страницу в Steam при подписке» is a setting that is kept", off && model.windowState.openSteamPageOnSubscribe, "")
            } else {
                check(label + "«Открывать страницу в Steam при подписке» is a setting that is kept", false, "the window «Настройки» has no such row")
            }
            sheet.panel.update(model.settingsWindowView, busy: model.isBusy)
            picture("round1-settings", view: sheet.panel)
        }
        window.closeSettings()
        await settle()
        window.show(.screensaver)
        await settle()
        let onScreensaver = window.screensaverSheet?.isOpen == true && window.settingsSheet?.isOpen == false
        window.closeScreensaver()
        check(label + "--show opens the place it names: installed, workshop, settings, screensaver", onWorkshop && onInstalled && onSettings && onScreensaver,
              "workshop \(onWorkshop), installed \(onInstalled), settings \(onSettings), screensaver \(onScreensaver)")
        delegate.handOver(LaunchRequest(show: .workshop))
        await settle()
        let handed = window.pane == .explore
        var quitSource: String?
        let interceptorBefore = delegate.terminationInterceptor
        delegate.terminationInterceptor = { source in
            quitSource = source
            return false
        }
        delegate.handOver(LaunchRequest(quitWindow: true))
        _ = await waitUntil(seconds: 5) { quitSource != nil }
        delegate.terminationInterceptor = interceptorBefore
        check(label + "a second start hands over its place; --quit-window ends the application and leaves the wallpapers playing", handed && quitSource != nil
            && model.snapshot != nil && shownPath() != nil, "handed the place: \(handed); quit asked for: \(quitSource ?? "no")")
        // 1.1.1 touch-up: Steam's «ЗАКРЫТЬ» (--steam-close) that comes while the program itself
        // restarts Steam (its marker in the support folder) closes nothing and stops nothing.
        let marker = delegate.paths.supportDirectory.appendingPathComponent(AppModel.steamRestartMarkerName)
        try? Data("1\n".utf8).write(to: marker)
        var closeSource: String?
        delegate.terminationInterceptor = { source in
            closeSource = source
            return false
        }
        let underWay = model.steamRestartUnderWay
        delegate.handOver(LaunchRequest(steamClose: true))
        _ = await waitUntil(seconds: 2) { closeSource != nil }
        delegate.terminationInterceptor = interceptorBefore
        try? FileManager.default.removeItem(at: marker)
        check(label + "«ЗАКРЫТЬ» in Steam during the program's own restart of Steam closes nothing and stops nothing",
              underWay && closeSource == nil && model.snapshot != nil && shownPath() != nil && !model.steamRestartUnderWay,
              "restart seen: \(underWay); quit asked for: \(closeSource ?? "no")")
        // «Получение обоев» is a sheet under «Файл» now.
        window.showContent(nil)
        await settle()
        if let sheet = window.contentSheet {
            sheet.window.contentView?.layoutSubtreeIfNeeded()
            check(label + "«Получение обоев» is a sheet with the console path of before", sheet.isOpen && window.contentPanel.window === sheet.window
                && window.steamLabel.window === sheet.window && window.contentPanel.openConsoleButton.isEnabled, window.steamLabel.stringValue)
            picture("round1-getting-content")
            window.closeContent()
        }

        // MARK: Stage B, the Workshop

        // «Рекомендации» (round 3) asked its first rows above; the grid's own request is counted from here.
        let requestsBeforeGrid = stand.browseQueries.count
        await showPane(.workshop)
        _ = await waitUntil { !self.model.workshop.loading && self.model.workshop.result != nil }
        await settle()
        let first = model.workshop
        // 1.1.0: after the thumbnails of the first page have arrived, page 2 is asked ahead.
        let gridRequests = stand.browseQueries.suffix(from: requestsBeforeGrid)
        check(label + "«Мастерская» is a native grid: one request for the first page (and page 2 asked ahead), 30 tiles, no web view",
              first.tiles.count == 30 && panel.tiles.count == 30
            && !panel.isHidden && window.workshopPanel.isHidden && window.workshopPanel.webView == nil && gridRequests.filter({ $0.page == 1 }).count == 1
            && gridRequests.allSatisfy({ $0.page == 1 || $0.page == 2 }) && gridRequests.filter({ $0.page == 2 }).count <= 1
            && first.result?.totalPages == 3 && panel.pagerTitles == ["1", "2", "3"] && first.failure == nil,
              "\(panel.countLabel.stringValue); pager \(panel.pagerTitles); requests \(stand.browseQueries.count - requestsBeforeGrid), before \(requestsAtStart)")
        check(label + "the query is the stored filter: the year's trend, only «Для всех», no Windows programs", stand.browseQueries.last?.sort == .trendYear
            && Array(stand.browseQueries.last?.excludedTags.prefix(5) ?? []) == ["Application", "Asset", "Questionable", "Mature", "Unspecified"]
            // 1.1.1 touch-up: then every portrait resolution (the owner's word: no phone wallpapers).
            && stand.browseQueries.last?.excludedTags.dropFirst(5).count == 5
            && stand.browseQueries.last?.excludedTags.dropFirst(5).allSatisfy({ $0.hasPrefix("Portrait") }) == true
            && panel.sortPopup.titleOfSelectedItem == "Популярные (Год)" && panel.boxes["ratingtags|Everyone"]?.state == .on && panel.boxes["ratingtags|Mature"]?.state == .off
            && panel.boxes["typetags|Application"] == nil && panel.filtersButton.title == "Фильтры", "\(stand.browseQueries.last?.excludedTags ?? [])")
        let disabled = panel.sortPopup.itemArray.filter { !$0.isEnabled }.map(\.title)
        check(label + "the orders only Steam serves are shown disabled, «только в Steam»", disabled.count == 6 && disabled.allSatisfy { $0.hasSuffix("— только в Steam") }
            && disabled.contains("Больше всего оценок — только в Steam"), "\(disabled)")
        _ = await waitUntil { panel.pictures.pendingCount == 0 }
        await settle()
        picture("round1-workshop-grid")

        // Search: the query goes after the last key, the order switches, «Точная фраза» appears.
        panel.searchField.stringValue = "ночная гавань"
        panel.searchChanged(nil)
        await settle()
        _ = await waitUntil { !self.model.workshop.loading }
        await settle()
        check(label + "typing searches, switches the order to «Лидеры рейтинга» and offers «Точная фраза»", model.workshop.tiles.map(\.item.title) == ["Selftest: ночная гавань"]
            && stand.browseQueries.last?.searchText == "ночная гавань" && stand.browseQueries.last?.sort == .topRated && panel.sortPopup.titleOfSelectedItem == "Лидеры рейтинга"
            && !panel.exactCheckbox.isHidden, "\(model.workshop.tiles.map(\.item.title)); order \(panel.sortPopup.titleOfSelectedItem ?? "none")")
        panel.exactCheckbox.state = .on
        await act(panel.exactCheckbox)
        check(label + "«Точная фраза» wraps the text in quotes", stand.browseQueries.last?.searchText == "\"ночная гавань\"", stand.browseQueries.last?.searchText ?? "")
        panel.searchField.stringValue = "такого названия нет"
        panel.searchChanged(nil)
        await settle()
        _ = await waitUntil { !self.model.workshop.loading }
        await settle()
        check(label + "a search that finds nothing says so", panel.tiles.isEmpty && !panel.emptyLabel.isHidden && panel.emptyLabel.stringValue == "По вашему запросу обоев не найдено"
            && panel.failureButton.isHidden, panel.emptyLabel.stringValue)
        picture("round1-workshop-empty")
        panel.searchField.stringValue = ""
        panel.searchChanged(nil)
        await settle()
        _ = await waitUntil { !self.model.workshop.loading }
        await settle()
        check(label + "an emptied search box brings the order back", model.workshop.filter.sort == .trendYear && model.workshop.tiles.count == 30 && panel.exactCheckbox.isHidden, "")

        // Filters: a box is a query at once; «(Отфильтровано)»; «Сбросить фильтры».
        let totalBefore = model.workshop.result?.totalCount ?? 0
        if let box = panel.boxes["tags|Anime"] {
            box.state = .off
            await act(box)
            _ = await waitUntil { !self.model.workshop.loading }
            await settle()
            check(label + "an unchecked box excludes its tag, and the button says «Фильтры» with the filter in its tip", stand.browseQueries.last?.excludedTags.contains("Anime") == true
                && (model.workshop.result?.totalCount ?? 0) < totalBefore && panel.filtersButton.title == "Фильтры" && panel.filtersButton.toolTip == Text.filtersButtonTip(filtering: true),
                  "\(totalBefore) → \(model.workshop.result?.totalCount ?? 0)")
            _ = await waitUntil { !self.model.workshopFilterUnsaved }
            let stored = await model.library.run { try $0.workshopFilterState().filter.isOn("Anime", in: .genre) }
            check(label + "the filter state is stored after the change", stored == .success(false), "")
            await act(panel.resetButton)
            _ = await waitUntil { !self.model.workshop.loading }
            await settle()
            check(label + "«Сбросить фильтры» brings the boxes of a fresh installation back", model.workshop.result?.totalCount == totalBefore && panel.filtersButton.title == "Фильтры"
                && panel.boxes["tags|Anime"]?.state == .on, "")
        } else {
            check(label + "the filter panel has the box of a genre", false, "\(panel.boxes.keys.sorted().prefix(8))")
        }
        // The age question before the first 18+ box.
        var asked = 0
        window.askBirthDate = { decide in
            asked += 1
            decide(BirthDate(year: 1990, month: 1, day: 1))
        }
        if let box = panel.boxes["ratingtags|Mature"] {
            box.state = .on
            await act(box)
            _ = await waitUntil { self.model.workshop.ageGateConfirmed && !self.model.workshop.loading }
            await settle()
            check(label + "the first 18+ box asks for a birth date once and stores only the answer", asked == 1 && model.workshop.ageGateConfirmed
                && panel.boxes["ratingtags|Mature"]?.state == .on && stand.browseQueries.last?.excludedTags.contains("Mature") == false
                && model.workshop.result?.totalCount == totalBefore + 1, "asked \(asked) time(s); found \(model.workshop.result?.totalCount ?? 0)")
            await act(panel.resetButton)
            _ = await waitUntil { !self.model.workshop.loading }
            await settle()
        }
        // The pager.
        if let second = panel.pager.button(page: 2) {
            await act(second)
            _ = await waitUntil { !self.model.workshop.loading && self.model.workshop.page == 2 }
            await settle()
            // 1.1.0: page 2 may have been asked ahead; then it shows from the catalogue without a request.
            let shown = model.workshop.result?.query
            check(label + "the pager shows the page that was pressed", model.workshop.page == 2 && shown?.page == 2 && panel.tiles.count == 30
                // The stand-in reads the address back (with the portrait exclusions the address sends).
                && stand.browseQueries.contains { $0.address() == shown?.address() }
                && panel.pager.button(page: 2)?.isEnabled == false, panel.countLabel.stringValue)
            model.perform(.workshopPage(1))
            await settle()
            _ = await waitUntil { !self.model.workshop.loading && self.model.workshop.page == 1 }
            // The arrows of the pager: ‹ is grey on the first page, › steps to the next.
            let previousOff = panel.pager.previousButton?.isEnabled == false
            if let next = panel.pager.nextButton, next.isEnabled {
                await act(next)
                _ = await waitUntil { !self.model.workshop.loading && self.model.workshop.page == 2 }
                await settle()
            }
            check(label + "the pager's arrows: ‹ grey on page 1, › goes to page 2", previousOff && model.workshop.page == 2
                && panel.pager.previousButton?.isEnabled == true, "page \(model.workshop.page)")
            model.perform(.workshopPage(1))
            await settle()
        }
        check(label + "a long query shows the first pages, the neighbours, a gap and the last page",
              WorkshopPager.entries(current: 10, total: 557) == [.page(1), .gap] + (6...14).map { WorkshopPager.Entry.page($0) } + [.gap, .page(557)], "")

        // The details of a tile, then «Подписаться».
        let id = "2930000002"
        let itemRequests = stand.itemRequests.count
        stand.setDescription("Придуманное описание.\n\nВторая строка описания.", for: id)
        panel.select(ids: [id])
        await settle()
        _ = await waitUntil { self.model.workshop.details?.details != nil }
        await settle()
        let details = panel.details
        check(label + "selecting a tile asks its page once and shows the details", stand.itemRequests.count == itemRequests + 1 && details.titleLabel.stringValue == "Selftest: ночная гавань"
            && details.descriptionLabel.stringValue.contains("Вторая строка описания.") && details.authorLabel.stringValue == "Автор: Invented Author"
            && details.stepButton.title == "Подписаться" && details.stepButton.isEnabled && !details.commentButton.isHidden && !details.rateButton.isHidden
            && details.heartButton.title == Text.buttonHeart(false) && details.ratingLabel.stringValue.hasPrefix("★"),
              "«\(details.titleLabel.stringValue)» · \(details.kindLabel.stringValue) · \(details.ratingLabel.stringValue)")
        check(label + "the tags of the selected file are drawn as pills", !details.tagPills.isHidden && details.tagPills.titles.count >= 3
            && details.tagPills.titles.contains("Для всех") && details.tagPills.pillFrames().count == details.tagPills.titles.count
            && details.tagPills.pillFrames().allSatisfy { $0.maxX <= details.tagPills.maxWidth + 0.5 } && details.tagPills.intrinsicContentSize.height >= 18,
              details.tagPills.titles.joined(separator: " | "))
        _ = await waitUntil { panel.pictures.pendingCount == 0 }
        picture("round1-workshop-details")
        let openedBefore = opened().count
        _ = await click(details.stepButton, label + "«Подписаться»")
        var tile = model.workshop.tile(id)
        check(label + "«Подписаться» makes the library wait and asks his Steam to show the page of the file", opened().count == openedBefore + 1
            && opened().last?.absoluteString == "steam://url/CommunityFilePage/\(id)" && tile?.jobText == "ждёт подписки в Steam" && tile?.showsRing == true
            && details.stepButton.title == "Отменить загрузку" && details.statusLabel.stringValue == "ждёт подписки в Steam"
            && details.waiting.map(\.workshopID) == [id] && !details.waitingHeading.isHidden && !isError,
              "asked to open (recorded, not opened): \(opened().last?.absoluteString ?? "nothing"); \(messageText)")
        check(label + "every address a click asked to open is one the application may open", opened().allSatisfy { Self.recordedOpenAllowed($0) }, "\(opened().suffix(3).map(\.absoluteString))")
        picture("round1-workshop-waiting")
        _ = await click(details.heartButton, label + "the heart")
        check(label + "the heart is ours: kept in the library, nothing is asked of Steam", model.workshop.tile(id)?.mark.favourite == true && opened().count == openedBefore + 1
            && details.heartButton.title == Text.buttonHeart(true), messageText)
        _ = await click(details.copyLinkButton, label + "copy the link")
        check(label + "the link of the file is copied", copied().last == "https://steamcommunity.com/sharedfiles/filedetails/?id=\(id)", copied().last ?? "nothing")

        // The Steam client: it lists the file, downloads it, and the library takes it.
        writeSteam("steamapps/appmanifest_431960.acf", "\"AppState\"\n{\n\t\"appid\"\t\t\"431960\"\n\t\"StateFlags\"\t\t\"4\"\n\t\"installdir\"\t\t\"wallpaper_engine\"\n\t\"buildid\"\t\t\"1000\"\n}\n")
        writeSteam("steamapps/common/wallpaper_engine/launcher.exe", "MZ")
        writeClientManifest(listed: [id], installed: [])
        SelfTestWorld.steamRunning.value = true
        await look()
        tile = model.workshop.tile(id)
        check(label + "the tile follows the client: listed there, it waits for Steam", tile?.jobText == "ждёт Steam" && tile?.mark.subscription.map { "\($0)" } == "subscribed"
            && details.waiting.isEmpty, tile?.jobText ?? "no job")
        writeSteam("steamapps/workshop/downloads/431960/\(id)/part.bin", String(repeating: "d", count: 600))
        await look()
        check(label + "while the client downloads the tile and the status bar say so", model.workshop.tile(id)?.jobText == "Steam скачивает"
            && window.steamBarLabel.stringValue == "Steam скачивает 1" && window.steamBarButton.isHidden, window.steamBarLabel.stringValue)
        picture("round1-workshop-downloading")
        try? FileManager.default.removeItem(at: steamFile("steamapps/workshop/downloads/431960/\(id)"))
        if let content = findContent() {
            let folder = SelfTestWorld.makeWorkshopItem(id, title: "Selftest: ночная гавань", clip: content.appendingPathComponent("drift-2560x1664-30fps-h264.mp4"), paths: delegate.paths)
            SelfTestWorld.age(folder, seconds: 7200)
        }
        writeClientManifest(listed: [id], installed: [id])
        await look()
        await look()
        _ = await waitUntil { self.model.workshop.tile(id)?.mark.installed == true }
        await settle()
        tile = model.workshop.tile(id)
        let libraryFolder = model.library.environment.libraryRoot.appendingPathComponent("items/\(id)").path
        check(label + "the arrival is imported and, being the selected tile, shown on the display", tile?.mark.installed == true && tile?.jobText == nil
            && details.stepButton.title == "Отписаться…" && details.statusLabel.stringValue == Text.workshopInstalled && shownPath() == libraryFolder
            && lastSetPath(agent) == libraryFolder, "installed \(tile?.mark.installed ?? false); the display shows \(shownPath().map { URL(fileURLWithPath: $0).lastPathComponent } ?? "nothing")")
        picture("round1-workshop-installed")

        // The status bar: Steam switched the button off; «Перезапустить Steam».
        agent.setSteamRow(["installed": true, "patched": false, "steamRunning": true, "lastRunAt": 5, "lastResult": "steam-running"])
        await model.refresh(includeJob: false)
        await settle()
        check(label + "a row whose button Steam switched off is said in the status bar, with «Перезапустить Steam»",
              window.steamBarLabel.stringValue == "Кнопка «ЗАПУСТИТЬ» в Steam выключена: Steam обновил запись Wallpaper Engine" && !window.steamBarButton.isHidden
                && window.steamBarButton.title == "Перезапустить Steam" && window.steamBarButton.isEnabled, window.steamBarLabel.stringValue)
        picture("round1-status-bar-button-off")
        // The recorded opener stands in for Steam: asked to exit, the client "ends".
        let recorder = window.openAddressHandler
        window.openAddressHandler = { address in
            if address.absoluteString == SteamClientAddresses.exit { SelfTestWorld.steamRunning.value = false }
            return recorder(address)
        }
        _ = await click(window.steamBarButton, label + "«Перезапустить Steam»")
        window.openAddressHandler = recorder
        check(label + "«Перезапустить Steam» asks Steam to quit, has the helper write the launch entry, and starts Steam again", opened().last?.absoluteString == "steam://exit"
            && helper.calls == [.patch] && steamStarts == 1 && messageText == Text.steamRestartDone && !isError && window.steamBarButton.isHidden
            && model.steamRow?.patched == true, "helper: \(helper.calls.map(\.rawValue)); Steam started \(steamStarts) time(s); \(messageText)")
        SelfTestWorld.steamRunning.value = true
        agent.setSteamRow(["installed": true, "patched": true, "steamRunning": true, "lastRunAt": Date().timeIntervalSince1970 + 5, "lastResult": "already"])
        await model.refresh(includeJob: false)
        await look()

        // «Отписаться»: one question, then the page in Steam; the copy goes when the client drops the file.
        var asks = 0
        let confirmBefore = window.confirm
        var question: Confirmation?
        window.confirm = { asked, decide in
            asks += 1
            question = asked
            decide(true)
        }
        _ = await click(details.stepButton, label + "«Отписаться…»")
        _ = await waitUntil { asks == 1 && self.model.workshop.tile(id)?.mark.subscription.map { "\($0)" } == "pendingUnsubscribe" }
        await settle()
        window.confirm = confirmBefore
        check(label + "«Отписаться» asks one question, clears the display and asks his Steam to show the page", asks == 1 && question?.title == "Отписаться от «Selftest: ночная гавань»?"
            && question?.text.contains("когда Steam уберёт обои из списка подписок") == true && opened().last?.absoluteString == "steam://url/CommunityFilePage/\(id)"
            && shownPath() != libraryFolder && FileManager.default.fileExists(atPath: libraryFolder), "\(question?.title ?? "no question"); \(messageText)")
        writeClientManifest(listed: [], installed: [])
        try? FileManager.default.removeItem(at: steamFile("steamapps/workshop/content/431960/\(id)"))
        // The first look that misses the file is not believed yet: the copy stays. A list that
        // is empty where several subscriptions were is believed only ten minutes later.
        await look()
        check(label + "the first look that misses the file leaves the copy alone", model.workshop.tile(id)?.mark.installed == true
            && FileManager.default.fileExists(atPath: libraryFolder + "/project.json"), messageText)
        SelfTestWorld.clock.advance(601)
        await look()
        _ = await waitUntil { self.model.workshop.tile(id)?.mark.installed == false }
        SelfTestWorld.clock.reset()
        check(label + "the copy goes when the client has dropped the file", model.workshop.tile(id)?.mark.installed == false && !FileManager.default.fileExists(atPath: libraryFolder + "/project.json"),
              messageText)

        // A silent Steam, and a page in a format the parser does not know.
        stand.mode = .unavailable
        model.perform(.workshopReload)
        await settle()
        _ = await waitUntil { !self.model.workshop.loading }
        await settle()
        check(label + "a Steam that does not answer is said, with «Перезагрузка»", panel.emptyLabel.stringValue.hasPrefix("Серверы Мастерской Steam недоступны") && !panel.failureButton.isHidden
            && panel.failureButton.title == "Перезагрузка" && panel.tiles.isEmpty, panel.emptyLabel.stringValue)
        picture("round1-workshop-unavailable")
        stand.mode = .formatChanged
        _ = await click(panel.failureButton, label + "«Перезагрузка»")
        _ = await waitUntil { !self.model.workshop.loading }
        await settle()
        check(label + "a changed page format is said, with «Показать страницы Steam здесь»", panel.emptyLabel.stringValue.hasPrefix("Steam изменил формат страницы Мастерской")
            && panel.failureButton.title == "Показать страницы Steam здесь" && !panel.failureButton.isHidden, panel.emptyLabel.stringValue)
        picture("round1-workshop-format-changed")
        stand.mode = .answering
        model.perform(.workshopReload)
        await settle()
        _ = await waitUntil { !self.model.workshop.loading }
        await settle()
        check(label + "the grid comes back when Steam answers in the known format again", panel.tiles.count == 30 && panel.emptyLabel.isHidden && panel.failureButton.isHidden, "")

        // What these steps left in the library and in the fake Steam tree goes again.
        model.perform(.workshopSelect([]))
        model.perform(.workshopFavourite([id], false))
        await settle()
        for file in ["steamapps/appmanifest_431960.acf", "steamapps/workshop/appworkshop_431960.acf", "steamapps/common/wallpaper_engine"] {
            try? FileManager.default.removeItem(at: steamFile(file))
        }
        await look()
        if entry(id) != nil || model.items.contains(where: { $0.id == id }) {
            model.perform(.removeItems([id]))
            await settle()
        }
        await showPane(.library)
        _ = type
        _ = answer
    }
}
