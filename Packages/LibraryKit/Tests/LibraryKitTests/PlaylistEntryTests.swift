import Foundation
import Testing
@testable import LibraryKit

// Schema 8 (round 2 of 1.0.0): playlists of two kinds, entries that may repeat, the strip of a
// display, Wallpaper Engine's modes and its per-entry values.

/// Puts rows of wallpapers into a library without copying files (the playlists only need rows).
func addRows(_ store: LibraryStore, _ keys: [String], kind: String = "video", present: Bool = true) throws {
    try store.locked {
        for key in keys {
            try store.database.run("""
                INSERT INTO items(key, origin, workshop_id, kind, title, files_present, relative_path, preview_path, added_at, updated_at)
                VALUES(?, 'workshop', ?, ?, ?, ?, ?, 'preview.jpg', 7, 7)
                """, [.text(key), .text(key), .text(kind), .text("Item \(key)"), .bool(present), .text("items/\(key)")])
        }
    }
}

@Suite struct PlaylistDayTests {
    @Test func markersCountOnlyWhenTheyGrowAndNeverOnTheLastEntry() {
        #expect(PlaylistDay.normalized([0.25, 0.5, 0.75]) == [0.25, 0.5, nil])
        #expect(PlaylistDay.normalized([0.5, 0.25, 0.75, nil]) == [0.5, nil, 0.75, nil])
        #expect(PlaylistDay.normalized([0, 1, -0.2, 1.5, .nan, .infinity, 0.3, nil]) == [nil, nil, nil, nil, nil, nil, 0.3, nil])
        #expect(PlaylistDay.normalized([0.5, 0.5, nil]) == [0.5, nil, nil])
        #expect(PlaylistDay.normalized([]) == [] && PlaylistDay.normalized([0.4]) == [nil])
    }

    @Test func entriesWithoutAMarkerShareTheTimeUpToTheNextOne() {
        // One entry has the whole day; entries without markers share it in equal parts.
        #expect(PlaylistDay.ends([nil]) == [1])
        #expect(PlaylistDay.ends([nil, nil, nil, nil]) == [0.25, 0.5, 0.75, 1])
        // 00:00 to 06:00; then three entries share 06:00 to 18:00; the last from 18:00 to midnight.
        #expect(PlaylistDay.minutes([0.25, nil, nil, 0.75, nil]).map { [$0.start, $0.end] } == [[0, 360], [360, 600], [600, 840], [840, 1080], [1080, 1440]])
        // A marker that does not grow does not count: its entry shares like the others.
        #expect(PlaylistDay.minutes([0.5, 0.25, nil]).map { [$0.start, $0.end] } == [[0, 720], [720, 1080], [1080, 1440]])
        #expect(PlaylistDay.ends([]).isEmpty && PlaylistDay.minutes([]).isEmpty)
    }

    @Test func aMinuteOfTheDayBelongsToOneEntry() {
        let day: [Double?] = [0.29166666, 0.75, nil]
        #expect(PlaylistDay.index(atMinute: 0, dayEnds: day) == 0 && PlaylistDay.index(atMinute: 419, dayEnds: day) == 0)
        #expect(PlaylistDay.index(atMinute: 420, dayEnds: day) == 1 && PlaylistDay.index(atMinute: 1079, dayEnds: day) == 1)
        #expect(PlaylistDay.index(atMinute: 1080, dayEnds: day) == 2 && PlaylistDay.index(atMinute: 1439, dayEnds: day) == 2)
        // Out of the day is held to it; an empty playlist has no entry.
        #expect(PlaylistDay.index(atMinute: -5, dayEnds: day) == 0 && PlaylistDay.index(atMinute: 5000, dayEnds: day) == 2)
        #expect(PlaylistDay.index(atMinute: 10, dayEnds: []) == nil)
    }

    @Test func theWeekIsSharedAsWallpaperEngineSharesIt() {
        func spans(_ count: Int) -> [[Int]] { PlaylistSettings.weekdaySpans(count: count).map { [$0.lowerBound, $0.upperBound] } }
        #expect(spans(1) == [[0, 6]])
        #expect(spans(2) == [[0, 2], [3, 6]])
        #expect(spans(3) == [[0, 1], [2, 3], [4, 6]])
        #expect(spans(4) == [[0, 0], [1, 2], [3, 4], [5, 6]])
        #expect(spans(5) == [[0, 0], [1, 1], [2, 2], [3, 4], [5, 6]])
        #expect(spans(7) == (0...6).map { [$0, $0] })
        #expect(spans(0).isEmpty && spans(8).isEmpty && spans(-1).isEmpty)
        for count in 1...7 { #expect(spans(count).reduce(0) { $0 + $1[1] - $1[0] + 1 } == 7) }
    }

    @Test func theModesHaveWallpaperEnginesNames() {
        #expect(PlaylistSettings.Mode.allCases.map(\.rawValue) == ["timer", "daily", "manual", "logon", "daytime", "weekday"])
        #expect(PlaylistSettings.Mode.allCases.map(\.windowsName) == ["timer", nil, "never", "logon", "daytime", "dayofweek"])
        for name in ["timer", "never", "logon", "daytime", "dayofweek"] { #expect(PlaylistSettings.Mode(windowsName: name)?.windowsName == name) }
        #expect(PlaylistSettings.Mode(windowsName: "DayOfWeek") == .weekday && PlaylistSettings.Mode(windowsName: "daily") == nil)
        // A new playlist of Wallpaper Engine: a timer of 60 minutes, random, a fade of 1500 ms.
        let fresh = PlaylistSettings.windowsDefaults
        #expect(fresh.mode == .timer && fresh.intervalSeconds == 3600 && fresh.order == .shuffle && fresh.transition == .fade && fresh.transitionSeconds == 1.5)
        #expect(!fresh.beginFirst && !fresh.intro && !fresh.changeOnVideoEnd && !fresh.changeWhilePaused)
        #expect((try? fresh.validated()) == fresh)
    }

    @Test func settingsWrittenBeforeRoundTwoStillDecode() throws {
        let old = #"{"intervalSeconds":600,"mode":"daily","order":"sequence","times":["08:00"],"transition":"fade","transitionSeconds":2}"#
        let settings = try JSONDecoder().decode(PlaylistSettings.self, from: Data(old.utf8))
        #expect(settings == PlaylistSettings(order: .sequence, mode: .daily, intervalSeconds: 600, times: ["08:00"], transition: .fade, transitionSeconds: 2))
        var full = PlaylistSettings(mode: .logon, beginFirst: true, intro: true, changeOnVideoEnd: true, changeWhilePaused: true)
        full.order = .shuffle
        let again = try JSONDecoder().decode(PlaylistSettings.self, from: JSONEncoder().encode(full))
        #expect(again == full)
    }
}

@Suite struct PlaylistEntryTests {
    static let display = "37D8832A-2D66-02CA-B9F7-8F30A301B230"
    static let other = "id:2"

    func library(_ scratch: Scratch, keys: [String] = ["a", "b", "c", "d"]) throws -> LibraryStore {
        let store = try makeStore(scratch)
        try addRows(store, keys)
        return store
    }

    @Test func aWallpaperMayBeInAPlaylistSeveralTimes() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try library(scratch)
        try store.createPlaylist(name: "Mix")
        // «Добавить обои»: what is there already is not added again.
        let first = try store.addToPlaylist(.saved("Mix"), keys: ["a", "b", "a"])
        #expect(first.added.map(\.itemKey) == ["a", "b"] && first.alreadyThere == ["a"] && first.overLimit.isEmpty)
        #expect(try store.addToPlaylist(name: "Mix", keys: ["b", "c"]) == 1)
        // «Добавить в плейлист» of the context menu: always a new entry.
        let repeats = try store.addToPlaylist(.saved("Mix"), keys: ["a", "a"], allowRepeats: true)
        #expect(repeats.added.count == 2 && repeats.alreadyThere.isEmpty)
        let entries = try store.entries(of: .saved("Mix"))
        #expect(entries.map(\.itemKey) == ["a", "b", "c", "a", "a"] && entries.map(\.position) == [1, 2, 3, 4, 5])
        #expect(Set(entries.map(\.entryID)).count == 5)
        #expect(entries.allSatisfy { $0.title == "Item \($0.itemKey)" && $0.kind == "video" && $0.filesPresent && $0.relativePath == "items/\($0.itemKey)" && $0.previewPath == "preview.jpg" })
        let mix = try store.requirePlaylist(name: "mix")
        #expect(mix.itemCount == 5 && mix.presentCount == 5)
        #expect(try store.keys(inPlaylist: "Mix") == ["a", "b", "c", "a", "a"] && store.items(inPlaylist: "Mix").map(\.key) == ["a", "b", "c", "a", "a"])
        #expect(try store.playlistNames(holding: "a") == ["Mix"])

        // The × on a thumbnail takes one entry; the others of the same wallpaper stay.
        #expect(try store.removeEntries(from: .saved("Mix"), entryIDs: [entries[3].entryID, 999_999]) == 1)
        #expect(try store.keys(inPlaylist: "Mix") == ["a", "b", "c", "a"])
        // «Удалить обои» takes every entry of the wallpaper.
        #expect(try store.removeFromPlaylist(.saved("Mix"), keys: ["a", "a", "zzz"]) == 2)
        #expect(try store.entries(of: .saved("Mix")).map(\.position) == [1, 2] && store.keys(inPlaylist: "Mix") == ["b", "c"])
        // An entry id is never used again.
        let later = try store.addToPlaylist(.saved("Mix"), keys: ["d"])
        #expect(later.added[0].entryID > entries.map(\.entryID).max()!)

        // A key the library does not know adds nothing.
        #expect(libraryError { try store.addToPlaylist(.saved("Mix"), keys: ["a", "nope"]) }?.kind == "notFound")
        #expect(try store.keys(inPlaylist: "Mix") == ["b", "c", "d"])
        #expect(libraryError { try store.addToPlaylist(.saved("Nope"), keys: ["a"]) }?.kind == "notFound")
        #expect(libraryError { _ = try store.entries(of: .saved("Nope")) }?.kind == "notFound")
    }

    @Test func entriesAreInsertedMovedAndReordered() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try library(scratch)
        try store.createPlaylist(name: "Order")
        try store.addToPlaylist(.saved("Order"), keys: ["a", "b"])
        // A tile dropped between two thumbnails.
        let dropped = try store.addToPlaylist(.saved("Order"), keys: ["c", "d"], at: 1)
        #expect(dropped.added.map(\.position) == [2, 3])
        #expect(try store.keys(inPlaylist: "Order") == ["a", "c", "d", "b"])
        #expect(try store.addToPlaylist(.saved("Order"), keys: ["a"], at: -5, allowRepeats: true).added[0].position == 1)
        #expect(try store.addToPlaylist(.saved("Order"), keys: ["b"], at: 500, allowRepeats: true).added[0].position == 6)
        var entries = try store.entries(of: .saved("Order"))
        #expect(entries.map(\.itemKey) == ["a", "a", "c", "d", "b", "b"])

        // A thumbnail dragged: to the end, to the front, past the end.
        #expect(try store.moveEntry(in: .saved("Order"), entryID: entries[0].entryID, to: 3) == 3)
        #expect(try store.entries(of: .saved("Order")).map(\.entryID) == [entries[1], entries[2], entries[3], entries[0], entries[4], entries[5]].map(\.entryID))
        #expect(try store.moveEntry(in: .saved("Order"), entryID: entries[5].entryID, to: 0) == 0)
        #expect(try store.moveEntry(in: .saved("Order"), entryID: entries[5].entryID, to: 99) == 5)
        #expect(libraryError { try store.moveEntry(in: .saved("Order"), entryID: 424_242, to: 0) }?.kind == "notFound")

        // A whole new order names every entry once.
        entries = try store.entries(of: .saved("Order"))
        let reversed = Array(entries.map(\.entryID).reversed())
        try store.reorderEntries(in: .saved("Order"), entryIDs: reversed)
        #expect(try store.entries(of: .saved("Order")).map(\.entryID) == reversed)
        #expect(libraryError { try store.reorderEntries(in: .saved("Order"), entryIDs: Array(reversed.dropLast())) }?.kind == "invalid")
        #expect(libraryError { try store.reorderEntries(in: .saved("Order"), entryIDs: reversed + [reversed[0]]) }?.kind == "invalid")
        #expect(libraryError { try store.reorderEntries(in: .saved("Order"), entryIDs: Array(reversed.dropLast()) + [777]) }?.kind == "invalid")

        // The functions of before schema 8 on a playlist with repeats: a wallpaper that is there
        // twice is named twice, and a move takes its first entry.
        let keys = try store.keys(inPlaylist: "Order")
        #expect(keys.sorted() == ["a", "a", "b", "b", "c", "d"])
        try store.reorderPlaylist(name: "Order", keys: ["d", "c", "b", "a", "b", "a"])
        #expect(try store.keys(inPlaylist: "Order") == ["d", "c", "b", "a", "b", "a"])
        #expect(libraryError { try store.reorderPlaylist(name: "Order", keys: ["d", "c", "b", "a"]) }?.kind == "invalid")
        #expect(try store.movePlaylistItem(name: "Order", key: "a", to: 0) == 0)
        #expect(try store.keys(inPlaylist: "Order") == ["a", "d", "c", "b", "b", "a"])
        #expect(try store.clearPlaylist(.saved("Order")) == 6)
        #expect(try store.requirePlaylist(name: "Order").itemCount == 0)
    }

    @Test func aDisplayHasAPlaylistOfItsOwnThatStartsWithWallpaperEnginesDefaults() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try library(scratch)
        // Nothing yet: an empty strip, no row.
        var strip = try store.strip(display: Self.display)
        #expect(strip.display == Self.display && strip.playlist == nil && strip.entries.isEmpty)
        #expect(try store.entries(of: .display(Self.display)).isEmpty && store.keys(in: .display(Self.display)).isEmpty)
        #expect(try store.removeFromPlaylist(.display(Self.display), keys: ["a"]) == 0 && store.clearPlaylist(.display(Self.display)) == 0)
        #expect(try store.displayPlaylists().isEmpty)

        // The first wallpaper makes it: a timer of 60 minutes, random, a fade of 1500 ms.
        let added = try store.addToPlaylist(.display(Self.display), keys: ["b", "a"])
        #expect(added.added.map(\.itemKey) == ["b", "a"])
        strip = try store.strip(display: Self.display)
        let playlist = try #require(strip.playlist)
        #expect(playlist.kind == .display && playlist.displayUUID == Self.display && playlist.name.isEmpty && playlist.ref == .display(Self.display))
        #expect(playlist.settings == PlaylistSettings.windowsDefaults && playlist.itemCount == 2)
        #expect(strip.entries.map(\.itemKey) == ["b", "a"])
        // It is not one of the saved playlists.
        #expect(try store.playlists().isEmpty && store.status().playlistCount == 0)
        #expect(try store.displayPlaylists().map(\.displayUUID) == [Self.display])
        #expect(try store.playlistNames(holding: "a").isEmpty && store.playlistRefs(holding: "a") == [.display(Self.display)])

        // Another display has its own; both stay when a display is not connected (nothing here
        // knows which displays are).
        try store.addToPlaylist(.display(Self.other), keys: ["c"])
        try store.updatePlaylist(.display(Self.other), settings: PlaylistSettings(mode: .manual))
        #expect(try store.displayPlaylist(display: Self.other)?.settings.mode == .manual)
        #expect(try store.displayPlaylist(display: Self.display)?.settings == PlaylistSettings.windowsDefaults)
        #expect(try store.displayPlaylists().count == 2)
        let reopened = try makeStore(scratch)
        #expect(try reopened.strip(display: Self.display).entries.map(\.itemKey) == ["b", "a"])
        #expect(try reopened.strip(display: Self.other).entries.map(\.itemKey) == ["c"])

        // «Очистить» empties the strip and keeps the settings; «Удалить обои» of «Мониторы» takes
        // the playlist off the display.
        try store.updatePlaylist(.display(Self.display), settings: PlaylistSettings(order: .sequence, mode: .timer, intervalSeconds: 600))
        #expect(try store.clearPlaylist(.display(Self.display)) == 2)
        #expect(try store.strip(display: Self.display).playlist?.settings.intervalSeconds == 600)
        try store.deleteDisplayPlaylist(display: Self.display)
        try store.deleteDisplayPlaylist(display: Self.display)
        #expect(try store.strip(display: Self.display).playlist == nil && store.displayPlaylists().count == 1)
        // Settings before the first wallpaper also make it.
        try store.updatePlaylist(.display(Self.display), settings: PlaylistSettings(mode: .logon))
        #expect(try store.strip(display: Self.display).playlist?.settings.mode == .logon)

        // A display is named by a UUID or `id:<number>`, nothing else.
        for bad in ["", "a b", "../x", "id:1;DROP", String(repeating: "A", count: 97), "дисплей"] {
            #expect(libraryError { _ = try store.strip(display: bad) }?.kind == "invalid", "\(bad)")
            #expect(libraryError { try store.addToPlaylist(.display(bad), keys: ["a"]) }?.kind == "invalid", "\(bad)")
        }
        #expect(LibraryStore.isDisplayKey("id:69733382") && LibraryStore.isDisplayKey(Self.display))
    }

    @Test func savingAndLoadingCopyBetweenADisplayAndTheSavedPlaylists() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try library(scratch)
        _ = try store.savePreset(itemKey: "a", name: "Тихо", properties: [:], volume: 0.2, options: PlaybackOptions())
        #expect(libraryError { _ = try store.saveDisplayPlaylist(display: Self.display, as: "X") }?.kind == "notFound")
        try store.updatePlaylist(.display(Self.display), settings: PlaylistSettings(order: .sequence, mode: .daytime, changeWhilePaused: true))
        let added = try store.addToPlaylist(.display(Self.display), keys: ["a", "b", "a"], allowRepeats: true)
        try store.setEntryPreset(in: .display(Self.display), entryID: added.added[0].entryID, presetName: "тихо")
        try store.setEntryDayEnd(in: .display(Self.display), entryID: added.added[0].entryID, dayEnd: 0.25)

        // «Сохранить»: a new saved playlist with the same settings and entries; the display's takes the name.
        let saved = try store.saveDisplayPlaylist(display: Self.display, as: " Утро ")
        #expect(!saved.replaced && saved.playlist.name == "Утро" && saved.playlist.kind == .saved && saved.playlist.itemCount == 3)
        #expect(saved.playlist.settings == PlaylistSettings(order: .sequence, mode: .daytime, changeWhilePaused: true))
        let savedEntries = try store.entries(of: .saved("утро"))
        #expect(savedEntries.map(\.itemKey) == ["a", "b", "a"] && savedEntries.map(\.presetName) == ["Тихо", nil, nil] && savedEntries.map(\.dayEnd) == [0.25, nil, nil])
        #expect(try store.strip(display: Self.display).playlist?.name == "Утро")
        // The copies do not share entries.
        #expect(Set(savedEntries.map(\.entryID)).isDisjoint(with: added.added.map(\.entryID)))
        try store.removeEntries(from: .display(Self.display), entryIDs: [added.added[2].entryID])
        #expect(try store.keys(inPlaylist: "Утро") == ["a", "b", "a"])

        // Saving under the same name again overwrites, case ignored.
        try store.updatePlaylist(.display(Self.display), settings: PlaylistSettings(mode: .manual))
        let again = try store.saveDisplayPlaylist(display: Self.display, as: "УТРО")
        #expect(again.replaced && again.playlist.id == saved.playlist.id && again.playlist.settings.mode == .manual && again.playlist.itemCount == 2)
        #expect(try store.playlists().count == 1)
        // Leaving the mode daytime dropped the marker, as Wallpaper Engine does.
        #expect(try store.entries(of: .saved("Утро")).map(\.dayEnd) == [nil, nil])

        // «Загрузить»: a copy replaces the playlist of a display; one that the library has no row
        // for is skipped, one that is not downloaded stays.
        try addRows(store, ["wanted"], present: false)
        try store.createPlaylist(name: "Вечер", settings: PlaylistSettings(order: .shuffle, mode: .timer, intervalSeconds: 900, beginFirst: true, intro: true))
        try store.addToPlaylist(.saved("Вечер"), keys: ["c", "wanted", "d"])
        try store.locked { _ = try store.database.run("INSERT INTO playlist_items(playlist_id, item_key, position, added_at) SELECT id, 'gone', 2, 1 FROM playlists WHERE name = 'Вечер'") }
        let strip = try store.loadPlaylist(name: "вечер", intoDisplay: Self.other)
        #expect(strip.playlist?.name == "Вечер" && strip.playlist?.settings.beginFirst == true && strip.playlist?.settings.intro == true)
        #expect(strip.entries.map(\.itemKey) == ["c", "wanted", "d"] && strip.entries.map(\.filesPresent) == [true, false, true])
        #expect(strip.playlist?.itemCount == 3 && strip.playlist?.presentCount == 2)
        // Loading replaces what the display had.
        #expect(try store.loadPlaylist(name: "Утро", intoDisplay: Self.other).entries.map(\.itemKey) == ["a", "b"])
        #expect(libraryError { _ = try store.loadPlaylist(name: "Нет", intoDisplay: Self.other) }?.kind == "notFound")
        // Deleting the saved playlist leaves the display's copy.
        try store.deletePlaylist(name: "Утро")
        #expect(try store.strip(display: Self.other).entries.count == 2 && store.strip(display: Self.other).playlist?.name == "УТРО")
        #expect(try store.playlistRefs(holding: "a") == [.display(Self.display), .display(Self.other)])
        #expect(try store.playlistRefs(holding: "c") == [.saved("Вечер")])
    }

    @Test func aPlaylistTakesAThousandEntriesAndAWeekdayOneSeven() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let keys = (0..<1002).map { "k\($0)" }
        let store = try library(scratch, keys: keys)
        let result = try store.addToPlaylist(.display(Self.display), keys: keys)
        #expect(result.added.count == 1000 && result.overLimit == ["k1000", "k1001"] && Playlist.maximumEntries == 1000)
        #expect(try store.strip(display: Self.display).entries.count == 1000)
        #expect(try store.addToPlaylist(.display(Self.display), keys: ["k0"], allowRepeats: true).overLimit == ["k0"])
        // The order of a thousand entries survives a move and a reopening.
        let first = result.added[0].entryID
        #expect(try store.moveEntry(in: .display(Self.display), entryID: first, to: 999) == 999)
        let after = try makeStore(scratch).strip(display: Self.display).entries
        #expect(after.count == 1000 && after.last?.entryID == first && after.first?.itemKey == "k1" && after.map(\.position) == Array(1...1000))

        // «День недели» takes seven: more is refused, or cut to the first seven when asked.
        #expect(libraryError { try store.updatePlaylist(.display(Self.display), settings: PlaylistSettings(mode: .weekday)) }?.kind == "invalid")
        #expect(try store.strip(display: Self.display).entries.count == 1000)
        try store.updatePlaylist(.display(Self.display), settings: PlaylistSettings(mode: .weekday), truncatingForWeekday: true)
        #expect(try store.strip(display: Self.display).entries.map(\.itemKey) == ["k1", "k2", "k3", "k4", "k5", "k6", "k7"])
        let eighth = try store.addToPlaylist(.display(Self.display), keys: ["k8", "k9"])
        #expect(eighth.added.isEmpty && eighth.overLimit == ["k8", "k9"])
        try store.removeFromPlaylist(.display(Self.display), keys: ["k1"])
        #expect(try store.addToPlaylist(.display(Self.display), keys: ["k8", "k9"]).added.map(\.itemKey) == ["k8"])
        #expect(PlaylistSettings.weekdayLimit == 7)
    }

    @Test func dayMarkersFollowWallpaperEnginesRules() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try library(scratch)
        let ref = PlaylistRef.display(Self.display)
        let added = try store.addToPlaylist(ref, keys: ["a", "b", "c", "d"]).added
        // Only the mode daytime has markers.
        #expect(libraryError { try store.setEntryDayEnd(in: ref, entryID: added[0].entryID, dayEnd: 0.25) }?.kind == "invalid")
        try store.updatePlaylist(ref, settings: PlaylistSettings(mode: .daytime))
        try store.setEntryDayEnd(in: ref, entryID: added[0].entryID, dayEnd: 0.25)
        try store.setEntryDayEnd(in: ref, entryID: added[2].entryID, dayEnd: 0.75)
        #expect(try store.entries(of: ref).map(\.dayEnd) == [0.25, nil, 0.75, nil])
        // A marker lies between its neighbours, above 0 and below 1, and never on the last entry.
        for bad in [0.25, 0.1, 0.75, 0.9, 0, 1, -1, .nan] {
            #expect(libraryError { try store.setEntryDayEnd(in: ref, entryID: added[1].entryID, dayEnd: bad) }?.kind == "invalid", "\(bad)")
        }
        #expect(libraryError { try store.setEntryDayEnd(in: ref, entryID: added[3].entryID, dayEnd: 0.9) }?.kind == "invalid")
        #expect(libraryError { try store.setEntryDayEnd(in: ref, entryID: 31_337, dayEnd: 0.5) }?.kind == "notFound")
        try store.setEntryDayEnd(in: ref, entryID: added[1].entryID, dayEnd: 0.5)
        #expect(try store.entries(of: ref).map(\.dayEnd) == [0.25, 0.5, 0.75, nil])
        // «Удалить» on a border.
        try store.setEntryDayEnd(in: ref, entryID: added[1].entryID, dayEnd: nil)
        #expect(try store.entries(of: ref).map(\.dayEnd) == [0.25, nil, 0.75, nil])

        // An entry that is moved loses its marker; a marker that ends up last, or no longer
        // grows, is dropped.
        try store.moveEntry(in: ref, entryID: added[0].entryID, to: 1)
        #expect(try store.entries(of: ref).map(\.itemKey) == ["b", "a", "c", "d"] && store.entries(of: ref).map(\.dayEnd) == [nil, nil, 0.75, nil])
        try store.removeEntries(from: ref, entryIDs: [added[3].entryID])
        #expect(try store.entries(of: ref).map(\.dayEnd) == [nil, nil, nil])
        #expect(try store.locked { try store.database.scalarInt("SELECT COUNT(*) FROM playlist_items WHERE day_end IS NOT NULL") } == 0)
        try store.setEntryDayEnd(in: ref, entryID: added[1].entryID, dayEnd: 0.3)
        try store.setEntryDayEnd(in: ref, entryID: added[0].entryID, dayEnd: 0.6)
        // b until 07:12, a until 14:24, c to midnight; reversed, only the first marker still grows.
        #expect(try store.entries(of: ref).map(\.dayEnd) == [0.3, 0.6, nil])
        try store.reorderEntries(in: ref, entryIDs: [added[2].entryID, added[0].entryID, added[1].entryID])
        #expect(try store.entries(of: ref).map(\.dayEnd) == [nil, 0.6, nil])
        // «Заменить подборкой» keeps the place and the marker.
        try store.replaceEntryItem(in: ref, entryID: added[0].entryID, key: "d")
        #expect(try store.entries(of: ref).map(\.itemKey) == ["c", "d", "b"] && store.entries(of: ref).map(\.dayEnd) == [nil, 0.6, nil])
        #expect(libraryError { try store.replaceEntryItem(in: ref, entryID: added[0].entryID, key: "nope") }?.kind == "notFound")
        // Another mode has no markers.
        try store.updatePlaylist(ref, settings: PlaylistSettings(mode: .timer))
        #expect(try store.entries(of: ref).map(\.dayEnd) == [nil, nil, nil])
        try store.updatePlaylist(ref, settings: PlaylistSettings(mode: .daytime))
        #expect(try store.entries(of: ref).map(\.dayEnd) == [nil, nil, nil])
    }

    @Test func anEntryMayPlayWithALocalPreset() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try library(scratch)
        _ = try store.savePreset(itemKey: "a", name: "Ночь", properties: [:], volume: nil, options: PlaybackOptions(rate: 0.5))
        try store.createPlaylist(name: "P")
        let added = try store.addToPlaylist(.saved("P"), keys: ["a", "b"]).added
        try store.setEntryPreset(in: .saved("P"), entryID: added[0].entryID, presetName: "ночь")
        #expect(try store.entries(of: .saved("P")).map(\.presetName) == ["Ночь", nil])
        // The preset must be one of the entry's wallpaper.
        #expect(libraryError { try store.setEntryPreset(in: .saved("P"), entryID: added[1].entryID, presetName: "Ночь") }?.kind == "notFound")
        #expect(libraryError { try store.setEntryPreset(in: .saved("P"), entryID: 5_000, presetName: "Ночь") }?.kind == "notFound")
        // A deleted preset leaves the name on the entry; «Удалить пресет» clears it.
        try store.deletePreset(itemKey: "a", name: "Ночь")
        #expect(try store.entries(of: .saved("P"))[0].presetName == "Ночь")
        try store.setEntryPreset(in: .saved("P"), entryID: added[0].entryID, presetName: nil)
        #expect(try store.entries(of: .saved("P"))[0].presetName == nil)
    }

    @Test func theSwitchesOfThePlaylistSettingsAreStored() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try library(scratch)
        let all = PlaylistSettings(order: .shuffle, mode: .logon, intervalSeconds: 7200, transition: .none, transitionSeconds: 0.5,
                                   beginFirst: true, intro: true, changeOnVideoEnd: true, changeWhilePaused: true)
        #expect(try store.createPlaylist(name: "All", settings: all).settings == all)
        #expect(try makeStore(scratch).requirePlaylist(name: "All").settings == all)
        for mode in PlaylistSettings.Mode.allCases where mode != .daily {
            var settings = all
            settings.mode = mode
            #expect(try store.updatePlaylist(name: "All", settings: settings).mode == mode)
            #expect(try store.requirePlaylist(name: "All").settings.mode == mode)
        }
        // A saved name stays unique among the saved ones, case ignored in Russian too.
        try store.createPlaylist(name: "Вечер")
        #expect(libraryError { try store.createPlaylist(name: "ВЕЧЕР") }?.kind == "invalid")
        // An item that leaves the library with its record leaves every playlist, the displays' too.
        try store.addToPlaylist(.saved("All"), keys: ["a", "b"])
        try store.addToPlaylist(.display(Self.display), keys: ["a", "c"])
        try store.locked { _ = try store.database.run("DELETE FROM playlist_items WHERE item_key = 'a'") }
        #expect(try store.entries(of: .saved("All")).map(\.position) == [1] && store.strip(display: Self.display).entries.map(\.itemKey) == ["c"])
    }
}
