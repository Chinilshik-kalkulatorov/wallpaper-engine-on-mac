import Foundation
import Testing
import LibraryCLI
@testable import LibraryKit

// Schema 5 (increment 4): playlists, and per-wallpaper settings with a sound switch of their own,
// a real loudness, playback options and a scene engine.

@Suite struct SchemaFiveTests {
    @Test func aDatabaseOfTheFourthSchemaIsMigratedAndLosesNothing() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let root = scratch.sub("library")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        do {
            let old = try SQLiteDatabase(path: root.appendingPathComponent("library.sqlite").path)
            #expect(try Schema.migrate(old, upTo: 4) == [1, 2, 3, 4])
            for key in ["a", "b", "c", "d", "e"] {
                try old.run("INSERT INTO items(key, origin, kind, title, added_at, updated_at) VALUES(?, 'local', 'video', ?, 7, 7)", [.text(key), .text("Item \(key)")])
            }
            // What the window app of 0.3 wrote: 1 for "sound on", 0 for "sound off", nothing until the owner chose.
            try old.run("INSERT INTO item_settings(item_key, properties, volume, network_allowed, updated_at) VALUES('a', '{}', 1, 0, 9)")
            try old.run("INSERT INTO item_settings(item_key, properties, volume, network_allowed, updated_at) VALUES('b', '{}', 0, 0, 9)")
            // A level written with the command.
            try old.run("INSERT INTO item_settings(item_key, properties, volume, network_allowed, updated_at) VALUES('c', '{}', 0.4, 0, 9)")
            try old.run("INSERT INTO item_settings(item_key, properties, volume, network_allowed, updated_at) VALUES('d', '{\"speed\":2,\"name\":\"x\",\"on\":true}', NULL, 1, 9)")
            try old.run("INSERT INTO favourites(item_key, position, added_at) VALUES('a', 1, 8)")
            try old.run("INSERT INTO collections(name, created_at) VALUES('Night', 8)")
            try old.run("INSERT INTO collection_items(collection_id, item_key, position, added_at) VALUES(1, 'b', 1, 8)")
            try old.run("INSERT INTO collection_items(collection_id, item_key, position, added_at) VALUES(1, 'a', 2, 8)")
            try old.run("INSERT INTO history(item_key, applied_at, display) VALUES('c', 50, '1')")
            try old.run("INSERT INTO wanted_lists(name, kind, created_at, updated_at) VALUES('subscriptions', 'subscriptions', 5, 5)")
            try old.run("INSERT INTO wanted_items(list_id, workshop_id, position) VALUES(1, '42', 1)")
            #expect(try Schema.version(of: old) == 4)
            #expect(libraryError { _ = try old.query("SELECT * FROM playlists") }?.kind == "database")
        }
        let store = try makeStore(scratch)
        #expect(store.schemaVersion == Schema.currentVersion && Schema.currentVersion == 9)
        // Sound on with the level it had, sound off, a level, and "not chosen" with everything else kept.
        #expect(try store.settings(key: "a") == ItemSettings(itemKey: "a", volume: 1, updatedAt: 9, muted: false))
        #expect(try store.settings(key: "b") == ItemSettings(itemKey: "b", volume: nil, updatedAt: 9, muted: true))
        #expect(try store.settings(key: "c") == ItemSettings(itemKey: "c", volume: 0.4, updatedAt: 9, muted: false))
        #expect(try store.settings(key: "d") == ItemSettings(itemKey: "d", properties: ["speed": .number(2), "name": .string("x"), "on": .bool(true)],
                                                              networkAllowed: true, updatedAt: 9))
        #expect(try store.settings(key: "e") == ItemSettings(itemKey: "e"))
        #expect(try store.keysWithSettings() == ["a", "b", "c", "d"])
        #expect(try store.favourites().map(\.key) == ["a"])
        #expect(try store.items(inCollection: "Night").map(\.key) == ["b", "a"])
        #expect(try store.history().map(\.itemKey) == ["c"])
        #expect(try store.wantedItems(list: "subscriptions").map(\.workshopID) == ["42"])
        #expect(try store.playlists().isEmpty)
        #expect(try store.status().playlistCount == 0)
        // Opening it again changes nothing.
        let again = try makeStore(scratch)
        #expect(again.schemaVersion == Schema.currentVersion)
        #expect(try again.settings(key: "b").muted == true)
    }

    @Test func playbackOptionsRoundTripAndAreChecked() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try makeStore(scratch)
        try store.importItem(from: makeVideoItem(at: scratch.sub("src/1")))
        try store.importItem(from: makeVideoItem(at: scratch.sub("src/2")))
        var settings = try store.settings(key: "1")
        #expect(settings.muted == nil && settings.options.isEmpty && settings.engine == nil)
        settings.muted = false
        settings.volume = 0.35
        settings.options = PlaybackOptions(rate: 1.5, scaling: "fit", background: "0.1 0.2 0.3", flip: true, fps: 24)
        settings.engine = "wm"
        try store.saveSettings(settings)
        let stored = try store.settings(key: "1")
        #expect(stored.muted == false && stored.volume == 0.35 && stored.engine == "wm")
        #expect(stored.options == PlaybackOptions(rate: 1.5, scaling: "fit", background: "0.1 0.2 0.3", flip: true, fps: 24))
        // One option alone makes the row count as "the owner saved something".
        try store.saveSettings(ItemSettings(itemKey: "2", options: PlaybackOptions(flip: false)))
        #expect(try store.keysWithSettings() == ["1", "2"])
        try store.saveSettings(ItemSettings(itemKey: "2"))
        #expect(try store.keysWithSettings() == ["1"])
        try store.saveSettings(ItemSettings(itemKey: "2", engine: "mirage"))
        #expect(try store.keysWithSettings() == ["1", "2"])
        try store.saveSettings(ItemSettings(itemKey: "2", muted: true))
        #expect(try store.keysWithSettings() == ["1", "2"])

        func refused(_ change: (inout ItemSettings) -> Void) -> Bool {
            var candidate = ItemSettings(itemKey: "2")
            change(&candidate)
            return libraryError { try store.saveSettings(candidate) }?.kind == "invalid"
        }
        #expect(refused { $0.options.rate = 0.09 } && refused { $0.options.rate = 4.5 } && refused { $0.options.rate = .nan })
        #expect(refused { $0.options.scaling = "tile" })
        #expect(refused { $0.options.background = "red" } && refused { $0.options.background = "0 0 2" } && refused { $0.options.background = "0 0" })
        #expect(refused { $0.options.fps = 9 } && refused { $0.options.fps = 121 })
        #expect(refused { $0.engine = "" } && refused { $0.engine = "auto" } && refused { $0.engine = "a b" } && refused { $0.engine = "../x" })
        #expect(refused { $0.volume = -0.1 })
        // The ends of every range are taken.
        try store.saveSettings(ItemSettings(itemKey: "2", volume: 0, options: PlaybackOptions(rate: 0.1, scaling: "center", background: "1 1 1", fps: 10)))
        try store.saveSettings(ItemSettings(itemKey: "2", volume: 1, options: PlaybackOptions(rate: 4, scaling: "stretch", background: "0 0 0", fps: 120)))
        try store.resetSettings(key: "1")
        #expect(try store.settings(key: "1") == ItemSettings(itemKey: "1"))
    }
}

@Suite struct PlaylistStoreTests {
    func library(_ scratch: Scratch, items: Int = 4) throws -> LibraryStore {
        let store = try makeStore(scratch)
        for number in 1...items {
            try store.importItem(from: makeVideoItem(at: scratch.sub("src/\(number)"), title: "Clip \(number)"))
        }
        return store
    }

    @Test func playlistsAreCreatedRenamedAndDeleted() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try library(scratch)
        let created = try store.createPlaylist(name: "  Вечер  ")
        #expect(created.name == "Вечер" && created.itemCount == 0 && created.settings == PlaylistSettings())
        #expect(created.settings.order == .sequence && created.settings.mode == .timer && created.settings.intervalSeconds == 1800
            && created.settings.transition == .fade && created.settings.transitionSeconds == 1)
        // A name is taken whatever its case; an empty name is no name.
        #expect(libraryError { try store.createPlaylist(name: "вечер") }?.kind == "invalid")
        #expect(libraryError { try store.createPlaylist(name: "   ") }?.kind == "invalid")
        try store.createPlaylist(name: "Morning", settings: PlaylistSettings(order: .shuffle, mode: .manual, transition: .none))
        #expect(try store.playlists().map(\.name) == ["Morning", "Вечер"])
        #expect(try store.status().playlistCount == 2)
        try store.renamePlaylist(from: "Morning", to: "Утро")
        #expect(try store.playlist(name: "Morning") == nil)
        #expect(try store.requirePlaylist(name: "утро").settings.order == .shuffle)
        #expect(libraryError { try store.renamePlaylist(from: "Утро", to: "Вечер") }?.kind == "invalid")
        // The same name in another case is a rename of itself.
        try store.renamePlaylist(from: "Утро", to: "УТРО")
        #expect(Set(try store.playlists().map(\.name)) == ["Вечер", "УТРО"])
        #expect(libraryError { try store.renamePlaylist(from: "Ночь", to: "x") }?.kind == "notFound")
        try store.addToPlaylist(name: "Вечер", keys: ["1", "2"])
        try store.deletePlaylist(name: "Вечер")
        #expect(try store.playlist(name: "Вечер") == nil)
        #expect(libraryError { try store.deletePlaylist(name: "Вечер") }?.kind == "notFound")
        // The wallpapers stay, and the name is free again with nothing of the old list in it.
        #expect(try store.item(key: "1") != nil)
        try store.createPlaylist(name: "Вечер")
        #expect(try store.keys(inPlaylist: "Вечер").isEmpty)
    }

    @Test func itemsKeepTheirOrderAndCanBeMoved() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try library(scratch)
        try store.createPlaylist(name: "P")
        #expect(try store.addToPlaylist(name: "P", keys: ["3", "1", "2"]) == 3)
        // An item is in a playlist once; adding it again changes nothing and keeps its place.
        #expect(try store.addToPlaylist(name: "P", keys: ["1", "4"]) == 1)
        #expect(try store.keys(inPlaylist: "P") == ["3", "1", "2", "4"])
        #expect(try store.items(inPlaylist: "P").map(\.title) == ["Clip 3", "Clip 1", "Clip 2", "Clip 4"])
        #expect(libraryError { try store.addToPlaylist(name: "P", keys: ["ghost"]) }?.kind == "notFound")
        #expect(libraryError { try store.addToPlaylist(name: "Q", keys: ["1"]) }?.kind == "notFound")

        #expect(try store.movePlaylistItem(name: "P", key: "4", to: 0) == 0)
        #expect(try store.keys(inPlaylist: "P") == ["4", "3", "1", "2"])
        #expect(try store.movePlaylistItem(name: "P", key: "4", to: 2) == 2)
        #expect(try store.keys(inPlaylist: "P") == ["3", "1", "4", "2"])
        // Past the end is the end; before the start is the start.
        #expect(try store.movePlaylistItem(name: "P", key: "3", to: 99) == 3)
        #expect(try store.movePlaylistItem(name: "P", key: "2", to: -5) == 0)
        #expect(try store.keys(inPlaylist: "P") == ["2", "1", "4", "3"])
        #expect(libraryError { try store.movePlaylistItem(name: "P", key: "ghost", to: 0) }?.kind == "notFound")

        try store.reorderPlaylist(name: "P", keys: ["1", "2", "3", "4"])
        #expect(try store.keys(inPlaylist: "P") == ["1", "2", "3", "4"])
        #expect(libraryError { try store.reorderPlaylist(name: "P", keys: ["1", "2", "3"]) }?.kind == "invalid")
        #expect(libraryError { try store.reorderPlaylist(name: "P", keys: ["1", "2", "3", "3"]) }?.kind == "invalid")
        #expect(libraryError { try store.reorderPlaylist(name: "P", keys: ["1", "2", "3", "9"]) }?.kind == "invalid")
        #expect(try store.keys(inPlaylist: "P") == ["1", "2", "3", "4"])

        #expect(try store.removeFromPlaylist(name: "P", keys: ["2", "ghost"]) == 1)
        #expect(try store.keys(inPlaylist: "P") == ["1", "3", "4"])
        // New items go to the end, after a removal too.
        try store.addToPlaylist(name: "P", keys: ["2"])
        #expect(try store.keys(inPlaylist: "P") == ["1", "3", "4", "2"])
        let playlist = try store.requirePlaylist(name: "P")
        #expect(playlist.itemCount == 4 && playlist.presentCount == 4)
        #expect(try store.playlistNames(holding: "2") == ["P"])
        try store.createPlaylist(name: "A")
        try store.addToPlaylist(name: "A", keys: ["2"])
        #expect(try store.playlistNames(holding: "2") == ["A", "P"])
        #expect(try store.playlistNames(holding: "ghost").isEmpty)
    }

    @Test func settingsAreCheckedAndStoredInOrder() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try library(scratch, items: 1)
        try store.createPlaylist(name: "P")
        let stored = try store.updatePlaylist(name: "P", settings: PlaylistSettings(order: .shuffle, mode: .daily, intervalSeconds: 10,
                                                                                    times: ["20:30", "8:00", "08:00", "00:00"],
                                                                                    transition: .none, transitionSeconds: 5))
        #expect(stored.times == ["00:00", "08:00", "20:30"])
        #expect(try store.requirePlaylist(name: "P").settings == PlaylistSettings(order: .shuffle, mode: .daily, intervalSeconds: 10,
                                                                                  times: ["00:00", "08:00", "20:30"], transition: .none, transitionSeconds: 5))
        func refused(_ settings: PlaylistSettings) -> Bool { libraryError { try store.updatePlaylist(name: "P", settings: settings) }?.kind == "invalid" }
        #expect(refused(PlaylistSettings(intervalSeconds: 9)) && refused(PlaylistSettings(intervalSeconds: 86_401)))
        #expect(refused(PlaylistSettings(transitionSeconds: 0.1)) && refused(PlaylistSettings(transitionSeconds: 5.5)) && refused(PlaylistSettings(transitionSeconds: .nan)))
        #expect(refused(PlaylistSettings(mode: .daily)))                       // daily without a time
        #expect(refused(PlaylistSettings(times: ["24:00"])) && refused(PlaylistSettings(times: ["12:60"])) && refused(PlaylistSettings(times: ["noon"])))
        #expect(refused(PlaylistSettings(times: ["1:5"])) && refused(PlaylistSettings(times: ["-1:00"])) && refused(PlaylistSettings(times: ["12:00:00"])))
        // Times may be kept while the mode is another one.
        #expect(try store.updatePlaylist(name: "P", settings: PlaylistSettings(mode: .timer, intervalSeconds: 86_400, times: ["23:59"], transitionSeconds: 0.2)).times == ["23:59"])
        #expect(PlaylistSettings.normalizedTime("7:05") == "07:05" && PlaylistSettings.normalizedTime(" 23:59 ") == "23:59")
        #expect(PlaylistSettings.normalizedTime("") == nil && PlaylistSettings.normalizedTime("7") == nil && PlaylistSettings.normalizedTime("٧:٠٥") == nil)
        #expect(libraryError { try store.updatePlaylist(name: "ghost", settings: PlaylistSettings()) }?.kind == "notFound")
    }

    @Test func aRemovedCopyStaysInThePlaylistAndAForgottenItemLeavesIt() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try makeStore(scratch)
        // "10" is a Workshop item (its record stays when our copy goes); "local" is the owner's own.
        try store.importItem(from: makeVideoItem(at: scratch.sub("src/10"), title: "Workshop clip"))
        var options = ImportOptions()
        options.folderNameRule = .confirmed
        let local = try store.importItem(from: makeVideoItem(at: scratch.sub("src/mine"), title: "Own clip"), options: options)
        try store.createPlaylist(name: "P")
        try store.addToPlaylist(name: "P", keys: ["10", local.key])
        #expect(try store.requirePlaylist(name: "P").presentCount == 2)
        try store.remove(key: "10", forget: false)
        let after = try store.requirePlaylist(name: "P")
        #expect(after.itemCount == 2 && after.presentCount == 1)
        #expect(try store.items(inPlaylist: "P").map(\.filesPresent) == [false, true])
        try store.remove(key: local.key, forget: true)
        #expect(try store.keys(inPlaylist: "P") == ["10"])
        #expect(try store.playlistNames(holding: local.key).isEmpty)
        try store.remove(key: "10", forget: true)
        #expect(try store.keys(inPlaylist: "P").isEmpty)
        #expect(try store.requirePlaylist(name: "P").itemCount == 0)
    }
}

@Suite struct PlaylistCommandTests {
    @Test func theCommandManagesPlaylistsAndPlaybackOptions() async throws {
        let harness = Harness()
        defer { harness.scratch.remove() }
        for id in ["501", "502", "503"] {
            let folder = makeVideoItem(at: harness.scratch.sub("src/\(id)"), title: "Clip \(id)")
            #expect(await harness.run("import", folder.path, "--quick").exitCode == 0)
        }
        #expect(await harness.run("playlists").output.hasSuffix("0 playlists\n"))
        let created = await harness.run("playlists", "create", "Evening", "--order", "shuffle", "--mode", "daily", "--times", "20:30,8:00", "--transition", "none")
        #expect(created.exitCode == 0, "\(created.errorOutput)")
        #expect(created.output.contains("created the playlist Evening with 0 items (order shuffle, changes daily at 08:00, 20:30, no transition)"))
        #expect(await harness.run("playlists", "add", "Evening", "503", "501", "502").output == "3 items added to Evening\n")
        #expect(await harness.run("playlists", "move", "Evening", "502", "1").output == "502 is now number 1 of Evening\n")
        let shown = dictionary(try await harness.json("playlists", "show", "Evening"))
        #expect(array(shown["items"]).map { $0["key"] as? String } == ["502", "503", "501"])
        let settings = dictionary(dictionary(shown["playlist"])["settings"])
        #expect(settings["order"] as? String == "shuffle" && settings["mode"] as? String == "daily" && settings["times"] as? [String] == ["08:00", "20:30"]
            && settings["transition"] as? String == "none")
        #expect(await harness.run("playlists", "remove", "Evening", "503").output == "1 item removed from Evening\n")
        let changed = await harness.run("playlists", "set", "Evening", "--mode", "timer", "--interval", "600", "--transition", "fade", "--transition-seconds", "2.5", "--order", "sequence")
        #expect(changed.output == "Evening: order sequence, changes every 600 s, fade 2.5 s\n")
        #expect(await harness.run("playlists", "rename", "Evening", "Night").exitCode == 0)
        let listed = await harness.run("playlists", "list")
        #expect(listed.output.contains("2     Night  (2 with files; order sequence, changes every 600 s, fade 2.5 s)") && listed.output.hasSuffix("1 playlist\n"))
        #expect(await harness.run("status").output.contains("playlists: 1"))

        // From a collection, in the collection's order.
        #expect(await harness.run("collections", "create", "Sea").exitCode == 0)
        #expect(await harness.run("collections", "add", "Sea", "503", "501").exitCode == 0)
        #expect(await harness.run("playlists", "create", "From sea", "--from-collection", "Sea", "--mode", "manual").output
            .contains("created the playlist From sea with 2 items (order sequence, changes by hand, fade 1.0 s)"))
        #expect(array(dictionary(try await harness.json("playlists", "show", "From sea"))["items"]).map { $0["key"] as? String } == ["503", "501"])

        // Wrong usage and what does not exist.
        for arguments in [["playlists", "create"], ["playlists", "create", "X", "--mode", "weekly"], ["playlists", "create", "X", "--interval", "5"],
                          ["playlists", "set", "Night", "--times", "25:00"], ["playlists", "set", "Night", "--transition-seconds", "9"],
                          ["playlists", "move", "Night", "501", "0"], ["playlists", "dance"], ["playlists", "add", "Night"]] {
            #expect(await harness.run(arguments).exitCode == LibraryCLI.exitUsage, "\(arguments)")
        }
        #expect(await harness.run("playlists", "show", "Ghost").exitCode == LibraryCLI.exitNotFound)
        #expect(await harness.run("playlists", "add", "Night", "999").exitCode == LibraryCLI.exitNotFound)
        #expect(await harness.run("playlists", "create", "X", "--from-collection", "Ghost").exitCode == LibraryCLI.exitNotFound)
        #expect(await harness.run("playlists", "create", "night").exitCode == LibraryCLI.exitFailure)
        #expect(await harness.run("playlists", "set", "Night", "--mode", "daily", "--times", "").exitCode == LibraryCLI.exitFailure)
        #expect(await harness.run("playlists", "delete", "Night").exitCode == 0)
        #expect(await harness.run("playlists", "delete", "Night").exitCode == LibraryCLI.exitNotFound)

        // Playback options of one wallpaper.
        let set = await harness.run("settings", "set", "501", "--volume", "0.3", "--muted", "off", "--rate", "2", "--scaling", "Fit", "--background", "0.5  0 1",
                                    "--flip", "on", "--fps", "24", "--engine", "wm")
        #expect(set.output == "501: volume 0.3, sound on, outside network off, rate 2.0, scaling fit, background 0.5 0 1, flip on, fps 24, engine wm\n", "\(set.output)\(set.errorOutput)")
        let stored = dictionary(try await harness.json("settings", "show", "501"))
        #expect(stored["muted"] as? Bool == false && stored["volume"] as? Double == 0.3 && stored["engine"] as? String == "wm")
        let options = dictionary(stored["options"])
        #expect(options["rate"] as? Double == 2 && options["scaling"] as? String == "fit" && options["background"] as? String == "0.5 0 1"
            && options["flip"] as? Bool == true && options["fps"] as? Int == 24)
        let unset = await harness.run("settings", "set", "501", "--engine", "auto", "--unset-option", "rate", "--unset-option", "flip", "--unset-option", "muted")
        #expect(unset.output == "501: volume 0.3, sound not chosen, outside network off, scaling fit, background 0.5 0 1, fps 24, engine auto\n", "\(unset.output)")
        for arguments in [["--rate", "9"], ["--scaling", "tile"], ["--background", "red"], ["--flip", "maybe"], ["--fps", "5"], ["--muted", "x"], ["--unset-option", "speed"]] {
            #expect(await harness.run(["settings", "set", "501"] + arguments).exitCode == LibraryCLI.exitUsage, "\(arguments)")
        }
        #expect(await harness.run("settings", "set", "501", "--engine", "not an engine").exitCode == LibraryCLI.exitFailure)
        #expect(await harness.run("help").output.contains("playlists create <name>"))
    }
}
