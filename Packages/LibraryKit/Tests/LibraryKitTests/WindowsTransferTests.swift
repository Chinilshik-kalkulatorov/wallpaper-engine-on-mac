import Foundation
import Testing
import LibraryCLI
import WEKit
@testable import LibraryKit

// «Перенести с Windows…» (increment 9) on synthetic copies of a Windows PC, written into temporary
// folders in the shapes of `NOTES.md`, "Windows files". Every name, id, path and value is invented;
// nothing comes from real content or from the owner's Steam files.

/// The Windows prefix the invented `config.json` writes before every path.
let windowsLibrary = "D:/Games/SteamLibrary"

/// A copy of a Windows PC's Steam library with Wallpaper Engine, as the owner might copy it.
struct WindowsCopy {
    let root: URL

    init(in scratch: Scratch, name: String = "Windows copy") {
        root = scratch.sub(name)
    }

    var steamapps: URL { root.appendingPathComponent("SteamLibrary/steamapps", isDirectory: true) }
    var wallpaperEngine: URL { steamapps.appendingPathComponent("common/wallpaper_engine", isDirectory: true) }
    func workshopItem(_ id: String) -> URL { steamapps.appendingPathComponent("workshop/content/431960/\(id)", isDirectory: true) }
    func ownProject(_ name: String) -> URL { wallpaperEngine.appendingPathComponent("projects/myprojects/\(name)", isDirectory: true) }
    func stock(_ name: String) -> URL { wallpaperEngine.appendingPathComponent("projects/defaultprojects/\(name)", isDirectory: true) }
    var acf: URL { steamapps.appendingPathComponent("workshop/appworkshop_431960.acf") }
    var config: URL { wallpaperEngine.appendingPathComponent("config.json") }

    /// A scene whose project.json declares a colour, a slider and a switch.
    @discardableResult
    func makePropertyScene(at folder: URL, title: String) -> URL {
        write("""
            {"type": "scene", "file": "scene.json", "title": \(jsonString(title)), "tags": ["Scene"],
             "general": {"properties": {
               "skycolor": {"type": "color", "value": "0 0 0", "text": "Sky", "order": 0},
               "raincount": {"type": "slider", "value": 0.5, "min": 0, "max": 1, "text": "Rain", "order": 1},
               "showclock": {"type": "bool", "value": true, "text": "Clock", "order": 2},
               "style": {"type": "combo", "value": 1, "options": [{"label": "One", "value": 1}, {"label": "Two", "value": 2}], "order": 3}
             }}}
            """, to: folder.appendingPathComponent("project.json"))
        let scene = "{\"version\": 1, \"objects\": [{\"name\": \"layer\"}]}"
        write(makePackage([("scene.json", Data(scene.utf8))]), to: folder.appendingPathComponent("scene.pkg"))
        return folder
    }

    /// The whole copy: two Workshop items and a left-over one, an own project, the base with two
    /// stock wallpapers, the acf and config.json.
    func makeFull() {
        makePropertyScene(at: workshopItem("1000000001"), title: "Rain Harbour")
        makeVideoItem(at: workshopItem("1000000002"), title: "Rain Loop", payloadBytes: 8192)
        makeVideoItem(at: workshopItem("1000000009"), title: "Leftover", payloadBytes: 1024)
        makeSceneItem(at: ownProject("my_lighthouse"), title: "My Lighthouse")
        write("// shader\nvoid main() {}\n", to: wallpaperEngine.appendingPathComponent("assets/shaders/genericimage2.frag"))
        write("{\"passes\": []}", to: wallpaperEngine.appendingPathComponent("assets/materials/util/solidlayer.json"))
        makeSceneItem(at: stock("deep_space"), title: "Deep Space")
        makeVideoItem(at: stock("sheep"), title: "Sheep")
        write(Data(repeating: 0x4D, count: 2048), to: wallpaperEngine.appendingPathComponent("wallpaper64.exe"))
        write("{}", to: wallpaperEngine.appendingPathComponent("config_backups/config_2026-01-01.json"))
        writeACF()
        write(WindowsCopy.crlf(WindowsCopy.fullConfig), to: config)
    }

    /// Installed 1, 2 and the left-over 9; subscribed 1 to 4 (3 and 4 not downloaded); 9 unsubscribed.
    func writeACF(lineBreak: String = "\r\n") {
        let text = """
            "AppWorkshop"
            {
            \t"appid"\t\t"431960"
            \t"SizeOnDisk"\t\t"412345678"
            \t"NeedsUpdate"\t\t"0"
            \t"NeedsDownload"\t\t"1"
            \t"WorkshopItemsInstalled"
            \t{
            \t\t"1000000001"
            \t\t{
            \t\t\t"size"\t\t"156000000"
            \t\t\t"timeupdated"\t\t"1700000101"
            \t\t\t"manifest"\t\t"1111111111111111101"
            \t\t}
            \t\t"1000000002"
            \t\t{
            \t\t\t"size"\t\t"256000000"
            \t\t\t"timeupdated"\t\t"1700000202"
            \t\t\t"manifest"\t\t"1111111111111111202"
            \t\t}
            \t\t"1000000009"
            \t\t{
            \t\t\t"size"\t\t"345678"
            \t\t\t"timeupdated"\t\t"1700000909"
            \t\t\t"manifest"\t\t"1111111111111111909"
            \t\t}
            \t}
            \t"WorkshopItemDetails"
            \t{
            \t\t"1000000001"
            \t\t{
            \t\t\t"manifest"\t\t"1111111111111111101"
            \t\t\t"timetouched"\t\t"1780000300"
            \t\t\t"subscribedby"\t\t"123456789"
            \t\t}
            \t\t"1000000002"
            \t\t{
            \t\t\t"manifest"\t\t"1111111111111111202"
            \t\t\t"timetouched"\t\t"1780000300"
            \t\t\t"subscribedby"\t\t"123456789"
            \t\t}
            \t\t"1000000003"
            \t\t{
            \t\t\t"manifest"\t\t"1111111111111111303"
            \t\t\t"timetouched"\t\t"0"
            \t\t\t"subscribedby"\t\t"123456789"
            \t\t}
            \t\t"1000000004"
            \t\t{
            \t\t\t"manifest"\t\t"1111111111111111404"
            \t\t\t"timetouched"\t\t"0"
            \t\t\t"subscribedby"\t\t"123456789"
            \t\t}
            \t\t"1000000009"
            \t\t{
            \t\t\t"manifest"\t\t"1111111111111111909"
            \t\t\t"timetouched"\t\t"1760000000"
            \t\t\t"subscribedby"\t\t"0"
            \t\t}
            \t}
            }

            """
        write(text.replacingOccurrences(of: "\n", with: lineBreak), to: acf)
    }

    /// jsoncpp's shape: CR LF, tabs.
    static func crlf(_ text: String) -> String {
        text.replacingOccurrences(of: "    ", with: "\t").replacingOccurrences(of: "\n", with: "\r\n")
    }

    static let workshop = "\(windowsLibrary)/steamapps/workshop/content/431960"
    static let engine = "\(windowsLibrary)/steamapps/common/wallpaper_engine"

    static let eveningRotation = """
        {
            "items" : [
                "\(workshop)/1000000001/scene.pkg",
                "\(workshop)/1000000002/rain_loop.mp4",
                "\(engine)/projects/myprojects/my_lighthouse/scene.json",
                "\(engine)/projects/defaultprojects/deep_space/scene.json"
            ],
            "name" : "Evening rotation",
            "settings" : { "delay" : 30, "mode" : "timer", "order" : "sorted", "transition" : "0", "transitiontime" : 1500, "updateonpause" : false, "videosequence" : true }
        }
        """

    static let fullConfig = """
        {
            "?installdirectory" : "\(engine)",
            "demo_user" : {
                "general" : {
                    "browser" : { "folders" : [], "lastselectedmonitor" : "Monitor0" },
                    "playlists" : [
                        \(eveningRotation),
                        {
                            "items" : [
                                { "daytimeend" : 0.29166666, "file" : "\(workshop)/1000000003/index.html" },
                                { "daytimeend" : 0.75, "file" : "\(workshop)/1000000001/scene.pkg" },
                                "\(workshop)/1000000004/scene.pkg"
                            ],
                            "name" : "Day and night",
                            "settings" : { "delay" : 60, "mode" : "daytime", "order" : "random", "transition" : "-2", "transitiontime" : 1500, "updateonpause" : false, "videosequence" : false }
                        }
                    ],
                    "user" : {
                        "monitordetection" : "managed",
                        "monitormap" : {
                            "//?/DISPLAY#ABC1234#5&1a2b3c4&0&UID4352#{e6f07b5f-ee97-4a90-b076-33f57bf4eaa7}" : { "absx" : 0, "absy" : 0, "location" : 0, "relx" : 0, "rely" : 0, "timestamp" : 1780000000 },
                            "//?/DISPLAY#XYZ9876#5&1a2b3c4&0&UID4353#{e6f07b5f-ee97-4a90-b076-33f57bf4eaa7}" : { "absx" : 1, "absy" : 0, "location" : 1, "relx" : 1, "rely" : 0, "timestamp" : 1780000000 }
                        }
                    },
                    "wallpaperconfig" : {
                        "layout" : 0,
                        "profile" : null,
                        "selectedwallpapers" : {
                            "Monitor0" : { "file" : "\(workshop)/1000000001/scene.pkg", "playlist" : \(eveningRotation) },
                            "Monitor1" : { "file" : "\(workshop)/1000000003/index.html" }
                        }
                    },
                    "wallpaperconfigscreensaver" : { "layout" : 0, "sameaswallpaper" : true },
                    "wpresets" : {
                        "\(workshop)/1000000001/scene.pkg" : {
                            "presets" : [ { "name" : "Blue night", "properties" : { "alignment" : 0, "rate" : 80, "schemecolor" : "0.1 0.2 0.6", "skycolor" : "0.05 0.1 0.4" } } ]
                        }
                    }
                },
                "version" : 5,
                "wproperties" : {
                    "\(engine)/projects/myprojects/my_lighthouse/scene.json" : {
                        "Monitor0" : {
                            "alignment" : 4, "alignmentfliph" : true, "alignmentx" : 40, "alignmenty" : 55, "alignmentz" : 120,
                            "cameraparallax" : false, "rate" : 75, "schemecolor" : "0.8 0.4 0.1", "wcc_amt" : 70, "wcc_v" : "warm",
                            "wec_brs" : 60, "wec_con" : 55, "wec_e" : true, "wec_hue" : 50, "wec_sa" : 40
                        }
                    },
                    "\(workshop)/1000000001/scene.pkg" : {
                        "Monitor0" : { "raincount" : 0.65000001, "showclock" : false, "skycolor" : "0.07058823529411765 0.12156862745098039 0.38823529411764707", "style" : "2", "volume" : 0 },
                        "Monitor1" : { "showclock" : true }
                    },
                    "\(workshop)/1000000003/index.html" : {
                        "Monitor1" : { "cityname" : "Samarkand", "clockstyle" : "2", "use24hour" : true }
                    }
                }
            }
        }
        """
}

/// Everything below a folder as `lstat` sees it, for "nothing was changed".
func treeState(_ url: URL) throws -> TreeSnapshot { try FileTree.snapshot(root: url.path) }

func windowsStore(_ scratch: Scratch, free: Int64 = 500 * ByteCount.gibibyte) throws -> LibraryStore {
    var options = LibraryStore.Options()
    options.freeSpace = { _ in free }
    return try LibraryStore(root: scratch.sub("library"), options: options)
}

@Suite struct WindowsReferenceTests {
    @Test func windowsPathsAreNamesOnly() {
        func reference(_ text: String) -> String? { WindowsItemReference.from(windowsPath: text).reference?.description }
        #expect(reference("C:\\Program Files (x86)\\Steam\\steamapps\\workshop\\content\\431960\\123\\scene.pkg") == "workshop:123")
        #expect(reference("E:/Other/Drive/steamapps/workshop/content/431960/987654321/clip.mp4") == "workshop:987654321")
        #expect(reference("__PROGRAMFILES__ (x86)/Steam/steamapps/common/wallpaper_engine/projects/defaultprojects/deep_space/scene.json") == "stock:deep_space")
        #expect(reference("Z:/WE/projects/myprojects/My Lighthouse/scene.json") == "own:My Lighthouse")
        #expect(reference("D:/WE/projects/backup/4455/scene.pkg") == "workshop:4455")
        #expect(reference("D:/WE/projects/myprojects/my_lighthouse") == "own:my_lighthouse")
        // `..` never becomes a name, and an id is never anything but digits.
        #expect(reference("E:/x/431960/../../../etc/passwd") == nil)
        #expect(reference("D:/a/projects/myprojects/../../../Windows/System32/x.exe") == nil)
        #expect(reference("D:/a/431960/0123/scene.pkg") == nil)
        #expect(reference("D:/a/431960/12a/scene.pkg") == nil)
        #expect(reference("//?/DISPLAY#ABC1234#5&1a2b3c4&0&UID4352#{e6f07b5f-ee97-4a90-b076-33f57bf4eaa7}") == nil)
        #expect(reference("D:/WE/projects/templates/flag/project.json") == nil)
        #expect(reference("") == nil)
        #expect(WindowsItemReference.from(windowsPath: "D:/a/projects/backup/notes/scene.json").reason != nil)
    }

    @Test func theWindowsLayoutOpensNothing() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/LibraryKit/WindowsLayout.swift")
        let text = try #require(readText(file))
        for needle in ["open(", "FileManager", "contentsOf", "fopen", "readTail", "readText", "Data(", "stat("] {
            #expect(!text.contains(needle), "WindowsLayout.swift contains \(needle)")
        }
    }
}

@Suite struct WindowsScanTests {
    @Test func aWindowsCopyIsScannedWithoutChangingAnything() throws {
        let scratch = Scratch("win")
        defer { scratch.remove() }
        let copy = WindowsCopy(in: scratch)
        copy.makeFull()
        let before = try treeState(copy.root)
        let store = try windowsStore(scratch)
        let scan = try store.windowsScan([copy.root])
        #expect(try treeState(copy.root) == before)

        #expect(scan.config?.user == "demo_user" && scan.config?.version == "5")
        #expect(Set(scan.places.map(\.kind)).isSuperset(of: [.steamLibrary, .workshopFolder, .itemFolders, .wallpaperEngine, .config, .workshopManifest]))
        #expect(scan.workshopItemCount == 3 && scan.ownProjectCount == 1 && scan.stockCount == 2)
        #expect(scan.base?.plan == .copy && scan.base?.stockCount == 2 && scan.libraryHasBase == false)
        #expect(scan.items.filter { $0.origin == .stock }.allSatisfy { $0.plan == .withBase })
        #expect(scan.subscriptions.count == 4 && scan.subscriptions.inChosenFolders == 2 && scan.subscriptions.toDownload == 2
                && scan.subscriptions.inLibrary == 0 && scan.subscriptions.installedNotSubscribed == 1)
        let evening = try #require(scan.playlists.first { $0.name == "Evening rotation" })
        #expect(evening.itemCount == 4 && evening.availableAfter == 4 && evening.wantedAfter == 0 && evening.leftOut == 0 && !evening.fromMonitor)
        let day = try #require(scan.playlists.first { $0.name == "Day and night" })
        #expect(day.itemCount == 3 && day.availableAfter == 1 && day.wantedAfter == 2 && day.mode == "daytime")
        // The copy of "Evening rotation" on Monitor0 is the saved playlist, not another one.
        #expect(scan.playlists.count == 2)
        #expect(scan.settings.wallpapers == 3 && scan.settings.availableAfter == 2 && scan.settings.waitForDownload == 1 && scan.settings.presets == 1)
        #expect(scan.selection.layout == 0 && scan.selection.entries.map(\.monitor) == ["Monitor0", "Monitor1"])
        #expect(scan.selection.recommended == 0 && scan.selection.entries[0].reference == "workshop:1000000001" && scan.selection.entries[0].availableAfter)
        #expect(scan.selection.entries[0].playlist == "Evening rotation" && scan.selection.entries[0].title == "Rain Harbour")
        #expect(scan.selection.entries[1].availableAfter == false && scan.selection.entries[1].location == 1)
        // Order: what the playlists and monitors use, then own projects, then the rest.
        let order = scan.items.filter { $0.plan == .copy }.sorted { ($0.order ?? 0) < ($1.order ?? 0) }.map(\.reference)
        #expect(order.last == "workshop:1000000009")
        #expect(Set(order.prefix(3)) == ["workshop:1000000001", "workshop:1000000002", "own:my_lighthouse"])
        #expect(scan.space.notFittingCount == 0 && scan.space.floorBytes == 6 * ByteCount.gibibyte)
        #expect(scan.notes.contains { $0.code == .notRead && ($0.path ?? "").hasSuffix("config_backups") })
        // Nothing was written into the library either.
        #expect(try store.search().isEmpty && store.wantedLists().isEmpty)
    }

    @Test func aLoneConfigAndALoneManifestAreRecognised() throws {
        let scratch = Scratch("win")
        defer { scratch.remove() }
        let copy = WindowsCopy(in: scratch)
        copy.writeACF(lineBreak: "\n")
        write(WindowsCopy.crlf(WindowsCopy.fullConfig), to: scratch.url.appendingPathComponent("loose/config.json"))
        let store = try windowsStore(scratch)
        let scan = try store.windowsScan([copy.acf, scratch.url.appendingPathComponent("loose")])
        #expect(scan.subscriptions.count == 4 && scan.subscriptions.toDownload == 4)
        #expect(scan.config?.path.hasSuffix("loose/config.json") == true)
        #expect(scan.playlists.count == 2 && scan.items.isEmpty)
        // Without the item folders, the Workshop items of the playlists are wanted, the own project and the stock wallpaper left out.
        let evening = try #require(scan.playlists.first { $0.name == "Evening rotation" })
        #expect(evening.availableAfter == 0 && evening.wantedAfter == 2 && evening.leftOut == 2)
    }

    @Test func aFolderOfOtherThingsIsNamedAsNothingRecognised() throws {
        let scratch = Scratch("win")
        defer { scratch.remove() }
        write("{\"name\": \"something else\"}", to: scratch.url.appendingPathComponent("other/config.json"))
        write("hello", to: scratch.url.appendingPathComponent("other/readme.txt"))
        let store = try windowsStore(scratch)
        let scan = try store.windowsScan([scratch.sub("other"), scratch.url.appendingPathComponent("missing")])
        #expect(!scan.foundAnything)
        #expect(scan.notes.contains { $0.code == .notWallpaperEngine })
        #expect(scan.notes.contains { $0.code == .notFound })
    }
}

@Suite struct WindowsImportTests {
    @Test func theTransferCarriesEverythingOverAndRunningItAgainAddsNothing() throws {
        let scratch = Scratch("win")
        defer { scratch.remove() }
        let copy = WindowsCopy(in: scratch)
        copy.makeFull()
        let before = try treeState(copy.root)
        let store = try windowsStore(scratch)
        let steps = ProgressRecorder()
        let result = try store.windowsImport([copy.root], progress: { steps.add($0) })
        #expect(try treeState(copy.root) == before)
        #expect(result.isComplete)

        // Items and the base.
        #expect(result.base?.stockItems == 2)
        #expect(Set(result.copied.map(\.reference)) == ["workshop:1000000001", "workshop:1000000002", "workshop:1000000009", "own:my_lighthouse"])
        let ownKey = try #require(result.copied.first { $0.reference == "own:my_lighthouse" }?.key)
        #expect(ownKey.hasPrefix("local-"))
        #expect(try store.item(key: ownKey)?.origin == .local && store.item(key: "1000000001")?.filesPresent == true)
        #expect(try store.item(key: "stock-deep_space")?.filesPresent == true)
        // Only defaultprojects and templates came with the base, not the own projects.
        #expect(!exists(store.paths.baseProjects.appendingPathComponent("myprojects")))
        #expect(exists(store.paths.baseAssets.appendingPathComponent("shaders/genericimage2.frag")))

        // The wanted list: the four subscriptions.
        let wanted = try store.wantedItems(list: "windows")
        #expect(wanted.map(\.workshopID) == ["1000000001", "1000000002", "1000000003", "1000000004"])
        #expect(wanted.filter(\.present).count == 2)
        #expect(try store.wantedLists().first { $0.name == "windows" }?.kind == .subscriptions)

        // Playlists.
        let evening = try #require(try store.playlist(name: "Evening rotation"))
        #expect(evening.settings.order == .sequence && evening.settings.mode == .timer && evening.settings.intervalSeconds == 1800
                && evening.settings.transition == .fade && evening.settings.transitionSeconds == 1.5)
        // Schema 8: «Смена обоев по окончании видео» is carried as it is.
        #expect(evening.settings.changeOnVideoEnd && !evening.settings.changeWhilePaused && !evening.settings.beginFirst && !evening.settings.intro)
        #expect(try store.keys(inPlaylist: "Evening rotation") == ["1000000001", "1000000002", ownKey, "stock-deep_space"])
        let day = try #require(try store.playlist(name: "Day and night"))
        // Schema 8: the time-of-day playlist is Wallpaper Engine's, marker for marker.
        #expect(day.settings.mode == .daytime && day.settings.times.isEmpty && day.settings.order == .shuffle && day.settings.transition == .none)
        #expect(day.settings.intervalSeconds == 3600)
        let dayEntries = try store.entries(of: .saved("Day and night"))
        #expect(dayEntries.map(\.itemKey) == ["1000000003", "1000000001", "1000000004"])
        #expect(dayEntries.map(\.dayEnd) == [0.29166666, 0.75, nil])
        #expect(PlaylistDay.minutes(dayEntries.map(\.dayEnd)).map { [$0.start, $0.end] } == [[0, 420], [420, 1080], [1080, 1440]])
        #expect(day.itemCount == 3 && day.presentCount == 1)
        #expect(result.playlists.first { $0.name == "Day and night" }?.wantedRows == 2)
        #expect(!result.skipped.contains { $0.code == .approximated })

        // Settings: only declared properties, in their types; the panel's options.
        let scene = try store.settings(key: "1000000001")
        #expect(scene.properties["raincount"] == .number(0.65000001) && scene.properties["showclock"] == .bool(false))
        #expect(scene.properties["skycolor"] == .string("0.07058823529411765 0.12156862745098039 0.38823529411764707"))
        #expect(scene.properties["style"] == .number(2))
        #expect(scene.volume == 0 && scene.muted == nil)
        #expect(result.skipped.contains { $0.code == .unsupported && $0.subject == "1000000001" && $0.text.contains("Monitor1") })
        let own = try store.settings(key: ownKey)
        #expect(own.properties == ["schemecolor": .string("0.8 0.4 0.1")])
        // Schema 8: the image filter and its strength are carried (wcc_v, wcc_amt), and the numbers of
        // position and zoom; alignment 4 itself stays named, not carried.
        #expect(own.options == PlaybackOptions(rate: 0.75, flip: true, color: true, brightness: 60, contrast: 55, saturation: 40, hue: 50,
                                               filter: "warm", filterStrength: 70, parallax: false, panX: 40, panY: 55, zoom: 120))
        #expect(result.skipped.contains { $0.code == .unsupported && $0.subject == "\(ownKey).alignment" && $0.text.contains("named, not carried") })
        for key in ["alignmentx", "alignmenty", "alignmentz", "wcc_v", "wcc_amt"] {
            #expect(!result.skipped.contains { $0.subject == "\(ownKey).\(key)" }, "\(key)")
        }
        #expect(result.skipped.contains { $0.code == .waitsForDownload && $0.subject == "workshop:1000000003" })
        #expect(Set(result.settingsSaved) == ["1000000001", ownKey])
        // The preset.
        let preset = try #require(try store.preset(itemKey: "1000000001", name: "Blue night"))
        #expect(preset.properties == ["skycolor": .string("0.05 0.1 0.4")] && preset.options.rate == 0.8 && preset.options.scaling == "fill")
        #expect(result.presetsSaved == 1)

        // The selection is returned, never applied.
        #expect(result.selection.map(\.monitor) == ["Monitor0", "Monitor1"] && result.recommendedSelection == 0)
        #expect(result.selection[0].itemKey == "1000000001" && result.selection[0].playlist == "Evening rotation" && result.selection[0].available)
        #expect(result.selection[1].itemKey == "1000000003" && !result.selection[1].available)
        #expect(try store.history().isEmpty)

        // Progress: scanning first, finished last, every copy reported.
        #expect(steps.phases.first == .scanning && steps.phases.last == .finished)
        #expect(steps.steps.filter { $0.phase == .items }.count == 4 && steps.steps.contains { $0.phase == .base })

        // Again with the same files: nothing twice.
        let itemCount = try store.search().count
        let again = try store.windowsImport([copy.root])
        #expect(again.copied.isEmpty && again.base == nil)
        #expect(again.scan.items.filter { $0.origin != .stock }.allSatisfy { $0.plan == .inLibrary })
        #expect(again.wantedList?.added == 0 && again.wantedList?.total == 4)
        #expect(again.playlists.allSatisfy { !$0.created && $0.added == 0 })
        #expect(again.settingsSaved.isEmpty && again.presetsSaved == 0)
        #expect(again.skipped.contains { $0.code == .keptExisting })
        #expect(try store.search().count == itemCount && store.playlists().count == 2)
        #expect(try store.keys(inPlaylist: "Evening rotation").count == 4)
        #expect(try treeState(copy.root) == before)
    }

    @Test func settingsWaitForADownloadAndComeWithTheNextRun() throws {
        let scratch = Scratch("win")
        defer { scratch.remove() }
        let copy = WindowsCopy(in: scratch)
        copy.makeFull()
        let store = try windowsStore(scratch)
        _ = try store.windowsImport([copy.root])
        #expect(try store.settings(key: "1000000003").properties.isEmpty)
        // Later Steam brings 1000000003 (a web page declaring the three properties).
        let download = scratch.sub("download/1000000003")
        write("""
            {"type": "web", "file": "index.html", "title": "Clock",
             "general": {"properties": {"cityname": {"type": "textinput", "value": ""}, "use24hour": {"type": "bool", "value": false},
               "clockstyle": {"type": "combo", "value": "1", "options": [{"label": "A", "value": "1"}, {"label": "B", "value": "2"}]}}}}
            """, to: download.appendingPathComponent("project.json"))
        write("<!doctype html>", to: download.appendingPathComponent("index.html"))
        _ = try store.importItem(from: download, options: { var o = ImportOptions(); o.workshopID = "1000000003"; return o }())
        let second = try store.windowsImport([copy.root])
        #expect(second.settingsSaved == ["1000000003"])
        let settings = try store.settings(key: "1000000003")
        #expect(settings.properties == ["cityname": .string("Samarkand"), "use24hour": .bool(true), "clockstyle": .string("2")])
        #expect(second.selection[1].available)
    }

    @Test func notEnoughFreeSpaceIsNamedAndWorkshopItemsStayWanted() async throws {
        let scratch = Scratch("win")
        defer { scratch.remove() }
        let copy = WindowsCopy(in: scratch)
        // A playlist uses A; B and C are the rest; D is an own project.
        makeVideoItem(at: copy.workshopItem("2000000001"), title: "A", payloadBytes: 40_000)
        makeVideoItem(at: copy.workshopItem("2000000002"), title: "B", payloadBytes: 30_000)
        makeVideoItem(at: copy.workshopItem("2000000003"), title: "C", payloadBytes: 200_000)
        makeVideoItem(at: copy.ownProject("dee"), title: "D", payloadBytes: 60_000)
        write("""
            {"demo_user": {"general": {"playlists": [{"name": "One", "items": ["\(WindowsCopy.workshop)/2000000001/clip.mp4"], "settings": {"mode": "never"}}]}, "version": 5}}
            """, to: copy.config)
        var options = WindowsTransferOptions()
        options.allowClone = false
        // Room for A and B above the floor, not for D or C.
        let free = options.floorBytes + 120_000
        let store = try windowsStore(scratch, free: free)
        let scan = try store.windowsScan([copy.root], options: options)
        func plan(_ reference: String) -> WindowsScan.Item.Plan? { scan.items.first { $0.reference == reference }?.plan }
        #expect(plan("workshop:2000000001") == .copy && plan("workshop:2000000002") == .copy)
        #expect(plan("own:dee") == .doesNotFit && plan("workshop:2000000003") == .doesNotFit)
        #expect(scan.space.notFittingCount == 2 && scan.space.copyCount == 2)
        let result = try store.windowsImport([copy.root], options: options)
        #expect(Set(result.copied.map(\.key)) == ["2000000001", "2000000002"])
        #expect(!result.isComplete)
        #expect(Set(result.skipped.filter { $0.code == .doesNotFit }.compactMap(\.subject)) == ["own:dee", "workshop:2000000003"])
        #expect(try store.wantedItems(list: "windows").map(\.workshopID) == ["2000000003"])
        #expect(try store.item(key: "2000000003")?.filesPresent == false)

        // The command says so with exit code 4.
        var environment = LibraryCLI.Environment()
        environment.libraryRoot = scratch.sub("library2")
        environment.steamRoot = scratch.sub("no-steam")
        environment.storeOptions.freeSpace = { _ in free }
        let run = await LibraryCLI.run(["windows", "import", copy.root.path, "--copy"], environment: environment)
        #expect(run.exitCode == LibraryCLI.exitNoSpace)
        #expect(run.output.contains("does-not-fit"))
    }

    @Test func aPlaylistWhoseItemsAreMissing() throws {
        let scratch = Scratch("win")
        defer { scratch.remove() }
        let copy = WindowsCopy(in: scratch)
        write("""
            {"demo_user": {"general": {"playlists": [
              {"name": "Gone", "items": ["\(WindowsCopy.workshop)/3000000001/scene.pkg", "\(WindowsCopy.engine)/projects/myprojects/lost/scene.json",
                                         "C:/Elsewhere/odd/file.mp4", "\(WindowsCopy.engine)/projects/defaultprojects/nowhere/scene.json"],
               "settings": {"mode": "timer", "delay": 0.1, "order": "random", "transition": "random", "transitiontime": 100}},
              {"name": "Only own", "items": ["\(WindowsCopy.engine)/projects/myprojects/lost/scene.json"], "settings": {}}
            ]}, "version": 5}}
            """, to: copy.config)
        makeVideoItem(at: copy.ownProject("present"), title: "Present")
        let store = try windowsStore(scratch)
        let result = try store.windowsImport([copy.root])
        let gone = try #require(try store.playlist(name: "Gone"))
        #expect(try store.keys(inPlaylist: "Gone") == ["3000000001"])
        #expect(gone.itemCount == 1 && gone.presentCount == 0)
        #expect(gone.settings.order == .shuffle && gone.settings.mode == .timer && gone.settings.intervalSeconds == 10
                && gone.settings.transition == .fade && gone.settings.transitionSeconds == 0.2)
        #expect(result.playlists.first { $0.name == "Gone" }?.leftOut == 3)
        #expect(result.skipped.filter { $0.code == .missingAfterTransfer && $0.subject == "Gone" }.count == 2)
        #expect(result.skipped.contains { $0.code == .unknownReference && $0.subject == "Gone" })
        #expect(try store.playlist(name: "Only own") == nil)
        #expect(result.skipped.contains { $0.code == .missingAfterTransfer && $0.subject == "Only own" })
        #expect(try store.wantedItems(list: "windows").map(\.workshopID) == ["3000000001"])
    }

    @Test func aVersionOneConfigAndAFlatTableAreRead() throws {
        let scratch = Scratch("win")
        defer { scratch.remove() }
        let copy = WindowsCopy(in: scratch)
        copy.makePropertyScene(at: copy.workshopItem("4000000001"), title: "Old")
        copy.makePropertyScene(at: copy.workshopItem("4000000002"), title: "Flat")
        write("""
            {"?installdirectory": "C:/WE", "olduser": {"general": {"wallpaperconfig": {"selectedwallpapers": {"Monitor0": {"file": "\(WindowsCopy.workshop)/4000000001/scene.pkg"}}}},
              "version": 1,
              "wallpaperproperties": [{"file": "\(WindowsCopy.workshop)/4000000001/scene.pkg", "monitors": {"Monitor0": {"showclock": false, "rate": 150}}}],
              "wproperties": {"\(WindowsCopy.workshop)/4000000002/scene.pkg": {"raincount": 0.25, "unknownthing": 3}}},
             "WsiAccount": {"token": "not a user"}}
            """, to: copy.config)
        let store = try windowsStore(scratch)
        let result = try store.windowsImport([copy.root])
        #expect(result.scan.config?.user == "olduser" && result.scan.config?.version == "1")
        #expect(try store.settings(key: "4000000001").properties == ["showclock": .bool(false)])
        #expect(try store.settings(key: "4000000001").options.rate == 1.5)
        #expect(try store.settings(key: "4000000002").properties == ["raincount": .number(0.25)])
        #expect(result.skipped.contains { $0.code == .notDeclared && $0.subject == "4000000002.unknownthing" })
        #expect(result.selection.first?.itemKey == "4000000001" && result.recommendedSelection == 0)
    }

    @Test func valuesOfTheWrongTypeOrRangeAreRefusedAndNamed() {
        let level: JSONValue = ["type": "slider", "value": 5, "min": 0, "max": 10]
        let tint: JSONValue = ["type": "color", "value": "0 0 0"]
        let option: JSONValue = ["label": "A", "value": "a"]
        let mode: JSONValue = ["type": "combo", "value": "a", "options": [option]]
        let picture: JSONValue = ["type": "file", "value": ""]
        let label: JSONValue = ["type": "textinput", "value": ""]
        let properties: [UserProperty] = [
            UserProperty(name: "level", json: level, fileIndex: 0),
            UserProperty(name: "tint", json: tint, fileIndex: 1),
            UserProperty(name: "mode", json: mode, fileIndex: 2),
            UserProperty(name: "picture", json: picture, fileIndex: 3),
            UserProperty(name: "Label", json: label, fileIndex: 4),
        ]
        let values: [JSONObjectPair] = [
            JSONObjectPair(key: "level", value: .int(11)), JSONObjectPair(key: "tint", value: .string("255 0 0")),
            JSONObjectPair(key: "mode", value: .string("b")), JSONObjectPair(key: "picture", value: .string("C:/Users/someone/x.png")),
            JSONObjectPair(key: "label", value: .string("hello")), JSONObjectPair(key: "rate", value: .int(5)),
            JSONObjectPair(key: "volume", value: .int(101)), JSONObjectPair(key: "wec_brs", value: .string("60")),
            JSONObjectPair(key: "alignment", value: .int(2)),
        ]
        let converted = WindowsSettings.convert(values, declared: properties)
        #expect(converted.properties == ["Label": PropertyValue.string("hello")])
        let refusedKeys = Set(converted.refused.filter { $0.code == WindowsNote.Code.valueRefused }.map { $0.key })
        #expect(refusedKeys == ["level", "tint", "mode", "picture", "rate", "volume"])
        #expect(converted.options == PlaybackOptions(scaling: "stretch", brightness: 60))
    }
}

@Suite struct WindowsAdversarialTests {
    @Test func linksOutOfTheTreeAreNotFollowed() throws {
        let scratch = Scratch("win")
        defer { scratch.remove() }
        let copy = WindowsCopy(in: scratch)
        let outside = scratch.sub("outside")
        write("SECRET-OUTSIDE", to: outside.appendingPathComponent("secret.txt"))
        makeVideoItem(at: outside.appendingPathComponent("item"), title: "Outside item")
        write(WindowsCopy.crlf(WindowsCopy.fullConfig), to: outside.appendingPathComponent("config.json"))
        // An item with a link that leads out, myprojects as a link, config.json as a link.
        makeVideoItem(at: copy.workshopItem("5000000001"), title: "Inside")
        try FileManager.default.createSymbolicLink(atPath: copy.workshopItem("5000000001").appendingPathComponent("leak.txt").path,
                                                   withDestinationPath: outside.appendingPathComponent("secret.txt").path)
        try FileManager.default.createDirectory(at: copy.wallpaperEngine.appendingPathComponent("projects"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: copy.wallpaperEngine.appendingPathComponent("projects/myprojects").path, withDestinationPath: outside.path)
        try FileManager.default.createSymbolicLink(atPath: copy.config.path, withDestinationPath: outside.appendingPathComponent("config.json").path)
        // An item folder that is a link.
        try FileManager.default.createSymbolicLink(atPath: copy.workshopItem("5000000002").path, withDestinationPath: outside.appendingPathComponent("item").path)
        let store = try windowsStore(scratch)
        let result = try store.windowsImport([copy.root])
        let scan = result.scan
        #expect(scan.config == nil)
        #expect(scan.items.map(\.reference) == ["workshop:5000000001"])
        let links = scan.notes.filter { $0.code == .symbolicLink }.compactMap(\.path)
        #expect(links.contains { $0.hasSuffix("projects/myprojects") } && links.contains { $0.hasSuffix("config.json") } && links.contains { $0.hasSuffix("5000000002") })
        let copied = try #require(result.copied.first)
        #expect(copied.notes.contains { $0.contains("leak.txt") })
        #expect(!exists(store.paths.itemFolder(key: "5000000001").appendingPathComponent("leak.txt")))
        #expect(try store.item(key: "5000000002") == nil && store.playlists().isEmpty)
    }

    @Test func aHugeConfigIsNotRead() throws {
        let scratch = Scratch("win")
        defer { scratch.remove() }
        let copy = WindowsCopy(in: scratch)
        makeVideoItem(at: copy.ownProject("one"), title: "One")
        // 50 MB, sparse: it takes no space.
        try FileManager.default.createDirectory(at: copy.wallpaperEngine, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: copy.config.path, contents: nil)
        let handle = try FileHandle(forWritingTo: copy.config)
        try handle.truncate(atOffset: 50 * 1024 * 1024)
        try handle.close()
        let started = Date()
        let scan = try windowsStore(scratch).windowsScan([copy.root])
        #expect(Date().timeIntervalSince(started) < 10)
        #expect(scan.config == nil && scan.notes.contains { $0.code == .tooLarge && $0.path == PathTools.canonical(copy.config) })
        #expect(scan.ownProjectCount == 1)
    }

    @Test func deeplyNestedFilesAreRefusedWithoutACrash() throws {
        let scratch = Scratch("win")
        defer { scratch.remove() }
        let copy = WindowsCopy(in: scratch)
        let deep = "{\"demo_user\": {\"general\": " + String(repeating: "[", count: 20_000) + String(repeating: "]", count: 20_000) + "}}"
        write(deep, to: copy.config)
        try FileManager.default.createDirectory(at: copy.wallpaperEngine.appendingPathComponent("projects"), withIntermediateDirectories: true)
        write("\"AppWorkshop\"\n" + String(repeating: "{\"a\"\n", count: 5_000) + String(repeating: "}\n", count: 5_000), to: copy.acf)
        write("{\"type\": \"video\", \"file\": \"clip.mp4\", \"x\": " + String(repeating: "[", count: 20_000) + String(repeating: "]", count: 20_000) + "}",
              to: copy.workshopItem("6000000001").appendingPathComponent("project.json"))
        let scan = try windowsStore(scratch).windowsScan([copy.root])
        #expect(scan.config == nil && scan.items.isEmpty)
        #expect(scan.notes.filter { $0.code == .notParsed }.count == 3)
    }

    @Test func anItemFolderWithoutProjectAndOddNamesAreNamed() throws {
        let scratch = Scratch("win")
        defer { scratch.remove() }
        let copy = WindowsCopy(in: scratch)
        write(Data(repeating: 1, count: 100), to: copy.workshopItem("7000000001").appendingPathComponent("scene.pkg"))
        makeVideoItem(at: copy.steamapps.appendingPathComponent("workshop/content/431960/not-an-id"))
        makeVideoItem(at: copy.wallpaperEngine.appendingPathComponent("projects/backup/notes"))
        makeVideoItem(at: copy.steamapps.appendingPathComponent("workshop/downloads/431960/7000000002"))
        write("{}", to: copy.config)
        let scan = try windowsStore(scratch).windowsScan([copy.root])
        #expect(scan.items.isEmpty)
        #expect(scan.notes.contains { $0.code == .noProject && ($0.path ?? "").hasSuffix("7000000001") })
        #expect(scan.notes.filter { $0.code == .notAnID }.count == 2)
        #expect(scan.notes.contains { $0.code == .notRead && ($0.path ?? "").hasSuffix("downloads/431960") })
        #expect(scan.notes.contains { $0.code == .notWallpaperEngine && ($0.path ?? "").hasSuffix("config.json") })
    }

    @Test func theSameFilesTwiceCountOnce() throws {
        let scratch = Scratch("win")
        defer { scratch.remove() }
        let copy = WindowsCopy(in: scratch)
        makeVideoItem(at: copy.workshopItem("8000000001"), title: "Twice")
        makeVideoItem(at: copy.wallpaperEngine.appendingPathComponent("projects/backup/8000000001"), title: "Twice (backup)")
        age(copy.wallpaperEngine.appendingPathComponent("projects/backup/8000000001"), seconds: 3600)
        write(WindowsCopy.crlf(WindowsCopy.fullConfig), to: copy.config)
        // The same config.json copied once more elsewhere in the tree.
        write(WindowsCopy.crlf(WindowsCopy.fullConfig), to: copy.root.appendingPathComponent("again/config.json"))
        let store = try windowsStore(scratch)
        let scan = try store.windowsScan([copy.root, copy.root, copy.steamapps])
        #expect(scan.notes.filter { $0.code == .overlapping }.count == 2)
        #expect(scan.notes.contains { $0.code == .duplicate && ($0.path ?? "").contains("projects/backup/8000000001") })
        #expect(scan.notes.contains { $0.code == .duplicate && ($0.path ?? "").hasSuffix("again/config.json") })
        #expect(scan.items.filter { $0.plan == .copy }.map(\.path) == [PathTools.canonical(copy.workshopItem("8000000001"))])
        let first = try store.windowsImport([copy.root, copy.root])
        #expect(first.copied.map(\.key) == ["8000000001"] && first.copied.first?.title == "Twice")
        let second = try store.windowsImport([copy.root])
        #expect(second.copied.isEmpty && second.wantedList?.added == 0)
        #expect(try store.search(ItemQuery()).filter(\.filesPresent).count == 1)
    }

    @Test func steamFoldersOfThisMacAndTheLibraryAreRefused() throws {
        let scratch = Scratch("win")
        defer { scratch.remove() }
        let steam = FakeSteam(in: scratch)
        makeVideoItem(at: steam.workshopFolder("9000000001"))
        let store = try makeStore(scratch, options: steam.storeOptions(free: 500 * ByteCount.gibibyte))
        let inside = try store.windowsScan([steam.root.appendingPathComponent("steamapps/workshop")])
        #expect(inside.notes.contains { $0.code == .insideSteam } && inside.items.isEmpty)
        // A folder that holds the Steam folder is walked; the Steam folder is left out.
        let holding = try store.windowsScan([scratch.url])
        #expect(holding.items.isEmpty && holding.notes.contains { $0.code == .insideSteam })
        #expect(holding.notes.contains { $0.code == .insideLibrary && $0.path == PathTools.canonical(store.paths.root) })
        #expect(!holding.items.contains { PathTools.isInside($0.path, folder: PathTools.canonical(store.paths.root)) })
        let library = try store.windowsScan([store.paths.root])
        #expect(library.notes.contains { $0.code == .insideLibrary })
    }

    @Test func privateFoldersOfASteamCopyAreNotEntered() throws {
        let scratch = Scratch("win")
        defer { scratch.remove() }
        let steamCopy = scratch.sub("Steam (Windows)")
        makeVideoItem(at: steamCopy.appendingPathComponent("steamapps/workshop/content/431960/9100000001"))
        write("\"subscribedfiles\" { \"appid\" \"431960\" }", to: steamCopy.appendingPathComponent("userdata/12345/ugc/431960_subscriptions.vdf"))
        write("\"users\" { }", to: steamCopy.appendingPathComponent("config/loginusers.vdf"))
        write("{\"general\": {}}", to: steamCopy.appendingPathComponent("config/config.json"))
        let scan = try windowsStore(scratch).windowsScan([steamCopy])
        #expect(scan.items.map(\.reference) == ["workshop:9100000001"])
        #expect(Set(scan.notes.filter { $0.code == .privateFolder }.compactMap { ($0.path as NSString?)?.lastPathComponent }) == ["userdata", "config"])
        #expect(scan.config == nil)
    }

    @Test func severalWindowsUsersAreNamedAndOneCanBeChosen() throws {
        let scratch = Scratch("win")
        defer { scratch.remove() }
        let copy = WindowsCopy(in: scratch)
        write("""
            {"alice": {"general": {"playlists": [{"name": "A", "items": []}]}, "version": 5},
             "bob": {"general": {"playlists": [{"name": "B1", "items": []}, {"name": "B2", "items": []}]}, "version": 5}}
            """, to: copy.config)
        try FileManager.default.createDirectory(at: copy.wallpaperEngine.appendingPathComponent("projects"), withIntermediateDirectories: true)
        let store = try windowsStore(scratch)
        let scan = try store.windowsScan([copy.root])
        #expect(scan.config?.user == "bob" && scan.config?.users == ["alice", "bob"])
        #expect(scan.notes.contains { $0.code == .otherUser && $0.subject == "alice" })
        var options = WindowsTransferOptions()
        options.configUser = "Alice"
        #expect(try store.windowsScan([copy.root], options: options).config?.user == "alice")
    }

    @Test func theCommandPrintsTheScanAsJSON() async throws {
        let scratch = Scratch("win")
        defer { scratch.remove() }
        let copy = WindowsCopy(in: scratch)
        copy.makeFull()
        var environment = LibraryCLI.Environment()
        environment.libraryRoot = scratch.sub("library")
        environment.steamRoot = scratch.sub("no-steam")
        environment.storeOptions.freeSpace = { _ in 500 * ByteCount.gibibyte }
        let scan = await LibraryCLI.run(["windows", "scan", copy.root.path], environment: environment)
        #expect(scan.exitCode == 0)
        let object = try #require(try JSONSerialization.jsonObject(with: Data(scan.output.utf8)) as? [String: Any])
        #expect((object["subscriptions"] as? [String: Any])?["count"] as? Int == 4)
        #expect((object["items"] as? [Any])?.count == 6)
        let imported = await LibraryCLI.run(["windows", "import", copy.root.path], environment: environment)
        #expect(imported.exitCode == 0, "\(imported.output)\(imported.errorOutput)")
        #expect(imported.output.contains("playlist Evening rotation: made"))
        let nothing = await LibraryCLI.run(["windows", "scan", scratch.url.appendingPathComponent("nowhere").path], environment: environment)
        #expect(nothing.exitCode == LibraryCLI.exitNotFound)
    }
}

/// Collects progress reports.
final class ProgressRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [WindowsTransferProgress] = []

    func add(_ step: WindowsTransferProgress) { lock.withLock { recorded.append(step) } }
    var steps: [WindowsTransferProgress] { lock.withLock { recorded } }
    var phases: [WindowsTransferProgress.Phase] { steps.map(\.phase) }
}
