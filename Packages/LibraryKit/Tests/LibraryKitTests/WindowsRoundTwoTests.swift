import Foundation
import Testing
import LibraryCLI
import WEKit
@testable import LibraryKit

// «Перенести с Windows…» since schema 8 (round 2 of 1.0.0): the image filter (wcc_v, wcc_amt),
// the filter state of «Установлено», and the playlists of every mode, entry for entry. The
// shapes are those of `NOTES.md`, "Windows files"; every value here is invented.

/// A `config.json` of Wallpaper Engine with the parts round 2 reads.
func roundTwoConfig(playlists: [String] = [], wproperties: String = "{}", wpresets: String = "{}", browser: String = "{}") -> String {
    """
    {"?installdirectory": "\(WindowsCopy.engine)",
     "demo_user": {"general": {"browser": \(browser), "playlists": [\(playlists.joined(separator: ","))], "wpresets": \(wpresets)},
                   "version": 5, "wproperties": \(wproperties)}}
    """
}

@Suite struct WindowsRoundTwoTests {
    static func item(_ id: String) -> String { "\"\(WindowsCopy.workshop)/\(id)/clip.mp4\"" }
    static func scene(_ id: String) -> String { "\(WindowsCopy.workshop)/\(id)/scene.pkg" }

    @Test func theImageFilterAndItsStrengthAreCarried() throws {
        let scratch = Scratch("win2")
        defer { scratch.remove() }
        let copy = WindowsCopy(in: scratch)
        for id in ["1000000051", "1000000052", "1000000053", "1000000054"] { copy.makePropertyScene(at: copy.workshopItem(id), title: "Scene \(id)") }
        write(roundTwoConfig(wproperties: """
            {"\(Self.scene("1000000051"))": {"Monitor0": {"wcc_v": "lutx32_dusk", "wcc_amt": 35, "alignment": 0, "alignmentposition": 20, "audioprocessing": false}},
             "\(Self.scene("1000000052"))": {"Monitor0": {"wcc_v": "../../x", "wcc_amt": 150, "alignmentposition": -3, "alignmentz": 0, "audioprocessing": "perhaps"}},
             "\(Self.scene("1000000053"))": {"Monitor0": {"wcc_v": "", "wcc_amt": "12.5", "alignment": 1, "rate": 150}},
             "\(Self.scene("1000000054"))": {"Monitor0": {"alignment": 4, "alignmentx": 30, "alignmenty": 70, "alignmentz": 140}}}
            """), to: copy.config)
        let store = try windowsStore(scratch)
        let result = try store.windowsImport([copy.root])

        // wcc_v and wcc_amt become filter and filterStrength; the position and the sound switch come with them.
        #expect(try store.settings(key: "1000000051").options == PlaybackOptions(scaling: "fill", filter: "lutx32_dusk", filterStrength: 35, audio: false, position: 20))
        #expect(!result.skipped.contains { ($0.subject ?? "").hasPrefix("1000000051.") })
        // Values that are not a filter name, a strength or a place are named, never stored.
        #expect(!result.settingsSaved.contains("1000000052"))
        for key in ["wcc_v", "wcc_amt", "alignmentposition", "alignmentz", "audioprocessing"] {
            #expect(result.skipped.contains { $0.code == .valueRefused && $0.subject == "1000000052.\(key)" }, "\(key)")
        }
        // «Нет» is a choice too; a strength written as text is a number.
        #expect(try store.settings(key: "1000000053").options == PlaybackOptions(rate: 1.5, filter: "", filterStrength: 12.5))
        // Alignment 1 and 4 stay named, not carried; the numbers that go with 4 are kept for the day it is.
        #expect(result.skipped.contains { $0.code == .unsupported && $0.subject == "1000000053.alignment" && $0.text.contains("named, not carried") })
        #expect(result.skipped.contains { $0.code == .unsupported && $0.subject == "1000000054.alignment" && $0.text.contains("named, not carried") })
        #expect(try store.settings(key: "1000000054").options == PlaybackOptions(panX: 30, panY: 70, zoom: 140))
        #expect(Set(result.settingsSaved) == ["1000000051", "1000000053", "1000000054"])
    }

    @Test func everyModeOfAWindowsPlaylistHasItsCounterpart() throws {
        let scratch = Scratch("win2")
        defer { scratch.remove() }
        let copy = WindowsCopy(in: scratch)
        let ids = (61...69).map { "10000000\($0)" }
        for id in ids { makeVideoItem(at: copy.workshopItem(id), title: "Item \(id)") }
        copy.makePropertyScene(at: copy.workshopItem("1000000070"), title: "Props")
        func withPreset(_ id: String, _ preset: String) -> String { "{\"file\": \"\(WindowsCopy.workshop)/\(id)/scene.pkg\", \"preset\": \"\(preset)\"}" }
        write(roundTwoConfig(playlists: [
            windowsPlaylist("At login", items: [Self.item(ids[0]), Self.item(ids[1])],
                            settings: "{\"mode\": \"logon\", \"order\": \"random\", \"delay\": 60, \"beginfirst\": true, \"playintro\": true, \"transition\": \"0\", \"transitiontime\": 1500}"),
            windowsPlaylist("Week", items: [Self.item(ids[0]), Self.item(ids[1]), Self.item(ids[0])],
                            settings: "{\"mode\": \"dayofweek\", \"order\": \"sorted\", \"delay\": 0, \"transition\": \"none\"}"),
            windowsPlaylist("Long week", items: ids.map(Self.item), settings: "{\"mode\": \"dayofweek\"}"),
            windowsPlaylist("Never", items: [Self.item(ids[2])], settings: "{\"mode\": \"never\", \"delay\": 45}"),
            windowsPlaylist("Video timer", items: [Self.item(ids[3]), Self.item(ids[4])],
                            settings: "{\"mode\": \"timer\", \"delay\": 90, \"order\": \"sorted\", \"videosequence\": true, \"updateonpause\": true, \"transition\": \"7\"}"),
            windowsPlaylist("Odd", items: [Self.item(ids[5])], settings: "{\"mode\": \"lunar\"}"),
            windowsPlaylist("With presets", items: [withPreset("1000000070", "Blue"), withPreset("1000000070", "Missing"), Self.item(ids[6])]),
        ], wpresets: "{\"\(Self.scene("1000000070"))\": {\"presets\": [{\"name\": \"Blue\", \"properties\": {\"skycolor\": \"0 0 1\"}}]}}"), to: copy.config)
        let store = try windowsStore(scratch)
        let result = try store.windowsImport([copy.root])

        // «При входе в систему» with its two switches.
        let login = try store.requirePlaylist(name: "At login").settings
        #expect(login == PlaylistSettings(order: .shuffle, mode: .logon, intervalSeconds: 3600, transition: .fade, transitionSeconds: 1.5, beginFirst: true, intro: true))
        // «День недели»: the entries in their order with the repeat; a delay of 0 plays no part.
        let week = try store.requirePlaylist(name: "Week")
        #expect(week.settings.mode == .weekday && week.settings.order == .sequence && week.settings.transition == .none && week.settings.intervalSeconds == 3600)
        #expect(try store.keys(inPlaylist: "Week") == [ids[0], ids[1], ids[0]])
        #expect(PlaylistSettings.weekdaySpans(count: week.itemCount).map { $0.count } == [2, 2, 3])
        // More than seven: the first seven, the rest named.
        #expect(try store.keys(inPlaylist: "Long week") == Array(ids.prefix(7)))
        #expect(result.skipped.contains { $0.code == .unsupported && $0.subject == "Long week" && $0.text.contains("the other 2") })
        #expect(result.playlists.first { $0.name == "Long week" }?.leftOut == 2)
        // «Никогда» keeps its delay for the day the timer is switched on.
        let never = try store.requirePlaylist(name: "Never").settings
        #expect(never.mode == .manual && never.intervalSeconds == 2700)
        // «Смена обоев по окончании видео» and «Разрешить смену обоев во время паузы».
        let video = try store.requirePlaylist(name: "Video timer").settings
        #expect(video == PlaylistSettings(order: .sequence, mode: .timer, intervalSeconds: 5400, transition: .fade, transitionSeconds: 1, changeOnVideoEnd: true, changeWhilePaused: true))
        #expect(result.skipped.contains { $0.code == .approximated && $0.subject == "Video timer" && $0.text.contains("becomes a fade") })
        // A mode nobody knows is a timer, and says so.
        #expect(try store.requirePlaylist(name: "Odd").settings.mode == .timer)
        #expect(result.skipped.contains { $0.code == .approximated && $0.subject == "Odd" && $0.text.contains("lunar") })
        // Nothing else was approximated.
        #expect(Set(result.skipped.filter { $0.code == .approximated }.compactMap(\.subject)) == ["Video timer", "Odd", "With presets"])

        // The preset an entry plays with: kept by name; one the library does not have is named.
        let entries = try store.entries(of: .saved("With presets"))
        #expect(entries.map(\.itemKey) == ["1000000070", "1000000070", ids[6]] && entries.map(\.presetName) == ["Blue", "Missing", nil])
        #expect(try store.preset(itemKey: "1000000070", name: "Blue") != nil)
        let missing = result.skipped.filter { $0.code == .approximated && $0.subject == "With presets" }
        #expect(missing.count == 1 && missing[0].text.contains("entry 2") && missing[0].text.contains("Missing"))

        // Running it again adds nothing and changes nothing.
        let again = try store.windowsImport([copy.root])
        #expect(again.playlists.allSatisfy { !$0.created && $0.added == 0 })
        #expect(try store.keys(inPlaylist: "Week") == [ids[0], ids[1], ids[0]] && store.entries(of: .saved("With presets")).map(\.presetName) == ["Blue", "Missing", nil])
        // An existing playlist gets each wallpaper it lacks once: the repeat is named.
        #expect(again.skipped.contains { $0.code == .duplicate && $0.subject == "Week" })
        #expect(try store.requirePlaylist(name: "At login").settings == login)
    }

    @Test func theSettingsOfAPlaylistAreReadFromWallpaperEnginesWords() {
        func settings(_ json: String) -> (settings: PlaylistSettings, notes: [String]) {
            LibraryStore.playlistSettings(WEPlaylist(name: "P", items: [], settings: (try? JSONValue.parse(json)) ?? .null))
        }
        // No settings at all: Wallpaper Engine's own defaults for what is missing (a timer of 60 minutes, random).
        let none = settings("null")
        #expect(none.settings.mode == .timer && none.settings.intervalSeconds == 3600 && none.settings.order == .shuffle && none.settings.transition == .none)
        for (word, mode) in [("timer", PlaylistSettings.Mode.timer), ("never", .manual), ("logon", .logon), ("daytime", .daytime), ("dayofweek", .weekday), ("DAYTIME", .daytime)] {
            #expect(settings("{\"mode\": \"\(word)\"}").settings.mode == mode, "\(word)")
            #expect(settings("{\"mode\": \"\(word)\"}").notes.isEmpty, "\(word)")
        }
        // The four switches, also in the loose spellings of real files.
        let switches = settings("{\"beginfirst\": 1, \"playintro\": \"true\", \"videosequence\": true, \"updateonpause\": \"1\"}").settings
        #expect(switches.beginFirst && switches.intro && switches.changeOnVideoEnd && switches.changeWhilePaused)
        let off = settings("{\"beginfirst\": false, \"playintro\": 0, \"videosequence\": \"no\", \"updateonpause\": null}").settings
        #expect(!off.beginFirst && !off.intro && !off.changeOnVideoEnd && !off.changeWhilePaused)
        // A delay outside what the timer takes is held and named in a timer, and left at the default elsewhere.
        #expect(settings("{\"mode\": \"timer\", \"delay\": 100000}").settings.intervalSeconds == 86_400)
        #expect(!settings("{\"mode\": \"timer\", \"delay\": 100000}").notes.isEmpty)
        #expect(settings("{\"mode\": \"daytime\", \"delay\": 100000}").settings.intervalSeconds == 3600)
        #expect(settings("{\"mode\": \"daytime\", \"delay\": 100000}").notes.isEmpty)
        #expect(settings("{\"mode\": \"timer\", \"delay\": 0}").settings.mode == .manual)
    }

    @Test func theFilterStateOfInstalledIsCarriedOnce() throws {
        let scratch = Scratch("win2")
        defer { scratch.remove() }
        let copy = WindowsCopy(in: scratch)
        makeVideoItem(at: copy.workshopItem("1000000081"), title: "One")
        let browser = """
            {"folders": [], "lastselectedmonitor": "Monitor0", "resultsperpage": 200, "viewiconsize": "large",
             "filterinfo": {
               "installed": {"categorytags": {"Preset": true, "Wallpaper": true}, "descending": true, "ratingtags": {"Everyone": true, "Mature": false, "Questionable": true},
                             "resolutiontags": {"1920 x 1080": true, "Other resolution": false}, "sort": "filesize", "sourcetags": {"Local": true, "Official": false, "Workshop": true},
                             "tags": {"Anime": false, "Music": true}, "type": "", "typetags": {"Application": false, "Scene": true, "Video": true, "Web": true},
                             "utilitytags": {"Approved": 1}},
               "workshop": {"sort": "top_rated", "ratingtags": {"Everyone": true, "Mature": true, "Questionable": true}, "filterTitle": true}}}
            """
        write(roundTwoConfig(browser: browser), to: copy.config)
        let store = try windowsStore(scratch)
        let scan = try store.windowsScan([copy.root])
        #expect(scan.config?.hasInstalledFilter == true && scan.config?.tileSize == "large" && scan.config?.resultsPerPage == 200)
        #expect(try store.installedFilter() == InstalledFilter())

        let result = try store.windowsImport([copy.root])
        #expect(result.browserCarried == ["filter", "tile-size", "page-size"])
        var expected = InstalledFilter()
        expected.sort = .filesize
        expected.descending = true
        expected.ratingtags["Mature"] = false
        expected.resolutiontags["Other resolution"] = false
        expected.sourcetags["Official"] = false
        expected.tags["Anime"] = false
        expected.typetags["Application"] = false
        // «Показать только» is forgotten at every start of Wallpaper Engine, so it is not carried.
        #expect(try store.installedFilter() == expected && store.tileSize() == .large && store.resultsPerPage() == 200)
        // The Workshop tab's state stays what it was here (its age question is asked here).
        #expect(try store.workshopFilterInfo() == WorkshopFilterDefaults.json)

        // He changes it here; a later transfer leaves it alone, also when he goes back to the defaults.
        var own = expected
        own.sort = .name
        own.tags["Anime"] = true
        try store.setInstalledFilter(own)
        try store.setTileSize(.small)
        #expect(try store.windowsImport([copy.root]).browserCarried.isEmpty)
        #expect(try store.installedFilter() == own && store.tileSize() == .small && store.resultsPerPage() == 200)
        try store.setInstalledFilter(InstalledFilter())
        try store.setTileSize(.medium)
        try store.setResultsPerPage(100)
        let later = try store.windowsImport([copy.root])
        #expect(later.browserCarried.isEmpty && !later.skipped.contains { $0.code == .keptExisting })
        #expect(try store.installedFilter() == InstalledFilter() && store.tileSize() == .medium && store.resultsPerPage() == 100)
    }

    @Test func whatHeSetHereBeforeTheFirstTransferIsKeptAndNamed() throws {
        let scratch = Scratch("win2")
        defer { scratch.remove() }
        let copy = WindowsCopy(in: scratch)
        makeVideoItem(at: copy.workshopItem("1000000082"), title: "One")
        write(roundTwoConfig(browser: "{\"resultsperpage\": 50, \"viewiconsize\": \"small\", \"filterinfo\": {\"installed\": {\"sort\": \"rating\", \"tags\": {\"Anime\": false}}}}"), to: copy.config)
        let store = try windowsStore(scratch)
        var own = InstalledFilter()
        own.sort = .updatedate
        try store.setInstalledFilter(own)
        try store.setTileSize(.large)
        try store.setResultsPerPage(200)
        let result = try store.windowsImport([copy.root])
        #expect(result.browserCarried.isEmpty)
        #expect(try store.installedFilter() == own && store.tileSize() == .large && store.resultsPerPage() == 200)
        for subject in ["filterinfo.installed", "viewiconsize", "resultsperpage"] {
            #expect(result.skipped.contains { $0.code == .keptExisting && $0.subject == subject }, "\(subject)")
        }
        // Named once, not at every run.
        #expect(try !store.windowsImport([copy.root]).skipped.contains { $0.code == .keptExisting && $0.subject == "viewiconsize" })
    }

    @Test func valuesOfTheWindowThatAreNotOnesItOffersAreNotCarried() throws {
        func config(_ browser: String) throws -> WEConfig {
            try WEConfig.read(JSONValue.parse(roundTwoConfig(browser: browser)), path: "/x/config.json", preferredUser: nil)
        }
        let odd = try config("{\"resultsperpage\": 75, \"viewiconsize\": \"gigantic\", \"filterinfo\": {\"installed\": [1, 2]}}")
        #expect(odd.installedFilter == nil && odd.tileSize == nil && odd.resultsPerPage == nil)
        let text = try config("{\"resultsperpage\": \"100\", \"viewiconsize\": \"SMALL\", \"filterinfo\": {\"installed\": {\"sort\": \"name\"}}}")
        #expect(text.installedFilter?.count == 1 && text.tileSize == .small && text.resultsPerPage == 100)
        let none = try config("{}")
        #expect(none.installedFilter == nil && none.tileSize == nil && none.resultsPerPage == nil)
        #expect(try config("{\"filterinfo\": {\"installed\": {}}}").installedFilter == nil)
        // The preset of a playlist item, and the day marker, in the two shapes of an item.
        let playlist = try #require(WEConfig.playlist(try JSONValue.parse("""
            {"name": "P", "items": ["a/1/x.mp4", {"file": "a/2/x.mp4", "preset": "Night", "daytimeend": 0.5}, {"file": "a/3/x.mp4", "preset": ""}, {"preset": "no file"}, 7]}
            """), fallbackName: "F"))
        #expect(playlist.items.map(\.file) == ["a/1/x.mp4", "a/2/x.mp4", "a/3/x.mp4"] && playlist.items.map(\.preset) == [nil, "Night", nil] && playlist.items.map(\.dayEnd) == [nil, 0.5, nil])
    }
}

@Suite struct RoundTwoCommandTests {
    func harnessWithRows(_ keys: [String]) throws -> Harness {
        let harness = Harness()
        try addRows(try LibraryStore(root: harness.environment.libraryRoot, options: harness.environment.storeOptions), keys)
        return harness
    }

    @Test func playlistsListShowSaveAndDeleteInJSON() async throws {
        let harness = try harnessWithRows(["501", "502", "503"])
        defer { harness.scratch.remove() }
        let display = "37D8832A-2D66-02CA-B9F7-8F30A301B230"
        #expect(array(try await harness.json("playlists", "list")).isEmpty)
        #expect(array(try await harness.json("playlists", "list", "--displays")).isEmpty)

        // save <name> <keys>: a new saved playlist starts with Wallpaper Engine's defaults; keys may repeat.
        let made = dictionary(try await harness.json("playlists", "save", "Вечер", "501", "502", "501", "--mode", "daytime", "--day-ends", "06:00,0.75", "--change-while-paused", "on"))
        #expect(made["replaced"] as? Bool == false && (made["overLimit"] as? [String])?.isEmpty == true)
        let playlist = dictionary(made["playlist"])
        #expect(playlist["name"] as? String == "Вечер" && playlist["kind"] as? String == "saved" && playlist["itemCount"] as? Int == 3 && playlist["displayUUID"] == nil)
        let settings = dictionary(playlist["settings"])
        #expect(settings["mode"] as? String == "daytime" && settings["order"] as? String == "shuffle" && settings["intervalSeconds"] as? Int == 3600)
        #expect(settings["transitionSeconds"] as? Double == 1.5 && settings["changeWhilePaused"] as? Bool == true && settings["beginFirst"] as? Bool == false)
        #expect(settings["intro"] as? Bool == false && settings["changeOnVideoEnd"] as? Bool == false)
        let entries = array(made["entries"])
        #expect(entries.map { $0["itemKey"] as? String } == ["501", "502", "501"] && entries.map { $0["position"] as? Int } == [1, 2, 3])
        #expect(entries.map { $0["dayEnd"] as? Double } == [0.25, 0.75, nil] && entries.allSatisfy { $0["entryID"] is Int && $0["filesPresent"] as? Bool == true })

        // show: the playlist, its entries and its items.
        let shown = dictionary(try await harness.json("playlists", "show", "вечер"))
        #expect(Set(shown.keys) == ["playlist", "entries", "items"] && array(shown["items"]).map { $0["key"] as? String } == ["501", "502", "501"])
        #expect(array(shown["entries"]).map { $0["entryID"] as? Int } == entries.map { $0["entryID"] as? Int })
        #expect(await harness.run("playlists", "show", "Вечер").output.contains("[until 06:00]"))
        // list: an array of playlists.
        #expect(array(try await harness.json("playlists", "list")).map { $0["name"] as? String } == ["Вечер"])

        // save again: settings alone, then new entries; it says that the playlist was there.
        let changed = dictionary(try await harness.json("playlists", "save", "ВЕЧЕР", "--mode", "weekday", "--order", "sequence"))
        #expect(changed["replaced"] as? Bool == true && dictionary(dictionary(changed["playlist"])["settings"])["mode"] as? String == "weekday")
        #expect(array(changed["entries"]).count == 3 && array(changed["entries"]).allSatisfy { $0["dayEnd"] == nil })
        let replaced = dictionary(try await harness.json("playlists", "save", "Вечер", "503", "--mode", "logon", "--begin-first", "on", "--intro", "on"))
        #expect(array(replaced["entries"]).map { $0["itemKey"] as? String } == ["503"])
        #expect(dictionary(dictionary(replaced["playlist"])["settings"])["intro"] as? Bool == true)

        // The playlist of a display: save --display, load, save --from-display, list --displays, show --display.
        let strip = dictionary(try await harness.json("playlists", "save", "--display", display, "502", "501", "--mode", "timer", "--interval", "600", "--change-on-video-end", "on"))
        #expect(dictionary(strip["playlist"])["kind"] as? String == "display" && dictionary(strip["playlist"])["displayUUID"] as? String == display)
        #expect(array(strip["entries"]).map { $0["itemKey"] as? String } == ["502", "501"])
        let saved = dictionary(try await harness.json("playlists", "save", "Из дисплея", "--from-display", display))
        #expect(saved["replaced"] as? Bool == false && dictionary(saved["playlist"])["name"] as? String == "Из дисплея" && array(saved["entries"]).count == 2)
        #expect(array(try await harness.json("playlists", "list", "--displays")).map { $0["name"] as? String } == ["Из дисплея"])
        let loaded = dictionary(try await harness.json("playlists", "load", "Вечер", "--display", display))
        #expect(loaded["display"] as? String == display && array(loaded["entries"]).map { $0["itemKey"] as? String } == ["503"])
        #expect(dictionary(dictionary(dictionary(try await harness.json("playlists", "show", "--display", display))["playlist"])["settings"])["mode"] as? String == "logon")

        // delete: a saved one by name, a display's by --display.
        #expect(dictionary(try await harness.json("playlists", "delete", "Из дисплея"))["deleted"] as? String == "Из дисплея")
        #expect(dictionary(try await harness.json("playlists", "delete", "--display", display))["deletedDisplay"] as? String == display)
        #expect(array(try await harness.json("playlists", "list", "--displays")).isEmpty)
        #expect(array(try await harness.json("playlists", "list")).map { $0["name"] as? String } == ["Вечер"])
        #expect(await harness.run("playlists", "delete", "--display", display).exitCode == LibraryCLI.exitNotFound)
        #expect(await harness.run("playlists", "delete", "Нет").exitCode == LibraryCLI.exitNotFound)
        #expect(await harness.run("playlists", "show", "--display", display).exitCode == LibraryCLI.exitNotFound)
        #expect(await harness.run("playlists", "save", "X", "999").exitCode == LibraryCLI.exitNotFound)
        #expect(array(try await harness.json("playlists", "list")).count == 1)
        // add --repeat makes a second entry.
        #expect(await harness.run("playlists", "add", "Вечер", "503", "--repeat").output == "1 item added to Вечер\n")
        #expect(await harness.run("playlists", "add", "Вечер", "503").output == "0 items added to Вечер\n")

        for arguments in [["playlists", "save"], ["playlists", "save", "X", "--from-display", display, "501"], ["playlists", "save", "X", "--from-display", display, "--mode", "timer"],
                          ["playlists", "save", "X", "--mode", "hourly"], ["playlists", "save", "X", "--day-ends", "0.5"], ["playlists", "save", "X", "501", "--day-ends", "1.5"],
                          ["playlists", "save", "X", "501", "--day-ends", "0.2,0.4"], ["playlists", "save", "--display", "not a display", "501"],
                          ["playlists", "show"], ["playlists", "show", "A", "B"], ["playlists", "show", "A", "--display", display], ["playlists", "load", "Вечер"],
                          ["playlists", "delete"], ["playlists", "save", "X", "--begin-first", "maybe"]] {
            let result = await harness.run(arguments)
            #expect(result.exitCode == LibraryCLI.exitUsage, "\(arguments)")
        }
        #expect(await harness.run("help").output.contains("playlists save <name> --from-display <uuid>"))
    }

    @Test func filtersGetAndSetInJSON() async throws {
        let harness = try harnessWithRows((1...120).map { String(format: "7%03d", $0) })
        defer { harness.scratch.remove() }
        let fresh = dictionary(try await harness.json("filters", "get"))
        #expect(Set(fresh.keys) == ["installed", "viewiconsize", "resultsperpage", "filtering"])
        #expect(fresh["viewiconsize"] as? String == "medium" && fresh["resultsperpage"] as? Int == 100 && fresh["filtering"] as? Bool == false)
        // The state is Wallpaper Engine's object.
        let installed = dictionary(fresh["installed"])
        #expect(Set(installed.keys) == ["categorytags", "descending", "ratingtags", "resolutiontags", "sort", "sourcetags", "tags", "type", "typetags", "utilitytags"])
        #expect(installed["sort"] as? String == "name" && installed["descending"] as? Bool == false && dictionary(installed["tags"]).count == 25)
        #expect(dictionary(installed["resolutiontags"]).count == 25 && dictionary(installed["utilitytags"]).isEmpty)
        #expect(dictionary(try await harness.json("filters")) as NSDictionary == fresh as NSDictionary)

        let changed = dictionary(try await harness.json("filters", "set", "--sort", "filesize", "--descending", "on", "--off", "tags:anime", "--off", "ratingtags:Mature",
                                                         "--off", "presencetags:Missing", "--only", "approved", "--view", "large", "--per-page", "50"))
        let state = dictionary(changed["installed"])
        #expect(state["sort"] as? String == "filesize" && state["descending"] as? Bool == true && dictionary(state["tags"])["Anime"] as? Bool == false)
        #expect(dictionary(state["ratingtags"])["Mature"] as? Bool == false && dictionary(state["utilitytags"])["Approved"] as? Int == 1)
        #expect(dictionary(state["presencetags"])["Missing"] as? Bool == false)
        #expect(changed["viewiconsize"] as? String == "large" && changed["resultsperpage"] as? Int == 50 && changed["filtering"] as? Bool == true)
        #expect(dictionary(try await harness.json("filters", "get")) as NSDictionary == changed as NSDictionary)
        #expect(await harness.run("filters", "get").output.contains("tags: off Anime"))

        // One page as the stored state shows it: 50 a page, nothing hidden among these rows.
        let page = dictionary(try await harness.json("filters", "set", "--not-only", "Approved"))
        #expect(dictionary(dictionary(page["installed"])["utilitytags"]).isEmpty)
        let third = dictionary(try await harness.json("filters", "page", "--page", "3"))
        #expect(third["filteredCount"] as? Int == 120 && third["totalCount"] as? Int == 120 && third["pageCount"] as? Int == 3 && third["page"] as? Int == 3)
        #expect((third["keys"] as? [String])?.count == 20 && third["perPage"] as? Int == 50 && third["filtering"] as? Bool == true)
        #expect(dictionary(try await harness.json("filters", "page", "--search", "7042"))["keys"] as? [String] == ["7042"])

        // A whole state in Wallpaper Engine's shape, and a reset that keeps the order.
        let whole = dictionary(try await harness.json("filters", "set", "--state", "{\"sort\":\"rating\",\"typetags\":{\"Web\":false}}"))
        #expect(dictionary(whole["installed"])["sort"] as? String == "rating" && dictionary(dictionary(whole["installed"])["typetags"])["Web"] as? Bool == false)
        #expect(dictionary(dictionary(whole["installed"])["tags"])["Anime"] as? Bool == true)
        let reset = dictionary(try await harness.json("filters", "set", "--reset"))
        #expect(reset["filtering"] as? Bool == false && dictionary(reset["installed"])["sort"] as? String == "rating" && reset["viewiconsize"] as? String == "large")

        for arguments in [["filters", "set", "--sort", "newest"], ["filters", "set", "--off", "Anime"], ["filters", "set", "--off", "tags:Nonsense"],
                          ["filters", "set", "--off", "moods:Anime"], ["filters", "set", "--view", "huge"], ["filters", "set", "--per-page", "75"],
                          ["filters", "set", "--state", "[1]"], ["filters", "set", "--state", "{broken"], ["filters", "set", "--only", "Shiny"],
                          ["filters", "get", "--sort", "name"], ["filters", "dance"], ["filters", "get", "extra"], ["filters", "page", "--page", "0"]] {
            let result = await harness.run(arguments)
            #expect(result.exitCode == LibraryCLI.exitUsage, "\(arguments)")
        }
        // A refused change changes nothing.
        #expect(dictionary(try await harness.json("filters", "get")) as NSDictionary == reset as NSDictionary)
        #expect(await harness.run("help").output.contains("filters set"))
    }
}
