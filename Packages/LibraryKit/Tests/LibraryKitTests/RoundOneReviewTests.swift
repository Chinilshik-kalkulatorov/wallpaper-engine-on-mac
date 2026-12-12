import CryptoKit
import Foundation
import Testing
import LibraryCLI
@testable import LibraryKit

// What the review of round 1 found, one test for each fix. Everything is invented: application
// cache files are synthetic, Steam roots are temporary folders, pages are written here, and no
// request leaves the process.

// MARK: The row helper

@Suite struct RowReviewTests {
    /// Moves `relative` (a folder of the fake root) out of the root and puts a link in its place.
    func linkOut(_ steam: FakeRowSteam, _ relative: String) throws -> URL {
        let inside = steam.root.appendingPathComponent(relative)
        let outside = steam.scratch.url.appendingPathComponent("outside-" + relative.replacingOccurrences(of: "/", with: "-"))
        try FileManager.default.moveItem(at: inside, to: outside)
        try FileManager.default.createSymbolicLink(atPath: inside.path, withDestinationPath: outside.path)
        return outside
    }

    @Test func unpatchNeverDeletesALauncherOutsideTheRootItWasGiven() throws {
        // The folder that holds the launcher, its parent and the whole steamapps folder as links
        // to places outside the root: the launcher there stays, whatever the entry says.
        for linked in ["steamapps/common/wallpaper_engine", "steamapps/common", "steamapps"] {
            for patchedFirst in [false, true] {
                let scratch = Scratch("rowrv")
                defer { scratch.remove() }
                let steam = FakeRowSteam(scratch)
                if patchedFirst { #expect(steam.gate().patch().result == .patched) }
                let outside = try linkOut(steam, linked)
                var launcher = outside
                for part in SteamRowGate.launcherRelativePath.dropFirst(linked.count + 1).split(separator: "/") { launcher.appendPathComponent(String(part)) }
                if !patchedFirst { write("#!/bin/sh\n# somebody's launcher outside the root\n", to: launcher) }
                let before = try Data(contentsOf: launcher)
                let appInfo = try Data(contentsOf: steam.appInfoURL)
                let backups = steam.backups

                let report = steam.gate(now: Date(timeIntervalSince1970: 1_800_000_500)).unpatch()
                #expect(report.result == .failed && report.exitCode == 1, "\(linked) patched \(patchedFirst): \(report)")
                #expect(report.detail?.contains("launcher") == true)
                #expect(exists(launcher), "\(linked) patched \(patchedFirst): the launcher outside the root is gone")
                #expect(try Data(contentsOf: launcher) == before)
                // Nothing else was written either: the entry is as it was, and no backup was made.
                #expect(try Data(contentsOf: steam.appInfoURL) == appInfo && steam.backups == backups)
                #expect(report.patched == patchedFirst)
                // And a patch does not write there.
                try? FileManager.default.removeItem(at: launcher)
                let patch = steam.gate().patch()
                #expect(patch.result == .failed || patch.result == .notInstalled, "\(linked): \(patch)")
                #expect(!exists(launcher), "\(linked): a launcher was written outside the root")
            }
        }
    }

    @Test func aStaleDigestInAnotherEntryStaysAsItIsAndThePatchHolds() throws {
        let scratch = Scratch("rowrv")
        defer { scratch.remove() }
        var bytes = SyntheticAppInfo().standardFile()
        let sound = try AppInfoFile(bytes: bytes)
        // Entry 10 carries a binary SHA-1 that is not the SHA-1 of its key-values.
        let other = try #require(sound.entry(10))
        bytes[other.offset + 50] ^= 0xFF
        let steam = FakeRowSteam(scratch, appInfo: bytes)
        #expect(try AppInfoFile(bytes: bytes).entriesWithWrongDigest() == [10])

        let first = steam.gate().patch()
        #expect(first.result == .patched && first.exitCode == 0 && first.detail == nil, "\(first)")
        let expected = try #require(try AppInfoRowPatch.patch(try AppInfoFile(bytes: bytes), executable: "launch-driftglass.sh"))
        #expect(try Data(contentsOf: steam.appInfoURL) == Data(expected.bytes) && steam.backups.count == 1)
        // The other entry is byte for byte what it was, stale digest included.
        let after = try AppInfoFile(data: try Data(contentsOf: steam.appInfoURL))
        #expect(after.entriesWithWrongDigest() == [10])
        let otherAfter = try #require(after.entry(10))
        #expect(Array(after.bytes[otherAfter.range]) == Array(bytes[other.range]))
        // No second write on the next run, and the undo gives the file of before.
        #expect(steam.gate().patch().result == .already && steam.backups.count == 1)
        #expect(steam.gate(now: Date(timeIntervalSince1970: 1_800_000_100)).unpatch().result == .unpatched)
        #expect(try Data(contentsOf: steam.appInfoURL) == Data(bytes))
    }

    @Test func aPatchThatIsRefusedWritesNoLauncherEither() throws {
        // A key missing from the string table: found before the launcher is written.
        for missing in ["osextended", "2"] {
            let scratch = Scratch("rowrv")
            defer { scratch.remove() }
            var synthetic = SyntheticAppInfo()
            synthetic.strings.removeAll { $0 == missing }
            let steam = FakeRowSteam(scratch, appInfo: synthetic.standardFile())
            let before = steam.everything()
            for running in [false, true] {
                let report = steam.gate(running: running).patch()
                #expect(report.result == .formatChanged && report.exitCode == 5 && report.launcher == .missing, "\(missing) running \(running): \(report)")
                #expect(steam.everything() == before && steam.backups.isEmpty && !exists(steam.launcherURL))
            }
        }
        // The folder of the application cache is a link to a folder elsewhere.
        let scratch = Scratch("rowrv")
        defer { scratch.remove() }
        let steam = FakeRowSteam(scratch)
        let outside = try linkOut(steam, "appcache")
        let bytes = try Data(contentsOf: outside.appendingPathComponent("appinfo.vdf"))
        let report = steam.gate().patch()
        #expect(report.result == .failed && report.launcher == .missing && !exists(steam.launcherURL) && steam.backups.isEmpty, "\(report)")
        #expect(try Data(contentsOf: outside.appendingPathComponent("appinfo.vdf")) == bytes)
        #expect(try FileManager.default.contentsOfDirectory(atPath: outside.path) == ["appinfo.vdf"])
    }

    @Test func whatACutRunLeftUnderATemporaryNameIsRemoved() throws {
        let scratch = Scratch("rowrv")
        defer { scratch.remove() }
        let steam = FakeRowSteam(scratch)
        let appInfoLeftover = URL(fileURLWithPath: steam.appInfoURL.path + ".driftglass-tmp")
        let launcherLeftover = URL(fileURLWithPath: steam.launcherURL.path + ".driftglass-tmp")
        func leave() {
            write("half a file", to: appInfoLeftover)
            write("half a launcher", to: launcherLeftover)
        }
        leave()
        // A status only reads.
        #expect(steam.gate().status().result == .ok && exists(appInfoLeftover) && exists(launcherLeftover))
        // An undo that has nothing to undo still tidies up.
        let original = try Data(contentsOf: steam.appInfoURL)
        #expect(steam.gate().unpatch().result == .already)
        #expect(!exists(appInfoLeftover) && !exists(launcherLeftover))
        #expect(try Data(contentsOf: steam.appInfoURL) == original)
        // While a client runs the one next to the application cache is left alone.
        leave()
        #expect(steam.gate(running: true).patch().result == .steamRunning)
        #expect(exists(appInfoLeftover) && !exists(launcherLeftover))
        // A patch that is already in place tidies up as well.
        #expect(steam.gate().patch().result == .patched && !exists(appInfoLeftover))
        leave()
        #expect(steam.gate().patch().result == .already && !exists(appInfoLeftover) && !exists(launcherLeftover))
        // Something that is not a regular file under that name is not ours to remove.
        try FileManager.default.createDirectory(at: appInfoLeftover, withIntermediateDirectories: true)
        #expect(steam.gate().patch().result == .already && exists(appInfoLeftover))
    }

    @Test func severalBackupsOfOneSecondKeepTheirOrderAndTheNewestThreeStay() throws {
        let scratch = Scratch("rowrv")
        defer { scratch.remove() }
        let steam = FakeRowSteam(scratch)
        let moment = Date(timeIntervalSince1970: 1_800_000_000)
        var made: [String] = []
        var before: [Data] = []
        for round in 0..<6 {
            before.append(try Data(contentsOf: steam.appInfoURL))
            let report = round % 2 == 0 ? steam.gate(now: moment).patch() : steam.gate(now: moment).unpatch()
            made.append((try #require(report.backup) as NSString).lastPathComponent)
            // Never more than three, and always the newest ones, in the order they were made.
            #expect(steam.backups.count == min(round + 1, 3), "after write \(round + 1): \(steam.backups)")
            #expect(Set(steam.backups) == Set(made.suffix(3)), "after write \(round + 1): \(steam.backups) of \(made)")
        }
        #expect(made == ["appinfo-20270115T080000Z-40000001.vdf"] + (2...6).map { "appinfo-20270115T080000Z-40000001-\($0).vdf" })
        // Each one holds the file as it was before its write.
        for (index, name) in made.enumerated().suffix(3) {
            #expect(try Data(contentsOf: steam.support.appendingPathComponent("steam-backup/\(name)")) == before[index], "\(name)")
        }
        // A later second starts its own count; nothing of a write stays under a working name.
        let later = steam.gate(now: moment.addingTimeInterval(1)).patch()
        #expect(later.backup?.hasSuffix("appinfo-20270115T080001Z-40000001.vdf") == true && steam.backups.count == 3)
        #expect(Set(steam.backups) == Set(made.suffix(2) + ["appinfo-20270115T080001Z-40000001.vdf"]))
        let all = try FileManager.default.contentsOfDirectory(atPath: steam.support.appendingPathComponent("steam-backup").path)
        #expect(all.filter { $0.hasSuffix(".writing") }.isEmpty)

        #expect(SteamRowGate.backupOrder("appinfo-20270115T080000Z-40000001.vdf")?.counter == 1)
        #expect(SteamRowGate.backupOrder("appinfo-20270115T080000Z-40000001-12.vdf")?.counter == 12)
        #expect(SteamRowGate.backupOrder("appinfo-20270115T080000Z-40000001-12.vdf")?.stamp == "20270115T080000Z")
        for other in ["patch-record.json", "appinfo-.vdf", "appinfo-20270115T080000Z-x.vdf", "appinfo-20270115T080000Z-1-1.vdf", "appinfo-short-1.vdf", "appinfo-20270115T080000Z-1.vdf.writing"] {
            #expect(SteamRowGate.backupOrder(other) == nil, "\(other)")
        }
    }

    @Test func withoutItsRecordTheUndoStillTakesAwayOnlyWhatThePatchAdded() throws {
        let synthetic = SyntheticAppInfo()
        // Valve's own record already lists macOS, without an extended list: the patch adds the
        // extended list and the launch entry, and nothing of `oslist` is ours.
        let valves = synthetic.standardFile(wallpaper: synthetic.wallpaperTree(oslist: "windows,macos"))
        do {
            let scratch = Scratch("rowrv")
            defer { scratch.remove() }
            let steam = FakeRowSteam(scratch, appInfo: valves)
            #expect(steam.gate().patch().result == .patched)
            let record = steam.support.appendingPathComponent("steam-backup/patch-record.json")
            #expect(exists(record))
            try FileManager.default.removeItem(at: record)
            // The backup of before the patch says what the patch added.
            let undone = steam.gate(now: Date(timeIntervalSince1970: 1_800_000_100)).unpatch()
            #expect(undone.result == .unpatched && undone.detail == nil, "\(undone)")
            #expect(try Data(contentsOf: steam.appInfoURL) == Data(valves))
        }
        // Neither record nor backup: the launch entry and the patch's osextended go, oslist stays, and it is said.
        for original in [valves, synthetic.standardFile()] {
            let scratch = Scratch("rowrv")
            defer { scratch.remove() }
            let steam = FakeRowSteam(scratch, appInfo: original)
            #expect(steam.gate().patch().result == .patched)
            try FileManager.default.removeItem(at: steam.support.appendingPathComponent("steam-backup"))
            let undone = steam.gate(now: Date(timeIntervalSince1970: 1_800_000_100)).unpatch()
            #expect(undone.result == .unpatched && undone.exitCode == 0 && undone.detail?.contains("oslist was left as it is") == true, "\(undone)")
            let file = try AppInfoFile(data: try Data(contentsOf: steam.appInfoURL))
            #expect(try AppInfoRowPatch.state(of: file, executable: "launch-driftglass.sh").patched == false && file.entriesWithWrongDigest().isEmpty)
            let entry = try #require(file.entry(431_960))
            let common = try #require(try file.tree(of: entry)[0].children?.first { file.keyName($0.key) == "common" }?.children)
            #expect(common.first { file.keyName($0.key) == "oslist" }?.text == "windows,macos")
            #expect(!common.contains { file.keyName($0.key) == "osextended" })
            // Where the macos of oslist was Valve's, that is the file of before, byte for byte.
            if original == valves { #expect(file.bytes == valves) }
        }
        // A record of another change number is not believed, and a backup of another change number is no reference.
        let scratch = Scratch("rowrv")
        defer { scratch.remove() }
        let steam = FakeRowSteam(scratch)
        #expect(steam.gate().patch().result == .patched)
        let folder = steam.support.appendingPathComponent("steam-backup")
        try FileManager.default.removeItem(at: folder.appendingPathComponent("patch-record.json"))
        let backup = folder.appendingPathComponent(try #require(steam.backups.first))
        var older = SyntheticAppInfo()
        older.strings.append("unused")
        write(Data(older.file([older.entry(appID: 431_960, change: 39_999_999, tree: older.wallpaperTree())])), to: backup)
        #expect(steam.gate(now: Date(timeIntervalSince1970: 1_800_000_100)).unpatch().detail?.contains("oslist was left as it is") == true)
    }

    @Test func anUnreadableProcessTableCountsAsARunningClient() {
        #expect(ProcessList.steamClientIsRunning(list: { nil }))
        #expect(ProcessList.steamClientIsRunning(list: { ["launchd", "steam_osx", "Finder"] }))
        #expect(!ProcessList.steamClientIsRunning(list: { [] }))
        #expect(!ProcessList.steamClientIsRunning(list: { ["launchd", "steam_osx_helper", "Steam Helper"] }))
        // The real table reads on this Mac.
        #expect(ProcessList.readNames() != nil && ProcessList.names().count > 5)
    }

    @Test func theLauncherWaitsByTheClockAndEndsItsOpener() {
        let text = SteamRowGate.launcherText(bundle: "/Applications/Invented.app", contentLog: "/invented/Steam/logs/content_log.txt")
        #expect(text.contains("deadline=$(( $(/bin/date +%s) + 10 ))") && text.contains("kill -KILL \"$OPENER\" 2>/dev/null"))
        // No count of rounds is left in it.
        #expect(!text.contains("waited"))
    }
}

// MARK: The client's Workshop

@Suite struct ClientReviewTests {
    static let manifestPath = "steamapps/workshop/appworkshop_431960.acf"

    @Test func aManifestThatIsEmptyZeroFilledOrOnlyAHeadEndsNothing() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let steam = FakeSteam(in: scratch)
        let store = try makeStore(scratch, options: steam.storeOptions(free: 500 * ByteCount.gibibyte))
        steam.makeRow()
        let ids = ["2900002001", "2900002002", "2900002003", "2900002004"]
        for id in ids.prefix(3) { makeWebItem(at: steam.workshopFolder(id), title: "Item \(id)") }
        let good: [FakeSteam.ClientItem] = ids.prefix(3).map { .init(id: $0) } + [.init(id: ids[3], installed: false)]
        steam.writeClientManifest(good)
        var session = ClientWorkshopSession(store: store, client: steam.client())
        _ = try session.pass(requireStable: false)
        #expect(try store.subscriptionCounts().present == 3)
        try store.requestUnsubscribe(workshopID: ids[2])
        let file = steam.root.appendingPathComponent(Self.manifestPath)

        let damaged: [(name: String, data: Data)] = [
            ("no bytes", Data()),
            ("zero bytes", Data(repeating: 0, count: 4096)),
            ("blank space", Data("\n\n  \t\r\n".utf8)),
            ("only the head", Data("\"AppWorkshop\"\n{\n\t\"appid\"\t\t\"431960\"\n}\n".utf8)),
            ("head and installed items, no details", Data("\"AppWorkshop\"\n{\n\t\"appid\"\t\t\"431960\"\n\t\"WorkshopItemsInstalled\"\n\t{\n\t}\n}\n".utf8)),
            ("another application", Data("\"AppWorkshop\"\n{\n\t\"appid\"\t\t\"480\"\n\t\"WorkshopItemsInstalled\"\n\t{\n\t}\n\t\"WorkshopItemDetails\"\n\t{\n\t}\n}\n".utf8)),
            ("details without the block around them", Data("\"WorkshopItemDetails\"\n{\n}\n".utf8)),
        ]
        for item in damaged {
            write(item.data, to: file)
            let snapshot = steam.client().snapshot()
            #expect(!snapshot.manifestRead && snapshot.items.isEmpty, "\(item.name)")
            #expect(snapshot.notes.contains { $0.contains("not a whole Workshop manifest") }, "\(item.name): \(snapshot.notes)")
            // Three looks, the last one long after the first: nothing is marked, nothing removed.
            for later in [120.0, 150, 900] {
                let summary = try store.syncClient(steam.client(later: later).snapshot())
                #expect(!summary.manifestRead && summary.unsubscribedInSteam.isEmpty && summary.removedCopies.isEmpty && summary.awaitingConfirmation.isEmpty, "\(item.name) at \(later)")
            }
            #expect(try store.subscription(workshopID: ids[0])?.state == .subscribed && store.subscription(workshopID: ids[2])?.state == .pendingUnsubscribe, "\(item.name)")
            #expect(try store.item(key: ids[2])?.filesPresent == true && exists(store.paths.itemFolder(key: ids[2]).appendingPathComponent("project.json")), "\(item.name)")
        }
        // The good file is back: everything is as it was before the damage.
        steam.writeClientManifest(good)
        let summary = try store.syncClient(steam.client(later: 1000).snapshot())
        #expect(summary.manifestRead && summary.listed == 4 && summary.resubscribed.isEmpty && summary.unsubscribedInSteam.isEmpty)
        let counts = try store.subscriptionCounts()
        #expect(counts.subscribed == 3 && counts.present == 2 && counts.missing == 1 && counts.pendingUnsubscribe == 1 && counts.unsubscribed == 0)

        // A whole manifest with empty blocks is whole: that is what a client without subscriptions writes.
        steam.writeClientManifest([])
        #expect(steam.client().snapshot().manifestRead)
        let manifest = WorkshopManifest(root: try VDF.parse(try #require(readText(file))))
        #expect(manifest.isWhole && manifest.hasAppBlock && manifest.hasDetailsBlock && manifest.detailsOrder.isEmpty)
    }

    @Test func anIdThatLeftTheListIsBelievedOnlyByALaterLookThatStillMissesIt() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let steam = FakeSteam(in: scratch)
        let store = try makeStore(scratch, options: steam.storeOptions(free: 500 * ByteCount.gibibyte))
        steam.makeRow()
        let kept = FakeSteam.ClientItem(id: "2900002101"), leaving = FakeSteam.ClientItem(id: "2900002102")
        for item in [kept, leaving] { makeWebItem(at: steam.workshopFolder(item.id), title: "Item \(item.id)") }
        steam.writeClientManifest([kept, leaving])
        var session = ClientWorkshopSession(store: store, client: steam.client())
        _ = try session.pass(requireStable: false)
        try store.requestUnsubscribe(workshopID: leaving.id)
        func state() throws -> SubscriptionRecord.State? { try store.subscription(workshopID: leaving.id)?.state }

        // Missing once, and the same look asked twice: not believed.
        steam.writeClientManifest([kept])
        let look = steam.client(later: 200).snapshot()
        #expect(try store.syncClient(look).awaitingConfirmation == [leaving.id])
        #expect(try store.syncClient(look).removedCopies.isEmpty && state() == .pendingUnsubscribe)
        // Back in the list at the next look, then missing again: the count starts again.
        steam.writeClientManifest([kept, leaving])
        #expect(try store.syncClient(steam.client(later: 230).snapshot()).awaitingConfirmation.isEmpty)
        steam.writeClientManifest([kept])
        #expect(try store.syncClient(steam.client(later: 260).snapshot()).removedCopies.isEmpty)
        // A look that cannot speak (the file is gone) breaks the run as well.
        try FileManager.default.removeItem(at: steam.root.appendingPathComponent(Self.manifestPath))
        #expect(try !store.syncClient(steam.client(later: 290).snapshot()).manifestRead)
        steam.writeClientManifest([kept])
        #expect(try store.syncClient(steam.client(later: 320).snapshot()).removedCopies.isEmpty && state() == .pendingUnsubscribe)
        // Less than ten seconds later is the same answer, not a second one.
        #expect(try store.syncClient(steam.client(later: 325).snapshot()).removedCopies.isEmpty)
        #expect(try store.item(key: leaving.id)?.filesPresent == true)
        // A later look that still misses it: now the copy goes.
        let summary = try store.syncClient(steam.client(later: 331).snapshot())
        #expect(try summary.removedCopies == [leaving.id] && state() == .unsubscribed && store.item(key: leaving.id)?.filesPresent == false)
        #expect(try store.item(key: kept.id)?.filesPresent == true)

        // A store that is told to believe the first look does.
        var options = steam.storeOptions(free: 500 * ByteCount.gibibyte)
        options.clientAbsenceSeconds = 0
        options.clientEmptyListSeconds = 0
        let hasty = try makeStore(scratch, name: "hasty", options: options)
        steam.writeClientManifest([kept, leaving])
        try hasty.syncClient(steam.client().snapshot())
        steam.writeClientManifest([])
        #expect(try hasty.syncClient(steam.client().snapshot()).unsubscribedInSteam == [kept.id, leaving.id])
    }

    @Test func aCopyRemovedHereHasNoJobAndComesBackWhenItIsAskedForAgain() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let steam = FakeSteam(in: scratch)
        let store = try makeStore(scratch, options: steam.storeOptions(free: 500 * ByteCount.gibibyte))
        steam.makeRow()
        let first = "2900002201", second = "2900002202"
        for id in [first, second] { makeWebItem(at: steam.workshopFolder(id), title: "Item \(id)") }
        steam.writeClientManifest([.init(id: first), .init(id: second)])
        var session = ClientWorkshopSession(store: store, client: steam.client())
        _ = try session.pass(requireStable: false)
        #expect(try store.subscriptionCounts().present == 2)

        // He removes the copy here and stays subscribed in Steam, where the files stay too.
        try store.remove(key: first)
        for round in 0..<4 {
            let pass = try session.pass(requireStable: false)
            #expect(pass.jobs.isEmpty && pass.sync.jobsCreated.isEmpty, "round \(round): \(pass.jobs)")
            #expect(pass.events.filter { $0.kind == .imported || $0.kind == .replaced }.isEmpty)
        }
        // (the job of its first arrival rests as done)
        #expect(try store.download(workshopID: first)?.state == .done)
        var record = try #require(try store.subscription(workshopID: first))
        #expect(record.state == .subscribed && record.removedHere && !record.isMissing && !record.filesPresent)
        var counts = try store.subscriptionCounts()
        #expect(counts.subscribed == 2 && counts.present == 1 && counts.removedHere == 1 && counts.missing == 0)

        // A job that an older build left for it ends, with the reason.
        try store.database.run("UPDATE downloads SET state = 'importing', origin = 'sync', reason_code = NULL, finished_at = NULL WHERE workshop_id = ?", [.text(first)])
        #expect(try store.downloads(activeOnly: true).map(\.workshopID) == [first])
        _ = try session.pass(requireStable: false)
        var job = try #require(try store.download(workshopID: first))
        #expect(job.state == .cancelled && job.reasonCode == "removed-here" && job.finishedAt != nil && !job.isActive)
        #expect(try store.downloads(activeOnly: true).isEmpty)

        // «Подписаться» here takes it again.
        job = try store.requestSubscribe(workshopID: first)
        #expect(job.state == .waiting)
        let pass = try session.pass(requireStable: false)
        #expect(pass.events.contains { $0.kind == .imported && $0.workshopID == first } && pass.sync.arrived.map(\.workshopID) == [first])
        record = try #require(try store.subscription(workshopID: first))
        #expect(record.filesPresent && !record.removedHere)

        // Unsubscribed here and dropped by the client: the copy goes. Subscribed again in Steam
        // itself: the copy comes back by itself.
        try store.requestUnsubscribe(workshopID: second)
        steam.writeClientManifest([.init(id: first)])
        #expect(try steam.syncTwice(store, later: 200).removedCopies == [second])
        #expect(try store.item(key: second)?.filesPresent == false)
        steam.writeClientManifest([.init(id: first), .init(id: second)])
        session = ClientWorkshopSession(store: store, client: steam.client(later: 300))
        let back = try session.pass(requireStable: false)
        #expect(back.sync.resubscribed == [second] && back.events.contains { $0.kind == .imported && $0.workshopID == second })
        #expect(try store.item(key: second)?.filesPresent == true && store.downloads(activeOnly: true).isEmpty)
        counts = try store.subscriptionCounts()
        #expect(counts.subscribed == 2 && counts.present == 2 && counts.removedHere == 0)

        // Forgetting an item takes its rows away; the client still lists it, so it is a
        // subscription again at the next look, without a job and without its files.
        try store.requestSubscribe(workshopID: first)
        try store.remove(key: first, forget: true)
        #expect(try store.subscription(workshopID: first) == nil && store.download(workshopID: first) == nil && store.item(key: first) == nil)
        let after = try session.pass(requireStable: false)
        #expect(after.sync.added == [first] && after.jobs.isEmpty)
        record = try #require(try store.subscription(workshopID: first))
        #expect(record.removedHere && !record.filesPresent && !record.isMissing)
    }

    @Test func noWordOfADamagedManifestReachesANote() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let steam = FakeSteam(in: scratch)
        steam.makeRow()
        // A value is missing, so that the number of the account stands where a key is expected.
        write("\"AppWorkshop\"\n{\n\t\"appid\"\t\t\"431960\"\n\t\"WorkshopItemsInstalled\"\n\t{\n\t}\n\t\"WorkshopItemDetails\"\n\t{\n\t\t\"2900002301\"\n\t\t{\n"
              + "\t\t\t\"manifest\"\t\t\"5000000000000000001\"\n\t\t\t\"timetouched\"\n\t\t\t\"subscribedby\"\t\t\"99999999\"\n\t\t}\n\t}\n}\n",
              to: steam.root.appendingPathComponent(Self.manifestPath))
        write("\"AppState\"\n{\n\t\"appid\"\t\t\"431960\"\n\t\"StateFlags\"\t\t\"4\"\n\t\"installdir\"\t\t\"wallpaper_engine\"\n\t\"buildid\"\n\t\"LastOwner\"\t\t\"99999999\"\n}\n",
              to: steam.root.appendingPathComponent("steamapps/appmanifest_431960.acf"))
        // (the plain reader does name the key: that is what the two manifests are spared)
        #expect(libraryError { _ = try VDF.parse(try #require(readText(steam.root.appendingPathComponent(Self.manifestPath)))) }?.description.contains("99999999") == true)
        #expect(libraryError { _ = try VDF.parse("\"a\" { \"b\" }", quotingKeys: false) }?.description.contains("\"b\"") == false)

        let snapshot = steam.client().snapshot()
        #expect(!snapshot.manifestRead && snapshot.notes.count == 1 && snapshot.notes[0].contains("could not be read"))
        #expect(!snapshot.notes.joined().contains("99999999"))
        var notes: [String] = []
        #expect(steam.bridge().readAppManifest(in: steam.bridge().gate.steamRoot, notes: &notes) == nil && notes.count == 1 && !notes.joined().contains("99999999"))
        let scan = steam.bridge().scan()
        #expect(!scan.notes.joined().contains("99999999"))
        let state = ClientWorkshopState(snapshot: snapshot)
        #expect(!(JSONText.encode(state)).contains("99999999") && !(JSONText.encode(snapshot)).contains("99999999"))
    }

    @Test func aRowThatOnlyAWantedListStoodForGoesWithTheList() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let steam = FakeSteam(in: scratch)
        let store = try makeStore(scratch, options: steam.storeOptions(free: 500 * ByteCount.gibibyte))
        steam.makeRow()
        try store.saveWantedList(name: "subs", kind: .subscriptions, source: nil, declaredTotal: nil,
                                 entries: ["2900002401", "2900002402", "2900002403"].map { WantedEntry(workshopID: $0) }, append: false)
        steam.writeClientManifest([.init(id: "2900002403", installed: false)])
        var summary = try store.syncClient(steam.client().snapshot())
        #expect(summary.wantedAdded.count == 3 && Set(summary.jobsCreated) == ["2900002401", "2900002402", "2900002403"])
        #expect(try store.subscription(workshopID: "2900002403")?.source == .client && store.subscription(workshopID: "2900002401")?.source == .wanted)

        try store.deleteWantedList(name: "subs")
        summary = try store.syncClient(steam.client().snapshot())
        #expect(summary.wantedDropped == ["2900002401", "2900002402"])
        // The client's own subscription stays, with its job; the two others are gone with theirs.
        #expect(try store.subscriptions().map(\.workshopID) == ["2900002403"] && store.downloads().map(\.workshopID) == ["2900002403"])
        #expect(try store.syncClient(steam.client().snapshot()).wantedDropped.isEmpty)
    }

    @Test func theWindowsOwnKeysAreKeptUnderTheirNames() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try makeStore(scratch)
        #expect(try store.browserValue("browser.lastselectedmonitor") == nil)
        try store.setBrowserValue("browser.lastselectedmonitor", "00000000-1111-2222-3333-444444444444")
        #expect(try store.browserValue("browser.lastselectedmonitor") == "00000000-1111-2222-3333-444444444444")
        try store.setBrowserValue("browser.lastselectedmonitor", nil)
        #expect(try store.browserValue("browser.lastselectedmonitor") == nil)
        // Only keys of that family: the schema version and the library's own values are not reachable.
        for name in ["schema_version", "base.buildid", "browser.", "Browser.X", "browser.a b", "client.absent"] {
            #expect(libraryError { _ = try store.browserValue(name) }?.kind == "invalid", "\(name)")
            #expect(libraryError { try store.setBrowserValue(name, "1") }?.kind == "invalid", "\(name)")
        }
        #expect(SubscriptionCounts() == SubscriptionCounts())
    }

    @Test func theAddressesOfTheClientAreOneList() {
        #expect(SteamAddresses.exit == "steam://exit")
        let allowed = [
            "steam://exit", "steam://open/console", "steam://url/CommunityFilePage/2900002501",
            "steam://openurl/https://steamcommunity.com/my/myworkshopfiles/?appid=431960&browsefilter=mysubscriptions",
            "steam://openurl/https://steamcommunity.com/profiles/76561198000000011/myworkshopfiles/?appid=431960",
            "steam://openurl/https://steamcommunity.com/workshop/browse/?appid=431960&browsesort=trend",
            "steam://openurl/https://steamcommunity.com/app/431960/workshop/?appid=431960",
        ]
        for address in allowed { #expect(SteamAddresses.isAllowedForClient(address), "\(address)") }
        let refused = [
            "steam://run/431960", "steam://install/431960", "steam://exit/now", "steam://openurl/https://steamcommunity.com/workshop/browse/?appid=480",
            "steam://openurl/https://steamcommunity.com/workshop/browse/", "steam://openurl/https://example.org/workshop/browse/?appid=431960",
            "steam://openurl/https://steamcommunity.com/profiles/7656119800000001/myworkshopfiles/?appid=431960",
            "steam://openurl/https://steamcommunity.com/profiles//myworkshopfiles/?appid=431960",
            "steam://openurl/https://steamcommunity.com/login/home/?appid=431960",
            "steam://openurl/https://steamcommunity.com/workshop/browse/?appid=431960&goto=https://example.org/",
            "steam://openurl/https://steamcommunity.com/workshop/browse/?appid=431960#x", "https://steamcommunity.com/workshop/browse/?appid=431960",
            "steam://openurl/https://steamcommunity.com/app/480/workshop/?appid=431960", "",
        ]
        for address in refused { #expect(!SteamAddresses.isAllowedForClient(address), "\(address)") }
        // The older list keeps its meaning: quitting the client is not one of its four.
        #expect(!SteamAddresses.isAllowed("steam://exit") && SteamAddresses.isAllowed(SteamAddresses.subscriptionsPage))
        #expect(SteamAddresses.openURL(path: "/workshop/browse/", query: "appid=431960&p=2") == "steam://openurl/https://steamcommunity.com/workshop/browse/?appid=431960&p=2")
        #expect(SteamAddresses.openURL(path: "/market/", query: "appid=431960") == nil)
    }
}

// MARK: The catalogue

@Suite struct CatalogueReviewTests {
    static func browsePage(json: String) -> Data {
        Data("<!DOCTYPE html><html><body><script id=\"valve-ssr-data\" type=\"application/json\">\(json)</script></body></html>".utf8)
    }

    static func isFormatChanged(_ error: WorkshopCatalogError?) -> Bool {
        if case .formatChanged? = error { return true }
        return false
    }

    @Test func bracketsAreCountedOutsideStringsOnly() {
        func within(_ text: String, _ limit: Int = 4) -> Bool { BoundedJSON.nestsWithin(Data(text.utf8), limit: limit) }
        #expect(within("{\"a\":[{\"b\":[1,2]}]}"))
        #expect(!within("{\"a\":[{\"b\":[[1]]}]}"))
        // Brackets inside a string, an escaped quote and an escaped backslash do not count.
        #expect(within("{\"a\":\"[[[[[[[[ {{{{{{{ \\\" [[[[ \\\\\",\"b\":[[[1]]]}"))
        #expect(!within("{\"a\":\"x\\\\\",\"b\":[[[[1]]]]}"))
        // One after the other is not nested.
        #expect(within(String(repeating: "[1],", count: 1000) + "[1]", 1))
        #expect(BoundedJSON.object(Data("{\"a\":1}".utf8))?["a"] as? Int == 1)
        #expect(BoundedJSON.object(Data("[1]".utf8)) == nil && BoundedJSON.object(Data("{".utf8)) == nil)
        let deep = String(repeating: "{\"a\":", count: 65) + "1" + String(repeating: "}", count: 65)
        let allowed = String(repeating: "{\"a\":", count: 64) + "1" + String(repeating: "}", count: 64)
        #expect(BoundedJSON.object(Data(deep.utf8)) == nil && BoundedJSON.object(Data(allowed.utf8)) != nil)
    }

    @Test func aPageOfDeeplyNestedJSONIsAChangedFormatAndNoCrash() async throws {
        // About 480 nested objects used up the stack of a concurrency thread; these go far beyond.
        for depth in [480, 520, 2000, 100_000] {
            for (open, close) in [("{\"a\":", "}"), ("[", "]")] {
                let nested = String(repeating: open, count: depth) + "1" + String(repeating: close, count: depth)
                let page = Self.browsePage(json: "{\"renderContext\":{\"queryData\":\"{}\"},\"x\":\(nested)}")
                let error = catalogErrorNow { _ = try WorkshopBrowseParser.parse(page, query: WorkshopQuery()) }
                #expect(Self.isFormatChanged(error), "depth \(depth) of \(open): \(String(describing: error))")
            }
        }
        // The same inside the text of queryData, which is read as JSON of its own.
        let inner = String(repeating: "{\\\"a\\\":", count: 3000) + "1" + String(repeating: "}", count: 3000)
        let page = Self.browsePage(json: "{\"renderContext\":{\"queryData\":\"\(inner)\"}}")
        #expect(Self.isFormatChanged(catalogErrorNow { _ = try WorkshopBrowseParser.parse(page, query: WorkshopQuery()) }))

        // The API's reply, through the catalogue (an actor: its thread has the small stack).
        let reply = "{\"response\":" + String(repeating: "{\"a\":", count: 5000) + "1" + String(repeating: "}", count: 5000) + "}"
        let transport = WorkshopMemoryTransport { _ in Data(reply.utf8) }
        let catalog = WorkshopCatalog(transport: transport)
        let apiError = await catalogError { _ = try await catalog.fileDetails(ids: ["3900000101"]) }
        #expect(Self.isFormatChanged(apiError), "\(String(describing: apiError))")

        // A hover object of an author's page.
        var author = WorkshopSamplePages.authorPage(Sample.authorPage())
        author += "<script>SharedFileBindMouseHover( \"x\", false, {\"id\":\"3900000999\",\"description\":" + String(repeating: "[", count: 5000) + String(repeating: "]", count: 5000) + "} );</script>"
        let parsed = try WorkshopAuthorPageParser.parse(Data(author.utf8))
        #expect(parsed.items.count == Sample.authorPage().items.count)
        #expect(WorkshopAuthorPageParser.hoverTexts(in: WorkshopHTML.Page(author))["3900000999"] == nil)
    }

    /// Seconds a piece of work took.
    static func seconds(_ body: () -> Void) -> Double {
        let start = Date()
        body()
        return Date().timeIntervalSince(start)
    }

    @Test func aPageOfMarkersThatOpenNoTagCostsALookNotALookPerMarker() {
        // Before: 256 KB of this took 57 s (four times as long for twice the size).
        let megabytes = 2
        let marker = " id=\"valve-ssr-data\""
        let shapes: [(name: String, text: String)] = [
            ("one < and the marker again and again", "<" + String(repeating: marker, count: megabytes * 1_048_576 / marker.utf8.count)),
            ("a < before every marker", String(repeating: "<" + marker, count: megabytes * 1_048_576 / (marker.utf8.count + 1))),
            ("an open quote before every marker", String(repeating: "<a title='" + marker, count: megabytes * 1_048_576 / (marker.utf8.count + 10))),
        ]
        for shape in shapes {
            let data = Data(shape.text.utf8)
            var error: WorkshopCatalogError?
            let took = Self.seconds { error = catalogErrorNow { _ = try WorkshopBrowseParser.parse(data, query: WorkshopQuery()) } }
            #expect(Self.isFormatChanged(error), "\(shape.name): \(String(describing: error))")
            #expect(took < 20, "\(shape.name): \(took) s for \(megabytes) MB")
            let page = WorkshopHTML.Page(data)
            #expect(page.element(startTagContaining: "id=\"valve-ssr-data\"") == nil)
        }

        // An author's page of hover markers without a closer: 256 KB took 25 s.
        let hover = "SharedFileBindMouseHover( {"
        let body = WorkshopSamplePages.authorPage(Sample.authorPage()) + String(repeating: hover, count: megabytes * 1_048_576 / hover.utf8.count)
        var items = 0
        let took = Self.seconds { items = (try? WorkshopAuthorPageParser.parse(Data(body.utf8)))?.items.count ?? -1 }
        #expect(items == Sample.authorPage().items.count && took < 20, "\(took) s, \(items) items")

        // A run of < that open nothing in a description, with one > far behind them.
        let stray = String(repeating: "< ", count: 200_000) + "end >"
        var text = ""
        let plain = Self.seconds { text = WorkshopHTML.plainText(stray) }
        #expect(plain < 20 && text.hasPrefix("< < <") && text.hasSuffix("end >"), "\(plain) s")
    }

    @Test func aRealPageUsesASmallPartOfTheAllowanceAndTagsHaveALength() throws {
        let query = WorkshopFilter.defaults.query(ageGateConfirmed: false)
        let html = WorkshopSamplePages.browsePage(query: query, items: Sample.tiles, totalCount: 91)
        let page = WorkshopHTML.Page(html)
        #expect(page.element(startTagContaining: "id=\"valve-ssr-data\"") != nil && !page.workIsUsedUp)
        #expect(try WorkshopBrowseParser.parse(Data(html.utf8), query: query).items == Sample.tiles)
        // A start tag longer than the window is not a start tag for the search.
        let long = WorkshopHTML.Page("<div data-x=\"" + String(repeating: "y", count: WorkshopHTML.Page.maximumStartTagBytes) + "\" id=\"far\">text</div><p id=\"near\">here</p>")
        #expect(long.element(startTagContaining: "id=\"far\"") == nil)
        #expect(long.element(startTagContaining: "id=\"near\"").map { long.text($0.inner) } == "here")
    }

    @Test func applicationAndAssetAreExcludedWhoeverBuildsTheQuery() async throws {
        // A query built by hand, for the presets of a wallpaper.
        let presets = WorkshopQuery(childOf: "3900000101")
        #expect(presets.normalized.excludedTags == ["Application", "Asset"])
        #expect(presets.address().contains("excludedtags%5B%5D=Application&excludedtags%5B%5D=Asset" + WorkshopAddressTests.portrait + "&childpublishedfileid=3900000101"))
        // Required by mistake: they stay excluded and are not required.
        let wrong = WorkshopQuery(requiredTags: ["Application", "Approved", "Asset"], excludedTags: ["Mature", "Asset"]).normalized
        #expect(wrong.requiredTags == ["Approved"] && wrong.excludedTags == ["Application", "Asset", "Mature"])
        #expect(WorkshopQuery().normalized.normalized == WorkshopQuery().normalized)
        // Collections are not wallpapers: nothing is added there.
        #expect(WorkshopQuery(section: .collections).normalized.excludedTags.isEmpty)
        #expect(WorkshopFilter.alwaysExcluded == WorkshopQuery.alwaysExcludedTags)

        // What the catalogue sends for a query that names neither.
        let asked = WorkshopQuery(sort: .mostRecent, requiredTags: ["Approved"])
        let transport = WorkshopMemoryTransport { request in
            Data(WorkshopSamplePages.browsePage(query: asked, items: Sample.tiles).utf8)
        }
        let page = try await WorkshopCatalog(transport: transport).browse(asked)
        #expect(page.query.excludedTags == ["Application", "Asset"] && page.ignoredParameters.isEmpty)
        #expect(transport.requests.first?.url.absoluteString.contains("excludedtags%5B%5D=Application&excludedtags%5B%5D=Asset") == true)

        // The command line: --require cannot lift the two exclusions.
        var harness = Harness()
        defer { harness.scratch.remove() }
        harness.environment.workshopTransport = WorkshopMemoryTransport(pages: [:])
        let file = harness.file("browse.html", WorkshopSamplePages.browsePage(query: WorkshopFilter.defaults.query(ageGateConfirmed: false), items: Sample.tiles))
        let result = await harness.run("workshop", "parse", "browse", file, "--require", "Application", "--require", "Asset", "--require", "Approved", "--json")
        let parsed = try JSONDecoder().decode(WorkshopBrowsePage.self, from: Data(result.output.utf8))
        #expect(parsed.query.requiredTags == ["Approved"])
        #expect(parsed.query.excludedTags.prefix(2) == ["Application", "Asset"] && parsed.address.contains("excludedtags%5B%5D=Application&excludedtags%5B%5D=Asset"))
    }

    @Test func aRedirectInsideTheSiteIsARequestOfItsOwnPacedAndCounted() async throws {
        let harness = NetworkHarness { request, _ in
            switch request.url.path {
            // (`URL.path` has no slash at its end)
            case "/profiles/76561198000000011/myworkshopfiles": return StubServer.Reply(status: 302, headers: ["Location": "/id/harbour/myworkshopfiles/?appid=431960"])
            case "/id/harbour/myworkshopfiles": return StubServer.Reply(status: 200, body: Data("the author's page".utf8))
            case "/loop": return StubServer.Reply(status: 302, headers: ["Location": "/loop"])
            case "/to-sign-in": return StubServer.Reply(status: 302, headers: ["Location": "/step"])
            case "/step": return StubServer.Reply(status: 302, headers: ["Location": "/login/home/"])
            default: return StubServer.Reply(status: 200, body: Data("should never be asked".utf8))
            }
        }
        let clock = harness.clock
        var configuration = harness.configuration()
        configuration.requestBudget = 9
        let transport = WorkshopNetworkTransport(configuration: configuration)
        let start = clock.now
        #expect(try await transport.send(harness.page("/profiles/76561198000000011/myworkshopfiles/?appid=431960")) == Data("the author's page".utf8))
        // Two requests left, one second apart on the clock, and both are counted.
        #expect(harness.server.requests.map(\.url.path) == ["/profiles/76561198000000011/myworkshopfiles", "/id/harbour/myworkshopfiles"])
        #expect(harness.sleeps.all == [1] && clock.now.timeIntervalSince(start) == 1)
        var started = await transport.startedRequests
        #expect(started == 2)

        // A redirect that leads on to a sign-in page is still a sign-in, found at the second step.
        guard case .signInRequired? = await catalogError({ _ = try await transport.send(harness.page("/to-sign-in")) }) else {
            Issue.record("a sign-in behind a redirect should be sign-in")
            return
        }
        #expect(harness.server.requests.map(\.url.path).suffix(2) == ["/to-sign-in", "/step"])
        started = await transport.startedRequests
        #expect(started == 4)

        // A redirect that never ends is given up after three, each one paced and counted.
        guard case .unavailable(let detail)? = await catalogError({ _ = try await transport.send(harness.page("/loop")) }) else {
            Issue.record("an endless redirect should be unavailable")
            return
        }
        #expect(detail.contains("redirects"))
        #expect(harness.server.requests.filter { $0.url.path == "/loop" }.count == 4)
        started = await transport.startedRequests
        #expect(started == 8)
        #expect(harness.sleeps.all.allSatisfy { $0 == 1 } && harness.sleeps.all.count == 7)
        // The budget counts them all: one request is left of nine.
        _ = try await transport.send(harness.page("/id/harbour/myworkshopfiles/"))
        guard case .refused? = await catalogError({ _ = try await transport.send(harness.page("/id/harbour/myworkshopfiles/")) }) else {
            Issue.record("the tenth attempt should be refused by the budget")
            return
        }
    }
}
