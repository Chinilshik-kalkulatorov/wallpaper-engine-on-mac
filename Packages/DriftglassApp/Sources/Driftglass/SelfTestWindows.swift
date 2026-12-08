import AppKit
import DriftglassCore

/// The part of the self-test for increment 9: «Перенести с Windows…» through the real sheet, on a
/// synthetic copy of a Windows PC that this run writes into its own run-time directory (every name,
/// id and value invented; never the owner's library or folders), then the download plan in batches
/// (a trial line, the Steam log of the fake Steam tree answering it, the calibration, «Сбросить»),
/// the plan per item and «Подписки в Steam» / «Избранное в Steam» (recorded, never opened).
///
/// The agent is the contract stand-in of the self-test (no process; nothing is played), so
/// «Поставить, как было на Windows» is seen as the requests it gets.
@MainActor
final class WindowsTransferCheck {
    private unowned let delegate: AppDelegate
    private let window: MainWindowController
    private let output: URL
    private let check: (String, Bool, String) -> Void
    private let recordPicture: (String) -> Void
    private let copied: () -> [String]
    private let opened: () -> [URL]
    private var pictureCount = 0

    /// The invented Workshop ids of the copy: 8801 and 8802 downloaded on Windows, 8803 to 8805
    /// subscribed and not downloaded (the self-test's Web API knows their sizes).
    static let downloaded = ["8801", "8802"]
    static let notDownloaded = ["8803", "8804", "8805"]

    init(delegate: AppDelegate, window: MainWindowController, output: URL, check: @escaping (String, Bool, String) -> Void,
         recordPicture: @escaping (String) -> Void, copied: @escaping () -> [String], opened: @escaping () -> [URL]) {
        self.delegate = delegate
        self.window = window
        self.output = output
        self.check = check
        self.recordPicture = recordPicture
        self.copied = copied
        self.opened = opened
    }

    private var model: AppModel { delegate.model }
    private var sheet: WindowsTransferPanel? { window.windowsSheet?.panel }

    private func settle() async {
        await model.waitUntilIdle()
        window.render()
        window.windowsSheet?.panel.layoutSubtreeIfNeeded()
    }

    private func picture(_ name: String, view: NSView? = nil) {
        guard let target = view ?? sheet else { return }
        pictureCount += 1
        let file = String(format: "windows-%02d-%@.png", pictureCount, name)
        if OffscreenPicture.write(target, to: output.appendingPathComponent(file)) {
            recordPicture(file)
        } else {
            check("picture \(name)", false, "the view could not be drawn into a file")
        }
    }

    // MARK: - The synthetic copy

    private func write(_ text: String, _ url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    /// Writes the copy below the run-time directory and returns its root.
    private func makeCopy() throws -> URL {
        let root = delegate.paths.supportDirectory.appendingPathComponent("selftest-windows/PC", isDirectory: true)
        try? FileManager.default.removeItem(at: root)
        let steamapps = root.appendingPathComponent("SteamLibrary/steamapps", isDirectory: true)
        let content = steamapps.appendingPathComponent("workshop/content/431960", isDirectory: true)
        let engine = steamapps.appendingPathComponent("common/wallpaper_engine", isDirectory: true)
        try write(#"{"type":"video","file":"clip.mp4","title":"Selftest: видео с Windows","workshopid":"8801"}"#, content.appendingPathComponent("8801/project.json"))
        try Data(repeating: 0x5A, count: 4096).write(to: content.appendingPathComponent("8801/clip.mp4"))
        try write(#"{"type":"web","file":"index.html","title":"Selftest: страница с Windows","workshopid":"8802","general":{"properties":{"showclock":{"type":"bool","value":true,"text":"Clock","order":0}}}}"#,
                  content.appendingPathComponent("8802/project.json"))
        try write("<html><body>Selftest</body></html>", content.appendingPathComponent("8802/index.html"))
        try write(#"{"type":"video","file":"own.mp4","title":"Selftest: свой проект"}"#, engine.appendingPathComponent("projects/myprojects/selftest_own/project.json"))
        try Data(repeating: 0x4F, count: 2048).write(to: engine.appendingPathComponent("projects/myprojects/selftest_own/own.mp4"))
        var details = ""
        for id in Self.downloaded + Self.notDownloaded {
            details += "\t\t\"\(id)\"\r\n\t\t{\r\n\t\t\t\"manifest\"\t\t\"1\"\r\n\t\t\t\"timetouched\"\t\t\"0\"\r\n\t\t\t\"subscribedby\"\t\t\"1\"\r\n\t\t}\r\n"
        }
        let installed = Self.downloaded.map { "\t\t\"\($0)\"\r\n\t\t{\r\n\t\t\t\"size\"\t\t\"4096\"\r\n\t\t\t\"manifest\"\t\t\"1\"\r\n\t\t}\r\n" }.joined()
        try write("\"AppWorkshop\"\r\n{\r\n\t\"appid\"\t\t\"431960\"\r\n\t\"WorkshopItemsInstalled\"\r\n\t{\r\n\(installed)\t}\r\n\t\"WorkshopItemDetails\"\r\n\t{\r\n\(details)\t}\r\n}\r\n",
                  steamapps.appendingPathComponent("workshop/appworkshop_431960.acf"))
        let windows = "E:/Selftest/steamapps"
        let playlist = """
            {"name": "Selftest: вечер", "items": ["\(windows)/workshop/content/431960/8801/clip.mp4", "\(windows)/workshop/content/431960/8802/index.html",
             "\(windows)/workshop/content/431960/8803/scene.pkg", "\(windows)/common/wallpaper_engine/projects/myprojects/selftest_own/own.mp4"],
             "settings": {"delay": 30, "mode": "timer", "order": "sorted", "transition": "0", "transitiontime": 1000}}
            """
        try write("""
            {"?installdirectory": "\(windows)/common/wallpaper_engine",
             "selftest": {"general": {"playlists": [\(playlist)],
               "wallpaperconfig": {"layout": 0, "selectedwallpapers": {"Monitor0": {"file": "\(windows)/workshop/content/431960/8801/clip.mp4", "playlist": \(playlist)}}}},
              "version": 5,
              "wproperties": {"\(windows)/workshop/content/431960/8802/index.html": {"Monitor0": {"showclock": false}}}}}
            """.replacingOccurrences(of: "\n", with: "\r\n"), engine.appendingPathComponent("config.json"))
        return root
    }

    private func fingerprint(_ folder: URL) -> [String] { SelfTestWorld.fingerprint(folder) }

    // MARK: - The run

    func run() async {
        guard let agent = selfTestAgent else {
            check("windows: the stand-in of the agent", false, "the run has no stand-in")
            return
        }
        let root: URL
        do {
            root = try makeCopy()
        } catch {
            check("windows: the synthetic copy of a Windows PC is written", false, "\(error)")
            return
        }
        agent.setStandIn(true)
        // Room for the copies whatever an earlier step left the scripted free space at.
        let previousFree = SelfTestWorld.space.free
        SelfTestWorld.space.free = 100 << 30
        defer {
            agent.setStandIn(false)
            window.closeWindowsSheet()
            SelfTestWorld.space.free = previousFree
        }
        await model.refresh(includeJob: false)
        let before = fingerprint(root)
        let itemsBefore = model.totalCount

        // The scan: shown before anything happens.
        window.windowsChosen([root])
        await settle()
        let scan = model.windows.scan
        let texts = sheet?.sectionTexts ?? []
        check("windows: the scan of the chosen folder is shown and nothing is copied",
              scan?.workshopItemCount == 2 && scan?.ownProjectCount == 1 && scan?.subscriptions.count == 5 && model.totalCount == itemsBefore
                && window.windowsSheet?.isOpen == true && fingerprint(root) == before,
              "workshop \(scan?.workshopItemCount ?? -1), own \(scan?.ownProjectCount ?? -1), subscriptions \(scan?.subscriptions.count ?? -1), library \(model.totalCount)")
        let expected = [
            Text.windowsItemsTitle, Text.windowsSubscriptionsTitle, Text.windowsPlaylistsTitle, Text.windowsSelectionTitle, Text.windowsSpaceTitle,
        ]
        let missing = expected.filter { !texts.contains($0) }
        check("windows: the sheet names the items, the subscriptions, the playlists, the monitors and the space in Russian",
              missing.isEmpty && texts.contains { $0.contains("Подписок: 5") } && texts.contains { $0.contains("«Selftest: вечер»") }
                && texts.contains { $0.contains(Text.windowsSelectionNotApplied) },
              missing.isEmpty ? "\(texts.count) lines" : "missing \(missing)")
        check("windows: the stand-in got no request from the scan", agent.requests.isEmpty, agent.requests.joined(separator: " | "))
        picture("scan")

        // A switch: the subscriptions left out, and back in.
        let parts = model.windows.parts
        let manifest = parts.first { $0.kind == .workshopManifest }
        check("windows: three parts to switch (Wallpaper Engine, the Workshop items, the subscriptions)",
              parts.count == 3 && Set(parts.map(\.kind)) == [.wallpaperEngine, .itemFolders, .workshopManifest] && (sheet?.switchBoxes.count ?? 0) == 3,
              parts.map { "\($0.kind.rawValue)" }.joined(separator: ", "))
        if let manifest, let box = sheet?.switchBoxes[manifest.path] {
            box.state = .off
            box.performClick(nil)
            box.state = .off
            _ = box.sendAction(box.action, to: box.target)
            await settle()
            let off = model.windows.scan?.subscriptions.count == 0 && model.windows.effectivePaths.count == 2
            box.state = .on
            _ = box.sendAction(box.action, to: box.target)
            await settle()
            check("windows: switching the subscriptions off scans without them, on brings them back",
                  off && model.windows.scan?.subscriptions.count == 5 && model.windows.excluded.isEmpty, "paths \(model.windows.effectivePaths.count)")
        }

        // «Перенести».
        guard let sheet else {
            check("windows: the sheet", false, "not built")
            return
        }
        guard sheet.transferButton.isEnabled else {
            check("windows: «Перенести» can be pressed", false, model.windows.failure ?? "disabled")
            return
        }
        sheet.transferButton.performClick(nil)
        await settle()
        let result = model.windows.result
        let made = result?.copied.filter { $0.action != .unchanged } ?? []
        let wanted = model.wanted.lists.first { $0.name == "windows" }
        check("windows: «Перенести» copies the two Workshop items and the own project, lists the five subscriptions, makes the playlist",
              made.count == 3 && wanted?.itemCount == 5 && model.playlists.contains { $0.name == "Selftest: вечер" } && fingerprint(root) == before,
              "copied \(made.count), list windows \(wanted?.itemCount ?? -1), playlists \(model.playlists.map(\.name)), progress steps \(model.windows.progressSteps)")
        check("windows: the progress was reported per item and nothing was put on a display",
              model.windows.progressSteps >= 3 && model.windows.lastProgress?.phase == .finished && !agent.requests.contains { $0.contains("\"request\":\"set") },
              "steps \(model.windows.progressSteps), last \(model.windows.lastProgress?.phase.rawValue ?? "none")")
        check("windows: the result shows «Поставить, как было на Windows» and what was skipped in Russian",
              !sheet.applyButton.isHidden && sheet.applyButton.isEnabled && sheet.sectionTexts.contains(Text.windowsCopiedTitleSection),
              sheet.stateLabel.stringValue)
        picture("result")

        // «Поставить, как было на Windows»: the playlist of the monitor, on the display of the stand-in.
        sheet.applyButton.performClick(nil)
        await settle()
        let sent = agent.lastRequest(named: "set-playlist")
        let name = (sent?["playlist"] as? [String: Any])?["name"] as? String
        check("windows: «Поставить, как было на Windows» hands the monitor's playlist to the display",
              name == "Selftest: вечер" && model.windows.appliedIsError == false, model.windows.applied ?? "nothing said")

        // The same files again add nothing.
        window.windowsChosen([root])
        await settle()
        sheet.transferButton.performClick(nil)
        await settle()
        let again = model.windows.result.map { result in result.copied.filter { $0.action != .unchanged }.count } ?? -1
        check("windows: a second transfer of the same files copies nothing", again == 0 && model.windows.result?.wantedList?.added == 0,
              "copied \(again), added to the list \(model.windows.result?.wantedList?.added ?? -1)")

        // «Остановить»: the transfer is held at its first look at the free space and stopped there.
        let extra = root.appendingPathComponent("SteamLibrary/steamapps/workshop/content/431960/8806", isDirectory: true)
        try? write(#"{"type":"video","file":"late.mp4","title":"Selftest: ещё одно","workshopid":"8806"}"#, extra.appendingPathComponent("project.json"))
        try? Data(repeating: 0x33, count: 1024).write(to: extra.appendingPathComponent("late.mp4"))
        window.windowsChosen([root])
        await settle()
        SelfTestWorld.space.hold()
        sheet.transferButton.performClick(nil)
        for _ in 0..<400 where !SelfTestWorld.space.isHolding { try? await Task.sleep(nanoseconds: 10_000_000) }
        window.render()
        let stopShown = !sheet.stopButton.isHidden && sheet.stopButton.isEnabled
        sheet.stopButton.performClick(nil)
        await Task.yield()
        SelfTestWorld.space.release()
        await settle()
        let stopped = model.windows.result
        check("windows: «Остановить» ends the transfer before the next item, and says why it was skipped",
              stopShown && stopped?.cancelled == true && stopped?.copied.isEmpty == true
                && sheet.sectionTexts.contains { $0.contains(Text.windowsNoteReason(.cancelled)) },
              "stop shown \(stopShown), cancelled \(stopped?.cancelled ?? false), copied \(stopped?.copied.count ?? -1)")
        try? FileManager.default.removeItem(at: extra)
        window.closeWindowsSheet()
        check("windows: the sheet closes", window.windowsSheet?.isOpen == false, "")

        await batchSteps()
        await steamPageSteps()
        try? FileManager.default.removeItem(at: root.deletingLastPathComponent())
    }

    // MARK: - The plan in batches and per item

    private func logLine(_ date: Date, _ text: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return "[\(formatter.string(from: date))] [AppID 431960] \(text)\r\n"
    }

    private func appendLog(_ lines: [String]) {
        let log = SelfTestWorld.steamRoot(paths: delegate.paths).appendingPathComponent("logs/workshop_log.txt")
        try? FileManager.default.createDirectory(at: log.deletingLastPathComponent(), withIntermediateDirectories: true)
        let previous = (try? String(contentsOf: log, encoding: .utf8)) ?? ""
        try? Data((previous + lines.joined()).utf8).write(to: log)
    }

    private func batchSteps() async {
        let panel = window.contentPanel
        model.perform(.resetConsoleCalibration)
        await settle()
        model.perform(.refreshMetadata)
        await settle()
        guard panel.copyBatchButton.isEnabled else {
            check("batches: «Скопировать пачку» can be pressed", false, "disabled")
            return
        }
        panel.copyBatchButton.performClick(nil)
        await settle()
        let line = copied().last ?? ""
        let commands = line.components(separatedBy: "; ")
        let ids = commands.compactMap { $0.split(separator: " ").last.map(String.init) }
        check("batches: the trial line holds three commands joined by «; »",
              commands.count == ConsoleCalibration.trialBatch && commands.allSatisfy { $0.hasPrefix("workshop_download_item 431960 ") }
                && model.pendingBatch?.workshopIDs == ids,
              line)
        picture("batch-trial", view: panel.document)
        // The console ran all three: the log says so after the copy.
        let now = Date().addingTimeInterval(1)
        appendLog(ids.map { logLine(now, "Download item \($0) requested by app") }
            + [logLine(now, "Starting Workshop download job (requested item \(ids.first ?? "") )")]
            + (ids.count > 2 ? [logLine(now, "Download item \(ids[1]) result : OK"), logLine(now, "Download item \(ids[2]) result : No Connection")] : []))
        model.perform(.steamWatch)
        await settle()
        check("batches: the Steam log decides «Консоль Steam принимает пачки», shown in plain words",
              model.calibration.mode == .batches && model.pendingBatch == nil && panel.calibrationLabel.stringValue.hasPrefix(Text.consoleTakesBatches),
              panel.calibrationLabel.stringValue)
        let detail = panel.progressDetailLabel.stringValue
        check("batches: the plan per item shows downloading, downloaded and the failure with the log's text",
              detail.contains(Text.progressStateName(.downloading)) && detail.contains(Text.progressStateName(.downloaded)) && detail.contains("No Connection"),
              panel.progressLabel.stringValue + " | " + detail)
        picture("batch-found", view: panel.document)
        guard panel.resetCalibrationButton.isEnabled else {
            check("batches: «Сбросить» can be pressed", false, "disabled")
            return
        }
        panel.resetCalibrationButton.performClick(nil)
        await settle()
        check("batches: «Сбросить» forgets it", model.calibration.mode == .unknown && !panel.resetCalibrationButton.isEnabled, panel.calibrationLabel.stringValue)
    }

    private func steamPageSteps() async {
        let panel = window.contentPanel
        let before = opened().count
        panel.steamSubscriptionsButton.performClick(nil)
        await settle()
        panel.steamFavouritesButton.performClick(nil)
        await settle()
        let asked = opened().dropFirst(before).map(\.absoluteString)
        check("steam pages: «Подписки в Steam» and «Избранное в Steam» ask for exactly the two addresses of the contract (recorded, not opened)",
              asked == [SteamAddresses.subscriptionsPage, SteamAddresses.favouritesPage] && asked.allSatisfy(SteamAddresses.isAllowed),
              asked.joined(separator: " | "))
    }
}
