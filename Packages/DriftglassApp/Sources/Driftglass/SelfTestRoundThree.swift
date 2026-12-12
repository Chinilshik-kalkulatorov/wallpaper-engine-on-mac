import AppKit
import DriftglassCore
import LibraryKit

// The self-test steps of increment 11, round 3: the rest of one to one. They run against the
// contract stand-in of the agent with the capabilities of the round (`app-rules`, `hotkeys`,
// `profiles`, `screensaver-displays`, `image`, `web-user-files`, `reset-web-storage`,
// `set-transition`, listed only for these steps), the Workshop in memory of the self-test world and
// a library in the run's folder; they press the real controls of the window and drive its panels.
// No agent process is needed, nothing is put on screen, no synthetic event is posted, no address
// is opened (the recording opener of the run takes them), no key is registered.
//
//   DRIFTGLASS_SELFTEST_ONLY=round-3 Driftglass --selftest <folder>

extension SelfTest {
    private static let roundThree = "round 3: "

    private func press3(_ control: NSControl) async {
        _ = control.sendAction(control.action, to: control.target)
        await settle()
    }

    private func pick3(_ popup: NSPopUpButton, _ title: String) async -> Bool {
        guard let item = popup.itemArray.first(where: { $0.title == title }), item.isEnabled, let action = item.action else { return false }
        _ = NSApp.sendAction(action, to: item.target, from: item)
        await settle()
        return true
    }

    private func steamFile3(_ relative: String) -> URL {
        SelfTestWorld.steamRoot(paths: delegate.paths).appendingPathComponent(relative)
    }

    private func writeSteam3(_ relative: String, _ text: String) {
        let url = steamFile3(relative)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data(text.utf8).write(to: url)
    }

    /// The client's Workshop manifest in the shape the client writes (invented values): `installed`
    /// with the manifest of the copy the client holds, `listed` with the latest manifest.
    private func writeClientManifest3(listed: [String], installed: [String], manifest: String) {
        var text = "\"AppWorkshop\"\n{\n\t\"appid\"\t\t\"431960\"\n\t\"SizeOnDisk\"\t\t\"1\"\n\t\"NeedsUpdate\"\t\t\"0\"\n\t\"NeedsDownload\"\t\t\"0\"\n\t\"WorkshopItemsInstalled\"\n\t{\n"
        for id in installed {
            text += "\t\t\"\(id)\"\n\t\t{\n\t\t\t\"size\"\t\t\"1000\"\n\t\t\t\"timeupdated\"\t\t\"1700000000\"\n\t\t\t\"manifest\"\t\t\"\(manifest)\"\n\t\t}\n"
        }
        text += "\t}\n\t\"WorkshopItemDetails\"\n\t{\n"
        for id in listed {
            text += "\t\t\"\(id)\"\n\t\t{\n\t\t\t\"manifest\"\t\t\"\(manifest)\"\n\t\t\t\"timeupdated\"\t\t\"1700000000\"\n\t\t\t\"latest_timeupdated\"\t\t\"1700000000\"\n\t\t\t\"latest_manifest\"\t\t\"\(manifest)\"\n\t\t}\n"
        }
        text += "\t}\n}\n"
        writeSteam3("steamapps/workshop/appworkshop_431960.acf", text)
    }

    /// The whole of round 3 as its own run.
    func roundThreeOnly(copied: () -> [String], opened: () -> [URL], answer: @escaping (Bool) -> Void, type: @escaping (String?) -> Void) async {
        check("only the steps of increment 11, round 3 were asked for", true, "\(Self.onlyVariable)=round-3: no agent is started, no launchd job is made")
        await model.start(startAgent: false)
        window.render()
        guard let content = findContent(), let agent = selfTestAgent else {
            check("test content for round 3", false, "content/test-clips was not found, or the run has no stand-in")
            return
        }
        window.addURLs([content])
        await settle()
        agent.setStandIn(true)
        await model.refresh(includeJob: false)
        await settle()
        guard let clip = entry(titled: "drift-2560x1664-30fps-h264") else {
            check("test items for round 3", false, "\(model.items.count) items: \(model.items.map(\.title).joined(separator: ", "))")
            return
        }
        await roundThreeFlows(agent: agent, clip: clip, opened: opened)
        agent.setStandIn(false)
    }

    /// The steps. `agent`: the stand-in, switched on. `clip`: a video wallpaper of the library.
    func roundThreeFlows(agent: SelfTestAgent, clip: LibraryEntry, opened: () -> [URL]) async {
        let label = Self.roundThree
        let capabilities = SelfTestAgent.roundOneCapabilities.union(SelfTestAgent.roundTwoCapabilities).union(SelfTestAgent.roundThreeCapabilities)
        for capability in capabilities { agent.setCapability(capability, listed: true) }
        agent.setArrangement(SelfTestAgent.oneDisplay)
        model.dailyUpdateCheck = false
        var reply = true
        var typed: String?
        let runConfirm = window.confirm, runAskText = window.askText
        // The window's own list of running applications (the workspace's), put back at the end.
        let ownApplications = model.runningApplications
        window.confirm = { _, decide in decide(reply) }
        window.askText = { _, decide in decide(typed) }
        defer {
            window.confirm = runConfirm
            window.askText = runAskText
            for capability in capabilities { agent.setCapability(capability, listed: false) }
            agent.setActiveAppRule(nil)
            window.choosePicture = nil
            window.chooseFileForProperty = nil
            model.runningApplications = ownApplications
        }
        await model.refresh(includeJob: false)
        await settle()
        let stand = SelfTestWorld.workshop

        // MARK: «Рекомендации»

        check(label + "three tabs in Wallpaper Engine's order", (0..<window.tabs.segmentCount).map { window.tabs.label(forSegment: $0) ?? "" }
            == ["Установлено", "Рекомендации", "Мастерская"], "\(window.tabs.segmentCount) tabs")
        let before = stand.browseQueries.count
        // In the whole self-test the steps of round 1 opened this tab already (`--show workshop`),
        // and a tab that was opened asks nothing again: «Обновить» asks the rows in view anew.
        let openedBefore = model.explore.opened
        window.show(.workshop)
        await settle()
        if openedBefore { await model.perform(.exploreReload).value }
        _ = await waitUntil { self.model.explore.opened && self.model.explore.loading.isEmpty }
        await settle()
        let asked = stand.browseQueries.count - before
        check(label + "the tray's «Открыть Мастерскую» opens «Рекомендации»; only the rows in view are asked, each with Wallpaper and Everyone",
              window.pane == .explore && !window.explorePanel.isHidden && asked >= 1 && asked <= model.explore.rows.count
                && stand.browseQueries.suffix(asked).allSatisfy { $0.requiredTags.contains("Wallpaper") && $0.requiredTags.contains("Everyone") },
              "\(asked) requests for \(model.explore.rows.count) rows: \(window.explorePanel.rowTitles.prefix(4).joined(separator: " | "))")
        picture("round3-explore")
        if let rowID = model.explore.rows.first?.id, let strip = window.explorePanel.strip(rowID) {
            await press3(strip.followButton)
            await press3(strip.likeButton)
            let state = (try? model.library.store().exploreState()) ?? ExploreState()
            check(label + "★ follows a row and 👍 likes it, kept in the library", state.favorites.contains(rowID) && state.liked.contains(rowID)
                && strip.followButton.title == "★" && strip.likeButton.state == .on, "favorites \(state.favorites), liked \(state.liked)")
        } else {
            check(label + "★ follows a row and 👍 likes it, kept in the library", false, "no row is drawn")
        }
        // «+»: a keyword row of his own.
        window.showExploreNewRow()
        if let panel = window.exploreRowSheet?.panel {
            panel.categoryPopup.selectItem(at: 0)
            panel.categoryChanged(nil)
            panel.valueField.stringValue = "Selftest"
            await press3(panel.createButton)
            _ = await waitUntil { self.model.explore.loading.isEmpty }
            let mine = model.explore.rows.first { $0.isCustom }
            check(label + "«+» makes a row of his own from a keyword, asked at once", mine?.kind == .keyword && mine.flatMap { model.explore.contents[$0.id] } != nil,
                  mine?.title ?? "no row")
            if let mine, let strip = window.explorePanel.strip(mine.id) {
                await press3(strip.moreButton)
                _ = await waitUntil { !self.model.workshop.loading }
                await settle()
                check(label + "«Больше» opens the row as a query of «Мастерская» under a banner", window.pane == .workshop && !window.workshopGrid.bannerRow.isHidden
                    && window.workshopGrid.bannerLabel.stringValue == Text.exploreMoreBanner(mine.title) && stand.browseQueries.last?.searchText == "Selftest",
                      window.workshopGrid.bannerLabel.stringValue)
                picture("round3-more-banner")
                await press3(window.workshopGrid.bannerClose)
                _ = await waitUntil { !self.model.workshop.loading }
                check(label + "the cross of the banner brings the filter panel's query back", model.workshop.related == nil && window.workshopGrid.bannerRow.isHidden,
                      "")
            }
        } else {
            check(label + "«+» makes a row of his own from a keyword, asked at once", false, "no sheet")
        }

        // MARK: Related wallpapers and the block list

        await showPane(.workshop)
        _ = await waitUntil { !self.model.workshop.loading && !self.model.workshop.tiles.isEmpty }
        if let tile = model.workshop.tiles.first {
            window.workshopGrid.select(ids: [tile.id])
            _ = await waitUntil { self.model.workshop.details != .loading }
            await settle()
            let details = window.workshopGrid.details
            let creator = tile.item.creator ?? ""
            _ = await waitUntil { self.model.workshop.authorCounts[creator] != nil }
            await settle()
            let count = model.workshop.authorCounts[creator]
            check(label + "the details offer «Просмотр (N) пресетов», «Просмотреть всё от {author} (N)» with N from his public page, and «Заблок. {author}»",
                  !details.presetsButton.isHidden && details.presetsButton.title.hasPrefix("Просмотр (") && count != nil
                    && details.authorButton.title.hasPrefix("Просмотреть всё от ") && details.authorButton.title.hasSuffix("(\(count ?? -1))")
                    && details.blockButton.title.hasPrefix("Заблок. "), "\(details.presetsButton.title) | \(details.authorButton.title) | \(details.blockButton.title)")
            await press3(details.presetsButton)
            _ = await waitUntil { !self.model.workshop.loading }
            await settle()
            check(label + "presets: the query names the wallpaper (childpublishedfileid), under a banner", stand.browseQueries.last?.childOf == tile.id
                && window.workshopGrid.bannerLabel.stringValue == RelatedTexts.presetsBanner(title: DisplayText.clean(tile.item.title, limit: 120)),
                  window.workshopGrid.bannerLabel.stringValue)
            await press3(window.workshopGrid.bannerClose)
            _ = await waitUntil { !self.model.workshop.loading && !self.model.workshop.tiles.isEmpty }
            window.workshopGrid.select(ids: [tile.id])
            _ = await waitUntil { self.model.workshop.details != .loading }
            await settle()
            let shownBefore = model.workshop.tiles.count
            await press3(window.workshopGrid.details.blockButton)
            let hidden = model.workshop.blockedTiles.count
            check(label + "«Заблок. {author}» hides his files behind the stub tile «Заблокированных обоев: N»", hidden > 0
                && !window.workshopGrid.blockedStubButton.isHidden && window.workshopGrid.blockedStubButton.title == Text.blockedStub(count: hidden)
                && model.workshop.tiles.count == shownBefore - hidden, window.workshopGrid.blockedStubButton.title)
            await press3(window.workshopGrid.blockedStubButton)
            check(label + "the stub shows them, dimmed, after the others", window.workshopGrid.tiles.count == shownBefore
                && window.workshopGrid.tiles.suffix(hidden).allSatisfy(\.blockedAuthor), "\(window.workshopGrid.tiles.count) tiles")
            picture("round3-blocked")
            window.showBlockList()
            if let panel = window.blockListSheet?.panel {
                panel.update(model.blockedAuthors)
                let names = panel.names
                if let unblock = panel.listStack.arrangedSubviews.compactMap({ ($0 as? NSStackView)?.arrangedSubviews.compactMap { $0 as? NSButton }.last }).first {
                    await press3(unblock)
                }
                check(label + "«Заблокированные авторы» lists him and «Разблокировать» takes him off", names.count == 1 && model.blockedAuthors.isEmpty
                    && model.workshop.blockedTiles.isEmpty, "\(names)")
                await press3(panel.doneButton)
            }
        } else {
            check(label + "the details offer the related wallpapers", false, "the grid has no tile")
        }

        // MARK: Updates and the subscriptions

        // The fake Steam tree: the installed row, one Workshop file the client holds and imports,
        // then holds a newer copy of; a new subscription the client lists but has not downloaded.
        let updateID = "2930000901", newID = "2930000902"
        let olderManifest = "5000000000000000001", newerManifest = "5000000000000000002"
        writeSteam3("steamapps/appmanifest_431960.acf", "\"AppState\"\n{\n\t\"appid\"\t\t\"431960\"\n\t\"StateFlags\"\t\t\"4\"\n\t\"installdir\"\t\t\"wallpaper_engine\"\n\t\"buildid\"\t\t\"1000\"\n}\n")
        writeSteam3("steamapps/common/wallpaper_engine/launcher.exe", "MZ")
        if let content = findContent() {
            let folder = SelfTestWorld.makeWorkshopItem(updateID, title: "Selftest: обновление", clip: content.appendingPathComponent("drift-2560x1664-30fps-h264.mp4"),
                                                        paths: delegate.paths)
            SelfTestWorld.age(folder, seconds: 7200)
        }
        writeClientManifest3(listed: [updateID], installed: [updateID], manifest: olderManifest)
        let steamWasRunning = SelfTestWorld.steamRunning.value
        SelfTestWorld.steamRunning.value = true
        model.perform(.steamWatch)
        await settle()
        model.perform(.steamWatch)
        _ = await waitUntil { self.entry(updateID)?.isPresent == true }
        await settle()

        window.showSettings(nil)
        if let sheet = window.settingsSheet {
            sheet.panel.update(model.settingsWindowView, busy: model.isBusy)
            sheet.panel.showTab(1)
            let outline = sheet.panel.general.outline
            check(label + "«Общее» has «Обновления Мастерской» with «Обновлять автоматически» and «Ещё»", outline.contains(Text.updatesHeading)
                && outline.contains(Text.checkboxAutomaticUpdates) && outline.contains(Text.settingsMoreHeading) && !sheet.panel.appRulesButton.isHidden
                && !sheet.panel.hotkeysButton.isHidden, outline.suffix(6).joined(separator: " | "))
            if let box = sheet.panel.row(SettingsWindowView.automaticUpdatesID)?.checkbox {
                box.state = .off
                await press3(box)
                let off = (try? model.library.store().automaticUpdates()) == false
                box.state = .on
                await press3(box)
                check(label + "«Обновлять автоматически» is kept in the library", off && (try? model.library.store().automaticUpdates()) == true, "")
            }
            // «Обновлять автоматически» off: the client's newer copy (and a new subscription it
            // lists) waits for «Обновить».
            await model.perform(.setAutomaticUpdates(false)).value
            writeClientManifest3(listed: [updateID, newID], installed: [updateID], manifest: newerManifest)
            // The client's newer copy has other files (the same files under a new manifest are
            // only noted as the baseline).
            let clientFolder = steamFile3("steamapps/workshop/content/431960/\(updateID)")
            try? Data(#"{"type":"video","file":"loop.mp4","title":"Selftest: обновление 2","preview":"preview.png","tags":["Video","Selftest"],"workshopid":"\#(updateID)"}"#.utf8)
                .write(to: clientFolder.appendingPathComponent("project.json"))
            SelfTestWorld.age(clientFolder, seconds: 3600)
            await press3(sheet.panel.checkSubscriptionsButton)
            let subscriptions = model.updates.subscriptionCheck
            check(label + "«Сверить подписки со Steam» reads the client's list: a new subscription waits for the client's download", subscriptions?.problem == nil
                && subscriptions?.added.contains(newID) == true && model.downloadJobs.contains { $0.workshopID == newID } && !isError
                && messageText == subscriptions.map(Text.subscriptionsChecked), messageText)
            await press3(sheet.panel.checkUpdatesButton)
            _ = await waitUntil { !self.model.updates.checking }
            let checked = model.updates.lastCheck
            check(label + "«Проверить обновления» finds the newer copy the client holds: the tile shows «Обновление»", checked?.failure == nil
                && (checked?.updateCount ?? 0) >= 1 && model.updates.marks[updateID]?.state == .update && model.updates.marks[updateID]?.clientHolds == true
                && entry(updateID)?.updateBadge == UpdateMark.updateBadge && !isError && messageText == checked.map(Text.updatesChecked), messageText)
            picture("round3-settings-general", view: sheet.panel)
            window.closeSettings()
            await settle()
        }
        // «Обновить» takes the client's newer copy.
        await model.perform(.applyUpdate(updateID)).value
        await settle()
        check(label + "«Обновить» takes the client's newer copy; the badge goes", !isError && model.updates.marks[updateID] == nil
            && entry(updateID)?.updateBadge == nil && entry(updateID)?.isPresent == true, messageText)
        // What these steps left in the fake Steam tree and the library goes again.
        await model.perform(.setAutomaticUpdates(true)).value
        for file in ["steamapps/appmanifest_431960.acf", "steamapps/workshop/appworkshop_431960.acf", "steamapps/common/wallpaper_engine",
                     "steamapps/workshop/content/431960/\(updateID)"] {
            try? FileManager.default.removeItem(at: steamFile3(file))
        }
        model.perform(.steamWatch)
        await settle()
        if entry(updateID) != nil {
            model.perform(.removeItems([updateID]))
            await settle()
        }
        if model.downloadJobs.contains(where: { $0.workshopID == newID }) {
            model.perform(.workshopCancelDownload(newID))
            await settle()
        }
        if entry(newID) != nil {
            model.perform(.removeItems([newID]))
            await settle()
        }
        SelfTestWorld.steamRunning.value = steamWasRunning

        // MARK: Application rules

        // The window's own list: the workspace's running applications (no permission); only the
        // count is written down.
        let live = model.appRulesView.running
        check(label + "the window gives the editor the applications that run on this Mac", ownApplications != nil && !live.isEmpty,
              "\(live.count) applications offered")
        model.runningApplications = { [RunningApplication(bundleIdentifier: "com.example.selftest.game", name: "Selftest Game")] }
        window.showAppRules()
        await settle()
        if let panel = window.appRulesSheet?.panel {
            panel.update(model.appRulesView, busy: model.isBusy)
            check(label + "the editor of the application rules offers the applications that run", panel.appPopup.itemTitles.first == "Selftest Game"
                && panel.appPopup.itemTitles.last == Text.appRuleOtherApp, panel.appPopup.itemTitles.joined(separator: ", "))
            panel.fill(app: "com.example.selftest.game", condition: .fullscreen, action: .pause)
            await press3(panel.addButton)
            panel.fill(app: "com.example.selftest.player", condition: .running, action: .loadwallpaper, target: clip.id)
            await press3(panel.addButton)
            let sent = agent.roundThreeState.rules
            check(label + "a rule goes to the wallpapers at once; «Загрузить обои» carries the wallpaper as set takes it; the new rule goes first",
                  sent.count == 2 && sent[0]["action"] as? String == "loadwallpaper" && (sent[0]["target"] as? [String: Any])?["path"] as? String == clip.folderPath
                    && sent[1]["condition"] as? String == "fullscreen", "\(sent.count) rules")
            agent.setActiveAppRule(["index": 1, "app": "com.example.selftest.game", "name": "Selftest Game", "condition": "fullscreen", "action": "pause"])
            await model.refresh(includeJob: false)
            await settle()
            panel.update(model.appRulesView, busy: model.isBusy)
            check(label + "the banner of the active rule shows in the window and in the editor", !window.appRuleBannerLabel.isHidden
                && window.appRuleBannerLabel.stringValue == AppRule.activeBanner(name: "Selftest Game") && !panel.bannerLabel.isHidden,
                  window.appRuleBannerLabel.stringValue)
            picture("round3-app-rules", view: panel)
            agent.setActiveAppRule(nil)
            model.perform(.removeAppRule(0))
            model.perform(.removeAppRule(0))
            await settle()
            await press3(panel.doneButton)
            check(label + "removed rules leave the wallpapers' list empty", agent.roundThreeState.rules.isEmpty && model.automation.appRules.isEmpty, "")
        }

        // MARK: Hot keys

        window.showHotkeys()
        await settle()
        if let panel = window.hotkeysSheet?.panel {
            panel.update(model.hotkeysView, busy: model.isBusy)
            panel.startRecording(.pause)
            panel.recorded(keyCode: 35, modifiers: [.control, .option])
            await settle()
            panel.update(model.hotkeysView, busy: model.isBusy)
            let sent = agent.roundThreeState.hotkeys
            check(label + "«Горячие клавиши» in Wallpaper Engine's groups; a recorded key goes to the wallpapers (a test agent registers nothing)",
                  model.hotkeysView.groups.map(\.title) == ["Воспроизведение", "Общее", "Окна"] && sent.first?["action"] as? String == "pause"
                    && sent.first?["keyCode"] as? Int == 35 && panel.keyLabels[Hotkey.Action.pause.title]?.stringValue == "⌃⌥P"
                    && model.hotkeysView.registrar == "test", "\(sent.count) keys")
            picture("round3-hotkeys", view: panel)
            model.perform(.removeHotkey(action: "pause", value: nil, location: nil))
            await settle()
            await press3(panel.doneButton)
        }

        // MARK: Profiles

        await showPane(.library)
        // In the whole self-test the steps of round 2 leave a playlist in the strip of the
        // display, showing the clip: a click on a tile then plays the playlist from it (round 2)
        // and a wallpaper that shows already is not sent again. The strip is cleared and the
        // display emptied first.
        _ = await model.perform(.stripClear).value
        _ = await model.perform(.stop(display: nil)).value
        await model.refresh(includeJob: false)
        await settle()
        window.grid.click(itemID: clip.id)
        await model.settleClicks()
        await settle()
        let fadeSet = agent.lastRequest(named: "set")
        check(label + "a wallpaper chosen in the window fades in («Выцветание», set-transition)", fadeSet?["transition"] as? String == "fade"
            && fadeSet?["transitionSeconds"] as? Double == AppModel.windowFadeSeconds, "\(fadeSet?["transition"] ?? "none")")
        typed = "Selftest profile"
        await press3(window.saveProfileButton)
        check(label + "«Сохранить профиль…» keeps what every display shows", model.automation.profiles.first?.name == "Selftest profile"
            && model.automation.profiles.first?.displays.first?.wallpaper == clip.id, messageText)
        await press3(window.monitorsButton)
        let loadPicked = await pick3(window.loadProfileButton, "Selftest profile")
        check(label + "«Загрузить профиль» shows it in one request of the wallpapers", loadPicked
            && agent.roundThreeState.profile?["layout"] as? String == "separate", messageText)
        window.closeMonitors()
        window.showHotkeys()
        await settle()
        if let panel = window.hotkeysSheet?.panel {
            panel.update(model.hotkeysView, busy: model.isBusy)
            let offered = panel.assignProfileButton.itemTitles.contains("Selftest profile")
            panel.assign(.profile, name: "Selftest profile")
            panel.recorded(keyCode: 18, modifiers: [.control, .option])
            await settle()
            let given = agent.roundThreeState.hotkeys.first { $0["action"] as? String == "profile" }
            check(label + "«Горячие клавиши → Назначить клавишу: Профилю…» gives a profile a key that goes to the wallpapers", offered && given != nil
                && model.automation.hotkeys.contains { $0.action == .profile && $0.value == "Selftest profile" }, messageText)
            model.perform(.removeHotkey(action: "profile", value: "Selftest profile", location: nil))
            await settle()
            await press3(panel.doneButton)
        }

        // MARK: «Установлено ▾ → Настроить заставку»

        // 1.1.0: the menu is the tab's own («Установлено ▾» inside the tab bar).
        let tabMenu = window.tabBar.menu()
        var chose = false
        if let item = tabMenu.items.first(where: { $0.title == Text.installedMenuScreensaver }), item.isEnabled, let action = item.action {
            chose = NSApp.sendAction(action, to: item.target, from: item)
            await settle()
        }
        window.screensaverModeControl.selectedSegment = 1
        await press3(window.screensaverModeControl)
        window.grid.click(itemID: clip.id)
        await settle()
        let source = (agent.lastRequest(named: "set-screensaver")?["screensaver"] as? [String: Any])?["source"] as? [String: Any]
        check(label + "«Настроить заставку»: «Настраивается отдельно» and a click on a tile makes it the screensaver", chose && !window.screensaverBar.isHidden
            && source?["path"] as? String == clip.folderPath && model.screensaverGridView.chosenKeys.contains(clip.id), window.screensaverHint.stringValue)
        picture("round3-screensaver-mode")
        window.screensaverModeControl.selectedSegment = 0
        await press3(window.screensaverModeControl)
        await press3(window.screensaverDoneButton)
        check(label + "«Совпадает с обоями» gives every display its own wallpaper again", window.screensaverBar.isHidden
            && (agent.lastRequest(named: "set-screensaver")?["screensaver"] as? [String: Any])?["source"] as? String == "current", "")

        // MARK: «Открыть фоновое изображение»

        let picture3 = delegate.paths.supportDirectory.appendingPathComponent("selftest-picture.png")
        if let data = NSImage(size: NSSize(width: 8, height: 8), flipped: false, drawingHandler: { rect in
            NSColor.systemTeal.setFill()
            rect.fill()
            return true
        }).tiffRepresentation.flatMap({ NSBitmapImageRep(data: $0)?.representation(using: .png, properties: [:]) }) {
            try? data.write(to: picture3)
        }
        window.choosePicture = { decide in decide(picture3) }
        let item = window.openWallpaperButton.item(withTitle: Text.openPictureItem)
        if let item, item.isEnabled, let action = item.action {
            _ = NSApp.sendAction(action, to: item.target, from: item)
            await settle()
        }
        let shownPicture = agent.lastRequest(named: "set")?["path"] as? String
        check(label + "«Открыть фоновое изображение» copies the picture and shows it as the still-picture kind", shownPicture?.hasPrefix(model.picturesDirectory.path) == true
            && model.displays.first?.wallpaper?.kind == "image", shownPicture.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "nothing was sent")

        // MARK: The command line

        let runner = ControlRunner(model: model)
        let paused = await runner.run(ControlCommand(verb: .pause))
        let shown = await runner.run(ControlCommand(verb: .getWallpaper))
        let played = await runner.run(ControlCommand(verb: .play))
        check(label + "-control pause, getWallpaper and play against the wallpapers", paused.code == 0 && played.code == 0
            && shown.output == model.displays.first?.wallpaper?.source, "pause \(paused.code), play \(played.code)")
        // 1.1.1: hideIcons and showIcons switch the agent's rule `hideIcons`.
        let hid = await runner.run(ControlCommand(verb: .hideIcons))
        let hideRule = (agent.lastRequest(named: "set-rules")?["rules"] as? [String: Any])?["hideIcons"] as? Bool
        let showedIcons = await runner.run(ControlCommand(verb: .showIcons))
        let showRule = (agent.lastRequest(named: "set-rules")?["rules"] as? [String: Any])?["hideIcons"] as? Bool
        check(label + "-control hideIcons and showIcons send the rule hideIcons to the wallpapers", hid.code == 0 && hideRule == true
            && showedIcons.code == 0 && showRule == false, "hide \(hid.code) \(hideRule.map(String.init) ?? "nil"), show \(showedIcons.code) \(showRule.map(String.init) ?? "nil")")

        // MARK: «Сбросить настройки» and the wizard

        await model.perform(.setFadeTransition(false)).value
        reply = true
        var resetAsks = 0
        window.confirm = { _, decide in
            resetAsks += 1
            decide(reply)
        }
        window.askResetSettings()
        await settle()
        _ = await waitUntil { self.model.windowState.fadeTransition }
        window.confirm = { _, decide in decide(reply) }
        check(label + "«Сбросить настройки» asks once and puts Wallpaper Engine's defaults back (here «Выцветание», switched off before)", resetAsks == 1
            && model.windowState.fadeTransition && messageText.hasPrefix("Настройки возвращены"), messageText)
        window.showWizard()
        if let panel = window.wizardSheet?.panel {
            var pages: [String] = []
            for _ in 0..<3 {
                pages.append(panel.pageLabel.stringValue)
                await press3(panel.nextButton)
            }
            pages.append(panel.pageLabel.stringValue)
            picture("round3-wizard", view: panel)
            panel.themePopup.selectItem(at: 0)
            // The start at login stays as it is in this run (no job description is written).
            panel.loginBox.state = model.loginItemEnabled ? .on : .off
            await press3(panel.nextButton)
            _ = await waitUntil { !self.model.wizardWanted }
            check(label + "the first-run wizard has four pages and is not shown again", pages == WizardPage.allCases.map(Text.wizardPageTitle)
                && (try? model.library.store().wizardShown()) == true && !model.wizardWanted, pages.joined(separator: " → "))
        }
        _ = opened
    }
}
