import Foundation
import Testing
import LibraryCLI
@testable import LibraryKit

// The Steam client's own Workshop (amendment of 2026-12-02): the read gate's new rules, the
// client's manifest and log, subscriptions, the rows that follow the client's downloads, arrivals
// and updates, and the installed row as a base source. Everything is invented: ids, manifests,
// log lines and trees are written here; no real Steam folder is read.

extension FakeSteam {
    struct ClientItem {
        var id: String
        var installed = true
        var manifest = "5000000000000000001"
        var latest: String?
        var size = 1000
        var listed = true
    }

    /// The client's Workshop manifest in the shape the client writes: both sections, and in
    /// `WorkshopItemDetails` the subscribing account, which nothing may keep.
    func writeClientManifest(_ items: [ClientItem], needsUpdate: Bool = false) {
        var text = "\"AppWorkshop\"\n{\n\t\"appid\"\t\t\"431960\"\n\t\"SizeOnDisk\"\t\t\"1\"\n\t\"NeedsUpdate\"\t\t\"\(needsUpdate ? 1 : 0)\"\n\t\"NeedsDownload\"\t\t\"0\"\n\t\"TimeLastUpdated\"\t\t\"1790000000\"\n\t\"WorkshopItemsInstalled\"\n\t{\n"
        for item in items where item.installed {
            text += "\t\t\"\(item.id)\"\n\t\t{\n\t\t\t\"size\"\t\t\"\(item.size)\"\n\t\t\t\"timeupdated\"\t\t\"1700000000\"\n\t\t\t\"manifest\"\t\t\"\(item.manifest)\"\n\t\t}\n"
        }
        text += "\t}\n\t\"WorkshopItemDetails\"\n\t{\n"
        for item in items where item.listed {
            text += "\t\t\"\(item.id)\"\n\t\t{\n\t\t\t\"manifest\"\t\t\"\(item.manifest)\"\n\t\t\t\"timeupdated\"\t\t\"1700000000\"\n\t\t\t\"timetouched\"\t\t\"1790000000\"\n"
                + "\t\t\t\"subscribedby\"\t\t\"99999999\"\n\t\t\t\"latest_timeupdated\"\t\t\"1700000500\"\n\t\t\t\"latest_manifest\"\t\t\"\(item.latest ?? item.manifest)\"\n\t\t}\n"
        }
        text += "\t}\n}\n"
        write(text, to: root.appendingPathComponent("steamapps/workshop/appworkshop_431960.acf"))
    }

    func writeAppManifest(stateFlags: Int = 4, buildID: String = "1000", installDir: String = "wallpaper_engine") {
        write("\"AppState\"\n{\n\t\"appid\"\t\t\"431960\"\n\t\"name\"\t\t\"Invented\"\n\t\"StateFlags\"\t\t\"\(stateFlags)\"\n\t\"installdir\"\t\t\"\(installDir)\"\n\t\"buildid\"\t\t\"\(buildID)\"\n\t\"LastOwner\"\t\t\"99999999\"\n}\n",
              to: root.appendingPathComponent("steamapps/appmanifest_431960.acf"))
    }

    var rowFolder: URL { root.appendingPathComponent("steamapps/common/wallpaper_engine", isDirectory: true) }

    /// The install folder of the row: the same parts as the fake depot, and the Windows program.
    @discardableResult
    func makeRow(shader: String = "// shader\nvoid main() {}\n", stateFlags: Int = 4, buildID: String = "1000") -> URL {
        let row = rowFolder
        write(shader, to: row.appendingPathComponent("assets/shaders/genericimage2.frag"))
        write("{\"passes\": []}", to: row.appendingPathComponent("assets/materials/util/solidlayer.json"))
        makeSceneItem(at: row.appendingPathComponent("projects/defaultprojects/sunset"), title: "Sunset")
        makeVideoItem(at: row.appendingPathComponent("projects/defaultprojects/waves"), title: "Waves")
        write(Data(repeating: 0x4D, count: 512), to: row.appendingPathComponent("launcher.exe"))
        writeAppManifest(stateFlags: stateFlags, buildID: buildID)
        return row
    }

    func downloadsFolder(_ id: String) -> URL {
        root.appendingPathComponent("steamapps/workshop/downloads/431960/\(id)", isDirectory: true)
    }

    func client(later: Double = 120, running: Bool = false) -> ClientWorkshop {
        ClientWorkshop(bridge: bridge(later: later), steamIsRunning: { running })
    }

    /// Two looks at the client, 30 s apart: an id the first one misses is believed gone by the
    /// second. Returns what the second one changed.
    func syncTwice(_ store: LibraryStore, later: Double = 120) throws -> ClientSyncSummary {
        try store.syncClient(client(later: later).snapshot())
        return try store.syncClient(client(later: later + 30).snapshot())
    }

    /// `[yyyy-MM-dd HH:mm:ss]` for a moment `offset` seconds from now, as the client stamps its logs.
    static func stamp(_ offset: Double = 0) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return "[" + formatter.string(from: Date().addingTimeInterval(offset)) + "]"
    }

    /// Writes the Workshop log with CR LF, as the client does.
    func writeWorkshopLog(_ lines: [String]) {
        writeLog("workshop_log.txt", lines.joined(separator: "\r\n") + "\r\n")
    }
}

@Suite struct ClientLogTests {
    @Test func theSignalsOfTheWorkshopLogAreRead() {
        let text = [
            "[2026-12-02 04:00:00] Client version: 1",
            "[2026-12-02 04:00:01] [AppID 431960] Requesting updated subscription list",
            "[2026-12-02 04:00:02] [AppID 431960] Detected workshop change : added subscribed item 2900000101",
            "[2026-12-02 04:00:03] [AppID 431960] Detected workshop change (latest from server) : changed cached item 2900000102, new manifest 6000000000000000002",
            "[2026-12-02 04:00:04] [AppID 431960] Starting Workshop download job (downloading updating )",
            "[2026-12-02 04:00:09] [AppID 431960] Download item 2900000101 result : OK",
            "[2026-12-02 04:00:10] [AppID 431960] Download item 2900000102 result : No Connection",
            "[2026-12-02 04:00:11] [AppID 431960] Finished Workshop download job : No Error",
            "[2026-12-02 04:00:12] [AppID 431960] Get details for item 2900000103 failed : Access Denied",
            "[2026-12-02 04:00:12] [AppID 431960] skipping item 2900000103 because item entry result = Access Denied (15)",
            "[2026-12-02 04:00:13] [AppID 431960] Detected workshop change : removing unknown item 2900000103 ",
            "[2026-12-02 04:00:14] [AppID 480] Download item 2900000199 result : OK",
            "[2026-12-02 04:00:15] [AppID 431960] Starting Workshop download job (requested item 2900000104 )",
            "[2026-12-02 04:00:16] [AppID 431960] Download item 2900000104 requested by app",
            "a line without anything",
        ].joined(separator: "\r\n") + "\r\n"
        let log = ClientWorkshopLog(text: text)
        #expect(log.entries.map(\.event) == [
            .subscribed(id: "2900000101"),
            .manifestChanged(id: "2900000102", manifest: "6000000000000000002"),
            .jobStarted(flags: ["downloading", "updating"], item: nil),
            .itemResult(id: "2900000101", result: "OK"),
            .itemResult(id: "2900000102", result: "No Connection"),
            .jobFinished(result: "No Error"),
            .accessDenied(id: "2900000103"),
            .removedUnknown(id: "2900000103"),
            .jobStarted(flags: ["requested"], item: "2900000104"),
        ])
        #expect(log.entries.allSatisfy { $0.at != nil })
        let stamped = log.entries[8].at ?? .distantPast
        var summary = log.summary(now: stamped.addingTimeInterval(60))
        #expect(summary.jobRunning && summary.jobItem == "2900000104" && summary.jobFlags == ["requested"])
        #expect(summary.lastJobResult == "No Error" && summary.accessDenied == ["2900000103"] && summary.removedUnknown == ["2900000103"])
        #expect(summary.newManifests == ["2900000102": "6000000000000000002"] && summary.subscribedAt["2900000101"] != nil)
        #expect(summary.itemResults["2900000101"]?.isOK == true && summary.itemResults["2900000102"]?.result == "No Connection" && summary.itemResults["2900000199"] == nil)
        // A start that never ended is not "running" for ever.
        summary = log.summary(now: stamped.addingTimeInterval(7200), staleAfter: 3600)
        #expect(!summary.jobRunning)

        // The job of one item ends with that item's result; a cancel ends a job too; an OK lifts a refusal.
        var more = log
        more.read("[2026-12-02 04:00:20] [AppID 431960] Download item 2900000104 result : Access Denied\r\n")
        summary = more.summary(now: stamped.addingTimeInterval(60))
        #expect(!summary.jobRunning && summary.lastJobResult == "Access Denied" && summary.accessDenied == ["2900000103", "2900000104"])
        more.read("""
            [2026-12-02 04:01:00] [AppID 431960] Starting Workshop download job ( updating )
            [2026-12-02 04:01:05] [AppID 431960] Update canceled: Priority (Suspended)
            [2026-12-02 04:02:00] [AppID 431960] Download item 2900000104 result : OK
            """)
        summary = more.summary(now: stamped.addingTimeInterval(300))
        #expect(!summary.jobRunning && summary.lastJobResult == "canceled: Priority (Suspended)" && summary.jobFlags == ["updating"])
        #expect(summary.accessDenied == ["2900000103"])
    }
}

@Suite struct ClientGateTests {
    @Test func theGateReadsTheNewPlacesAndStillNothingElse() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let steam = FakeSteam(in: scratch)
        steam.makeRow()
        steam.writeClientManifest([.init(id: "2900000201"), .init(id: "2900000202", installed: false)])
        write(Data(repeating: 1, count: 300), to: steam.downloadsFolder("2900000202").appendingPathComponent("part.bin"))
        write(Data(repeating: 1, count: 50), to: steam.downloadsFolder("2900000202").appendingPathComponent("sub/more.bin"))
        write("x", to: steam.root.appendingPathComponent("steamapps/workshop/downloads/431960/not-an-id/file"))
        let gate = SteamGate(steamRoot: steam.root)
        let root = gate.steamRoot

        let app = try #require(gate.appManifestLocation(in: root))
        #expect(app.rule == .appManifest && gate.entryKind(app) == .file)
        let manifest = SteamAppManifest(root: try VDF.parse(try gate.readText(app)))
        #expect(manifest.stateFlags == 4 && manifest.buildID == "1000" && manifest.installDir == "wallpaper_engine" && manifest.isInstalled && manifest.isSettled)
        #expect(try SteamAppManifest(root: VDF.parse("\"AppState\" { \"StateFlags\" \"1030\" \"installdir\" \"wallpaper_engine\" }")).isInstalled)
        #expect(try !SteamAppManifest(root: VDF.parse("\"AppState\" { \"StateFlags\" \"1030\" \"installdir\" \"wallpaper_engine\" }")).isSettled)
        #expect(try !SteamAppManifest(root: VDF.parse("\"AppState\" { \"StateFlags\" \"2\" \"installdir\" \"wallpaper_engine\" }")).isInstalled)
        #expect(try !SteamAppManifest(root: VDF.parse("\"AppState\" { \"StateFlags\" \"4\" }")).isInstalled)

        let row = try #require(gate.rowInstallLocation(in: root))
        #expect(row.rule == .rowInstall && row.isRowInstallFolder && !row.isContentEntry)
        #expect(try gate.contentFolderURL(row).path == row.path)
        #expect(try gate.snapshot(of: row).fileCount >= 5)
        let inside = try gate.location(in: root, "steamapps/common/wallpaper_engine/assets/shaders/genericimage2.frag")
        #expect(inside.rule == .rowInstall && !inside.isRowInstallFolder)
        // A file of the row is not read as a whole by the gate, and is no folder to import.
        #expect(libraryError { _ = try gate.readText(inside) }?.kind == "steamAccessDenied")
        #expect(libraryError { _ = try gate.contentFolderURL(inside) }?.kind == "steamAccessDenied")
        #expect(libraryError { _ = try gate.snapshot(of: inside) }?.kind == "steamAccessDenied")

        let entry = try gate.location(in: root, "steamapps/workshop/downloads/431960/2900000202")
        #expect(entry.rule == .workshopDownloads && entry.isDownloadEntry)
        #expect(libraryError { _ = try gate.readText(entry) }?.kind == "steamAccessDenied")
        #expect(libraryError { _ = try gate.children(of: entry) }?.kind == "steamAccessDenied")
        let folders = gate.downloadFolders(in: root)
        #expect(folders.map(\.workshopID) == ["2900000202"] && folders[0].fileCount == 2 && folders[0].bytes == 350)

        // The whole manifest: both sections, and never the subscribing account.
        let text = try gate.readText(try #require(gate.workshopManifestLocation(in: root)))
        #expect(text.contains("99999999"))
        let parsed = WorkshopManifest(root: try VDF.parse(text))
        #expect(parsed.detailsOrder == ["2900000201", "2900000202"] && parsed.installedOrder == ["2900000201"])
        #expect(parsed.details["2900000201"] == WorkshopManifest.Detail(manifest: "5000000000000000001", timeUpdated: 1_700_000_000,
                                                                       latestManifest: "5000000000000000001", latestTimeUpdated: 1_700_000_500))
        #expect(try !String(decoding: JSONEncoder().encode(parsed), as: UTF8.self).contains("99999999"))
        let snapshot = steam.client().snapshot()
        #expect(try !String(decoding: JSONEncoder().encode(snapshot), as: UTF8.self).contains("99999999"))
        #expect(try !String(decoding: JSONEncoder().encode(ClientWorkshopState(snapshot: snapshot)), as: UTF8.self).contains("99999999"))

        // The log by name; the token files stay refused.
        #expect(gate.logLocation(.workshop)?.rule == .downloadLog)
        for denied in ["config/config.vdf", "config/loginusers.vdf", "local.vdf", "steamapps/appmanifest_480.acf", "steamapps/common/other"] {
            #expect(libraryError { _ = try gate.location(in: root, denied) }?.kind == "steamAccessDenied", "\(denied)")
        }
    }

    @Test func aLookAtTheClientShowsItsListItsRowAndWhatItIsFetching() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let steam = FakeSteam(in: scratch)
        // No Steam folder content at all yet.
        var snapshot = steam.client().snapshot()
        #expect(snapshot.steamRootExists && !snapshot.manifestRead && !snapshot.row.installed && !snapshot.logRead && snapshot.items.isEmpty)
        #expect(ClientWorkshop(steamRoot: scratch.sub("nowhere"), steamIsRunning: { false }).snapshot().steamRootExists == false)

        steam.makeRow()
        steam.writeClientManifest([
            .init(id: "2900000301"),
            .init(id: "2900000302", latest: "5000000000000000009"),
            .init(id: "2900000303", installed: false),
            .init(id: "2900000304", listed: false),
        ], needsUpdate: true)
        write(Data(repeating: 1, count: 64), to: steam.downloadsFolder("2900000303").appendingPathComponent("part.bin"))
        steam.writeWorkshopLog([
            "\(FakeSteam.stamp(-30)) [AppID 431960] Starting Workshop download job (downloading  )",
            "\(FakeSteam.stamp(-20)) [AppID 431960] skipping item 2900000305 because item entry result = Access Denied (15)",
        ])
        snapshot = steam.client(later: 0, running: true).snapshot()
        #expect(snapshot.manifestRead && snapshot.steamRunning && snapshot.needsUpdate && snapshot.logRead)
        #expect(snapshot.listedIDs == ["2900000301", "2900000302", "2900000303"])
        #expect(snapshot.items.map(\.workshopID) == ["2900000301", "2900000302", "2900000303", "2900000304"])
        #expect(snapshot.item("2900000302")?.updateDue == true && snapshot.item("2900000301")?.updateDue == false)
        #expect(snapshot.item("2900000303")?.installed == false && snapshot.item("2900000304")?.listed == false)
        #expect(snapshot.row.installed && snapshot.row.settled && snapshot.row.buildID == "1000" && snapshot.row.folderPresent && snapshot.row.hasBase)
        #expect(snapshot.log.jobRunning && snapshot.log.accessDenied == ["2900000305"])
        #expect(snapshot.downloadFolders.map(\.workshopID) == ["2900000303"] && snapshot.isDownloading("2900000303") && !snapshot.isDownloading("2900000301"))

        let state = ClientWorkshopState(snapshot: snapshot)
        #expect(state.listedCount == 3 && state.installedCount == 2 && state.jobRunning && state.row.installed && state.row.patched == nil)
        #expect(state.jobs.map(\.workshopID) == ["2900000302", "2900000303", "2900000305"])
        #expect(state.jobs.map(\.state) == [.queued, .downloading, .noAccess] && state.jobs.map(\.kind) == [.update, .download, .download])
        #expect(state.jobs[1].bytesOnDisk == 64)

        // A manifest that names another folder, or an update in progress, is not an installed, settled row.
        steam.writeAppManifest(stateFlags: 1030)
        #expect(steam.client().snapshot().row.installed && !steam.client().snapshot().row.settled)
        steam.writeAppManifest(installDir: "elsewhere")
        #expect(!steam.client().snapshot().row.installed)
    }
}

@Suite struct SubscriptionTests {
    @Test func theClientsListAndTheWantedListsMakeTheSubscriptions() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let steam = FakeSteam(in: scratch)
        let store = try makeStore(scratch, options: steam.storeOptions(free: 500 * ByteCount.gibibyte))
        try store.saveWantedList(name: "subs", kind: .subscriptions, source: "test", declaredTotal: nil,
                                 entries: [WantedEntry(workshopID: "2900000401", title: "Only wanted"), WantedEntry(workshopID: "2900000402")], append: false)
        try store.saveWantedList(name: "favs", kind: .favourites, source: "test", declaredTotal: nil, entries: [WantedEntry(workshopID: "2900000409")], append: false)

        // Without a Steam folder only the wanted list speaks.
        var summary = try store.syncClient(steam.client().snapshot())
        #expect(!summary.manifestRead && summary.wantedAdded == ["2900000401", "2900000402"])
        #expect(try store.subscriptions().map(\.workshopID) == ["2900000401", "2900000402"])
        #expect(try store.subscriptions().allSatisfy { $0.source == .wanted && $0.state == .subscribed })

        steam.makeRow()
        for id in ["2900000402", "2900000403", "2900000404"] { makeWebItem(at: steam.workshopFolder(id), title: "Item \(id)") }
        steam.writeClientManifest([.init(id: "2900000402"), .init(id: "2900000403"), .init(id: "2900000404")])
        steam.writeWorkshopLog(["\(FakeSteam.stamp(-500)) [AppID 431960] Detected workshop change : added subscribed item 2900000403"])
        var session = ClientWorkshopSession(store: store, client: steam.client(), importOptions: ImportOptions())
        var pass = try session.pass(requireStable: false)
        #expect(pass.sync.manifestRead && pass.sync.listed == 3 && pass.sync.added == ["2900000403", "2900000404"])
        #expect(pass.events.filter { $0.kind == .imported }.compactMap(\.workshopID).sorted() == ["2900000402", "2900000403", "2900000404"])
        var records = try store.subscriptions()
        #expect(Set(records.map(\.workshopID)) == ["2900000401", "2900000402", "2900000403", "2900000404"])
        #expect(records.first?.workshopID == "2900000403" && records.first?.timeSubscribed != nil)
        #expect(try store.subscription(workshopID: "2900000402")?.source == .client && store.subscription(workshopID: "2900000401")?.source == .wanted)
        var counts = try store.subscriptionCounts()
        #expect(counts.subscribed == 4 && counts.present == 3 && counts.missing == 1 && counts.unsubscribed == 0)

        // What he made for an item, to be found again later.
        var settings = try store.settings(key: "2900000403")
        settings.volume = 0.3
        try store.saveSettings(settings)
        try store.addFavourite(key: "2900000403")
        try store.addFavourite(key: "2900000404")

        // He unsubscribes 2900000403 in Steam itself: the first look only notes that the id is
        // missing, the next one marks it, and our copy stays.
        steam.writeClientManifest([.init(id: "2900000402"), .init(id: "2900000404")])
        summary = try store.syncClient(steam.client().snapshot())
        #expect(summary.unsubscribedInSteam.isEmpty && summary.awaitingConfirmation == ["2900000403"])
        #expect(try store.subscription(workshopID: "2900000403")?.state == .subscribed)
        summary = try store.syncClient(steam.client(later: 150).snapshot())
        #expect(summary.unsubscribedInSteam == ["2900000403"] && summary.removedCopies.isEmpty && summary.awaitingConfirmation.isEmpty)
        let marked = try #require(try store.subscription(workshopID: "2900000403"))
        #expect(marked.state == .unsubscribed && marked.statusText == "отписано в Steam" && marked.filesPresent)
        #expect(try store.item(key: "2900000403")?.filesPresent == true && exists(store.paths.itemFolder(key: "2900000403").appendingPathComponent("project.json")))
        // The wanted-only subscription is not touched by the client's list.
        #expect(try store.subscription(workshopID: "2900000401")?.state == .subscribed)

        // His own «Отписаться» of 2900000404: nothing goes while the client still lists it, and
        // what the client still holds is not taken again.
        #expect(try store.requestUnsubscribe(workshopID: "2900000404").state == .pendingUnsubscribe)
        pass = try session.pass(requireStable: false)
        #expect(try pass.sync.removedCopies.isEmpty && (store.item(key: "2900000404")?.filesPresent) == true)
        try store.remove(key: "2900000404")
        var importer = SteamImporter(store: store, bridge: steam.bridge())
        let skipped = importer.pass(requireStable: false).events.first { $0.workshopID == "2900000404" }
        #expect(skipped?.kind == .skipped && skipped?.detail.contains("unsubscribed") == true)
        #expect(try store.item(key: "2900000404")?.filesPresent == false)
        // (taken once more by naming it, to see the copy go with the client's drop)
        _ = importer.pass(requireStable: false, onlyIDs: ["2900000404"])
        #expect(try store.item(key: "2900000404")?.filesPresent == true)
        steam.writeClientManifest([.init(id: "2900000402")])
        try FileManager.default.removeItem(at: steam.workshopFolder("2900000404"))
        summary = try store.syncClient(steam.client().snapshot())
        #expect(try summary.removedCopies.isEmpty && summary.awaitingConfirmation == ["2900000404"] && (store.item(key: "2900000404")?.filesPresent) == true)
        summary = try store.syncClient(steam.client(later: 150).snapshot())
        #expect(summary.removedCopies == ["2900000404"] && summary.unsubscribedInSteam.isEmpty)
        #expect(try store.item(key: "2900000404")?.filesPresent == false && !exists(store.paths.itemFolder(key: "2900000404")))
        #expect(try store.subscription(workshopID: "2900000404")?.state == .unsubscribed)
        // The record with what he made stays, as for every removal.
        #expect(try store.favourites().map(\.key).contains("2900000404"))

        // Subscribed again in Steam.
        steam.writeClientManifest([.init(id: "2900000402"), .init(id: "2900000403")])
        summary = try store.syncClient(steam.client().snapshot())
        #expect(try summary.resubscribed == ["2900000403"] && (store.subscription(workshopID: "2900000403")?.state) == .subscribed)
        #expect(try store.settings(key: "2900000403").volume == 0.3)
        counts = try store.subscriptionCounts()
        #expect(counts.subscribed == 3 && counts.unsubscribed == 1)
        records = try store.subscriptions(states: [.unsubscribed])
        #expect(records.map(\.workshopID) == ["2900000404"])
    }

    @Test func aMissingManifestOrARowThatIsNotInstalledEndsNoSubscription() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let steam = FakeSteam(in: scratch)
        let store = try makeStore(scratch, options: steam.storeOptions(free: 500 * ByteCount.gibibyte))
        steam.makeRow()
        steam.writeClientManifest([.init(id: "2900000501"), .init(id: "2900000502")])
        try store.syncClient(steam.client().snapshot())
        try store.requestUnsubscribe(workshopID: "2900000502")
        #expect(try store.subscriptionCounts().subscribed == 1)

        // The row is gone from the client: its list says nothing about what he is subscribed to.
        steam.writeAppManifest(stateFlags: 2)
        steam.writeClientManifest([])
        var summary = try store.syncClient(steam.client().snapshot())
        #expect(summary.manifestRead && summary.listed == 0 && summary.unsubscribedInSteam.isEmpty && summary.removedCopies.isEmpty)
        // The manifest is gone altogether.
        try FileManager.default.removeItem(at: steam.root.appendingPathComponent("steamapps/workshop/appworkshop_431960.acf"))
        steam.writeAppManifest()
        summary = try store.syncClient(steam.client().snapshot())
        #expect(!summary.manifestRead && summary.unsubscribedInSteam.isEmpty)
        #expect(try store.subscription(workshopID: "2900000501")?.state == .subscribed && store.subscription(workshopID: "2900000502")?.state == .pendingUnsubscribe)
        // With the row installed and an empty list, it does: but a list that is empty where
        // several subscriptions were is believed only after it stayed empty for ten minutes.
        steam.writeClientManifest([])
        summary = try store.syncClient(steam.client().snapshot())
        #expect(summary.unsubscribedInSteam.isEmpty && summary.awaitingConfirmation == ["2900000501", "2900000502"])
        summary = try store.syncClient(steam.client(later: 120 + 60).snapshot())
        #expect(summary.unsubscribedInSteam.isEmpty && summary.awaitingConfirmation.count == 2)
        #expect(try store.subscription(workshopID: "2900000501")?.state == .subscribed && store.subscription(workshopID: "2900000502")?.state == .pendingUnsubscribe)
        summary = try store.syncClient(steam.client(later: 120 + 601).snapshot())
        #expect(try summary.unsubscribedInSteam == ["2900000501"] && (store.subscription(workshopID: "2900000502")?.state) == .unsubscribed)
        #expect(summary.awaitingConfirmation.isEmpty)
    }

    @Test func accessDeniedIsNoAccessInSteamAndNotMissing() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let steam = FakeSteam(in: scratch)
        let store = try makeStore(scratch, options: steam.storeOptions(free: 500 * ByteCount.gibibyte))
        try store.saveWantedList(name: "subs", kind: .subscriptions, source: nil, declaredTotal: nil,
                                 entries: ["2900000601", "2900000602", "2900000603"].map { WantedEntry(workshopID: $0) }, append: false)
        var gone = WorkshopFileDetails(workshopID: "2900000603", result: 9, fetchedAt: 1)
        gone.title = "Was here"
        try store.saveMetadata([gone])
        steam.makeRow()
        steam.writeClientManifest([])
        steam.writeWorkshopLog([
            "\(FakeSteam.stamp(-90)) [AppID 431960] Get details for item 2900000601 failed : Access Denied",
            "\(FakeSteam.stamp(-90)) [AppID 431960] skipping item 2900000601 because item entry result = Access Denied (15)",
            "\(FakeSteam.stamp(-89)) [AppID 431960] Detected workshop change : removing unknown item 2900000601 ",
        ])
        var summary = try store.syncClient(steam.client().snapshot())
        #expect(summary.gone == ["2900000603"] && Set(summary.jobsCreated) == ["2900000601", "2900000602"])
        let denied = try #require(try store.download(workshopID: "2900000601"))
        #expect(denied.state == .failed && denied.reasonCode == "access-denied" && denied.reasonText == "нет доступа в Steam" && denied.origin == .sync && denied.finishedAt != nil)
        let record = try #require(try store.subscription(workshopID: "2900000601"))
        #expect(record.noAccess && !record.isMissing && record.statusText == "нет доступа в Steam" && record.state == .subscribed)
        let other = try #require(try store.download(workshopID: "2900000602"))
        #expect(other.state == .waiting && other.reasonCode == "steam" && other.reasonText != nil)
        let counts = try store.subscriptionCounts()
        #expect(counts.subscribed == 2 && counts.noAccess == 1 && counts.missing == 1 && counts.gone == 1)

        // The lines leave the log's tail: the refusal is remembered.
        steam.writeWorkshopLog(["\(FakeSteam.stamp(-10)) [AppID 431960] Requesting updated subscription list"])
        summary = try store.syncClient(steam.client().snapshot())
        #expect(try store.download(workshopID: "2900000601")?.reasonCode == "access-denied" && summary.jobsChanged.isEmpty)
        // Until the item arrives after all.
        makeWebItem(at: steam.workshopFolder("2900000601"))
        steam.writeClientManifest([.init(id: "2900000601")])
        var session = ClientWorkshopSession(store: store, client: steam.client())
        let pass = try session.pass(requireStable: false)
        #expect(pass.sync.arrived.map(\.workshopID) == ["2900000601"])
        #expect(try store.download(workshopID: "2900000601")?.state == .done && store.subscription(workshopID: "2900000601")?.noAccess == false)
    }
}

@Suite struct DownloadJobTests {
    @Test func aJobFollowsTheClientFromTheClickToTheImport() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let steam = FakeSteam(in: scratch)
        let store = try makeStore(scratch, options: steam.storeOptions(free: 500 * ByteCount.gibibyte))
        var metadata = WorkshopFileDetails(workshopID: "2900000701", result: 1, fetchedAt: 1)
        metadata.title = "Wanted soon"
        metadata.fileSize = 4321
        try store.saveMetadata([metadata])
        steam.writeClientManifest([])

        // «Подписаться»: a job that waits for his click in Steam.
        var job = try store.requestSubscribe(workshopID: "2900000701", applyDisplay: "display-2")
        #expect(job.state == .pendingSubscribe && job.origin == .client && job.bytesTotal == 4321 && job.bytesDone == nil && job.applyDisplay == "display-2" && job.isActive)
        #expect(try store.subscription(workshopID: "2900000701")?.state == .pendingSubscribe)
        #expect(libraryError { try store.requestSubscribe(workshopID: "abc") }?.kind == "invalid")
        try store.syncClient(steam.client().snapshot())
        #expect(try store.download(workshopID: "2900000701")?.state == .pendingSubscribe)

        // He clicked: the client lists it. Without the row the client downloads nothing.
        steam.writeClientManifest([.init(id: "2900000701", installed: false)])
        var summary = try store.syncClient(steam.client().snapshot())
        job = try #require(try store.download(workshopID: "2900000701"))
        #expect(summary.confirmed == ["2900000701"] && job.state == .waiting && job.reasonCode == "row")
        steam.makeRow()
        try store.syncClient(steam.client().snapshot())
        #expect(try store.download(workshopID: "2900000701")?.reasonCode == "steam")
        #expect(try store.subscription(workshopID: "2900000701")?.state == .subscribed)

        // The client fetches it.
        write(Data(repeating: 2, count: 128), to: steam.downloadsFolder("2900000701").appendingPathComponent("chunk.bin"))
        summary = try store.syncClient(steam.client().snapshot())
        job = try #require(try store.download(workshopID: "2900000701"))
        #expect(job.state == .downloading && job.reasonCode == nil && job.startedAt != nil && job.bytesDone == nil && summary.jobsChanged == ["2900000701"])

        // A failed attempt is shown with the client's own word; the client tries again by itself.
        try FileManager.default.removeItem(at: steam.downloadsFolder("2900000701"))
        steam.writeWorkshopLog(["\(FakeSteam.stamp(200)) [AppID 431960] Download item 2900000701 result : No Connection"])
        try store.syncClient(steam.client(later: 300).snapshot())
        job = try #require(try store.download(workshopID: "2900000701"))
        #expect(job.state == .failed && job.reasonCode == "no-connection" && job.reasonText == "No Connection" && job.isActive)

        // It arrives: the client calls it installed, the library takes it, the job is done.
        makeWebItem(at: steam.workshopFolder("2900000701"), title: "Arrived")
        steam.writeClientManifest([.init(id: "2900000701", manifest: "5000000000000000077")])
        steam.writeWorkshopLog(["\(FakeSteam.stamp(250)) [AppID 431960] Download item 2900000701 result : OK"])
        summary = try store.syncClient(steam.client(later: 300).snapshot())
        #expect(try store.download(workshopID: "2900000701")?.state == .importing)
        var session = ClientWorkshopSession(store: store, client: steam.client(later: 300))
        var pass = try session.pass()
        var mine = pass.events.filter { !$0.isBase }
        #expect(mine.map(\.kind) == [.waiting] && mine.first?.waitReasons?.first?.code == .firstSeen && pass.jobs.map(\.state) == [.importing])
        pass = try session.pass()
        mine = pass.events.filter { !$0.isBase }
        #expect(mine.map(\.kind) == [.imported] && mine.first?.installedManifest == "5000000000000000077")
        #expect(pass.sync.arrived.map(\.workshopID) == ["2900000701"] && pass.sync.arrived.first?.applyDisplay == "display-2" && pass.jobs.isEmpty)
        job = try #require(try store.download(workshopID: "2900000701"))
        #expect(job.state == .done && job.finishedAt != nil && !job.isActive)
        #expect(try store.item(key: "2900000701")?.installedManifest == "5000000000000000077")
        #expect(try store.downloads(activeOnly: true).isEmpty && store.downloads().count == 1)
        #expect(try store.clearFinishedDownloads() == 1 && store.downloads().isEmpty)
        // Asking for what is already here is done at once.
        #expect(try store.requestSubscribe(workshopID: "2900000701").state == .done)
    }

    @Test func cancelStopsTheWaitingAndTheClientsOwnDownloadsGetJobs() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let steam = FakeSteam(in: scratch)
        let store = try makeStore(scratch, options: steam.storeOptions(free: 500 * ByteCount.gibibyte))
        steam.makeRow()
        steam.writeClientManifest([])
        try store.requestSubscribe(workshopID: "2900000801")
        let cancelled = try store.cancelDownload(workshopID: "2900000801")
        #expect(cancelled.state == .cancelled && cancelled.finishedAt != nil && !cancelled.isActive)
        #expect(try store.subscription(workshopID: "2900000801") == nil)
        #expect(libraryError { try store.cancelDownload(workshopID: "2900000899") }?.kind == "notFound")
        try store.syncClient(steam.client().snapshot())
        #expect(try store.download(workshopID: "2900000801")?.state == .cancelled)

        // A subscription he made in Steam itself: the client lists and fetches it, nobody asked here.
        steam.writeClientManifest([.init(id: "2900000802", installed: false)])
        write(Data(repeating: 2, count: 10), to: steam.downloadsFolder("2900000802").appendingPathComponent("chunk.bin"))
        // A folder that has not changed for hours is a leftover, not a download.
        write(Data(repeating: 2, count: 10), to: steam.downloadsFolder("2900000803").appendingPathComponent("chunk.bin"))
        age(steam.downloadsFolder("2900000803"), seconds: 3 * 3600)
        let summary = try store.syncClient(steam.client().snapshot())
        #expect(summary.added == ["2900000802"] && summary.jobsCreated == ["2900000802"])
        let job = try #require(try store.download(workshopID: "2900000802"))
        #expect(job.state == .downloading && (job.origin == .sync || job.origin == .client))
        #expect(try store.download(workshopID: "2900000803") == nil)
        // The running job of the log names an item: that counts as fetching too.
        try FileManager.default.removeItem(at: steam.downloadsFolder("2900000802"))
        steam.writeWorkshopLog(["\(FakeSteam.stamp(100)) [AppID 431960] Starting Workshop download job (requested item 2900000802 )"])
        try store.syncClient(steam.client().snapshot())
        #expect(try store.download(workshopID: "2900000802")?.state == .downloading)
        // His «Отписаться» ends the waiting.
        try store.requestUnsubscribe(workshopID: "2900000802")
        #expect(try store.download(workshopID: "2900000802")?.state == .cancelled)
    }
}

@Suite struct ClientUpdateTests {
    @Test func anUpdateIsImportedBesideTheOldCopyAndSwappedAndKeepsWhatHeMade() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let steam = FakeSteam(in: scratch)
        let store = try makeStore(scratch, options: steam.storeOptions(free: 500 * ByteCount.gibibyte))
        steam.makeRow()
        let id = "2900000901"
        makeVideoItem(at: steam.workshopFolder(id), title: "First version", payloadBytes: 1000)
        steam.writeClientManifest([.init(id: id, manifest: "5000000000000000001")])
        var session = ClientWorkshopSession(store: store, client: steam.client())
        var pass = try session.pass(requireStable: false)
        #expect(pass.events.filter { !$0.isBase }.map(\.kind) == [.imported])
        #expect(try store.item(key: id)?.installedManifest == "5000000000000000001")

        var settings = try store.settings(key: id)
        settings.volume = 0.25
        settings.muted = false
        settings.options = PlaybackOptions(rate: 1.5, scaling: "fit")
        try store.saveSettings(settings)
        try store.addFavourite(key: id)
        try store.createPlaylist(name: "Evening", settings: PlaylistSettings())
        try store.addToPlaylist(name: "Evening", keys: [id])
        try store.createCollection(name: "Kept")
        try store.addToCollection(name: "Kept", keys: [id])
        try store.recordApplied(key: id, display: "1")
        let folder = store.paths.itemFolder(key: id)
        let addedAt = try #require(try store.item(key: id)).addedAt

        // Nothing changed: nothing happens, in any number of passes.
        pass = try session.pass(requireStable: false)
        #expect(pass.events.filter { $0.kind == .imported || $0.kind == .replaced }.isEmpty)

        // The client updates the item: new files, a new manifest.
        makeVideoItem(at: steam.workshopFolder(id), title: "Second version", payloadBytes: 3000)
        write("new file", to: steam.workshopFolder(id).appendingPathComponent("extra.txt"))
        steam.writeClientManifest([.init(id: id, manifest: "5000000000000000002")])
        // While the new files are copied and compared, the old copy is whole at its place.
        let seen = Seen()
        var options = ImportOptions()
        options.afterCopy = {
            let old = (try? Data(contentsOf: folder.appendingPathComponent("clip.mp4")))?.count
            let staging = ((try? FileManager.default.contentsOfDirectory(atPath: store.paths.items.path)) ?? []).filter { $0.hasPrefix(".staging-") }
            seen.set("old \(old ?? -1), staging \(staging.count), extra \(exists(folder.appendingPathComponent("extra.txt")))")
        }
        session = ClientWorkshopSession(store: store, client: steam.client(), importOptions: options)
        pass = try session.pass(requireStable: false)
        let update = try #require(pass.events.first { $0.workshopID == id })
        #expect(update.kind == .replaced && update.previousManifest == "5000000000000000001" && update.installedManifest == "5000000000000000002")
        #expect(seen.value == "old 1000, staging 1, extra false")

        let item = try #require(try store.item(key: id))
        #expect(item.title == "Second version" && item.installedManifest == "5000000000000000002" && item.filesPresent && item.addedAt == addedAt)
        #expect(try Data(contentsOf: folder.appendingPathComponent("clip.mp4")).count == 3000 && readText(folder.appendingPathComponent("extra.txt")) == "new file")
        #expect(((try? FileManager.default.contentsOfDirectory(atPath: store.paths.items.path)) ?? []) == [id])
        // Settings, favourite, playlist, collection and history are those of before.
        let kept = try store.settings(key: id)
        #expect(kept.volume == 0.25 && kept.muted == false && kept.options == PlaybackOptions(rate: 1.5, scaling: "fit"))
        #expect(try store.favourites().map(\.key) == [id] && store.keys(inPlaylist: "Evening") == [id])
        #expect(try store.items(inCollection: "Kept").map(\.key) == [id] && store.history().map(\.itemKey) == [id])
        #expect(try store.verify(key: id).ok)
        // And the next look finds nothing to do.
        pass = try session.pass(requireStable: false)
        #expect(pass.events.filter { $0.kind == .imported || $0.kind == .replaced }.isEmpty)
    }

    @Test func aCopyFromElsewhereTakesTheClientsManifestAsItsBaselineWithoutCopying() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let steam = FakeSteam(in: scratch)
        let store = try makeStore(scratch, options: steam.storeOptions(free: 500 * ByteCount.gibibyte))
        let id = "2900000902"
        // The library got the item from a folder outside Steam (another tool's download).
        let outside = makeVideoItem(at: scratch.sub("elsewhere/\(id)"), title: "Same files", payloadBytes: 2000)
        var byHand = ImportOptions()
        byHand.workshopID = id
        try store.importItem(from: outside, options: byHand)
        #expect(try store.item(key: id)?.installedManifest == nil)
        let importedAt = try #require(try store.item(key: id)?.importedAt)
        // The client holds the same files (other dates) and names their manifest.
        makeVideoItem(at: steam.workshopFolder(id), title: "Same files", payloadBytes: 2000)
        age(steam.workshopFolder(id), seconds: 5000)
        steam.writeClientManifest([.init(id: id, manifest: "5000000000000000010")])
        var importer = SteamImporter(store: store, bridge: steam.bridge())
        var events = importer.pass(requireStable: true).events
        #expect(events.map(\.kind) == [.unchanged] && events[0].detail.contains("baseline") && events[0].result == nil)
        var item = try #require(try store.item(key: id))
        #expect(item.installedManifest == "5000000000000000010" && item.importedAt == importedAt)
        #expect(item.sourcePath == PathTools.canonical(steam.workshopFolder(id)))
        events = importer.pass(requireStable: true).events
        #expect(events.map(\.kind) == [.unchanged] && events[0].detail == "already in the library")

        // Now a real update by the client goes through, although the copy once came from elsewhere.
        makeVideoItem(at: steam.workshopFolder(id), title: "Updated", payloadBytes: 2500)
        age(steam.workshopFolder(id), seconds: 100)
        steam.writeClientManifest([.init(id: id, manifest: "5000000000000000011")])
        events = importer.pass(requireStable: false).events
        #expect(events.map(\.kind) == [.replaced])
        item = try #require(try store.item(key: id))
        #expect(item.title == "Updated" && item.installedManifest == "5000000000000000011")
    }

    @Test func withoutABaselineOnlyNewerFilesOfTheClientReplaceACopyFromElsewhere() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let steam = FakeSteam(in: scratch)
        let store = try makeStore(scratch, options: steam.storeOptions(free: 500 * ByteCount.gibibyte))
        var byHand = ImportOptions()
        // The client's files are older than his own copy: his copy stays (guarantee 12).
        let older = "2900000903"
        makeVideoItem(at: steam.workshopFolder(older), title: "Client's old", payloadBytes: 900)
        age(steam.workshopFolder(older), seconds: 7200)
        byHand.workshopID = older
        try store.importItem(from: makeVideoItem(at: scratch.sub("elsewhere/\(older)"), title: "His own", payloadBytes: 1200), options: byHand)
        // The client's files are newer than the import of the copy: an update.
        let newer = "2900000904"
        byHand.workshopID = newer
        var past = steam.storeOptions(free: 500 * ByteCount.gibibyte)
        past.now = { Date().addingTimeInterval(-7200) }
        let earlier = try LibraryStore(root: store.paths.root, options: past)
        try earlier.importItem(from: makeVideoItem(at: scratch.sub("elsewhere/\(newer)"), title: "Old copy", payloadBytes: 1200), options: byHand)
        makeVideoItem(at: steam.workshopFolder(newer), title: "Client's new", payloadBytes: 1500)
        age(steam.workshopFolder(newer), seconds: 600)
        steam.writeClientManifest([.init(id: older, manifest: "5000000000000000020"), .init(id: newer, manifest: "5000000000000000021")])

        var importer = SteamImporter(store: store, bridge: steam.bridge())
        let events = importer.pass(requireStable: false).events
        #expect(events.first { $0.workshopID == older }?.kind == .skipped)
        #expect(events.first { $0.workshopID == newer }?.kind == .replaced)
        #expect(try store.item(key: older)?.title == "His own" && store.item(key: older)?.installedManifest == nil)
        #expect(try store.item(key: newer)?.title == "Client's new" && store.item(key: newer)?.installedManifest == "5000000000000000021")
    }
}

/// A value a `@Sendable` closure of a test writes.
final class Seen: @unchecked Sendable {
    private let lock = NSLock()
    private var text = ""
    var value: String { lock.withLock { text } }
    func set(_ new: String) { lock.withLock { text = new } }
}

@Suite struct RowBaseTests {
    @Test func theInstalledRowIsABaseSourceNextToTheDepot() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let steam = FakeSteam(in: scratch)
        let store = try makeStore(scratch, options: steam.storeOptions(free: 500 * ByteCount.gibibyte))
        // The library has its base from a depot download, as until 0.10.0.
        steam.makeBaseDepot()
        var importer = SteamImporter(store: store, bridge: steam.bridge())
        #expect(importer.pass(requireStable: false).events.map(\.kind) == [.imported])
        #expect(try store.baseBuildID() == nil)
        let shader = store.paths.baseAssets.appendingPathComponent("shaders/genericimage2.frag")
        let importedAt = try #require(try store.status().baseImportedAt)

        // The row is installed with the same files: noted with its build, nothing copied.
        steam.makeRow()
        var scan = steam.bridge().scan()
        try store.annotate(&scan)
        let row = try #require(scan.downloads.first { $0.isRowInstall })
        #expect(row.kind == .baseDepot && row.isBase && row.isComplete && row.endSignal && row.buildID == "1000" && row.libraryState == .changed)
        #expect(scan.roots[0].hasRowInstall)
        var events = importer.pass(requireStable: false).events
        #expect(events.count == 2 && events.allSatisfy { $0.kind == .unchanged && $0.isBase })
        #expect(events.contains { $0.result?.notes.first?.contains("same names and sizes") == true })
        #expect(try store.baseBuildID() == "1000" && store.status().baseImportedAt == importedAt)
        events = importer.pass(requireStable: false).events
        #expect(events.map(\.detail) == ["already in the library", "already in the library"])

        // An update of the app in progress: the row waits.
        steam.writeAppManifest(stateFlags: 1030, buildID: "1000")
        write("// shader of the new build\nvoid main() { }\n", to: steam.rowFolder.appendingPathComponent("assets/shaders/genericimage2.frag"))
        events = importer.pass(requireStable: false).events
        let waiting = try #require(events.first { $0.kind == .waiting })
        #expect(waiting.waitReasons?.contains { $0.code == .appUpdateRunning } == true && readText(shader)?.contains("new build") == false)

        // The client finished a newer build: imported like a depot base, and the depot folder
        // does not take the base back.
        steam.writeAppManifest(stateFlags: 4, buildID: "2000")
        events = importer.pass(requireStable: false).events
        #expect(events.first { $0.path == PathTools.canonical(steam.rowFolder) }?.kind == .replaced)
        #expect(try store.baseBuildID() == "2000" && readText(shader)?.contains("new build") == true)
        #expect(!exists(store.paths.base.appendingPathComponent("launcher.exe")))
        for _ in 0..<2 {
            events = importer.pass(requireStable: false).events
            #expect(events.map(\.kind) == [.unchanged, .unchanged] && readText(shader)?.contains("new build") == true)
        }
        #expect(try store.verifyBase().ok && store.status().stockCount == 2)
    }

    @Test func aLibraryWithoutABaseTakesItFromTheRow() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let steam = FakeSteam(in: scratch)
        let store = try makeStore(scratch, options: steam.storeOptions(free: 500 * ByteCount.gibibyte))
        steam.makeRow(buildID: "3000")
        var importer = SteamImporter(store: store, bridge: steam.bridge())
        let events = importer.pass(requireStable: false).events
        #expect(events.map(\.kind) == [.imported] && events[0].isBase)
        #expect(try store.status().basePresent && store.baseBuildID() == "3000" && store.baseProvisional() == nil)
        #expect(exists(store.paths.baseProjects.appendingPathComponent("defaultprojects/sunset/project.json")))
        // A row the client does not call installed is not taken.
        let other = Scratch()
        defer { other.remove() }
        let half = FakeSteam(in: other)
        half.makeRow(stateFlags: 2)
        let second = try makeStore(other, options: half.storeOptions(free: 500 * ByteCount.gibibyte))
        var waiting = SteamImporter(store: second, bridge: half.bridge())
        #expect(waiting.pass(requireStable: false).events.map(\.kind) == [.waiting])
        // The row folder is a source for the importer only as a whole.
        #expect(libraryError { try second.importItem(from: half.rowFolder.appendingPathComponent("projects/defaultprojects/sunset")) }?.kind == "steamAccessDenied")
    }
}

@Suite struct ClientCommandTests {
    @Test func theCommandsPrintTheClientTheSubscriptionsAndTheJobs() async throws {
        var harness = Harness()
        defer { harness.scratch.remove() }
        harness.environment.steamIsRunning = { true }
        let steam = harness.steam
        steam.makeRow()
        write(Data(SyntheticAppInfo().standardFile()), to: steam.root.appendingPathComponent("appcache/appinfo.vdf"))
        makeWebItem(at: steam.workshopFolder("2900001001"), title: "Here")
        steam.writeClientManifest([.init(id: "2900001001"), .init(id: "2900001002", installed: false)])
        write(Data(repeating: 3, count: 77), to: steam.downloadsFolder("2900001002").appendingPathComponent("chunk.bin"))

        // steam client
        var client = try #require(try await harness.json("steam", "client") as? [String: Any])
        var row = try #require(client["row"] as? [String: Any])
        #expect(client["steamRunning"] as? Bool == true && client["manifestRead"] as? Bool == true && client["listedCount"] as? Int == 2 && client["installedCount"] as? Int == 1)
        #expect(row["installed"] as? Bool == true && row["patched"] as? Bool == false && row["launcher"] as? String == "missing")
        #expect(row["changeNumber"] as? Int == 40_000_001 && row["buildID"] as? String == "1000" && row["result"] as? String == "ok")
        let jobs = try #require(client["jobs"] as? [[String: Any]])
        #expect(jobs.count == 1 && jobs[0]["workshopID"] as? String == "2900001002" && jobs[0]["state"] as? String == "downloading" && jobs[0]["bytesOnDisk"] as? Int == 77)
        #expect((await harness.run("steam", "client")).output.contains("not patched"))
        // The command reads; the Steam tree is as it was.
        #expect(!exists(steam.rowFolder.appendingPathComponent("launch-driftglass.sh")))

        // subscriptions sync and list
        let sync = try #require(try await harness.json("subscriptions", "sync") as? [String: Any])
        let summary = try #require(sync["summary"] as? [String: Any])
        #expect(sync["rowInstalled"] as? Bool == true && summary["added"] as? [String] == ["2900001001", "2900001002"] && summary["manifestRead"] as? Bool == true)
        #expect(summary["jobsCreated"] as? [String] == ["2900001001", "2900001002"])
        var list = try #require(try await harness.json("subscriptions", "list") as? [String: Any])
        var counts = try #require(list["counts"] as? [String: Any])
        #expect(counts["subscribed"] as? Int == 2 && counts["missing"] as? Int == 2 && (list["subscriptions"] as? [[String: Any]])?.count == 2)
        #expect((await harness.run("steam", "import", "--no-base")).exitCode == 0)
        list = try #require(try await harness.json("subscriptions") as? [String: Any])
        counts = try #require(list["counts"] as? [String: Any])
        #expect(counts["present"] as? Int == 1 && counts["missing"] as? Int == 1)
        let first = try #require((list["subscriptions"] as? [[String: Any]])?.first { $0["workshopID"] as? String == "2900001001" })
        #expect(first["state"] as? String == "subscribed" && first["source"] as? String == "client" && first["filesPresent"] as? Bool == true && first["title"] as? String == "Here")
        let none = try #require(try await harness.json("subscriptions", "list", "--state", "gone") as? [String: Any])
        #expect((none["subscriptions"] as? [[String: Any]])?.isEmpty == true)
        #expect((await harness.run("subscriptions", "list", "--state", "nonsense")).exitCode == LibraryCLI.exitUsage)

        // downloads add, list, cancel
        let added = try #require(try await harness.json("downloads", "add", "2900001003", "https://steamcommunity.com/sharedfiles/filedetails/?id=2900001004", "--display", "7") as? [[String: Any]])
        #expect(added.map { $0["workshopID"] as? String } == ["2900001003", "2900001004"])
        #expect(added.allSatisfy { $0["state"] as? String == "pending-subscribe" && $0["origin"] as? String == "client" && $0["applyDisplay"] as? String == "7" })
        var listed = try #require(try await harness.json("downloads", "list") as? [[String: Any]])
        #expect(listed.map { $0["workshopID"] as? String } == ["2900001002", "2900001003", "2900001004"])
        #expect(listed.map { $0["state"] as? String } == ["downloading", "pending-subscribe", "pending-subscribe"])
        let cancelled = try #require(try await harness.json("downloads", "cancel", "2900001004") as? [[String: Any]])
        #expect(cancelled.first?["state"] as? String == "cancelled")
        listed = try #require(try await harness.json("downloads") as? [[String: Any]])
        #expect(listed.count == 2)
        listed = try #require(try await harness.json("downloads", "list", "--all") as? [[String: Any]])
        #expect(listed.count == 4 && listed.contains { $0["workshopID"] as? String == "2900001001" && $0["state"] as? String == "done" })
        #expect((await harness.run("downloads", "cancel", "2900001099")).exitCode == LibraryCLI.exitNotFound)
        #expect((await harness.run("downloads", "add")).exitCode == LibraryCLI.exitUsage)
        #expect((await harness.run("downloads", "add", "not-an-id")).exitCode == LibraryCLI.exitUsage)

        // With the row patched, the client command says so.
        var configuration = SteamRowGate.Configuration(steamRoot: steam.root, supportDirectory: harness.scratch.sub("support"), bundle: URL(fileURLWithPath: "/Applications/Invented.app"))
        configuration.realSteamRoot = harness.scratch.sub("not-the-real-root")
        configuration.steamIsRunning = { false }
        #expect(SteamRowGate(configuration).patch().result == .patched)
        client = try #require(try await harness.json("steam", "client") as? [String: Any])
        row = try #require(client["row"] as? [String: Any])
        #expect(row["patched"] as? Bool == true && row["launcher"] as? String == "present")

        // No Steam folder: said so, exit 3.
        harness.environment.steamRoot = harness.scratch.sub("no-steam-here")
        #expect((await harness.run("steam", "client")).exitCode == LibraryCLI.exitNotFound)
    }
}
