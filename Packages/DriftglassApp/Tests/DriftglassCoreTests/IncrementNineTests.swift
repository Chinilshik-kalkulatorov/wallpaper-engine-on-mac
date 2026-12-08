import Foundation
import Testing
@testable import DriftglassCore

// Increment 9 on the window side: «Перенести с Windows…» (the scan shown first, the switches, the
// transfer with its progress and stop, the result, «Поставить, как было на Windows» on a click),
// the download plan in batches with the console's calibration, the plan per item, and «Подписки в
// Steam» / «Избранное в Steam». Every Windows copy here is written by hand with invented names,
// ids and values; nothing comes from real content or from the owner's files.

/// A copy of a Windows PC as the owner might copy it: a Steam library with two downloaded Workshop
/// items and the Workshop manifest (three subscriptions, one not downloaded), and Wallpaper
/// Engine's folder with an own project and `config.json`.
struct WindowsTree {
    let root: URL

    init(_ sandbox: Sandbox, name: String = "windows-copy") {
        root = sandbox.root.appendingPathComponent(name, isDirectory: true)
    }

    var steamapps: URL { root.appendingPathComponent("SteamLibrary/steamapps", isDirectory: true) }
    var content: URL { steamapps.appendingPathComponent("workshop/content/431960", isDirectory: true) }
    var engine: URL { steamapps.appendingPathComponent("common/wallpaper_engine", isDirectory: true) }
    var acf: URL { steamapps.appendingPathComponent("workshop/appworkshop_431960.acf") }

    static let windows = "D:/Games/SteamLibrary/steamapps"
    static let video = "1000000001"
    static let page = "1000000002"
    static let missing = "1000000003"

    func write(_ text: String, _ url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    func make(subscribed: [String] = [WindowsTree.video, WindowsTree.page, WindowsTree.missing]) throws {
        try write(#"{"type":"video","file":"loop.mp4","title":"Тихая гавань","workshopid":"1000000001"}"#, content.appendingPathComponent("\(Self.video)/project.json"))
        try Data(repeating: 0x5A, count: 4096).write(to: content.appendingPathComponent("\(Self.video)/loop.mp4"))
        try write("""
            {"type":"web","file":"index.html","title":"Часы","workshopid":"1000000002","general":{"properties":{
              "showclock":{"type":"bool","value":true,"text":"Clock","order":0},
              "speed":{"type":"slider","value":2,"min":0,"max":10,"text":"Speed","order":1}}}}
            """, content.appendingPathComponent("\(Self.page)/project.json"))
        try write("<html></html>", content.appendingPathComponent("\(Self.page)/index.html"))
        try write(#"{"type":"video","file":"lake.mp4","title":"Моё озеро"}"#, engine.appendingPathComponent("projects/myprojects/my_lake/project.json"))
        try Data(repeating: 0x4C, count: 2048).write(to: engine.appendingPathComponent("projects/myprojects/my_lake/lake.mp4"))
        try writeACF(subscribed: subscribed)
        let playlist = """
            {"name": "Вечер", "items": ["\(Self.windows)/workshop/content/431960/\(Self.video)/loop.mp4",
              "\(Self.windows)/workshop/content/431960/\(Self.page)/index.html", "\(Self.windows)/workshop/content/431960/\(Self.missing)/scene.pkg",
              "\(Self.windows)/common/wallpaper_engine/projects/myprojects/my_lake/lake.mp4"],
             "settings": {"delay": 30, "mode": "timer", "order": "sorted", "transition": "0", "transitiontime": 1500}}
            """
        try write("""
            {"?installdirectory": "\(Self.windows)/common/wallpaper_engine",
             "tester": {"general": {"playlists": [\(playlist)],
                 "wallpaperconfig": {"layout": 0, "selectedwallpapers": {
                   "Monitor0": {"file": "\(Self.windows)/workshop/content/431960/\(Self.video)/loop.mp4", "playlist": \(playlist)},
                   "Monitor1": {"file": "\(Self.windows)/workshop/content/431960/\(Self.page)/index.html"}}}},
               "version": 5,
               "wproperties": {"\(Self.windows)/workshop/content/431960/\(Self.page)/index.html": {"Monitor0": {"showclock": false, "speed": 7}}}}}
            """.replacingOccurrences(of: "\n", with: "\r\n"), engine.appendingPathComponent("config.json"))
    }

    func writeACF(subscribed: [String]) throws {
        let installed = [Self.video, Self.page].map { "\t\t\"\($0)\"\r\n\t\t{\r\n\t\t\t\"size\"\t\t\"4096\"\r\n\t\t\t\"manifest\"\t\t\"7\"\r\n\t\t}\r\n" }.joined()
        let details = subscribed.map { "\t\t\"\($0)\"\r\n\t\t{\r\n\t\t\t\"manifest\"\t\t\"7\"\r\n\t\t\t\"timetouched\"\t\t\"0\"\r\n\t\t\t\"subscribedby\"\t\t\"42\"\r\n\t\t}\r\n" }.joined()
        try write("\"AppWorkshop\"\r\n{\r\n\t\"appid\"\t\t\"431960\"\r\n\t\"WorkshopItemsInstalled\"\r\n\t{\r\n\(installed)\t}\r\n\t\"WorkshopItemDetails\"\r\n\t{\r\n\(details)\t}\r\n}\r\n", acf)
    }
}

/// `workshop_log.txt` of the fake Steam tree, in the shape Steam writes (CR LF, local time).
func writeWorkshopLog(_ world: LibraryWorld, _ lines: [(Date, String)]) throws {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
    let text = lines.map { "[\(formatter.string(from: $0.0))] [AppID 431960] \($0.1)\r\n" }.joined()
    try world.sandbox.file("steam/logs/workshop_log.txt", text)
}

/// A Web API that knows every id it is asked about: 1 MiB each, no preview picture.
func sizedWeb() -> WebStub {
    WebStub { request in
        guard request.path.contains("GetPublishedFileDetails") else { return WebStub.Reply(status: 404) }
        return WebStub.detailsReply(request.ids.map { WebStub.details(id: $0, title: "Подписка \($0)", size: 1 << 20, tags: ["Video"]) })
    }
}

@Suite @MainActor struct WindowsTransferModelTests {
    func mask(_ path: String) -> String { path }

    @Test func theScanIsShownBeforeAnythingHappensAndCopiesNothing() async throws {
        let fixture = try ModelFixture(items: false)
        defer { fixture.sandbox.remove() }
        let tree = WindowsTree(fixture.sandbox)
        try tree.make()
        await fixture.model.start(startAgent: false)
        let before = fixture.world.fingerprint(tree.root)
        await fixture.model.execute(.windowsScan([tree.root.path]))
        let state = fixture.model.windows
        let scan = try #require(state.scan)
        #expect(scan.workshopItemCount == 2 && scan.ownProjectCount == 1 && scan.subscriptions.count == 3 && scan.subscriptions.toDownload == 1)
        #expect(fixture.model.totalCount == 0 && fixture.world.fingerprint(tree.root) == before && fixture.agent.actions.isEmpty)
        #expect(fixture.model.message?.text == Text.windowsScanned(scan) && fixture.model.message?.isError == false)
        let view = WindowsTransferView.make(state, agentAnswers: true, mask: mask)
        #expect(view.canTransfer && !view.showsApply && !view.showsProgress && view.chosen.hasPrefix("Выбрано: "))
        let titles = view.sections.map(\.title)
        #expect(titles.starts(with: [Text.windowsItemsTitle, Text.windowsBaseTitle, Text.windowsSubscriptionsTitle, Text.windowsConfigTitle,
                                     Text.windowsPlaylistsTitle, Text.windowsSettingsTitle, Text.windowsSelectionTitle, Text.windowsSpaceTitle]))
        let lines = view.sections.flatMap(\.lines).map(\.text)
        #expect(lines.contains { $0.hasPrefix("Обои Мастерской: 2,") && $0.hasSuffix("уже в библиотеке: 0.") })
        #expect(lines.contains { $0.hasPrefix("Свои проекты: 1,") })
        #expect(lines.contains(Text.windowsSubscriptionsLine(scan.subscriptions)) && lines.contains { $0.contains("Подписок: 3; уже в библиотеке 0") })
        #expect(lines.contains { $0.hasPrefix("«Вечер»: обоев 4; после переноса будут здесь 3, ждут загрузки 1") })
        #expect(lines.contains { $0.hasPrefix("Монитор 1 Windows: плейлист «Вечер» — после переноса: в библиотеке · для дисплея этого Mac.") }, "\(lines)")
        #expect(lines.contains(Text.windowsSelectionNotApplied) && lines.contains(Text.windowsNoBase))
        // Every detail of an item names its size and plan in Russian.
        let items = view.sections.first { $0.title == Text.windowsItemsTitle }?.lines.compactMap(\.detail).joined(separator: "\n") ?? ""
        #expect(items.contains("«Тихая гавань» — 4 КБ, будут скопированы") && items.contains("«Моё озеро» — 2 КБ, будут скопированы"))
        // No Latin word of LibraryKit reaches a line (its English text is only a detail).
        #expect(!lines.contains { $0.contains(" would ") || $0.contains(" is not ") })
    }

    @Test func theSwitchesLeaveAPartOutAndTheScanFollows() async throws {
        let fixture = try ModelFixture(items: false)
        defer { fixture.sandbox.remove() }
        let tree = WindowsTree(fixture.sandbox)
        try tree.make()
        await fixture.model.start(startAgent: false)
        await fixture.model.execute(.windowsScan([tree.root.path]))
        let parts = fixture.model.windows.parts
        #expect(Set(parts.map(\.kind)) == [.wallpaperEngine, .itemFolders, .workshopManifest] && parts.count == 3)
        let view = WindowsTransferView.make(fixture.model.windows, agentAnswers: true, mask: mask)
        #expect(view.switches.count == 3 && view.switches.allSatisfy(\.isOn) && view.switchesEnabled)
        #expect(view.switches.contains { $0.title.hasPrefix("Подписки Steam (appworkshop_431960.acf) — ") })
        #expect(view.switches.contains { $0.title.hasPrefix("Папка Wallpaper Engine — ") && $0.detail.contains("своих проектов 1") && $0.detail.contains("config.json") })
        let manifest = try #require(parts.first { $0.kind == .workshopManifest })
        await fixture.model.execute(.windowsSetPart(path: manifest.path, on: false))
        #expect(fixture.model.windows.scan?.subscriptions.count == 0 && fixture.model.windows.effectivePaths.count == 2)
        #expect(!fixture.model.windows.effectivePaths.contains(manifest.path))
        // The switches stay made from everything that was chosen.
        #expect(fixture.model.windows.parts.count == 3)
        for part in parts { await fixture.model.execute(.windowsSetPart(path: part.path, on: false)) }
        let off = WindowsTransferView.make(fixture.model.windows, agentAnswers: true, mask: mask)
        #expect(!off.canTransfer && off.state == Text.windowsAllSwitchedOff && fixture.model.windows.scan == nil)
        await fixture.model.execute(.windowsTransfer)
        #expect(fixture.model.windows.result == nil && fixture.model.totalCount == 0)
        for part in parts { await fixture.model.execute(.windowsSetPart(path: part.path, on: true)) }
        #expect(fixture.model.windows.effectivePaths == [tree.root.path] && fixture.model.windows.scan?.subscriptions.count == 3)
        // A path that is not a part is no switch.
        await fixture.model.execute(.windowsSetPart(path: "/elsewhere", on: false))
        #expect(fixture.model.windows.excluded.isEmpty)
    }

    @Test func theTransferCopiesReportsProgressAndNeverAppliesOnItsOwn() async throws {
        let fixture = try ModelFixture(items: false)
        defer { fixture.sandbox.remove() }
        fixture.agent.capabilities = ["playlist", "options"]
        let tree = WindowsTree(fixture.sandbox)
        try tree.make()
        await fixture.model.start(startAgent: false)
        let before = fixture.world.fingerprint(tree.root)
        await fixture.model.execute(.windowsScan([tree.root.path]))
        await fixture.model.execute(.windowsTransfer)
        let result = try #require(fixture.model.windows.result)
        #expect(result.copied.count == 3 && result.copied.allSatisfy { $0.action == .imported })
        #expect(Set(result.copied.map(\.key)).isSuperset(of: [WindowsTree.video, WindowsTree.page]))
        #expect(fixture.world.fingerprint(tree.root) == before)
        // The wanted list, the playlist and the settings.
        #expect(fixture.model.wanted.lists.contains { $0.name == "windows" && $0.itemCount == 3 && $0.presentCount == 2 })
        let playlist = try #require(fixture.model.playlists.first { $0.name == "Вечер" })
        #expect(playlist.items.count == 4 && playlist.missingCount == 1)
        #expect(result.settingsSaved.contains(WindowsTree.page))
        let saved = try fixture.world.service.savedSettings(key: WindowsTree.page)
        #expect(saved.properties["showclock"] == .bool(false) && saved.properties["speed"] == .number(7))
        // The progress, step by step, and nothing on a display.
        #expect(fixture.model.windows.progressSteps >= 4 && fixture.model.windows.lastProgress?.phase == .finished && fixture.model.windows.progress == nil)
        #expect(!fixture.agent.actions.contains { $0.contains("\"set") })
        #expect(!fixture.model.windows.working && fixture.model.fileWorkCount == 0 && fixture.model.progress == nil)
        // The result in the sheet, the skipped items with their reasons in Russian.
        let view = WindowsTransferView.make(fixture.model.windows, agentAnswers: true, mask: mask)
        #expect(view.showsApply && view.canApply && view.applyNote == Text.windowsApplyNote && !view.canTransfer)
        let lines = view.sections.flatMap(\.lines).map(\.text)
        #expect(lines.contains(Text.windowsCopiedLine(3, bytes: result.copied.reduce(0) { $0 + $1.sizeBytes })))
        #expect(lines.contains { $0.hasPrefix("«Вечер» создан: обоев 4, из них ждут загрузки 1") })
        #expect(lines.contains(Text.windowsWantedLine(try #require(result.wantedList))))
        let skipped = view.sections.first { $0.title == Text.windowsSkippedTitle }?.lines ?? []
        #expect(skipped.allSatisfy { line in WindowsNote.Code.allCases.contains { line.text.contains(Text.windowsNoteReason($0)) } })
        #expect(view.state?.hasPrefix("Перенос закончен.") == true)
        // The same files again add nothing.
        await fixture.model.execute(.windowsScan([tree.root.path]))
        #expect(fixture.model.windows.result == nil && fixture.model.windows.scan?.inLibraryCount == 3)
        await fixture.model.execute(.windowsTransfer)
        #expect(fixture.model.windows.result?.copied.allSatisfy { $0.action == .unchanged } == true && fixture.model.windows.result?.wantedList?.added == 0)
        #expect(fixture.model.totalCount == 4)
    }

    @Test func stopEndsTheTransferBetweenItemsAndAQuitWaitsForIt() async throws {
        let fixture = try ModelFixture(items: false)
        defer { fixture.sandbox.remove() }
        let tree = WindowsTree(fixture.sandbox)
        try tree.make()
        await fixture.model.start(startAgent: false)
        await fixture.model.execute(.windowsScan([tree.root.path]))
        fixture.world.space.hold()
        fixture.model.perform(.windowsTransfer)
        #expect(await fixture.world.space.waitUntilHolding())
        #expect(fixture.model.windows.working)
        let working = WindowsTransferView.make(fixture.model.windows, agentAnswers: true, mask: mask)
        #expect(working.showsProgress && working.canStop && !working.canClose && !working.canChoose && !working.switchesEnabled)
        #expect(fixture.model.answerQuit() == .afterFileWork)
        fixture.model.perform(.windowsStop)
        for _ in 0..<200 where !fixture.model.windows.stopRequested { await Task.yield() }
        #expect(fixture.model.windows.stopRequested)
        let stopping = WindowsTransferView.make(fixture.model.windows, agentAnswers: true, mask: mask)
        #expect(!stopping.canStop && stopping.state == Text.windowsStopping)
        fixture.world.space.release()
        await fixture.model.waitUntilIdle()
        let result = try #require(fixture.model.windows.result)
        #expect(result.cancelled && result.copied.isEmpty && !result.isComplete)
        #expect(result.skipped.filter { $0.code == .cancelled }.count == 3)
        let view = WindowsTransferView.make(fixture.model.windows, agentAnswers: true, mask: mask)
        #expect(view.state?.hasPrefix("Перенос остановлен.") == true && view.stateIsError)
        let skipped = view.sections.first { $0.title == Text.windowsSkippedTitle }?.lines.map(\.text) ?? []
        #expect(skipped.contains("«Тихая гавань»: \(Text.windowsNoteReason(.cancelled))."))
        // Nothing was copied; the subscriptions are recorded all the same (they copy nothing).
        #expect(fixture.model.presentCount == 0 && fixture.model.fileWorkCount == 0 && fixture.model.wanted.lists.contains { $0.name == "windows" })
    }

    @Test func applyingTheWindowsSelectionHappensOnlyOnTheClick() async throws {
        let fixture = try ModelFixture(items: false)
        defer { fixture.sandbox.remove() }
        fixture.agent.capabilities = ["playlist", "options"]
        let tree = WindowsTree(fixture.sandbox)
        try tree.make()
        await fixture.model.start(startAgent: false)
        // Before a transfer there is nothing to apply.
        await fixture.model.execute(.windowsApplySelection)
        #expect(fixture.agent.actions.isEmpty)
        await fixture.model.execute(.windowsScan([tree.root.path]))
        await fixture.model.execute(.windowsTransfer)
        #expect(!fixture.agent.actions.contains { $0.contains("\"set") })
        await fixture.model.execute(.windowsApplySelection)
        let sent = try #require(fixture.agent.playlistObject)
        #expect(sent["name"] as? String == "Вечер" && (sent["items"] as? [[String: Any]])?.count == 3)
        // One display here: Monitor1 of Windows has none, and that is said.
        #expect(fixture.model.windows.appliedIsError == false)
        #expect(fixture.model.windows.applied?.contains(Text.windowsMonitorNoDisplay("монитор 2 Windows", displays: 1)) == true)
        // Without the agent the button says why.
        fixture.agent.running = false
        await fixture.model.execute(.windowsApplySelection)
        #expect(fixture.model.windows.applied == Text.windowsApplyNeedsAgent && fixture.model.windows.appliedIsError)
        let view = WindowsTransferView.make(fixture.model.windows, agentAnswers: false, mask: mask)
        #expect(view.showsApply && !view.canApply)
    }

    @Test func anAgentWithoutPlaylistsGetsTheMonitorsWallpaper() async throws {
        let fixture = try ModelFixture(items: false)
        defer { fixture.sandbox.remove() }
        let tree = WindowsTree(fixture.sandbox)
        try tree.make()
        await fixture.model.start(startAgent: false)
        await fixture.model.execute(.windowsScan([tree.root.path]))
        await fixture.model.execute(.windowsTransfer)
        await fixture.model.execute(.windowsApplySelection)
        let set = fixture.agent.actions.filter { $0.contains("\"request\":\"set\"") }
        #expect(set.count == 1 && set[0].contains("items/\(WindowsTree.video)"))
        #expect(fixture.model.windows.appliedIsError == false)
    }

    @Test func nothingFoundIsSaidAndCannotBeTransferred() async throws {
        let fixture = try ModelFixture(items: false)
        defer { fixture.sandbox.remove() }
        let empty = try fixture.sandbox.folder("empty-copy")
        try fixture.sandbox.file("empty-copy/readme.txt", "nothing here")
        await fixture.model.start(startAgent: false)
        await fixture.model.execute(.windowsScan([empty.path]))
        #expect(fixture.model.message?.text == Text.windowsNothingFound && fixture.model.message?.isError == true)
        let view = WindowsTransferView.make(fixture.model.windows, agentAnswers: true, mask: mask)
        #expect(!view.canTransfer && view.switches.isEmpty)
        #expect(view.sections.last?.title == Text.windowsNotesTitle)
        // A path below (or equal to) a chosen folder is shown from that folder's name on.
        #expect(view.sections.last?.lines.first?.text == "empty-copy: \(Text.windowsNoteReason(.nothingRecognised)).")
        // The library and the Steam folder are refused by LibraryKit; the reason is in Russian.
        await fixture.model.execute(.windowsScan([fixture.world.steamRoot.path]))
        try fixture.sandbox.folder("steam")
        await fixture.model.execute(.windowsScan([fixture.world.steamRoot.path]))
        let notes = fixture.model.windows.scan?.notes ?? []
        #expect(notes.contains { $0.code == .insideSteam })
        #expect(WindowsTransferView.make(fixture.model.windows, agentAnswers: true, mask: mask).sections.flatMap(\.lines)
            .contains { $0.text.contains(Text.windowsNoteReason(.insideSteam)) })
    }
}

@Suite @MainActor struct WindowsSelectionPlanTests {
    /// A result of a real transfer whose selection is replaced (the types have no public initialiser).
    static func result(layout: Int, entries: [[String: Any]], recommended: Int?) async throws -> WindowsImportResult {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        let world = LibraryWorld(sandbox: sandbox)
        let tree = WindowsTree(sandbox)
        try tree.make()
        var result = try world.service.windowsImport([tree.root.path], progress: { _ in }, cancel: CancelFlag())
        let data = try JSONSerialization.data(withJSONObject: entries)
        result.selection = try JSONDecoder().decode([WindowsImportResult.SelectionEntry].self, from: data)
        result.layout = layout
        result.recommendedSelection = recommended
        return result
    }

    func display(_ id: UInt32, main: Bool, x: Double) -> DisplayInfo {
        var display = DisplayInfo(id: id, name: "D\(id)", pointWidth: 1470, pointHeight: 956, playing: false, pauseReasons: [], wallpaper: nil, error: nil)
        display.isMain = main
        display.frame = DisplayFrame(x: x, y: 0, width: 1470, height: 956)
        return display
    }

    static let entries: [[String: Any]] = [
        ["monitor": "Monitor0", "location": 0, "itemKey": "A", "available": true],
        ["monitor": "Monitor1", "location": 1, "itemKey": "B", "playlist": "Вечер", "available": true],
        ["monitor": "Monitor2", "location": 2, "itemKey": "C", "available": true],
    ]

    @Test func oneDisplayTakesTheRecommendedMonitorAndNamesTheOthers() async throws {
        let result = try await Self.result(layout: 0, entries: Self.entries, recommended: 0)
        let plan = WindowsSelectionPlan.make(result, displays: [display(7, main: true, x: 0)], currentLayout: "separate", canLayout: true,
                                             canPlaylist: true, playlists: [], present: ["A", "B", "C"])
        #expect(plan.layout == nil && plan.steps == [WindowsSelectionPlan.Step(display: 7, target: .item(key: "A"), monitor: "Monitor0")])
        #expect(plan.notes == [Text.windowsMonitorNoDisplay("монитор 2 Windows", displays: 1), Text.windowsMonitorNoDisplay("монитор 3 Windows", displays: 1)])
    }

    @Test func severalDisplaysGetMonitorNOnTheNthDisplayFromTheMainOne() async throws {
        let result = try await Self.result(layout: 0, entries: Self.entries, recommended: 0)
        let evening = PlaylistInfo(name: "Вечер", items: [PlaylistInfo.Item(key: "B", title: "B", kind: .video, isPresent: true)])
        let displays = [display(9, main: false, x: 1470), display(3, main: true, x: 0)]
        let plan = WindowsSelectionPlan.make(result, displays: displays, currentLayout: "clone", canLayout: true, canPlaylist: true,
                                             playlists: [evening], present: ["A", "C"])
        #expect(plan.layout == .separate)
        #expect(plan.steps == [WindowsSelectionPlan.Step(display: 3, target: .item(key: "A"), monitor: "Monitor0"),
                               WindowsSelectionPlan.Step(display: 9, target: .playlist(name: "Вечер"), monitor: "Monitor1")])
        #expect(plan.notes == [Text.windowsMonitorNoDisplay("монитор 3 Windows", displays: 2)])
        // Without playlists in the agent, the monitor's wallpaper (when it is here) or nothing.
        let plain = WindowsSelectionPlan.make(result, displays: displays, currentLayout: "separate", canLayout: true, canPlaylist: false,
                                              playlists: [evening], present: ["A", "C"])
        #expect(plain.layout == nil && plain.steps.count == 1 && plain.notes.first == Text.windowsMonitorNotHere("монитор 2 Windows"))
    }

    @Test func oneWallpaperAcrossEveryMonitorBecomesCloneOrSpan() async throws {
        let displays = [display(1, main: true, x: 0), display(2, main: false, x: 1470)]
        let cloned = try await Self.result(layout: 2, entries: Self.entries, recommended: 0)
        let plan = WindowsSelectionPlan.make(cloned, displays: displays, currentLayout: "separate", canLayout: true, canPlaylist: true,
                                             playlists: [], present: ["A"])
        #expect(plan.layout == .clone && plan.steps == [WindowsSelectionPlan.Step(display: nil, target: .item(key: "A"), monitor: "Monitor0")])
        let spanned = try await Self.result(layout: 1, entries: Self.entries, recommended: 0)
        let span = WindowsSelectionPlan.make(spanned, displays: displays, currentLayout: "span", canLayout: true, canPlaylist: true, playlists: [], present: ["A"])
        #expect(span.layout == nil && span.steps.count == 1 && span.steps[0].display == nil)
        // An agent without `layout`: on every display, and said so.
        let older = WindowsSelectionPlan.make(cloned, displays: displays, currentLayout: nil, canLayout: false, canPlaylist: true, playlists: [], present: ["A"])
        #expect(older.layout == nil && older.steps.first?.display == nil && older.notes.first == Text.windowsLayoutNotInAgent(.clone))
    }

    @Test func nothingHereGivesNoStep() async throws {
        let result = try await Self.result(layout: 0, entries: Self.entries, recommended: 0)
        let plan = WindowsSelectionPlan.make(result, displays: [display(1, main: true, x: 0)], currentLayout: nil, canLayout: false, canPlaylist: true,
                                             playlists: [], present: [])
        #expect(plan.steps.isEmpty && plan.notes.first == Text.windowsMonitorNotHere("монитор 1 Windows"))
        let none = WindowsSelectionPlan.make(result, displays: [], currentLayout: nil, canLayout: false, canPlaylist: true, playlists: [], present: ["A"])
        #expect(none.steps.isEmpty && none.notes.isEmpty)
    }
}

@Suite @MainActor struct ConsoleBatchModelTests {
    /// A library with five wanted subscriptions of known size, none downloaded.
    func fixture() async throws -> (ModelFixture, [String]) {
        let fixture = try ModelFixture(items: false, web: sizedWeb())
        let ids = ["501", "502", "503", "504", "505"]
        for id in ids { try fixture.world.want(id) }
        await fixture.model.start(startAgent: false)
        await fixture.model.execute(.refreshMetadata)
        #expect(fixture.model.wanted.fitCount == 5)
        return (fixture, ids)
    }

    func commands(_ line: String) -> [String] {
        line.components(separatedBy: "; ").compactMap { $0.split(separator: " ").last.map(String.init) }
    }

    @Test func aTrialBatchThatTheConsoleRanDecidesBatches() async throws {
        let (fixture, ids) = try await fixture()
        defer { fixture.sandbox.remove() }
        #expect(fixture.model.calibration.mode == .unknown)
        #expect(Text.calibrationLine(fixture.model.calibration, pending: nil).contains("пробная, из 3 команд"))
        await fixture.model.execute(.copyConsoleBatch)
        let line = try #require(fixture.recorder.copied.last)
        let first = commands(line)
        #expect(first.count == 3 && Set(first).isSubset(of: Set(ids)) && !line.contains("\n"))
        #expect(line == first.map { "workshop_download_item 431960 \($0)" }.joined(separator: "; "))
        #expect(fixture.model.pendingBatch?.workshopIDs == first)
        #expect(fixture.model.message?.text.hasPrefix("Скопирована пачка из 3 команд через «; »") == true)
        // Nothing in the log yet: nothing is decided, the line is still waited for.
        await fixture.model.execute(.steamWatch)
        #expect(fixture.model.calibration.mode == .unknown && fixture.model.pendingBatch != nil)
        // The console ran all three.
        let now = Date().addingTimeInterval(1)
        try writeWorkshopLog(fixture.world, first.map { (now, "Download item \($0) requested by app") })
        await fixture.model.execute(.steamWatch)
        #expect(fixture.model.calibration.mode == .batches && fixture.model.pendingBatch == nil)
        #expect(fixture.model.message?.text.hasPrefix(Text.consoleTakesBatches + ": до Steam дошли все команды строки (3 из 3). Следующие пачки — до 50 команд.") == true)
        #expect(Text.calibrationLine(fixture.model.calibration, pending: nil).hasPrefix(Text.consoleTakesBatches + ": в одной строке до 50 команд."))
        // The plan per item: the three are asked for.
        #expect(fixture.model.downloadReport.logFound && fixture.model.downloadReport.count(.requested) == 3)
        // The next copy: what is left, in one line, without the three that are asked for.
        await fixture.model.execute(.copyConsoleBatch)
        let second = commands(fixture.recorder.copied.last ?? "")
        #expect(second.count == 2 && Set(second).isDisjoint(with: Set(first)) && Set(first + second) == Set(ids))
        // «Сбросить».
        await fixture.model.execute(.resetConsoleCalibration)
        #expect(fixture.model.calibration.mode == .unknown && fixture.model.pendingBatch == nil && fixture.model.message?.text == Text.calibrationReset)
    }

    @Test func onlyTheFirstCommandRunGoesBackToOneAtATime() async throws {
        let (fixture, ids) = try await fixture()
        defer { fixture.sandbox.remove() }
        await fixture.model.execute(.copyConsoleBatch)
        let first = commands(fixture.recorder.copied.last ?? "")
        try writeWorkshopLog(fixture.world, [(Date().addingTimeInterval(1), "Download item \(first[0]) requested by app")])
        await fixture.model.execute(.checkConsoleBatch)
        #expect(fixture.model.calibration.mode == .single && fixture.model.pendingBatch == nil)
        #expect(fixture.model.message?.text.hasPrefix(Text.consoleTakesOne) == true)
        await fixture.model.execute(.copyConsoleBatch)
        let next = fixture.recorder.copied.last ?? ""
        #expect(!next.contains(";") && commands(next).count == 1 && commands(next)[0] != first[0] && ids.contains(commands(next)[0]))
        // A line of one command says nothing about the console: it is not waited for.
        #expect(fixture.model.pendingBatch == nil)
        #expect(fixture.model.message?.text.hasPrefix("Скопирована команда загрузки") == true)
    }

    @Test func requestsWrittenBeforeTheCopyDecideNothing() async throws {
        let (fixture, _) = try await fixture()
        defer { fixture.sandbox.remove() }
        await fixture.model.execute(.copyConsoleBatch)
        let first = commands(fixture.recorder.copied.last ?? "")
        // Lines of an hour ago: a request of earlier, not of this copy.
        try writeWorkshopLog(fixture.world, first.map { (Date().addingTimeInterval(-3600), "Download item \($0) requested by app") })
        await fixture.model.execute(.checkConsoleBatch)
        #expect(fixture.model.calibration.mode == .unknown && fixture.model.pendingBatch?.workshopIDs == first)
    }

    @Test func noBatchWhenNothingFitsOrEverythingIsAskedFor() async throws {
        let fixture = try ModelFixture(items: false)
        defer { fixture.sandbox.remove() }
        await fixture.model.start(startAgent: false)
        await fixture.model.execute(.copyConsoleBatch)
        #expect(fixture.model.message?.text == Text.noCommandsFit(WantedSummary()) && fixture.recorder.copied.isEmpty)
        let (sized, ids) = try await self.fixture()
        defer { sized.sandbox.remove() }
        try writeWorkshopLog(sized.world, ids.map { (Date(), "Download item \($0) requested by app") })
        await sized.model.execute(.copyConsoleBatch)
        #expect(sized.recorder.copied.isEmpty && sized.model.message?.text == Text.noBatchToCopy(sized.model.wanted, inProgress: 5, notFitting: 0))
    }

    @Test func thePlanPerItemComesFromTheLogAndTheLibrary() async throws {
        let (fixture, ids) = try await fixture()
        defer { fixture.sandbox.remove() }
        #expect(fixture.model.downloadReport.rows.count == 5 && !fixture.model.downloadReport.logFound)
        #expect(Text.downloadProgressLine(fixture.model.downloadReport) == "Журнала загрузок Steam (logs/workshop_log.txt) нет: ход загрузки по обоям пока не виден.")
        let now = Date()
        try writeWorkshopLog(fixture.world, [
            (now, "Download item \(ids[0]) requested by app"),
            (now, "Download item \(ids[1]) requested by app"),
            (now, "Starting Workshop download job (requested item \(ids[1]) )"),
            (now, "Download item \(ids[2]) requested by app"),
            (now, "Download item \(ids[2]) result : OK"),
            (now, "Download item \(ids[3]) requested by app"),
            (now, "Download item \(ids[3]) result : Invented Failure"),
            // Older than a day: not shown.
            (now.addingTimeInterval(-2 * 86400), "Download item \(ids[4]) requested by app"),
        ])
        await fixture.model.execute(.steamWatch)
        let report = fixture.model.downloadReport
        let states = Dictionary(uniqueKeysWithValues: report.rows.map { ($0.workshopID, $0.progress.state) })
        #expect(states == [ids[0]: .requested, ids[1]: .downloading, ids[2]: .downloaded, ids[3]: .failed, ids[4]: .notRequested])
        #expect(Text.downloadProgressLine(report) == "За сутки по журналу Steam: запрошено 1, загружается 1, скачано и ждёт импорта 1, в библиотеке 0, ошибок 1.")
        let detail = Text.downloadProgressDetail(report).components(separatedBy: "\n")
        #expect(detail.count == 4 && detail[0] == "«Подписка \(ids[3])» (\(ids[3])): ошибка загрузки: Invented Failure")
        #expect(detail[1].hasPrefix("«Подписка \(ids[1])» (\(ids[1])): загружается с ") && detail[2].hasPrefix("«Подписка \(ids[0])» (\(ids[0])): запрошено в "))
        #expect(detail[3] == "«Подписка \(ids[2])» (\(ids[2])): скачано, ждёт импорта; Wallpaper Engine заберёт его сам")
    }
}

@Suite @MainActor struct SteamListPageTests {
    @Test func theTwoPagesAreAskedForExactlyAsTheContractSays() async throws {
        let fixture = try ModelFixture(items: false)
        defer { fixture.sandbox.remove() }
        await fixture.model.execute(.openSteamPage(.subscriptions))
        await fixture.model.execute(.openSteamPage(.favourites))
        #expect(fixture.recorder.opened.map(\.absoluteString) == [
            "steam://openurl/https://steamcommunity.com/my/myworkshopfiles/?appid=431960&browsefilter=mysubscriptions",
            "steam://openurl/https://steamcommunity.com/my/myworkshopfiles/?appid=431960&browsefilter=myfavorites",
        ])
        #expect(fixture.recorder.opened.allSatisfy { SteamAddresses.isAllowed($0.absoluteString) })
        #expect(fixture.model.message?.text == Text.steamListPageOpened(.favourites) && fixture.model.message?.isError == false)
        // Nothing opens them without the window's opener, and the failure is said.
        fixture.model.openAddress = nil
        await fixture.model.execute(.openSteamPage(.subscriptions))
        #expect(fixture.model.message?.text == Text.steamListNotOpened && fixture.model.message?.isError == true)
        #expect(fixture.recorder.opened.count == 2)
    }

    @Test func noOtherActionOfIncrementNineOpensAnything() async throws {
        let fixture = try ModelFixture(items: false, web: sizedWeb())
        defer { fixture.sandbox.remove() }
        let tree = WindowsTree(fixture.sandbox)
        try tree.make()
        try fixture.world.want("601")
        await fixture.model.start(startAgent: false)
        for action: AppModel.Action in [.windowsScan([tree.root.path]), .windowsTransfer, .windowsApplySelection, .refreshMetadata, .copyConsoleBatch,
                                        .checkConsoleBatch, .resetConsoleCalibration, .windowsStop] {
            await fixture.model.execute(action)
        }
        #expect(fixture.recorder.opened.isEmpty)
    }
}

@Suite struct IncrementNineWordingTests {
    @Test func everyCodePlanAndStateHasRussianWords() {
        func russian(_ text: String) -> Bool { text.unicodeScalars.contains { (0x0400...0x04FF).contains($0.value) } }
        let reasons = WindowsNote.Code.allCases.map(Text.windowsNoteReason)
        #expect(reasons.allSatisfy(russian) && Set(reasons).count == reasons.count)
        let plans: [WindowsScan.Item.Plan] = [.copy, .inLibrary, .withBase, .duplicate, .doesNotFit, .unusable]
        #expect(plans.map(Text.windowsItemPlanName).allSatisfy(russian) && Set(plans.map(Text.windowsItemPlanName)).count == plans.count)
        let states = DownloadProgress.State.allCases.map(Text.progressStateName)
        #expect(states.allSatisfy(russian) && Set(states).count == states.count)
        #expect(Text.wantedListName("windows", kind: "subscriptions") == "подписки с Windows")
        #expect(Text.wantedListName("subscriptions", kind: "subscriptions") == "подписки")
    }

    @Test func theCalibrationIsSaidInTheContractsWords() {
        #expect(Text.calibrationLine(ConsoleCalibration(mode: .batches, decidedAt: nil, evidence: nil), pending: nil).hasPrefix("Консоль Steam принимает пачки"))
        #expect(Text.calibrationLine(ConsoleCalibration(mode: .single, decidedAt: nil, evidence: nil), pending: nil).hasPrefix("Консоль Steam берёт по одной команде"))
        let pending = PendingConsoleBatch(workshopIDs: ["1", "2", "3"], copiedAt: Date())
        #expect(Text.calibrationLine(ConsoleCalibration(), pending: pending).contains("\nЖду, что покажет журнал Steam о пачке из 3 команд"))
    }

    @Test func aNoteNamesWhatItIsAbout() {
        let titles = ["workshop:42": "Гавань"]
        let identity: (String) -> String = { $0 }
        #expect(Text.windowsNoteLine(WindowsNote(.doesNotFit, path: "/x/42", subject: "workshop:42", "x"), titles: titles, mask: identity)
            == "«Гавань»: \(Text.windowsNoteReason(.doesNotFit)).")
        #expect(Text.windowsNoteLine(WindowsNote(.failed, subject: "workshop:77", "x"), titles: titles, mask: identity) == "Обои Мастерской 77: \(Text.windowsNoteReason(.failed)).")
        #expect(Text.windowsNoteLine(WindowsNote(.unsupported, subject: "own:My Lake.alignment", "x"), titles: titles, mask: identity)
            == "Свой проект «My Lake.alignment»: \(Text.windowsNoteReason(.unsupported)).")
        #expect(Text.windowsNoteLine(WindowsNote(.notRead, path: "/a/config_backups", "x"), titles: [:], mask: identity) == "/a/config_backups: \(Text.windowsNoteReason(.notRead)).")
        #expect(Text.windowsNoteLine(WindowsNote(.walkLimit, "x"), titles: [:], mask: identity) == Text.capitalisedFirst(Text.windowsNoteReason(.walkLimit)) + ".")
    }
}
