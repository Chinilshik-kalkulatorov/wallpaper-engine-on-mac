import Foundation
import Testing
@testable import LibraryKit

@Suite struct SchemaTests {
    @Test func aNewLibraryHasTheCurrentSchemaAndIsEmpty() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try makeStore(scratch)
        #expect(store.schemaVersion == Schema.currentVersion)
        let status = try store.status()
        #expect(status.itemCount == 0)
        #expect(status.basePresent == false)
        #expect(status.wantedLists.isEmpty)
        #expect(exists(scratch.sub("library").appendingPathComponent("library.sqlite")))
        #expect(exists(scratch.sub("library").appendingPathComponent("items")))
    }

    @Test func aDatabaseOfTheFirstSchemaIsMigratedAndKeepsItsRows() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let root = scratch.sub("library")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        do {
            let old = try SQLiteDatabase(path: root.appendingPathComponent("library.sqlite").path)
            #expect(try Schema.migrate(old, upTo: 1) == [1])
            try old.run("INSERT INTO items(key, origin, workshop_id, kind, title, description, tags, added_at, updated_at) VALUES('777', 'workshop', '777', 'scene', 'Старый закат', 'evening light', '[\"Nature\"]', 100, 100)")
            try old.run("INSERT INTO item_tags(item_key, tag) VALUES('777', 'Nature')")
            try old.run("INSERT INTO favourites(item_key, position, added_at) VALUES('777', 1, 100)")
            #expect(try Schema.version(of: old) == 1)
            // The tables of the later steps are not there yet.
            #expect(libraryError { _ = try old.query("SELECT * FROM history") }?.kind == "database")
        }
        let store = try makeStore(scratch)
        #expect(store.schemaVersion == Schema.currentVersion)
        let item = try #require(try store.item(key: "777"))
        #expect(item.title == "Старый закат")
        #expect(item.isFavourite)
        #expect(item.addedAt == 100)
        // The search index was built from the rows that were already there.
        #expect(try store.search({ var q = ItemQuery(); q.text = "закат"; return q }()).map(\.key) == ["777"])
        #expect(try store.search({ var q = ItemQuery(); q.text = "evening"; return q }()).map(\.key) == ["777"])
        #expect(try store.history().isEmpty)
        try store.recordApplied(key: "777")
        #expect(try store.history().count == 1)
    }

    @Test func aDatabaseOfTheSecondSchemaGetsTheSearchIndex() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let root = scratch.sub("library")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        do {
            let old = try SQLiteDatabase(path: root.appendingPathComponent("library.sqlite").path)
            #expect(try Schema.migrate(old, upTo: 2) == [1, 2])
            try old.run("INSERT INTO items(key, origin, kind, title, added_at, updated_at) VALUES('local-a', 'local', 'video', 'Harbour lights', 5, 5)")
            try old.run("INSERT INTO wanted_lists(name, kind, created_at, updated_at) VALUES('subscriptions', 'subscriptions', 5, 5)")
            try old.run("INSERT INTO wanted_items(list_id, workshop_id, position) VALUES(1, '42', 1)")
        }
        let store = try makeStore(scratch)
        #expect(store.schemaVersion == Schema.currentVersion)
        #expect(try store.wantedItems(list: "subscriptions").map(\.workshopID) == ["42"])
        #expect(try store.search({ var q = ItemQuery(); q.text = "harbour"; return q }()).map(\.key) == ["local-a"])
    }

    @Test func aNewerDatabaseIsRefusedAndLeftAlone() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let root = scratch.sub("library")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        do {
            let future = try SQLiteDatabase(path: root.appendingPathComponent("library.sqlite").path)
            try Schema.migrate(future)
            try future.exec("PRAGMA user_version = 99")
        }
        let error = libraryError { _ = try makeStore(scratch) }
        #expect(error == .schemaTooNew(found: 99, supported: Schema.currentVersion))
        let again = try SQLiteDatabase(path: root.appendingPathComponent("library.sqlite").path)
        #expect(try Schema.version(of: again) == 99)
    }

    @Test func openingAnUpToDateDatabaseAppliesNothing() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        _ = try makeStore(scratch)
        let database = try SQLiteDatabase(path: scratch.sub("library").appendingPathComponent("library.sqlite").path)
        #expect(try Schema.migrate(database).isEmpty)
    }

    @Test func aFailingTransactionLeavesNothingBehind() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let database = try SQLiteDatabase(path: scratch.url.appendingPathComponent("t.sqlite").path)
        try database.exec("CREATE TABLE t(x INTEGER PRIMARY KEY)")
        let error = libraryError {
            try database.transaction {
                try database.run("INSERT INTO t(x) VALUES(1)")
                _ = try database.transaction { try database.run("INSERT INTO t(x) VALUES(2)") }
                try database.run("INSERT INTO t(x) VALUES(1)")
            }
        }
        #expect(error?.kind == "database")
        #expect(try database.scalarInt("SELECT COUNT(*) FROM t") == 0)
        // An inner failure that is caught rolls back only the inner part.
        try database.transaction {
            try database.run("INSERT INTO t(x) VALUES(10)")
            _ = libraryError { try database.transaction { try database.run("INSERT INTO t(x) VALUES(11)"); try database.run("INSERT INTO t(x) VALUES(11)") } }
        }
        #expect(try database.query("SELECT x FROM t").compactMap { $0.int("x") } == [10])
    }
}

@Suite struct ImportTests {
    @Test func importingAnItemCopiesItAndRecordsIt() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let source = makeVideoItem(at: scratch.sub("downloads/123456"), title: "Night Drive", tags: ["Video", "Cyberpunk"], description: "neon rain")
        let before = try FileTree.snapshot(root: source.path)
        let store = try makeStore(scratch)
        let result = try store.importItem(from: source)
        #expect(result.key == "123456")
        #expect(result.action == .imported)
        #expect(result.fileCount == 3)
        #expect(result.clonedFiles + result.copiedFiles == 3)
        #expect(result.verification == .full)

        let folder = scratch.sub("library/items/123456")
        #expect(readText(folder.appendingPathComponent("clip.mp4"))?.count == 4096)
        #expect(exists(folder.appendingPathComponent("project.json")))
        let item = try #require(try store.item(key: "123456"))
        #expect(item.origin == .workshop)
        #expect(item.workshopID == "123456")
        #expect(item.kind == "video")
        #expect(item.title == "Night Drive")
        #expect(item.tags == ["Video", "Cyberpunk"])
        #expect(item.contentRating == "Everyone")
        #expect(item.previewPath == "preview.jpg")
        #expect(item.filesPresent)
        #expect(item.fileCount == 3)
        #expect(item.sizeBytes == before.totalBytes)
        #expect(item.relativePath == "items/123456")
        #expect(item.fingerprint?.hasPrefix("sha256:") == true)
        #expect(item.scanSummary?.payload == "video clip.mp4")
        #expect(item.scanSummary?.payloadPresent == true)
        #expect(store.folder(of: item)?.path == folder.path)
        #expect(store.previewURL(of: item)?.lastPathComponent == "preview.jpg")
        // The source is exactly what it was.
        #expect(try FileTree.snapshot(root: source.path) == before)
        #expect(try store.verify(key: "123456").ok)
        // Nothing is left in the staging area.
        #expect(try FileManager.default.contentsOfDirectory(atPath: scratch.sub("library/items").path) == ["123456"])
    }

    @Test func filesAreClonedOnOneVolumeAndCopiedWhenCloningIsOff() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let source = makeVideoItem(at: scratch.sub("src/1001"))
        let store = try makeStore(scratch)
        let supportsCloning = (try? scratch.url.resourceValues(forKeys: [.volumeSupportsFileCloningKey]).volumeSupportsFileCloning) == true
        let cloned = try store.importItem(from: source)
        if supportsCloning {
            #expect(cloned.clonedFiles == 3)
            #expect(cloned.copiedFiles == 0)
        }
        var options = ImportOptions()
        options.allowClone = false
        options.force = true
        let copied = try store.importItem(from: source, options: options)
        #expect(copied.action == .replaced)
        #expect(copied.copiedFiles == 3)
        #expect(copied.clonedFiles == 0)
        #expect(try store.verify(key: "1001").ok)
        #expect(readText(scratch.sub("library/items/1001").appendingPathComponent("clip.mp4")) == readText(source.appendingPathComponent("clip.mp4")))
    }

    @Test func anUnchangedSourceIsNotCopiedAgainAndAChangedOneReplacesOurCopy() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let source = makeVideoItem(at: scratch.sub("src/2002"), title: "First")
        write("extra", to: source.appendingPathComponent("notes/old.txt"))
        let store = try makeStore(scratch)
        try store.importItem(from: source)
        try store.addFavourite(key: "2002")
        try store.saveSettings(ItemSettings(itemKey: "2002", properties: ["speed": .number(2)], volume: 0.5, networkAllowed: false))
        let addedAt = try #require(try store.item(key: "2002")).addedAt

        #expect(try store.importItem(from: source).action == .unchanged)

        // The item is updated: a new title, a new file, an old file gone.
        makeVideoItem(at: source, title: "Second", payloadBytes: 8000)
        try FileManager.default.removeItem(at: source.appendingPathComponent("notes/old.txt"))
        write("fresh", to: source.appendingPathComponent("notes/new.txt"))
        let result = try store.importItem(from: source)
        #expect(result.action == .replaced)
        let item = try #require(try store.item(key: "2002"))
        #expect(item.title == "Second")
        #expect(item.isFavourite)
        #expect(item.addedAt == addedAt)
        #expect(try store.settings(key: "2002").volume == 0.5)
        let folder = scratch.sub("library/items/2002")
        #expect(readText(folder.appendingPathComponent("notes/new.txt")) == "fresh")
        #expect(!exists(folder.appendingPathComponent("notes/old.txt")))
        #expect(readText(folder.appendingPathComponent("clip.mp4"))?.count == 8000)
        #expect(try store.verify(key: "2002").ok)
        #expect(try FileManager.default.contentsOfDirectory(atPath: scratch.sub("library/items").path) == ["2002"])
    }

    @Test func whatIsNotAnItemIsRefused() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try makeStore(scratch)
        write("x", to: scratch.sub("empty/readme.txt"))
        #expect(libraryError { try store.importItem(from: scratch.sub("empty")) }?.kind == "invalid")
        #expect(libraryError { try store.importItem(from: scratch.sub("empty/readme.txt")) }?.kind == "invalid")
        #expect(libraryError { try store.importItem(from: scratch.sub("nowhere")) }?.kind == "notFound")
        write("{ this is not json", to: scratch.sub("broken/project.json"))
        #expect(libraryError { try store.importItem(from: scratch.sub("broken")) }?.kind == "invalid")
        // Our own folders cannot be a source.
        let source = makeVideoItem(at: scratch.sub("src/3003"))
        try store.importItem(from: source)
        #expect(libraryError { try store.importItem(from: scratch.sub("library/items/3003")) }?.kind == "invalid")
        var options = ImportOptions()
        options.workshopID = "12ab"
        #expect(libraryError { try store.importItem(from: source, options: options) }?.kind == "invalid")
        #expect(try store.search().count == 1)
    }

    @Test func theKeyComesFromTheFolderTheProjectOrIsLocal() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try makeStore(scratch)
        #expect(try store.importItem(from: makeVideoItem(at: scratch.sub("a/item_555"))).key == "555")
        #expect(try store.importItem(from: makeVideoItem(at: scratch.sub("a/my wallpaper"), workshopID: "888")).key == "888")
        var options = ImportOptions()
        options.workshopID = "999"
        #expect(try store.importItem(from: makeVideoItem(at: scratch.sub("a/other")), options: options).key == "999")
        let local = try store.importItem(from: makeVideoItem(at: scratch.sub("a/home made"), title: "Mine"))
        #expect(local.key.hasPrefix("local-"))
        #expect(try store.item(key: local.key)?.origin == .local)
        // The same local folder keeps its key.
        makeVideoItem(at: scratch.sub("a/home made"), title: "Mine, again")
        let again = try store.importItem(from: scratch.sub("a/home made"))
        #expect(again.key == local.key)
        #expect(again.action == .replaced)
        #expect(try store.search().count == 4)
    }

    @Test func anImportThatWouldCrossTheFloorIsRefusedAndSaysHowMuchIsMissing() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let source = makeVideoItem(at: scratch.sub("src/4004"), payloadBytes: 300_000)
        var options = LibraryStore.Options()
        let floor: Int64 = 5 * ByteCount.gibibyte
        let free: Int64 = floor + 100_000
        options.freeSpace = { _ in free }
        options.minimumFreeBytes = floor
        let store = try LibraryStore(root: scratch.sub("library"), options: options)
        var copy = ImportOptions()
        copy.allowClone = false
        let error = try #require(libraryError { try store.importItem(from: source, options: copy) })
        guard case .insufficientSpace(let needed, let reportedFree, let reportedFloor) = error else {
            Issue.record("expected insufficientSpace, got \(error)")
            return
        }
        #expect(needed >= 300_000)
        #expect(reportedFree == free)
        #expect(reportedFloor == floor)
        #expect(error.missingBytes == needed - 100_000)
        #expect(error.description.contains("is missing"))
        #expect(try store.item(key: "4004") == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: scratch.sub("library/items").path).isEmpty)
        #expect(exists(source.appendingPathComponent("clip.mp4")))
    }

    @Test func theFloorIsConfigurableAndAClonedImportNeedsAlmostNoSpace() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let source = makeVideoItem(at: scratch.sub("src/4005"), payloadBytes: 300_000)
        var options = LibraryStore.Options()
        options.freeSpace = { _ in 1_000_000 }
        options.minimumFreeBytes = 600_000
        let store = try LibraryStore(root: scratch.sub("library"), options: options)
        var copy = ImportOptions()
        copy.allowClone = false
        // 300 kB more would leave 700 kB minus the files' bookkeeping: above the floor of 600 kB.
        #expect(try store.importItem(from: source, options: copy).action == .imported)

        var tight = LibraryStore.Options()
        tight.freeSpace = { _ in 1_000_000 }
        tight.minimumFreeBytes = 900_000
        let tightStore = try LibraryStore(root: scratch.sub("library2"), options: tight)
        #expect(libraryError { try tightStore.importItem(from: source, options: copy) }?.kind == "insufficientSpace")
        if (try? scratch.url.resourceValues(forKeys: [.volumeSupportsFileCloningKey]).volumeSupportsFileCloning) == true {
            // The same import as a clone shares the blocks of the source.
            #expect(try tightStore.importItem(from: source).clonedFiles == 3)
        }
    }

    @Test func anItemThatChangesDuringTheImportIsNotImported() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let source = makeVideoItem(at: scratch.sub("src/5005"), title: "Stable")
        let store = try makeStore(scratch)
        var options = ImportOptions()
        let payload = source.appendingPathComponent("clip.mp4")
        options.afterCopy = {
            // Steam writes more of the file while we copy.
            try? Data(repeating: 0x41, count: 5000).write(to: payload)
        }
        let error = libraryError { try store.importItem(from: source, options: options) }
        #expect(error?.kind == "sourceChanged")
        #expect(try store.item(key: "5005") == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: scratch.sub("library/items").path).isEmpty)
        // Once it has settled, the same call imports it.
        options.afterCopy = nil
        #expect(try store.importItem(from: source, options: options).action == .imported)
        #expect(readText(scratch.sub("library/items/5005").appendingPathComponent("clip.mp4"))?.count == 5000)
    }

    @Test func aChangeDuringAReimportKeepsTheOldCopy() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let source = makeVideoItem(at: scratch.sub("src/5006"), title: "One")
        let store = try makeStore(scratch)
        try store.importItem(from: source)
        makeVideoItem(at: source, title: "Two", payloadBytes: 6000)
        var options = ImportOptions()
        let extra = source.appendingPathComponent("late.bin")
        options.afterCopy = { try? Data([1, 2, 3]).write(to: extra) }
        #expect(libraryError { try store.importItem(from: source, options: options) }?.kind == "sourceChanged")
        #expect(try store.item(key: "5006")?.title == "One")
        #expect(readText(scratch.sub("library/items/5006").appendingPathComponent("clip.mp4"))?.count == 4096)
        #expect(try store.verify(key: "5006").ok)
    }

    @Test func linksThatLeadOutOfTheItemAreNotFollowed() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let secret = scratch.url.appendingPathComponent("outside/secret.txt")
        write("TOP-SECRET-CONTENT", to: secret)
        write("neighbour", to: scratch.url.appendingPathComponent("outside/dir/file.txt"))
        let source = makeVideoItem(at: scratch.sub("src/6006"))
        write("inside", to: source.appendingPathComponent("data/real.txt"))
        let fm = FileManager.default
        try fm.createSymbolicLink(atPath: source.appendingPathComponent("leak.txt").path, withDestinationPath: secret.path)
        try fm.createSymbolicLink(atPath: source.appendingPathComponent("leak-relative.txt").path, withDestinationPath: "../../outside/secret.txt")
        try fm.createSymbolicLink(atPath: source.appendingPathComponent("leak-dir").path, withDestinationPath: scratch.url.appendingPathComponent("outside/dir").path)
        try fm.createSymbolicLink(atPath: source.appendingPathComponent("data/alias.txt").path, withDestinationPath: "real.txt")
        try fm.createSymbolicLink(atPath: source.appendingPathComponent("absolute-inside.txt").path, withDestinationPath: source.appendingPathComponent("data/real.txt").path)
        try fm.createSymbolicLink(atPath: source.appendingPathComponent("broken.txt").path, withDestinationPath: "nothing-here")
        // Out and back in again: inside by its target, not by its text.
        try fm.createSymbolicLink(atPath: source.appendingPathComponent("round-trip.txt").path, withDestinationPath: "../6006/data/real.txt")

        let store = try makeStore(scratch)
        let result = try store.importItem(from: source)
        let folder = scratch.sub("library/items/6006")
        #expect(!exists(folder.appendingPathComponent("leak.txt")))
        #expect(!exists(folder.appendingPathComponent("leak-relative.txt")))
        #expect(!exists(folder.appendingPathComponent("leak-dir")))
        #expect(!exists(folder.appendingPathComponent("broken.txt")))
        #expect(FileTree.readLink(folder.appendingPathComponent("data/alias.txt").path) == "real.txt")
        #expect(readText(folder.appendingPathComponent("data/alias.txt")) == "inside")
        // A link with an absolute text becomes a plain copy of the file it named.
        #expect(FileTree.entryKind(atPath: folder.appendingPathComponent("absolute-inside.txt").path) == .file)
        #expect(readText(folder.appendingPathComponent("absolute-inside.txt")) == "inside")
        #expect(FileTree.entryKind(atPath: folder.appendingPathComponent("round-trip.txt").path) == .file)
        #expect(result.skipped.count == 4)
        #expect(result.skipped.contains { $0.contains("leak.txt") && $0.contains("out of the item") })
        #expect(result.skipped.contains { $0.contains("broken.txt") })
        // Nothing in our copy resolves to a place outside it, and the secret is nowhere in it.
        let copyRoot = PathTools.canonical(folder)
        for entry in try FileTree.snapshot(root: folder.path).entries {
            let real = try #require(PathTools.realPath(folder.path + "/" + entry.path))
            #expect(real.hasPrefix(copyRoot + "/"))
            if entry.kind == .file { #expect(readText(URL(fileURLWithPath: real)) != "TOP-SECRET-CONTENT") }
        }
        #expect(readText(secret) == "TOP-SECRET-CONTENT")
        #expect(try store.verify(key: "6006").ok)
    }

    @Test func aSceneItemGetsAScanSummary() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try makeStore(scratch)
        try store.importItem(from: makeSceneItem(at: scratch.sub("src/7007"), title: "Forest"))
        let summary = try #require(try store.item(key: "7007")?.scanSummary)
        #expect(summary.kind == "scene")
        #expect(summary.payload.hasPrefix("scene package scene.pkg"))
        #expect(summary.propertyCount == 1)
        let scene = try #require(summary.scene)
        #expect(scene.objectCount == 2)
        #expect(scene.hasTextLayers)
        #expect(scene.scannedWithAssets == false)
        #expect(scene.packageBytes > 0)
    }

    @Test func quickVerificationRecordsSizesOnly() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try makeStore(scratch)
        var options = ImportOptions()
        options.verification = .quick
        try store.importItem(from: makeVideoItem(at: scratch.sub("src/8008")), options: options)
        #expect(try store.item(key: "8008")?.fingerprint?.hasPrefix("sizes:") == true)
        let report = try store.verify(key: "8008")
        #expect(report.ok)
        #expect(report.mode == "sizes")
    }
}

@Suite struct BaseInstallationTests {
    @Test func theBaseIsImportedWithoutTheWindowsProgramAndItsStockWallpapersAreRegistered() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let steam = FakeSteam(in: scratch)
        let depot = steam.makeBaseDepot()
        let before = try FileTree.snapshot(root: depot.path)
        let store = try makeStore(scratch, options: steam.storeOptions(free: 100 * ByteCount.gibibyte))
        #expect(LibraryStore.isBaseInstallation(depot))
        let result = try store.importBase(from: depot)
        #expect(result.key == "base")
        #expect(result.action == .imported)
        #expect(result.stockItems == 2)
        #expect(result.skipped.contains { $0.contains("bin") && $0.contains("launcher.exe") })
        let base = scratch.sub("library/base")
        #expect(exists(base.appendingPathComponent("assets/shaders/genericimage2.frag")))
        #expect(exists(base.appendingPathComponent("projects/defaultprojects/sunset/scene.pkg")))
        #expect(!exists(base.appendingPathComponent("bin")))
        #expect(!exists(base.appendingPathComponent("launcher.exe")))
        #expect(try FileTree.snapshot(root: depot.path) == before)

        let sunset = try #require(try store.item(key: "stock-sunset"))
        #expect(sunset.origin == .stock)
        #expect(sunset.kind == "scene")
        #expect(sunset.title == "Sunset")
        #expect(sunset.relativePath == "base/projects/defaultprojects/sunset")
        // A stock scene is scanned with the shared assets at hand.
        #expect(sunset.scanSummary?.scene?.scannedWithAssets == true)
        #expect(try store.item(key: "stock-waves")?.kind == "video")
        let status = try store.status()
        #expect(status.basePresent)
        #expect(status.stockCount == 2)
        #expect(status.baseFileCount == result.fileCount)
        #expect(try store.verifyBase().ok)
        #expect(try store.verify(key: "stock-sunset").ok)
        #expect(try store.importBase(from: depot).action == .unchanged)
        #expect(libraryError { try store.remove(key: "stock-sunset") }?.kind == "invalid")

        // A stock wallpaper that was damaged shows up in its own verification and in the base's.
        try Data("tampered".utf8).write(to: base.appendingPathComponent("projects/defaultprojects/waves/clip.mp4"))
        #expect(try store.verify(key: "stock-waves").ok == false)
        #expect(try store.verify(key: "stock-sunset").ok)
        #expect(try store.verifyBase().ok == false)

        try store.removeBase()
        #expect(!exists(base))
        #expect(try store.item(key: "stock-sunset")?.filesPresent == false)
        #expect(try store.status().basePresent == false)
        #expect(exists(depot.appendingPathComponent("assets/shaders/genericimage2.frag")))
    }

    @Test func aFolderWithoutShadersIsNotABase() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let steam = FakeSteam(in: scratch)
        let depot = steam.makeBaseDepot(withShaders: false)
        let store = try makeStore(scratch, options: steam.storeOptions())
        #expect(!LibraryStore.isBaseInstallation(depot))
        #expect(libraryError { try store.importBase(from: depot) }?.kind == "invalid")
        #expect(!exists(scratch.sub("library/base")))
    }

    @Test func aChangedBaseReplacesOurCopyInOneStep() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let steam = FakeSteam(in: scratch)
        let depot = steam.makeBaseDepot()
        let store = try makeStore(scratch, options: steam.storeOptions())
        try store.importBase(from: depot)
        write("// newer shader\n", to: depot.appendingPathComponent("assets/shaders/genericimage2.frag"))
        try FileManager.default.removeItem(at: depot.appendingPathComponent("projects/defaultprojects/waves"))
        let result = try store.importBase(from: depot)
        #expect(result.action == .replaced)
        #expect(result.stockItems == 1)
        #expect(readText(scratch.sub("library/base/assets/shaders/genericimage2.frag")) == "// newer shader\n")
        #expect(try store.item(key: "stock-waves")?.filesPresent == false)
        #expect(try store.verifyBase().ok)
        #expect(try FileManager.default.contentsOfDirectory(atPath: scratch.sub("library").path).filter { $0.hasPrefix(".staging") }.isEmpty)
    }
}

@Suite struct MaintenanceTests {
    @Test func removeDeletesOnlyOurCopyAndKeepsTheRecord() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let source = makeVideoItem(at: scratch.sub("src/9009"), title: "Keep me")
        let store = try makeStore(scratch)
        try store.importItem(from: source)
        try store.addFavourite(key: "9009")
        try store.remove(key: "9009")
        #expect(!exists(scratch.sub("library/items/9009")))
        #expect(exists(source.appendingPathComponent("clip.mp4")))
        let item = try #require(try store.item(key: "9009"))
        #expect(item.filesPresent == false)
        #expect(item.isFavourite)
        #expect(item.title == "Keep me")
        #expect(store.folder(of: item) == nil)
        #expect(try store.verify(key: "9009").ok == false)
        // It can be imported again.
        #expect(try store.importItem(from: source).action == .imported)
        try store.remove(key: "9009", forget: true)
        #expect(try store.item(key: "9009") == nil)
        #expect(try store.favourites().isEmpty)
        #expect(libraryError { try store.remove(key: "9009") }?.kind == "notFound")
    }

    @Test func theListsThatHoldOneIdAreNamed() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try makeStore(scratch)
        #expect(try store.wantedLists(containing: "31").isEmpty)
        try store.saveWantedList(name: "subscriptions", kind: .subscriptions, source: nil, declaredTotal: nil,
                                 entries: [WantedEntry(workshopID: "31"), WantedEntry(workshopID: "32")])
        try store.saveWantedList(name: "browser", kind: .custom, source: nil, declaredTotal: nil, entries: [WantedEntry(workshopID: "31")], append: true)
        try store.saveWantedList(name: "collection-9", kind: .collection, source: nil, declaredTotal: nil, entries: [WantedEntry(workshopID: "33")])
        let lists = try store.wantedLists(containing: "31")
        #expect(lists.map(\.name) == ["browser", "subscriptions"] && lists.map(\.kind) == [.custom, .subscriptions])
        // The counts are those of the whole list.
        #expect(lists.map(\.itemCount) == [1, 2])
        #expect(try store.wantedLists(containing: "33").map(\.name) == ["collection-9"])
        #expect(try store.wantedLists(containing: "34").isEmpty)
        // What is no Workshop id is on no list; an id is taken as it is written in an address.
        #expect(try store.wantedLists(containing: "not an id").isEmpty)
        #expect(try store.wantedLists(containing: " 31 ").map(\.name) == ["browser", "subscriptions"])
        try store.dropWanted(workshopID: "31")
        #expect(try store.wantedLists(containing: "31").isEmpty)
    }

    @Test func forgettingAWantedItemKeepsItKnown() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try makeStore(scratch)
        try store.saveWantedList(name: "subscriptions", kind: .subscriptions, source: nil, declaredTotal: nil, entries: [WantedEntry(workshopID: "31", title: "Wanted one")])
        try store.importItem(from: makeVideoItem(at: scratch.sub("src/31"), title: "Wanted one"))
        try store.remove(key: "31", forget: true)
        let item = try #require(try store.item(key: "31"))
        #expect(item.filesPresent == false)
        #expect(try store.wantedItems(list: "subscriptions").map(\.present) == [false])
    }

    @Test func verifyFindsChangedMissingAndUnexpectedFiles() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try makeStore(scratch)
        var options = ImportOptions()
        options.allowClone = false
        try store.importItem(from: makeVideoItem(at: scratch.sub("src/1100")), options: options)
        let folder = scratch.sub("library/items/1100")
        #expect(try store.verify(key: "1100").ok)

        // Same size, other bytes: only the full check sees it.
        try Data(repeating: 0x00, count: 4096).write(to: folder.appendingPathComponent("clip.mp4"))
        #expect(try store.verify(key: "1100", quick: true).ok)
        let changed = try store.verify(key: "1100")
        #expect(changed.ok == false)
        #expect(changed.problems == ["clip.mp4: the contents changed"])

        try FileManager.default.removeItem(at: folder.appendingPathComponent("preview.jpg"))
        write("stray", to: folder.appendingPathComponent("stray.txt"))
        let report = try store.verify(key: "1100", quick: true)
        #expect(report.ok == false)
        #expect(report.problems.contains("preview.jpg: missing"))
        #expect(report.problems.contains("stray.txt: not recorded at import"))
        #expect(libraryError { _ = try store.verify(key: "nope") }?.kind == "notFound")
    }

    @Test func rescanNoticesLostFoldersAdoptsNewOnesAndRereadsProjects() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try makeStore(scratch)
        try store.importItem(from: makeVideoItem(at: scratch.sub("src/1201"), title: "Lost"))
        try store.importItem(from: makeVideoItem(at: scratch.sub("src/1202"), title: "Before"))
        try FileManager.default.removeItem(at: scratch.sub("library/items/1201"))
        makeVideoItem(at: scratch.sub("library/items/1202"), title: "After")
        makeVideoItem(at: scratch.sub("library/items/1203"), title: "Dropped in by hand")
        write("x", to: scratch.sub("library/items/junk/readme.txt"))

        let summary = try store.rescan()
        #expect(summary.nowMissing == ["1201"])
        #expect(summary.adopted == ["1203"])
        #expect(summary.problems.count == 1)
        #expect(try store.item(key: "1201")?.filesPresent == false)
        #expect(try store.item(key: "1202")?.title == "After")
        let adopted = try #require(try store.item(key: "1203"))
        #expect(adopted.origin == .workshop)
        #expect(adopted.filesPresent)
        #expect(try store.verify(key: "1203").ok)
        #expect(try store.search({ var q = ItemQuery(); q.text = "dropped"; return q }()).map(\.key) == ["1203"])
        #expect(exists(scratch.sub("library/items/junk/readme.txt")))
    }

    @Test func staleStagingFoldersOfDeadProcessesAreRemoved() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try makeStore(scratch)
        // Process ids go up to 99998 on macOS; 99999 is never a live process.
        let stale = scratch.sub("library/items/.staging-99999-deadbeef")
        write("half a copy", to: stale.appendingPathComponent("clip.mp4"))
        try store.importItem(from: makeVideoItem(at: scratch.sub("src/1300")))
        #expect(!exists(stale))
    }

    @Test func theLibraryCannotLiveInsideASteamFolder() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let steam = FakeSteam(in: scratch)
        var options = LibraryStore.Options()
        options.steamGate = SteamGate(steamRoot: steam.root)
        let error = libraryError { _ = try LibraryStore(root: steam.root.appendingPathComponent("steamapps/driftglass"), options: options) }
        #expect(error?.kind == "steamAccessDenied")
        #expect(!exists(steam.root.appendingPathComponent("steamapps/driftglass")))
    }

    @Test func twoStoresOnOneRootSeeEachOther() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let first = try makeStore(scratch)
        let second = try makeStore(scratch)
        try first.importItem(from: makeVideoItem(at: scratch.sub("src/1400"), title: "Shared"))
        #expect(try second.item(key: "1400")?.title == "Shared")
        try second.addFavourite(key: "1400")
        #expect(try first.favourites().map(\.key) == ["1400"])
    }
}

@Suite struct SearchTests {
    func library(_ scratch: Scratch) throws -> LibraryStore {
        let store = try makeStore(scratch)
        try store.importItem(from: makeVideoItem(at: scratch.sub("src/101"), title: "Neon City Rain", tags: ["Video", "Cyberpunk"], rating: "Everyone", description: "slow night drive"))
        try store.importItem(from: makeSceneItem(at: scratch.sub("src/102"), title: "Тихий лес", tags: ["Scene", "Nature"]))
        try store.importItem(from: makeWebItem(at: scratch.sub("src/103"), title: "Clock 100% pure_css"))
        try store.importItem(from: makeVideoItem(at: scratch.sub("src/104"), title: "Ocean", tags: ["Video", "Nature"], rating: "Mature", payloadBytes: 9000))
        try store.saveWantedList(name: "subscriptions", kind: .subscriptions, source: nil, declaredTotal: nil,
                                 entries: [WantedEntry(workshopID: "900", title: "Not here yet: neon sign")])
        return store
    }

    func keys(_ store: LibraryStore, _ configure: (inout ItemQuery) -> Void) throws -> [String] {
        var query = ItemQuery()
        configure(&query)
        return try store.search(query).map(\.key)
    }

    @Test func textSearchFindsWordsPrefixesAndOtherScripts() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try library(scratch)
        #expect(try keys(store) { $0.text = "neon" }.sorted() == ["101", "900"])
        #expect(try keys(store) { $0.text = "NEO cit" } == ["101"])
        #expect(try keys(store) { $0.text = "drive" } == ["101"])          // description
        #expect(try keys(store) { $0.text = "cyberpunk" } == ["101"])      // tag
        #expect(try keys(store) { $0.text = "лес" } == ["102"])
        #expect(try keys(store) { $0.text = "ТИХ" } == ["102"])
        #expect(try keys(store) { $0.text = "102" } == ["102"])            // the key itself
        #expect(try keys(store) { $0.text = "nothing like this" }.isEmpty)
        #expect(try keys(store) { $0.text = "   " }.count == 5)
    }

    @Test func filtersCombine() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try library(scratch)
        try store.addFavourite(key: "104")
        try store.createCollection(name: "Calm")
        try store.addToCollection(name: "Calm", keys: ["102", "104"])
        #expect(try keys(store) { $0.kinds = ["video"] } == ["101", "104"])
        #expect(try keys(store) { $0.kinds = ["video", "web"]; $0.sort = .title } == ["103", "101", "104"])
        #expect(try keys(store) { $0.tags = ["nature"] } == ["104", "102"])
        #expect(try keys(store) { $0.tags = ["Nature", "Video"] } == ["104"])
        #expect(try keys(store) { $0.favourite = true } == ["104"])
        #expect(try keys(store) { $0.collection = "calm" } == ["104", "102"])
        #expect(try keys(store) { $0.ratings = ["mature"] } == ["104"])
        #expect(try keys(store) { $0.presence = .missing } == ["900"])
        #expect(try keys(store) { $0.presence = .present }.count == 4)
        #expect(try keys(store) { $0.origin = .workshop; $0.kinds = ["scene"] } == ["102"])
        #expect(try keys(store) { $0.text = "neon"; $0.presence = .present } == ["101"])
        #expect(try keys(store) { $0.sort = .size; $0.limit = 1 } == ["104"])
        #expect(try keys(store) { $0.sort = .title; $0.limit = 2; $0.offset = 1 }.count == 2)
        #expect(try store.tagCounts().first { $0.tag.lowercased() == "nature" }?.count == 2)
    }

    @Test(arguments: [
        "\"", "\"\"", "neon\" OR \"ocean", "title:neon", "NEAR(neon rain)", "*", "-", "neon AND", "((((", "neon*", "^neon",
        "{title description}: neon", "a\u{0}b", "';DROP TABLE items;--", "\\", "%", "_", "💥", "neon NOT rain", "\u{202E}txt.exe",
    ])
    func hostileSearchTextIsOnlyEverText(_ text: String) throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try library(scratch)
        var query = ItemQuery()
        query.text = text
        let found = try store.search(query).map(\.key)
        // Operators are words here: "neon OR ocean" needs all three words, and there is no such item.
        if text.contains("OR") || text.contains("NOT") || text.contains("AND") { #expect(found.isEmpty || found == ["101"]) }
        if text == "%" { #expect(found == ["103"]) }      // a literal per cent sign, not "everything"
        if text == "_" { #expect(found == ["103"]) }
        if text == "*" || text == "-" || text == "((((" { #expect(found.isEmpty) }
        // The table is still there and still has every row.
        #expect(try store.search().count == 5)
    }

    @Test func veryLongSearchTextIsCut() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try library(scratch)
        var query = ItemQuery()
        query.text = String(repeating: "neon ", count: 20_000)
        #expect(try store.search(query).map(\.key).sorted() == ["101", "900"])
        query.text = String(repeating: "x", count: 100_000)
        #expect(try store.search(query).isEmpty)
        #expect(LibraryStore.ftsQuery("a b") == "\"a\"* \"b\"*")
        #expect(LibraryStore.ftsQuery("!!!") == nil)
        #expect(LibraryStore.likePattern("50%_\\") == "%50\\%\\_\\\\%")
    }
}

@Suite struct OrganisingTests {
    @Test func favouritesKeepTheirOrder() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try makeStore(scratch)
        for id in ["3", "1", "2"] { try store.importItem(from: makeVideoItem(at: scratch.sub("src/\(id)"), title: "Item \(id)")) }
        #expect(try store.addFavourite(key: "2"))
        #expect(try store.addFavourite(key: "3"))
        #expect(try store.addFavourite(key: "2") == false)
        #expect(try store.favourites().map(\.key) == ["2", "3"])
        #expect(try store.removeFavourite(key: "2"))
        #expect(try store.removeFavourite(key: "2") == false)
        #expect(try store.addFavourite(key: "1"))
        #expect(try store.favourites().map(\.key) == ["3", "1"])
        #expect(libraryError { try store.addFavourite(key: "unknown") }?.kind == "notFound")
    }

    @Test func collectionsCanBeCreatedFilledRenamedAndDeleted() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try makeStore(scratch)
        for id in ["1", "2", "3"] { try store.importItem(from: makeVideoItem(at: scratch.sub("src/\(id)"))) }
        try store.createCollection(name: " Evening ")
        #expect(libraryError { try store.createCollection(name: "evening") }?.kind == "invalid")
        #expect(libraryError { try store.createCollection(name: "  ") }?.kind == "invalid")
        #expect(try store.addToCollection(name: "Evening", keys: ["3", "1"]) == 2)
        #expect(try store.addToCollection(name: "evening", keys: ["1", "2"]) == 1)
        #expect(try store.items(inCollection: "Evening").map(\.key) == ["3", "1", "2"])
        #expect(libraryError { try store.addToCollection(name: "Evening", keys: ["nope"]) }?.kind == "notFound")
        #expect(libraryError { try store.addToCollection(name: "Morning", keys: ["1"]) }?.kind == "notFound")
        #expect(try store.removeFromCollection(name: "Evening", keys: ["1", "1"]) == 1)
        try store.renameCollection(from: "Evening", to: "Night")
        #expect(try store.collections().map(\.name) == ["Night"])
        #expect(try store.collections().first?.itemCount == 2)
        try store.createCollection(name: "Other")
        #expect(libraryError { try store.renameCollection(from: "Other", to: "night") }?.kind == "invalid")
        try store.deleteCollection(name: "Night")
        #expect(try store.collections().map(\.name) == ["Other"])
        #expect(try store.search().count == 3)
    }

    @Test func historyIsNewestFirstAndBounded() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try makeStore(scratch)
        try store.importItem(from: makeVideoItem(at: scratch.sub("src/1"), title: "One"))
        try store.importItem(from: makeVideoItem(at: scratch.sub("src/2"), title: "Two"))
        try store.recordApplied(key: "1", display: "1", at: Date(timeIntervalSince1970: 1000))
        try store.recordApplied(key: "2", at: Date(timeIntervalSince1970: 3000))
        try store.recordApplied(key: "1", at: Date(timeIntervalSince1970: 2000))
        let entries = try store.history()
        #expect(entries.map(\.itemKey) == ["2", "1", "1"])
        #expect(entries.first?.title == "Two")
        #expect(entries.last?.display == "1")
        #expect(try store.history(limit: 1).count == 1)
        #expect(libraryError { try store.recordApplied(key: "zzz") }?.kind == "notFound")
        for index in 0..<(LibraryStore.maximumHistoryEntries + 5) {
            try store.recordApplied(key: "1", at: Date(timeIntervalSince1970: Double(10_000 + index)))
        }
        #expect(try store.status().historyCount == LibraryStore.maximumHistoryEntries)
        try store.clearHistory()
        #expect(try store.history().isEmpty)
    }

    @Test func settingsRoundTripAndAreChecked() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try makeStore(scratch)
        try store.importItem(from: makeWebItem(at: scratch.sub("src/1")))
        let defaults = try store.settings(key: "1")
        #expect(defaults.properties.isEmpty)
        #expect(defaults.volume == nil)
        #expect(defaults.networkAllowed == false)       // outside network is off unless the owner turns it on
        var settings = defaults
        settings.properties = ["schemecolor": .string("0.2 0.4 1"), "speed": .number(1.5), "clock": .bool(true)]
        settings.volume = 0.25
        settings.networkAllowed = true
        try store.saveSettings(settings)
        let stored = try store.settings(key: "1")
        #expect(stored.properties == settings.properties)
        #expect(stored.volume == 0.25)
        #expect(stored.networkAllowed)
        settings.volume = 1.5
        #expect(libraryError { try store.saveSettings(settings) }?.kind == "invalid")
        #expect(libraryError { try store.saveSettings(ItemSettings(itemKey: "ghost")) }?.kind == "notFound")
        try store.resetSettings(key: "1")
        #expect(try store.settings(key: "1").networkAllowed == false)
        #expect(PropertyValue.parse("true") == .bool(true))
        #expect(PropertyValue.parse("12.5") == .number(12.5))
        #expect(PropertyValue.parse("\"12\"") == .string("12"))
        #expect(PropertyValue.parse("0 0.5 1") == .string("0 0.5 1"))
    }
}
