import Foundation
import Testing
@testable import LibraryKit

// Regression tests for the review of the window app on top of the library (increment 3): what the
// library had to learn so that the window can do the right thing.

/// A process id that no process has: looked for from the top of the range macOS uses.
private func deadProcessID() -> Int32 {
    var candidate: Int32 = 99_990
    while candidate > 90_000 {
        if kill(candidate, 0) != 0, errno == ESRCH { return candidate }
        candidate -= 1
    }
    return candidate
}

@Suite struct FolderNameRuleTests {
    private var confirmed: ImportOptions {
        var options = ImportOptions()
        options.folderNameRule = .confirmed
        return options
    }

    @Test func aPersonalFolderNamedWithDigitsIsALocalItem() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try makeStore(scratch)
        let first = try store.importItem(from: makeVideoItem(at: scratch.sub("Мои ролики/2024"), title: "Отпуск"), options: confirmed)
        #expect(first.key.hasPrefix("local-"))
        #expect(first.notes.count == 1 && first.notes.first?.contains("imported as a local item") == true)
        let row = try #require(try store.item(key: first.key))
        #expect(row.origin == .local && row.workshopID == nil && row.title == "Отпуск")
        #expect(try store.item(key: "2024") == nil)
        #expect(try store.knownWorkshopIDs().isEmpty)

        // The same name from another place is another wallpaper, not a replacement.
        let second = try store.importItem(from: makeVideoItem(at: scratch.sub("Другое/2024"), title: "Зима"), options: confirmed)
        #expect(second.key.hasPrefix("local-") && second.key != first.key && second.action == .imported)
        #expect(try store.search().map(\.title).sorted() == ["Зима", "Отпуск"])

        // Imported again from the same place, it keeps its key.
        #expect(try store.importItem(from: scratch.sub("Мои ролики/2024"), options: confirmed).action == .unchanged)
        #expect(try store.importItem(from: scratch.sub("Мои ролики/2024"), options: confirmed).key == first.key)
        // The same holds for a folder named item_<digits>.
        #expect(try store.importItem(from: makeVideoItem(at: scratch.sub("x/item_557")), options: confirmed).key.hasPrefix("local-"))
    }

    @Test func aNameIsAnIdWhenTheProjectOrTheLayoutAgrees() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try makeStore(scratch)
        // project.json names the same id.
        let byProject = try store.importItem(from: makeVideoItem(at: scratch.sub("src/777"), workshopID: "777"), options: confirmed)
        #expect(byProject.key == "777" && byProject.notes.isEmpty)
        #expect(try store.item(key: "777")?.origin == .workshop)
        // A copy of a Steam library on another disk, or what SteamCMD leaves: the layout says it.
        let byLayout = try store.importItem(from: makeVideoItem(at: scratch.sub("backup/steamapps/workshop/content/431960/555")), options: confirmed)
        #expect(byLayout.key == "555")
        let byDepotLayout = try store.importItem(from: makeVideoItem(at: scratch.sub("backup/steamapps/content/app_431960/item_556")), options: confirmed)
        #expect(byDepotLayout.key == "556")
        // Another application's folder with the same shape is not a download of this one.
        #expect(try store.importItem(from: makeVideoItem(at: scratch.sub("backup/steamapps/workshop/content/999/558")), options: confirmed).key.hasPrefix("local-"))
        // The id given outright still wins.
        var explicit = confirmed
        explicit.workshopID = "559"
        #expect(try store.importItem(from: makeVideoItem(at: scratch.sub("src/whatever")), options: explicit).key == "559")
        // project.json naming another id than the folder: the folder name does not count, the
        // project's id does (the rule for folders with any name).
        let other = try store.importItem(from: makeVideoItem(at: scratch.sub("src/1234"), workshopID: "4321"), options: confirmed)
        #expect(other.key == "4321")
    }

    @Test func theCommandKeepsItsDocumentedRule() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try makeStore(scratch)
        #expect(ImportOptions().folderNameRule == .trusted)
        #expect(try store.importItem(from: makeVideoItem(at: scratch.sub("src/2024"))).key == "2024")
    }
}

@Suite struct RecoveryTests {
    @Test func whatAKilledImportLeftIsRemovedAndACompleteFolderIsAdopted() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try makeStore(scratch)
        try store.importItem(from: makeVideoItem(at: scratch.sub("src/keep"), title: "Kept"))
        let items = scratch.sub("library/items")
        let dead = deadProcessID()

        // Half a copy of a process that is gone, in both places an import stages in, and a folder
        // a removal had moved aside.
        write(Data(repeating: 1, count: 5000), to: items.appendingPathComponent(".staging-\(dead)-aaaa1111/clip.mp4"))
        write(Data(repeating: 1, count: 5000), to: scratch.sub("library").appendingPathComponent(".staging-\(dead)-bbbb2222/assets/x.bin"))
        write(Data(repeating: 1, count: 10), to: items.appendingPathComponent(".trash-\(dead)-cccc3333/project.json"))
        // Staging of processes that are alive stays: this one and launchd.
        write(Data(repeating: 1, count: 10), to: items.appendingPathComponent(".staging-\(getpid())-dddd4444/clip.mp4"))
        write(Data(repeating: 1, count: 10), to: items.appendingPathComponent(".staging-1-eeee5555/clip.mp4"))
        // An item folder that was moved into place and never recorded, one named like a Workshop
        // id, and something that is no item.
        let orphan = "local-" + UUID().uuidString.lowercased()
        makeVideoItem(at: items.appendingPathComponent(orphan), title: "Orphan", payloadBytes: 3000)
        makeVideoItem(at: items.appendingPathComponent("4321"), title: "By id")
        write("x", to: items.appendingPathComponent("junk/readme.txt"))

        let summary = try store.recoverLeftovers()
        #expect(summary.removed == ["items/.staging-\(dead)-aaaa1111", "items/.trash-\(dead)-cccc3333", ".staging-\(dead)-bbbb2222"])
        #expect(summary.adopted == ["4321", orphan])
        #expect(summary.problems == ["items/junk: not an item folder; left alone"])
        #expect(!summary.isEmpty)
        #expect(!exists(items.appendingPathComponent(".staging-\(dead)-aaaa1111")))
        #expect(!exists(scratch.sub("library/.staging-\(dead)-bbbb2222")))
        #expect(exists(items.appendingPathComponent(".staging-\(getpid())-dddd4444")))
        #expect(exists(items.appendingPathComponent(".staging-1-eeee5555")))
        #expect(exists(items.appendingPathComponent("junk/readme.txt")))

        let adopted = try #require(try store.item(key: orphan))
        #expect(adopted.origin == .local && adopted.filesPresent && adopted.title == "Orphan" && adopted.sizeBytes > 3000)
        #expect(try store.item(key: "4321")?.origin == .workshop)
        #expect(try store.verify(key: orphan).ok)
        #expect(try store.search(ItemQuery()).map(\.title).sorted() == ["By id", "Kept", "Orphan"])
        // The item that was there is as it was.
        #expect(try store.verify(key: try #require(try store.search().first { $0.title == "Kept" }).key).ok)

        // Nothing left to do: nothing is said.
        let again = try store.recoverLeftovers()
        #expect(again.isEmpty && again.removed.isEmpty && again.adopted.isEmpty)
    }

    @Test func nothingIsTouchedWhileAnotherProcessImports() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try makeStore(scratch)
        let items = scratch.sub("library/items")
        let dead = deadProcessID()
        write(Data(count: 10), to: items.appendingPathComponent(".staging-\(dead)-aaaa1111/clip.mp4"))
        makeVideoItem(at: items.appendingPathComponent("local-being-written"), title: "Half recorded")

        // Another importer holds the library's import lock.
        let holder = try LibraryStore.lockFile(store.paths.lockFile, timeout: 1, what: "test")
        #expect(libraryError { try store.recoverLeftovers() }?.kind == "busy")
        #expect(exists(items.appendingPathComponent(".staging-\(dead)-aaaa1111")))
        #expect(try store.item(key: "local-being-written") == nil)
        close(holder)
        #expect(try store.recoverLeftovers().adopted == ["local-being-written"])
    }
}

/// A flag a closure can set from another thread.
private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var raised = false
    var value: Bool {
        get { lock.withLock { raised } }
        set { lock.withLock { raised = newValue } }
    }
}

@Suite struct FileWorkTests {
    @Test func theStoreSaysWhileItWritesFiles() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try makeStore(scratch)
        #expect(!store.isWritingFiles)
        let seenDuringCopy = Flag()
        var options = ImportOptions()
        options.afterCopy = { [store] in seenDuringCopy.value = store.isWritingFiles }
        try store.importItem(from: makeVideoItem(at: scratch.sub("src/1")), options: options)
        #expect(seenDuringCopy.value)
        #expect(!store.isWritingFiles)
        // An import that is refused has ended as well.
        var tight = ImportOptions()
        tight.workshopID = "not an id"
        #expect(libraryError { try store.importItem(from: scratch.sub("src/1"), options: tight) } != nil)
        try store.remove(key: "1")
        #expect(!store.isWritingFiles)
    }
}

@Suite struct AppQueriesTests {
    @Test func anItemIsFoundByItsPlaceInTheLibrary() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let steam = FakeSteam(in: scratch)
        steam.makeBaseDepot()
        makeVideoItem(at: steam.baseDepotFolder().appendingPathComponent("projects/extras/waves"), title: "Other waves")
        let store = try makeStore(scratch, options: steam.storeOptions())
        try store.importBase(from: steam.baseDepotFolder())
        try store.importItem(from: makeVideoItem(at: scratch.sub("src/100")))
        #expect(try store.item(relativePath: "items/100")?.key == "100")
        #expect(try store.item(relativePath: "base/projects/defaultprojects/waves")?.key == "stock-waves")
        // A stock wallpaper outside the default group has the group in its key.
        #expect(try store.item(relativePath: "base/projects/extras/waves")?.key == "stock-extras-waves")
        #expect(try store.item(relativePath: "base/projects/waves") == nil)
        #expect(try store.item(relativePath: "items/101") == nil)
    }

    @Test func whatTheOwnerMadeForAnItemCanBeAsked() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try makeStore(scratch)
        for id in ["1", "2", "3", "4"] { try store.importItem(from: makeVideoItem(at: scratch.sub("src/\(id)"))) }
        #expect(try store.keysWithSettings().isEmpty)
        try store.saveSettings(ItemSettings(itemKey: "1", properties: ["speed": .number(4)]))
        try store.saveSettings(ItemSettings(itemKey: "2", volume: 0))
        try store.saveSettings(ItemSettings(itemKey: "3", networkAllowed: true))
        // A row that holds nothing but defaults (after a reset of every value) is not a setting.
        try store.saveSettings(ItemSettings(itemKey: "4"))
        #expect(try store.keysWithSettings() == ["1", "2", "3"])

        try store.createCollection(name: "Вечер")
        try store.createCollection(name: "ночь")
        try store.addToCollection(name: "ночь", keys: ["1", "2"])
        try store.addToCollection(name: "Вечер", keys: ["1"])
        #expect(try store.collectionNames(holding: "1") == ["Вечер", "ночь"])
        #expect(try store.collectionNames(holding: "2") == ["ночь"])
        #expect(try store.collectionNames(holding: "3").isEmpty)
    }
}

@Suite struct NamedFolderImportTests {
    @Test func aPassForOneFolderAppliesTheBridgesDecisionToIt() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let steam = FakeSteam(in: scratch)
        makeVideoItem(at: steam.workshopFolder("801"), title: "Finished")
        makeVideoItem(at: steam.workshopFolder("802"), title: "Not asked for")
        // The base depot: its files stopped changing 200 s ago and Steam logged no end.
        let depot = steam.makeBaseDepot(logEnd: false)
        let store = try makeStore(scratch, options: steam.storeOptions())
        var importer = SteamImporter(store: store, bridge: steam.bridge(later: 200))

        let refused = importer.pass(requireStable: false, onlyPaths: [depot.path]).events
        #expect(refused.map(\.kind) == [.waiting] && refused.first?.isBase == true)
        #expect(refused.first?.detail.contains("no end of the download is logged") == true)
        #expect(try !store.status().basePresent)
        #expect(try store.search().isEmpty)

        // An item named by its folder is imported; the others are left alone, the base too.
        let taken = importer.pass(requireStable: false, onlyPaths: [steam.workshopFolder("801").path]).events
        #expect(taken.map(\.kind) == [.imported] && taken.first?.workshopID == "801")
        #expect(try store.search().map(\.key) == ["801"])
        #expect(try !store.status().basePresent)

        // After the long quiet period the depot is taken, and marked as provisional.
        var later = SteamImporter(store: store, bridge: steam.bridge(later: 3700))
        let provisional = later.pass(requireStable: false, onlyPaths: [depot.path]).events
        #expect(provisional.map(\.kind) == [.imported] && provisional.first?.detail.contains("provisional") == true)
        #expect(try store.baseProvisional() != nil)
        #expect(try store.item(key: "802") == nil)

        // A copy the owner removed comes back when its folder is named.
        try store.remove(key: "801")
        #expect(importer.pass(requireStable: false).events.first { $0.workshopID == "801" }?.kind == .skipped)
        #expect(importer.pass(requireStable: false, onlyPaths: [steam.workshopFolder("801").path]).events.map(\.kind) == [.imported])
        // A folder that is no download of the bridge gives no event at all.
        #expect(importer.pass(requireStable: false, onlyPaths: [scratch.sub("elsewhere").path]).events.isEmpty)
    }
}
