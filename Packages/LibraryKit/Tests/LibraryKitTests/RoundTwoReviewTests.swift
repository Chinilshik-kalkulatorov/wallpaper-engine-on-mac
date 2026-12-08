import Foundation
import Testing
import LibraryCLI
import WEKit
@testable import LibraryKit

// The review of round 2 (2026-12-02) and what it changed: one test per finding, each of which
// fails on the code of before the fix. Every id, name and value here is invented.

/// A `config.json` with playlists and the selection of the monitors.
func reviewConfig(playlists: [String] = [], selected: String = "{}") -> String {
    """
    {"?installdirectory": "\(WindowsCopy.engine)",
     "demo_user": {"general": {"playlists": [\(playlists.joined(separator: ","))],
                               "wallpaperconfig": {"layout": 0, "selectedwallpapers": \(selected)}},
                   "version": 5, "wproperties": {}}}
    """
}

/// An item of a playlist of Wallpaper Engine with its day marker.
func dayItem(_ id: String, until end: Double? = nil) -> String {
    let file = "\(WindowsCopy.workshop)/\(id)/clip.mp4"
    guard let end else { return "\"\(file)\"" }
    return "{\"file\": \"\(file)\", \"daytimeend\": \(end)}"
}

@Suite struct RoundTwoReviewFilterTests {
    @Test func theStrictestRatingNamedCounts() {
        #expect(InstalledFacts.strictestRating([]) == nil && InstalledFacts.strictestRating([nil, "Anime", ""]) == nil)
        #expect(InstalledFacts.strictestRating(["Everyone"]) == "Everyone" && InstalledFacts.strictestRating(["everyone", "MATURE", "Questionable"]) == "Mature")
        #expect(InstalledFacts.strictestRating(["Questionable", nil, "Everyone"]) == "Questionable" && InstalledFacts.strictestRating([" mature "]) == "Mature")
        // The Workshop names the rating as a tag: a wallpaper whose own file says Everyone is hidden with the others.
        let tagged = InstalledFacts(key: "a", origin: .workshop, rating: "Everyone", tags: ["Anime", "Mature"])
        let mild = InstalledFacts(key: "b", origin: .workshop, rating: "Everyone", tags: ["Anime", "Everyone"])
        let questionable = InstalledFacts(key: "c", origin: .local, rating: nil, tags: ["questionable"])
        #expect(tagged.ratingTag == "Mature" && mild.ratingTag == "Everyone" && questionable.ratingTag == "Questionable")
        var filter = InstalledFilter()
        filter.ratingtags["Mature"] = false
        filter.ratingtags["Questionable"] = false
        #expect(!filter.accepts(tagged) && filter.accepts(mild) && !filter.accepts(questionable))
        // A row without any rating stays what it was: none for the Workshop, Everyone for the rest.
        #expect(InstalledFacts(key: "d", origin: .workshop, tags: ["Anime"]).ratingTag == nil && InstalledFacts(key: "e", origin: .stock).ratingTag == "Everyone")
    }

    @Test func aWallpaperTheWorkshopTagsMatureIsHiddenAlthoughItsOwnFileSaysEveryone() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try makeStore(scratch)
        try store.locked {
            for (key, rating) in [("3100000001", "Everyone"), ("3100000002", "Everyone"), ("3100000003", "Everyone"), ("3100000004", "Mature"), ("3100000005", "Everyone")] {
                try store.database.run("""
                    INSERT INTO items(key, origin, workshop_id, kind, title, tags, content_rating, files_present, added_at, updated_at)
                    VALUES(?, 'workshop', ?, 'scene', ?, '["Anime"]', ?, 1, 1, 1)
                    """, [.text(key), .text(key), .text("Item \(key)"), .text(rating)])
            }
        }
        func record(_ id: String, result: Int = 1, _ tags: [String]) -> WorkshopFileDetails {
            var details = WorkshopFileDetails(workshopID: id, result: result, fetchedAt: 1)
            details.tags = tags
            details.contentRating = WorkshopFileDetails.contentRating(fromTags: tags)
            return details
        }
        // 1: the Workshop agrees. 2: it says Mature. 3: it says Questionable. 4: its own file is the stricter one.
        try store.saveMetadata([record("3100000001", ["Scene", "Everyone"]), record("3100000002", ["Scene", "Mature"]),
                                record("3100000003", ["Scene", "Questionable"]), record("3100000004", ["Scene", "Everyone"])])
        // 5: tagged Mature while it was in the Workshop, gone from it since: the record keeps its tags.
        try store.saveMetadata([record("3100000005", ["Scene", "Mature"])])
        try store.saveMetadata([WorkshopFileDetails(workshopID: "3100000005", result: 9, fetchedAt: 2)])

        let facts = Dictionary(uniqueKeysWithValues: try store.installedFacts().map { ($0.key, $0) })
        #expect(facts["3100000001"]?.ratingTag == "Everyone" && facts["3100000002"]?.ratingTag == "Mature" && facts["3100000003"]?.ratingTag == "Questionable")
        #expect(facts["3100000004"]?.ratingTag == "Mature" && facts["3100000005"]?.ratingTag == "Mature")
        #expect(facts["3100000002"]?.rating == "Mature")

        var filter = InstalledFilter()
        filter.ratingtags["Mature"] = false
        filter.ratingtags["Questionable"] = false
        let shown = try store.installedListing(InstalledQuery(filter: filter))
        #expect(shown.items.map(\.key) == ["3100000001"] && shown.filteredCount == 1 && shown.totalCount == 5)
        filter.ratingtags["Questionable"] = true
        #expect(try store.installedListing(InstalledQuery(filter: filter)).items.map(\.key) == ["3100000001", "3100000003"])
        // The other way round: with Everyone off the tagged ones stay.
        var adult = InstalledFilter()
        adult.ratingtags["Everyone"] = false
        #expect(Set(try store.installedListing(InstalledQuery(filter: adult)).items.map(\.key)) == ["3100000002", "3100000003", "3100000004", "3100000005"])
    }
}

@Suite struct RoundTwoReviewTransferTests {
    @Test func aMonitorsOwnVersionOfASavedPlaylistIsCarriedUnderItsOwnName() throws {
        let scratch = Scratch("win-review")
        defer { scratch.remove() }
        let copy = WindowsCopy(in: scratch)
        let ids = (101...105).map { "1000000\($0)" }
        for id in ids { makeVideoItem(at: copy.workshopItem(id), title: "Item \(id)") }
        let day = "{\"mode\": \"daytime\", \"order\": \"sorted\", \"delay\": 60}"
        let saved = windowsPlaylist("DayExact", items: [dayItem(ids[0], until: 0.25), dayItem(ids[1], until: 0.5), dayItem(ids[2])], settings: day)
        // Monitor0 holds «DayExact» changed after it was loaded and not saved; Monitor1 holds it as it was saved.
        let changed = windowsPlaylist("DayExact", items: [dayItem(ids[3], until: 0.4), dayItem(ids[4])], settings: day)
        write(reviewConfig(playlists: [saved], selected: """
            {"Monitor0": {"file": "\(WindowsCopy.workshop)/\(ids[3])/clip.mp4", "playlist": \(changed)},
             "Monitor1": {"file": "\(WindowsCopy.workshop)/\(ids[0])/clip.mp4", "playlist": \(saved)}}
            """), to: copy.config)
        let store = try windowsStore(scratch)

        // The scan says it before anything is done.
        let scan = try store.windowsScan([copy.root])
        #expect(scan.playlists.map(\.name) == ["DayExact", "DayExact (Monitor0)"] && scan.playlists.map(\.fromMonitor) == [false, true])
        #expect(scan.playlists.map(\.itemCount) == [3, 2])
        #expect(scan.selection.entries.map(\.playlist) == ["DayExact (Monitor0)", "DayExact"])
        let announced = scan.notes.filter { $0.code == .approximated && $0.subject == "DayExact (Monitor0)" }
        #expect(announced.count == 1 && announced.first?.text.contains("Monitor0 showed its own version of the playlist DayExact") == true)

        let result = try store.windowsImport([copy.root])
        #expect(result.playlists.map(\.name) == ["DayExact", "DayExact (Monitor0)"] && result.playlists.allSatisfy(\.created))
        #expect(result.skipped.contains { $0.code == .approximated && $0.subject == "DayExact (Monitor0)" })
        // Both lists, each with its own entries and day times.
        let own = try store.entries(of: .saved("DayExact (Monitor0)"))
        #expect(own.map(\.itemKey) == [ids[3], ids[4]] && own.map(\.dayEnd) == [0.4, nil])
        let kept = try store.entries(of: .saved("DayExact"))
        #expect(kept.map(\.itemKey) == [ids[0], ids[1], ids[2]] && kept.map(\.dayEnd) == [0.25, 0.5, nil])
        #expect(try store.requirePlaylist(name: "DayExact (Monitor0)").settings.mode == .daytime)
        // «Поставить, как было на Windows» plays what each monitor showed.
        #expect(result.selection.map(\.monitor) == ["Monitor0", "Monitor1"])
        #expect(result.selection.map(\.playlist) == ["DayExact (Monitor0)", "DayExact"] && result.selection.allSatisfy(\.available))

        // Again: nothing is made twice.
        let again = try store.windowsImport([copy.root])
        #expect(again.playlists.allSatisfy { !$0.created && $0.added == 0 } && again.selection.map(\.playlist) == ["DayExact (Monitor0)", "DayExact"])
        #expect(try store.playlists().map(\.name).sorted() == ["DayExact", "DayExact (Monitor0)"])
    }

    @Test func theListOfCarriedPlaylistsNamesEveryOneOnce() throws {
        func config(_ playlists: [String], _ selected: String = "{}") throws -> WEConfig {
            try WEConfig.read(JSONValue.parse(reviewConfig(playlists: playlists, selected: selected)), path: "/x/config.json", preferredUser: nil)
        }
        let timer = "{\"mode\": \"timer\", \"delay\": 30, \"order\": \"sorted\"}"
        // Two saved playlists whose names differ only by case are two playlists.
        let twins = LibraryStore.windowsPlaylists(try config([windowsPlaylist("Вечер", items: [dayItem("1000000201")], settings: timer),
                                                              windowsPlaylist("вечер", items: [dayItem("1000000202")], settings: timer),
                                                              windowsPlaylist("ВЕЧЕР", items: [dayItem("1000000203")], settings: timer)]))
        #expect(twins.lists.map(\.playlist.name) == ["Вечер", "вечер (2)", "ВЕЧЕР (3)"] && twins.lists.map(\.fromMonitor) == [false, false, false])
        #expect(twins.lists.map { $0.note?.code } == [nil, .approximated, .approximated] && twins.lists[1].note?.subject == "вечер (2)")
        #expect(twins.lists[1].note?.text.contains("more than one playlist named вечер") == true)
        #expect(twins.lists.map(\.playlist.items.count) == [1, 1, 1] && twins.lists[1].playlist.items[0].file.contains("1000000202"))

        // A monitor's copy that is the saved playlist is that playlist, also when the settings
        // are written in another order or differ in what is not carried.
        let saved = windowsPlaylist("Loop", items: [dayItem("1000000201"), dayItem("1000000202")], settings: timer)
        let same = windowsPlaylist("Loop", items: [dayItem("1000000201"), dayItem("1000000202")], settings: "{\"order\": \"sorted\", \"delay\": 30, \"mode\": \"timer\", \"unknown\": 4}")
        let other = windowsPlaylist("Loop", items: [dayItem("1000000202"), dayItem("1000000201")], settings: timer)
        let slower = windowsPlaylist("loop", items: [dayItem("1000000201"), dayItem("1000000202")], settings: "{\"mode\": \"timer\", \"delay\": 45, \"order\": \"sorted\"}")
        let device = "//?/DISPLAY#ABC1234#5&1a2b3c4&0&UID4352#{e6f07b5f-ee97-4a90-b076-33f57bf4eaa7}"
        let lists = LibraryStore.windowsPlaylists(try config([saved], """
            {"Monitor0": {"playlist": \(same)}, "Monitor1": {"playlist": \(other)}, "Monitor2": {"playlist": \(other)},
             "\(device)": {"playlist": \(slower)}, "Monitor4": {"file": "x"}, "Monitor5": {"playlist": \(windowsPlaylist("Alone", items: [dayItem("1000000203")], settings: timer))}}
            """))
        #expect(lists.lists.map(\.playlist.name) == ["Loop", "Loop (Monitor1)", "loop (monitor 4)", "Alone"])
        #expect(lists.lists.map(\.fromMonitor) == [false, true, true, true])
        // The second monitor with the same changed list shows the one already carried; a copy without a saved playlist keeps its name and has no note.
        #expect(lists.byMonitor == ["Monitor0": "Loop", "Monitor1": "Loop (Monitor1)", "Monitor2": "Loop (Monitor1)", device: "loop (monitor 4)", "Monitor5": "Alone"])
        #expect(lists.lists.map { $0.note == nil } == [true, false, false, true])
        // A long name keeps room for what is put behind it.
        let long = String(repeating: "Я", count: 100)
        let longLists = LibraryStore.windowsPlaylists(try config([windowsPlaylist(long, items: [dayItem("1000000201")], settings: timer),
                                                                  windowsPlaylist(long, items: [dayItem("1000000202")], settings: timer)]))
        #expect(longLists.lists.map { $0.playlist.name.utf8.count <= 200 } == [true, true] && longLists.lists[1].playlist.name.hasSuffix(" (2)"))
        #expect(Set(longLists.lists.map { LibraryStore.playlistNameKey($0.playlist.name) }).count == 2)
        #expect(LibraryStore.windowsMonitorLabel("Monitor12", location: nil, index: 0) == "Monitor12" && LibraryStore.windowsMonitorLabel("group_1", location: 3, index: 0) == "Monitor3")
        #expect(LibraryStore.windowsMonitorLabel("Monitor", location: nil, index: 2) == "monitor 3")
    }

    @Test func twoPlaylistsThatDifferOnlyByCaseAreBothCarried() throws {
        let scratch = Scratch("win-review")
        defer { scratch.remove() }
        let copy = WindowsCopy(in: scratch)
        for id in ["1000000211", "1000000212"] { makeVideoItem(at: copy.workshopItem(id), title: "Item \(id)") }
        write(reviewConfig(playlists: [windowsPlaylist("Вечер", items: [dayItem("1000000211")]), windowsPlaylist("вечер", items: [dayItem("1000000212")])]), to: copy.config)
        let store = try windowsStore(scratch)
        let result = try store.windowsImport([copy.root])
        #expect(result.playlists.map(\.name) == ["Вечер", "вечер (2)"] && result.playlists.allSatisfy { $0.created && $0.added == 1 })
        #expect(try store.keys(inPlaylist: "Вечер") == ["1000000211"] && store.keys(inPlaylist: "вечер (2)") == ["1000000212"])
        // It is named as a clash inside the file, not as a playlist that was here before.
        #expect(result.skipped.contains { $0.code == .approximated && $0.subject == "вечер (2)" })
        #expect(!result.skipped.contains { $0.code == .keptExisting })
    }

    @Test func aWeekThatLosesAnItemSaysWhichDaysMove() throws {
        let scratch = Scratch("win-review")
        defer { scratch.remove() }
        let copy = WindowsCopy(in: scratch)
        let ids = (221...227).map { "1000000\($0)" }
        for id in ids { makeVideoItem(at: copy.workshopItem(id), title: "Item \(id)") }
        var week = ids.map { dayItem($0) }
        week[1] = "\"C:/Users/someone/Videos/holiday.mp4\""
        // Nine items on Windows, more than a week has days, of which three name nothing: six remain,
        // nothing is cut, and which days they had there is not known.
        let nine = ids.map { dayItem($0) } + ["\"C:/a.mp4\"", "\"C:/b.mp4\"", "\"C:/c.mp4\""]
        write(reviewConfig(playlists: [windowsPlaylist("Week", items: week, settings: "{\"mode\": \"dayofweek\", \"order\": \"sorted\"}"),
                                       windowsPlaylist("Whole week", items: ids.map { dayItem($0) }, settings: "{\"mode\": \"dayofweek\"}"),
                                       windowsPlaylist("Too long", items: Array(nine.dropLast(4)) + Array(nine.suffix(3)), settings: "{\"mode\": \"dayofweek\"}"),
                                       windowsPlaylist("Timer", items: week, settings: "{\"mode\": \"timer\", \"delay\": 30}")]), to: copy.config)
        let store = try windowsStore(scratch)
        let result = try store.windowsImport([copy.root])
        #expect(try store.keys(inPlaylist: "Week") == [ids[0]] + Array(ids[2...]))
        let moved = result.skipped.filter { $0.code == .approximated && $0.subject == "Week" }
        #expect(moved.count == 1)
        let text = moved.first?.text ?? ""
        #expect(text.contains("1 of its 7 items is left out") && text.contains("shared anew among the 6 that remain") && text.contains("5 of them play on other days"))
        // Wednesday to Saturday of Windows play a day earlier; the last one has two days.
        #expect(text.contains("entry 2 (\(ids[2])): day 3 on Windows, day 2 here") && text.contains("entry 5 (\(ids[5])): day 6 on Windows, day 5 here"))
        #expect(text.contains("entry 6 (\(ids[6])): day 7 on Windows, days 6 to 7 here") && !text.contains("entry 1 "))
        // A week that is carried whole, and a timer that loses an item, move nothing.
        #expect(!result.skipped.contains { $0.code == .approximated && ($0.subject == "Whole week" || $0.subject == "Timer") })
        // More than seven on Windows, fewer than seven here: said without days.
        #expect(try store.keys(inPlaylist: "Too long").count == 6)
        let tooLong = result.skipped.filter { $0.code == .approximated && $0.subject == "Too long" }
        #expect(tooLong.count == 1 && tooLong.first?.text.contains("shared anew among the 6 that remain; the wallpapers play on other days") == true)

        // The rule by itself.
        #expect(LibraryStore.weekMovedNote(name: "W", itemCount: 7, keptSource: Array(0..<7), keys: ids) == nil)
        #expect(LibraryStore.weekMovedNote(name: "W", itemCount: 2, keptSource: [1], keys: ["k"])?.text.contains("entry 1 (k): days 4 to 7 on Windows, days 1 to 7 here") == true)
        #expect(LibraryStore.weekMovedNote(name: "W", itemCount: 9, keptSource: Array(0..<7), keys: ids) == nil)
        #expect(LibraryStore.weekMovedNote(name: "W", itemCount: 3, keptSource: [], keys: []) == nil)
    }

    @Test func aDayWhoseFirstItemIsLeftOutSaysWhereItsTimeGoes() throws {
        let scratch = Scratch("win-review")
        defer { scratch.remove() }
        let copy = WindowsCopy(in: scratch)
        for id in ["1000000231", "1000000232"] { makeVideoItem(at: copy.workshopItem(id), title: "Item \(id)") }
        let gone = "{\"file\": \"C:/Users/someone/Videos/morning.mp4\", \"daytimeend\": 0.3}"
        write(reviewConfig(playlists: [
            windowsPlaylist("First gone", items: [gone, dayItem("1000000231", until: 0.6), dayItem("1000000232")], settings: "{\"mode\": \"daytime\"}"),
            windowsPlaylist("Whole day", items: [dayItem("1000000231", until: 0.6), dayItem("1000000232")], settings: "{\"mode\": \"daytime\"}"),
            windowsPlaylist("Timer", items: [gone, dayItem("1000000231")], settings: "{\"mode\": \"timer\", \"delay\": 30}"),
        ]), to: copy.config)
        let store = try windowsStore(scratch)
        let result = try store.windowsImport([copy.root])
        let entries = try store.entries(of: .saved("First gone"))
        #expect(entries.map(\.itemKey) == ["1000000231", "1000000232"] && entries.map(\.dayEnd) == [0.6, nil])
        let notes = result.skipped.filter { $0.code == .approximated && $0.subject == "First gone" }
        #expect(notes.count == 1 && notes.first?.text.contains("its first item is left out") == true && notes.first?.text.contains("goes to the wallpaper after it") == true)
        #expect(!result.skipped.contains { $0.code == .approximated && ($0.subject == "Whole day" || $0.subject == "Timer") })
    }

    @Test func aHugeTransitionTimeIsNamedNotATrap() {
        func settings(_ json: String) -> (settings: PlaylistSettings, notes: [String]) {
            LibraryStore.playlistSettings(WEPlaylist(name: "P", items: [], settings: (try? JSONValue.parse(json)) ?? .null))
        }
        for value in ["1e30", "\"1e30\"", "1e300", "9223372036854775808", "-1e30", "\"-9e99\""] {
            let read = settings("{\"transition\": \"0\", \"transitiontime\": \(value)}")
            let held = value.contains("-") ? PlaylistSettings.transitionRange.lowerBound : PlaylistSettings.transitionRange.upperBound
            #expect(read.settings.transitionSeconds == held, "\(value)")
            #expect(read.notes.contains { $0.hasPrefix("a transition of ") && $0.contains(" ms is held to ") }, "\(value)")
        }
        // The words of before for a value that fits a whole number.
        #expect(settings("{\"transitiontime\": 9000}").notes == ["a transition of 9000 ms is held to 5.0 s"])
        #expect(settings("{\"transitiontime\": 1500}").notes.isEmpty && settings("{\"transitiontime\": 1500}").settings.transitionSeconds == 1.5)
        // The delay next to it was never converted before it was held.
        #expect(settings("{\"mode\": \"timer\", \"delay\": 1e30}").settings.intervalSeconds == 86_400)
    }

    @Test func theScanAnnouncesTheCutsTheTransferMakes() throws {
        let scratch = Scratch("win-review")
        defer { scratch.remove() }
        let copy = WindowsCopy(in: scratch)
        let ids = (241...249).map { "1000000\($0)" }
        for id in ids { makeVideoItem(at: copy.workshopItem(id), title: "Item \(id)") }
        let many = (0..<1005).map { dayItem(ids[$0 % 2]) }
        // The ninth item of the week is a subscription that is not downloaded: it would be a wanted row.
        let week = ids.dropLast().map { dayItem($0) } + [dayItem("1000000299")]
        write(reviewConfig(playlists: [windowsPlaylist("Many", items: many, settings: "{\"mode\": \"timer\", \"delay\": 30}"),
                                       windowsPlaylist("Long week", items: week, settings: "{\"mode\": \"dayofweek\"}"),
                                       windowsPlaylist("Short", items: [dayItem(ids[0])], settings: "{\"mode\": \"timer\", \"delay\": 30}")]), to: copy.config)
        let store = try windowsStore(scratch)
        let scan = try store.windowsScan([copy.root])
        let byName = Dictionary(uniqueKeysWithValues: scan.playlists.map { ($0.name, $0) })
        #expect(byName["Many"]?.itemCount == 1005 && byName["Many"]?.availableAfter == 1000 && byName["Many"]?.wantedAfter == 0 && byName["Many"]?.leftOut == 5)
        #expect(byName["Long week"]?.itemCount == 9 && byName["Long week"]?.availableAfter == 7 && byName["Long week"]?.wantedAfter == 0 && byName["Long week"]?.leftOut == 2)
        #expect(byName["Short"]?.availableAfter == 1 && byName["Short"]?.leftOut == 0)
        #expect(scan.notes.contains { $0.code == .unsupported && $0.subject == "Many" && $0.text.contains("takes 1000 entries; the other 5 are left out") })
        #expect(scan.notes.contains { $0.code == .unsupported && $0.subject == "Long week" && $0.text.contains("takes 7 wallpapers; the other 2 are left out") })
        #expect(!scan.notes.contains { $0.subject == "Short" })

        // The transfer does what the scan said, in the same words.
        let result = try store.windowsImport([copy.root])
        let outcomes = Dictionary(uniqueKeysWithValues: result.playlists.map { ($0.name, $0) })
        #expect(outcomes["Many"]?.added == 1000 && outcomes["Many"]?.leftOut == 5 && outcomes["Long week"]?.added == 7 && outcomes["Long week"]?.leftOut == 2)
        for note in scan.notes where note.code == .unsupported && (note.subject == "Many" || note.subject == "Long week") {
            #expect(result.skipped.contains { $0.code == note.code && $0.subject == note.subject && $0.text == note.text }, "\(note.text)")
        }
        // Once the playlists exist, a later scan announces no cut.
        let later = try store.windowsScan([copy.root])
        #expect(later.playlists.allSatisfy(\.existsInLibrary) && !later.notes.contains { $0.code == .unsupported && $0.subject == "Many" })
    }

    @Test func aSwitchValueIsNotANumberOfThePanel() throws {
        // Wallpaper Engine's flat preset JSON.
        let read = try WEPresetJSON.decode("""
            {"volume": true, "wec_brs": false, "wec_con": true, "wec_sa": false, "wec_hue": true, "wcc_amt": true, "alignmentposition": true,
             "alignmentx": false, "alignmenty": true, "alignmentz": true, "rate": true, "alignment": false, "cameraparallax": true}
            """)
        #expect(read.volume == nil && read.options == PlaybackOptions(parallax: true))
        #expect(Set(read.skipped.map(\.key)) == ["volume", "wec_brs", "wec_con", "wec_sa", "wec_hue", "wcc_amt", "alignmentposition", "alignmentx", "alignmenty", "alignmentz", "rate", "alignment"])
        // Numbers, and numbers written as text, are taken as before.
        let numbers = try WEPresetJSON.decode("{\"volume\": \"70\", \"wec_brs\": 60, \"rate\": \"150\", \"alignment\": \"2\", \"alignmentz\": 140.0, \"wcc_amt\": \" 12.5 \"}")
        #expect(numbers.volume == 0.7 && numbers.skipped.isEmpty)
        #expect(numbers.options == PlaybackOptions(rate: 1.5, scaling: "stretch", brightness: 60, filterStrength: 12.5, zoom: 140))
        // The same rows of a Windows config.json.
        let converted = WindowsSettings.convert([JSONObjectPair(key: "volume", value: .bool(true)), JSONObjectPair(key: "wec_brs", value: .bool(false)),
                                                 JSONObjectPair(key: "alignment", value: .bool(false)), JSONObjectPair(key: "wec_e", value: .bool(true))], declared: [])
        #expect(converted.volume == nil && converted.options == PlaybackOptions(color: true))
        #expect(converted.refused.map(\.key) == ["volume", "wec_brs", "alignment"] && converted.refused.allSatisfy { $0.code == .valueRefused })
        #expect(WindowsSettings.panelNumber(.bool(true)) == nil && WindowsSettings.panelNumber(.string("x")) == nil && WindowsSettings.panelNumber(.double(.infinity)) == nil)
        #expect(WindowsSettings.panelNumber(.int(3)) == 3 && WindowsSettings.panelNumber(.string("0.5")) == 0.5)
    }
}

@Suite struct RoundTwoReviewPlaylistTests {
    static let display = "37D8832A-2D66-02CA-B9F7-8F30A301B230"

    func library(_ scratch: Scratch, _ keys: [String] = ["601", "602", "603", "604"]) throws -> LibraryStore {
        let store = try makeStore(scratch)
        try addRows(store, keys)
        return store
    }

    /// A saved playlist with more entries than the store lets in, as a library of before schema 8 may hold.
    func makeLong(_ store: LibraryStore, name: String, count: Int, keys: [String]) throws {
        let playlist = try store.createPlaylist(name: name, settings: PlaylistSettings.windowsDefaults)
        try store.locked {
            try store.database.transaction {
                for index in 0..<count {
                    try store.database.run("INSERT INTO playlist_items(playlist_id, item_key, position, added_at) VALUES(?, ?, ?, 5)",
                                           [.integer(playlist.id), .text(keys[index % keys.count]), .int(index + 1)])
                }
            }
        }
    }

    @Test func loadAndSaveHoldAPlaylistToAThousandEntries() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try library(scratch)
        try makeLong(store, name: "Long", count: 1005, keys: ["601", "602", "603"])
        #expect(try store.requirePlaylist(name: "Long").itemCount == 1005)
        let strip = try store.loadPlaylist(name: "Long", intoDisplay: Self.display)
        #expect(strip.entries.count == Playlist.maximumEntries && strip.overLimit == 5 && strip.playlist?.itemCount == 1000 && strip.playlist?.name == "Long")
        // The first thousand, in their order.
        #expect(strip.entries.prefix(4).map(\.itemKey) == ["601", "602", "603", "601"] && strip.entries.last?.itemKey == "601" && strip.entries.last?.position == 1000)
        // The saved playlist itself is not cut, and the strip read later has nothing over.
        #expect(try store.requirePlaylist(name: "Long").itemCount == 1005 && store.strip(display: Self.display).overLimit == 0)
        #expect(try store.saveDisplayPlaylist(display: Self.display, as: "Copy").playlist.itemCount == 1000)
        // A playlist that fits is loaded whole.
        try store.createPlaylist(name: "Short")
        try store.addToPlaylist(name: "Short", keys: ["601", "602"])
        let short = try store.loadPlaylist(name: "Short", intoDisplay: "id:2")
        #expect(short.entries.count == 2 && short.overLimit == 0)
        // A week takes seven.
        try makeLong(store, name: "Nine", count: 9, keys: ["601", "602"])
        try store.locked { _ = try store.database.run("UPDATE playlists SET mode = 'weekday' WHERE name = 'Nine'") }
        let week = try store.loadPlaylist(name: "Nine", intoDisplay: "id:3")
        #expect(week.entries.count == 7 && week.overLimit == 2 && week.playlist?.settings.mode == .weekday)
        // A strip of before the field reads as nothing over.
        let old = try JSONDecoder().decode(PlaylistStrip.self, from: Data("{\"display\": \"id:1\", \"entries\": []}".utf8))
        #expect(old.overLimit == 0 && old.playlist == nil)
    }

    @Test func aDisplayIsTheSameInCapitalsAndInSmallLetters() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try library(scratch)
        let lower = Self.display.lowercased()
        try store.addToPlaylist(.display(lower), keys: ["601"])
        try store.addToPlaylist(.display(Self.display), keys: ["602"])
        // One playlist, kept under the capitals the agent reports.
        #expect(try store.displayPlaylists().map(\.displayUUID) == [Self.display])
        #expect(try store.strip(display: lower).entries.map(\.itemKey) == ["601", "602"] && store.strip(display: Self.display).entries.count == 2)
        #expect(try store.strip(display: lower).display == Self.display && store.displayPlaylist(display: lower)?.itemCount == 2)
        #expect(try store.playlistRefs(holding: "601") == [.display(Self.display)])
        try store.deleteDisplayPlaylist(display: lower)
        #expect(try store.displayPlaylists().isEmpty)
        // A key that is no UUID is kept as it is written.
        try store.addToPlaylist(.display("Test-Split-0"), keys: ["601"])
        #expect(try store.strip(display: "test-split-0").playlist == nil && store.strip(display: "Test-Split-0").entries.count == 1)
        #expect(LibraryStore.isUUID(Self.display) && LibraryStore.isUUID(lower) && !LibraryStore.isUUID("id:1") && !LibraryStore.isUUID(String(Self.display.dropLast()) + "G"))
        #expect(!LibraryStore.isUUID(Self.display.replacingOccurrences(of: "-", with: "_")) && !LibraryStore.isUUID(""))
    }

    @Test func addingNothingMakesNoPlaylist() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try library(scratch)
        let nothing = try store.addToPlaylist(.display(Self.display), keys: [])
        #expect(nothing == PlaylistAddResult(added: [], alreadyThere: [], overLimit: []))
        #expect(try store.displayPlaylist(display: Self.display) == nil && store.displayPlaylists().isEmpty)
        // The errors of before stay: a saved playlist that is not there, a text that names no display.
        #expect(libraryError { try store.addToPlaylist(.saved("None"), keys: []) }?.kind == "notFound")
        #expect(libraryError { try store.addToPlaylist(.display("not a display"), keys: []) }?.kind == "invalid")
        try store.createPlaylist(name: "Here")
        #expect(try store.addToPlaylist(.saved("Here"), keys: []).added.isEmpty && store.addToPlaylist(name: "Here", keys: []) == 0)
        // And a real key still makes the display's playlist.
        #expect(try store.addToPlaylist(.display(Self.display), keys: ["601"]).added.count == 1)
    }

    @Test func aPlaylistIsSavedInOneStepOrNotAtAll() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try library(scratch)
        let day = PlaylistSettings(order: .sequence, mode: .daytime, intervalSeconds: 3600)
        let made = try store.savePlaylist(.saved("Day"), settings: day, keys: ["601", "602", "603", "601"], dayEnds: [0.25, nil, 0.75])
        #expect(!made.replaced && made.overLimit.isEmpty && made.playlist.settings.mode == .daytime && made.playlist.itemCount == 4)
        #expect(made.entries.map(\.itemKey) == ["601", "602", "603", "601"] && made.entries.map(\.dayEnd) == [0.25, nil, 0.75, nil])
        func state() throws -> [String] {
            let playlist = try store.requirePlaylist(name: "Day")
            return ["\(playlist.settings)"] + (try store.entries(of: .saved("Day")).map { "\($0.entryID) \($0.itemKey) \($0.dayEnd.map { String($0) } ?? "-") \($0.presetName ?? "-")" })
        }
        let before = try state()
        let timer = PlaylistSettings(order: .shuffle, mode: .timer, intervalSeconds: 600)
        // Each of these is refused, and the playlist is what it was: settings, entries, their ids and markers.
        #expect(libraryError { try store.savePlaylist(.saved("Day"), settings: day, keys: ["601", "602", "603"], dayEnds: [0.5, 0.25]) }?.kind == "invalid")
        #expect(libraryError { try store.savePlaylist(.saved("Day"), settings: timer, keys: ["601", "602"], dayEnds: [0.5]) }?.kind == "invalid")
        #expect(libraryError { try store.savePlaylist(.saved("Day"), settings: day, keys: ["601", "602"], dayEnds: [0.3, 0.6]) }?.kind == "invalid")
        #expect(libraryError { try store.savePlaylist(.saved("Day"), settings: day, keys: ["601", "602"], dayEnds: [1.5]) }?.kind == "invalid")
        #expect(libraryError { try store.savePlaylist(.saved("Day"), settings: day, keys: ["601", "602"], dayEnds: [.nan]) }?.kind == "invalid")
        #expect(libraryError { try store.savePlaylist(.saved("Day"), settings: day, keys: ["601"], dayEnds: [nil, 0.5]) }?.kind == "invalid")
        #expect(libraryError { try store.savePlaylist(.saved("Day"), settings: day, keys: ["601", "999"]) }?.kind == "notFound")
        #expect(libraryError { try store.savePlaylist(.saved("Day"), settings: day, dayEnds: [0.5]) }?.kind == "invalid")
        #expect(libraryError { try store.savePlaylist(.saved("Day"), settings: PlaylistSettings(mode: .timer, intervalSeconds: 1), keys: ["601"]) }?.kind == "invalid")
        #expect(try state() == before)
        // A refusal makes no playlist either.
        #expect(libraryError { try store.savePlaylist(.saved("New"), settings: timer, keys: ["601", "602"], dayEnds: [0.5]) }?.kind == "invalid")
        #expect(libraryError { try store.savePlaylist(.display(Self.display), settings: day, keys: ["601", "602"], dayEnds: [0.5, 0.4]) }?.kind == "invalid")
        #expect(libraryError { try store.savePlaylist(.saved("  "), settings: timer, keys: ["601"]) }?.kind == "invalid")
        #expect(try store.playlists().map(\.name) == ["Day"] && store.displayPlaylists().isEmpty)

        // What is taken: new entries with the settings; settings alone; a week that is full; a display.
        let changed = try store.savePlaylist(.saved("day"), settings: timer, keys: ["602", "602"])
        #expect(changed.replaced && changed.playlist.name == "Day" && changed.playlist.settings == timer && changed.entries.map(\.itemKey) == ["602", "602"])
        let alone = try store.savePlaylist(.saved("Day"), settings: day)
        #expect(alone.replaced && alone.playlist.settings.mode == .daytime && alone.entries.map(\.itemKey) == ["602", "602"])
        let week = try store.savePlaylist(.saved("Week"), settings: PlaylistSettings(mode: .weekday), keys: Array(repeating: "601", count: 9))
        #expect(!week.replaced && week.entries.count == 7 && week.overLimit == ["601", "601"])
        let strip = try store.savePlaylist(.display(Self.display.lowercased()), settings: day, keys: ["603", "604"], dayEnds: [0.5])
        #expect(!strip.replaced && strip.playlist.kind == .display && strip.playlist.displayUUID == Self.display && strip.entries.map(\.dayEnd) == [0.5, nil])
        // No keys and nothing there: the playlist is made empty with the settings.
        let empty = try store.savePlaylist(.saved("Empty"), settings: timer)
        #expect(!empty.replaced && empty.entries.isEmpty && empty.playlist.settings == timer)
        // An empty list of keys empties it.
        #expect(try store.savePlaylist(.saved("Week"), settings: PlaylistSettings(mode: .weekday), keys: []).entries.isEmpty)
    }
}

@Suite struct RoundTwoReviewCommandTests {
    @Test func aRefusedSaveLeavesThePlaylistAsItWas() async throws {
        let harness = Harness()
        defer { harness.scratch.remove() }
        do {
            try addRows(try LibraryStore(root: harness.environment.libraryRoot, options: harness.environment.storeOptions), ["701", "702", "703", "704"])
        }
        let made = dictionary(try await harness.json("playlists", "save", "Day", "701", "702", "703", "704", "--mode", "daytime", "--day-ends", "0.2,0.4,0.6"))
        #expect(array(made["entries"]).map { $0["dayEnd"] as? Double } == [0.2, 0.4, 0.6, nil])
        let before = try await harness.json("playlists", "show", "Day") as? NSDictionary
        #expect(before != nil)

        // Markers that do not grow; markers in a mode without them; a marker on the last entry.
        for arguments in [["playlists", "save", "Day", "--mode", "daytime", "701", "702", "703", "--day-ends", "0.5,0.25"],
                          ["playlists", "save", "Day", "--mode", "timer", "701", "702", "--day-ends", "0.5"],
                          ["playlists", "save", "Day", "--mode", "daytime", "701", "702", "--day-ends", "0.3,0.6"],
                          ["playlists", "save", "Day", "701", "702", "--day-ends", "-,-,0.5"]] {
            let result = await harness.run(arguments)
            #expect(result.exitCode != 0, "\(arguments)")
            #expect(try await harness.json("playlists", "show", "Day") as? NSDictionary == before, "\(arguments)")
        }
        #expect(await harness.run("playlists", "save", "Day", "--mode", "timer", "701", "702", "--day-ends", "0.5").errorOutput.contains("only a playlist that changes by the time of the day has day markers"))
        #expect(await harness.run("playlists", "save", "Day", "701", "999").exitCode == LibraryCLI.exitNotFound)
        #expect(try await harness.json("playlists", "show", "Day") as? NSDictionary == before)
        // A refusal makes no playlist: not a saved one, not a display's.
        #expect(await harness.run("playlists", "save", "Other", "701", "702", "--day-ends", "0.5").exitCode != 0)
        #expect(await harness.run("playlists", "save", "--display", "id:1", "--mode", "daytime", "701", "702", "--day-ends", "0.6,0.5").exitCode != 0)
        #expect(array(try await harness.json("playlists", "list")).map { $0["name"] as? String } == ["Day"])
        #expect(array(try await harness.json("playlists", "list", "--displays")).isEmpty)

        // What is right is still taken, in one step.
        let changed = dictionary(try await harness.json("playlists", "save", "Day", "--mode", "daytime", "702", "701", "--day-ends", "18:00"))
        #expect(changed["replaced"] as? Bool == true && array(changed["entries"]).map { $0["itemKey"] as? String } == ["702", "701"])
        #expect(array(changed["entries"]).map { $0["dayEnd"] as? Double } == [0.75, nil])
        let week = await harness.run("playlists", "save", "Week", "--mode", "weekday", "701", "702", "703", "704", "701", "702", "703", "704")
        #expect(week.exitCode == LibraryCLI.exitPartial && week.output.contains("1 key did not fit"))
    }

    @Test func loadSaysWhatDidNotFit() async throws {
        let harness = Harness()
        defer { harness.scratch.remove() }
        do {
            let store = try LibraryStore(root: harness.environment.libraryRoot, options: harness.environment.storeOptions)
            try addRows(store, ["711", "712"])
            try RoundTwoReviewPlaylistTests().makeLong(store, name: "Long", count: 1003, keys: ["711", "712"])
        }
        let result = await harness.run("playlists", "load", "Long", "--display", "id:1")
        #expect(result.exitCode == LibraryCLI.exitPartial && result.output.contains("1000 entries") && result.output.contains("3 entries did not fit"))
        let loaded = dictionary(try await harness.json("playlists", "load", "Long", "--display", "id:1"))
        #expect(loaded["overLimit"] as? Int == 3 && array(loaded["entries"]).count == 1000)
        #expect(dictionary(dictionary(try await harness.json("playlists", "show", "--display", "id:1"))["playlist"])["itemCount"] as? Int == 1000)
    }

    @Test func aRoundTwoBuildSaysSo() {
        #expect(["", "r2", "r3"].contains(LibraryBuild.round), "a build of round 2 or later never calls itself r1")
        #expect(LibraryBuild.round.isEmpty, "the release 1.0.0 carries no round")
    }
}
