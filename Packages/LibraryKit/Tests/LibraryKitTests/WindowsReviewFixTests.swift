import Foundation
import Testing
import LibraryCLI
import WEKit
@testable import LibraryKit

// The findings of the review of increment 9 (LibraryKit), each with the case that showed it. Every
// name, id, path and value is invented.

/// A config.json of one user with the given playlists (JSON texts), wproperties and presets.
func windowsConfig(playlists: [String] = [], wproperties: String = "{}", wpresets: String = "{}") -> String {
    """
    {"demo_user": {"general": {"playlists": [\(playlists.joined(separator: ","))], "wpresets": \(wpresets)},
                   "version": 5, "wproperties": \(wproperties)}}
    """
}

func windowsPlaylist(_ name: String, items: [String], settings: String = "{\"mode\": \"timer\", \"delay\": 30, \"order\": \"sorted\"}") -> String {
    "{\"name\": \(jsonString(name)), \"items\": [\(items.joined(separator: ","))], \"settings\": \(settings)}"
}

@Suite struct WindowsOwnProjectsTests {
    static let ownPath = "\(WindowsCopy.engine)/projects/myprojects"

    /// X with config.json and myprojects/{my_lighthouse, published_one}, as the owner may copy them
    /// without the rest of Wallpaper Engine's folder.
    func makeLoneProjects(_ scratch: Scratch) -> URL {
        let folder = scratch.sub("From Windows")
        makeSceneItem(at: folder.appendingPathComponent("myprojects/my_lighthouse"), title: "My Lighthouse")
        makeVideoItem(at: folder.appendingPathComponent("myprojects/published_one"), title: "Published", workshopID: "1000000077")
        write(windowsConfig(playlists: [windowsPlaylist("Own", items: ["\"\(Self.ownPath)/my_lighthouse/scene.json\"", "\"\(Self.ownPath)/published_one/clip.mp4\""])],
                            wproperties: "{\"\(Self.ownPath)/my_lighthouse/scene.json\": {\"Monitor0\": {\"rate\": 50}}}"),
              to: folder.appendingPathComponent("config.json"))
        return folder
    }

    @Test func aFolderHoldingMyprojectsBringsTheOwnProjects() throws {
        let scratch = Scratch("winfix")
        defer { scratch.remove() }
        let folder = makeLoneProjects(scratch)
        let store = try windowsStore(scratch)
        let scan = try store.windowsScan([folder])
        #expect(Set(scan.items.map(\.reference)) == ["own:my_lighthouse", "own:published_one"])
        #expect(scan.items.allSatisfy { $0.origin == .own && $0.plan == .copy })
        #expect(scan.places.contains { $0.kind == .wallpaperEngine && $0.path.hasSuffix("/myprojects") })
        #expect(scan.playlists.first?.availableAfter == 2 && scan.playlists.first?.leftOut == 0)
        #expect(scan.settings.availableAfter == 1)

        let result = try store.windowsImport([folder])
        #expect(result.copied.count == 2 && result.copied.allSatisfy { $0.key.hasPrefix("local-") })
        // The own copy of a published wallpaper does not take the Workshop key.
        #expect(try store.item(key: "1000000077") == nil)
        #expect(try store.keys(inPlaylist: "Own").count == 2)
        #expect(result.settingsSaved.count == 1)
        #expect(!result.skipped.contains { $0.code == .missingAfterTransfer })

        let again = try store.windowsScan([folder])
        #expect(again.items.allSatisfy { $0.plan == .inLibrary })
        let second = try store.windowsImport([folder])
        #expect(second.copied.isEmpty && second.playlists.first?.added == 0)
    }

    @Test func myprojectsOrProjectsChosenAloneAreOwnProjects() throws {
        let scratch = Scratch("winfix")
        defer { scratch.remove() }
        let folder = makeLoneProjects(scratch)
        let store = try windowsStore(scratch)
        let chosen = try store.windowsScan([folder.appendingPathComponent("myprojects"), folder.appendingPathComponent("config.json")])
        #expect(Set(chosen.items.map(\.reference)) == ["own:my_lighthouse", "own:published_one"])
        #expect(chosen.playlists.first?.availableAfter == 2)
        let single = try store.windowsScan([folder.appendingPathComponent("myprojects/published_one")])
        #expect(single.items.map(\.reference) == ["own:published_one"] && single.items.first?.origin == .own)

        // A lone `projects` folder.
        let projects = scratch.sub("projects")
        makeVideoItem(at: projects.appendingPathComponent("myprojects/night_mod"), title: "Night")
        makeVideoItem(at: projects.appendingPathComponent("backup/1000000078"), title: "Kept")
        let lone = try store.windowsScan([projects])
        #expect(Set(lone.items.map(\.reference)) == ["own:night_mod", "workshop:1000000078"])
        #expect(!lone.notes.contains { $0.code == .nothingRecognised })
    }

    @Test func aWallpaperWhereNoItemsAreLookedForIsNamed() throws {
        let scratch = Scratch("winfix")
        defer { scratch.remove() }
        let folder = scratch.sub("Mixed")
        makeVideoItem(at: folder.appendingPathComponent("deep/er/clip one"), title: "Deep")
        let scan = try windowsStore(scratch).windowsScan([folder])
        #expect(scan.items.isEmpty)
        #expect(scan.notes.contains { $0.code == .unsupported && ($0.path ?? "").hasSuffix("deep/er/clip one") })
    }

    @Test func aLooseFolderNamingAWorkshopIDStaysTheOwnersCopy() throws {
        let scratch = Scratch("winfix")
        defer { scratch.remove() }
        let folder = makeVideoItem(at: scratch.sub("MyCopy"), title: "My copy", workshopID: "1000000088")
        let store = try windowsStore(scratch)
        let result = try store.windowsImport([folder])
        let key = try #require(result.copied.first?.key)
        #expect(key.hasPrefix("local-"))
        #expect(try store.item(key: key)?.workshopID == "1000000088")
        let scan = try store.windowsScan([folder])
        #expect(scan.items.first?.plan == .inLibrary && scan.items.first?.libraryKey == key)
    }

    @Test func aWebWallpaperWithConfigAndAssetsIsAnItem() throws {
        let scratch = Scratch("winfix")
        defer { scratch.remove() }
        let folder = makeWebItem(at: scratch.sub("webclock"), title: "Web clock")
        write("<html></html>", to: folder.appendingPathComponent("index.html"))
        write("{\"theme\": 1}", to: folder.appendingPathComponent("config.json"))
        write("x", to: folder.appendingPathComponent("assets/app.js"))
        let scan = try windowsStore(scratch).windowsScan([folder])
        #expect(scan.places.map(\.kind) == [.itemFolder])
        #expect(scan.items.count == 1 && scan.items.first?.kind == "web")
        #expect(scan.config == nil && !scan.notes.contains { $0.code == .notWallpaperEngine })
    }
}

@Suite struct WindowsWalkTests {
    @Test func aSteamLibraryIsWalkedOnlyWhereWallpaperEngineLives() throws {
        let scratch = Scratch("winfix")
        defer { scratch.remove() }
        let copy = WindowsCopy(in: scratch)
        let game = copy.steamapps.appendingPathComponent("common/aaa_game/data")
        for index in 0..<40 { try FileManager.default.createDirectory(at: game.appendingPathComponent("d\(index)"), withIntermediateDirectories: true) }
        try FileManager.default.createDirectory(at: copy.steamapps.appendingPathComponent("shadercache/123/a/b"), withIntermediateDirectories: true)
        makeVideoItem(at: copy.steamapps.appendingPathComponent("workshop/content/255710/2000000001"), title: "Other game's item")
        makeVideoItem(at: copy.workshopItem("1000000021"), title: "Found")
        write(windowsConfig(), to: copy.config)
        var options = WindowsTransferOptions()
        options.maximumFolders = 25
        let scan = try windowsStore(scratch).windowsScan([copy.root], options: options)
        #expect(scan.items.map(\.reference) == ["workshop:1000000021"])
        #expect(scan.config != nil)
        #expect(!scan.notes.contains { $0.code == .walkLimit })
    }

    @Test func notesOfOneKindAreCapped() throws {
        let scratch = Scratch("winfix")
        defer { scratch.remove() }
        let folder = scratch.sub("431960")
        for index in 0..<(WindowsWalker.maximumNotesPerCode + 30) {
            try FileManager.default.createDirectory(at: folder.appendingPathComponent("x\(index)"), withIntermediateDirectories: true)
        }
        let scan = try windowsStore(scratch).windowsScan([folder])
        let notAnID = scan.notes.filter { $0.code == .notAnID }
        #expect(notAnID.count == WindowsWalker.maximumNotesPerCode + 1)
        #expect(notAnID.last?.text.contains("30 more") == true)
    }

    @Test func aPlaylistLongerThanTheLimitIsNamed() throws {
        let item = "\"\(WindowsCopy.workshop)/1000000001/scene.pkg\""
        let text = windowsConfig(playlists: [windowsPlaylist("Long", items: Array(repeating: item, count: WEConfig.maximumPlaylistItems + 3))])
        let config = try WEConfig.read(try JSONValue.parse(Data(text.utf8)), path: "/x/config.json", preferredUser: nil)
        #expect(config.playlists.first?.items.count == WEConfig.maximumPlaylistItems)
        #expect(config.notes.contains { $0.code == .unsupported && $0.subject == "Long" && $0.text.contains("other 3") })
    }

    @Test func theDataVolumeSpellingDoesNotPassTheRefusals() throws {
        guard FileTree.entryKind(atPath: PathTools.dataVolumePrefix) == .directory else { return }
        let scratch = Scratch("winfix")
        defer { scratch.remove() }
        let steam = FakeSteam(in: scratch)
        makeVideoItem(at: steam.workshopFolder("1000000005"))
        steam.writeManifest(installed: ["1000000005": 100])
        let store = try makeStore(scratch, options: steam.storeOptions(free: 500 * ByteCount.gibibyte))
        func dataSpelling(_ url: URL) -> URL { URL(fileURLWithPath: PathTools.dataVolumePrefix + SafePath.canonicalPath(url)) }

        let plain = PathTools.canonical(scratch.url)
        #expect(PathTools.canonical(dataSpelling(scratch.url)) == plain)
        #expect(PathTools.canonical(dataSpelling(scratch.url).appendingPathComponent("not yet")) == plain + "/not yet")
        #expect(PathTools.withoutDataVolumePrefix(PathTools.dataVolumePrefix + "/no-such-top-folder-\(UUID().uuidString)/x").hasPrefix(PathTools.dataVolumePrefix))

        let workshop = try store.windowsScan([dataSpelling(steam.root.appendingPathComponent("steamapps/workshop"))])
        #expect(workshop.notes.contains { $0.code == .insideSteam } && workshop.items.isEmpty && workshop.subscriptions.manifests.isEmpty)
        let holding = try store.windowsScan([dataSpelling(scratch.url)])
        #expect(holding.items.isEmpty && holding.subscriptions.manifests.isEmpty)
        #expect(holding.notes.contains { $0.code == .insideSteam && $0.path == PathTools.canonical(steam.root) })
        #expect(holding.notes.contains { $0.code == .insideLibrary && $0.path == PathTools.canonical(store.paths.root) })
        let library = try store.windowsScan([dataSpelling(store.paths.root)])
        #expect(library.notes.contains { $0.code == .insideLibrary })
        let imported = try store.windowsImport([dataSpelling(steam.workshopFolder("1000000005"))])
        #expect(imported.copied.isEmpty)
        #expect(try store.item(key: "1000000005") == nil)
        // The importer's own guard: a folder holding the Steam folder, in the Data volume's spelling.
        #expect(libraryError { try store.guardSource(PathTools.canonical(dataSpelling(scratch.url))) } != nil)
    }

    @Test func theWalkRefusesAFolderOfTheSameIdentity() {
        guard FileTree.entryKind(atPath: PathTools.dataVolumePrefix) == .directory else { return }
        let scratch = Scratch("winfix")
        defer { scratch.remove() }
        let library = scratch.sub("library")
        try? FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
        let gate = SteamGate(steamRoot: scratch.sub("no-steam"), alsoGuard: [])
        var elsewhere = WindowsWalker(options: WindowsTransferOptions(), libraryRoot: "/nonexistent-library-\(UUID().uuidString)", gate: gate)
        let refusedElsewhere = elsewhere.refused(PathTools.canonical(library))
        #expect(!refusedElsewhere)
        // The library named in another spelling than the folder the walk reaches: the text differs,
        // the device and inode do not.
        let spelling = PathTools.dataVolumePrefix + SafePath.canonicalPath(library)
        var walker = WindowsWalker(options: WindowsTransferOptions(), libraryRoot: spelling, gate: gate)
        #expect(!PathTools.isInside(PathTools.canonical(library), folder: spelling))
        let refusedByIdentity = walker.refused(PathTools.canonical(library))
        #expect(refusedByIdentity)
        #expect(walker.found.notes.last?.code == .insideLibrary)
        var inside = WindowsWalker(options: WindowsTransferOptions(), libraryRoot: spelling, gate: gate)
        try? FileManager.default.createDirectory(at: library.appendingPathComponent("items/x"), withIntermediateDirectories: true)
        let refusedInside = inside.refused(PathTools.canonical(library.appendingPathComponent("items/x")), chosen: true)
        #expect(refusedInside)
    }
}

@Suite struct WindowsPlaylistFixTests {
    static func item(_ id: String) -> String { "\"\(WindowsCopy.workshop)/\(id)/clip.mp4\"" }
    static func dayItem(_ id: String, end: Double) -> String { "{\"daytimeend\": \(end), \"file\": \"\(WindowsCopy.workshop)/\(id)/clip.mp4\"}" }

    func copyWith(_ scratch: Scratch, ids: [String], playlists: [String]) -> WindowsCopy {
        let copy = WindowsCopy(in: scratch)
        for id in ids { makeVideoItem(at: copy.workshopItem(id), title: "Item \(id)") }
        write(windowsConfig(playlists: playlists), to: copy.config)
        return copy
    }

    // Schema 8 (round 2 of 1.0.0): a playlist is carried entry for entry. Before it, a repeat was
    // left out and a time-of-day playlist became a change at fixed times.
    @Test func repeatsAreKeptAndTheDayIsWallpaperEngines() throws {
        let scratch = Scratch("winfix")
        defer { scratch.remove() }
        let night = "1000000011"
        let day = "1000000012"
        let daytime = "{\"mode\": \"daytime\", \"order\": \"random\", \"transition\": \"-2\"}"
        let copy = copyWith(scratch, ids: [night, day], playlists: [
            windowsPlaylist("Day night", items: [Self.dayItem(night, end: 0.29166666), Self.dayItem(day, end: 0.75), Self.item(night)], settings: daytime),
            windowsPlaylist("Twice", items: [Self.item(night), Self.item(day), Self.item(night)]),
        ])
        let store = try windowsStore(scratch)
        let scan = try store.windowsScan([copy.root])
        for summary in scan.playlists {
            #expect(summary.itemCount == 3 && summary.availableAfter == 3 && summary.leftOut == 0)
        }
        let result = try store.windowsImport([copy.root])
        let dayNight = try #require(try store.playlist(name: "Day night"))
        #expect(dayNight.settings.mode == .daytime && dayNight.settings.times.isEmpty && dayNight.itemCount == 3)
        // The night until 07:00, the day until 18:00, the night again until midnight.
        let entries = try store.entries(of: .saved("Day night"))
        #expect(entries.map(\.itemKey) == [night, day, night])
        #expect(entries.map(\.dayEnd) == [0.29166666, 0.75, nil])
        #expect(PlaylistDay.minutes(entries.map(\.dayEnd)).map { [$0.start, $0.end] } == [[0, 420], [420, 1080], [1080, 1440]])
        #expect(try store.keys(inPlaylist: "Twice") == [night, day, night])
        #expect(!result.skipped.contains { $0.code == .duplicate })
        #expect(result.playlists.allSatisfy { $0.leftOut == 0 && $0.added == 3 && $0.created })
    }

    @Test func aLeftOutItemGivesItsTimeToTheOneBefore() throws {
        let scratch = Scratch("winfix")
        defer { scratch.remove() }
        let ids = ["1000000021", "1000000022", "1000000023"]
        let daytime = "{\"mode\": \"daytime\"}"
        // An own project that is not in the copy: it is left out.
        func gone(_ end: Double?) -> String {
            let file = "\(WindowsCopy.engine)/projects/myprojects/gone/clip.mp4"
            return end.map { "{\"daytimeend\": \($0), \"file\": \"\(file)\"}" } ?? "\"\(file)\""
        }
        let copy = copyWith(scratch, ids: ids, playlists: [
            windowsPlaylist("Middle", items: [Self.dayItem(ids[0], end: 0.25), gone(0.5), Self.dayItem(ids[1], end: 0.75), Self.item(ids[2])], settings: daytime),
            windowsPlaylist("First", items: [gone(0.25), Self.dayItem(ids[1], end: 0.5), Self.item(ids[2])], settings: daytime),
            windowsPlaylist("Last", items: [Self.dayItem(ids[0], end: 0.25), Self.dayItem(ids[1], end: 0.5), gone(nil)], settings: daytime),
        ])
        try FileManager.default.createDirectory(at: copy.wallpaperEngine.appendingPathComponent("projects/myprojects"), withIntermediateDirectories: true)
        let store = try windowsStore(scratch)
        let result = try store.windowsImport([copy.root])
        func day(_ name: String) throws -> [[Int]] {
            PlaylistDay.minutes(try store.entries(of: .saved(name)).map(\.dayEnd)).map { [$0.start, $0.end] }
        }
        // The first wallpaper runs on to 12:00, where the left-out one ended.
        #expect(try store.keys(inPlaylist: "Middle") == ids)
        #expect(try day("Middle") == [[0, 720], [720, 1080], [1080, 1440]])
        // The first left out: the next one begins at midnight.
        #expect(try store.keys(inPlaylist: "First") == [ids[1], ids[2]])
        #expect(try day("First") == [[0, 720], [720, 1440]])
        // The last left out: the one before it runs to midnight.
        #expect(try store.keys(inPlaylist: "Last") == [ids[0], ids[1]])
        #expect(try day("Last") == [[0, 360], [360, 1440]])
        for name in ["Middle", "Last"] {
            #expect(result.skipped.contains { $0.code == .approximated && $0.subject == name && $0.text.contains("goes to the wallpaper before") })
        }
        #expect(result.playlists.allSatisfy { $0.leftOut == 1 })
    }

    @Test func runningItAgainKeepsTheOwnersPlaylistChanges() throws {
        let scratch = Scratch("winfix")
        defer { scratch.remove() }
        let ids = ["1000000031", "1000000032", "1000000033"]
        let ownPath = "\(WindowsCopy.engine)/projects/myprojects/later/clip.mp4"
        let copy = copyWith(scratch, ids: ids, playlists: [
            windowsPlaylist("Kept", items: ids.map(Self.item) + ["\"\(ownPath)\""]),
            windowsPlaylist("Deleted", items: [Self.item(ids[0])]),
        ])
        // Wallpaper Engine's folder without the own project yet.
        try FileManager.default.createDirectory(at: copy.wallpaperEngine.appendingPathComponent("projects/myprojects"), withIntermediateDirectories: true)
        let store = try windowsStore(scratch)
        _ = try store.windowsImport([copy.root])
        #expect(try store.keys(inPlaylist: "Kept") == ids)
        _ = try store.removeFromPlaylist(name: "Kept", keys: [ids[1]])
        try store.deletePlaylist(name: "Deleted")

        // The own project arrives in the next copy.
        makeVideoItem(at: copy.ownProject("later"), title: "Later")
        let again = try store.windowsImport([copy.root])
        #expect(try store.playlist(name: "Deleted") == nil)
        #expect(!again.playlists.contains { $0.name == "Deleted" })
        #expect(again.skipped.contains { $0.code == .keptExisting && $0.subject == "Deleted" })
        let kept = try store.keys(inPlaylist: "Kept")
        #expect(!kept.contains(ids[1]) && kept.count == 3 && kept.last?.hasPrefix("local-") == true)
        #expect(again.skipped.contains { $0.code == .keptExisting && $0.subject == "Kept" && $0.text.contains(ids[1]) })
        #expect(again.playlists.first { $0.name == "Kept" }?.added == 1)
    }

    @Test func presetsNameWhatTheyDropAndAnEmptyNameIsAPresetName() throws {
        let scratch = Scratch("winfix")
        defer { scratch.remove() }
        let copy = WindowsCopy(in: scratch)
        copy.makePropertyScene(at: copy.workshopItem("1000000041"), title: "Props")
        let file = "\(WindowsCopy.workshop)/1000000041/scene.pkg"
        write(windowsConfig(wpresets: """
            {"\(file)": {"presets": [
              {"name": "P1", "properties": {"alignment": 4, "alignmentx": 30, "foo": 1, "wcc_v": "warm", "rate": 120, "schemecolor": "0 0 1", "skycolor": "0 0 1"}},
              {"name": "", "properties": {"rate": 90}}
            ]}}
            """), to: copy.config)
        let store = try windowsStore(scratch)
        let result = try store.windowsImport([copy.root])
        #expect(result.presetsSaved == 2)
        let unsupported = result.skipped.filter { $0.code == .unsupported && $0.subject == "1000000041:P1" }
        // Schema 8: only alignment 4 is named; the pan value and the image filter are carried.
        #expect(unsupported.count == 1 && unsupported[0].text.contains("alignment named, not carried over"))
        let first = try #require(try store.preset(itemKey: "1000000041", name: "P1"))
        #expect(first.options.panX == 30 && first.options.filter == "warm" && first.options.rate == 1.2 && first.options.scaling == nil)
        let undeclared = result.skipped.filter { $0.code == .notDeclared && $0.subject == "1000000041:P1" }
        #expect(undeclared.count == 1 && undeclared[0].text.contains("foo") && !undeclared[0].text.contains("schemecolor"))
        #expect(try store.preset(itemKey: "1000000041", name: "Пресет с Windows") != nil)
        #expect(try store.preset(itemKey: "1000000041", name: "Плейлист с Windows") == nil)
    }
}

@Suite struct ConsoleCalibrationFixTests {
    func storeAndSteam(_ scratch: Scratch, now: @escaping @Sendable () -> Date = { Date() }) throws -> (LibraryStore, FakeSteam) {
        let steam = FakeSteam(in: scratch)
        var options = steam.storeOptions(free: 500 * ByteCount.gibibyte)
        options.now = now
        return (try makeStore(scratch, options: options), steam)
    }

    @Test func repeatedIDsDecideNothing() throws {
        let scratch = Scratch("console")
        defer { scratch.remove() }
        let (store, steam) = try storeAndSteam(scratch)
        let copied = Date().addingTimeInterval(-60)
        steam.writeLog("workshop_log.txt", workshopLog([(copied.addingTimeInterval(2), "Download item 1000000031 requested by app")]))
        let check = try store.checkConsoleBatch(workshopIDs: ["1000000031", "1000000031"], copiedAt: copied, bridge: steam.bridge())
        #expect(check.outcome == .inconclusive && check.workshopIDs == ["1000000031"])
        #expect(try store.consoleCalibration().mode == .unknown)
    }

    @Test func aLineCutAfterItsFirstCommandsSetsALimit() throws {
        let scratch = Scratch("console")
        defer { scratch.remove() }
        let (store, steam) = try storeAndSteam(scratch)
        try store.setConsoleCalibration(.batches, evidence: "test")
        let copied = Date().addingTimeInterval(-60)
        steam.writeLog("workshop_log.txt", workshopLog([
            (copied.addingTimeInterval(2), "Download item 111 requested by app"),
            (copied.addingTimeInterval(2), "Download item 222 requested by app"),
        ]))
        let cut = try store.checkConsoleBatch(workshopIDs: ["111", "222", "333", "444"], copiedAt: copied, bridge: steam.bridge())
        #expect(cut.outcome == .batches && cut.changed && cut.missing == ["333", "444"])
        #expect(cut.calibration.lineLimit == 2 && cut.calibration.commandsPerLine == 2)
        #expect(try store.consoleCalibration().commandsPerLine == 2)
        // A whole line of that length keeps the limit.
        let whole = try store.checkConsoleBatch(workshopIDs: ["111", "222"], copiedAt: copied, bridge: steam.bridge())
        #expect(whole.outcome == .batches && whole.calibration.lineLimit == 2 && !whole.changed)
        // Not the first few in order: nothing decided.
        steam.writeLog("workshop_log.txt", workshopLog([
            (copied.addingTimeInterval(2), "Download item 222 requested by app"),
            (copied.addingTimeInterval(2), "Download item 333 requested by app"),
        ]))
        #expect(try store.checkConsoleBatch(workshopIDs: ["111", "222", "333"], copiedAt: copied, bridge: steam.bridge()).outcome == .inconclusive)
        // From the trial line (unknown) too.
        try store.resetConsoleCalibration()
        steam.writeLog("workshop_log.txt", workshopLog([
            (copied.addingTimeInterval(2), "Download item 111 requested by app"),
            (copied.addingTimeInterval(2), "Download item 222 requested by app"),
        ]))
        let trial = try store.checkConsoleBatch(workshopIDs: ["111", "222", "333"], copiedAt: copied, bridge: steam.bridge())
        #expect(trial.outcome == .batches && trial.calibration.commandsPerLine == 2)
    }

    @Test func twoTrialsThatBroughtNothingMeanOneCommandPerLine() throws {
        let scratch = Scratch("console")
        defer { scratch.remove() }
        let clock = ManualClock(Date())
        let (store, steam) = try storeAndSteam(scratch, now: { clock.now })
        steam.writeLog("workshop_log.txt", workshopLog([(clock.now.addingTimeInterval(-3600), "Download item 999 requested by app")]))
        let first = clock.now
        // Looked at soon after the copy: nothing is counted.
        #expect(try store.checkConsoleBatch(workshopIDs: ["111", "222", "333"], copiedAt: first, bridge: steam.bridge()).outcome == .nothingYet)
        clock.advance(Double(ConsoleCalibration.trialPatienceSeconds) + 1)
        let once = try store.checkConsoleBatch(workshopIDs: ["111", "222", "333"], copiedAt: first, bridge: steam.bridge())
        #expect(once.outcome == .nothingYet && once.calibration.mode == .unknown)
        // The same copy looked at again counts once.
        #expect(try store.checkConsoleBatch(workshopIDs: ["111", "222", "333"], copiedAt: first, bridge: steam.bridge()).calibration.mode == .unknown)
        let second = clock.now
        clock.advance(Double(ConsoleCalibration.trialPatienceSeconds) + 1)
        let twice = try store.checkConsoleBatch(workshopIDs: ["444", "555", "666"], copiedAt: second, bridge: steam.bridge())
        #expect(twice.outcome == .single && twice.changed && twice.calibration.commandsPerLine == 1 && twice.seen.isEmpty)
        // A reset forgets the trials.
        try store.resetConsoleCalibration()
        let third = clock.now
        clock.advance(Double(ConsoleCalibration.trialPatienceSeconds) + 1)
        #expect(try store.checkConsoleBatch(workshopIDs: ["777", "888"], copiedAt: third, bridge: steam.bridge()).calibration.mode == .unknown)
    }
}

/// A clock a test moves by hand.
final class ManualClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date

    init(_ start: Date) { current = start }

    var now: Date { lock.withLock { current } }
    func advance(_ seconds: Double) { lock.withLock { current = current.addingTimeInterval(seconds) } }
}
